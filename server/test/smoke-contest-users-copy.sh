#!/bin/bash
# smoke-contest-users-copy.sh — `users_copy_from` na criação de contest (28/11/2026, pedido do Daniel Saad: a mesma
# turma em todo contest, "e o mesmo admin também"). Decisões do Ribas: leva times E contas de papel, com as MESMAS
# senhas; só o DONO da origem ou um superadmin; o template continua sem contas (é opção da criação). Afirma:
#   • o dono leva os times e as contas de papel com a senha de lá, history VAZIO e nada da prova (submissões, metrics,
#     resultados); o <admin> do contest novo vem com a senha de lá (admin_password null na resposta);
#   • ficam de fora (e a resposta diz o porquê): desabilitada, desclassificada, sem senha (overlay), ilegível; a
#     lixeira .removed-users nem aparece; quem o spec já lista em users[] fica com a senha DIGITADA;
#   • o escopo das contas de papel (staff-filters.json) vem junto — só das copiadas;
#   • a senha não aparece na resposta, em nenhuma trilha de auditoria, no log do embrulho do jq nem no ARGV de nenhum jq
#     (um jq de mentira no PATH anota os argumentos de cada chamada) — o admin inclusive;
#   • conta com account.json VAZIO não some calada (sai como ilegível); o layout real do Daniel (dono, criador e admin
#     com o mesmo `x.admin`) leva o admin com a senha de lá; template salvo com o campo não o guarda;
#   • um .admin do treino que pode DUPLICAR o contest (dono não-.admin) recebe 403 e nada é criado; quem nem o vê, 404;
#     o superadmin pode;
#   • users_from junto, origem compartilhada e o próprio treino = 422; sem o campo, o de sempre (só o admin);
#   • a cópia fiel (/duplicate) aceita o mesmo campo.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
export JQ_SAFE_LOG="$FIX/jq-safe.log"; : > "$JQ_SAFE_LOG"
T="$FIX/treino"; mkdir -p "$T/var/jsons"
printf 'CONTEST_ID=treino\nCONTEST_TYPE=lista-publica\nUSER_STORE=v2\nSUPERADMINS=boss.admin\n' > "$T/conf"
printf '%s' '{"threshold":0,"allow":["prof","outro"],"deny":[]}' > "$T/var/contest-perms.json"
printf '%s' '{"problems":[]}' > "$T/var/problem-owners.json"
for u in prof outro boss.admin intruso.admin; do fx_user "$T" "$u" x "$u"; done
for t in prof outro boss.admin intruso.admin; do printf 'CONTEST=treino\nLOGIN=%s\nUSERFULLNAME=%s\nLOGINAT=1\n' "$t" "$t" > "$SESS/$t"; done

# --- o contest de ORIGEM, do `prof` (dono que não é .admin: o .admin do treino consegue DUPLICAR — cc_contest_visible_to)
NOW="$(date +%s)"; S="$FIX/turma1"; mkdir -p "$S/users" "$S/print-requests"
{ printf 'CONTEST_ID=turma1\nCONTEST_NAME=Turma\nCONTEST_TYPE=treino\n'
  printf 'CONTEST_START=%s\nCONTEST_END=%s\nPROBS=( )\n' "$((NOW-7200))" "$((NOW-3600))"; } > "$S/conf"
printf 'prof\n' > "$S/owner"; printf 'prof\t%s\ttreino\n' "$NOW" > "$S/created-by"
SA="Sentinela-ALFA-7q"; SADM="Sentinela-ADMIN-3k"; SJ="Sentinela-JUIZ-5w"
fx_user "$S" a1 "$SA" "Aluno Um"; fx_user "$S" a2 "s2-segredo" "Aluno Dois"
jq -c '.team = {univ_short:"UnB", flag:"br"}' "$S/users/a1/account.json" > "$S/t" && mv "$S/t" "$S/users/a1/account.json"
printf '1:p#x:c:Accepted:%s:aaaa\n' "$NOW" > "$S/users/a1/history"; echo 'int main(){}' > "$S/users/a1/submissions/aaaa.c"
printf '{"x":1}' > "$S/users/a1/metrics.json"; printf '{"v":"AC"}' > "$S/users/a1/results/aaaa.json"
fx_user "$S" prof.admin "$SADM" "Professor"
fx_user "$S" j1.judge "$SJ" "Juiz"; fx_user "$S" s1.staff "st-1" "Staff"; fx_user "$S" co.admin "co-1" "Coorganizador"
fx_user "$S" dis1 "!aleatoria" "Desabilitado"
fx_user "$S" dq1 "dq-1" "Desclassificado"; jq -c '.disqualified = true' "$S/users/dq1/account.json" > "$S/t" && mv "$S/t" "$S/users/dq1/account.json"
fx_user "$S" over1 "" "Overlay"
mkdir -p "$S/users/.removed-users/velho"; printf '{"login":"velho","password":"v-1"}' > "$S/users/.removed-users/velho/account.json"
printf '%s' '{"s1.staff":["region:Sala 1"],"apagado.staff":["^x"]}' > "$S/print-requests/staff-filters.json"

