#!/bin/bash
# Smoke test dos handlers de index/contest/submission/admin/ops contra um FIXTURE
# store-v2 auto-contido (contest "handson" + treino mínimo). Antes rodava contra a
# base real; os contests legados foram arquivados em contests-legado/. Invoca
# router.sh simulando o ambiente CGI, como server/test/smoke.sh.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"   # .../server
ROUTER="$ROOT/api/v1/router.sh"

FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; SPOOL="$(mktemp -d)"; NEWS="$(mktemp -d)"
trap 'rm -rf "$FIX" "$SESS" "$SPOOL" "$NEWS"' EXIT

CONTEST=handson
ADMIN=hands.admin
SID="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"   # 32 hex, como um md5

source "$(dirname "$(readlink -f "$0")")/fixture.sh"

C="$FIX/$CONTEST"
mkdir -p "$C/var" "$C/enunciados"
{ printf 'CONTEST_ID=%s\nCONTEST_NAME="Hands On"\nCONTEST_TYPE=icpc\n' "$CONTEST"
  printf 'CONTEST_START=1000\nCONTEST_END=2000\nUSER_STORE=v2\n'
  printf "PROBS=(f0 col/pa 'Prob A' A 'col#pa' f1 col/pb 'Prob B' B 'col#pb' f2 col/pc 'Prob C' C 'col#pc' f3 col/pd 'Prob D' D 'col#pd')\n"
} > "$C/conf"
for k in pa pb pc pd; do printf '<h1>col#%s</h1>' "$k" > "$C/enunciados/col#$k.html"; done
# fx_user cria users/<login>/{account.json,history,submissions,mojlog,results}
fx_user "$C" "$ADMIN" adm "Admin Handson"
fx_user "$C" alice    a   "Alice Silva"
fx_user "$C" hands.judge j "Juiz Um"
fx_user "$C" hands.mon   m "Monitor Um"
printf '5:col#pa:C:Accepted,100p:1718000000:%s\n' "$SID" > "$C/users/alice/history"
printf 'int main(){return 0;}\n' > "$C/users/alice/submissions/$SID.c"
printf '<html>report</html>\n' | gzip -6 > "$C/users/alice/mojlog/$SID.html.gz"   # formato atual (.gz)

# treino mínimo p/ /index/open_training
T="$FIX/treino"; mkdir -p "$T/var"
{ printf 'CONTEST_ID=treino\nCONTEST_NAME="Treino"\nCONTEST_TYPE=lista-publica\n'
  printf 'CONTEST_START=1000\nCONTEST_END=9999999999\nUSER_STORE=v2\nSUPERADMINS=plat.admin\n'; } > "$T/conf"
fx_user "$T" alice a "Alice Silva"
fx_user "$T" plat.admin p "Plataforma"   # super-admin do treino: as /ops exigem sessão DO TREINO (16/10/2026)
printf '1718000000:col#pa:C:Accepted,100p:1718000000:t1\n' > "$T/users/alice/history"

# Forja tokens de sessão (mesmo formato de create_session em lib/auth.sh).
TOKEN="11111111-2222-3333-4444-555555555555"
cat > "$SESS/$TOKEN" <<EOF
CONTEST="$CONTEST"
LOGIN="$ADMIN"
USERFULLNAME="Admin Handson"
LOGINAT=$EPOCHSECONDS
EOF
TTOK="77777777-6666-5555-4444-333333333333"   # super-admin com sessão do treino (as /ops)
cat > "$SESS/$TTOK" <<EOF
CONTEST="treino"
LOGIN="plat.admin"
USERFULLNAME="Plataforma"
LOGINAT=$EPOCHSECONDS
EOF
NTOK="99999999-8888-7777-6666-555555555555"
cat > "$SESS/$NTOK" <<EOF
CONTEST="$CONTEST"
LOGIN="alice"
USERFULLNAME="Alice Silva"
LOGINAT=$EPOCHSECONDS
EOF
JTOK="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
cat > "$SESS/$JTOK" <<EOF
CONTEST="$CONTEST"
LOGIN="hands.judge"
USERFULLNAME="Juiz Um"
LOGINAT=$EPOCHSECONDS
EOF
MTOK="12121212-3434-5656-7878-909090909090"
cat > "$SESS/$MTOK" <<EOF
CONTEST="$CONTEST"
LOGIN="hands.mon"
USERFULLNAME="Monitor Um"
LOGINAT=$EPOCHSECONDS
EOF

pass=0; fail=0
check(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1"; echo "      out: ${OUT:0:500}"; ((fail++)); fi; }
# RUNDIR no fixture: sem ele o handler cai no default do common.conf e o teste escreve no run/
# de verdade (o /index/contests cacheia a varredura dos conf lá dentro).
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="$3" \
  HTTP_AUTHORIZATION="${4:+Bearer $4}" \
  CONTESTSDIR="$FIX" SESSIONDIR="$SESS" SPOOLDIR="$SPOOL" NEWSDIR="$NEWS" RUNDIR="$FIX/run" \
  bash "$ROUTER" <<<"${5:-}" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }

