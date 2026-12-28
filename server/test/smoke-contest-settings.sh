#!/bin/bash
# Itens 8+9: settings do contest (tempos/login/toggles) e gestão de problemas (add/remove/reorder/rename).
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
fx_owners_index "$FIX"   # índice de problemas da fixture (nunca o banco real da máquina)
C="$FIX/sc"; mkdir -p "$C/var" "$C/enunciados" "$FIX/treino/var/jsons"
NOW="$(date +%s)"; FUT=$(( NOW + 100000 ))
{ printf 'CONTEST_ID=sc\nCONTEST_TYPE=icpc\nCONTEST_NAME=Antigo\nCONTEST_START=%s\nCONTEST_END=%s\n' 1 "$FUT"
  printf "PROBS=( cdmoj p/a 'Prob A' A 'p#a' cdmoj p/b 'Prob B' B 'p#b' )\n"; } > "$C/conf"
fx_user "$C" sc.admin p Admin
fx_user "$C" alice    a Alice
printf 'CONTEST=sc\nLOGIN=sc.admin\nLOGINAT=1\n' > "$SESS/adm"
printf 'CONTEST=sc\nLOGIN=alice\nLOGINAT=1\n' > "$SESS/usr"
# segura o lock do placar o smoke INTEIRO: os rebuilds destacados (score_kick_rebuild, ao
# mudar freeze/penalidade) ficam presos no flock e não re-carimbam .metrics-stamp no meio
# das asserções.
exec 8>>"$C/var/.placar.lock"; flock 8
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="${5:-}" HTTP_AUTHORIZATION="Bearer ${4:-adm}" \
    CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" <<<"${3:-}" 2>&1)"; BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:200}"; ((fail++)); fi; }

echo "== settings GET (defaults) =="
call /contest/admin/settings GET '' adm 'contest=sc'
ck "name Antigo"          '[[ "$(jq -r .name <<<"$BODY")" == "Antigo" ]]'
ck "show_editor default true" '[[ "$(jq -r .show_editor <<<"$BODY")" == "true" ]]'
ck "login_enabled default true" '[[ "$(jq -r .login_enabled <<<"$BODY")" == "true" ]]'

echo "== settings POST =="
call /contest/admin/settings POST "{\"name\":\"Novo Nome\",\"end\":$(( FUT+50 )),\"login_enabled\":false,\"show_editor\":false,\"show_log\":false,\"login_ua_substring\":\"MOJBOX\"}" adm 'contest=sc'
ck "salvou"               '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]]'
ck "conf CONTEST_NAME"    'grep -q "^CONTEST_NAME=Novo" "$C/conf"'
ck "conf LOGIN_ENABLED=n" 'grep -q "^LOGIN_ENABLED=n" "$C/conf"'
ck "conf SHOWEDITOR=0"    'grep -q "^SHOWEDITOR=0" "$C/conf"'
ck "conf LOGIN_UA_SUBSTRING" 'grep -q "^LOGIN_UA_SUBSTRING=MOJBOX" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET reflete login_enabled false/show_editor false" '[[ "$(jq -r .login_enabled <<<"$BODY")" == "false" && "$(jq -r .show_editor <<<"$BODY")" == "false" ]]'
ck "auditoria settings" 'grep -q "	settings	" "$C/var/admin-audit.log"'

