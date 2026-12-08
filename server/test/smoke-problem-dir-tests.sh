#!/bin/bash
# smoke-problem-dir-tests.sh — TESTE COM ENTRADA EM DIRETÓRIO (tests/input/<nome>/ com vários arquivos + tests/output/<nome>;
# o run.sh próprio do pacote os lê — compiladores#analisador-*-pddl e os *-sas, 08/12/2026). O juiz sempre os julgou; o
# editor e a CLI não os representam. Prende:
#   · o /problems/source não os lista em `tests` (não são texto) e diz quais são em `tests_dirs`;
#   · o Salvar do editor (tests = só os arquivos, com keep:true) NÃO apaga nem trunca nenhum deles — era o bug: o edit
#     movia TODO tests/input/* p/ o staging e só restaurava arquivo, então um Salvar apagava os testes do problema;
#   · `tests: []` troca os testes-arquivo e preserva os diretórios (e a saída esperada deles);
#   · keep:true com o nome de um diretório não trunca a saída esperada dele;
#   · conteúdo com o nome de um diretório = 409 `test_is_dir` ANTES de qualquer escrita (o pacote fica intacto);
#   · `examples` num pacote com exemplo em diretório = 409 `sample_is_dir`, também sem escrita.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; RUN="$(mktemp -d)"; PROBS="$(mktemp -d)"
trap 'rm -rf "$FIX" "$SESS" "$RUN" "$PROBS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
export CONTESTSDIR="$FIX" SESSIONDIR="$SESS" RUNDIR="$RUN" MOJ_PROBLEMS_DIR="$PROBS" MOJ_JOBS_SYNC=1
mkdir -p "$FIX/treino/var"
NOW="$EPOCHSECONDS"
fx_user "$FIX/treino" alice s "Alice"
echo '{"threshold":0,"allow":["alice"],"deny":[]}' > "$FIX/treino/var/contest-perms.json"
echo '{"col":{"members":["alice"],"admins":["alice"],"created_by":"alice","title":"Col","public_allowed":true}}' > "$FIX/treino/var/orgs.json"
printf 'CONTEST=%q\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' treino alice Alice "$NOW" > "$SESS/ali"
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:240}"; ((fail++)); fi; }
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="${4:-}" HTTP_AUTHORIZATION="Bearer ali" bash "$ROUTER" <<<"${3:-}" 2>/dev/null)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
J(){ printf '%s' "$BODY" | jq -c "$1" 2>/dev/null; }

P="$PROBS/col/pd"
mkpkg(){
  rm -rf "$P"; mkdir -p "$P/docs" "$P/tests/input" "$P/tests/output" "$P/sols/good" "$P/scripts/c"
  printf 'Leia.\n\n## Entrada\n\nx\n\n## Saída\n\ny\n' > "$P/docs/enunciado.md"
  local t; for t in fga mprime; do
    mkdir -p "$P/tests/input/$t"; printf '(define (domain %s))\n' "$t" > "$P/tests/input/$t/domain.pddl"
    printf '(define (problem %s))\n' "$t" > "$P/tests/input/$t/problem.pddl"; printf 'saida %s\n' "$t" > "$P/tests/output/$t"
  done
  printf '3\n' > "$P/tests/input/t3"; printf '3\n' > "$P/tests/output/t3"
  printf '1\n' > "$P/tests/input/sample1"; printf '1\n' > "$P/tests/output/sample1"
  printf 'cat "$1"/*.pddl\n' > "$P/scripts/c/run.sh"
  printf 'int main(){return 0;}\n' > "$P/sols/good/a.c"; printf 'Autor\n' > "$P/author"; printf 'SAMPLE=yes\n' > "$P/conf"
  printf '{"owner":"alice","public":false,"display_title":"PD"}' > "$P/.moj-meta.json"
  ( cd "$P" && git init -q . && git add -A . && git -c user.name=alice -c user.email=a@a commit -qm init ) 2>/dev/null
}
# assinatura dos testes em diretório (entrada inteira + saída esperada)
dsig(){ ( cd "$P/tests" && find input/fga input/mprime output/fga output/mprime -type f -exec md5sum {} + 2>/dev/null | LC_ALL=C sort ) | md5sum; }
psig(){ ( cd "$P" && find . -path ./.git -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum ) | md5sum; }

mkpkg; D0="$(dsig)"