okstatus(){ [[ "$OUT" == *"Status: 200"* ]]; }
jvalid(){ printf '%s' "$BODY" | jq -e . >/dev/null 2>&1; }

echo "== index/news (empty NEWSDIR) =="
call "/index/news" GET "" ""
check "news 200 + valid JSON" 'okstatus && jvalid'
check "news has news[] array" '[[ "$BODY" == *\"news\":\[* ]]'

echo "== index/contests =="
call "/index/contests" GET "page=1" ""
check "contests 200 + valid JSON" 'okstatus && jvalid'
check "contests has open/upcoming/closed" '[[ "$BODY" == *\"open\":* && "$BODY" == *\"closed\":* ]]'
check "handson classified as closed" 'printf "%s" "$BODY" | jq -e ".closed.items + .open + .upcoming | map(.id) | index(\"$CONTEST\")" >/dev/null'
check "closed has pagination" 'printf "%s" "$BODY" | jq -e ".closed.total >= 1 and .closed.page==1" >/dev/null'

echo "== index/open_training (treino fixture) =="
call "/index/open_training" GET "" ""
check "open_training 200 + valid JSON" 'okstatus && jvalid'
check "top_users present" 'printf "%s" "$BODY" | jq -e ".top_users|type==\"array\"" >/dev/null'
check "recent_solved present" 'printf "%s" "$BODY" | jq -e ".recent_solved|type==\"array\"" >/dev/null'

echo "== contest/basic (public) =="
call "/contest/basic" GET "contest=$CONTEST" ""
check "basic 200 + valid JSON" 'okstatus && jvalid'
check "basic has name/id/start/end/locale" 'printf "%s" "$BODY" | jq -e ".contest_id==\"$CONTEST\" and (.start_time|type==\"number\") and (.end_time|type==\"number\") and (.locale|type==\"string\")" >/dev/null'
check "basic has login_start_time" 'printf "%s" "$BODY" | jq -e ".login_start_time|type==\"number\"" >/dev/null'
call "/contest/basic" GET "contest=naoexiste-xyz" ""
check "basic unknown contest -> 404" '[[ "$OUT" == *"Status: 404"* ]]'

echo "== contest/userinfo (Bearer) =="
call "/contest/userinfo" GET "contest=$CONTEST" "$TOKEN"
check "userinfo 200 + valid JSON" 'okstatus && jvalid'
check "userinfo login==admin & is_admin true" 'printf "%s" "$BODY" | jq -e ".login==\"$ADMIN\" and .is_admin==true" >/dev/null'
call "/contest/userinfo" GET "contest=$CONTEST" ""
check "userinfo no token -> 401" '[[ "$OUT" == *"Status: 401"* ]]'

echo "== contest/navbuttons (Bearer, admin) =="
call "/contest/navbuttons" GET "contest=$CONTEST" "$TOKEN"
check "navbuttons 200 + valid JSON" 'okstatus && jvalid'
check "admin sees Todas Submissões & Administração & Logout" 'printf "%s" "$BODY" | jq -e "[.buttons[].label] as \$l | (\$l|index(\"Todas Submissões\")) and (\$l|index(\"Administração\")) and (\$l|index(\"Logout\"))" >/dev/null'
check "navbuttons base has Contest/Score/Clarification" 'printf "%s" "$BODY" | jq -e "[.buttons[].label] as \$l | (\$l|index(\"Contest\")) and (\$l|index(\"Score\")) and (\$l|index(\"Clarification\"))" >/dev/null'

echo "== contest/problems (Bearer) =="
call "/contest/problems" GET "contest=$CONTEST" "$TOKEN"
check "problems 200 + valid JSON" 'okstatus && jvalid'
check "problems has 4 items (PROBS/5)" 'printf "%s" "$BODY" | jq -e ".problems|length==4" >/dev/null'
check "problems short_names A..D" 'printf "%s" "$BODY" | jq -e "[.problems[].short_name]==[\"A\",\"B\",\"C\",\"D\"]" >/dev/null'
# o CORPO do enunciado não vem mais na lista (ver smoke-contest-statement.sh): só a existência
check "problem has problem_id & has_statement_* keys" 'printf "%s" "$BODY" | jq -e ".problems[0]|has(\"problem_id\") and has(\"has_statement_html\") and has(\"has_statement_pdf\")" >/dev/null'
check "e NÃO traz o corpo do enunciado"  'printf "%s" "$BODY" | jq -e ".problems[0]|has(\"statement_html_b64\")|not" >/dev/null'

echo "== contest/news + resources (optional empty) =="
call "/contest/news" GET "contest=$CONTEST" "$TOKEN"
check "contest/news empty items" 'okstatus && [[ "$BODY" == *\"items\":\[\]* ]]'
call "/contest/resources" GET "contest=$CONTEST" "$TOKEN"
check "contest/resources empty items" 'okstatus && [[ "$BODY" == *\"items\":\[\]* ]]'

