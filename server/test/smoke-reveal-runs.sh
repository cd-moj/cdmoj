#!/bin/bash
# smoke-reveal-runs.sh — GET /contest/reveal-runs (a sequência de envios que a cerimônia abre um por vez; 15/12/2026).
#   · a REGRA da sequência: pre conta só o que penaliza antes do freeze; post = N/Y/? depois dele, sem o que não conta
#     (CE), parando no 1º Y; célula resolvida antes do freeze fica de fora; pendente pré-freeze = pre -1;
#   · QUEM VÊ é exatamente quem recebe o placar COMPLETO do /contest/score (X-MOJ-Frozen: 0 durante o freeze): o teste é
#     DIFERENCIAL, papel a papel, nas fases que mudam a decisão (prova rodando × encerrada, Animeitor sem liberar,
#     SCORE_FULL_USERS, placar anônimo, antes do início);
#   · a POPULAÇÃO é a do placar que o login recebe (recorte da sede do .cstaff e do .diretor);
#   · resposta grande (> 128 KiB) sai inteira.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
export SCORE_SERVE_FLOOR_S=0

NOW="$EPOCHSECONDS"; START=$(( NOW - 7200 )); FREEZE=$(( NOW - 3600 ))
C="$FIX/rr"; mkdir -p "$C/var" "$C/print-requests"
mkconf(){ # <fim> [linhas extras]
  { printf 'CONTEST_ID=rr\nCONTEST_TYPE=icpc\nCONTEST_START=%s\nCONTEST_END=%s\nFREEZE_TIME=%s\nUSER_STORE=v2\n' \
      "$START" "$1" "$FREEZE"
    printf "PROBS=(f0 col/pa 'Prob A' A 'col#pa' f1 col/pb 'Prob B' B 'col#pb')\n"
    [[ -n "${2:-}" ]] && printf '%s\n' "$2"; } > "$C/conf"
  touch "$C/var/.score-dirty"; rm -f "$C"/var/placar*; }
mkconf $(( NOW + 3600 ))
for u in rr.admin rr.judge rr.animeitor rr.cstaff rr.diretor rr.mon alice bob carol dave; do fx_user "$C" "$u" p "$u"; done
printf '%s' '{"rr.cstaff":["^alice$"],"rr.diretor":["^bob$"]}' > "$C/print-requests/staff-filters.json"
h(){ printf '%s:%s:c:%s:%s:%s\n' "$1" "$2" "$3" "$4" "$5"; }   # tempo probid veredicto sub_epoch subid
# alice A: WA antes; depois CE (não conta), WA, AC, WA (depois do AC: não conta) => pre 1, post NY
#       B: AC antes do freeze, WA depois => fora
{ h 1 'col#pa' 'Wrong Answer'          $(( START + 100 ))  a1
  h 2 'col#pb' 'Accepted,100p'         $(( START + 200 ))  a2
  h 3 'col#pa' 'Compilation Error'     $(( FREEZE + 10 ))  a3
  h 4 'col#pa' 'Wrong Answer'          $(( FREEZE + 20 ))  a4
  h 5 'col#pa' 'Accepted,100p'         $(( FREEZE + 30 ))  a5
  h 6 'col#pa' 'Wrong Answer'          $(( FREEZE + 40 ))  a6
  h 7 'col#pb' 'Wrong Answer'          $(( FREEZE + 50 ))  a7; } > "$C/users/alice/history"
# bob A: dois WA depois do freeze => pre 0, post NN; B: sem veredicto depois => post ?
{ h 1 'col#pa' 'Wrong Answer'          $(( FREEZE + 60 ))  b1
  h 2 'col#pa' 'Time Limit Exceeded'   $(( FREEZE + 70 ))  b2
  h 3 'col#pb' 'Not Answered Yet'      $(( FREEZE + 80 ))  b3; } > "$C/users/bob/history"
# dave A: pendente ANTES do freeze e AC depois => pre -1 ; carol: nada depois do freeze
{ h 1 'col#pa' 'Not Answered Yet'      $(( FREEZE - 30 ))  d1
  h 2 'col#pa' 'Accepted,100p'         $(( FREEZE + 90 ))  d2; } > "$C/users/dave/history"