echo "== a janela que fica no conf termina depois de começar (28/12/2026) =="
S0="$(sed -n 's/^CONTEST_START=//p' "$C/conf")"; E0="$(sed -n 's/^CONTEST_END=//p' "$C/conf")"; ERR(){ jq -r '.error.code // ""' <<<"$BODY"; }
jan(){ echo "$(sed -n 's/^CONTEST_START=//p' "$C/conf") $(sed -n 's/^CONTEST_END=//p' "$C/conf")"; }
cp "$C/conf" "$C/conf.antes"
call /contest/admin/settings POST "{\"name\":\"Nao Grava\",\"start\":$FUT,\"end\":$(( FUT - 10 ))}" adm 'contest=sc'
ck "fim antes do início: 422, nada gravado" '[[ "$(ERR)" == end_before_start ]] && cmp -s "$C/conf" "$C/conf.antes"'
call /contest/admin/settings POST "{\"start\":$(( E0 + 10 ))}" adm 'contest=sc'
ck "só o início, depois do fim que já está no conf: 422" '[[ "$(ERR)" == end_before_start && "$(jan)" == "$S0 $E0" ]]'
call /contest/admin/settings POST "{\"end\":$S0}" adm 'contest=sc'
ck "só o fim, antes do início que já está no conf: 422" '[[ "$(ERR)" == end_before_start && "$(jan)" == "$S0 $E0" ]]'
call /contest/admin/settings POST "{\"start\":$(( E0 + 10 )),\"end\":$(( E0 + 20 ))}" adm 'contest=sc'
ck "a janela inteira para depois da antiga: grava" '[[ "$(jq -r .saved <<<"$BODY")" == true && "$(jan)" == "$(( E0 + 10 )) $(( E0 + 20 ))" ]]'
sed -i "s/^CONTEST_END=.*/CONTEST_END=0/" "$C/conf"
call /contest/admin/settings POST "{\"start\":$(( E0 + 30 ))}" adm 'contest=sc'
ck "fim 0 = sem fim definido: o início muda" '[[ "$(jq -r .saved <<<"$BODY")" == true && "$(jan)" == "$(( E0 + 30 )) 0" ]]'
sed -i "s/^CONTEST_START=.*/CONTEST_START=500/; s/^CONTEST_END=.*/CONTEST_END=400/" "$C/conf"
call /contest/admin/settings POST '{"name":"Torto Antigo","start":500,"end":400}' adm 'contest=sc'
ck "contest que já tinha a janela torta salva o resto" '[[ "$(jq -r .saved <<<"$BODY")" == true ]] && grep -q "^CONTEST_NAME=Torto" "$C/conf"'
cat "$C/conf.antes" > "$C/conf"; rm -f "$C/conf.antes"

echo "== abertura do login: login_start 0 APAGA (TCP 2026: esvaziar o campo não apagava) =="
call /contest/admin/settings POST "{\"login_start\":$(( FUT-600 ))}" adm 'contest=sc'
ck "login_start gravado"         'grep -q "^LOGIN_START_TIME=$(( FUT-600 ))$" "$C/conf"'
call /contest/admin/settings POST '{"login_start":0}' adm 'contest=sc'
ck "login_start 0 apaga a linha" '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]] && ! grep -q "^LOGIN_START_TIME=" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET login_start=0 (sem abertura própria)" '[[ "$(jq -r .login_start <<<"$BODY")" == 0 ]]'
call /contest/admin/settings POST '{"login_start":0}' adm 'contest=sc'
ck "0 de novo: nada a apagar, nada no audit" '[[ "$(grep -cE "LOGIN_START_TIME=$(( FUT-600 ))→padrao" "$C/var/admin-audit.log")" == 1 ]]'

echo "== idioma do contest (LOCALE pt|en|es) =="
call /contest/admin/settings POST '{"locale":"es"}' adm 'contest=sc'
ck "locale es aceito"         '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]] && grep -q "^LOCALE=es$" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET locale=es"            '[[ "$(jq -r .locale <<<"$BODY")" == es ]]'
call /contest/admin/settings POST '{"locale":"fr"}' adm 'contest=sc'
ck "locale fr → 422 locale_invalid" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == locale_invalid ]] && grep -q "^LOCALE=es$" "$C/conf"'
call /contest/admin/settings POST '{"locale":"pt"}' adm 'contest=sc'
ck "volta a pt"               'grep -q "^LOCALE=pt$" "$C/conf"'

echo "== penalidade ICPC (PENALTY_MINUTES / PENALTY_VERDICTS) =="
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET mode=icpc"            '[[ "$(jq -r .mode <<<"$BODY")" == "icpc" ]]'
ck "GET penalty_minutes=20"   '[[ "$(jq -r .penalty_minutes <<<"$BODY")" == "20" ]]'
ck "GET penalty_verdicts default (sem ce)" '[[ "$(jq -c .penalty_verdicts <<<"$BODY")" == "[\"wa\",\"tle\",\"mle\",\"rte\"]" ]]'
touch "$C/var/.metrics-stamp"
call /contest/admin/settings POST '{"penalty_minutes":10,"penalty_verdicts":["ce","wa"]}' adm 'contest=sc'
ck "salvou penalidade"        '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]]'
ck "conf PENALTY_MINUTES=10"  'grep -q "^PENALTY_MINUTES=10$" "$C/conf"'
ck "penalidade mudou ⇒ stamp dos metrics removido" '[[ ! -f "$C/var/.metrics-stamp" ]]'
ck "conf PENALTY_VERDICTS wa+ce (ordem canônica)" 'grep -q "^PENALTY_VERDICTS=wa.\\?.ce$" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET reflete 10 / [wa,ce]" '[[ "$(jq -r .penalty_minutes <<<"$BODY")" == "10" && "$(jq -c .penalty_verdicts <<<"$BODY")" == "[\"wa\",\"ce\"]" ]]'
call /contest/admin/settings POST '{"penalty_verdicts":[]}' adm 'contest=sc'
ck "lista vazia é válida (linha presente no conf)" 'grep -q "^PENALTY_VERDICTS=" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET reflete lista vazia"  '[[ "$(jq -c .penalty_verdicts <<<"$BODY")" == "[]" ]]'
call /contest/admin/settings POST '{"penalty_minutes":20,"penalty_verdicts":["wa","tle","mle","rte"]}' adm 'contest=sc'
ck "defaults removem as vars" '! grep -q "^PENALTY_" "$C/conf"'
call /contest/admin/settings POST '{"penalty_verdicts":["xx"]}' adm 'contest=sc'
ck "código inválido -> 422"   '[[ "$OUT" == *"Status: 422"* ]]'
call /contest/admin/settings POST '{"penalty_minutes":"abc"}' adm 'contest=sc'
ck "minutos inválidos -> 422" '[[ "$OUT" == *"Status: 422"* ]]'