echo "== contest/history (Bearer, TXT) =="
call "/contest/history" GET "contest=$CONTEST" "$TOKEN"
check "history 200 (TXT)" 'okstatus'
check "history lines only for logged user (or empty)" '[[ -z "$BODY" ]] || ! printf "%s" "$BODY" | awk -F: -v u="$ADMIN" "\$2!=u{exit 1}"'
call "/contest/history" GET "contest=$CONTEST" "$NTOK"
check "history alice has her AC line" 'okstatus && [[ "$BODY" == *"$SID"* ]]'

echo "== contest/balloons =="
call "/contest/balloons" GET "contest=$CONTEST" ""
check "balloons 200 + valid JSON" 'okstatus && jvalid'
check "balloons default palette A=FFFFFF C=FF0000" 'printf "%s" "$BODY" | jq -e ".balloons.A==\"FFFFFF\" and .balloons.C==\"FF0000\" and .balloons.O==\"A3794D\"" >/dev/null'

echo "== contest/regions (empty default) =="
call "/contest/regions" GET "contest=$CONTEST" ""
check "regions 200 empty" 'okstatus && [[ "$BODY" == *\"regions\":\[\]* ]]'

echo "== contest/score (TXT, mode line, gerado de users/*/metrics.json) =="
call "/contest/score" GET "contest=$CONTEST" ""
check "score 200 (TXT)" 'okstatus'
check "score first line is a known mode (+ flags, ex.: icpc s)" '[[ "$(printf "%s" "$BODY" | head -1)" =~ ^(icpc|obi|treino|heuristic|outro|custom)( [a-z]+)*$ ]]'
check "score has alice row (metrics-driven)" '[[ "$BODY" == *alice* ]]'
check "placar gerado em var/placar.txt" '[[ -s "$FIX/$CONTEST/var/placar.txt" ]]'

echo "== contest/allsubmissions (Bearer, admin, TXT 9 fields) =="
call "/contest/allsubmissions" GET "contest=$CONTEST" "$TOKEN"
check "allsubmissions 200 (TXT)" 'okstatus'
check "allsubmissions has >=9 colon-fields" '[[ -n "$BODY" ]] && [[ "$(printf "%s" "$BODY" | head -1 | awk -F: "{print NF}")" -ge 9 ]]'
check "allsubmissions resolve fullname do account.json" '[[ "$BODY" == *"Alice Silva"* ]]'
check "allsubmissions: campo 4 = linguagem (não vazio, id [a-z0-9+]) em toda linha" 'printf "%s\n" "$BODY" | awk -F: "\$4 !~ /^[A-Za-z0-9+#.-]+\$/ {bad=1} END {exit bad+0}"'

echo "== contest/allsubmissions ANÔNIMA (.judge/.mon: sem login/fullname) =="
call "/contest/allsubmissions" GET "contest=$CONTEST" "$JTOK"
check "judge: 200 e >=9 campos (aridade preservada)" 'okstatus && [[ -n "$BODY" ]] && [[ "$(printf "%s" "$BODY" | head -1 | awk -F: "{print NF}")" -ge 9 ]]'
check "judge: campo 2 (login) VAZIO em todas as linhas" 'printf "%s\n" "$BODY" | awk -F: "\$2 != \"\" {bad=1} END {exit bad+0}"'
check "judge: corpo NÃO contém login nem fullname" '[[ "$BODY" != *alice* && "$BODY" != *"Alice Silva"* ]]'
call "/contest/allsubmissions" GET "contest=$CONTEST" "$MTOK"
check "mon: 200 anônima (sem login)" 'okstatus && [[ -n "$BODY" && "$BODY" != *alice* ]]'

echo "== contest/final-verdicts (Bearer, judge) =="
call "/contest/final-verdicts" GET "contest=$CONTEST" "$TOKEN"
check "final-verdicts 200 + Accepted in list" 'okstatus && jvalid && (printf "%s" "$BODY" | jq -e ".verdicts|index(\"Accepted\")" >/dev/null)'

echo "== contest/set-verdict (POST judge) =="
call "/contest/set-verdict" POST "contest=$CONTEST" "$TOKEN" '{"id":"'"$SID"'","problem_id":"col#pa","verdict":"Accepted","username":"alice"}'
check "set-verdict queued" 'okstatus && [[ "$BODY" == *\"status\":\"queued\"* ]]'
check "set-verdict spool file created" '[[ -n "$(ls "$SPOOL"/$CONTEST:*:setverdict:col#pa 2>/dev/null)" ]]'
check "set-verdict vai ao audit do contest (quem pediu, alvo, veredicto)" 'grep -qP "\tset-verdict\tid=[0-9a-f]+ user=alice prob=col#pa verdict=Accepted$" "$C/var/admin-audit.log"'

echo "== contest/rejudge (POST admin, store-v2) =="
call "/contest/rejudge" POST "contest=$CONTEST" "$TOKEN" '{"ids":["'"$SID"'"]}'
check "rejudge count==1" 'okstatus && (printf "%s" "$BODY" | jq -e ".count==1" >/dev/null)'
check "rejudge spool file created" '[[ -n "$(ls "$SPOOL"/$CONTEST:*:rejulgar:* "$SPOOL"/$CONTEST:*:submit:* 2>/dev/null)" ]]'
check "rejudge marcou history provisório" 'grep -q "Not Answered Yet" "$C/users/alice/history"'
# restaura o veredicto p/ os checks seguintes
printf '5:col#pa:C:Accepted,100p:1718000000:%s\n' "$SID" > "$C/users/alice/history"

