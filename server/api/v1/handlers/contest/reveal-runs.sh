# GET /contest/reveal-runs?contest=<id>[&scope=mine]
#   -> {freeze:<epoch|0>, runs:{<login>:{<letra>:{pre:<n>, post:"NNY"}}}}
#
# A CERIMÔNIA DE REVELAÇÃO abre um envio por vez (15/12/2026; decisão do Ribas: "um envio por Espaço"). O par
# congelado×completo do /contest/score não basta para isso: a célula congelada `tentativas/-?` já soma as tentativas
# feitas DEPOIS do congelamento (vw() em lib/users.sh), então não dá para saber quantos envios a célula esconde nem
# em que ordem. Esta rota diz, por célula com envio pós-freeze:
#   pre  = tentativas que CONTAM antes do freeze (-1 = havia envio pré-freeze ainda sem veredicto: a página revela a
#          célula num passo só);
#   post = os envios depois do freeze, na ordem, um caractere cada — N errado que penaliza, Y aceito (a sequência
#          PARA no 1º Y), ? sem veredicto; o que não conta (CE e o resto fora do PENALTY_VERDICTS, Judge Error,
#          "(Ignored)") fica de fora. A regra do flag é a do telão: server/score/telao-runs.sh, fonte única.
# Célula resolvida antes do freeze não aparece (os envios seguintes não contam). FREEZE_TIME zerado ou no futuro =
# `runs:{}`. A página continua tendo o par congelado×completo como verdade: isto só diz QUANTOS passos a célula tem,
# e qualquer incoerência (pre<0, "?", último Y sem a célula resolvida no completo) vira o passo único de sempre.
#
# QUEM VÊ = quem recebe o placar COMPLETO do /contest/score nesta fase (a sequência entrega o resultado escondido):
# a MESMA decisão do handler do placar (score.sh) — mexeu lá, mexa aqui; o smoke-reveal-runs.sh compara as duas
# rotas papel a papel. E a POPULAÇÃO é a do placar completo que este login receberia (a visão de coorte dele e o
# recorte por sede do .cstaff com scope=mine / o do .diretor), nunca um segundo predicado. Sem permissão: 403
# `reveal_forbidden`. O porteiro não serve esta rota.
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_not_secret_or_auth "$contest"

sess=0; SLOGIN=""
load_session 2>/dev/null && [[ "$SESSION_CONTEST" == "$contest" ]] && { sess=1; SLOGIN="$SESSION_LOGIN"; }
(( sess )) || fail 403 "A sequência de envios da revelação é da organização" "reveal_forbidden"

# placar ANÔNIMO: fora da organização só existe o agregado (score.sh)
if [[ "$(conf_value "$contest" SCORE_ANON)" == 1 ]]; then
  { is_admin || is_judge || is_mon || is_animeitor; } || fail 403 "Placar anônimo" "reveal_forbidden"
fi
source "$_LIBDIR/contest-gate.sh"
# antes do início só juiz/telão recebem o placar de verdade (o resto, a vitrine)
if [[ "$(contest_phase "$contest")" == before ]]; then
  { is_judge || is_animeitor; } || fail 403 "A prova ainda não começou" "reveal_forbidden"
fi

# a visão de coorte do login (a mesma que o score.sh usa quando a página não manda `view`)
source "$_LIBDIR/cohorts.sh"
CH_VIEW=public
if [[ -s "$CONTESTSDIR/$contest/cohorts.json" ]]; then
  IFS=$'\x01' read -r _on _co _cv <<<"$(ch_ctx "$contest" "$SLOGIN")"
  [[ "$_on" == 1 ]] && CH_VIEW="${_cv:-public}"
fi
ff="$(ch_view_file "$contest" "$CH_VIEW" full)"

# o placar COMPLETO — a decisão do score.sh, na mesma ordem
priv=0; FILTRA=0
{ is_judge || is_animeitor; } && priv=1
if (( ! priv )); then
  allow="$(conf_value "$contest" SCORE_FULL_USERS)"
  case " $allow " in *" $SESSION_LOGIN "*) priv=1;; esac