echo "== freeze muda ⇒ rebuild forçado (corrida de mtime, 29/08) =="
touch "$C/var/.metrics-stamp"; rm -f "$C/var/.score-dirty"
call /contest/admin/settings POST "{\"freeze\":$(( FUT - 3600 ))}" adm 'contest=sc'
ck "salvou freeze"                    '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]]'
ck "stamp dos metrics REMOVIDO"       '[[ ! -f "$C/var/.metrics-stamp" ]]'
ck "score-dirty tocado"               '[[ -f "$C/var/.score-dirty" ]]'
touch "$C/var/.metrics-stamp"
call /contest/admin/settings POST "{\"freeze\":$(( FUT - 3600 )),\"name\":\"Mesmo Freeze\"}" adm 'contest=sc'
ck "freeze IGUAL não dispara rebuild" '[[ "$(jq -r .saved <<<"$BODY")" == "true" && -f "$C/var/.metrics-stamp" ]]'

echo "== pool de juízes (CONTEST_JUDGES / problem-judges.json) =="
call /contest/admin/settings POST '{"judges":["cpu2","cpu1","cpu2"]}' adm 'contest=sc'
ck "salvou judges"            '[[ "$(jq -r .saved <<<"$BODY")" == "true" ]]'
ck "conf CONTEST_JUDGES (%q, unique)" 'grep -q "^CONTEST_JUDGES=cpu1\\\\ cpu2" "$C/conf"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET judges [cpu1,cpu2]"   '[[ "$(jq -c .judges <<<"$BODY")" == "[\"cpu1\",\"cpu2\"]" ]]'
call /contest/admin/settings POST '{"judges":["../x"]}' adm 'contest=sc'
ck "hostname inválido descartado (vira vazio = remove)" '! grep -q "^CONTEST_JUDGES=" "$C/conf"'
call /contest/admin/settings POST '{"judges":["cpu1"]}' adm 'contest=sc'
call /contest/admin/problems POST '{"action":"judges","letter":"A","judges":["orval"]}' adm 'contest=sc'
ck "judges por problema salvo" '[[ "$(jq -r .saved <<<"$BODY")" == "true" && "$(jq -c ".[\"p#a\"]" "$C/problem-judges.json")" == "[\"orval\"]" ]]'
call /contest/admin/problems GET '' adm 'contest=sc'
ck "GET problems traz judges"  '[[ "$(jq -c ".problems[0].judges" <<<"$BODY")" == "[\"orval\"]" ]]'
call /contest/admin/problems POST '{"action":"judges","letter":"A","judges":[]}' adm 'contest=sc'
ck "judges vazio limpa a entrada" '[[ "$(jq -c "keys" "$C/problem-judges.json")" == "[]" ]]'
call /contest/admin/settings POST '{"judges":[]}' adm 'contest=sc'
ck "judges [] remove do conf"  '! grep -q "^CONTEST_JUDGES=" "$C/conf"'

