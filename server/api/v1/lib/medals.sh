# lib/medals.sh — MEDALHAS do placar final e da cerimônia de revelação (15/12/2026; decisões do Ribas).
#
# Os números são a ÚLTIMA colocação que recebe cada medalha (a semântica do Animeitor): ouro 4, prata 8, bronze 12 =
# 1º–4º ouro, 5º–8º prata, 9º–12º bronze; empate divide a posição (numberICPC), convidado não recebe. Quem aplica é a
# tela (reveal-model.js `medalOf`, o placar ao vivo); aqui só moram os NÚMEROS, de duas fontes, e nenhuma inventa:
#
#  · placar GERAL — os do placar Geral da mesa do telão (`animeitor.json`, o placar com source {kind:"view",
#    id:"public"}; nome e posição na lista são editáveis, a fonte não). SEM configuração salva (arquivo ausente ou
#    `contests:null`) ou sem esse placar = SEM medalhas. A leitura é do arquivo CRU de propósito: o `an_resolved`
#    preenche 1/2/3 quando falta (é o que vai ao serviço) e ainda deriva os placares (um telao-runs por visão).
#  · por SEDE — `contests/<c>/site-medals.json` = {<nome em minúsculas>: {name, ouro, prata, bronze, by, at}}: a
#    revelação embutida de cada chefe de sede (.cstaff, `scope=mine`) premia pela posição DENTRO da sede com os números
#    dela. O telão (.animeitor/admin) define todas; o chefe ajusta a DELE — e a sede vem da SESSÃO (`staff_regions`,
#    lib/print.sh, a mesma regra do link do reveleitor), nunca do corpo. Só escopo que dá UMA sede tem medalha (duas
#    sedes ou nenhuma: a posição "na sede" não existe na tabela da cerimônia). Sede sem números = sem medalhas.
#    O casamento de nome é sem caixa, como o staff-filters (`ascii_downcase`). É CONFIG do contest: a troca de rodada
#    não mexe (lib/contest-rounds.sh) e fica fora de `animeitor.json` — a mesa salva a lista de placares INTEIRA, e uma
#    aba velha apagaria o ajuste do chefe; e a mesma sede aparece em vários placares (Geral e o do país).
#
# Requer: lib/common.sh (audit/conf). `md_my_site` requer lib/print.sh (staff_regions).

md_file(){ printf '%s/%s/site-medals.json' "$CONTESTSDIR" "$1"; }

# md_geral <c> -> {ouro,prata,bronze} | null   (os padrões 1/2/3 do `save` da mesa só valem com o placar salvo)
md_geral(){
  local f="$CONTESTSDIR/$1/animeitor.json" o
  [[ -s "$f" ]] || { printf null; return 0; }
  o="$(jq -c '
    def n($d): (. // $d) | if type == "number" and . >= 0 then floor else $d end;
    if (.contests | type) == "array"
    then (first(.contests[] | select((.source.kind // "") == "view" and (.source.id // "") == "public")
                | {ouro: (.ouro | n(1)), prata: (.prata | n(2)), bronze: (.bronze | n(3))}) // null)
    else null end' "$f" 2>/dev/null)"
  printf '%s' "${o:-null}"
}

# md_name_ok <nome> — o mesmo nome de sede que a mesa aceita (an_name_ok): não vazio, ≤ 64, sem / \n \t
md_name_ok(){ [[ -n "$1" && ${#1} -le 64 && "$1" != *"/"* && "$1" != *$'\n'* && "$1" != *$'\t'* && "$1" != "." && "$1" != ".." ]]; }
# md_nums_ok <ouro> <prata> <bronze> — inteiros ≥ 0 e cumulativos (cada um é a ÚLTIMA colocação da sua medalha)
md_nums_ok(){
  local x; for x in "$1" "$2" "$3"; do [[ "$x" =~ ^[0-9]{1,6}$ ]] || return 1; done
  (( 10#$1 <= 10#$2 && 10#$2 <= 10#$3 && 10#$3 <= 100000 ))
}

# md_sites <c> -> o mapa gravado ({} se não há)
md_sites(){
  local f; f="$(md_file "$1")"
  if [[ -s "$f" ]]; then jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || printf '{}'
  else printf '{}'; fi
}
# md_site <c> <nome> -> {name, ouro, prata, bronze, by, at} | null
md_site(){
  local f o; f="$(md_file "$1")"
  [[ -s "$f" ]] || { printf null; return 0; }
  o="$(jq -c --arg k "$2" '(if type == "object" then . else {} end)[$k | ascii_downcase] // null' "$f" 2>/dev/null)"
  printf '%s' "${o:-null}"
}

# md_site_write <c> <nome> <ouro|""> <prata> <bronze> <quem>  — ouro vazio = APAGA a sede (sem medalhas).
# Sob flock (o chefe e a mesa podem gravar juntos); tmp AO LADO do destino + mv; rc≠0 = não gravou.
md_site_write(){
  local c="$1" name="$2" o="$3" p="$4" b="$5" by="$6" f lock tmp rc
  f="$(md_file "$c")"; lock="$f.lock"; tmp="$f.tmp.${BASHPID}"
  {
    flock -w 5 9 || return 75
    { [[ -s "$f" ]] && jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null || printf '{}'; } \
      | jq -c --arg n "$name" --arg o "$o" --arg p "$p" --arg b "$b" --arg by "$by" --argjson t "$EPOCHSECONDS" '
          ($n | ascii_downcase) as $k
          | if $o == "" then del(.[$k])
            else .[$k] = {name: $n, ouro: ($o | tonumber), prata: ($p | tonumber), bronze: ($b | tonumber), by: $by, at: $t} end' \
      > "$tmp" && [[ -s "$tmp" ]] && mv -f "$tmp" "$f"
    rc=$?; rm -f "$tmp"; return $rc
  } 9>"$lock"
}

# md_my_site <c> <var-nome> <var-motivo> — a sede do SESSION_LOGIN (chefe de sede): rc 0 + o nome quando o escopo dá
# exatamente UMA; senão rc 1 e o motivo `none` (sem escopo) ou `multi` (duas ou mais).
md_my_site(){
  local -n __mn="$2" __mr="$3"; local out n
  __mn=""; __mr=none
  out="$(staff_regions "$1" 2>/dev/null)" || return 1
  out="$(printf '%s\n' "$out" | awk 'NF' | sort -uf)"
  n="$(printf '%s\n' "$out" | awk 'NF' | wc -l)"
  (( n == 1 )) || { (( n > 1 )) && __mr=multi; return 1; }
  __mn="$out"; __mr=one; return 0
}

# md_final <c> — 0 quando o placar PÚBLICO é o final: a prova acabou para todas as sedes e nenhum congelamento está em
# vigor (o "Descongelar tudo" da cerimônia zera o FREEZE_TIME). Juiz e SCORE_FULL_USERS recebem X-MOJ-Frozen 0 no meio
# da prova: o "final" é do SERVIDOR, não do cabeçalho. Requer lib/contest-gate.sh.
md_final(){
  contest_over_for_all "$1" || return 1
  local fz; fz="$(conf_value "$1" FREEZE_TIME)"
  [[ "$fz" =~ ^[0-9]+$ ]] && (( fz > 0 && EPOCHSECONDS >= fz )) && return 1
  return 0
}
