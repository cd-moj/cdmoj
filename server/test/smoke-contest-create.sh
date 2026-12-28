#!/bin/bash
# Testa criação de contest: permissão (lista/threshold/deny), criação (banco/por-id/custom),
# validações, template, import de tar, e moderação (listar/remover) do admin.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
T="$FIX/treino"; mkdir -p "$T/var/jsons"
printf 'CONTEST_ID=treino\nCONTEST_TYPE=lista-publica\nUSER_STORE=v2\nSUPERADMINS=boss.admin\n' > "$T/conf"   # remover contest alheio é do super
for u in boss.admin:Boss regular:"Regular User" nobody:"No Body" solver:"Sol Ver" banned:"Ban Ned"; do :; done
fx_user "$T" boss.admin p "Boss"
fx_user "$T" regular s "Regular User"
fx_user "$T" nobody s "No Body"
fx_user "$T" solver s "Sol Ver"
fx_user "$T" banned s "Ban Ned"
# sessões
printf 'CONTEST=treino\nLOGIN=boss.admin\nUSERFULLNAME=Boss\nLOGINAT=1\n' > "$SESS/adm"
printf 'CONTEST=treino\nLOGIN=regular\nUSERFULLNAME=Regular User\nLOGINAT=1\n' > "$SESS/reg"
printf 'CONTEST=treino\nLOGIN=nobody\nUSERFULLNAME=No Body\nLOGINAT=1\n' > "$SESS/nob"
printf 'CONTEST=treino\nLOGIN=solver\nUSERFULLNAME=Sol Ver\nLOGINAT=1\n' > "$SESS/sol"
printf 'CONTEST=treino\nLOGIN=banned\nUSERFULLNAME=Ban Ned\nLOGINAT=1\n' > "$SESS/ban"
# histórico: solver resolveu 2 problemas distintos (metrics é o que cc_solved_count lê)
{ printf '1:prob/a:C:Accepted,100p:1:h1\n'; printf '2:prob/b:C:Accepted,100p:2:h2\n'
  printf '3:prob/a:C:Wrong Answer:3:h3\n'; } > "$T/users/solver/history"
( source "$ROOT/api/v1/lib/users.sh"; CONTESTSDIR="$FIX" metrics_recompute treino solver )
# banco: um problema com enunciado + dois com coleções (sorteio; sem var/problems.json => exercita o fallback FRIO)
printf '%s' '{"id":"bankprob","title":"Banco Prob","tags":["#x"],"statement_html_b64":"PGgxPm9pPC9oMT4="}' > "$T/var/jsons/bankprob.json"
printf '%s' '{"id":"apc#vet","title":"Vetores","tags":["#vetor"],"collections":["Prova 1","problemas-apc"]}' > "$T/var/jsons/apc#vet.json"
printf '%s' '{"id":"apc#mat","title":"Matrizes","tags":["#matriz"],"collections":["problemas-apc"]}' > "$T/var/jsons/apc#mat.json"
# índice de owners FRESCO na fixture — sem ele, ensure_owners_index regenerava do banco REAL
# da máquina (gen-problem-owners.sh) e o autocomplete respondia com problemas de verdade.
printf '%s' '{"problems":[
 {"id":"bankprob","title":"Banco Prob","owner":"someone","collaborators":[],"public":true},
 {"id":"apc#vet","title":"Vetores","owner":"someone","collaborators":[],"public":true},
 {"id":"apc#mat","title":"Matrizes","owner":"someone","collaborators":[],"public":true},
 {"id":"priv#other2","title":"Privado alheio","owner":"someone","collaborators":[],"public":false}
]}' > "$T/var/problem-owners.json"

NOW="$(date +%s)"; FUT=$(( NOW + 100000 )); PAST=$(( NOW - 100 ))
call(){ # <path> <method> <body> <token> <query>
  OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="${5:-}" HTTP_AUTHORIZATION="Bearer ${4:-adm}" \
    CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" <<<"${3:-}" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:200}"; ((fail++)); fi; }

