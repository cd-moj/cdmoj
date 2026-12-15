#!/bin/bash
# smoke-medals.sh — /contest/medals (as medalhas do placar final e da revelação; 15/12/2026).
#   · GERAL: os números do placar Geral da mesa do telão, lidos do arquivo CRU — sem configuração salva (`contests:null`,
#     arquivo ausente, sem o placar da visão pública) = null, nunca o 1/2/3 da proposta; anônimo fora da organização = null;
#   · `final` é do servidor: prova acabada para todas as sedes E sem congelamento em vigor;
#   · por SEDE: o chefe (.cstaff) lê e grava SÓ a dele, a sede vem da sessão (escopo de UMA sede; caixa não importa);
#     escopo de duas sedes ou por regex = sem medalha e sem escrita; a mesa (.animeitor/admin) grava qualquer uma e vê a
#     tabela inteira (sedes dos times ∪ dos chefes ∪ gravadas); time não grava nem vê a tabela;
#   · validação: inteiros ≥ 0, cumulativos; `clear` apaga.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"

NOW="$EPOCHSECONDS"
C="$FIX/md"; mkdir -p "$C/var" "$C/print-requests"
mkconf(){ # <início> <fim> <freeze> [linhas extras]
  { printf 'CONTEST_ID=md\nCONTEST_TYPE=icpc\nCONTEST_START=%s\nCONTEST_END=%s\nFREEZE_TIME=%s\nUSER_STORE=v2\n' "$1" "$2" "$3"
    printf "PROBS=(f0 col/pa 'Prob A' A 'col#pa')\n"
    [[ -n "${4:-}" ]] && printf '%s\n' "$4"; } > "$C/conf"; }
mkconf $(( NOW - 7200 )) $(( NOW + 3600 )) $(( NOW - 600 ))
printf '%s' '[{"name":"Norte","regex":"^n"},{"name":"Sul","regex":"^s"}]' > "$C/regions.json"
for u in md.admin md.judge md.animeitor md.cstaff md2.cstaff md3.cstaff md.staff n1 n2 s1 s2 s3; do fx_user "$C" "$u" p "$u"; done
# md.cstaff: UMA sede (caixa diferente da árvore); md2.cstaff: duas sedes; md3.cstaff: regex
printf '%s' '{"md.cstaff":["region:norte"],"md2.cstaff":["region:Norte","region:Sul"],"md3.cstaff":["^s"],"md.staff":["region:Sul"]}' \
  > "$C/print-requests/staff-filters.json"