# jq de mentira na frente do PATH: anota os argumentos de cada chamada (é onde a senha NÃO pode estar)
mkdir -p "$FIX/shim"; printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/argv.log"\nexec %s "$@"\n' "$FIX" "$(type -P jq)" > "$FIX/shim/jq"; chmod +x "$FIX/shim/jq"
call(){ # <rota> <corpo> <token>
  OUT="$(PATH="$FIX/shim:$PATH" PATH_INFO="$1" REQUEST_METHOD=POST HTTP_AUTHORIZATION="Bearer $3" CONTESTSDIR="$FIX" SESSIONDIR="$SESS" \
    bash "$ROUTER" <<<"$2" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
spec(){ # <id> [campos extras]
  jq -cn --arg id "$1" --argjson x "${2:-{\}}" --argjson st "$((NOW+3600))" \
    '{id:$id, name:("C " + $id), mode:"treino", start:$st, end:($st+3600), allow_empty:true} + $x'; }
pw(){ jq -r '.password // ""' "$FIX/$1/users/$2/account.json" 2>/dev/null; }
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:300}"; ((fail++)); fi; }

echo "== o dono leva as contas =="
call /treino/contest-create/create "$(spec novo1 '{"users_copy_from":"turma1"}')" prof
N="$FIX/novo1"
ck "criado, com 6 copiadas (4 de papel, o admin entre elas) e o admin com a senha de lá" '[[ "$(jq -c "[.success, .users_copy.copied, .users_copy.roles, .admin_login, .admin_copied, .admin_password]" <<<"$BODY")" == "[true,6,4,\"prof.admin\",true,null]" ]]'
ck "as mesmas senhas (time, juiz, admin)"   '[[ "$(pw novo1 a1)" == "$SA" && "$(pw novo1 j1.judge)" == "$SJ" && "$(pw novo1 prof.admin)" == "$SADM" ]]'
ck "o time leva nome e os dados de time"    '[[ "$(jq -c "[.fullname, .team.univ_short, .team.flag, .status]" "$N/users/a1/account.json")" == "[\"Aluno Um\",\"UnB\",\"br\",\"active\"]" ]]'
ck "nada da prova: history vazio, sem submissões, metrics nem resultados" '[[ -f "$N/users/a1/history" && ! -s "$N/users/a1/history" && -z "$(find "$N/users/a1/submissions" "$N/users/a1/results" -mindepth 1)" && ! -e "$N/users/a1/metrics.json" ]]'
ck "de fora, com o motivo: desabilitada, desclassificada, sem senha" '[[ "$(jq -c "[.users_copy.skipped[] | [.login, .reason]]" <<<"$BODY")" == "[[\"dis1\",\"disabled\"],[\"dq1\",\"disqualified\"],[\"over1\",\"no_password\"]]" ]]'
ck "…e não existem no contest novo; a lixeira nem aparece" '[[ ! -e "$N/users/dis1" && ! -e "$N/users/dq1" && ! -e "$N/users/over1" && ! -e "$N/users/velho" && ! -e "$N/users/.removed-users" ]]'
ck "o escopo da conta de papel copiada vem junto (só dela)" '[[ "$(jq -c . "$N/print-requests/staff-filters.json")" == "{\"s1.staff\":[\"region:Sala 1\"]}" ]]'
ck "a origem não mudou (a1 segue com o history)" '[[ -s "$S/users/a1/history" && "$(pw turma1 a1)" == "$SA" ]]'
ck "nenhum temporário largado no contest novo" '[[ -z "$(find "$N" -name ".copy.*" -o -name ".typed-logins")" ]]'
ck "trilha nos dois contests" 'grep -q "users-copied.*from=turma1 contas=6" "$N/var/admin-audit.log" && grep -q "users-copied-out.*to=novo1 contas=6.*por=prof" "$S/var/admin-audit.log"'
LEAK="$(cat "$FIX"/*/var/*.log "$JQ_SAFE_LOG" 2>/dev/null)"
ck "nenhuma senha na resposta, nas trilhas nem no log do jq" '! grep -qF -e "$SA" -e "$SADM" -e "$SJ" <<<"$BODY$LEAK"'
ck "…nem no argv de algum jq (o admin inclusive)" '[[ -s "$FIX/argv.log" ]] && ! grep -qF -e "$SA" -e "$SADM" -e "$SJ" "$FIX/argv.log"'