echo "== submission/source (Bearer) =="
call "/submission/source" GET "contest=$CONTEST&time=1718000000&id=$SID" "$TOKEN"
check "source 200 returns code" 'okstatus && [[ "$BODY" == *"int main"* ]]'
call "/submission/source" GET "contest=$CONTEST&time=1718000000&id=deadbeef" "$TOKEN"
check "source bad id -> 400" '[[ "$OUT" == *"Status: 400"* ]]'

echo "== submission/log (Bearer) =="
call "/submission/log" GET "contest=$CONTEST&time=1718000000&id=$SID" "$TOKEN"
check "log 200 returns report (gz descomprimido sem Accept-Encoding)" 'okstatus && [[ "$BODY" == *report* ]] && [[ "$OUT" != *"Content-Encoding: gzip"* ]]'
# corpo BINÁRIO (gzip): vai p/ arquivo — $(…) engole NUL; o python separa cabeçalho/corpo em bytes
HTTP_ACCEPT_ENCODING="gzip, br" PATH_INFO=/submission/log REQUEST_METHOD=GET QUERY_STRING="contest=$CONTEST&time=1718000000&id=$SID" HTTP_AUTHORIZATION="Bearer $TOKEN" \
  CONTESTSDIR="$FIX" SESSIONDIR="$SESS" SPOOLDIR="$SPOOL" NEWSDIR="$NEWS" RUNDIR="$FIX/run" bash "$ROUTER" </dev/null > "$FIX/log.raw" 2>/dev/null
OUT="$(head -c 400 "$FIX/log.raw" | tr -d '\0')"
check "log com Accept-Encoding gzip: Content-Encoding e corpo comprimido" '[[ "$OUT" == *"Content-Encoding: gzip"* ]] && [[ "$(python3 -c "import sys;d=open(sys.argv[1],\"rb\").read();i=d.find(b\"\\r\\n\\r\\n\");sys.stdout.buffer.write(d[i+4:])" "$FIX/log.raw" | gzip -dc 2>/dev/null)" == *report* ]]'

echo "== admin/adduser + passwd (POST admin) — uses temp contest copy =="
TMPC="$(mktemp -d)"
cp -r "$C" "$TMPC/$CONTEST"
SESS2="$(mktemp -d)"
cp "$SESS/$TOKEN" "$SESS2/$TOKEN"
acall(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="$3" \
  HTTP_AUTHORIZATION="${4:+Bearer $4}" \
  CONTESTSDIR="$TMPC" SESSIONDIR="$SESS2" SPOOLDIR="$SPOOL" NEWSDIR="$NEWS" RUNDIR="$TMPC/run" \
  bash "$ROUTER" <<<"${5:-}" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }

acall "/admin/adduser" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","login":"smoketest.user","fullname":"Smoke Test User","email":"x@y.z"}'
check "adduser 200 + returns password" '[[ "$OUT" == *"Status: 200"* ]] && (printf "%s" "$BODY" | jq -e ".password|length>0" >/dev/null)'
check "adduser criou account.json" '[[ -f "$TMPC/$CONTEST/users/smoketest.user/account.json" ]]'
acall "/admin/adduser" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","login":"smoketest.user","fullname":"Dup"}'
check "adduser duplicate -> 409" '[[ "$OUT" == *"Status: 409"* ]]'
acall "/admin/passwd" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","login":"smoketest.user","newpass":"NEWPW123"}'
check "passwd 200" '[[ "$OUT" == *"Status: 200"* ]]'
check "senha trocada no account.json" '[[ "$(jq -r .password "$TMPC/$CONTEST/users/smoketest.user/account.json")" == "NEWPW123" ]]'
check "fullname preservado" '[[ "$(jq -r .fullname "$TMPC/$CONTEST/users/smoketest.user/account.json")" == "Smoke Test User" ]]'
check "passwd vai ao audit do contest" 'grep -qP "\tpasswd\tlogin=smoketest.user" "$TMPC/$CONTEST/var/admin-audit.log"'