echo "== permissão (default: ninguém além de admin) =="
call /treino/contest-create/permission GET '' nob
ck "nobody não pode"        '[[ "$(jq -r .can_create <<<"$BODY")" == false ]]'
call /treino/contest-create/permission GET '' adm
ck "admin pode"             '[[ "$(jq -r .can_create <<<"$BODY")" == true ]]'
ck "admin allowed_modes tem outro" '[[ "$(jq -r ".allowed_modes|index(\"outro\")" <<<"$BODY")" != null ]]'

echo "== admin define permissões (threshold 2, allow regular, deny banned) =="
call /treino/admin/contest-perms POST '{"threshold":2,"allow":["regular"],"deny":["banned"]}' adm
ck "salvou"                 '[[ "$(jq -r .saved <<<"$BODY")" == true ]]'
call /treino/admin/contest-perms GET '' adm
ck "GET reflete threshold"  '[[ "$(jq -r .perms.threshold <<<"$BODY")" == 2 ]]'

echo "== permissão por lista / threshold / deny =="
call /treino/contest-create/permission GET '' reg
ck "regular pode (allow)"   '[[ "$(jq -r .can_create <<<"$BODY")" == true ]]'
call /treino/contest-create/permission GET '' sol
ck "solver pode (threshold)" '[[ "$(jq -r .can_create <<<"$BODY")" == true && "$(jq -r .solved_count <<<"$BODY")" == 2 ]]'
call /treino/contest-create/permission GET '' ban
ck "banned bloqueado (deny)" '[[ "$(jq -r .can_create <<<"$BODY")" == false ]]'
call /treino/contest-create/permission GET '' nob
ck "nobody ainda não pode"  '[[ "$(jq -r .can_create <<<"$BODY")" == false ]]'

echo "== id com ponto: recusado (o id vira o subdomínio <id>.moj…; com ponto seriam 2 rótulos — lib/team-host.sh) =="
call /treino/contest-create/create POST "{\"id\":\"a.b\",\"name\":\"Ponto\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"}]}" reg
ck "id a.b → 422 id_invalid" '[[ "$(jq -r .error.code <<<"$BODY")" == id_invalid && ! -d "$FIX/a.b" ]]'

