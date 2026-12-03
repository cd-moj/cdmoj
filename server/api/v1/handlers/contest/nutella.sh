# GET/POST /contest/nutella?contest=<id> — integração NUTELLABOOT (máquinas mlinux).
#
# GET  -> {configured, url, status, data} — o panorama coletado (var/nutella.cache.json).
#         admin/juiz-chefe: tudo; .cstaff/.staff: `sedes[]` FILTRADO ao escopo de sede
#         (tokens region: do staff-filters) — agregados global/by_node vão inteiros (não
#         carregam MAC de outra sede); demais papéis: 403.
# POST {action:"config", url?, key?, images?}  (admin)  chave em secrets/ (600), URL e a lista
#         de site-images (`NUTELLABOOT_IMAGES`) no conf. Chave `nb3a_` (admin) OU `nb3s_` (serviço
#         — a recomendada; como ela não lista `/site-images`, a lista de sedes vem do conf).
# POST {action:"collect"}               (admin)  dispara o nutella-gen.sh destacado.
# POST {action:"push-roster"}           (admin)  PUT do roster do STORE em cada imagem (times da SEDE ∪ os do cache
#                                                que são conta do contest; sede sem time = `empty`, nada enviado)
#                                                (correlação p/ provas futuras).
# POST {action:"push-bindings"}         (admin)  REPUBLICA no serviço o elo máquina↔time de todo login já
#                                                feito com o UA do agente novo (o login publica sozinho —
#                                                lib/nutella-bind.sh; isto é p/ quem logou ANTES de a
#                                                integração existir, ou antes do push-roster).
# POST {action:"webhooks-install", base_url?, remove?}  (admin) instala em cada sede do contest o webhook
#         de alertas/eventos de máquina apontando p/ POST /hooks/nutella?contest=<c> (handlers/hooks/
#         nutella.sh), com um segredo por contest gerado AQUI (secrets/nutella-webhook.secret, 600,
#         write-only). Por ENTRADA (POST = cria/atualiza pelo url, DELETE por id — ids em
#         var/nutella-webhooks.json): chave de serviço com `webhooks:write` basta; webhook alheio da sede
#         não é tocado (o serviço nem o mostra).
# POST {action:"command-status", image, command_id}  → {status:{command, summary:{acked,pending,expired}, targets[]}}
#         (quem executou a ordem — rota nova do serviço; staff só na própria sede)
# POST {action:"command", op, image, mac?}       admin: qualquer imagem, image:"all" = TODAS
#         AS SEDES DO CONTEST (uma chamada por sede — nunca a frota do serviço, que tem sedes de
#         outros eventos); .cstaff/.staff: SÓ imagem da própria sede (fail-CLOSED: sem escopo
#         explícito no staff-filters = 403 — comando é AÇÃO, não leitura; diverge de
#         propósito do "ausente = vê tudo" das rotas de leitura). `op` validado contra o
#         catálogo `allowed` da imagem AO VIVO. Tudo auditado (nutella-*).
# POST {action:"lock"|"unlock", image, mac?}   TRAVA/DESTRAVA a tela DE VERDADE (06/11/2026): a trava mora no
#         SERVIDOR do NutellaBoot (lockstate; a tela de bloqueio o consulta a cada 4 s) — `POST /site-images/{i}/
#         lock|unlock` com {"target":"all"} (a sede inteira; a rota RECUSA lista de máquinas de propósito: 400
#         no_target) ou `POST …/machines/{mac}/lock|unlock` sem corpo (uma máquina). Os comandos `cantouch`/
#         `donottouch` por …/commands só falam com o agente e o efeito some na mesma volta do long-poll (o agente
#         reaplica a trava do servidor): era o "destrava e retrava" da LATAM (sede 26brbrub). Mesmos gates do
#         `command` (staff só na própria sede, fail-closed; image:"all" só admin). Auditado (nutella-lock/unlock).
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"
# .sistemas (09/11/2026, registro server/etc/roles.tsv): as máquinas das sedes do ESCOPO dele — leitura e comandos
{ is_admin_or_chief || is_cstaff || is_staff || is_sistemas; } || fail 403 "Apenas organização/staff do contest" "role_required"

source "$_LIBDIR/nutella.sh"
cdir="$CONTESTSDIR/$contest"
CACHE="$cdir/var/nutella.cache.json"
STF="$cdir/var/nutella.status.json"

# sedes visíveis do papel escopado (vazio = sem restrição). Falha fechada nos COMANDOS.
_nb_scope_json(){   # ecoa array JSON de nomes de sede (minúsculos) ou "null" (sem escopo)
  local regs
  if is_admin_or_chief; then printf 'null'; return 0; fi
  if regs="$(nb_staff_regions "$contest")"; then
    printf '%s\n' "$regs" | jq -Rcs 'split("\n") | map(select(length > 0) | ascii_downcase)'
  elif is_sistemas; then
    printf '[]'          # papel de 09/11/2026: sem escopo definido = nenhuma sede (falha FECHADA também na leitura)
  else
    printf 'null'
  fi
}