h 1 'col#pb' 'Accepted,100p' $(( START + 300 )) c1 > "$C/users/carol/history"

mktok(){ printf 'CONTEST=%q\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' rr "$1" "$1" "$NOW" > "$SESS/t-$1"; }
for u in rr.admin rr.judge rr.animeitor rr.cstaff rr.diretor rr.mon alice bob carol dave; do mktok "$u"; done
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD=GET QUERY_STRING="${3:-}" HTTP_AUTHORIZATION="${2:+Bearer $2}" \
    CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"
  CODE="$(printf '%s' "$OUT" | sed -n 's/^Status: \([0-9]*\).*/\1/p' | head -1)"
  FROZ="$(printf '%s' "$OUT" | sed -n 's/^X-MOJ-Frozen: \([01]\).*/\1/p' | head -1)"; }
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${CODE:-} ${BODY:0:300}"; ((fail++)); fi; }
cell(){ jq -c --arg l "$1" --arg p "$2" '.runs[$l][$p] // null' <<<"$BODY"; }

# PONTA A PONTA: o placar congelado e o completo DE VERDADE (build.sh) + a rota, pela máquina de estados da cerimônia
# (web/contest/score/reveal-model.js, no node). Se a contagem do congelado (F/-?) e o pre/post da rota não fecharem, o
# modelo cai em silêncio no passo único — os testes de cada lado passariam e a cerimônia nunca abriria envio por envio.
# model_check <rótulo> <logins:letras que têm de virar fila, separados por espaço> [logins:letras em passo único]
WEBS="$ROOT/../web/contest/score"
model_check(){
  local JSRUN; JSRUN="$(dirname "$(readlink -f "$0")")/js-run"; command -v node >/dev/null 2>&1 || { echo "  (node ausente: ponta a ponta pulado)"; return; }
  local fz fu rr T; T="$(mktemp -d)"
  call /contest/score t-rr.admin 'contest=rr&view=public'; fz="$BODY"
  call /contest/score t-rr.admin 'contest=rr'; fu="$BODY"
  call /contest/reveal-runs t-rr.admin 'contest=rr'; rr="$BODY"
  { sed -n '/^export function parseICPC(/,/^}/p; /^export function numberICPC(/,/^}/p' "$WEBS/score-icpc.js"
    grep -E "^const SYS = " "$WEBS/score-icpc.js"
    sed -n '/^export function sortICPC(/,/^}/p' "$WEBS/score-steps.js"
    grep -v '^import ' "$WEBS/reveal-model.js"
    printf 'const FZ = %s, FU = %s, RR = %s, WANT = %s, ONE = %s;\n' "$(jq -Rs . <<<"$fz")" "$(jq -Rs . <<<"$fu")" "$rr" \
      "$(jq -Rnc --arg w "$2" '$w | split(" ") | map(select(. != ""))')" "$(jq -Rnc --arg w "${3:-}" '$w | split(" ") | map(select(. != ""))')"
    cat <<'JS'
const parse = (txt) => { const l = txt.trim().split('\n'); const w = l[0].trim().split(/\s+/); return parseICPC(l.slice(1), {}, w.includes('s'), w.includes('g')); };
const frozen = parse(FZ), full = parse(FU);
const S = createReveal(frozen, full, RR.runs, { pen: 20 });
const q = (k) => { const [u, sn] = k.split(':'); const t = S.teams.find((x) => x.username === u); return t && t.q ? t.q[sn] : undefined; };
const bad = [];
WANT.forEach((k) => { if (!q(k)) bad.push('sem-fila:' + k); });
ONE.forEach((k) => { if (q(k) !== null) bad.push('devia-ser-passo-unico:' + k); });
const fixed = [];
for (let i = 0; i < 500 && !S.finished; i++) { const e = stepReveal(S); if (e.kind === 'fixed') fixed.push(e); }
const order = standings(S).map((t) => t.username).join(','), want = full.teams.map((t) => t.username).join(',');
if (order !== want) bad.push('ordem:' + order + '≠' + want);
fixed.forEach((e) => { const f = full.teams.find((t) => t.username === e.team.username); if ((f.place ?? null) !== e.place) bad.push('posicao:' + e.team.username); });
S.teams.forEach((t) => { const f = full.teams.find((z) => z.username === t.username);
  if (JSON.stringify(t.cells) !== JSON.stringify(f.probs) || t.total !== String(f.total) || t.penalty !== String(f.penalty)) bad.push('numeros:' + t.username); });
print(bad.length ? bad.join(' ') : 'OK');
JS
  } | sed 's/^export //' > "$T/t.js"
  local r; r="$("$JSRUN" "$T/t.js" 2>&1)"; rm -rf "$T"
  ck "ponta a ponta ($1): $r" '[[ "$r" == OK ]]'
}