echo "== criação (banco + por-id + enunciado custom) =="
SPEC="{\"id\":\"test-create\",\"name\":\"Test Create\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"},{\"source\":\"cdmoj\",\"problem_id\":\"secret/foo\",\"name\":\"Foo\",\"letter\":\"B\"},{\"problem_id\":\"x/custom\",\"name\":\"Cust\",\"letter\":\"C\",\"statement_b64\":\"PHA+Y3VzdDwvcD4=\"}]}"
call /treino/contest-create/create POST "$SPEC" reg
ck "criou"                  '[[ "$(jq -r .contest_id <<<"$BODY")" == "test-create" ]]'
ck "devolveu senha admin"   '[[ -n "$(jq -r .admin_password <<<"$BODY")" && "$(jq -r .admin_login <<<"$BODY")" == "regular.admin" ]]'
ck "dir criado"             '[[ -d "$FIX/test-create" && -f "$FIX/test-create/conf" ]]'
ck "owner=regular"          '[[ "$(cat "$FIX/test-create/owner")" == regular ]]'
ck "created-by presente"    '[[ -f "$FIX/test-create/created-by" ]]'
ck "store tem regular.admin" '[[ -f "$FIX/test-create/users/regular.admin/account.json" ]]'
ck "conf: tipo icpc, 3 probs" '[[ "$( . "$FIX/test-create/conf"; echo "$CONTEST_TYPE ${#PROBS[@]}" )" == "icpc 15" ]]'
ck "enunciado do banco"     '[[ -f "$FIX/test-create/enunciados/bankprob.html" ]]'
ck "enunciado custom (x#custom)" '[[ -f "$FIX/test-create/enunciados/x#custom.html" ]]'
ck "o HTML pronto do spec passa pela lista do enunciado, com a moldura dele" 'grep -q "<p>cust</p>" "$FIX/test-create/enunciados/x#custom.html" && grep -q "Content-Security-Policy" "$FIX/test-create/enunciados/x#custom.html"'
HTM="$(printf '<html><body><script>S1</script><p onclick="S2">ok</p><iframe src="/x"></iframe></body></html>' | base64 -w0)"
call /treino/contest-create/create POST "{\"id\":\"test-html\",\"name\":\"H\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"x/h\",\"name\":\"H\",\"letter\":\"A\",\"statement_b64\":\"$HTM\"}]}" reg
ck "script, evento e quadro não chegam ao contest" '[[ "$(jq -r .contest_id <<<"$BODY")" == test-html ]] && grep -q "<p>ok</p>" "$FIX/test-html/enunciados/x#h.html" && ! grep -qE "S[12]|<iframe|<script" "$FIX/test-html/enunciados/x#h.html"'; rm -rf "$FIX/test-html"
ck "o audit da criação diz o tamanho do que nasceu" 'grep -qP "\tregular\tcontest-create\tid=test-create mode=icpc name=Test Create contas=1 problemas=3 rodadas=\d+ modulos=" "$T/var/admin-audit.log"'

echo "== validações =="
# spec SEM `name` (montado à mão / pela API): o nome é o TÍTULO do banco, não o id (relato 2026-09-18)
call /treino/contest-create/create POST "{\"id\":\"semnome\",\"name\":\"Sem Nome\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"apc#vet\"},{\"problem_id\":\"apc/mat\",\"title\":\"Meu Título\"},{\"problem_id\":\"x/naoexiste\"}]}" reg
ck "create sem name: sucesso"                 '[[ "$(jq -r .success <<<"$BODY")" == true ]]'
ck "…nome = título do banco"                  'grep -q "PROBS=.*Vetores" "$FIX/semnome/conf"'
# lido como o sistema lê (source): em locale C o `printf %q` grava $'Meu T\303\255tulo' e um grep do texto cru falhava
ck "…title do spec vale como nome"          '( source "$FIX/semnome/conf"; [[ " ${PROBS[*]} " == *" Meu Título "* ]] )'
ck "…fora do banco: cai no id (como antes)"   'grep -q "x#naoexiste x#naoexiste\|x#naoexiste C" "$FIX/semnome/conf" || grep -q "x\\\\#naoexiste" "$FIX/semnome/conf"'
call /treino/contest-create/create POST "{\"id\":\"treino\",\"name\":\"X\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "id reservado 409"       '[[ "$OUT" == *"Status: 409"* ]]'
call /treino/contest-create/create POST "$SPEC" reg
ck "id duplicado 409"       '[[ "$OUT" == *"Status: 409"* ]]'
call /treino/contest-create/create POST "{\"id\":\"rgbad\",\"name\":\"Sedes ruins\",\"mode\":\"icpc\",\"end\":$FUT,\"modules\":{\"sedes\":{\"regions\":[{\"name\":\"BR\",\"regex\":\"^br\\\\b\"}]}},\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "regex de sede fora do subconjunto seguro na criação -> 422 regions_invalid, nada criado" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == regions_invalid && "$(jq -r ".error.nodes[0].err" <<<"$BODY")" == word_boundary && ! -d "$FIX/rgbad" ]]'
call /treino/contest-create/create POST "{\"name\":\"\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "sem nome 422"           '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"id\":\"loc-es\",\"name\":\"Loc ES\",\"mode\":\"icpc\",\"locale\":\"es\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "create: locale es gravado" '[[ "$(jq -r .success <<<"$BODY")" == true ]] && grep -q "^LOCALE=es$" "$FIX/loc-es/conf"'
call /treino/contest-create/create POST "{\"id\":\"loc-xx\",\"name\":\"Loc XX\",\"mode\":\"icpc\",\"locale\":\"de\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "create: locale inválido 422 (nada criado)" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == locale_invalid && ! -e "$FIX/loc-xx" ]]'
call /treino/contest-create/create POST "{\"name\":\"Y\",\"mode\":\"icpc\",\"end\":$PAST,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "fim no passado 422"     '[[ "$OUT" == *"Status: 422"* ]]'
# privado alheio no TOPO e numa RODADA PLANEJADA do spec unificado: 404 (sem listar o id)
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"priv#other2\",\"name\":\"P\"}]}" reg
ck "privado alheio no topo: 404 problem_denied" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied && "$BODY" != *"priv#other2"* ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}],\"modules\":{\"rodadas\":{\"rounds\":[{\"slug\":\"r2\",\"start\":$((FUT+10)),\"end\":$((FUT+100)),\"problems\":[{\"bank_id\":\"priv#other2\"}]}]}}}" reg
ck "privado alheio numa rodada do spec: 404" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied ]]'
# cc_spec_guard: `"rodadas":true` (formato válido) e os dois ids de cada item (bank_id e problem_id)
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"modules\":{\"rodadas\":true},\"problems\":[{\"bank_id\":\"priv#other2\",\"name\":\"P\"}]}" reg
ck "rodadas:true + privado no topo: 404" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"problem_id\":\"priv/other2\",\"name\":\"P\"}]}" reg
ck "bank_id público + problem_id privado: 404 (confere o id que vai ao PROBS)" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"priv#other2\",\"problem_id\":\"bankprob\",\"name\":\"P\"}]}" reg
ck "bank_id privado (de onde sai o enunciado) + problem_id público: 404" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied ]]'
# rodadas com on:false: a guarda confere todas, sem olhar o `on`
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"allow_empty\":true,\"problems\":[],\"modules\":{\"rodadas\":{\"on\":false,\"rounds\":[{\"slug\":\"r2\",\"start\":$((FUT+10)),\"end\":$((FUT+100)),\"problems\":[{\"problem_id\":\"priv#other2\"}]}]}}}" reg
ck "rodadas on:false com privado: 404 (o aplicador grava mesmo assim)" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied ]]'
ck "e o contest NÃO nasceu"  '[[ ! -d "$FIX/z" && -z "$(ls -d "$FIX"/*/ 2>/dev/null | xargs -n1 basename 2>/dev/null | grep -x z)" ]]'
# LETRA (PR #36): a automática é a 1ª LIVRE — pela POSIÇÃO, [{letter:B},{}] dava "B B"; letra repetida
# (sem diferenciar caixa) no topo ou numa rodada do spec = 422, e nada nasce
call /treino/contest-create/create POST "{\"id\":\"let-free\",\"name\":\"Letras\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\",\"letter\":\"B\"},{\"problem_id\":\"a/c\",\"name\":\"AC\"}]}" reg
ck "create [B, sem letra]: a sem letra recebe A (1ª livre), nunca B de novo" '[[ "$(jq -r .success <<<"$BODY")" == true ]] && ( . "$FIX/let-free/conf"; [[ "${PROBS[3]}" == B && "${PROBS[8]}" == A ]] )'
call /treino/contest-create/create POST "{\"id\":\"let-dup\",\"name\":\"Dup\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\",\"letter\":\"A\"},{\"problem_id\":\"a/c\",\"name\":\"AC\",\"letter\":\"a\"}]}" reg
ck "create com letra repetida (outra caixa): 422 letter_dup, nada criado" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == letter_dup && ! -d "$FIX/let-dup" ]]'
call /treino/contest-create/create POST "{\"id\":\"let-rdup\",\"name\":\"RDup\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}],\"modules\":{\"rodadas\":{\"rounds\":[{\"slug\":\"r2\",\"start\":$((FUT+10)),\"end\":$((FUT+100)),\"problems\":[{\"bank_id\":\"bankprob\",\"letter\":\"C\"},{\"bank_id\":\"bankprob\",\"letter\":\"C\"}]}]}}}" reg
ck "rodada do spec com letra repetida: 422, nada criado" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.message <<<"$BODY")" == *repetida* && ! -d "$FIX/let-rdup" ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}],\"modules\":{\"foo\":true}}" reg
ck "módulo desconhecido no spec: 422" '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}],\"modules\":{\"rodadas\":{\"rounds\":[{\"slug\":\"r2\",\"start\":$((FUT+100)),\"end\":$((FUT+10))}]}}}" reg
ck "rodada do spec com fim antes do início: 422" '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}],\"modules\":{\"coortes\":{\"cohorts\":[{\"id\":\"x\",\"regex\":\"[\"}]}}}" reg
ck "coorte do spec com regex inválida: 422" '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"name\":\"Y\",\"mode\":\"zzz\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" reg
ck "modo inválido 422"      '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"name\":\"Z\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\"}]}" nob
ck "não-permitido 403"      '[[ "$OUT" == *"Status: 403"* ]]'

