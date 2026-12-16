#!/bin/bash
# smoke-problem-edit-bytes.sh — o /problems/edit (moj push e o Salvar do editor) e os BYTES dos testes (16/12/2026; achado
# da sessão do artigo ao pôr sol.riscv/sol.spim em 17 moj-problems):
#   · a saída esperada VAZIA de um teste que já existia NÃO some (o `xor` perdeu tests/output/t-0040 — N=0 — e todo
#     envio deu Judge Error): o laço tirava o arquivo velho de lugar ANTES de perguntar se ele existia;
#   · idem para os EXEMPLOS (o sample* era apagado antes da mesma pergunta);
#   · teste INTOCADO (o mesmo texto, a menos dos \n do fim) fica com os bytes de antes: o push de um clone intocado
#     não põe \n numa entrada que não tinha (o base32-riscv ganhou \n em 20 entradas — decisão do Ribas);
#   · teste ALTERADO segue normalizado (exatamente um \n no fim), e o alterado para vazio fica vazio;
#   · teste NOVO com saída vazia ganha o arquivo quando o pacote tem saída esperada; num pacote sem nenhuma
#     (interativo: o árbitro corrige) não ganha;
#   · exemplo a menos sai do pacote, como antes.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; RUN="$(mktemp -d)"; PROBS="$(mktemp -d)"
trap 'rm -rf "$FIX" "$SESS" "$RUN" "$PROBS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
export CONTESTSDIR="$FIX" SESSIONDIR="$SESS" RUNDIR="$RUN" MOJ_PROBLEMS_DIR="$PROBS" MOJ_JOBS_SYNC=1
mkdir -p "$FIX/treino/var"
NOW="$EPOCHSECONDS"
fx_user "$FIX/treino" alice s "Alice"
echo '{"col":{"members":["alice"],"admins":["alice"],"created_by":"alice","title":"Col","public_allowed":true}}' > "$FIX/treino/var/orgs.json"
printf 'CONTEST=%q\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' treino alice Alice "$NOW" > "$SESS/ali"
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:240}"; ((fail++)); fi; }
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="${4:-}" HTTP_AUTHORIZATION="Bearer ali" bash "$ROUTER" <<<"${3:-}" 2>/dev/null)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
J(){ printf '%s' "$BODY" | jq -c "$1" 2>/dev/null; }
# bytes exatos de um arquivo (od: \n visível; "AUSENTE" se não existe)
B(){ [[ -f "$1" ]] && od -An -c "$1" | tr -s ' \n' ' ' || echo AUSENTE; }
# assinatura de tests/ (nome + bytes de cada arquivo)
tsig(){ ( cd "$P/tests" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum ) | md5sum; }