echo "== quem pode =="
call /treino/contest-create/create "$(spec novo2 '{"users_copy_from":"turma1"}')" intruso.admin
ck ".admin do treino (que pode DUPLICAR): 403 e nada criado" '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_forbidden && ! -e "$FIX/novo2" ]]'
call /treino/contest-create/duplicate '{"from":"turma1","id":"novo2","users_copy_from":"turma1"}' intruso.admin
ck "…nem pela cópia fiel"                  '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_forbidden && ! -e "$FIX/novo2" ]]'
call /treino/contest-create/create "$(spec novo2 '{"users_copy_from":"turma1"}')" outro
ck "quem nem vê o contest: 404 (não vaza a existência)" '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_notfound && ! -e "$FIX/novo2" ]]'
call /treino/contest-create/create "$(spec novo3 '{"users_copy_from":"turma1"}')" boss.admin
# o admin do contest novo é o boss.admin (senha nova): o prof.admin vem como co-organizador, com a senha de lá
ck "o superadmin pode (o prof.admin vem como mais uma conta de papel)" '[[ "$(jq -c "[.users_copy.copied, .users_copy.roles, .admin_login, .admin_copied]" <<<"$BODY")" == "[6,4,\"boss.admin\",false]" && "$(pw novo3 a1)" == "$SA" && "$(pw novo3 prof.admin)" == "$SADM" ]]'
echo "== o layout do Daniel: dono, criador e admin = o mesmo x.admin =="
D="$FIX/lista1"; mkdir -p "$D/users"; { printf 'CONTEST_ID=lista1\nCONTEST_NAME=Lista\nCONTEST_TYPE=treino\nPROBS=( )\n'; printf 'CONTEST_START=%s\nCONTEST_END=%s\n' "$((NOW-7200))" "$((NOW-3600))"; } > "$D/conf"
printf 'daniel.admin\n' > "$D/owner"; printf 'daniel.admin\t%s\ttreino\n' "$NOW" > "$D/created-by"
fx_user "$T" daniel.admin x "Daniel"; printf 'CONTEST=treino\nLOGIN=daniel.admin\nUSERFULLNAME=Daniel\nLOGINAT=1\n' > "$SESS/daniel.admin"
for i in 1 2 3; do fx_user "$D" "aluno$i" "senha-aluno-$i" "Aluno $i"; done; fx_user "$D" daniel.admin "Sentinela-DANIEL-8z" "Daniel"
call /treino/contest-create/duplicate '{"from":"lista1","id":"lista2","users_copy_from":"lista1"}' daniel.admin
ck "3 alunos + o admin (com a senha de lá), nada de senha nova" '[[ "$(jq -c "[.users_copy.copied, .users_copy.roles, .admin_login, .admin_copied, .admin_password, (.users | length)]" <<<"$BODY")" == "[4,1,\"daniel.admin\",true,null,0]" && "$(pw lista2 daniel.admin)" == Sentinela-DANIEL-8z && "$(pw lista2 aluno2)" == senha-aluno-2 ]]'
ck "…e a senha do admin não passou pelo argv de jq nenhum" '! grep -qF Sentinela-DANIEL-8z "$FIX/argv.log" && ! grep -qF Sentinela-DANIEL-8z <<<"$BODY"'
call /treino/contest-create/templates '{"op":"save","name":"com-campo","template":{"name":"X","mode":"treino","users_copy_from":"lista1","users":[{"login":"z"}]}}' daniel.admin
ck "template salvo com users_copy_from não o guarda (só a configuração)" '[[ "$(jq -r .success <<<"$BODY")" == true ]] && ! grep -q users_copy_from "$T/var/contest-templates/daniel.admin.json"'

echo "== combinações recusadas e o de sempre =="
call /treino/contest-create/create "$(spec novo4 '{"users_copy_from":"turma1","users_from":"treino"}')" prof
ck "users_from junto: 422"                  '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_shared && ! -e "$FIX/novo4" ]]'
call /treino/contest-create/create "$(spec novo4 '{"users_copy_from":"treino"}')" boss.admin
ck "copiar o treino: 422 (é users_from)"    '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_treino ]]'
mkdir -p "$FIX/comp/users"; printf 'CONTEST_ID=comp\nUSERS_FROM=treino\n' > "$FIX/comp/conf"; printf 'prof\n' > "$FIX/comp/owner"
call /treino/contest-create/create "$(spec novo4 '{"users_copy_from":"comp"}')" prof
ck "origem compartilhada: 422"              '[[ "$(jq -r .error.code <<<"$BODY")" == users_copy_source_shared && ! -e "$FIX/novo4" ]]'
call /treino/contest-create/create "$(spec novo5)" prof
ck "sem o campo: só o admin, senha nova"    '[[ "$(ls "$FIX/novo5/users")" == prof.admin && "$(jq -c "[.users_copy, .admin_copied]" <<<"$BODY")" == "[null,false]" && "$(pw novo5 prof.admin)" != "$SADM" && -n "$(jq -r .admin_password <<<"$BODY")" ]]'

