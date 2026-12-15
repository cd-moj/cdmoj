# GET  /contest/medals?contest=<id>[&scope=mine|all]
# POST /contest/medals?contest=<id>  {site?, ouro, prata, bronze} | {site?, clear:true}
#
# As MEDALHAS do placar final e da cerimônia de revelação (15/12/2026). Os números e as regras moram em lib/medals.sh;
# quem decide qual time leva qual medalha é a tela (posição × números).
#
# GET (público como o placar: o `require_not_secret_or_auth` dele; com SCORE_ANON fora da organização `geral` vem null)
#   {geral:{ouro,prata,bronze}|null, final:bool}
#     geral = o placar Geral da mesa do telão (null = sem medalhas); final = a prova acabou para todas as sedes e não há
#     congelamento em vigor — o placar ao vivo só mostra medalha aí (juiz recebe o completo no meio da prova).
#   scope=mine (.cstaff — a revelação da sede): + {scope:"one"|"multi"|"none", site_name, site:{name,ouro,prata,bronze,by,at}|null}
#   scope=all  (.animeitor/admin — a mesa): + {sites:[{name, teams, chiefs, ouro, prata, bronze, by, at}], other_chiefs}
#     sites = as sedes dos times (lib/regions.sh) ∪ as dos chefes com escopo de uma sede ∪ as já gravadas; other_chiefs =
#     chefes cujo escopo não é UMA sede (regex, várias): a revelação deles sai sem medalha.
# POST: .animeitor/admin gravam QUALQUER sede (`site` obrigatório); o .cstaff, SÓ a dele — a sede vem da sessão
#   (staff_regions); `site` diferente = 403 `site_forbidden`, escopo que não é uma sede = 403 `site_scope`.
#   Números: inteiros ≥ 0 e cumulativos (ouro ≤ prata ≤ bronze; cada um é a última colocação da sua medalha) — senão
#   422 `medals_invalid`. `clear:true` apaga (sede sem medalhas). Auditado (`site-medals`).
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
source "$_LIBDIR/medals.sh"
source "$_LIBDIR/contest-gate.sh"

if [[ "${REQUEST_METHOD:-GET}" == POST ]]; then
  require_auth_contest "$contest"
  { is_animeitor || is_admin || is_cstaff; } || fail 403 "Só a mesa do telão e o chefe de sede definem medalhas" "role_required"
  body="$(read_body)"
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
  IFS=$'\x01' read -r site clr o p b < <(jq -r '[ ((.site // "") | tostring | gsub("^ +| +$"; "")), (.clear == true | tostring),
      (.ouro, .prata, .bronze | if type == "number" and . == floor then tostring elif . == null then "" else "x" end) ] | join("\u0001")' <<<"$body")
  if is_animeitor || is_admin; then
    md_name_ok "$site" || fail 422 "Nome de sede inválido" "site_invalid"
  else
    source "$_LIBDIR/print.sh"
    md_my_site "$contest" mine why || fail 403 "Seu escopo não é de uma sede só: a revelação dele sai sem medalhas" "site_scope"
    if [[ -n "$site" && "${site,,}" != "${mine,,}" ]]; then fail 403 "Só a sua sede" "site_forbidden"; fi
    site="$mine"
  fi
  if [[ "$clr" == true ]]; then
    md_site_write "$contest" "$site" "" "" "" "$SESSION_LOGIN" || fail 500 "Não consegui gravar" "save_failed"
    audit_log_to "$contest" site-medals "site=$site clear"
  else
    md_nums_ok "$o" "$p" "$b" || fail 422 "Ouro, prata e bronze: inteiros a partir de 0, cada um maior ou igual ao anterior (a última colocação de cada medalha)" "medals_invalid"
    md_site_write "$contest" "$site" "$((10#$o))" "$((10#$p))" "$((10#$b))" "$SESSION_LOGIN" || fail 500 "Não consegui gravar" "save_failed"
    audit_log_to "$contest" site-medals "site=$site ouro=$((10#$o)) prata=$((10#$p)) bronze=$((10#$b))"
  fi
  ok_json '{site: $s}' --argjson s "$(md_site "$contest" "$site")"
  exit 0
fi
[[ "${REQUEST_METHOD:-GET}" == GET ]] || fail 405 "GET ou POST" "method_not_allowed"
require_not_secret_or_auth "$contest"

