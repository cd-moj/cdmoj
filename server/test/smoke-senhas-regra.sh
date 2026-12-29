#!/bin/bash
# SENHAS (lib/pwhash.sh, bin/pw-hash.py, bin/treino-senhas.sh; docs/ADMIN.md, "Senhas do Treino Livre"): a regra da senha escolhida no
# treino e a troca obrigatória do .admin. A conversão está no smoke-senhas.sh.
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
jq '.managed={by:"chefe.admin",birthdate:"2014-01-01",created_at:1}' "$T/users/ger/account.json" > "$T/a" && mv "$T/a" "$T/users/ger/account.json"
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

bash "$ROOT/bin/treino-senhas.sh" converter --apply >/dev/null 2>&1 || { echo "FAIL: conversão"; exit 1; }
login treino ana 'minha frase boa'; ATOK="$(jq -r .token <<<"$BODY")"
echo "== regra da senha escolhida (treino) =="
P1="$(jq -r .token <<<"$(login treino bia bia123; echo "$BODY")")"
troca(){ call /treino/profile/password POST "" "$P1" "$(jq -cn --arg o "$1" --arg n "$2" '{old_password:$o,new_password:$n}')"; }
troca bia123 curta;       ck "menos de 8 = 422 pass_short com o mínimo" '[[ "$(code)" == pass_short && "$(jq -r .error.min <<<"$BODY")" == 8 ]]'
for w in 12345678 abababab bia12345 password2026 qwerty12345 aaaaaaaa; do troca bia123 "$w"; ck "fraca: $w" '[[ "$(code)" == pass_weak ]]'; done
troca bia123 '!naoserve9'; ck "começar com ! = 422 pass_reserved" '[[ "$(code)" == pass_reserved ]]'
troca bia123 'um cavalo no telhado'; ck "boa: troca" '[[ "$(st)" == 200 && "$(stored bia)" =~ $HRE ]]'
login treino bia 'um cavalo no telhado'; ck "  e a nova entra" '[[ "$(st)" == 200 ]]'; login treino bia bia123; ck "  e a velha não" '[[ "$(st)" == 401 ]]'

echo "== troca obrigatória do .admin =="
login treino fraco.admin 123456; FT="$(jq -r .token <<<"$BODY")"; ck "o .admin marcado ainda entra no treino" '[[ "$(st)" == 200 && -n "$FT" ]]'
call /auth/status GET "contest=treino" "$FT" ""; ck "o status avisa" '[[ "$(jq -r .must_change_password <<<"$BODY")" == true ]]'
call /problems/mine GET "" "$FT" "";  ck "o resto = 403 password_change_required" '[[ "$(st)" == 403 && "$(code)" == password_change_required ]]'
call /treino/admin/contests GET "" "$FT" ""; ck "  painel também" '[[ "$(code)" == password_change_required ]]'
call /treino/profile GET "" "$FT" ""; ck "o perfil abre" '[[ "$(st)" == 200 ]]'
login shr fraco.admin 123456;         ck "a senha não abre o contest que usa as contas do treino" '[[ "$(code)" == password_change_required ]]'
P1="$FT"; troca 123456 navio-c-991;   ck "papel: 11 caracteres = pass_short com o mínimo 12" '[[ "$(code)" == pass_short && "$(jq -r .error.min <<<"$BODY")" == 12 ]]'
troca 123456 'navio-carta-9911';      ck "papel: 12 ou mais troca" '[[ "$(st)" == 200 ]]'
call /auth/status GET "contest=treino" "$FT" ""; ck "trocou: a conta volta a abrir tudo" '[[ "$(jq -r ".must_change_password // false" <<<"$BODY")" == false && ! -e "$T/users/fraco.admin/.must-change-password" ]]'
call /treino/admin/contests GET "" "$FT" ""; ck "  painel responde" '[[ "$(code)" != password_change_required ]]'
call /problems/mine GET "" "$ATOK" ""; ck "conta comum nunca é barrada por isto" '[[ "$(code)" != password_change_required ]]'

echo "RESULT: $pass passed, $fail failed"; (( fail == 0 ))
