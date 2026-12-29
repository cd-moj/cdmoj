#!/bin/bash
# SENHAS (lib/pwhash.sh, bin/pw-hash.py, bin/treino-senhas.sh; docs/ADMIN.md, "Senhas do Treino Livre"): a conversão do treino para hash e
# o login com ela. Os contests seguem em texto. Irmãos: smoke-senhas-portas.sh, smoke-senhas-regra.sh, smoke-login-limite.sh.
set -u
HERE="$(dirname "$(readlink -f "$0")")"; ROOT="$(cd "$HERE/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; trap 'rm -rf "$FIX"' EXIT
export CONTESTSDIR="$FIX/contests" SESSIONDIR="$FIX/sessions" RUNDIR="$FIX/run"
mkdir -p "$CONTESTSDIR" "$SESSIONDIR" "$RUNDIR/secrets"
source "$HERE/fixture.sh"
export BOT_TOKEN_FILE="$RUNDIR/secrets/bot.token"; printf 'mojb_teste' > "$BOT_TOKEN_FILE"
NOW="$EPOCHSECONDS"; T="$CONTESTSDIR/treino"; mkdir -p "$T/var" "$CONTESTSDIR/prova/var" "$CONTESTSDIR/shr/var"
printf 'CONTEST_ID=treino\nCONTEST_END=%s\nSUPERADMINS=chefe.admin\n' "$((NOW+86400))" > "$T/conf"
printf 'CONTEST_ID=prova\nCONTEST_START=%s\nCONTEST_END=%s\n' "$((NOW-60))" "$((NOW+86400))" > "$CONTESTSDIR/prova/conf"
printf 'CONTEST_ID=shr\nCONTEST_START=%s\nCONTEST_END=%s\nUSERS_FROM=treino\nSHARED_ADMIN=fraco.admin\n' "$((NOW-60))" "$((NOW+86400))" > "$CONTESTSDIR/shr/conf"
mkdir -p "$CONTESTSDIR/shr/users"
fx_user "$T" chefe.admin 'cobalto-girafa-88' Chefe; fx_user "$T" fraco.admin 123456 Fraco
fx_user "$T" ana 'minha frase boa' Ana; fx_user "$T" bia bia123 Bia; fx_user "$T" 'zé' x Ze 2>/dev/null; rm -rf "$T/users/zé"
fx_user "$T" nl $'duas\nlinhas' Nl; fx_user "$T" fora '!abcdef' Fora; fx_user "$T" ger naviocarta99 Ger
fx_user "$T" fimnl $'termina com linha\n' Fimnl
jq '.managed={by:"chefe.admin",birthdate:"2014-01-01",created_at:1}' "$T/users/ger/account.json" > "$T/a" && mv "$T/a" "$T/users/ger/account.json"
printf 'CONTEST=shr\nLOGIN=fraco.admin\nUSERFULLNAME=F\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/tok-shr"; printf 'CONTEST=treino\nLOGIN=fraco.admin\nUSERFULLNAME=F\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/tok-tre"
printf 'CONTEST=shr\nLOGIN=ana\nUSERFULLNAME=A\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/tok-ana"
fx_user "$CONTESTSDIR/prova" time1 gato1234 "Time 1"; fx_user "$CONTESTSDIR/prova" org.admin dono123456 Org
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${OUT:0:300}"; ((fail++)); fi; }
# call <rota> <método> <query> <token> <corpo> [ip] [ua]
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="$3" HTTP_AUTHORIZATION="${4:+Bearer $4}" REMOTE_ADDR="${6:-10.0.0.1}" \
  HTTP_USER_AGENT="${7:-Firefox/1}" bash "$ROUTER" <<<"$5" 2>/dev/null)"; BODY="$(awk 'f{print} /^\r?$/{f=1}' <<<"$OUT")"; }
login(){ call /auth/login POST "contest=$1" "" "$(jq -cn --arg u "$2" --arg p "$3" '{username:$u,password:$p}')" "${4:-}" "${5:-}"; }
code(){ jq -r '.error.code // empty' <<<"$BODY"; }
st(){ sed -n '1s/^Status: \([0-9]*\).*/\1/p' <<<"$OUT"; }
stored(){ jq -r .password "$T/users/$1/account.json"; }
HRE='^\$scrypt\$'

echo "== antes de ligar: tudo como sempre =="
login treino ana 'minha frase boa'; ck "conta do treino em texto entra" '[[ "$(st)" == 200 ]]'
login prova time1 gato1234;         ck "conta do contest entra" '[[ "$(st)" == 200 ]]'
login treino fora '!abcdef';        ck "conta desabilitada não entra nem com o texto guardado" '[[ "$(st)" == 401 ]]'

login treino fimnl 'termina com linha'; ck "senha guardada com quebra de linha no fim entra" '[[ "$(st)" == 200 ]]'

echo "== a conversão =="
OUT="$(bash "$ROOT/bin/treino-senhas.sh" converter 2>&1)"
ck "prévia não grava nada" '[[ "$OUT" == *"PRÉVIA"* && "$(stored ana)" == "minha frase boa" && ! -e "$RUNDIR/secrets/password.pepper" ]]'
ck "prévia aponta o .admin fraco e não mostra senha" '[[ "$OUT" == *"fraco.admin"* && "$OUT" != *123456* && "$OUT" != *"minha frase"* ]]'
# um cadastro no meio da conversão, ainda em texto: o python3 da frente o cria quando o lote dos hashes é pedido
mkdir -p "$FIX/bin"; PY="$(command -v python3)"
printf '#!/bin/bash\n[[ "${!#}" == lines && ! -e "%s/feito" ]] && { : > "%s/feito"; mkdir -p "%s/users/meio"; echo %q > "%s/users/meio/account.json"; }\nexec "%s" "$@"\n' \
  "$FIX" "$FIX" "$T" '{"login":"meio","password":"chegou no meio"}' "$T" "$PY" > "$FIX/bin/python3"; chmod +x "$FIX/bin/python3"