echo "== template =="
call /treino/contest-create/template GET '' reg
ck "template baixa JSON"    '[[ "$OUT" == *"Content-Disposition"* ]] && jq -e .problems <<<"$BODY" >/dev/null'
ck "template sem allow_late (removido)" '[[ "$(jq -r "has(\"allow_late\")" <<<"$BODY")" == false ]]'

echo "== busca no banco =="
call /treino/contest-create/problems GET '' reg 'q=banco'
ck "acha bankprob"          '[[ "$(jq -r ".problems[0].id" <<<"$BODY")" == "bankprob" ]]'

echo "== coleções + sorteio por coleção =="
call /treino/contest-create/collections GET '' reg
ck "lista coleções com contagem" '[[ "$(jq -r ".collections[]|select(.collection==\"problemas-apc\").count" <<<"$BODY")" == 2 ]]'
ck "coleção com espaço presente" '[[ "$(jq -r ".collections[]|select(.collection==\"Prova 1\").count" <<<"$BODY")" == 1 ]]'
call /treino/contest-create/collections GET '' nob
ck "collections exige criador 403" '[[ "$OUT" == *"Status: 403"* ]]'
call /treino/contest-create/draw GET '' reg 'collections=%5B%22problemas-apc%22%5D&count=10&seed=7'
ck "draw por coleção: 2 candidatos" '[[ "$(jq -r .candidates <<<"$BODY")" == 2 && "$(jq -r .drawn <<<"$BODY")" == 2 ]]'
ck "draw ecoa collections"  '[[ "$(jq -rc .collections <<<"$BODY")" == "[\"problemas-apc\"]" ]]'
call /treino/contest-create/draw GET '' reg 'collections=%5B%22Prova%201%22%5D&count=10&seed=7'
ck "coleção com espaço: só apc#vet" '[[ "$(jq -r .candidates <<<"$BODY")" == 1 && "$(jq -r ".problems[0].id" <<<"$BODY")" == "apc#vet" ]]'
call /treino/contest-create/draw GET '' reg 'collections=%5B%22problemas-apc%22%5D&tags=%23matriz&count=10&seed=7'
ck "coleção E tag combinadas (AND)" '[[ "$(jq -r .candidates <<<"$BODY")" == 1 && "$(jq -r ".problems[0].id" <<<"$BODY")" == "apc#mat" ]]'
call /treino/contest-create/draw GET '' reg 'collections=notjson&count=10&seed=7'
ck "collections inválido = sem filtro" '[[ "$(jq -r .candidates <<<"$BODY")" == 3 ]]'
call /treino/contest-create/draw GET '' reg 'tags=%23x&count=10&seed=7'
ck "draw só por tag segue ok"  '[[ "$(jq -r .candidates <<<"$BODY")" == 1 && "$(jq -r ".problems[0].id" <<<"$BODY")" == "bankprob" ]]'