# TREINO: conta de PAPEL só pelo super-admin (treino_role_write_ok)
cp -r "$T" "$TMPC/treino"; fx_user "$TMPC/treino" teach.admin t "Teach"
cp "$SESS/$TTOK" "$SESS2/$TTOK"
KTOK="12121212-3434-5656-7878-909090909090"
printf 'CONTEST=treino\nLOGIN=teach.admin\nUSERFULLNAME=Teach\nLOGINAT=%s\n' "$EPOCHSECONDS" > "$SESS2/$KTOK"
acall "/admin/passwd" POST "" "$KTOK" '{"contest":"treino","login":"plat.admin","newpass":"tomei"}'
check "treino: .admin comum troca senha do SUPER = 403 superadmin_required" '[[ "$OUT" == *"Status: 403"* && "$BODY" == *superadmin_required* ]] && [[ "$(jq -r .password "$TMPC/treino/users/plat.admin/account.json")" == p ]]'
acall "/admin/passwd" POST "" "$KTOK" '{"contest":"treino","login":"alice","newpass":"barco-verde-71"}'
check "treino: .admin comum troca senha de conta comum = 200 (atendimento segue)" '[[ "$OUT" == *"Status: 200"* ]]'
acall "/admin/passwd" POST "" "$TTOK" '{"contest":"treino","login":"teach.admin","newpass":"barco-verde-7171"}'
check "treino: o SUPER troca senha de conta de papel = 200" '[[ "$OUT" == *"Status: 200"* ]]'
check "…e a sessão aberta do teach.admin caiu (reset derruba)" '[[ ! -f "$SESS2/$KTOK" ]]'
printf 'CONTEST=treino\nLOGIN=teach.admin\nUSERFULLNAME=Teach\nLOGINAT=%s\n' "$EPOCHSECONDS" > "$SESS2/$KTOK"   # novo login
acall "/admin/adduser" POST "" "$KTOK" '{"contest":"treino","login":"novo.admin","fullname":"Novo"}'
check "treino: .admin comum cria conta de PAPEL = 403" '[[ "$OUT" == *"Status: 403"* && ! -d "$TMPC/treino/users/novo.admin" ]]'
acall "/admin/adduser" POST "" "$KTOK" '{"contest":"treino","login":"novo","fullname":"Novo"}'
check "treino: .admin comum cria conta comum = 200 + audit" '[[ "$OUT" == *"Status: 200"* ]] && grep -qP "\tadduser\tlogin=novo$" "$TMPC/treino/var/admin-audit.log"'
# nome de uma org do treino = login em uso (o nome de um login é o da org pessoal dele)
echo '{"orgy":{"members":["alice"],"admins":["alice"],"created_by":"alice"}}' > "$TMPC/treino/var/orgs.json"
acall "/admin/adduser" POST "" "$KTOK" '{"contest":"treino","login":"orgy","fullname":"Y"}'
check "treino: adduser com o nome de uma org = 409 user_exists" '[[ "$OUT" == *"Status: 409"* && "$BODY" == *user_exists* && ! -d "$TMPC/treino/users/orgy" ]]'
acall "/contest/admin/users-bulk" POST "contest=treino" "$KTOK" '{"users":[{"login":"orgy"}]}'
check "treino: users-bulk pula o nome de uma org (exists)" '[[ ! -d "$TMPC/treino/users/orgy" && "$(jq -r ".skipped[0].reason" <<<"$BODY")" == exists ]]'
# a org pessoal de uma conta REMOVIDA (admin = o próprio login) não impede o admin de recriá-la
echo '{"orgy":{"members":["alice"],"admins":["alice"],"created_by":"alice"},"solo":{"implicit":true,"members":["solo"],"admins":["solo"]},"duo":{"implicit":true,"members":["duo"],"admins":["duo"]},"trio":{"implicit":true,"members":["trio"],"admins":["trio"]}}' > "$TMPC/treino/var/orgs.json"
acall "/admin/adduser" POST "" "$KTOK" '{"contest":"treino","login":"solo","fullname":"Solo"}'
check "treino: adduser recria a conta dona da org pessoal = 200" '[[ "$OUT" == *"Status: 200"* && -f "$TMPC/treino/users/solo/account.json" ]]'
acall "/contest/admin/users-bulk" POST "contest=treino" "$KTOK" '{"users":[{"login":"duo"}]}'
check "treino: users-bulk idem (cria)" '[[ -f "$TMPC/treino/users/duo/account.json" && "$(jq -r ".skipped | length" <<<"$BODY")" == 0 ]]'
acall "/contest/admin/user-add" POST "contest=treino" "$KTOK" '{"login":"trio","password":"barco-verde-71","fullname":"Trio"}'
check "treino: user-add idem = 200" '[[ "$OUT" == *"Status: 200"* && -f "$TMPC/treino/users/trio/account.json" ]]'
acall "/contest/admin/user-add" POST "contest=treino" "$KTOK" '{"login":"orgy","password":"barco-verde-71","fullname":"Y"}'
check "treino: user-add com o nome de uma org de outra conta = 409" '[[ "$OUT" == *"Status: 409"* && "$BODY" == *user_exists* && ! -d "$TMPC/treino/users/orgy" ]]'
# contest COMPARTILHADO: senha da FONTE não vira senha local (409 shared_users, como o users-set-password)
mkdir -p "$TMPC/shr/var"; printf 'CONTEST_ID=shr\nUSERS_FROM=treino\nCONTEST_END=9999999999\n' > "$TMPC/shr/conf"
fx_user "$TMPC/shr" shr.admin s "Admin"; fx_user "$TMPC/shr" x.judge j "Juiz"
mkdir -p "$TMPC/shr/users/alice"; printf '{"login":"alice","fullname":"Alice Silva"}\n' > "$TMPC/shr/users/alice/account.json"
STOK="23232323-4545-6767-8989-010101010101"
printf 'CONTEST=shr\nLOGIN=shr.admin\nUSERFULLNAME=Admin\nLOGINAT=%s\n' "$EPOCHSECONDS" > "$SESS2/$STOK"
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"alice","newpass":"x1"}'
check "compartilhado: participante da fonte = 409 shared_users, sem senha local" '[[ "$OUT" == *"Status: 409"* && "$BODY" == *shared_users* ]] && [[ "$(jq -r ".password // \"\"" "$TMPC/shr/users/alice/account.json")" == "" ]]'
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"x.judge","newpass":"x2"}'
check "compartilhado: conta LOCAL (juiz) segue trocando = 200" '[[ "$OUT" == *"Status: 200"* ]]'
# senha interna `!…` (lápide de removido/desabilitado, conta de TIME) também não vira senha de login
mkdir -p "$TMPC/shr/users/removido" "$TMPC/shr/users/time-azul"
printf '{"login":"removido","password":"!x9","shared_overlay":true,"disqualified":true}\n' > "$TMPC/shr/users/removido/account.json"
printf '{"login":"time-azul","password":"!3f2a-uuid","fullname":"Azul"}\n' > "$TMPC/shr/users/time-azul/account.json"
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"removido","newpass":"volta"}'
check "compartilhado: lápide do removido (shared_overlay, !…) = 409, segue barrado" '[[ "$OUT" == *"Status: 409"* ]] && [[ "$(jq -r .password "$TMPC/shr/users/removido/account.json")" == "!x9" ]]'
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"time-azul","newpass":"direto"}'
check "compartilhado: conta de TIME (!<uuid>) = 409"  '[[ "$OUT" == *"Status: 409"* ]]'
# conta LOCAL desabilitada (`!…` SEM overlay, ex.: um fiscal de sede) segue reabilitável — como no user-add
mkdir -p "$TMPC/shr/users/fiscal1"; printf '{"login":"fiscal1","password":"!d1s","disabled":true,"fullname":"Fiscal"}\n' > "$TMPC/shr/users/fiscal1/account.json"
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"fiscal1","newpass":"volta1"}'
check "compartilhado: conta LOCAL desabilitada = 200 e reabilitada" '[[ "$OUT" == *"Status: 200"* ]] && [[ "$(jq -r ".password + \" \" + ((.disabled // false)|tostring)" "$TMPC/shr/users/fiscal1/account.json")" == "volta1 false" ]]'
# reset = reabilitar + derrubar as sessões abertas da conta (sessão não expira: o token de quem tinha a senha vazada)
jq '.disabled=true' "$TMPC/shr/users/x.judge/account.json" > "$TMPC/j" && mv "$TMPC/j" "$TMPC/shr/users/x.judge/account.json"
JTOK="45454545-6767-8989-0101-232323232323"
printf 'CONTEST=shr\nLOGIN=x.judge\nUSERFULLNAME=Juiz\nLOGINAT=%s\n' "$EPOCHSECONDS" > "$SESS2/$JTOK"
acall "/admin/passwd" POST "" "$STOK" '{"contest":"shr","login":"x.judge","newpass":"x3"}'
check "reset reabilita (tira o disabled) e derruba a sessão aberta" '[[ "$OUT" == *"Status: 200"* ]] && [[ "$(jq -r ".disabled // false" "$TMPC/shr/users/x.judge/account.json")" == false ]] && [[ ! -f "$SESS2/$JTOK" ]]'