OUT="$(PATH="$FIX/bin:$PATH" bash "$ROOT/bin/treino-senhas.sh" converter --apply 2>&1)"; rc=$?
ck "a conta que chegou no meio também sai em hash" '[[ -e "$FIX/feito" && "$(stored meio)" =~ $HRE && "$OUT" == *"ainda em texto: 0"* ]]'
ck "a sessão de contest da conta marcada cai; a do treino e as dos outros ficam" '[[ ! -e "$SESSIONDIR/tok-shr" && -e "$SESSIONDIR/tok-tre" && -e "$SESSIONDIR/tok-ana" ]]'
ck "aplica (rc 0, todas conferem)" '(( rc == 0 )) && [[ "$OUT" == *"falhas: 0"* && "$OUT" == *", 0 sem conferir"* ]]'
ck "as contas do treino ficam em hash; a desabilitada não muda" '[[ "$(stored ana)" =~ $HRE && "$(stored nl)" =~ $HRE && "$(stored fora)" == "!abcdef" ]]'
ck "nenhuma senha em texto sobrou" '! grep -rqF -e "minha frase boa" -e naviocarta99 "$T"'
ck "contest continua em texto" '[[ "$(jq -r .password "$CONTESTSDIR/prova/users/time1/account.json")" == gato1234 ]]'
ck "segredo do servidor só do dono (600)" '[[ "$(stat -c %a "$RUNDIR/secrets/password.pepper")" == 600 ]]'
ck "lista das fracas: só login e motivo" 'grep -q "^bia	" "$RUNDIR/secrets/senhas-fracas.tsv" && ! grep -q bia123 "$RUNDIR/secrets/senhas-fracas.tsv"'
H="$(stored ana)"; PEP="$(<"$RUNDIR/secrets/password.pepper")"
OUT="$(bash "$ROOT/bin/treino-senhas.sh" converter --apply 2>&1)"
ck "rodar de novo não muda hash nem segredo" '[[ "$(stored ana)" == "$H" && "$(<"$RUNDIR/secrets/password.pepper")" == "$PEP" ]]'

echo "== login com hash =="
login treino ana 'minha frase boa'; ck "a mesma senha entra" '[[ "$(st)" == 200 ]]'; ATOK="$(jq -r .token <<<"$BODY")"
login treino nl $'duas\nlinhas';    ck "senha com quebra de linha entra" '[[ "$(st)" == 200 ]]'
login treino fimnl 'termina com linha'; ck "a que terminava com quebra de linha também" '[[ "$(st)" == 200 ]]'
login treino ana 'minha frase';     ck "senha errada = 401 bad_creds" '[[ "$(st)" == 401 && "$(code)" == bad_creds ]]'
login treino ana "$H";              ck "o hash copiado não serve de senha" '[[ "$(st)" == 401 ]]'
login shr ana 'minha frase boa';    ck "contest que usa as contas do treino entra" '[[ "$(st)" == 200 ]]'
mv "$RUNDIR/secrets/password.pepper" "$FIX/pep"
login treino ana 'minha frase boa'; ck "sem o segredo: 503, não 'senha errada'" '[[ "$(st)" == 503 && "$(code)" == auth_unavailable ]]'
call /treino/recover-password POST "" mojb_teste '{"telegram_id":"1"}'
CT="$(bash -c 'source "'"$ROOT"'/api/v1/lib/common.sh"; source "'"$ROOT"'/api/v1/lib/roles.sh"; source "'"$ROOT"'/api/v1/lib/users.sh"; user_set_password treino ana trocadasemsegredo; echo rc=$?' 2>/dev/null)"
ck "sem o segredo, senha nova NÃO é gravada em texto" '[[ "$CT" == rc=1 && "$(stored ana)" == "$H" ]]'
mv "$FIX/pep" "$RUNDIR/secrets/password.pepper"

echo "== o que não é nosso não vale como hash =="
v(){ printf '%s\n%s' "$1" "$2" | PASSWORD_PEPPER_FILE="$RUNDIR/secrets/password.pepper" python3 -I "$ROOT/bin/pw-hash.py" verify 2>/dev/null; echo $?; }
ck "verify: 0 confere, 10 não confere" '[[ "$(v "$H" "minha frase boa")" == 0 && "$(v "$H" outra)" == 10 ]]'
OUT="$(for m in 70000 60000 55000 50000 45000 40000 30000; do ( ulimit -v $m; v "$H" "minha frase boa" ); done | tr '\n' ' ')"
ck "falta de memória não é 'não confere' ($OUT)" '[[ " $OUT" != *" 10 "* && "$OUT" == *[1-9]* ]]'
OUT="$(v "${H/ln=15,r=8/ln=18,r=16}" x)"; ck "custo que não gravamos é recusado" '[[ "$OUT" == 3 ]]'
OUT="$(bash -c 'source "'"$ROOT"'/api/v1/lib/common.sh"; source "'"$ROOT"'/api/v1/lib/roles.sh"; source "'"$ROOT"'/api/v1/lib/users.sh"; user_set_password treino bia "$1"; echo rc=$?' _ "$H" 2>/dev/null)"
ck "hash pronto não entra como senha nova" '[[ "$OUT" == rc=1 && "$(stored bia)" != "$H" ]]'
fx_user "$CONTESTSDIR/prova" copia "$H" Copia; login prova copia 'minha frase boa'; ck "num contest, o texto de um hash é só um texto" '[[ "$(st)" == 401 ]]'

echo "RESULT: $pass passed, $fail failed"; (( fail == 0 ))
