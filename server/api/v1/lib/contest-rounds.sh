# lib/contest-rounds.sh — RODADAS de um contest (aquecimento → prova oficial).
#
# O MESMO contest roda várias rodadas em sequência: um aquecimento (dress rehearsal) com poucos
# problemas e depois a prova oficial, sem recriar nada — a configuração (contas, senhas, sedes,
# TL, linguagens, pool de juízes, papéis) é justamente o que se quer preservar. Cores de balão
# são config TAMBÉM, mas uma rodada pode ter as SUAS (`colors` no objeto, formato do
# balloons.json, 2026-09-14): ao entrar no ar, rd_apply_obj grava o balloons.json com elas;
# rodada sem `colors` herda o que está em vigor. Para a ativa, o balloons.json é a verdade
# (rd_sync_active espelha, como faz com PROBS).
#
# PRINCÍPIO: a rodada ATIVA continua sendo o `conf` (CONTEST_START/END/FREEZE_TIME/PROBS). Nada
# no caminho quente (placar, gates, daemon, juiz) fica "consciente de rodada" — trocar de rodada
# é ARQUIVAR + ZERAR + REAPONTAR. Tentar filtrar por janela em vez de arquivar quebraria feio:
# a tentativa do aquecimento viraria penalidade da prova (metrics `counted`), o AC do aquecimento
# viraria `first_ac_epoch`, o `tempo = sub_epoch - CONTEST_START` colapsaria tudo no minuto 0 e o
# balão do aquecimento (id = md5(contest+login+cid)) SUPRIMIRIA o da prova.
#
# `rounds.json` é o PLANO; para a rodada ativa o `conf` é a verdade (rd_sync_active espelha
# conf→json antes de qualquer leitura, então editar em ⚙️ Configurações / 📚 Problemas nunca
# divergem do plano).
#
#   contests/<c>/rounds.json                  {version,active,rounds:[…]}
#   contests/<c>/rounds/<slug>/               ARQUIVO da rodada (auditoria posterior)
#     relatorio/                              site estático do report-gen — é o que se SERVE
#     users/<login>/{history,metrics.json,submissions,mojlog,results}
#     review/ print-requests/ clarifications/ news.json news-files/ backups/ jplag/ docs/
#     placar*.txt statistics.cache.json time-overrides.json resources.json
#     access.log login-refused.log admin-audit.log editor-log offline-log submit-origin.log session-events.log
#     nutella-bind.log nutella-macs.tsv
#                                               (CÓPIAS: append-only, precisam continuar)
#     conf.snapshot balloons.json machines.json meta.json
#
# CONFIG que FICA na troca por não estar na lista acima: animeitor.json (a mesa do telão), as medalhas por sede da
# revelação (site-medals.json, lib/medals.sh), regions.json, cohorts.json, registrations.json. O staff-filters.json e os
# templates de docs/ vão com o diretório e VOLTAM (cópia explícita na promoção).
#
# Requer: lib/users.sh, lib/contest-create.sh, lib/print.sh (balões), lib/contest-gate.sh.

rd_file(){       printf '%s/%s/rounds.json' "$CONTESTSDIR" "$1"; }
rd_base(){       printf '%s/%s/rounds'      "$CONTESTSDIR" "$1"; }
rd_archive_dir(){ printf '%s/%s/rounds/%s'  "$CONTESTSDIR" "$1" "$2"; }   # <c> <slug>
# slug: a-z 0-9 - _ (até 32) — vira nome de diretório em rounds/. O regex é LITERAL de
# propósito: em `: "${VAR:=…{0,31}$}"` o primeiro `}` fecha a expansão e o regex sai truncado.
rd_valid_slug(){ [[ "$1" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]]; }

# rd_get <c> -> rounds.json (default coerente se não existir)
rd_get(){
  local f; f="$(rd_file "$1")"
  if [[ -s "$f" ]] && jq -e '.rounds' "$f" >/dev/null 2>&1; then cat "$f"
  else printf '{"version":1,"active":"","rounds":[]}'; fi
}
rd_save(){  # rd_save <c> <json>  (atômico)
  local f; f="$(rd_file "$1")"
  printf '%s\n' "$2" > "$f.tmp" && mv -f "$f.tmp" "$f"
}