# a regra vale no CAMINHO DE ESCRITA — também nas rotas /contest/admin/*?contest=treino
acall "/contest/admin/user-add" POST "contest=treino" "$KTOK" '{"login":"plat.admin","password":"trocada"}'
check "user-add?contest=treino: .admin comum reseta o SUPER = 403" '[[ "$OUT" == *"Status: 403"* && "$BODY" == *superadmin_required* ]] && [[ "$(jq -r .password "$TMPC/treino/users/plat.admin/account.json")" == p ]]'
acall "/contest/admin/users-bulk" POST "contest=treino" "$KTOK" '{"users":[{"login":"novo2.admin"},{"login":"plat.admin","password":"trocada"}]}'
check "users-bulk?contest=treino: conta de papel (nova e o super) pulada como privileged" '[[ ! -d "$TMPC/treino/users/novo2.admin" ]] && [[ "$(jq -r .password "$TMPC/treino/users/plat.admin/account.json")" == p ]] && [[ "$(jq -r "[.skipped[]|select(.reason==\"privileged\")]|length" <<<"$BODY")" == 2 ]]'
acall "/contest/admin/user-remove" POST "contest=treino" "$KTOK" '{"login":"plat.admin"}'
check "user-remove?contest=treino: .admin comum remove o SUPER = 403" '[[ "$OUT" == *"Status: 403"* && -f "$TMPC/treino/users/plat.admin/account.json" ]]'
acall "/contest/admin/user-add" POST "contest=treino" "$TTOK" '{"login":"juiz.judge","password":"apito-azul-5521"}'
check "user-add?contest=treino: o SUPER cria conta de papel = 200" '[[ "$OUT" == *"Status: 200"* && -f "$TMPC/treino/users/juiz.judge/account.json" ]]'
acall "/admin/passwd" POST "" "$KTOK" '{"contest":"treino","login":"fantasma.admin","newpass":"x"}'
check "papel INEXISTENTE também = 403 (a mesma resposta)" '[[ "$OUT" == *"Status: 403"* ]]'
acall "/admin/passwd" POST "" "$KTOK" '{"contest":"treino","login":"teach.admin","newpass":"trilho-manso-4242"}'
check "a PRÓPRIA senha segue trocável pelo .admin comum" '[[ "$OUT" == *"Status: 200"* ]] && [[ "$(jq -r .password "$TMPC/treino/users/teach.admin/account.json")" == trilho-manso-4242 ]]'

