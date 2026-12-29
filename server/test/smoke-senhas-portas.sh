#!/bin/bash
# SENHAS (lib/pwhash.sh, bin/pw-hash.py, bin/treino-senhas.sh; docs/ADMIN.md, "Senhas do Treino Livre"): as PORTAS que gravam senha do
# treino (todas em hash). A conversão está no smoke-senhas.sh.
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
echo "== toda porta que grava senha do treino grava hash =="
CTOK=chefe-tok; printf 'CONTEST=treino\nLOGIN=chefe.admin\nUSERFULLNAME=C\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/$CTOK"
pwof(){ jq -r "$1" <<<"$BODY"; }
call /admin/adduser POST "" $CTOK '{"contest":"treino","login":"novo1","fullname":"Novo"}'; P="$(pwof .password)"
ck "adduser" '[[ "$(st)" == 200 && "$(stored novo1)" =~ $HRE ]]'; login treino novo1 "$P"; ck "  e a senha devolvida entra" '[[ "$(st)" == 200 ]]'
call /admin/passwd POST "" $CTOK '{"contest":"treino","login":"novo1","newpass":"cavalo bateria grampo"}'; ck "passwd" '[[ "$(st)" == 200 && "$(stored novo1)" =~ $HRE ]]'
login treino novo1 'cavalo bateria grampo'; ck "  e entra" '[[ "$(st)" == 200 ]]'
call /treino/admin/managed-reset POST "" $CTOK '{"login":"ger"}'; P="$(pwof .password)"
ck "managed-reset: duas palavras + 4 dígitos" '[[ "$P" =~ ^[a-z0-9]+-[a-z0-9]+-[0-9]{4}$ && "$(stored ger)" =~ $HRE ]]'; login treino ger "$P"; ck "  e entra" '[[ "$(st)" == 200 ]]'
echo "== o que o mojinho manda: cadastro e /trocarsenha saem com quatro palavras =="
W4='^[a-z]+(-[a-z]+){3}$'
mkdir -p "$RUNDIR/secrets" "$T/var/telegram/by-tgid" "$T/var/telegram/by-login"; printf 'mojb_smoketoken' > "$RUNDIR/secrets/bot.token"; export BOT_TOKEN_FILE="$RUNDIR/secrets/bot.token"
echo 777 > "$T/var/telegram/by-login/novo1"; echo '{"telegram_id":777,"login":"novo1"}' > "$T/var/telegram/by-tgid/777.json"
call /treino/recover-password POST "" mojb_smoketoken '{"telegram_id":777}'; P="$(pwof .password)"
ck "/trocarsenha: quatro palavras" '[[ "$(pwof .login)" == novo1 && "$P" =~ $W4 && "$(stored novo1)" =~ $HRE ]]'; login treino novo1 "$P"; ck "  e entra" '[[ "$(st)" == 200 ]]'
call /treino/signup/telegram POST "" mojb_smoketoken '{"telegram_id":778,"first_name":"Bia","last_name":"Nunes"}'; P="$(pwof .password)"; U="$(pwof .login)"
ck "/participar: quatro palavras" '[[ "$(pwof .status)" == created && "$P" =~ $W4 && "$(stored "$U")" =~ $HRE ]]'; login treino "$U" "$P"; ck "  e entra" '[[ "$(st)" == 200 ]]'
WL="$ROOT/../mojinho-bot/palavras-para-senha"
ck "a lista: 2048 palavras, só a-z, sem repetir, e as 4 primeiras letras já dizem qual é" '[[ "$(grep -cxE "[a-z]{4,12}" "$WL") $(wc -l < "$WL") $(cut -c1-4 "$WL" | sort -u | wc -l)" == "2048 2048 2048" ]]'
gen(){ ( [[ -z "${2:-}" ]] || PASSWORD_WORDLIST="$2"; source "$ROOT/api/v1/lib/pwhash.sh"; for i in {1..60}; do "$1"; echo; done ); }
R="$(PASSWORD_WORDLIST="$WL" gen pw_gen_treino)"
FORA="$(tr '-' '\n' <<<"$R" | grep -vxFf "$WL")"; REP="$(awk -F- '{ delete v; for (i = 1; i <= NF; i++) if (v[$i]++) print }' <<<"$R")"
ck "60 sorteios: todos no formato, com palavras da lista, sem palavra repetida na mesma senha" '[[ "$(grep -cE "$W4" <<<"$R") $(sort -u <<<"$R" | wc -l)" == "60 60" && -z "$FORA$REP" ]]'
ck "sem a lista: quatro grupos de letras sorteadas, nunca uma senha vazia" '[[ "$(gen pw_gen_treino /nao-existe | grep -cE "^[a-z]{6}(-[a-z]{6}){3}\$")" == 60 && "$(gen pw_gen_contest /nao-existe | grep -cE "^[a-z]{6}[0-9]{4}\$")" == 60 ]]'
call /treino/admin/managed-create POST "" $CTOK '{"users":[{"fullname":"Um Dois","birthdate":"2014-01-01"},{"fullname":"","birthdate":"x"},{"fullname":"Tres Quatro","birthdate":"2014-01-01"}]}'
P="$(pwof '.created[1].password')"; ck "managed-create (lote com linha pulada no meio)" '[[ "$(stored um.dois)" =~ $HRE && "$(stored tres.quatro)" =~ $HRE ]]'
login treino tres.quatro "$P"; ck "  e cada senha é a da sua conta" '[[ "$(st)" == 200 ]]'
call /contest/admin/users-bulk POST "contest=treino" $CTOK '{"users":[{"login":"lote1","fullname":"L"},{"login":"lote2","fullname":"L","password":"12345678"}]}'
ck "users-bulk no treino: hash, e a senha fraca digitada é pulada" '[[ "$(stored lote1)" =~ $HRE && ! -e "$T/users/lote2/account.json" && "$(pwof ".skipped[0].reason")" == pass_weak ]]'
OTOK=org-tok; printf 'CONTEST=prova\nLOGIN=org.admin\nUSERFULLNAME=O\nLOGINAT=%s\n' "$NOW" > "$SESSIONDIR/$OTOK"
call /contest/admin/user-add POST "contest=prova" $OTOK '{"login":"time2","fullname":"T2","password":"1234"}'
ck "contest: senha curta segue valendo e fica legível (etiquetas)" '[[ "$(st)" == 200 && "$(jq -r .password "$CONTESTSDIR/prova/users/time2/account.json")" == 1234 ]]'
echo "== começo reservado: recusado em toda porta, no treino e nos contests =="
HX='$scrypt$ln=15,r=8,p=1,k=a1$AAAAAAAAAAAAAAAAAAAAAA==$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA='
for p in '!Barco-verde-71' "$HX"; do n="${p:0:8}"
  b(){ jq -cn --arg p "$p" "$1"; }
  call /admin/passwd POST "" $CTOK "$(b '{contest:"treino",login:"novo1",newpass:$p}')";                    ck "passwd ($n)" '[[ "$(code)" == pass_reserved ]]'
  call /admin/adduser POST "" $CTOK "$(b '{contest:"treino",login:"novo9",fullname:"N",password:$p}')";     ck "adduser ($n)" '[[ "$(code)" == pass_reserved && ! -e "$T/users/novo9/account.json" ]]'
  call /contest/admin/user-add POST "contest=prova" $OTOK "$(b '{login:"time3",password:$p}')";             ck "user-add ($n)" '[[ "$(code)" == pass_reserved ]]'
  call /contest/admin/users-set-password POST "contest=prova" $OTOK "$(b '{password:$p}')";                 ck "users-set-password ($n)" '[[ "$(code)" == pass_reserved && "$(jq -r .password "$CONTESTSDIR/prova/users/time1/account.json")" == gato1234 ]]'
  call /contest/admin/users-bulk POST "contest=prova" $OTOK "$(b '{users:[{login:"time4",password:$p}]}')"; ck "users-bulk ($n)" '[[ "$(pwof ".skipped[0].reason")" == pass_reserved ]]'
done
# inventário: escritor NOVO de `password:` numa rota ou lib tem de passar pela account_seal
INV="$(cd "$ROOT/api/v1" && grep -rlE 'password:\$(p|pw)\b.*uname_changes' handlers lib | sort | tr '\n' ' ')"
ck "inventário de quem monta account.json com senha" '[[ "$INV" == "handlers/contest/admin/users-bulk.sh lib/contest-create.sh lib/users-convert.sh lib/users.sh " ]]'

echo "RESULT: $pass passed, $fail failed"; (( fail == 0 ))