# resumo da publicação do elo no login (lib/nutella-bind.sh): contagens, nunca MAC nem login
_nb_bind_json(){
  local v en=true pub=0 q=0
  v="$(conf_value "$contest" NUTELLA_BIND)"; [[ "$v" == 0 ]] && en=false
  [[ -s "$cdir/var/nutella-macs.tsv" ]] && pub="$(wc -l < "$cdir/var/nutella-macs.tsv" | tr -d '[:space:]')"
  [[ -s "$cdir/var/nutella-bind.queue" ]] && q="$(wc -l < "$cdir/var/nutella-bind.queue" | tr -d '[:space:]')"
  { [[ -s "$cdir/var/nutella-bind.log" ]] && awk -F'\t' '{ k = ($5 ~ /^http/) ? "error" : $5; n[k]++; if ($1 > t) t = $1 }
      END { for (k in n) printf "%s\t%d\n", k, n[k]; printf "_at\t%d\n", t }' "$cdir/var/nutella-bind.log"; } \
    | jq -Rcn --argjson en "$en" --argjson pub "${pub:-0}" --argjson q "${q:-0}" '
        (reduce (inputs | split("\t") | select(length == 2)) as $r ({}; .[$r[0]] = ($r[1] | tonumber))) as $m
        | {enabled: $en, published: $pub, queued: $q, last_at: ($m._at // null),
           log: {ok: ($m.ok // 0), noroster: ($m.noroster // 0), image_unknown: ($m.image_unknown // 0),
                 retry: ($m.retry // 0), error: ($m.error // 0)}}' 2>/dev/null
}

# DISCO BAIXO (NutellaBoot 9d831b6, 03/12/2026): o unlock da sede e o comando com target "all" PULAM a máquina com a
# home abaixo do mínimo do serviço e devolvem `skipped` (continuou TRAVADA) e `unverified` (destravou, mas o status de
# disco é anterior à última limpeza), cada item {mac, home_free_mb}; todas puladas = command_id null e machines 0. A
# resposta repassa as duas listas (saneadas, no máx. 500 por sede) — sem isso a tela dizia "destravadas" e as puladas
# seguiam travadas sem aviso. Corpo que não se lê como JSON vira `unreadable:true` na sede (a tela avisa: não dá para
# saber quem foi pulado), nunca um silêncio. Forçar uma pulada = a ação na MÁQUINA (…/machines/{mac}/unlock, ou comando com [mac]).
_NB_LOWDISK='def _lowdisk: if type == "array" then [ .[]? | objects | select((.mac | type) == "string")
  | {mac: (.mac | .[0:32]), home_free_mb: (.home_free_mb | numbers? // null)} ] | .[0:500] | (if length == 0 then null else . end)
  else null end; '

# _nb_cmd_gate <image> — AÇÃO numa sede (comando, trava): admin em qualquer uma; .cstaff/.staff SÓ na própria
# sede e fail-CLOSED (sem escopo explícito no staff-filters = 403; o mapa sede→imagem vem do cache da coleta).
_nb_cmd_gate(){
  local img="$1" scope sede
  is_admin && return 0
  [[ "$img" != all ]] || fail 403 "Frota inteira é só do admin" "admin_required"
  [[ -s "$CACHE" ]] || fail 409 "Sem coleta ainda (o mapa sede→imagem vem dela)" "no_cache"
  scope="$(_nb_scope_json)"
  [[ "$scope" != null ]] || fail 403 "Defina o escopo de sede do staff (staff-filters) antes de comandar" "command_scope_required"
  sede="$(jq -r --arg i "$img" 'first(.sedes[] | select(.id == $i) | .name) // "" | ascii_downcase' "$CACHE" 2>/dev/null)"
  [[ -n "$sede" ]] || fail 404 "Imagem desconhecida" "image_unknown"
  jq -e --arg s "$sede" 'index($s) != null' <<<"$scope" >/dev/null 2>&1 \
    || fail 403 "Esta sede não está no seu escopo" "site_forbidden"
}
# _nb_cmd_targets <image> — preenche TARGETS: `all` = as sedes DO CONTEST (cache da coleta; sem cache, a lista do
# conf) — nunca a frota do serviço: o nutellaboot hospeda sedes de OUTROS eventos e `POST /commands` atinge todas
# (além de exigir credencial de console, que a chave de serviço não tem).
_nb_cmd_targets(){
  local img="$1" _t
  TARGETS=()
  if [[ "$img" == all ]]; then
    while IFS= read -r _t; do [[ "$_t" =~ ^[A-Za-z0-9._-]{1,64}$ ]] && TARGETS+=("$_t"); done \
      < <({ jq -r '.sedes[].id' "$CACHE" 2>/dev/null; nb_images "$contest"; } | awk 'NF && !seen[$0]++')
    (( ${#TARGETS[@]} )) || fail 409 "Sem sedes conhecidas — rode a coleta ou informe as site-images" "no_cache"
  else
    TARGETS=("$img")
  fi
}

if [[ "${REQUEST_METHOD:-GET}" == GET ]]; then
  cfg=false; nb_configured "$contest" && cfg=true
  adm=false; is_admin && adm=true
  # ?catalog=<image> — proxy do catálogo de comandos da imagem (alimenta o select da UI;
  # quem manda no que PODE ser executado segue sendo o POST command, que revalida)
  catimg="$(param catalog)"
  if [[ -n "$catimg" ]]; then
    [[ "$catimg" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail 422 "image inválida" "image_invalid"
    [[ "$cfg" == true ]] || fail 409 "Integração não configurada" "not_configured"
    r="$(nb_curl "$contest" GET "/site-images/$catimg/commands")"
    [[ "$(nb_status "$r")" == 200 ]] || fail 502 "nutellaboot indisponível" "upstream_error"
    ok_json_slurp '{allowed:($u[0].allowed // [])}' u "$(nb_body "$r")"
    exit 0
  fi
  st='null'; [[ -s "$STF" ]] && st="$(cat "$STF" 2>/dev/null)"; [[ -n "$st" ]] || st='null'
  jq -e . >/dev/null 2>&1 <<<"$st" || st='null'
  scope="$(_nb_scope_json)"
  imgs="$(nb_images "$contest" | jq -Rcn '[inputs | select(length > 0)]' 2>/dev/null)"; [[ -n "$imgs" ]] || imgs='[]'
  kk="$(nb_key_kind "$contest")"
  bd="$(_nb_bind_json)"; jq -e . >/dev/null 2>&1 <<<"$bd" || bd='null'
  # webhook de alertas: instalado = há sede com o id do NOSSO webhook gravado (var/nutella-webhooks.json) — o segredo
  # nasce antes do 1º POST e sobrava com TODAS as sedes recusando: a tela dizia "instalado" com 0 sedes (auditoria,
  # 03/10/2026). `sites` = quantas; nº de eventos recebidos. O segredo é write-only.
  _wn=0; [[ -s "$cdir/var/nutella-events.log" ]] && _wn="$(wc -l < "$cdir/var/nutella-events.log" | tr -d '[:space:]')"
  _ws="$(jq -r 'if type == "object" then length else 0 end' "$cdir/var/nutella-webhooks.json" 2>/dev/null)"; _ws="${_ws//[^0-9]/}"
  [[ -s "$cdir/secrets/nutella-webhook.secret" ]] || _ws=0
  bd="$(jq -c --argjson s "${_ws:-0}" --argjson n "${_wn:-0}" \
        '. as $b | {bind: $b, webhook: {installed: ($s > 0), sites: $s, events: $n}}' <<<"$bd")"
  if [[ ! -s "$CACHE" ]]; then
    ok_json '{configured:$c, url:$u, key_kind:$kk, images:$im, status:$st, can_admin:$a, scoped:($sc != null), bind:$bd.bind, webhook:$bd.webhook, data:null}' \
      --argjson c "$cfg" --arg u "$(nb_url "$contest")" --argjson st "$st" \
      --argjson a "$adm" --argjson sc "$scope" --arg kk "$kk" --argjson im "$imgs" --argjson bd "$bd"
    exit 0
  fi
  # o corte de escopo acontece AQUI (API, nunca UI): .cstaff/.staff levam só as sedes
  # deles em `sedes[]` (com máquinas/MACs); os agregados seguem inteiros.
  ok_json '{configured:$c, url:$u, key_kind:$kk, images:$im, status:$st, can_admin:$a, scoped:($sc != null), bind:$bd.bind, webhook:$bd.webhook,
            data:($d[0] | if $sc == null then .
                  else (.sedes |= map(select((.name | ascii_downcase) as $n | $sc | index($n)))) end)}' \
    --argjson c "$cfg" --arg u "$(nb_url "$contest")" --argjson st "$st" \
    --argjson a "$adm" --slurpfile d "$CACHE" --argjson sc "$scope" --arg kk "$kk" --argjson im "$imgs" --argjson bd "$bd"
  exit 0
fi

require_method POST
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
action="$(jq -r '.action // ""' <<<"$body")"

case "$action" in
config)
  is_admin || fail 403 "Apenas o admin do contest" "admin_required"
  url="$(jq -r '.url // ""' <<<"$body")"
  if [[ -n "$url" ]]; then
    [[ "$url" =~ ^https?://[A-Za-z0-9._:-]+/?$ ]] || fail 422 "URL inválida" "url_invalid"
    source "$_LIBDIR/contest-create.sh"
    cc_set_conf_var "$contest" NUTELLABOOT_URL "${url%/}"
  fi
  if jq -e 'has("key")' >/dev/null 2>&1 <<<"$body"; then
    key="$(jq -r '.key // ""' <<<"$body")"
    kf="$(nb_keyfile "$contest")"
    if [[ -z "$key" ]]; then
      rm -f "$kf"
    else
      [[ "$key" =~ ^nb3[as]_[A-Za-z0-9]+$ ]] || fail 422 "chave inválida (esperado nb3s_… de serviço, ou nb3a_… de administração)" "key_invalid"
      mkdir -p "${kf%/*}" 2>/dev/null; chmod 700 "${kf%/*}" 2>/dev/null
      # escrita atômica com modo certo ANTES do conteúdo (a chave nunca fica legível a
      # mais). ⚠ o nome do tmp é resolvido FORA do subshell: $BASHPID muda lá dentro.
      tmpf="$kf.tmp.$BASHPID"
      ( umask 077; printf '%s\n' "$key" > "$tmpf" ) && mv -f "$tmpf" "$kf"
    fi
  fi
  # lista de site-images do evento (obrigatória com chave de SERVIÇO, que não lista /site-images)
  if jq -e 'has("images")' >/dev/null 2>&1 <<<"$body"; then
    imgl="$(jq -r '(.images // "") | if type == "array" then join(" ") else tostring end' <<<"$body" | tr -s ',;\n\t ' ' ')"
    imgl="${imgl# }"; imgl="${imgl% }"
    for _i in $imgl; do [[ "$_i" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail 422 "site-image inválida: $_i" "images_invalid"; done
    source "$_LIBDIR/contest-create.sh"
    cc_set_conf_var "$contest" NUTELLABOOT_IMAGES "$imgl"
  fi
  # publicar o elo máquina↔time no login (ligado por omissão; `bind:false` grava NUTELLA_BIND=0)
  if jq -e 'has("bind")' >/dev/null 2>&1 <<<"$body"; then
    source "$_LIBDIR/contest-create.sh"
    if [[ "$(jq -r '.bind' <<<"$body")" == false ]]; then cc_set_conf_var "$contest" NUTELLA_BIND 0; else cc_del_conf_var "$contest" NUTELLA_BIND; fi
  fi
  if [[ -n "$url" || -s "$(nb_keyfile "$contest")" ]]; then mod_enable "$contest" maquinas; fi
  # a integração passou a valer (chave gravada, vínculo religado ou sedes mudadas) COM logins já feitos: o vínculo
  # só nasce no login, então refaz-se sozinho o que o botão "republicar vínculos" faria — pela fila do drenador
  # DESTACADO (não atrasa este POST; ele dedupa contra o já publicado). Sem isto: "0 máquinas vinculadas" até
  # alguém achar o botão (prova do Daniel Saad, 07/10/2026: chave às 13:45, times logados às 13:29).
  replayed=0
  if nb_configured "$contest" && [[ "$(conf_value "$contest" NUTELLA_BIND)" != 0 ]] \
     && jq -e '(has("key") and (.key // "") != "") or .bind == true or has("images")' >/dev/null 2>&1 <<<"$body" \
     && [[ -s "$cdir/var/access.log" ]]; then
    source "$_LIBDIR/nutella-bind.sh"
    qf="$(mktemp)"; replayed="$(nb_bind_replay_lines "$contest" "$qf")"; replayed="${replayed:-0}"
    if (( replayed > 0 )); then
      cat "$qf" >> "$cdir/var/nutella-bind.queue"
      if [[ "${MOJ_JOBS_SYNC:-0}" == 1 ]]; then nb_bind_drain "$contest"; else nb_bind_drain_bg "$contest"; fi
    fi
    rm -f "$qf"
  fi
  audit_log_to "$contest" nutella-config "url=$([[ -n "$url" ]] && echo sim || echo nao) key=$(jq -r 'if has("key") then (if .key == "" then "removida" else "gravada" end) else "mantida" end' <<<"$body") replay=$replayed"
  ok_json '{saved:true, configured:$c, key_kind:$kk, bindings_replayed:$r}' --argjson c "$(nb_configured "$contest" && echo true || echo false)" \
    --arg kk "$(nb_key_kind "$contest")" --argjson r "$replayed"
  ;;
collect)
  is_admin || fail 403 "Apenas o admin do contest" "admin_required"
  nb_configured "$contest" || fail 409 "Integração não configurada (grave a chave primeiro)" "not_configured"
  runner="$_DIR/../../score/nutella-gen.sh"
  [[ -f "$runner" ]] || fail 500 "coletor ausente" "runner_missing"
  jq -cn --argjson t "$EPOCHSECONDS" '{running:true, phase:"enfileirada", updated_at:$t}' > "$STF" 2>/dev/null
  # destacado, com os redirects NO SETSID (molde owner_rename_bg): um `nohup … &` herdava o socket do
  # CGI e, sob o fcgiwrap, o cliente podia ficar esperando a coleta. O gen tem flock próprio.
  ( setsid env CONTESTSDIR="$CONTESTSDIR" RUNDIR="${RUNDIR:-}" bash "$runner" "$contest" </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  audit_log_to "$contest" nutella-collect "started"
  ok_json '{started:true}'
  ;;
push-roster)
  is_admin || fail 403 "Apenas o admin do contest" "admin_required"
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  [[ -s "$CACHE" ]] || fail 409 "Rode a coleta primeiro (o mapa sede→imagem vem dela)" "no_cache"
  force="$(jq -r '.force // false' <<<"$body")"
  pushed=0; failed=0; kept=0; empty='[]'
  # os times de cada imagem = os da SEDE (regra única, lib/regions.sh: sede do cache = nome do nó) ∪ os do cache que
  # são conta do contest. Antes só o cache — que antes da prova (roster do serviço vazio, ninguém logado) não tinha
  # time nenhum: o push mandava roster VAZIO e dizia "enviadas" (auditoria do painel, 03/10/2026)
  declare -F rg_sites_json >/dev/null || source "$_LIBDIR/regions.sh"
  _rsj="$(mktemp)"; rg_sites_json "$contest" "$_rsj" 2>/dev/null || printf '{}' > "$_rsj"
  while IFS=$'\t' read -r img; do
    [[ "$img" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    # NÃO atropela roster já povoado (o da Maratona veio do ICPC, com org ids oficiais) —
    # o push é p/ prova FUTURA nascer com a ponte pronta; force:true sobrescreve.
    if [[ "$force" != true ]]; then
      r="$(nb_curl "$contest" GET "/site-images/$img/roster")"
      if [[ "$(nb_status "$r")" == 200 ]] && jq -e '(.roster // []) | length > 0' <<<"$(nb_body "$r")" >/dev/null 2>&1; then
        kept=$((kept+1)); continue
      fi
    fi
    # roster do STORE: os times da sede desta imagem (user_id = login MOJ),
    # enriquecido com nome/univ/bandeira do account.json de cada time
    bf="$(mktemp)"
    : > "$bf.rows"
    while IFS= read -r lg; do
      af="$(account_file "$contest" "$lg")"
      [[ -f "$af" ]] || continue
      jq -c --arg l "$lg" '{user_id: $l,
        name: ((.team.name // .fullname // $l) | tostring),
        display_name: (((.team.univ_short // "") | if . == "" then "" else "[" + . + "] " end)
                       + ((.team.name // .fullname // $l) | tostring)),
        organization: {id: "", name: (.team.univ_full // .team.univ_short // "")},
        country: ((.team.flag // "") | ascii_upcase | (split("-") | .[0]))}' "$af" >> "$bf.rows" 2>/dev/null
    done < <({ jq -r --arg img "$img" '.sedes[] | select(.id == $img) | (.teams // [])[]?' "$CACHE" 2>/dev/null
               jq -r --slurpfile st "$_rsj" --arg img "$img" '(first(.sedes[] | select(.id == $img) | .name) // "") as $n
                 | select($n != "") | $st[0] | to_entries[] | select(.value == $n) | .key' "$CACHE" 2>/dev/null; } | sort -u)
    # sede sem time nenhum: NÃO manda roster vazio (apagaria o do serviço) — vai p/ `empty`, a tela diz
    if [[ ! -s "$bf.rows" ]]; then
      empty="$(jq -c --arg i "$img" '. + [$i]' <<<"$empty")"; rm -f "$bf" "$bf.rows"; continue
    fi
    jq -cs '{roster: .}' "$bf.rows" > "$bf" 2>/dev/null
    r="$(nb_curl "$contest" PUT "/site-images/$img/roster" "$bf")"
    if [[ "$(nb_status "$r")" == 2* ]]; then pushed=$((pushed+1)); else failed=$((failed+1)); fi
    rm -f "$bf" "$bf.rows"
  done < <(jq -r '.sedes[].id' "$CACHE" 2>/dev/null)
  rm -f "$_rsj"
  audit_log_to "$contest" nutella-push-roster "pushed=$pushed kept=$kept failed=$failed empty=$(jq -r 'length' <<<"$empty")"
  ok_json '{pushed:$p, kept:$k, failed:$f, empty:$e}' --argjson p "$pushed" --argjson k "$kept" --argjson f "$failed" --argjson e "$empty"
  ;;
webhooks-install)
  is_admin || fail 403 "Apenas o admin do contest" "admin_required"
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  remove="$(jq -r '.remove // false' <<<"$body")"
  base="$(jq -r '.base_url // ""' <<<"$body")"; base="${base%/}"
  if [[ -z "$base" ]]; then
    # pelo subdomínio do contest a rota /hooks é barrada (isolamento): aí a URL base tem de vir no pedido
    [[ -z "${CONTEST_HOST:-}" && -n "${HTTP_HOST:-}" ]] || fail 422 "Informe base_url (a URL pública do MOJ, fora do subdomínio do contest)" "base_url_required"
    base="https://${HTTP_HOST}"
  fi
  [[ "$base" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]{1,5})?$ ]] || fail 422 "base_url inválida" "base_url_invalid"
  hook="$base/api/v1/hooks/nutella?contest=$contest"
  mapfile -t _hs < <({ jq -r '.sedes[]?.id // empty' "$CACHE" 2>/dev/null; nb_images "$contest"; jq -r '.images[]? // empty' <<<"$(nb_whoami "$contest")" 2>/dev/null; } | sort -u)
  (( ${#_hs[@]} )) || fail 409 "Sem sedes: colete uma vez ou informe as site-images do evento" "no_sites"
  secf="$cdir/secrets/nutella-webhook.secret"; idf="$cdir/var/nutella-webhooks.json"
  ids='{}'; [[ -s "$idf" ]] && ids="$(cat "$idf")"; jq -e 'type == "object"' <<<"$ids" >/dev/null 2>&1 || ids='{}'
  if [[ "$remove" != true && ! -s "$secf" ]]; then
    mkdir -p "$cdir/secrets"; chmod 700 "$cdir/secrets" 2>/dev/null
    ( umask 077; LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 48 > "$secf.tmp"; printf '\n' >> "$secf.tmp" ) && mv -f "$secf.tmp" "$secf"
  fi
  okn=0; badn=0; res='{}'
  # WEBHOOK POR ENTRADA (NutellaBoot ≥ 21/09/2026): `POST …/webhooks {url, secret, events}` cria (201) ou, com a
  # MESMA url do mesmo dono, atualiza (200, `created:false`, mesmo id); `DELETE …/webhooks/{id}` remove SÓ o nosso.
  # Chave de serviço precisa de `webhooks:write` e vê só os seus — o webhook alheio da sede nem aparece, e o
  # `force` de antes (quando o PUT substituía a lista inteira) deixou de existir. Os ids ficam em
  # var/nutella-webhooks.json {imagem: id} p/ a remoção. O segredo entra por --rawfile: nunca em argv.
  bf="$(umask 077; mktemp)"
  for _t in "${_hs[@]}"; do
    [[ "$_t" =~ ^[A-Za-z0-9._-]+$ ]] || continue
    if [[ "$remove" == true ]]; then
      wid="$(jq -r --arg k "$_t" '.[$k] // ""' <<<"$ids")"
      if [[ -z "$wid" ]]; then res="$(jq -c --arg k "$_t" '.[$k] = {status: 0, note: "não instalado"}' <<<"$res")"; continue; fi
      [[ "$wid" =~ ^[A-Za-z0-9_-]{1,64}$ ]] || continue
      r="$(nb_curl "$contest" DELETE "/site-images/$_t/webhooks/$wid")"; st="$(nb_status "$r")"
      if [[ "$st" == 204 || "$st" == 404 ]]; then okn=$((okn+1)); ids="$(jq -c --arg k "$_t" 'del(.[$k])' <<<"$ids")"; else badn=$((badn+1)); fi
      res="$(jq -c --arg k "$_t" --argjson s "${st:-0}" '.[$k] = {status: $s}' <<<"$res")"
    else
      jq -cn --rawfile s "$secf" --arg u "$hook" \
        '{url: $u, secret: ($s | gsub("[\\r\\n]"; "")), events: ["alert.raised", "alert.dismissed", "machine.rebooted", "machine.offline", "machine.online"]}' > "$bf"
      r="$(nb_curl "$contest" POST "/site-images/$_t/webhooks" "$bf")"; st="$(nb_status "$r")"
      if [[ "$st" == 2* ]]; then
        okn=$((okn+1)); wid="$(nb_body "$r" | jq -r '.id // ""' 2>/dev/null)"
        [[ "$wid" =~ ^[A-Za-z0-9_-]{1,64}$ ]] && ids="$(jq -c --arg k "$_t" --arg v "$wid" '.[$k] = $v' <<<"$ids")"
        res="$(jq -c --arg k "$_t" --argjson s "$st" --arg id "$wid" '.[$k] = {status: $s, id: $id}' <<<"$res")"
      else
        badn=$((badn+1)); res="$(jq -c --arg k "$_t" --argjson s "${st:-0}" --arg e "$(nb_code "$r")" '.[$k] = {status: $s, error: $e}' <<<"$res")"
      fi
    fi
  done
  rm -f "$bf"
  mkdir -p "$cdir/var"; printf '%s\n' "$ids" > "$idf"
  [[ "$remove" == true && $badn -eq 0 ]] && rm -f "$secf" "$idf"
  audit_log_to "$contest" nutella-webhooks "$([[ "$remove" == true ]] && echo remove || echo install) ok=$okn failed=$badn"
  # instalado só se ALGUMA sede aceitou (com todas recusando não há webhook nenhum, só o segredo guardado)
  ok_json '{installed:(($rm | not) and $o > 0), url:$u, ok:$o, failed:$f, sedes:$r}' --argjson rm "$remove" --arg u "$hook" \
    --argjson o "$okn" --argjson f "$badn" --argjson r "$res"
  ;;
command-status)
  # GET …/commands/{command_id} (≥ 21/09/2026): quem executou (acked), quem ainda não (pending) e quem deixou
  # caducar (expired). Mesmo gate de sede do `command` p/ staff (é leitura, mas de uma ordem: fail-closed).
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  img="$(jq -r '.image // ""' <<<"$body")"; cid="$(jq -r '.command_id // ""' <<<"$body")"
  [[ "$img" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail 422 "image inválida" "image_invalid"
  [[ "$cid" =~ ^[A-Za-z0-9_-]{1,64}$ ]] || fail 422 "command_id inválido" "command_id_invalid"
  if ! is_admin; then
    [[ -s "$CACHE" ]] || fail 409 "Sem coleta ainda" "no_cache"
    scope="$(_nb_scope_json)"; [[ "$scope" != null ]] || fail 403 "Defina o escopo de sede do staff" "command_scope_required"
    sede="$(jq -r --arg i "$img" 'first(.sedes[] | select(.id == $i) | .name) // "" | ascii_downcase' "$CACHE" 2>/dev/null)"
    [[ -n "$sede" ]] && jq -e --arg s "$sede" 'index($s) != null' <<<"$scope" >/dev/null 2>&1 || fail 403 "Esta sede não está no seu escopo" "site_forbidden"
  fi
  r="$(nb_curl "$contest" GET "/site-images/$img/commands/$cid")"; st="$(nb_status "$r")"
  [[ "$st" == 200 ]] || fail 502 "nutellaboot: $(nb_code "$r" | sed 's/^$/HTTP '"$st"'/')" "upstream_error"
  ok_json_slurp '{status: ($u[0] | {command_id, command, created_at, expires_at, machines, summary, targets: (.targets // [])})}' u "$(nb_body "$r")"
  ;;
push-bindings)
  is_admin || fail 403 "Apenas o admin do contest" "admin_required"
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  [[ -s "$cdir/var/access.log" ]] || fail 409 "Nenhum login registrado ainda" "no_logins"
  source "$_LIBDIR/nutella-bind.sh"
  # REPLAY do access.log pela MESMA fila do login: último login de cada MAC (UA do agente novo),
  # conta de papel fora. O drenador dedupa contra o que já foi publicado e aplica a lista de sedes.
  qf="$(mktemp)"
  nq="$(nb_bind_replay_lines "$contest" "$qf")"; nq="${nq:-0}"
  batch='null'
  if (( nq > 0 )); then
    # LOTE (PUT …/bindings, até 1000 por request) — serviço antigo sem a rota: cai na fila do drenador
    if batch="$(nb_bind_batch "$contest" "$qf")"; then :
    else
      batch='null'; cat "$qf" >> "$cdir/var/nutella-bind.queue"
      if [[ "${MOJ_JOBS_SYNC:-0}" == 1 ]]; then nb_bind_drain "$contest"; else nb_bind_drain_bg "$contest"; fi
    fi
  fi
  rm -f "$qf"
  audit_log_to "$contest" nutella-push-bindings "queued=$nq batch=$batch"
  ok_json '{queued:$q, batch:$b, bind:$bd}' --argjson q "$nq" --argjson b "$batch" --argjson bd "$(_nb_bind_json)"
  ;;
command)
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  op="$(jq -r '.op // ""' <<<"$body")"
  img="$(jq -r '.image // ""' <<<"$body")"
  mac="$(jq -r '.mac // ""' <<<"$body")"
  [[ "$op" =~ ^[a-z0-9_-]{1,40}$ ]] || fail 422 "op inválida" "op_invalid"
  [[ "$img" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail 422 "image inválida" "image_invalid"
  [[ -z "$mac" || "$mac" =~ ^[A-Za-z0-9:-]{1,32}$ ]] || fail 422 "mac inválido" "mac_invalid"
  _nb_cmd_gate "$img"
  _nb_cmd_targets "$img"; targets=("${TARGETS[@]}")
  # op contra o catálogo AO VIVO (da 1ª sede-alvo; o serviço revalida em cada destino)
  r="$(nb_curl "$contest" GET "/site-images/${targets[0]}/commands")"
  [[ "$(nb_status "$r")" == 200 ]] || fail 502 "nutellaboot indisponível (catálogo)" "upstream_error"
  jq -e --arg op "$op" '(.allowed // []) | index($op) != null' <<<"$(nb_body "$r")" >/dev/null 2>&1 \
    || fail 422 "op fora do catálogo da imagem" "op_not_allowed"
  # SHAPE (NutellaBoot 3, conferido na 26tete em 21/09/2026): SEMPRE a rota DA SEDE,
  #   POST /site-images/{i}/commands  {command, target: "all" | [mac,…]}  ->  {command_id, machines}
  # Até então o comando POR MÁQUINA ia a `POST …/machines/{mac}/commands`, que NÃO EXISTE (405:
  # aquele caminho só tem o GET do long-poll da própria máquina), e o de FROTA mandava `{command}`
  # a `POST /commands`, que exige `targets` (400). O mock aceitava qualquer POST e escondeu os dois.
  bf="$(mktemp)"; resf="$(mktemp)"; : > "$resf"; okn=0; badn=0; st=""
  if [[ -n "$mac" ]]; then jq -cn --arg op "$op" --arg m "$mac" '{command: $op, target: [$m]}' > "$bf"
  else                     jq -cn --arg op "$op" '{command: $op, target: "all"}' > "$bf"; fi
  for _t in "${targets[@]}"; do
    r="$(nb_curl "$contest" POST "/site-images/$_t/commands" "$bf")"; st="$(nb_status "$r")"
    if [[ "$st" == 2* ]]; then okn=$((okn+1)); else badn=$((badn+1)); fi
    # a resposta vai INTEIRA, por arquivo (o corpo cortado em 2 KB perdia as listas de disco baixo de uma sede grande, e
    # qualquer corte faria o mesmo num patamar maior: o JSON truncado não se lê). Não há o que proteger com um teto aqui:
    # o nb_curl já trouxe o corpo para a memória (30 s de timeout); o tamanho que sai na resposta é o das listas saneadas
    nb_body "$r" > "$resf.b"
    jq -cn --arg i "$_t" --arg st "$st" --rawfile b "$resf.b" \
      "$_NB_LOWDISK"'{key:$i, value:({status:($st|tonumber? // 0)} + ((try ($b|fromjson) catch null) as $j | if ($j|type)=="object" then $j | {command_id, machines, detail, skipped:(.skipped | _lowdisk), unverified:(.unverified | _lowdisk)} elif ($b | test("\\S")) then {unreadable: true} else {} end) | with_entries(select(.value != null)))}' >> "$resf"
    rm -f "$resf.b"
    audit_log_to "$contest" nutella-command "op=$op image=$_t mac=${mac:-todas} status=$st by=$SESSION_LOGIN"
  done
  rm -f "$bf"
  if (( okn == 0 )); then
    det="$(jq -rs 'map(.value.detail // empty) | first // ""' "$resf" 2>/dev/null)"; rm -f "$resf"
    fail 502 "nutellaboot recusou o comando (HTTP $st)${det:+: $det}" "upstream_error"
  fi
  ok_json_slurp '{sent:true, op:$op, image:$img, mac:$mac, ok:$okn, failed:$badn, sedes:($u | from_entries),
                  upstream:(($u[0].value // null))}' u "$(cat "$resf"; rm -f "$resf")" \
    --arg op "$op" --arg img "$img" --arg mac "$mac" --argjson okn "$okn" --argjson badn "$badn"
  ;;
lock|unlock)
  # a TRAVA DE VERDADE (ver o cabeçalho): mora no servidor do NutellaBoot, não no agente
  nb_configured "$contest" || fail 409 "Integração não configurada" "not_configured"
  img="$(jq -r '.image // ""' <<<"$body")"
  mac="$(jq -r '.mac // ""' <<<"$body")"
  [[ "$img" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || fail 422 "image inválida" "image_invalid"
  [[ -z "$mac" || "$mac" =~ ^[A-Za-z0-9:-]{1,32}$ ]] || fail 422 "mac inválido" "mac_invalid"
  [[ -z "$mac" || "$img" != all ]] || fail 422 "Uma máquina exige a sede dela (image)" "mac_needs_image"
  _nb_cmd_gate "$img"
  _nb_cmd_targets "$img"
  bf="$(mktemp)"; resf="$(mktemp)"; : > "$resf"; okn=0; badn=0; st=""
  printf '{"target":"all"}' > "$bf"
  for _t in "${TARGETS[@]}"; do
    if [[ -n "$mac" ]]; then r="$(nb_curl "$contest" POST "/site-images/$_t/machines/$mac/$action")"
    else                     r="$(nb_curl "$contest" POST "/site-images/$_t/$action" "$bf")"; fi
    st="$(nb_status "$r")"
    if [[ "$st" == 2* ]]; then okn=$((okn+1)); else badn=$((badn+1)); fi
    # a resposta vai INTEIRA, por arquivo (o corpo cortado em 2 KB perdia as listas de disco baixo de uma sede grande, e
    # qualquer corte faria o mesmo num patamar maior: o JSON truncado não se lê). Não há o que proteger com um teto aqui:
    # o nb_curl já trouxe o corpo para a memória (30 s de timeout); o tamanho que sai na resposta é o das listas saneadas
    nb_body "$r" > "$resf.b"
    jq -cn --arg i "$_t" --arg st "$st" --rawfile b "$resf.b" \
      "$_NB_LOWDISK"'{key:$i, value:({status:($st|tonumber? // 0)} + ((try ($b|fromjson) catch null) as $j | if ($j|type)=="object" then $j | {machines, locked, detail, code, skipped:(.skipped | _lowdisk), unverified:(.unverified | _lowdisk)} elif ($b | test("\\S")) then {unreadable: true} else {} end) | with_entries(select(.value != null)))}' >> "$resf"
    rm -f "$resf.b"
    audit_log_to "$contest" "nutella-$action" "image=$_t mac=${mac:-todas} status=$st by=$SESSION_LOGIN"
  done
  rm -f "$bf"
  if (( okn == 0 )); then
    det="$(jq -rs 'map(.value.detail // empty) | first // ""' "$resf" 2>/dev/null)"; rm -f "$resf"
    fail 502 "nutellaboot recusou ($action, HTTP $st)${det:+: $det}" "upstream_error"
  fi
  ok_json_slurp '{sent:true, action:$a, image:$img, mac:$mac, ok:$okn, failed:$badn, sedes:($u | from_entries)}' \
    u "$(cat "$resf"; rm -f "$resf")" --arg a "$action" --arg img "$img" --arg mac "$mac" --argjson okn "$okn" --argjson badn "$badn"
  ;;
*)
  fail 400 "action inválida" "action_invalid"
  ;;
esac
