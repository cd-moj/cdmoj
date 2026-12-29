#!/bin/bash
# LIMITE DE TENTATIVAS DE LOGIN (lib/pwhash.sh lg_enter/lg_ok/lg_clear; docs/ADMIN.md, "Senhas do Treino Livre"): 10 por navegador e 40 por IP em
# 10 min, por credencial; login nenhum é fechado para os outros. As contas aqui são em texto: o limite não depende do hash.
set -u
HERE="$(dirname "$(readlink -f "$0")")"; ROOT="$(cd "$HERE/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; trap 'rm -rf "$FIX"' EXIT
export CONTESTSDIR="$FIX/contests" SESSIONDIR="$FIX/sessions" RUNDIR="$FIX/run"
mkdir -p "$CONTESTSDIR" "$SESSIONDIR" "$RUNDIR"
source "$HERE/fixture.sh"
NOW="$EPOCHSECONDS"; T="$CONTESTSDIR/treino"; mkdir -p "$T/var" "$CONTESTSDIR/prova/var" "$CONTESTSDIR/shr/var" "$CONTESTSDIR/shr/users"
printf 'CONTEST_ID=treino\nCONTEST_END=%s\nSUPERADMINS=chefe.admin\n' "$((NOW+86400))" > "$T/conf"
printf 'CONTEST_ID=prova\nCONTEST_START=%s\nCONTEST_END=%s\n' "$((NOW-60))" "$((NOW+86400))" > "$CONTESTSDIR/prova/conf"
printf 'CONTEST_ID=shr\nCONTEST_START=%s\nCONTEST_END=%s\nUSERS_FROM=treino\n' "$((NOW-60))" "$((NOW+86400))" > "$CONTESTSDIR/shr/conf"
fx_user "$T" chefe.admin 'cobalto-girafa-88' Chefe; fx_user "$T" ana 'minha frase boa' Ana
fx_user "$CONTESTSDIR/prova" time1 gato1234 "Time 1"; fx_user "$CONTESTSDIR/prova" org.admin dono123456 Org
CTOK=chefe-tok; printf 'CONTEST=treino\nLOGIN=chefe.admin\nUSERFULLNAME=C\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/$CTOK"
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${OUT:0:300}"; ((fail++)); fi; }
# call <rota> <método> <query> <token> <corpo> [ip] [ua]
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="$3" HTTP_AUTHORIZATION="${4:+Bearer $4}" REMOTE_ADDR="${6:-10.0.0.1}" \
  HTTP_USER_AGENT="${7:-Firefox/1}" bash "$ROUTER" <<<"$5" 2>/dev/null)"; BODY="$(awk 'f{print} /^\r?$/{f=1}' <<<"$OUT")"; }