# diferencial: reveal-runs 200 ⇔ /contest/score (mesma query) com X-MOJ-Frozen 0
diff_role(){ # <login|""> <query extra> <rótulo>
  local tok="${1:+t-$1}" q="contest=rr${2:+&$2}" sf rc
  call /contest/score "$tok" "$q"; sf="$FROZ"
  call /contest/reveal-runs "$tok" "$q"; rc="$CODE"
  ck "$3: score Frozen=$sf ⇔ reveal-runs $rc" '[[ ( "$sf" == 0 && "$rc" == 200 ) || ( "$sf" == 1 && "$rc" == 403 ) ]]'
}
echo "== diferencial com a prova rodando (freeze valendo) =="
for u in rr.admin rr.judge rr.animeitor rr.mon alice bob carol; do diff_role "$u" "" "$u"; done
diff_role rr.cstaff "scope=mine" "rr.cstaff scope=mine (antes do fim)"
diff_role rr.cstaff "" "rr.cstaff sem scope"
diff_role rr.diretor "" "rr.diretor"
diff_role "" "" "anônimo (sem sessão)"

echo "== a sequência (admin) =="
call /contest/reveal-runs t-rr.admin 'contest=rr'
ck "200 com o freeze"                         '[[ "$CODE" == 200 && "$(jq -r .freeze <<<"$BODY")" == "$FREEZE" ]]'
ck "alice A: pre 1, post NY (CE fora, para no Y)" '[[ "$(cell alice A)" == "{\"pre\":1,\"post\":\"NY\"}" ]]'
ck "alice B: resolvida antes do freeze = fora" '[[ "$(cell alice B)" == null ]]'
ck "bob A: pre 0, post NN"                    '[[ "$(cell bob A)" == "{\"pre\":0,\"post\":\"NN\"}" ]]'
ck "bob B: sem veredicto = ?"                 '[[ "$(cell bob B)" == "{\"pre\":0,\"post\":\"?\"}" ]]'
ck "dave A: pendente antes do freeze = pre -1" '[[ "$(cell dave A)" == "{\"pre\":-1,\"post\":\"Y\"}" ]]'
ck "carol: nada depois do freeze"             '[[ "$(jq -c ".runs.carol // null" <<<"$BODY")" == null ]]'
ck "conta de papel nunca aparece"             '[[ "$(jq -r ".runs | keys | map(select(test(\"[.]\"))) | length" <<<"$BODY")" == 0 ]]'
# alice A (CE no meio, WA depois do AC) e bob A abrem envio por envio; bob B (sem veredicto) e dave A (pendente antes
# do freeze) abrem num passo; no fim, a ordem, as posições e os números são os do completo
model_check "padrão" "alice:A bob:A" "bob:B dave:A"

echo "== PENALTY_VERDICTS=wa: o TLE não conta (some do congelado E da sequência) =="
mkconf $(( NOW + 3600 )) 'PENALTY_VERDICTS="wa"'
call /contest/reveal-runs t-rr.admin 'contest=rr'
ck "bob A: só o WA conta (post N)"            '[[ "$(cell bob A)" == "{\"pre\":0,\"post\":\"N\"}" ]]'
model_check "PENALTY_VERDICTS=wa" "alice:A bob:A" "bob:B dave:A"
echo "== PENALTY_VERDICTS com ce: o CE de alice passa a contar =="
mkconf $(( NOW + 3600 )) 'PENALTY_VERDICTS="wa tle mle rte ce"'
call /contest/reveal-runs t-rr.admin 'contest=rr'
ck "alice A: pre 1, post NNY"                 '[[ "$(cell alice A)" == "{\"pre\":1,\"post\":\"NNY\"}" ]]'
model_check "PENALTY_VERDICTS com ce" "alice:A bob:A" "bob:B dave:A"
mkconf $(( NOW + 3600 ))