# rd_sync_active <c> — espelha a rodada ATIVA do conf para o rounds.json (janela + problemas).
# Sem rodada nenhuma (contest comum), CRIA a rodada implícita "oficial" a partir do conf: assim
# qualquer contest existente ganha rodadas sem migração.
rd_sync_active(){
  local c="$1" j act cs ce fz nm probs
  j="$(rd_get "$c")"
  act="$(jq -r '.active // ""' <<<"$j")"
  eval "$( declare -A ULIMITS 2>/dev/null || true
    . "$CONTESTSDIR/$c/conf" 2>/dev/null
    printf 'cs=%q ce=%q fz=%q nm=%q rs=%q rn=%q' \
      "${CONTEST_START:-0}" "${CONTEST_END:-0}" "${FREEZE_TIME:-0}" \
      "${CONTEST_NAME:-$c}" "${ROUND:-}" "${ROUND_NAME:-}" )"
  [[ -n "$act" ]] || act="${rs:-}"
  if [[ -z "$act" ]]; then                     # contest sem rodadas: adota a corrente como oficial
    act=oficial
    j="$(jq -c --arg s "$act" '.active=$s' <<<"$j")"
  fi
  probs="$(cc_probs_json "$c")"; [[ -n "$probs" ]] || probs='[]'
  # cores da rodada ativa = o balloons.json (ausente/inválido = sem cores próprias)
  local colors='null'
  [[ -s "$CONTESTSDIR/$c/balloons.json" ]] && colors="$(jq -c 'if type=="object" and length>0 then . else null end' "$CONTESTSDIR/$c/balloons.json" 2>/dev/null)"
  [[ -n "$colors" ]] || colors='null'
  jq -c --arg s "$act" --arg dn "${rn:-Prova oficial}" \
     --argjson cs "${cs:-0}" --argjson ce "${ce:-0}" --argjson fz "${fz:-0}" \
     --argjson p "$probs" --argjson cl "$colors" '
     .active = $s
     | .rounds = (if ((.rounds // []) | map(.slug) | index($s)) == null
                  then ((.rounds // []) + [{slug:$s, name:$dn, kind:"official", state:"active"}])
                  else (.rounds // []) end)
     | .rounds = [ .rounds[] | if .slug == $s
         then (. + {state:"active", start:$cs, end:$ce, freeze:$fz, problems:$p}
               | if $cl == null then del(.colors) else .colors = $cl end)
         else . end ]' <<<"$j"
}

# rd_active <c> -> slug da rodada ativa
rd_active(){ rd_sync_active "$1" | jq -r '.active // ""'; }

# rd_round <c> <slug> -> objeto da rodada (vazio se não existe)
rd_round(){ rd_sync_active "$1" | jq -c --arg s "$2" '(.rounds // [])[] | select(.slug == $s)'; }

# rd_next <c> -> slug da PRÓXIMA rodada planejada (a 1ª `pending` na ordem do array)
rd_next(){ rd_sync_active "$1" | jq -r 'first((.rounds // [])[] | select(.state == "pending") | .slug) // ""'; }

# ---------- bloqueadores da promoção -------------------------------------------------------
# rd_jobs_in_flight <c> -> nº de jobs deste contest no spool / fila / atribuídos.
# O daemon lê o conf NO CONSUMO do spool: um job que atravessa a troca usaria o CONTEST_START
# novo (tempo errado), a matriz de auto-veredicto nova, e o `ingest_result` sem a linha
# provisória RECRIA a submissão no history da rodada nova. Por isso a promoção recusa.
rd_jobs_in_flight(){
  local c="$1" n=0 f
  ( set +o noglob; shopt -s nullglob
    for f in "${SPOOLDIR:-$RUNDIR/spool/submissions}/$c:"* \
             "${SPOOLDIR:-$RUNDIR/spool/submissions}/s"*"/$c:"*; do [[ -e "$f" ]] && printf 'x\n'; done
    for f in "${QUEUEDIR:-$RUNDIR/queue}"/*/*.json "${ASSIGNEDDIR:-$RUNDIR/assigned}"/*/*.json; do
      [[ -f "$f" ]] || continue
      [[ "$(jq -r '.contest // ""' "$f" 2>/dev/null)" == "$c" ]] && printf 'x\n'
    done ) | wc -l | tr -d '[:space:]'
}

# rd_review_pending <c> -> nº de itens de correção manual ainda não liberados
rd_review_pending(){
  local d="$CONTESTSDIR/$1/review" n=0
  [[ -d "$d" ]] || { printf 0; return; }
  n="$(find "$d" -maxdepth 1 -name '*.json' -print0 2>/dev/null \
       | xargs -0 -r jq -r 'select((.status // "open") != "released") | "x"' 2>/dev/null | wc -l)"
  printf '%s' "${n//[^0-9]/}"
}

# rd_promote_blockers <c> -> [{code,detail,detail_en,detail_es}] — o checklist que a UI mostra ao vivo
#   (detail = PT, nome de campo legado; `code` é o identificador de máquina — nunca traduza)
rd_promote_blockers(){
  local c="$1" out='[]' n next uf
  # _add <code> <detail_pt> <detail_en> <detail_es>
  _add(){ out="$(jq -c --argjson o "$out" --arg k "$1" --arg d "$2" --arg de "$3" --arg ds "$4" \
    '$o + [{code:$k, detail:$d, detail_en:$de, detail_es:$ds}]' <<<'null')"; }

  next="$(rd_next "$c")"
  [[ -n "$next" ]] || _add no_next_round "nenhuma rodada planejada: crie a próxima antes de promover" \
    "no round planned: create the next one before promoting" \
    "ninguna ronda planificada: crea la siguiente antes de promover"
  # rodada SEM problemas: o rd_apply_obj não mexe no PROBS e os problemas da rodada no ar (o aquecimento) seguiam na
  # "prova" — com "✓ tudo pronto" na tela (auditoria do painel, 03/10/2026). AVISO: o `force` passa (às vezes é isso)
  if [[ -n "$next" ]] && [[ "$(rd_round "$c" "$next" | jq -r '(.problems // []) | length' 2>/dev/null)" == 0 ]]; then
    _add round_no_problems "a rodada \"$next\" não tem problemas: os da rodada no ar continuam valendo — defina a lista em Problemas da rodada, ou marque \"ignorar os bloqueadores\" se é isso mesmo" \
      "round \"$next\" has no problems: the live round's problems stay in force — set the list in Round problems, or tick \"ignore blockers\" if that is what you want" \
      "la ronda \"$next\" no tiene problemas: los de la ronda activa siguen vigentes — define la lista en Problemas de la ronda, o marca \"ignorar los bloqueadores\" si es eso lo que quieres"
  fi

  # (ERA um bloqueador: "USERS_FROM ⇒ arquivar mexeria no store de outro contest". Não mexe —
  #  o arquivamento itera `$cdir/users/*/`, que são os diretórios LOCAIS deste contest, e a
  #  fonte nunca é aberta. O guard impedia justamente o caso real: esquenta com as contas do
  #  treino, aquecimento de dias e depois a prova. O smoke prova que o store do treino sai
  #  intacto da promoção.)

  if declare -F contest_over_for_all >/dev/null && ! contest_over_for_all "$c"; then
    _add round_running "a rodada ativa ainda não terminou (inclusive prorrogações por sede)" \
      "the active round has not ended yet (including per-site extensions)" \
      "la ronda activa aún no terminó (incluidas las prórrogas por sede)"
  fi
  # PROVA OFICIAL já encerrada no ar (TCP 2026, 03/10/2026): promover a partir dela ARQUIVA o resultado da
  # prova e o placar visível volta a zero — o organizador queria só "mostrar o resultado" e promoveu uma
  # rodada extra. AVISO (o `force` passa: prova em dois dias existe), e dá p/ desfazer (rd_undo).
  local _rk; _rk="$(conf_value "$c" ROUND_KIND)"
  if [[ "$_rk" == official || -z "$_rk" ]] && declare -F contest_over_for_all >/dev/null && contest_over_for_all "$c"; then
    _add official_over "a rodada no ar é a PROVA OFICIAL e já terminou: promover arquiva o resultado dela e o placar visível volta a zero — para mostrar o resultado, não promova (desligue o segredo em Regras e publique o relatório); se é mesmo o que quer, marque \"ignorar os bloqueadores\"" \
      "the live round is the OFFICIAL CONTEST and it has ended: promoting archives its result and the visible scoreboard goes back to zero — to show the result, do not promote (turn the secret off in Rules and publish the report); if this is really what you want, tick \"ignore blockers\"" \
      "la ronda activa es la COMPETENCIA OFICIAL y ya terminó: promover archiva su resultado y el marcador visible vuelve a cero — para mostrar el resultado, no promuevas (desactiva el secreto en Reglas y publica el informe); si es realmente lo que quieres, marca \"ignorar los bloqueadores\""
  fi
  # freeze em vigor: promover re-aponta/apaga o FREEZE_TIME = descongela. Só a partir do fim
  # geral + 1 min — e este é DURO (o `force` da promoção não passa por cima; ver rounds.sh).
  local _fz; _fz="$(conf_value "$c" FREEZE_TIME)"; _fz="${_fz//[^0-9]/}"
  if [[ -n "$_fz" ]] && (( _fz > 0 )) && declare -F freeze_release_ok >/dev/null && ! freeze_release_ok "$c"; then
    local _rel; _rel="$(fmt_epoch "$(freeze_release_at "$c")" '%d/%m %H:%M' "$c")"
    _add freeze_locked "o placar está congelado e só pode ser descongelado a partir de $_rel (fim para todas as sedes + 1 min)" \
      "the scoreboard is frozen and can only be unfrozen from $_rel on (end for all sites + 1 min)" \
      "el marcador está congelado y solo puede descongelarse a partir del $_rel (fin para todas las sedes + 1 min)"
  fi
  # problema PRIVADO que o DONO do contest não pode ver na rodada planejada: DURO (o `force` não
  # passa). É a última porta antes de `cc_build_probs` materializar o enunciado do jsons-private —
  # a lista pode ter vindo do spec unificado (create/duplicate) sem passar pelo `rounds problems`.
  # (a lib de problemas não está no prelúdio: carrega aqui — sem isso o `declare -F` falhava em
  #  silêncio e a checagem era pulada no GET/promote)
  declare -F problems_denied_for >/dev/null || source "${BASH_SOURCE[0]%/*}/problems.sh" 2>/dev/null || true
  if [[ -n "$next" ]] && declare -F problems_denied_for >/dev/null; then
    local _pids _den _owner
    _pids="$(jq -c --arg s "$next" '(.rounds // [])[] | select(.slug == $s) | [ (.problems // [])[] | (.bank_id // .problem_id // "") | gsub("/";"#") | select(. != "") ]' <<<"$(rd_get "$c")" 2>/dev/null)"
    if [[ -n "$_pids" && "$_pids" != '[]' ]]; then
      _owner="$(head -1 "$CONTESTSDIR/$c/owner" 2>/dev/null)"
      if _den="$(problems_denied_for "${_owner:-}" "$_pids")"; then
        if [[ -n "$_den" ]]; then
          local _nden; _nden="$(wc -w <<<"$_den")"
          _add problem_denied "a rodada '$next' tem $_nden problema(s) privado(s) que o dono do contest não pode ver — tire-o(s) da rodada" \
            "round '$next' has $_nden private problem(s) the contest owner cannot see — remove them from the round" \
            "la ronda '$next' tiene $_nden problema(s) privado(s) que el dueño de la competencia no puede ver — quítalo(s) de la ronda"
        fi
      else
        _add problem_denied "índice de problemas indisponível — não dá para conferir o acesso aos problemas da rodada" \
          "problem index unavailable — cannot check access to the round's problems" \
          "índice de problemas no disponible — no se puede verificar el acceso a los problemas de la ronda"
      fi
    fi
  fi
  # letra REPETIDA na rodada planejada: DURO (o `force` não passa). O rd_apply_obj grava a janela no
  # conf ANTES do cc_set_probs, então recusar lá dentro deixaria a promoção pela metade — a porta é
  # aqui. A lista pode ter vindo do spec unificado ou de um rounds.json anterior à regra.
  if [[ -n "$next" ]]; then
    declare -F cc_letters_dup >/dev/null || source "${BASH_SOURCE[0]%/*}/contest-create.sh" 2>/dev/null || true
    local _ldup
    _ldup="$(cc_letters_dup "$(jq -c --arg s "$next" '[ (.rounds // [])[] | select(.slug == $s) | (.problems // [])[] ]' <<<"$(rd_get "$c")" 2>/dev/null)" 2>/dev/null)"
    [[ -n "$_ldup" ]] && _add letter_dup "a rodada '$next' tem letra de problema repetida ($_ldup) — renomeie antes de promover" \
      "round '$next' has a repeated problem letter ($_ldup) — rename it before promoting" \
      "la ronda '$next' tiene una letra de problema repetida ($_ldup) — renómbrala antes de promover"
  fi
  n="$(rd_jobs_in_flight "$c")"
  (( n > 0 )) && _add jobs_in_flight "$n job(s) deste contest no spool/fila do juiz — espere drenar" \
    "$n job(s) of this contest in the spool/judge queue — wait for it to drain" \
    "$n job(s) de esta competencia en el spool/cola del juez — espera a que se vacíe"
  n="$(rd_review_pending "$c")"
  (( n > 0 )) && _add review_pending "$n submissão(ões) na correção manual sem veredicto liberado" \
    "$n submission(s) in manual review without a released verdict" \
    "$n envío(s) en revisión manual sin veredicto liberado"
  if declare -F count_pending >/dev/null; then
    n="$(count_pending "$c")"; n="${n//[^0-9]/}"
    (( ${n:-0} > 0 )) && _add pending_verdicts "${n} submissão(ões) ainda sem veredicto no history" \
      "${n} submission(s) still without a verdict in the history" \
      "${n} envío(s) aún sin veredicto en el history"
  fi
  if declare -F daemon_judged_alive >/dev/null && ! daemon_judged_alive; then
    _add judged_down "o daemon de julgamento não está vivo — nada drenaria a fila" \
      "the judging daemon is not alive — nothing would drain the queue" \
      "el daemon de evaluación no está vivo — nada vaciaría la cola"
  fi
  printf '%s' "$out"
}

# ---------- aplicar uma rodada ao conf ------------------------------------------------------
# rd_apply <c> <slug> — grava janela + PROBS + ROUND/ROUND_NAME da rodada no conf.
# CC_KEEP_STATEMENTS=1: não deixa o cc_build_probs re-baixar o enunciado do banco por cima do
# que o admin subiu à mão (o caderno final da prova!).
rd_apply(){
  local c="$1" s="$2" r
  r="$(rd_round "$c" "$s")"; [[ -n "$r" ]] || return 1
  rd_apply_obj "$c" "$r"
}

# rd_apply_obj <c> <round-json> — a versão que recebe o OBJETO. Editar a rodada ATIVA tem de
# passar por aqui: `rd_apply <slug>` releria a rodada com `rd_round`, que passa pelo
# rd_sync_active e RE-ESPELHA a janela do conf por cima — a edição virava no-op.
rd_apply_obj(){
  local c="$1" r="$2" probs cs ce fz nm s
  [[ -n "$r" ]] || return 1
  s="$(jq -r '.slug // ""' <<<"$r")"; [[ -n "$s" ]] || return 1
  cs="$(jq -r '.start // 0' <<<"$r")"; ce="$(jq -r '.end // 0' <<<"$r")"
  fz="$(jq -r '.freeze // 0' <<<"$r")"; nm="$(jq -r '.name // .slug' <<<"$r")"
  probs="$(jq -c '.problems // []' <<<"$r")"
  cc_set_conf_var "$c" CONTEST_START "$cs"
  cc_set_conf_var "$c" CONTEST_END   "$ce"
  if [[ "$fz" =~ ^[0-9]+$ && "$fz" -gt 0 ]]; then cc_set_conf_var "$c" FREEZE_TIME "$fz"
  else cc_del_conf_var "$c" FREEZE_TIME; fi
  cc_set_conf_var "$c" ROUND "$s"
  cc_set_conf_var "$c" ROUND_NAME "$nm"
  cc_set_conf_var "$c" ROUND_KIND "$(jq -r '.kind // "official"' <<<"$r")"
  if [[ "$probs" != '[]' ]]; then
    CC_KEEP_STATEMENTS=1 cc_set_probs "$c" "$probs" || return 1
    # a rodada nova tem OUTRA lista de problemas: derruba o cache de /contest/problems
    touch "$CONTESTSDIR/$c/var/.problems-dirty" 2>/dev/null
  fi
  # cores de balão da rodada: só quando ela TEM cores próprias (sem `colors` = herda as em vigor)
  local colors; colors="$(jq -c '.colors // empty' <<<"$r")"
  if [[ -n "$colors" && "$colors" != null ]]; then
    cc_balloons_write "$c" "$colors" || return 1
  fi
  return 0
}

# ---------- mapa de máquinas (IP + UA) ------------------------------------------------------
# É no aquecimento que os times ligam as máquinas de verdade — então é ali que se descobre, por
# IP e UA, de onde vem cada time. Fonte: contests/<c>/var/access.log (TSV epoch login ip ua_b64,
# escritor único em handlers/auth/login.sh), recortado pela JANELA da rodada. Nada novo a capturar.
# rd_machines <c> [<slug>] -> {window, by_login:[…], by_ip:[…], uas:[…], ua_suggestion}
rd_machines(){
  local c="$1" s="${2:-}" r cs ce log prev stored
  [[ -n "$s" ]] || s="$(rd_active "$c")"
  r="$(rd_round "$c" "$s")"; [[ -n "$r" ]] || r='{}'
  # rodada ARQUIVADA: o machines.json gravado na promoção É o artefato de auditoria (foi medido
  # com o log e a janela vivos). Só recomputa se ele não existir (arquivo antigo).
  stored="$(rd_archive_dir "$c" "$s")/machines.json"
  if [[ "$(jq -r '.state // ""' <<<"$r")" == archived && -s "$stored" ]] \
     && jq -e '(.by_login | length) > 0' "$stored" >/dev/null 2>&1; then
    cat "$stored"; return 0
  fi
  cs="$(jq -r '.start // 0' <<<"$r")"; ce="$(jq -r '.end // 0' <<<"$r")"
  [[ "$cs" =~ ^[0-9]+$ ]] || cs=0; [[ "$ce" =~ ^[0-9]+$ ]] || ce=0
  (( ce > 0 )) || ce=$EPOCHSECONDS
  # os logins contam desde a ABERTURA do login da rodada, não do início: quem loga às 13:29 numa prova das 13:30
  # usa essa sessão a prova inteira — cortar no início escondia o time do mapa (Daniel Saad, 07/10/2026: "5
  # logados, só aparecem 3"). Abertura = LOGIN_START_TIME (rodada ativa) ou, sem ela, 6 h antes (a mesma
  # pré-janela das Anomalias); nunca antes do fim da rodada anterior.
  local ws lst pe
  ws=$(( cs > 21600 ? cs - 21600 : 0 ))
  if [[ "$s" == "$(rd_active "$c")" ]]; then
    lst="$(conf_value "$c" LOGIN_START_TIME)"; lst="${lst//[^0-9]/}"
    [[ -n "$lst" ]] && (( lst > 0 && lst < cs )) && ws=$lst
  fi
  pe="$(rd_sync_active "$c" | jq -r --arg s "$s" --argjson cs "$cs" \
        '[ (.rounds // [])[] | select(.slug != $s) | (.end // 0) | select(. > 0 and . <= $cs) ] | max // 0' 2>/dev/null)"
  [[ "$pe" =~ ^[0-9]+$ ]] && (( pe > ws )) && ws=$pe
  (( cs > 0 )) || ws=0
  log="$CONTESTSDIR/$c/var/access.log"
  # arquivada: usa o access.log copiado no arquivo (o vivo segue crescendo com a rodada nova)
  [[ "$(jq -r '.state // ""' <<<"$r")" == archived && -s "$(rd_archive_dir "$c" "$s")/access.log" ]] \
    && log="$(rd_archive_dir "$c" "$s")/access.log"

  local tmpj; tmpj="$(mktemp)" || return 1
  # TSV -> NDJSON só das linhas na janela (awk: nada de jq por linha)
  if [[ -s "$log" ]]; then
    awk -F'\t' -v a="$ws" -v b="$ce" 'NF>=3 && $1+0>=a && $1+0<=b {
        gsub(/"/,"",$2); gsub(/"/,"",$3); gsub(/"/,"",$4)
        printf "{\"t\":%d,\"login\":\"%s\",\"ip\":\"%s\",\"ua64\":\"%s\"}\n", $1, $2, $3, $4 }' \
      "$log" > "$tmpj"
  fi
  # identidade dos times (nome + sede) p/ o painel não mostrar só login.
  # ⚠ UMA varredura (find|xargs jq, login pelo input_filename — molde do sc_cells): o laço
  # antigo fazia jq+basename POR CONTA (2 forks × 2.355 contas = os 21 s da aba no treino,
  # medidos 31/08). Listagem de muitos usuários NUNCA é um processo por conta.
  local tmpu; tmpu="$(mktemp)" || { rm -f "$tmpj"; return 1; }
  local d; d="$(users_dir "$c")"
  find "$d" -mindepth 2 -maxdepth 2 -name account.json -print0 2>/dev/null \
    | xargs -0 -r jq -c '((input_filename | split("/"))[-2]) as $l
        | {key:$l, value:{name:(.fullname // .team.name // $l), region:((.team.region) // "")}}' 2>/dev/null \
    | jq -cs 'from_entries' > "$tmpu"
  [[ -s "$tmpu" ]] || printf '{}' > "$tmpu"
  # a SEDE pela regra única (gravada ou pela regex — lib/regions.sh), não só a gravada
  declare -F rg_sites_json >/dev/null || source "${_LIBDIR:-${BASH_SOURCE[0]%/*}}/regions.sh"
  if rg_sites_json "$c" "$tmpu.sites" 2>/dev/null; then
    jq -c --slurpfile S "$tmpu.sites" 'with_entries(.value.region = ($S[0][.key] // .value.region))' "$tmpu" > "$tmpu.2" \
      && mv -f "$tmpu.2" "$tmpu"
  fi
  rm -f "$tmpu.sites"

  # rodada anterior (a última arquivada) p/ marcar quem MUDOU de máquina
  prev="$(rd_sync_active "$c" | jq -r --arg s "$s" \
      'last((.rounds // [])[] | select(.state == "archived" and .slug != $s) | .slug) // ""')"
  local tmpp; tmpp="$(mktemp)"; printf '{}' > "$tmpp"
  if [[ -n "$prev" && -s "$(rd_archive_dir "$c" "$prev")/machines.json" ]]; then
    jq -c '[ (.by_login // [])[] | {key:.login, value:{ips:(.ips // []), uas:(.uas // [])}} ] | from_entries' \
      "$(rd_archive_dir "$c" "$prev")/machines.json" > "$tmpp" 2>/dev/null || printf '{}' > "$tmpp"
  fi

  # UA ESPERADO por time (gate de navegador por sede): resolvido em LOTE — ver lib/ua-gate.sh.
  # É o que deixa o painel de Máquinas mostrar "esperado × visto" e consertar a sala no
  # aquecimento, antes de o gate barrar alguém na prova.
  local tmpe; tmpe="$(mktemp)"; printf '{}' > "$tmpe"
  if declare -F ug_expected_map >/dev/null; then
    ug_expected_map "$c" "$(jq -sc '[.[].login] | unique' "$tmpj" 2>/dev/null || echo '[]')" > "$tmpe" 2>/dev/null \
      || printf '{}' > "$tmpe"
    [[ -s "$tmpe" ]] || printf '{}' > "$tmpe"
  fi
  jq -sc --slurpfile users "$tmpu" --slurpfile prev "$tmpp" --slurpfile exp "$tmpe" \
     --arg round "$s" --arg prev_round "$prev" --argjson cs "$cs" --argjson ce "$ce" --argjson ws "$ws" '
    ($users[0] // {}) as $U | ($prev[0] // {}) as $P | ($exp[0] // {}) as $E
    # UA decodificado UMA vez por valor único (eram ~179 únicos re-decodificados por login)
    | ([ .[] | .ua64 ] | unique | map({key:., value:(. | @base64d | ascii_downcase)}) | from_entries) as $DEC
    | (group_by(.login) | map({
        login: .[0].login,
        name:  (($U[.[0].login].name) // .[0].login),
        region:(($U[.[0].login].region) // ""),
        logins: length,
        first: (map(.t) | min), last: (map(.t) | max),
        ips: (map(.ip) | unique),
        uas: (map(.ua64) | unique),
        pairs: (group_by(.ip + "|" + .ua64) | map({ip:.[0].ip, ua64:.[0].ua64,
                 n:length, first:(map(.t)|min), last:(map(.t)|max)}))
      })) as $BY
    | ($BY | map(.login as $l | . + {
        ua_expected: ($E[$l] // ""),
        # o time casa o esperado se TODOS os UAs vistos contêm a substring (case-insensitive): com o gate em
        # observe, um login de casa ao lado do da imagem ficava escondido atrás do ✓ (auditoria, 03/10/2026);
        # ua_any = ALGUM casa (a tela diz "parte fora do padrão")
        ua_match: (($E[$l] // "") == "" or
                   all(.uas[]; ($DEC[.] // "")
                       | contains(($E[$l] // "") | ascii_downcase))),
        ua_any: (($E[$l] // "") == "" or
                 any(.uas[]; ($DEC[.] // "")
                     | contains(($E[$l] // "") | ascii_downcase))),
        multi_ip: ((.ips|length) > 1),
        changed: ( ($P[$l] != null) and
                   (((.ips - ($P[$l].ips // [])) | length) > 0 or
                    ((.uas - ($P[$l].uas // [])) | length) > 0) )
      })) as $BY2
    # por-IP em UMA passada (group_by): o mapa antigo era O(IPs × logins) — 1.215 × 2.169
    # ≈ 2,6 M seleções, os ~3 s que sobravam na aba (medido 31/08)
    | (group_by(.ip) | map({ip: .[0].ip, logins: (map(.login) | unique)})
       | map(. + {shared: ((.logins|length) > 1)})) as $BYIP
    | { round: $round, prev_round: $prev_round, window: {start:$cs, end:$ce, logins_from:$ws},
        by_login: ($BY2 | sort_by(.name)),
        by_ip: $BYIP,
        uas: ([ .[] | .ua64 ] | unique | map({ua64:., n:0})),
        totals: { logins: ($BY2|length), ips: ($BYIP|length),
                  changed: ([$BY2[] | select(.changed)] | length),
                  shared_ips: ([$BYIP[] | select(.shared)] | length),
                  ua_mismatch: ([$BY2[] | select(.ua_match == false)] | length) } }' "$tmpj"
  rm -f "$tmpj" "$tmpu" "$tmpp" "$tmpe"
}

# ---------- promoção -----------------------------------------------------------------------
# rd_promote <c> <to-slug> <by> — arquiva a rodada ativa e coloca a próxima no ar.
# ORDEM IMPORTA: o relatório estático sai ANTES de qualquer mv (ele lê o estado vivo).
# Ecoa {from,to,archived:{…}} em caso de sucesso.
rd_promote(){
  local c="$1" to="$2" by="${3:-}" from ad cdir="$CONTESTSDIR/$1"
  from="$(rd_active "$c")"
  [[ -n "$from" && -n "$to" && "$from" != "$to" ]] || return 1
  rd_valid_slug "$from" && rd_valid_slug "$to" || return 1
  ad="$(rd_archive_dir "$c" "$from")"
  [[ -e "$ad" ]] && return 2                          # já arquivado: nunca sobrescreve auditoria
  # A rodada que sai é fotografada AQUI, antes de qualquer escrita no conf: depois do rd_apply o
  # espelho conf→json (rd_sync_active) carimbaria a janela da rodada NOVA sobre ela — e o arquivo
  # (e o mapa de máquinas, que recorta o access.log pela janela) sairia com a janela errada.
  local from_obj; from_obj="$(rd_round "$c" "$from")"
  [[ -n "$from_obj" ]] || return 1
  mkdir -p "$ad" || return 1

  # 1. fecha o livro de balões e refaz os derivados, p/ o relatório sair coerente
  declare -F pr_reconcile_balloons >/dev/null && pr_reconcile_balloons "$c" >/dev/null 2>&1 || true
  bash "${SCOREDIR:-$_DIR/../../score}/build.sh" "$c" >/dev/null 2>&1 || true
  bash "${SCOREDIR:-$_DIR/../../score}/stats-gen.sh" "$c" >/dev/null 2>&1 || true

  # 2. relatório estático da rodada (é o que fica SERVÍVEL depois) — antes de mover nada
  bash "${SCOREDIR:-$_DIR/../../score}/report-gen.sh" "$c" "$ad/relatorio" \
    >/dev/null 2>"$cdir/var/round-report.err" || true

  # 3. contagens + mapa de máquinas ANTES do reset (dependem do estado vivo)
  local nusers nsubs
  nusers="$(list_users "$c" | wc -l | tr -d '[:space:]')"
  nsubs="$( ( set +o noglob; shopt -s nullglob; cat "$cdir"/users/*/history 2>/dev/null ) | wc -l | tr -d '[:space:]')"
  rd_machines "$c" "$from" > "$ad/machines.json" 2>/dev/null || printf '{}' > "$ad/machines.json"
  cp -f "$cdir/conf" "$ad/conf.snapshot" 2>/dev/null || true
  [[ -s "$cdir/balloons.json" ]] && cp -f "$cdir/balloons.json" "$ad/balloons.json" 2>/dev/null   # cores que a rodada usou
  # meta.json: o arquivo tem de se explicar sozinho quando alguém abrir o tar.gz meses depois
  jq -cn --arg c "$c" --argjson r "$from_obj" --arg by "$by" \
     --argjson at "$EPOCHSECONDS" --argjson nu "${nusers:-0}" --argjson ns "${nsubs:-0}" \
     --argjson rep "$([[ -s "$ad/relatorio/index.html" ]] && printf true || printf false)" \
     '{contest:$c, round:($r.slug), name:($r.name), kind:($r.kind),
       start:($r.start), end:($r.end), freeze:($r.freeze // 0),
       promoted_at:$at, promoted_by:$by, users:$nu, submissions:$ns, report:$rep,
       note:"arquivo da rodada: relatorio/ é o site estático (sem código-fonte); users/ tem o bruto"}' \
     > "$ad/meta.json" 2>/dev/null || true

  # 4. dados de rodada: MOVE (mesmo filesystem). Config fica onde está.
  local d u
  mkdir -p "$ad/users"
  ( set +o noglob; shopt -s nullglob
    for d in "$cdir"/users/*/; do
      u="$(basename "$d")"
      mkdir -p "$ad/users/$u"
      for x in history metrics.json submissions mojlog results; do
        [[ -e "$d$x" ]] && mv -f "$d$x" "$ad/users/$u/$x" 2>/dev/null
      done
      # store vazio de volta (o daemon e o submit esperam os dirs prontos)
      mkdir -p "$d/submissions" "$d/mojlog" "$d/results"; : > "$d/history"
    done )
  for x in review clarifications news-files backups jplag docs; do
    [[ -e "$cdir/$x" ]] && mv -f "$cdir/$x" "$ad/$x" 2>/dev/null
  done
  for x in news.json resources.json time-overrides.json; do
    [[ -e "$cdir/$x" ]] && mv -f "$cdir/$x" "$ad/$x" 2>/dev/null
  done
  # print-requests: PRESERVA o staff-filters.json (é config: o escopo de cada sede)
  if [[ -d "$cdir/print-requests" ]]; then
    mv -f "$cdir/print-requests" "$ad/print-requests" 2>/dev/null
    mkdir -p "$cdir/print-requests"
    [[ -f "$ad/print-requests/staff-filters.json" ]] \
      && cp -f "$ad/print-requests/staff-filters.json" "$cdir/print-requests/staff-filters.json"
  fi
  # docs: templates e capa são CONFIG — voltam; os PDFs gerados ficam no arquivo
  if [[ -d "$ad/docs" ]]; then
    mkdir -p "$cdir/docs"
    ( set +o noglob; shopt -s nullglob
      # o PDF ENVIADO do INFO SHEET (o ambiente não muda entre rodadas) e o logo do cabeçalho são config: voltam
      # (2026-09-14). O caderno, a folha de TL e o editorial ENVIADOS são da rodada (os problemas mudam): ficam no
      # arquivo — voltar fazia o caderno do aquecimento valer na prova, porque o enviado vence o gerado (auditoria do
      # painel, 03/10/2026)
      for f in "$ad/docs"/*.md "$ad/docs"/cover.*.pdf "$ad/docs"/info-sheet.*.uploaded.pdf "$ad/docs"/header-logo.png; do cp -f "$f" "$cdir/docs/" 2>/dev/null; done )
    [[ -f "$ad/docs/config.json" ]] && jq -c 'del(.published)' "$ad/docs/config.json" \
      > "$cdir/docs/config.json" 2>/dev/null
  fi
  # placar/estatística da rodada: MOVE (viram o retrato). placar-custom.txt é ENTRADA humana: fica.
  # Os placares POR VISÃO (coortes com ranking próprio: times × individual, convidados) entram
  # junto — sem eles o arquivo da rodada perde justamente os placares separados.
  for x in placar.txt placar-full.txt statistics.cache.json; do
    [[ -e "$cdir/var/$x" ]] && mv -f "$cdir/var/$x" "$ad/$x" 2>/dev/null
  done
  ( set +o noglob; shopt -s nullglob
    for f in "$cdir"/var/placar-view-*.txt; do mv -f "$f" "$ad/${f##*/}" 2>/dev/null; done )
  # append-only: COPIA (a trilha do contest precisa continuar; o access.log é a fonte do
  # mapa de máquinas e tem de atravessar as rodadas)
  # (nutella-bind.log/nutella-macs.tsv: o elo máquina↔time publicado no nutellaboot — a máquina do time
  # é a mesma no aquecimento e na prova, então o estado CONTINUA e a rodada guarda a cópia)
  for x in access.log login-refused.log admin-audit.log editor-log offline-log submit-origin.log session-events.log nutella-bind.log nutella-macs.tsv; do
    [[ -e "$cdir/var/$x" ]] && cp -f "$cdir/var/$x" "$ad/$x" 2>/dev/null
  done
  rm -f "$cdir/var/.metrics-stamp" "$cdir/var/.pending-count" "$cdir/var/round-report.err" 2>/dev/null

  # 5. rodada nova no ar
  rd_apply "$c" "$to" || return 1
  touch "$cdir/var/.score-dirty" 2>/dev/null || true

  # 6. rounds.json: arquiva a anterior (com as contagens) e ativa a nova
  # `rd_get` (cru), NÃO rd_sync_active: o espelho só é correto DEPOIS que .active aponta p/ a
  # rodada nova. A entrada da rodada que saiu vem do retrato tirado no começo.
  local j
  j="$(rd_get "$c")"
  j="$(jq -c --arg f "$from" --arg t "$to" --arg by "$by" --argjson at "$EPOCHSECONDS" \
        --argjson nu "${nusers:-0}" --argjson ns "${nsubs:-0}" --argjson fo "$from_obj" '
        .active = $t
        | .rounds = [ .rounds[]
            | if .slug == $f then ($fo + {state:"archived", promoted_at:$at, promoted_by:$by,
                                        published:(.published // false),
                                        stats:{users:$nu, submissions:$ns}})
              elif .slug == $t then (. + {state:"active"})
              else . end ]' <<<"$j")"
  rd_save "$c" "$j"

  jq -cn --arg f "$from" --arg t "$to" --argjson nu "${nusers:-0}" --argjson ns "${nsubs:-0}" \
    '{from:$f, to:$t, archived:{users:$nu, submissions:$ns}}'
}

# ---------- DESFAZER a última promoção ------------------------------------------------------
# TCP 2026 (03/10/2026): o organizador criou uma rodada "extra" depois da prova oficial e a PROMOVEU — a
# promoção arquivou o resultado da oficial e zerou o placar, e voltar exigiu o MOJ mexer à mão no servidor.
# Desfazer é o INVERSO exato do rd_promote, para a ÚLTIMA promoção e só enquanto a rodada que entrou no ar
# não teve NENHUMA atividade (submissão, clarification, impressão, aviso, revisão…): aí o arquivo é a
# verdade inteira e nada se mistura. A rodada desfeita volta a PLANEJADA (não some do plano); o que sobra
# do arquivo (relatório gerado, cópias de log, meta) e o que a rodada vazia tinha (placar zerado, docs
# copiados) vão p/ rounds/.desfeitas/<rodada>-<quando>/ — o dot-dir fica fora dos globs `rounds/*` (o
# arquivo da rodada com o mesmo slug impediria a PRÓXIMA promoção: o rd_promote nunca sobrescreve arquivo).

# rd_undo_info <c> -> {from, to, possible, blockers:[{code,detail,detail_en,detail_es}]} — `from` = a
# arquivada mais recente (maior promoted_at, com arquivo no disco); `to` = a ativa.
rd_undo_info(){
  local c="$1" cdir="$CONTESTSDIR/$1" j from to out='[]' n x
  _uadd(){ out="$(jq -c --argjson o "$out" --arg k "$1" --arg d "$2" --arg de "$3" --arg ds "$4" \
    '$o + [{code:$k, detail:$d, detail_en:$de, detail_es:$ds}]' <<<'null')"; }
  j="$(rd_sync_active "$c")"; to="$(jq -r '.active // ""' <<<"$j")"
  from="$(jq -r '[ (.rounds // [])[] | select(.state == "archived" and (.promoted_at // 0) > 0) ] | max_by(.promoted_at) | .slug // ""' <<<"$j")"
  if [[ -z "$from" || ! -d "$(rd_archive_dir "$c" "$from")/users" ]]; then
    _uadd no_promotion "nenhuma promoção para desfazer (nenhuma rodada arquivada com arquivo no disco)" \
      "no promotion to undo (no archived round with an archive on disk)" \
      "ninguna promoción que deshacer (ninguna ronda archivada con archivo en disco)"
  else
    # ATIVIDADE na rodada no ar: o store vivo tem de estar exatamente como a promoção o deixou
    n="$(find "$cdir/users" -mindepth 2 -maxdepth 2 -name history -size +0 2>/dev/null | wc -l)"
    n=$(( n + $(find "$cdir/users" -mindepth 3 -maxdepth 3 \( -path '*/submissions/*' -o -path '*/results/*' -o -path '*/mojlog/*' \) 2>/dev/null | wc -l) ))
    local what=""
    (( n > 0 )) && what="submissões"
    for x in review clarifications news-files backups jplag news.json resources.json time-overrides.json; do
      [[ -e "$cdir/$x" ]] && what="${what:+$what, }$x"
    done
    if [[ -d "$cdir/print-requests" ]] && find "$cdir/print-requests" -maxdepth 1 -type f \( -name '*.json' -o -name '*.src' -o -name '*.pdf' \) ! -name staff-filters.json 2>/dev/null | grep -q .; then
      what="${what:+$what, }impressões/balões"
    fi
    if [[ -n "$what" ]]; then
      _uadd round_has_activity "a rodada no ar ($to) já tem atividade ($what) — desfazer misturaria as duas rodadas" \
        "the live round ($to) already has activity ($what) — undoing would mix the two rounds" \
        "la ronda activa ($to) ya tiene actividad ($what) — deshacer mezclaría las dos rondas"
    fi
    n="$(rd_jobs_in_flight "$c")"
    (( n > 0 )) && _uadd jobs_in_flight "$n job(s) deste contest no spool/fila do juiz — espere drenar" \
      "$n job(s) of this contest in the spool/judge queue — wait for it to drain" \
      "$n job(s) de esta competencia en el spool/cola del juez — espera a que se vacíe"
  fi
  jq -cn --arg f "$from" --arg t "$to" --argjson b "$out" '{from:$f, to:$t, possible:(($b | length) == 0), blockers:$b}'
}

# rd_undo <c> <quem> -> {restored, pending, users, submissions} ; rc 1 = recusado/falhou (nada mexido
# antes das checagens). O chamador segura o .round.lock (o mesmo da promoção).
rd_undo(){
  local c="$1" by="${2:-}" cdir="$CONTESTSDIR/$1" info from to ad und robj ts
  info="$(rd_undo_info "$c")"
  [[ "$(jq -r .possible <<<"$info")" == true ]] || return 1
  from="$(jq -r .from <<<"$info")"; to="$(jq -r .to <<<"$info")"
  rd_valid_slug "$from" && rd_valid_slug "$to" || return 1
  ad="$(rd_archive_dir "$c" "$from")"
  robj="$(jq -c --arg s "$from" '(.rounds // [])[] | select(.slug == $s)' <<<"$(rd_get "$c")")"
  [[ -n "$robj" ]] || return 1
  ts="$(date +%Y%m%d-%H%M%S)"; und="$(rd_base "$c")/.desfeitas/$to-$ts"
  mkdir -p "$und" || return 1

  # 1. contas: o que a promoção MOVEU volta (o vivo está vazio — conferido no rd_undo_info)
  local d u x nusers=0
  ( set +o noglob; shopt -s nullglob
    for d in "$ad"/users/*/; do
      u="$(basename "$d")"; mkdir -p "$cdir/users/$u"
      for x in history metrics.json submissions mojlog results; do
        [[ -e "$d$x" ]] || continue
        rm -rf "${cdir:?}/users/$u/$x"; mv -f "$d$x" "$cdir/users/$u/$x"
      done
    done ) || return 1
  nusers="$( ( set +o noglob; shopt -s nullglob; for d in "$ad"/users/*/; do echo; done ) | wc -l | tr -d '[:space:]')"
  # 2. dados da rodada (ausentes no vivo — conferido)
  for x in review clarifications news-files backups jplag news.json resources.json time-overrides.json; do
    [[ -e "$ad/$x" ]] && mv -f "$ad/$x" "$cdir/$x"
  done
  # docs: o vivo tem os templates que a promoção copiou de volta (config) — o arquivo é o completo
  if [[ -d "$ad/docs" ]]; then
    [[ -e "$cdir/docs" ]] && mv -f "$cdir/docs" "$und/docs-vivo"
    mv -f "$ad/docs" "$cdir/docs"
  fi
  # print-requests: volta o do arquivo, mas o staff-filters VIVO (config: pode ter sido editado depois) vence
  if [[ -d "$ad/print-requests" ]]; then
    [[ -e "$cdir/print-requests" ]] && mv -f "$cdir/print-requests" "$und/print-requests-vivo"
    mv -f "$ad/print-requests" "$cdir/print-requests"
    [[ -f "$und/print-requests-vivo/staff-filters.json" ]] \
      && cp -f "$und/print-requests-vivo/staff-filters.json" "$cdir/print-requests/staff-filters.json"
  fi
  # 3. placar/estatística da rodada vazia: fora (o build refaz a partir dos metrics devolvidos)
  mkdir -p "$und/var"
  ( set +o noglob; shopt -s nullglob
    for f in "$cdir"/var/placar*.txt "$cdir"/var/placar*.txt.gz "$cdir"/var/statistics.cache.json; do mv -f "$f" "$und/var/" 2>/dev/null; done )
  rm -f "$cdir/var/.metrics-stamp" "$cdir/var/.pending-count" 2>/dev/null
  # 4. a rodada arquivada volta ao conf (janela, problemas, cores, ROUND*) — o mesmo caminho da promoção
  rd_apply_obj "$c" "$robj" || return 1
  touch "$cdir/var/.score-dirty" 2>/dev/null || true
  # 5. rounds.json: a arquivada volta a ativa; a desfeita volta a planejada
  local j; j="$(rd_get "$c")"
  j="$(jq -c --arg f "$from" --arg t "$to" '
        .active = $f
        | .rounds = [ .rounds[]
            | if .slug == $f then (.state = "active" | del(.promoted_at, .promoted_by, .stats) | .published = false)
              elif .slug == $t then (.state = "pending")
              else . end ]' <<<"$j")"
  rd_save "$c" "$j"
  # 6. a sobra do arquivo (relatório, cópias de log, meta, mapa de máquinas) sai de rounds/<slug>: com ela
  #    no lugar a próxima promoção desta rodada seria recusada; o link publicado do relatório da rodada sai junto
  mv -f "$ad" "$und/arquivo-$from"
  [[ -L "$cdir/relatorio-rodadas/$from" ]] && rm -f "$cdir/relatorio-rodadas/$from"
  bash "${SCOREDIR:-$_DIR/../../score}/build.sh" "$c" >/dev/null 2>&1 || true
  local nsubs; nsubs="$( ( set +o noglob; shopt -s nullglob; cat "$cdir"/users/*/history 2>/dev/null ) | wc -l | tr -d '[:space:]')"
  jq -cn --arg f "$from" --arg t "$to" --arg by "$by" --argjson nu "${nusers:-0}" --argjson ns "${nsubs:-0}" --arg und "${und##*/rounds/}" \
    '{restored:$f, pending:$t, users:$nu, submissions:$ns, kept:$und}'
}