echo "== admin/contest/extend (POST admin) =="
acall "/admin/contest/extend" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","end_epoch":1}'
check "extend para antes do início: 422, conf intacto" '[[ "$OUT" == *end_before_start* ]] && ! grep -qx "CONTEST_END=1" "$TMPC/$CONTEST/conf"'
acall "/admin/contest/extend" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","end_epoch":1999999999}'
check "extend 200" '[[ "$OUT" == *"Status: 200"* ]]'
check "extend appended CONTEST_END" 'tail -1 "$TMPC/$CONTEST/conf" | grep -qx "CONTEST_END=1999999999"'
check "extend vai ao audit do contest (de/para)" 'grep -qP "\tcontest-extend\tde=[0-9]+ para=1999999999$" "$TMPC/$CONTEST/var/admin-audit.log"'
rm -rf "$TMPC" "$SESS2"

echo "== admin/synctreino (ação de PLATAFORMA: só .admin do TREINO, 28/10/2026) =="
call "/admin/synctreino" POST "" "$TOKEN"
check "synctreino: .admin de contest recusado" '[[ "$OUT" == *"Status: 403"* ]] && [[ -z "$(ls "$SPOOL"/treino:*:synctreino:* 2>/dev/null)" ]]'
call "/admin/synctreino" POST "" "$TTOK"
check "synctreino: .admin do treino enfileira + spool" 'okstatus && [[ -n "$(ls "$SPOOL"/treino:*:synctreino:* 2>/dev/null)" ]]'
check "synctreino vai ao audit do treino" 'grep -qP "\tplat.admin\tsynctreino\tid=" "$T/var/admin-audit.log"'

echo "== admin/rejudge (bot alias) =="
call "/admin/rejudge" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","problem":"A"}'
check "admin/rejudge problem queued" 'okstatus && [[ -n "$(ls "$SPOOL"/$CONTEST:*:rejulgarproblema:A 2>/dev/null)" ]]'
check "admin/rejudge vai ao audit do contest" 'grep -qP "\trejudge-problem\tprob=A via=admin$" "$C/var/admin-audit.log"'
call "/admin/rejudge" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","ids":["rjA1","rjB2","../x"]}'
check "admin/rejudge: id inválido na lista = 400 e NENHUM vai ao spool" '[[ "$OUT" == *"Status: 400"* && "$BODY" == *id_invalid* && -z "$(ls "$SPOOL"/$CONTEST:*:rjA1:* "$SPOOL"/$CONTEST:*:rjB2:* 2>/dev/null)" ]]'
call "/admin/rejudge" POST "" "$TOKEN" '{"contest":"'"$CONTEST"'","ids":["rjA1","rjB2"]}'
check "admin/rejudge por ids: spool + audit" 'okstatus && [[ -n "$(ls "$SPOOL"/$CONTEST:*:rjA1:*rejulgar:rjA1 2>/dev/null)" ]] && grep -qP "\trejudge\tids=rjA1,rjB2 count=2 via=admin$" "$C/var/admin-audit.log"'

echo "== ops/queue (admin do treino) =="
call "/ops/queue" GET "" "$TOKEN"
check "o .admin LOCAL de um contest não entra nas /ops (403)" '[[ "$OUT" == *"Status: 403"* ]]'
call "/ops/queue" GET "" "$TTOK"
check "queue 200 + valid JSON + total>=1" 'okstatus && jvalid && (printf "%s" "$BODY" | jq -e ".total>=1 and (.by_contest|type==\"object\")" >/dev/null)'

echo "== ops/problemtl (admin, best-effort) =="
call "/ops/problemtl" GET "problem=grafo-chp" "$TTOK"
check "problemtl 200 + time_limits field" 'okstatus && jvalid && (printf "%s" "$BODY" | jq -e "has(\"time_limits\")" >/dev/null)'

echo "== ops/updateproblemset (admin, best-effort) =="
# usa uma ORG real do store de problemas (pós-migração p/ orgs não existe mais "moj-problems")
REPO="$(ls "${MOJ_PROBLEMS_DIR:-$ROOT/../../moj-problems}" 2>/dev/null | head -1)"
if [[ -n "$REPO" ]]; then
  call "/ops/updateproblemset" POST "" "$TTOK" '{"repo":"'"$REPO"'"}'
  check "updateproblemset 200 + success" 'okstatus && jvalid && (printf "%s" "$BODY" | jq -e ".success==true" >/dev/null)'
else
  echo "  skip: store de problemas vazio"
fi