echo "== paridade do spec: toggles/priority/langs/pdf =="
PDF64="$(printf '%%PDF-fake' | base64 -w0)"
SPEC2="{\"id\":\"tog-c\",\"name\":\"Toggles\",\"mode\":\"icpc\",\"priority\":\"prova\",\"end\":$FUT,\"languages\":[\"C\",\"CPP\",\"bad lang!\"],\"show_log\":false,\"show_editor\":false,\"show_tl\":false,\"allow_backup\":false,\"allow_print\":false,\"score_anon\":true,\"manual_verdict\":true,\"allow_late\":true,\"login_ua_substring\":\"MOJBOX\",\"score_full_users\":[\"prof\",\"bad user\"],\"penalty_minutes\":10,\"penalty_verdicts\":[\"ce\",\"wa\"],\"balloon_style\":\"fill\",\"review_judges\":3,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\",\"letter\":\"A\",\"languages\":[\"C\",\"PY3\"],\"statement_pdf_b64\":\"$PDF64\"}]}"
call /treino/contest-create/create POST "$SPEC2" reg
ck "criou tog-c"            '[[ "$(jq -r .contest_id <<<"$BODY")" == "tog-c" ]]'
CF="$FIX/tog-c/conf"
ck "conf: toggles não-default" 'grep -q "^SHOWLOG=0" "$CF" && grep -q "^SHOWEDITOR=0" "$CF" && grep -q "^SHOWTL=0" "$CF" && grep -q "^BACKUP=0" "$CF" && grep -q "^PRINT=0" "$CF"'
ck "conf: score_anon/manual; allow_late (REMOVIDO 28/09) aceito e ignorado" 'grep -q "^SCORE_ANON=1" "$CF" && grep -q "^MANUAL_VERDICT=1" "$CF" && ! grep -q "^ALLOWLATEUSER" "$CF"'
ck "conf: ua + score_full_users filtrado" '[[ "$( . "$CF"; echo "$LOGIN_UA_SUBSTRING/$SCORE_FULL_USERS" )" == "MOJBOX/prof" ]]'
ck "conf: priority prova"   'grep -q "^CONTEST_PRIORITY=prova" "$CF"'
ck "conf: penalidade não-default (10 / wa ce)" '[[ "$( . "$CF"; echo "$PENALTY_MINUTES/$PENALTY_VERDICTS" )" == "10/wa ce" ]]'
ck "conf: estilo do balão e juízes da revisão (16/11/2026: o assistente os mostrava e a criação não os gravava)" '[[ "$( . "$CF"; echo "$SCORE_BALLOON_STYLE/$REVIEW_JUDGES" )" == "fill/3" ]]'
ck "languages array canônico (filtra inválida)" '[[ "$( . "$CF"; echo "$LANGUAGES" )" == "c cpp" ]]'
ck "problem-langs.json por problema (PY3 legado -> py)" '[[ "$(jq -rc ".[\"bankprob\"]" "$FIX/tog-c/problem-langs.json")" == "[\"c\",\"py\"]" ]]'
ck "enunciado PDF gravado"  '[[ -f "$FIX/tog-c/enunciados/bankprob.pdf" ]]'
# o admin do tog-c é o CRIADOR + .admin (o SPEC2 não traz bloco admin): regular.admin
printf 'CONTEST=tog-c\nLOGIN=regular.admin\nUSERFULLNAME=Regular\nLOGINAT=1\n' > "$SESS/togadm"
call /contest/admin/settings GET '' togadm 'contest=tog-c'
ck "round-trip settings: toggles"  '[[ "$(jq -r ".show_log" <<<"$BODY")" == false && "$(jq -r ".score_anon" <<<"$BODY")" == true && "$(jq -r ".manual_verdict" <<<"$BODY")" == true ]]'
ck "round-trip settings: langs/ua" '[[ "$(jq -rc ".languages" <<<"$BODY")" == "[\"c\",\"cpp\"]" && "$(jq -r ".login_ua_substring" <<<"$BODY")" == "MOJBOX" ]]'
ck "round-trip settings: estilo do balão / juízes da revisão" '[[ "$(jq -r ".balloon_style" <<<"$BODY")" == fill && "$(jq -r ".review_judges" <<<"$BODY")" == 3 ]]'
ck "round-trip settings: penalidade" '[[ "$(jq -r ".penalty_minutes" <<<"$BODY")" == "10" && "$(jq -rc ".penalty_verdicts" <<<"$BODY")" == "[\"wa\",\"ce\"]" ]]'
call /treino/contest-create/create POST "{\"name\":\"BadPen\",\"mode\":\"icpc\",\"end\":$FUT,\"penalty_verdicts\":[\"xx\"],\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "penalty_verdicts inválido no create -> 422" '[[ "$OUT" == *"Status: 422"* ]]'
call /treino/contest-create/create POST "{\"name\":\"BadBln\",\"mode\":\"icpc\",\"end\":$FUT,\"balloon_style\":\"x\",\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "balloon_style inválido no create -> 422" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == balloon_style_invalid ]]'
call /treino/contest-create/create POST "{\"name\":\"BadRj\",\"mode\":\"icpc\",\"end\":$FUT,\"review_judges\":9,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "review_judges inválido no create -> 422" '[[ "$OUT" == *"Status: 422"* && "$(jq -r .error.code <<<"$BODY")" == review_judges_invalid ]]'
call /treino/contest-create/create POST "{\"id\":\"dflt-c\",\"name\":\"Padrao\",\"mode\":\"icpc\",\"end\":$FUT,\"balloon_style\":\"icon\",\"review_judges\":2,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "o padrão (icon / 2 juízes) não grava linha no conf" '! grep -qE "^(SCORE_BALLOON_STYLE|REVIEW_JUDGES)=" "$FIX/dflt-c/conf"'
call /treino/contest-create/create POST "{\"name\":\"Sup\",\"mode\":\"icpc\",\"priority\":\"super\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "priority super só admin 403" '[[ "$OUT" == *"Status: 403"* ]]'
call /treino/contest-create/create POST "{\"id\":\"nolate\",\"name\":\"NoLate\",\"mode\":\"treino\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B\"}]}" reg
ck "mode=treino não grava mais ALLOWLATEUSER (a var morreu)" '! grep -q "^ALLOWLATEUSER" "$FIX/nolate/conf"'