echo "== recorte: .diretor só o escopo dele =="
call /contest/reveal-runs t-rr.diretor 'contest=rr'
ck "diretor: só bob"                          '[[ "$CODE" == 200 && "$(jq -c ".runs | keys" <<<"$BODY")" == "[\"bob\"]" ]]'

echo "== prova encerrada para todos: o .cstaff da sede revela (só a sede) =="
mkconf $(( NOW - 60 ))
diff_role rr.cstaff "scope=mine" "rr.cstaff scope=mine (encerrada)"
call /contest/reveal-runs t-rr.cstaff 'contest=rr&scope=mine'
ck "cstaff: só alice"                         '[[ "$CODE" == 200 && "$(jq -c ".runs | keys" <<<"$BODY")" == "[\"alice\"]" ]]'
for u in rr.admin alice; do diff_role "$u" "" "$u (encerrada)"; done
echo "== telão do Animeitor publicado e revelação NÃO liberada: a sede espera =="
printf '{"event":"moj-rr"}' > "$C/var/animeitor-managed.json"
diff_role rr.cstaff "scope=mine" "rr.cstaff (Animeitor sem liberar)"
call /contest/reveal-runs t-rr.cstaff 'contest=rr&scope=mine'
ck "…e é 403"                                 '[[ "$CODE" == 403 ]]'
: > "$C/var/animeitor-reveal.released"
diff_role rr.cstaff "scope=mine" "rr.cstaff (Animeitor liberou)"
rm -f "$C/var/animeitor-managed.json" "$C/var/animeitor-reveal.released"

echo "== SCORE_FULL_USERS libera um login comum =="
mkconf $(( NOW + 3600 )) 'SCORE_FULL_USERS="carol"'
diff_role carol "" "carol na allowlist"
diff_role bob "" "bob fora da allowlist"

echo "== placar anônimo: só a organização =="
mkconf $(( NOW + 3600 )) 'SCORE_ANON=1'
call /contest/reveal-runs t-rr.mon 'contest=rr';   ck ".mon: placar dele é o congelado = 403" '[[ "$CODE" == 403 ]]'
call /contest/reveal-runs t-rr.admin 'contest=rr'; ck "admin segue"   '[[ "$CODE" == 200 ]]'
call /contest/reveal-runs t-bob 'contest=rr';      ck "time: 403"     '[[ "$CODE" == 403 ]]'

echo "== antes do início: só juiz/telão (o resto recebe a VITRINE, que também sai com Frozen 0) =="
START=$(( NOW + 600 )); FREEZE=$(( NOW + 3600 )); mkconf $(( NOW + 7200 ))
for u in rr.judge rr.animeitor; do diff_role "$u" "" "$u (antes do início)"; done
call /contest/reveal-runs t-bob 'contest=rr';      ck "time antes do início: 403" '[[ "$CODE" == 403 ]]'
call /contest/reveal-runs t-rr.judge 'contest=rr'
ck "freeze no futuro: runs vazio"             '[[ "$CODE" == 200 && "$(jq -c .runs <<<"$BODY")" == "{}" ]]'
START=$(( NOW - 7200 )); FREEZE=$(( NOW - 3600 ))

echo "== resposta grande (> 128 KiB) =="
mkconf $(( NOW + 3600 ))
for i in $(seq -w 1 3000); do
  d="$C/users/u$i"; mkdir -p "$d"
  printf '{"login":"u%s","password":"p","fullname":"u%s","status":"active"}' "$i" "$i" > "$d/account.json"
  printf '1:col#pa:c:Wrong Answer:%s:x%sa\n2:col#pb:c:Wrong Answer:%s:x%sb\n' $(( FREEZE + 5 )) "$i" $(( FREEZE + 6 )) "$i" > "$d/history"
done
call /contest/reveal-runs t-rr.admin 'contest=rr'
ck "200 e > 128 KiB"                          '[[ "$CODE" == 200 && ${#BODY} -gt 131072 ]]'
ck "os 3000 times estão lá"                   '[[ "$(jq ".runs | keys | map(select(startswith(\"u\"))) | length" <<<"$BODY")" == 3000 ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail>0?1:0 ))