echo "== ops/alerts: heartbeat do bot + /index/status.bot =="
RUN2="$(mktemp -d)"
bcall(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="" \
  HTTP_AUTHORIZATION="$3" \
  CONTESTSDIR="$FIX" SESSIONDIR="$SESS" SPOOLDIR="$SPOOL" NEWSDIR="$NEWS" RUNDIR="$RUN2" \
  BOT_TOKEN_FILE="$RUN2/bot.token" bash "$ROUTER" <<<"" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
mkdir -p "$RUN2"; printf 'mojb_smoketoken' > "$RUN2/bot.token"
bcall /ops/alerts GET "Bearer mojb_smoketoken"
check "ops/alerts com bot-token 200" 'okstatus && jvalid'
check "poll do bot toca bot.alive" '[[ -f "$RUN2/alerts/bot.alive" ]]'
bcall /index/status GET ""
check "status: bot.alive=true (stamp fresco)" '(printf "%s" "$BODY" | jq -e ".bot.alive == true" >/dev/null)'
touch -d "10 minutes ago" "$RUN2/alerts/bot.alive"
rm -f "$RUN2/status.json"          # o handler cacheia 20s em $RUNDIR/status.json
bcall /index/status GET ""
check "status: stamp velho => alive=false" '(printf "%s" "$BODY" | jq -e ".bot.alive == false and .bot.last_poll_age_s > 500" >/dev/null)'
# o PRIMEIRO poll depois de uma ausência longa enfileira a DM "ficou fora de X" — e o próprio
# poll a drena (items) — é assim que os .admin ficam sabendo QUANDO o bot volta
touch -d "10 minutes ago" "$RUN2/alerts/bot.alive"
bcall /ops/alerts GET "Bearer mojb_smoketoken"
check "volta após ausência => DM do período fora" '(printf "%s" "$BODY" | jq -e "[.items[].text] | any(contains(\"FORA DO AR\"))" >/dev/null)'
bcall /ops/alerts GET "Bearer mojb_smoketoken"
check "poll seguinte: sem repetição" '(printf "%s" "$BODY" | jq -e "[.items[].text // empty] | any(contains(\"FORA DO AR\")) | not" >/dev/null)'
rm -f "$RUN2/alerts/bot.alive" "$RUN2/status.json"
bcall /index/status GET ""
check "status: sem stamp => bot:null" '(printf "%s" "$BODY" | jq -e ".bot == null" >/dev/null)'
bcall /ops/alerts GET "Bearer errado"
check "ops/alerts sem bot-token -> 401" '[[ "$OUT" == *"Status: 401"* ]]'
rm -rf "$RUN2"

echo "== authz negatives =="
call "/contest/allsubmissions" GET "contest=$CONTEST" "$NTOK"
check "non-admin allsubmissions -> 403" '[[ "$OUT" == *"Status: 403"* ]]'
call "/ops/queue" GET "" "$NTOK"
check "non-admin ops/queue -> 403" '[[ "$OUT" == *"Status: 403"* ]]'

echo "== relatório HTML se abre por blob, nunca em iframe srcdoc =="
# INVENTÁRIO EXECUTÁVEL (molde do sem-pacote.sh). Um `<iframe srcdoc>` herda o BASE URL do PAI:
# `href="#test-3-in"` resolve para "<a página de onde você veio>#test-3-in" e vira NAVEGAÇÃO. Era
# o que fazia os quadradinhos do log "voltarem para a página de submissão" — em QUATRO telas, por
# cópia. Quem abre relatório em ABA usa `openHtmlReport` (shared/submission-links.js), que dá URL
# própria ao documento. Esta asserção REPROVA no código de antes de 2026-08-24.
# ⚠ casa a ATRIBUIÇÃO (`srcdoc =` / `srcdoc:`), não a palavra: os comentários que explicam a
# armadilha citam "srcdoc" de propósito, e um grep solto reprovaria a própria documentação.
# Allowlist de DOIS embeds INLINE (não abrem aba, então a âncora nunca foi promessa deles), mais
# o bundle vendorizado do CodeMirror:
#   contest/rounds/rounds.js  — embute o site estático da rodada arquivada; trata `#` por conta
#   treino/admin/admin.js     — prévia do mojlog na fila; tem link "abrir em aba" ao lado
WEB="$ROOT/../web"; sd=''
while IFS= read -r f; do
  case "$f" in
    *"/contest/rounds/rounds.js"|*"/treino/admin/admin.js"|*"/shared/vendor/"*) continue;;
  esac
  sd="$sd ${f#"$WEB"/}"
done < <(grep -rlE 'srcdoc[[:space:]]*[:=]' "$WEB" --include='*.js' 2>/dev/null)
BODY="com srcdoc:$sd"
check "nenhuma tela abre relatório em iframe srcdoc" '[[ -z "$sd" ]]'
# e o helper compartilhado tem de continuar sendo blob + aba
check "openHtmlReport usa blob URL" \
  'grep -q "createObjectURL(new Blob(\[html\]" "$WEB/shared/submission-links.js"'

echo ""
echo "RESULT: $pass passed, $fail failed"
exit $(( fail > 0 ? 1 : 0 ))