echo "== a lista digitada vence; senha do admin digitada vence =="
call /treino/contest-create/create "$(spec novo6 '{"users_copy_from":"turma1","users":[{"login":"a1","password":"digitada-1"}],"admin":{"password":"adm-digitada"}}')" prof
ck "a1 com a senha digitada (e fora da cópia, motivo listed)" '[[ "$(pw novo6 a1)" == digitada-1 && "$(jq -c "[.users_copy.skipped[] | select(.login == \"a1\") | .reason]" <<<"$BODY")" == "[\"listed\"]" ]]'
ck "o admin com a senha digitada"           '[[ "$(pw novo6 prof.admin)" == adm-digitada && "$(jq -r .admin_copied <<<"$BODY")" == false ]]'

echo "== origem com account.json corrompido, VAZIO ou ausente: o resto vem, eles saem como ilegíveis =="
fx_user "$S" ruim "r-1" "Ruim"; printf '{"login":"ruim", quebrado' > "$S/users/ruim/account.json"
fx_user "$S" vazio "v-1" "Vazio"; : > "$S/users/vazio/account.json"; mkdir -p "$S/users/semconta"
call /treino/contest-create/create "$(spec novo7 '{"users_copy_from":"turma1"}')" prof
ck "6 copiadas + ruim, vazio e semconta como unreadable" '[[ "$(jq -r .users_copy.copied <<<"$BODY")" == 6 && "$(jq -c "[.users_copy.skipped[] | select(.reason == \"unreadable\") | .login] | sort" <<<"$BODY")" == "[\"ruim\",\"semconta\",\"vazio\"]" && "$(pw novo7 a2)" == s2-segredo ]]'
call /treino/contest-create/create "$(spec novo7b '{"users_copy_from":"turma1"}')" prof
ck "…e só o corrompido vai ao log do jq (o vazio e o ausente o jq nem vê)" '[[ "$(grep -c _cc_copy_scan "$JQ_SAFE_LOG")" == 2 ]]'
rm -rf "$S/users/ruim" "$S/users/vazio" "$S/users/semconta"

echo "== cópia fiel (/duplicate) =="
call /treino/contest-create/duplicate '{"from":"turma1","id":"novo8","users_copy_from":"turma1"}' prof
ck "duplicate com users_copy_from leva as contas" '[[ "$(jq -r .users_copy.copied <<<"$BODY")" == 6 && "$(pw novo8 co.admin)" == co-1 && "$(pw novo8 prof.admin)" == "$SADM" ]]'
call /treino/contest-create/duplicate '{"from":"turma1","id":"novo9"}' prof
ck "duplicate sem o campo: o de sempre (só o admin)" '[[ "$(ls "$FIX/novo9/users")" == prof.admin && "$(jq -r .users_copy <<<"$BODY")" == null ]]'
# só o arquivo corrompido de propósito (e é bom que vá ao log: em produção é estado estragado de verdade)
ck "o log do embrulho do jq: só a leitura do arquivo corrompido (duas criações)" '[[ "$(grep -v argv-convertido "$JQ_SAFE_LOG" | grep -c .)" == 2 && "$(grep -c _cc_copy_scan "$JQ_SAFE_LOG")" == 2 ]]'

echo "== a lista do criador diz as contas .admin de cada contest (o assistente pula o passo do admin) =="
get(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD=GET HTTP_AUTHORIZATION="Bearer $2" CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
get /treino/contest-create/mine prof
ck "/mine: admin_logins da turma1 (as .admin de lá), contas e sem users_from" '[[ "$(jq -c "[.contests[] | select(.id == \"turma1\") | [.admin_logins, .users_from]][0]" <<<"$BODY")" == "[[\"co.admin\",\"prof.admin\"],null]" ]]'
get /treino/admin/contests boss.admin
ck "a lista do painel do treino NÃO expõe as contas .admin" '[[ "$(jq "[.contests[] | select(has(\"admin_logins\"))] | length" <<<"$BODY")" == 0 && "$(jq ".contests | length" <<<"$BODY")" -gt 0 ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail > 0 ? 1 : 0 ))