echo "== import de tar.gz =="
TD="$(mktemp -d)"; mkdir -p "$TD/enunciados"; printf '<p>imp</p>' > "$TD/enunciados/imp.html"
printf '%s' "{\"id\":\"imp-contest\",\"name\":\"Imp\",\"mode\":\"treino\",\"end\":$FUT,\"problems\":[{\"problem_id\":\"a/b\",\"name\":\"AB\",\"letter\":\"A\",\"statement_file\":\"imp.html\"}]}" > "$TD/contest.json"
TGZ="$(mktemp).tgz"; tar -czf "$TGZ" -C "$TD" .; B64="$(base64 -w0 "$TGZ")"; rm -rf "$TD" "$TGZ"
call /treino/contest-create/import POST "{\"tar_b64\":\"$B64\"}" reg
ck "import criou"           '[[ "$(jq -r .contest_id <<<"$BODY")" == "imp-contest" ]]'
ck "import: enunciado do tar" '[[ -f "$FIX/imp-contest/enunciados/a#b.html" ]]'
# a MESMA guarda do create/duplicate (cc_spec_guard)
TD="$(mktemp -d)"
printf '%s' "{\"id\":\"imp-priv\",\"name\":\"ImpPriv\",\"mode\":\"treino\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"priv#other2\",\"name\":\"P\"}]}" > "$TD/contest.json"
TGZ="$(mktemp).tgz"; tar -czf "$TGZ" -C "$TD" .; B64="$(base64 -w0 "$TGZ")"; rm -rf "$TD" "$TGZ"
call /treino/contest-create/import POST "{\"tar_b64\":\"$B64\"}" reg
ck "import com privado alheio: 404 problem_denied, sem listar o id" '[[ "$OUT" == *"Status: 404"* && "$(jq -r .error.code <<<"$BODY")" == problem_denied && "$BODY" != *"priv#other2"* ]]'
ck "…e o contest NÃO nasceu" '[[ ! -d "$FIX/imp-priv" ]]'
TD="$(mktemp -d)"
printf '%s' "{\"id\":\"imp-priv2\",\"name\":\"ImpPriv2\",\"mode\":\"treino\",\"end\":$FUT,\"modules\":{\"rodadas\":true},\"problems\":[{\"bank_id\":\"bankprob\",\"problem_id\":\"priv/other2\",\"name\":\"P\"}]}" > "$TD/contest.json"
TGZ="$(mktemp).tgz"; tar -czf "$TGZ" -C "$TD" .; B64="$(base64 -w0 "$TGZ")"; rm -rf "$TD" "$TGZ"
call /treino/contest-create/import POST "{\"tar_b64\":\"$B64\"}" reg
ck "import com rodadas:true + problem_id privado: 404, sem contest" '[[ "$OUT" == *"Status: 404"* && ! -d "$FIX/imp-priv2" ]]'