sess=0
load_session 2>/dev/null && [[ "$SESSION_CONTEST" == "$contest" ]] && sess=1
geral="$(md_geral "$contest")"
# placar ANÔNIMO: fora da organização não há posição nenhuma para premiar (o score.sh serve o agregado)
if [[ "$(conf_value "$contest" SCORE_ANON)" == 1 ]]; then
  (( sess )) && { is_admin || is_judge || is_mon || is_animeitor; } || geral=null
fi
final=false; md_final "$contest" && final=true

case "$(param scope)" in
  "")
    ok_json '{geral: $g, final: $f}' --argjson g "$geral" --argjson f "$final" ;;
  mine)
    (( sess )) && is_cstaff || fail 403 "A medalha da sede é do chefe de sede" "medals_forbidden"
    source "$_LIBDIR/print.sh"
    site=null; name=""
    if md_my_site "$contest" name why; then site="$(md_site "$contest" "$name")"; fi
    ok_json '{geral: $g, final: $f, scope: $w, site_name: (if $n == "" then null else $n end), site: $s}' \
      --argjson g "$geral" --argjson f "$final" --arg w "$why" --arg n "$name" --argjson s "$site" ;;
  all)
    (( sess )) && { is_animeitor || is_admin; } || fail 403 "A tabela de medalhas é da mesa do telão" "medals_forbidden"
    declare -F rg_sites_json >/dev/null || source "$_LIBDIR/regions.sh"
    W="$(mktemp -d)" || fail 500 "tmp" "tmp_failed"; trap 'rm -rf "$W"' EXIT
    rg_sites_json "$contest" "$W/t.json" 2>/dev/null || printf '{}' > "$W/t.json"
    [[ -s "$W/t.json" ]] || printf '{}' > "$W/t.json"
    sf="$CONTESTSDIR/$contest/print-requests/staff-filters.json"
    { [[ -s "$sf" ]] && jq -c 'if type == "object" then . else {} end' "$sf" 2>/dev/null || printf '{}'; } > "$W/sf.json"
    [[ -s "$W/sf.json" ]] || printf '{}' > "$W/sf.json"
    md_sites "$contest" > "$W/m.json"
    jq -c --slurpfile T "$W/t.json" --slurpfile SF "$W/sf.json" --slurpfile M "$W/m.json" -n '
      def k: ascii_downcase;
      ([ $T[0] | to_entries[] | select(.key | '"$ROLE_JQ"' | not) | select((.value | type) == "string" and .value != "") ]
        | group_by(.value | k) | map({key: (.[0].value | k), value: {name: .[0].value, teams: length}}) | from_entries) as $teams
      | ([ $SF[0] | to_entries[] | select(.key | endswith(".cstaff"))
           | {login: .key, regs: [ (.value // [])[]? | select(type == "string") ]} ]) as $cs
      | ([ $cs[] | select((.regs | length) == 1 and (.regs[0] | startswith("region:")))
           | {login, name: (.regs[0][7:] | gsub("^ +| +$"; ""))} | select(.name != "") ]
        | group_by(.name | k) | map({key: (.[0].name | k), value: {name: .[0].name, chiefs: map(.login)}}) | from_entries) as $chiefs
      | $M[0] as $med
      | ([ $teams, $chiefs, $med ] | map(keys) | add | unique) as $keys
      | { sites: ([ $keys[] | . as $x | ($teams[$x] // {}) as $t | ($chiefs[$x] // {}) as $c | ($med[$x] // {}) as $e
                   | { name: ($t.name // $c.name // $e.name // $x), teams: ($t.teams // 0), chiefs: ($c.chiefs // []),
                       ouro: ($e.ouro // null), prata: ($e.prata // null), bronze: ($e.bronze // null),
                       by: ($e.by // null), at: ($e.at // null) } ] | sort_by(.name | k)),
          other_chiefs: [ $cs[] | select(((.regs | length) == 1 and (.regs[0] | startswith("region:"))) | not) | .login ] }' \
      > "$W/out.json" 2>/dev/null || fail 500 "Falha ao montar a tabela" "build_fail"
    ok_json_slurp '$x[0] + {geral: $g, final: $f}' x "$(<"$W/out.json")" --argjson g "$geral" --argjson f "$final" ;;
  *) fail 400 "scope: mine ou all" "scope_invalid" ;;
esac