login(){ call /auth/login POST "contest=$1" "" "$(jq -cn --arg u "$2" --arg p "$3" '{username:$u,password:$p}')" "${4:-}" "${5:-}"; }
code(){ jq -r '.error.code // empty' <<<"$BODY"; }
st(){ sed -n '1s/^Status: \([0-9]*\).*/\1/p' <<<"$OUT"; }
echo "== limite de tentativas =="
G="$RUNDIR/login-guard"; rm -rf "$G"
for i in 1 2; do login treino ana errada$i 10.1.1.1 UA-A; done
ck "cada senha errada conta uma vez" '[[ "$(wc -l < "$G/treino/ana/10.1.1.1")" == 2 ]]'
for i in 3 4 5 6 7 8 9; do printf '%s UA_A 1.%s\n' "$EPOCHSECONDS" "$i"; done >> "$G/treino/ana/10.1.1.1"
login treino ana errada10 10.1.1.1 UA-A; ck "a 10ª ainda é 401" '[[ "$(st)" == 401 ]]'
login treino ana errada11 10.1.1.1 UA-A; ck "a 11ª = 429 too_many_attempts com a espera" '[[ "$(st)" == 429 && "$(code)" == too_many_attempts && "$(jq -r .error.retry_after <<<"$BODY")" -gt 0 && "$(jq -r .error.retry_after <<<"$BODY")" -le 600 ]]'
login treino ana 'minha frase boa' 10.1.1.1 UA-A; ck "barrado: nem a certa entra dali" '[[ "$(st)" == 429 ]]'
login shr ana 'minha frase boa' 10.1.1.1 UA-A;    ck "o contest compartilhado conta junto (a senha é a mesma)" '[[ "$(st)" == 429 ]]'
login treino ana 'minha frase boa' 10.1.1.1 UA-B; ck "outro navegador do mesmo IP entra" '[[ "$(st)" == 200 ]]'
login treino ana 'minha frase boa' 10.2.2.2 UA-A; ck "outro IP entra" '[[ "$(st)" == 200 ]]'
login treino chefe.admin 'cobalto-girafa-88' 10.1.1.1 UA-A; ck "outro login do mesmo IP entra" '[[ "$(st)" == 200 ]]'
ck "a recusa vai à trilha do contest" 'grep -q "too_many_attempts	429" "$T/var/login-refused.log"'
n1="$(wc -l < "$G/treino/ana/10.1.1.1")"; login treino ana x 10.1.1.1 UA-A; ck "tentativa barrada não conta (não estende a espera)" '[[ "$(wc -l < "$G/treino/ana/10.1.1.1")" == "$n1" ]]'
sed -i "s/^[0-9]*/$((NOW-700))/" "$G/treino/ana/10.1.1.1"; login treino ana 'minha frase boa' 10.1.1.1 UA-A; ck "passada a janela, entra" '[[ "$(st)" == 200 ]]'
for i in 1 2 3; do login treino ana errada 10.3.3.3 UA-A; done; login treino ana 'minha frase boa' 10.3.3.3 UA-A
ck "acertou: as tentativas deste navegador saem" '[[ ! -s "$G/treino/ana/10.3.3.3" ]]'
for i in $(seq 1 40); do printf '%s UA-%s 1.1\n' "$EPOCHSECONDS" "$i"; done > "$G/treino/ana/10.4.4.4"
login treino ana 'minha frase boa' 10.4.4.4 UA-NOVO; ck "teto por IP somando navegadores (trocar de navegador não zera)" '[[ "$(st)" == 429 ]]'
call /admin/passwd POST "" $CTOK '{"contest":"treino","login":"ana","newpass":"outra frase boa"}'
login treino ana 'outra frase boa' 10.4.4.4 UA-NOVO; ck "senha nova zera a conta" '[[ "$(st)" == 200 ]]'
login treino ninguem x 10.5.5.5 UA-A; ck "login que não existe também conta" '[[ "$(st)" == 401 && "$(cat "$G"/treino/.sem-conta-*/10.5.5.5 | wc -l)" == 1 ]]'
ck "  e o que foi digitado não vira nome de arquivo" '[[ -z "$(find "$G" -name "*ninguem*")" ]]'
for i in 2 3 4 5 6 7 8 9 10; do printf '%s UA_A 1.%s\n' "$EPOCHSECONDS" "$i"; done >> "$(ls "$G"/treino/.sem-conta-*/10.5.5.5)"
login treino ninguem x 10.5.5.5 UA-A; ck "  e é barrado igual" '[[ "$(st)" == 429 ]]'
for i in 1 2 3 4 5 6 7 8 9 10; do printf '%s UA_A 1.%s\n' "$EPOCHSECONDS" "$i"; done > "$G/treino/ana/2804_14c_1_2"
login treino ana 'outra frase boa' 2804:14c:1:2:aa:bb:cc:dd UA-A; ck "IPv6: trocar de endereço na mesma rede /64 não zera" '[[ "$(st)" == 429 ]]'
login treino ana 'outra frase boa' 2804:14c:1:3::9 UA-A;          ck "  outra rede entra" '[[ "$(st)" == 200 ]]'
for i in $(seq 1 16); do login prova time1 errada 10.6.6.6 UA-P > /dev/null & done; wait
OKN="$(grep -c . "$G/prova/time1/10.6.6.6")"; ck "pedidos ao mesmo tempo não furam o teto (contadas: $OKN)" '(( OKN == 10 ))'
mkdir -p "$G"; : > "$G/off"; login prova time1 gato1234 10.6.6.6 UA-P; ck "run/login-guard/off desliga sem restart" '[[ "$(st)" == 200 ]]'; rm -f "$G/off"
LOGIN_FAIL_MAX=0 login prova time1 gato1234 10.6.6.6 UA-P; ck "LOGIN_FAIL_MAX=0 desliga" '[[ "$(st)" == 200 ]]'
echo "RESULT: $pass passed, $fail failed"; (( fail == 0 ))