echo "== moderação (admin lista/remove) =="
call /treino/admin/contests GET '' adm
ck "lista criados (>=2)"    '[[ "$(jq -r ".count" <<<"$BODY")" -ge 2 ]]'
call /treino/admin/contest-remove POST '{"contest":"imp-contest","confirm":"imp-contest"}' adm
ck "removeu"                '[[ "$(jq -r .removed <<<"$BODY")" == true && ! -d "$FIX/imp-contest" ]]'
mkdir -p "$FIX/legacy"; printf 'CONTEST_ID=legacy\n' > "$FIX/legacy/conf"
call /treino/admin/contest-remove POST '{"contest":"legacy"}' adm
ck "não remove legado 403"  '[[ "$OUT" == *"Status: 403"* ]]'

echo "== id até 60 caracteres (DNS ≤ 63, evento do Animeitor moj-<id> ≤ 64; era 49 — relato do Daniel Saad, 11/12/2026) =="
for idl in saad_ifb_tg_2026_2_prova_3_segunda_chamada_parte_1 "$(printf 'a%.0s' {1..60})"; do
  call /treino/contest-create/create POST "{\"id\":\"$idl\",\"name\":\"Longo\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"}]}" reg
  ck "id de ${#idl} caracteres criado" '[[ "$(jq -r .contest_id <<<"$BODY")" == "$idl" && -f "$FIX/$idl/conf" ]]'