P="$PROBS/col/eb"
mkpkg(){ # $1 = "sem-saida" ⇒ pacote sem nenhuma tests/output (interativo)
  rm -rf "$P"; mkdir -p "$P/docs" "$P/tests/input" "$P/tests/output" "$P/sols/good"
  printf 'Leia.\n\n## Entrada\n\nx\n\n## Saída\n\ny\n' > "$P/docs/enunciado.md"
  printf '0\n' > "$P/tests/input/t0"; : > "$P/tests/output/t0"                          # N=0: saída esperada VAZIA
  printf 'abc' > "$P/tests/input/t1"; printf 'ABC' > "$P/tests/output/t1"               # SEM \n final
  printf '5\n\n\n' > "$P/tests/input/t2"; printf '5\n\n' > "$P/tests/output/t2"         # \n a mais no fim
  printf '1\n' > "$P/tests/input/sample1"; printf '1\n' > "$P/tests/output/sample1"
  printf '0\n' > "$P/tests/input/sample2"; : > "$P/tests/output/sample2"                # exemplo com saída VAZIA
  printf 'x' > "$P/tests/input/sample3"; printf 'y' > "$P/tests/output/sample3"
  [[ "${1:-}" == sem-saida ]] && rm -f "$P"/tests/output/*
  printf 'int main(){return 0;}\n' > "$P/sols/good/a.c"; printf 'Autor\n' > "$P/author"; printf 'SAMPLE=yes\n' > "$P/conf"
  printf '{"owner":"alice","public":false,"display_title":"EB"}' > "$P/.moj-meta.json"
  ( cd "$P" && git init -q . && git add -A . && git -c user.name=alice -c user.email=a@a commit -qm init ) 2>/dev/null
}
# o corpo de um push de clone INTOCADO: os testes como o /problems/source os entrega
clone_body(){
  call /problems/source GET '' 'id=col%23eb&tests=full'
  printf '%s' "$BODY" | jq -c '{id:"col#eb", base_rev:.rev, examples:.examples, tests:[.tests[] | {name, input, output}]}'
}

mkpkg; T0="$(tsig)"
echo "== push de clone intocado =="
BODYIN="$(clone_body)"
ck "source trouxe os 3 exemplos e os 3 ocultos"            '[[ "$(jq -c "[(.examples|length),(.tests|length)]" <<<"$BODYIN")" == "[3,3]" ]]'
call /problems/edit POST "$BODYIN"
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "t0: a saída esperada VAZIA segue lá (era o bug do xor)" '[[ -f "$P/tests/output/t0" && ! -s "$P/tests/output/t0" ]]'
ck "sample2: a saída esperada VAZIA do exemplo segue lá"   '[[ -f "$P/tests/output/sample2" && ! -s "$P/tests/output/sample2" ]]'
ck "t1: entrada e saída SEM \\n seguem sem (bytes de antes)" '[[ "$(B "$P/tests/input/t1")" == " a b c " && "$(B "$P/tests/output/t1")" == " A B C " ]]'
ck "t2: os \\n a mais seguem (bytes de antes)"             '[[ "$(B "$P/tests/input/t2")" == " 5 \\n \\n \\n " && "$(B "$P/tests/output/t2")" == " 5 \\n \\n " ]]'
ck "sample3 (sem \\n) segue sem"                           '[[ "$(B "$P/tests/input/sample3")" == " x " && "$(B "$P/tests/output/sample3")" == " y " ]]'
ck "tests/ idêntico byte a byte ao de antes do push"       '[[ "$(tsig)" == "$T0" ]]'

echo "== o mesmo texto com \\n normalizado (o editor manda assim) =="
call /problems/edit POST '{"id":"col#eb","examples":[{"input":"1\n","output":"1\n"},{"input":"0\n","output":""},{"input":"x\n","output":"y\n"}],
  "tests":[{"name":"t0","input":"0\n","output":""},{"name":"t1","input":"abc\n","output":"ABC\n"},{"name":"t2","input":"5\n","output":"5\n"}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "t1 e t2 ficam com os bytes de antes (texto igual)"     '[[ "$(B "$P/tests/input/t1")" == " a b c " && "$(B "$P/tests/input/t2")" == " 5 \\n \\n \\n " ]]'
ck "sample3 fica com os bytes de antes"                    '[[ "$(B "$P/tests/input/sample3")" == " x " ]]'

echo "== teste ALTERADO =="
call /problems/edit POST '{"id":"col#eb","tests":[{"name":"t0","input":"0\n","output":"nada\n"},{"name":"t1","input":"abd","output":"ABD"},{"name":"t2","input":"5\n","output":""}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "t0: saída vazia → texto gravado"                       '[[ "$(B "$P/tests/output/t0")" == " n a d a \\n " ]]'
ck "t1 alterado: normalizado (um \\n no fim)"             '[[ "$(B "$P/tests/input/t1")" == " a b d \\n " && "$(B "$P/tests/output/t1")" == " A B D \\n " ]]'
ck "t2: saída alterada para VAZIA fica vazia (existia)"    '[[ -f "$P/tests/output/t2" && ! -s "$P/tests/output/t2" ]]'
ck "t2: entrada intocada, bytes de antes"                  '[[ "$(B "$P/tests/input/t2")" == " 5 \\n \\n \\n " ]]'

echo "== teste NOVO com saída vazia =="
call /problems/edit POST '{"id":"col#eb","tests":[{"name":"t0","input":"0\n","output":"nada\n"},{"name":"t9","input":"0\n","output":""}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "t9 ganhou a saída esperada vazia (o pacote tem saídas)" '[[ -f "$P/tests/output/t9" && ! -s "$P/tests/output/t9" ]]'
ck "t1 e t2 (fora da lista) saíram"                        '[[ ! -e "$P/tests/input/t1" && ! -e "$P/tests/output/t2" ]]'

echo "== exemplo a menos =="
call /problems/edit POST '{"id":"col#eb","examples":[{"input":"1\n","output":"1\n"}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "sample2 e sample3 saíram (entrada e saída)"            '[[ ! -e "$P/tests/input/sample2" && ! -e "$P/tests/output/sample2" && ! -e "$P/tests/input/sample3" && ! -e "$P/tests/output/sample3" ]]'
ck "sample1 segue"                                         '[[ "$(B "$P/tests/output/sample1")" == " 1 \\n " ]]'

echo "== pacote SEM saída esperada nenhuma (interativo) =="
mkpkg sem-saida
call /problems/edit POST "$(clone_body)"
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "nenhuma saída esperada foi criada"                     '[[ -z "$(find "$P/tests/output" -type f 2>/dev/null)" ]]'
call /problems/edit POST '{"id":"col#eb","tests":[{"name":"t7","input":"7\n","output":""}],"examples":[{"input":"1\n","output":""}]}'
ck "teste e exemplo novos sem saída: nada criado"          '[[ -z "$(find "$P/tests/output" -type f 2>/dev/null)" ]]'
call /problems/edit POST '{"id":"col#eb","tests":[{"name":"t7","input":"7\n","output":"x\n"}]}'
ck "saída NÃO vazia é gravada mesmo assim"                 '[[ "$(B "$P/tests/output/t7")" == " x \\n " ]]'

echo "== pacote SEM saída e um corpo que traz saída: a vazia ganha o arquivo (1º push) =="
mkpkg sem-saida
call /problems/edit POST '{"id":"col#eb","examples":[{"input":"1\n","output":"1\n"},{"input":"0\n","output":""}],"tests":[{"name":"t0","input":"0\n","output":""},{"name":"t1","input":"1\n","output":"1\n"}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "sample2 e t0 (vazias) ganharam o arquivo"              '[[ -f "$P/tests/output/sample2" && ! -s "$P/tests/output/sample2" && -f "$P/tests/output/t0" && ! -s "$P/tests/output/t0" ]]'
ck "sample1 e t1 gravadas"                                 '[[ "$(B "$P/tests/output/sample1")" == " 1 \\n " && "$(B "$P/tests/output/t1")" == " 1 \\n " ]]'

echo "== /problems/create com saída vazia no corpo =="
echo '{"threshold":0,"allow":["alice"],"deny":[]}' > "$FIX/treino/var/contest-perms.json"
call /problems/create POST '{"repo":"col","prob":"ec","title":"EC","enunciado_md":"Leia.\n\n## Entrada\n\nx\n\n## Saída\n\ny\n","examples":[{"input":"1\n","output":"1\n"}],"tests":[{"name":"t0","input":"0\n","output":""},{"name":"t1","input":"1\n","output":"1\n"}]}'
ck "create 200/201"                                        '[[ "$OUT" == *"Status: 20"[01]* ]]'
ck "t0 nasce com a saída esperada vazia"                   '[[ -f "$PROBS/col/ec/tests/output/t0" && ! -s "$PROBS/col/ec/tests/output/t0" ]]'

echo "== renome por grupo e keep:true =="
mkpkg
call /problems/edit POST '{"id":"col#eb","score":{"enabled":true,"groups":[{"name":"g","weight":100,"glob":"g_*"}]},
  "tests":[{"name":"t1","group":"g","input":"abc\n","output":"ABC\n"},{"name":"t0","keep":true},{"name":"t2","input":"5\n","output":"5\n"}]}'
ck "edit 200"                                              '[[ "$OUT" == *"Status: 200"* ]]'
ck "t1 virou g_01 com os bytes de antes (sem \\n)"         '[[ "$(B "$P/tests/input/g_01")" == " a b c " && "$(B "$P/tests/output/g_01")" == " A B C " && ! -e "$P/tests/input/t1" ]]'
ck "keep: t0 com a saída VAZIA restaurada"                 '[[ "$(B "$P/tests/input/t0")" == " 0 \\n " && -f "$P/tests/output/t0" && ! -s "$P/tests/output/t0" ]]'
ck "t2 intocado: bytes de antes"                           '[[ "$(B "$P/tests/input/t2")" == " 5 \\n \\n \\n " ]]'

echo "RESULT: $pass passed, $fail failed"
(( fail == 0 ))