echo "== problemas GET/add/reorder/rename/remove =="
call /contest/admin/problems GET '' adm 'contest=sc'
ck "2 problemas (A,B)"    '[[ "$(jq -r ".problems|length" <<<"$BODY")" == 2 && "$(jq -r ".problems[0].letter" <<<"$BODY")" == "A" ]]'
call /contest/admin/problems POST '{"action":"add","problem":{"source":"cdmoj","problem_id":"p/c","name":"Prob C","letter":"C"}}' adm 'contest=sc'
ck "add -> 3 problemas"   '[[ "$(jq -r ".problems|length" <<<"$BODY")" == 3 ]]'
ck "conf PROBS tem 15"    '[[ "$( . "$C/conf"; echo ${#PROBS[@]} )" == 15 ]]'
call /contest/admin/problems POST '{"action":"reorder","order":["C","A","B"]}' adm 'contest=sc'
ck "reorder: 1º agora p#c, letra A" '[[ "$(jq -r ".problems[0].problem_id" <<<"$BODY")" == "p#c" && "$(jq -r ".problems[0].letter" <<<"$BODY")" == "A" ]]'
call /contest/admin/problems POST '{"action":"rename","letter":"A","name":"Renomeado"}' adm 'contest=sc'
ck "rename name"          '[[ "$(jq -r ".problems[0].name" <<<"$BODY")" == "Renomeado" ]]'
call /contest/admin/problems POST '{"action":"remove","letter":"C"}' adm 'contest=sc'
ck "remove -> 2 problemas" '[[ "$(jq -r ".problems|length" <<<"$BODY")" == 2 ]]'
ck "auditoria problems"   'grep -q "	problems-" "$C/var/admin-audit.log"'

echo "== proteção =="
call /contest/admin/settings POST '{"name":"x"}' usr 'contest=sc'
ck "não-admin 403"        '[[ "$OUT" == *"Status: 403"* ]]'

echo "== auditoria do painel (03/10/2026): atômico, só o que muda, idioma automático, linguagens antigas, freeze futuro =="
cp "$C/conf" "$FIX/conf.at"
call /contest/admin/settings POST '{"name":"Nome Novo","locale":"es","tz":"Marte/Olympus"}' adm 'contest=sc'
ck "fuso inválido = 422 e NADA gravado (antes nome/idioma ficavam)" '[[ "$(jq -r .error.code <<<"$BODY")" == tz_invalid ]] && cmp -s "$C/conf" "$FIX/conf.at"'
call /contest/admin/settings POST '{"show_tl":true,"allow_backup":true}' adm 'contest=sc'
call /contest/admin/settings POST '{"show_tl":true,"allow_backup":true}' adm 'contest=sc'
ck "salvar sem mudar nada: changed vazio e audita 'nada'" '[[ "$(jq -c .changed <<<"$BODY")" == "[]" ]] && tail -1 "$C/var/admin-audit.log" | grep -q "settings	nada"'
call /contest/admin/settings POST '{"locale":"es"}' adm 'contest=sc'
ck "o audit diz de onde veio e para onde foi (CHAVE=antes→depois)" 'tail -1 "$C/var/admin-audit.log" | grep -qE "	settings	(.*,)?LOCALE=[^,]*→es(,|$)"'
ck "…e a resposta segue só com o valor novo" '[[ "$(jq -c .changed <<<"$BODY")" == *\"LOCALE=es\"* ]]'
call /contest/admin/settings POST '{"locale":""}' adm 'contest=sc'
ck "idioma vazio = automático (LOCALE sai do conf)" '! grep -q "^LOCALE=" "$C/conf"'
ck "…e o audit leva o valor que saiu (LOCALE=es→padrao)" 'tail -1 "$C/var/admin-audit.log" | grep -qE "	settings	(.*,)?LOCALE=es→padrao(,|$)"'
call /contest/admin/settings GET '' adm 'contest=sc'
ck "GET: locale_set false sem LOCALE" '[[ "$(jq -r .locale_set <<<"$BODY")" == false ]]'
call /contest/admin/settings POST '{"languages":["C","CPP","PY3","cc","md"]}' adm 'contest=sc'
ck "linguagens na grafia antiga canonizadas e o id desconhecido mantido" '( LANGUAGES=""; source "$C/conf"; [[ "$LANGUAGES" == "c cpp md py" ]] )'
sed -i '/^FREEZE_TIME=/d' "$C/conf"; printf 'FREEZE_TIME=%s\n' "$(( $(date +%s) + 7200 ))" >> "$C/conf"
call /contest/admin/settings POST '{"freeze":0}' adm 'contest=sc'
ck "apagar um freeze que ainda não começou é livre" '[[ "$(jq -r .saved <<<"$BODY")" == true ]] && ! grep -q "^FREEZE_TIME=[1-9]" "$C/conf"'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail>0?1:0 ))