done
idl="$(printf 'b%.0s' {1..61})"
call /treino/contest-create/create POST "{\"id\":\"$idl\",\"name\":\"Longo\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"}]}" reg
ck "id de 61 caracteres → 422 id_invalid, diz o teto" '[[ "$(jq -r .error.code <<<"$BODY")" == id_invalid && "$(jq -r .error.message <<<"$BODY")" == *60* && ! -d "$FIX/$idl" ]]'
call /treino/contest-create/create POST "{\"id\":\"x\",\"name\":\"Curto\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"}]}" reg
ck "id de 1 caractere → 422 id_invalid" '[[ "$(jq -r .error.code <<<"$BODY")" == id_invalid && ! -d "$FIX/x" ]]'
rs="$(grep -oE "\\^\\[a-z0-9\\]\\[a-z0-9_-\\]\\{1,[0-9]+\\}\\$" "$ROOT/api/v1/lib/contest-create.sh" | head -1)"
rw="$(grep -oE "CONTEST_ID = /[^/]+/" "$ROOT/../web/shared/contest-host.js" | sed -E 's#CONTEST_ID = /(.*)/#\1#')"
ck "a regra do id é a MESMA no servidor e no assistente ($rs)" '[[ -n "$rs" && "$rs" == "$rw" ]]'
nm="$(printf 'Nome muito comprido %.0s' {1..6})"
call /treino/contest-create/create POST "{\"name\":\"$nm\",\"mode\":\"icpc\",\"end\":$FUT,\"problems\":[{\"bank_id\":\"bankprob\",\"name\":\"B1\",\"letter\":\"A\"}]}" reg
ck "id gerado do nome longo cabe (≤60, sem - no fim)" 'g="$(jq -r .contest_id <<<"$BODY")"; [[ ${#g} -le 60 && ${#g} -gt 49 && "$g" != *- && -f "$FIX/$g/conf" ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail>0?1:0 ))