mktok(){ printf 'CONTEST=%q\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' md "$1" "$1" "$NOW" > "$SESS/t-$1"; }
for u in md.admin md.judge md.animeitor md.cstaff md2.cstaff md3.cstaff md.staff n1; do mktok "$u"; done
call(){ # <método> <token|""> <query> [corpo]
  local bd="${4:-}"
  OUT="$(printf '%s' "$bd" | PATH_INFO=/contest/medals REQUEST_METHOD="$1" QUERY_STRING="$3" CONTENT_LENGTH="${#bd}" \
    HTTP_AUTHORIZATION="${2:+Bearer $2}" CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" 2>&1)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"
  CODE="$(printf '%s' "$OUT" | sed -n 's/^Status: \([0-9]*\).*/\1/p' | head -1)"; }
get(){ call GET "${1:-}" "contest=md${2:+&$2}"; }
post(){ call POST "$1" "contest=md" "$2"; }
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${CODE:-} ${BODY:0:300}"; ((fail++)); fi; }
J(){ jq -c "$1" <<<"$BODY" 2>/dev/null; }

echo "== GERAL: só com o placar Geral SALVO =="
get; ck "sem animeitor.json: geral null" '[[ $CODE == 200 && $(J .geral) == null ]]'
printf '%s' '{"url":"","contests":null}' > "$C/animeitor.json"
get; ck "contests:null (proposta não revisada): null, nunca 1/2/3" '[[ $(J .geral) == null ]]'
printf '%s' '{"contests":[{"name":"País","source":{"kind":"view","id":"pais"},"ouro":9,"prata":9,"bronze":9,"sites":[]}]}' > "$C/animeitor.json"
get; ck "sem o placar da visão pública: null" '[[ $(J .geral) == null ]]'
printf '%s' '{"contests":[{"name":"X","source":{"kind":"view","id":"pais"},"ouro":9,"prata":9,"bronze":9},{"name":"Renomeado","source":{"kind":"view","id":"public"},"ouro":2,"prata":4,"bronze":6}]}' > "$C/animeitor.json"
get; ck "o Geral pela FONTE (nome editado, 2º da lista)" '[[ $(J .geral) == "{\"ouro\":2,\"prata\":4,\"bronze\":6}" ]]'
get t-n1; ck "time logado também lê (é público como o placar)" '[[ $CODE == 200 && $(J .geral.ouro) == 2 ]]'
mkconf $(( NOW - 7200 )) $(( NOW + 3600 )) $(( NOW - 600 )) 'SCORE_ANON=1'
get t-n1; ck "anônimo: time recebe null" '[[ $(J .geral) == null ]]'
get t-md.judge; ck "anônimo: juiz (organização) recebe os números" '[[ $(J .geral.bronze) == 6 ]]'

echo "== final =="
mkconf $(( NOW - 7200 )) $(( NOW + 3600 )) $(( NOW - 600 ))
get t-md.judge; ck "prova rodando: final false (mesmo p/ quem recebe o completo)" '[[ $(J .final) == false ]]'
mkconf $(( NOW - 7200 )) $(( NOW - 60 )) $(( NOW - 600 ))
get; ck "acabou, congelado em vigor: final false" '[[ $(J .final) == false ]]'
mkconf $(( NOW - 7200 )) $(( NOW - 60 )) 0
get; ck "acabou e descongelado: final true" '[[ $(J .final) == true ]]'
printf '[{"regex":"^s","end":%s}]' $(( NOW + 600 )) > "$C/time-overrides.json"
echo "CONTEST_MODULES=sedes" >> "$C/conf"
get; ck "sede prorrogada: ainda não é final" '[[ $(J .final) == false ]]'
rm -f "$C/time-overrides.json"; mkconf $(( NOW - 7200 )) $(( NOW - 60 )) 0

echo "== por SEDE: o chefe só a dele =="
get t-md.cstaff scope=mine
ck "chefe de UMA sede: scope one, sem números ainda" '[[ $(J .scope) == "\"one\"" && $(J .site) == null && $(J .site_name) == "\"norte\"" ]]'
post t-md.cstaff '{"contest":"md","ouro":1,"prata":2,"bronze":3}'
ck "chefe grava a dele (sede da sessão)" '[[ $CODE == 200 && $(J .site.ouro) == 1 && $(J .site.by) == "\"md.cstaff\"" ]]'
get t-md.cstaff scope=mine; ck "relê" '[[ $(J .site.bronze) == 3 ]]'
post t-md.cstaff '{"contest":"md","site":"NORTE","ouro":0,"prata":1,"bronze":2}'
ck "nome da própria sede em outra caixa: aceita" '[[ $CODE == 200 && $(J .site.ouro) == 0 ]]'
post t-md.cstaff '{"contest":"md","site":"Sul","ouro":1,"prata":2,"bronze":3}'
ck "outra sede: 403 site_forbidden" '[[ $CODE == 403 && $(J .error.code) == "\"site_forbidden\"" ]]'
ck "…e a do Sul não nasceu" '[[ $(jq -r "has(\"sul\")" "$C/site-medals.json") == false ]]'
get t-md2.cstaff scope=mine; ck "duas sedes: multi, sem medalha" '[[ $(J .scope) == "\"multi\"" && $(J .site) == null ]]'
post t-md2.cstaff '{"contest":"md","site":"Sul","ouro":1,"prata":2,"bronze":3}'
ck "duas sedes: não grava (403 site_scope)" '[[ $CODE == 403 && $(J .error.code) == "\"site_scope\"" ]]'
get t-md3.cstaff scope=mine; ck "escopo por regex que dá UMA sede: a sede dela (staff_regions)" '[[ $(J .scope) == "\"one\"" && $(J .site_name) == "\"Sul\"" ]]'
get t-md.admin scope=mine; ck "admin não tem scope=mine (403)" '[[ $CODE == 403 ]]'
get t-n1 scope=all; ck "time não vê a tabela (403)" '[[ $CODE == 403 ]]'
get t-md.cstaff scope=all; ck "chefe não vê a tabela (403)" '[[ $CODE == 403 ]]'
post t-n1 '{"contest":"md","site":"Norte","ouro":1,"prata":2,"bronze":3}'; ck "time não grava (403)" '[[ $CODE == 403 ]]'
post t-md.staff '{"contest":"md","site":"Sul","ouro":1,"prata":2,"bronze":3}'; ck ".staff não grava (403)" '[[ $CODE == 403 ]]'
post "" '{"contest":"md","site":"Sul","ouro":1,"prata":2,"bronze":3}'; ck "sem sessão: 401" '[[ $CODE == 401 ]]'

echo "== a mesa: qualquer sede, tabela inteira =="
post t-md.animeitor '{"contest":"md","site":"Sul","ouro":1,"prata":1,"bronze":2}'; ck ".animeitor grava o Sul" '[[ $CODE == 200 && $(J .site.name) == "\"Sul\"" ]]'
post t-md.admin '{"contest":"md","site":"Lab extra","ouro":1,"prata":2,"bronze":3}'; ck "admin grava sede sem time" '[[ $CODE == 200 ]]'
get t-md.animeitor scope=all
ck "tabela: Norte (2 times, chefe md.cstaff, 0/1/2), Sul (3 times), Lab extra" \
  '[[ $(J "[.sites[] | [.name, .teams, (.chiefs|join(\",\")), .ouro, .prata, .bronze]]") == "[[\"Lab extra\",0,\"\",1,2,3],[\"Norte\",2,\"md.cstaff\",0,1,2],[\"Sul\",3,\"\",1,1,2]]" ]]'
ck "chefes sem sede única listados à parte" '[[ $(J "[.other_chiefs[]] | sort") == "[\"md2.cstaff\",\"md3.cstaff\"]" ]]'
ck "a tabela traz o Geral e o final" '[[ $(J .geral.ouro) == 2 && $(J .final) == true ]]'
post t-md.admin '{"contest":"md","site":"Lab extra","clear":true}'; ck "clear apaga" '[[ $CODE == 200 && $(J .site) == null && $(jq -r "has(\"lab extra\")" "$C/site-medals.json") == false ]]'

echo "== validação =="
for b in '{"contest":"md","site":"Sul","ouro":3,"prata":2,"bronze":4}' '{"contest":"md","site":"Sul","ouro":-1,"prata":2,"bronze":4}' \
         '{"contest":"md","site":"Sul","ouro":1.5,"prata":2,"bronze":4}' '{"contest":"md","site":"Sul","ouro":"1","prata":2,"bronze":4}' \
         '{"contest":"md","site":"Sul","prata":2,"bronze":4}'; do
  post t-md.animeitor "$b"; ck "recusa $b" '[[ $CODE == 422 && $(J .error.code) == "\"medals_invalid\"" ]]'
done
post t-md.animeitor '{"contest":"md","site":"a/b","ouro":1,"prata":2,"bronze":3}'; ck "nome com / recusado" '[[ $CODE == 422 ]]'
post t-md.animeitor '{"contest":"md","site":"","ouro":1,"prata":2,"bronze":3}'; ck "mesa sem sede: recusa" '[[ $CODE == 422 ]]'
ck "o arquivo ficou como estava (Sul 1/1/2)" '[[ $(jq -c ".sul | [.ouro,.prata,.bronze]" "$C/site-medals.json") == "[1,1,2]" ]]'
ck "audit registra quem mudou" '[[ $(grep -c "site-medals" "$C/var/admin-audit.log" 2>/dev/null) -ge 4 ]]'

echo "== contest SECRETO: anônimo não lê =="
echo 'SECRET=1' >> "$C/conf"
get; ck "sem sessão: 401" '[[ $CODE == 401 ]]'

echo; echo "smoke-medals: $pass passed, $fail failed"
(( fail == 0 ))