fi
if (( ! priv )) && [[ "$(param scope)" == mine ]] && is_cstaff; then
  site_reveal_open "$contest" && priv=1
fi
[[ "$(param scope)" == mine ]] && is_cstaff && FILTRA=1
if role_can placar_recorte && ! is_admin; then priv=1; FILTRA=2; fi
(( priv )) || fail 403 "A sequência de envios só sai junto com o placar completo" "reveal_forbidden"

fz="$(conf_value "$contest" FREEZE_TIME)"; [[ "$fz" =~ ^[0-9]+$ ]] || fz=0
# placar nunca montado (a página pede o /contest/score antes, que o mantém fresco): monta pela MESMA trava do score.sh
# (regen_locked no .placar.lock — dois pedidos juntos não rodam dois builds)
if (( fz > 0 && fz <= EPOCHSECONDS )) && [[ ! -s "$ff" ]]; then
  regen_locked "$CONTESTSDIR/$contest/var/.placar.lock" \
    "$ff" "$CONTESTSDIR/$contest/var/.score-dirty" "$CONTESTSDIR/$contest/conf" \
    -- bash "$SCOREDIR/build.sh" "$contest"
  [[ -s "$ff" ]] || bash "$SCOREDIR/build.sh" "$contest" >/dev/null 2>&1   # visão de coorte recém-criada (score.sh)
fi
if (( fz == 0 || fz > EPOCHSECONDS )) || [[ ! -s "$ff" ]]; then
  ok_json '{freeze:$fz, runs:{}}' --argjson fz "$fz"
  exit 0
fi

W="$(mktemp -d)" || fail 500 "Falha ao montar a resposta" "build_fail"
trap 'rm -rf "$W"' EXIT
# POPULAÇÃO: os logins do placar completo que este login receberia, com o MESMO recorte
case "$FILTRA" in
  1) source "$_LIBDIR/print.sh"; pr_filter_board "$contest" "$SESSION_LOGIN" < "$ff" > "$W/board" ;;
  2) source "$_LIBDIR/print.sh"; pr_filter_board_subset "$contest" "$SESSION_LOGIN" < "$ff" > "$W/board" ;;
  *) cp "$ff" "$W/board" ;;
esac
awk -F: 'NR==2 { m=0; while (m<NF && (tolower($(m+1))=="desc" || tolower($(m+1))=="asc")) m++
                 for (i=m+1; i<=NF; i++) if (tolower($i)=="username") { u=i-m; break }; next }
         NR>2 && u && $u != "" { print $u }' "$W/board" > "$W/pop"

# uma linha por envio (epoch, login, letra, flag) na ordem do tempo; só depois do gate (varre o history inteiro)
bash "$SCOREDIR/telao-runs.sh" "$contest" "$CH_VIEW" --runs 2>/dev/null \
| awk -F'\t' -v FZ="$fz" -v POP="$W/pop" '
    BEGIN { while ((getline l < POP) > 0) if (l != "") P[l] = 1; close(POP) }
    !($2 in P) { next }
    { k = $2 SUBSEP $3
      if (k in done) next
      if ($1 + 0 < FZ) {                         # antes do freeze (a visão congelada já mostra)
        if ($4 == "Y") { done[k] = 1; delete post[k]; next }
        if ($4 == "N") pre[k]++
        else if ($4 == "?") preq[k] = 1
        next
      }
      if ($4 == "X") next                        # não conta tentativa
      post[k] = post[k] $4
      if ($4 == "Y") done[k] = 1 }
    END { for (k in post) { split(k, a, SUBSEP)
            printf "%s\t%s\t%d\t%s\n", a[1], a[2], ((k in preq) ? -1 : pre[k] + 0), post[k] } }' > "$W/cells.tsv"
jq -Rn 'reduce (inputs | split("\t") | select(length == 4)) as $r ({};
          .[$r[0]][$r[1]] = {pre: ($r[2] | tonumber), post: $r[3]})' < "$W/cells.tsv" > "$W/runs.json" \
  || fail 500 "Falha ao montar a resposta" "build_fail"
ok_json '{freeze:$fz, runs:$R[0]}' --argjson fz "$fz" --slurpfile R "$W/runs.json"