echo "== source =="
call /problems/source GET '' 'id=col%23pd'
ck "source: tests lista só o teste-arquivo (t3)"            '[[ "$(J "[.tests[].name]")" == "[\"t3\"]" ]]'
ck "source: tests_dirs = os testes em diretório"           '[[ "$(J .tests_dirs)" == "[\"fga\",\"mprime\"]" ]]'
call /problems/source GET '' 'id=col%23pd&tests=full'
ck "source full: idem (diretório não vira texto)"          '[[ "$(J "[.tests[].name]")" == "[\"t3\"]" && "$(J .tests_dirs)" == "[\"fga\",\"mprime\"]" ]]'
REV="$(J .rev | tr -d '"')"

echo "== Salvar do editor (tests = os listados, com keep) =="
call /problems/edit POST "$(jq -cn --arg r "$REV" '{id:"col#pd", base_rev:$r, conf_text:"SAMPLE=yes\nCALIBRATIONTL=5\n",
  examples:[{input:"1\n", output:"1\n"}], tests:[{name:"t3", keep:true}]}')"
ck "edit 200"                                               '[[ "$OUT" == *"Status: 200"* ]]'
ck "os testes em diretório seguem INTEIROS (entrada e saída)" '[[ "$(dsig)" == "$D0" ]]'
ck "o teste-arquivo mantido (keep) segue lá"                '[[ "$(cat "$P/tests/input/t3")" == 3 && "$(cat "$P/tests/output/t3")" == 3 ]]'
ck "o conf foi gravado (o edit valeu)"                      'grep -q CALIBRATIONTL=5 "$P/conf"'
ck "nada de lixo no git (status limpo, commit feito)"       '[[ -z "$(git -C "$P" status --porcelain)" ]]'

echo "== tests: [] =="
call /problems/edit POST '{"id":"col#pd","tests":[]}'
ck "edit 200"                                               '[[ "$OUT" == *"Status: 200"* ]]'
ck "testes-arquivo trocados (t3 saiu)"                      '[[ ! -e "$P/tests/input/t3" && ! -e "$P/tests/output/t3" ]]'
ck "os diretórios ficaram, com a saída esperada"           '[[ "$(dsig)" == "$D0" ]]'
ck "o exemplo (arquivo) não é afetado por tests"           '[[ -f "$P/tests/input/sample1" ]]'

echo "== keep:true com o nome de um diretório =="
call /problems/edit POST '{"id":"col#pd","tests":[{"name":"fga","keep":true},{"name":"t9","input":"9\n","output":"9\n"}]}'
ck "edit 200"                                               '[[ "$OUT" == *"Status: 200"* ]]'
ck "a saída esperada do diretório NÃO foi truncada"         '[[ "$(dsig)" == "$D0" ]]'
ck "o teste novo entrou"                                    '[[ "$(cat "$P/tests/input/t9")" == 9 ]]'

echo "== conteúdo com o nome de um diretório =="
S0="$(psig)"; H0="$(git -C "$P" rev-parse HEAD)"
call /problems/edit POST '{"id":"col#pd","enunciado_md":"MUDOU\n","tests":[{"name":"mprime","input":"x\n","output":"y\n"}]}'
ck "409 test_is_dir com o nome (na mensagem e em error.name)" '[[ "$OUT" == *"Status: 409"* && "$(J .error.code)" == "\"test_is_dir\"" && "$(J .error.message)" == *mprime* && "$(J .error.name)" == "\"mprime\"" ]]'
ck "NADA foi escrito (nem o enunciado) nem commitado"       '[[ "$(psig)" == "$S0" && "$(git -C "$P" rev-parse HEAD)" == "$H0" ]]'

echo "== exemplo em diretório =="
mkdir -p "$P/tests/input/sample2"; printf 'a\n' > "$P/tests/input/sample2/a.txt"; printf 'b\n' > "$P/tests/output/sample2"
( cd "$P" && git add -A && git -c user.name=alice -c user.email=a@a commit -qm s2 ) 2>/dev/null
S1="$(psig)"
call /problems/edit POST '{"id":"col#pd","examples":[{"input":"5\n","output":"5\n"}]}'
ck "409 sample_is_dir (error.name = o exemplo)"             '[[ "$OUT" == *"Status: 409"* && "$(J .error.code)" == "\"sample_is_dir\"" && "$(J .error.name)" == "\"sample2\"" ]]'
ck "pacote intacto"                                         '[[ "$(psig)" == "$S1" ]]'
call /problems/edit POST '{"id":"col#pd","conf_text":"SAMPLE=yes\nCALIBRATIONTL=6\n"}'
ck "edit SEM examples/tests segue passando"                 '[[ "$OUT" == *"Status: 200"* ]] && grep -q CALIBRATIONTL=6 "$P/conf"'

echo "RESULT: $pass passed, $fail failed"
(( fail == 0 ))
