#!/bin/bash
# smoke-treino-problem-lang.sh — o /treino/problem por IDIOMA (07/12/2026). A página baixava o enunciado em TODOS os
# idiomas para mostrar um (em novembro, 1,1 GB dos 2,2 GB servidos eram traduções que ninguém abriu). Afirma:
#   · sem `lang`/`part`: o corpo é BYTE A BYTE o de sempre (o moj-comp instalado e as abas antigas leem esta forma);
#   · `lang=<l>`: metadados + `titles` + `statement` de UM idioma; sem `statements`/`statement_html_b64`; idioma que o
#     problema não tem (ou tradução vazia) cai no PT e o `statement.lang` diz o servido;
#   · `part=statement` (só o enunciado; sem `lang` = pt) e `part=meta` (sem enunciado nenhum);
#   · `lang`/`part` fora da lista = 400; problema privado = 404 em toda forma, MESMO com o ETag certo (portão antes do 304);
#   · ETag por forma, 304 com o ETag forte, o fraco (W/, o que o gzip do nginx devolve) e numa lista; muda com o json;
#   · log de atividade: `problem-view` em toda forma menos `part=statement` (a troca de idioma não é visita nova),
#     com `lang=` quando pedido, e também no 304.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; RUN="$(mktemp -d)"
trap 'rm -rf "$FIX" "$SESS" "$RUN"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
export CONTESTSDIR="$FIX" SESSIONDIR="$SESS" RUNDIR="$RUN"
J="$FIX/treino/var/jsons"; mkdir -p "$J" "$FIX/treino/var/jsons-private"
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${DBG:-${BODY:0:200}}"; ((fail++)); fi; DBG=""; }
call(){ # <query> [If-None-Match] [token]
  OUT="$(env PATH_INFO=/treino/problem REQUEST_METHOD=GET QUERY_STRING="$1" HTTP_IF_NONE_MATCH="${2:-}" \
    HTTP_AUTHORIZATION="${3:+Bearer $3}" bash "$ROUTER" 2>/dev/null </dev/null)"
  BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
code(){ printf '%s' "$OUT" | head -1 | tr -d '\r' | sed 's/^Status: //;s/ .*//'; }
hdr(){ printf '%s' "$OUT" | awk 'f{exit} /^\r?$/{f=1} {print}' | awk -F': ' -v k="$1" 'tolower($1)==tolower(k){print $2}' | tr -d '\r'; }
b64(){ printf '%s' "$1" | base64 -w0; }
dec(){ jq -r "$1" <<<"$BODY" | base64 -d 2>/dev/null; }
LOG(){ cat "$FIX/treino/var/activity-"*.log 2>/dev/null; }
views(){ LOG | awk -F'\t' -v d="$1" '$3=="problem-view" && $4==d' | wc -l; }

# pa: PT + EN + ES (o título ES vazio cai no PT); pb: só PT; pe: tradução EN VAZIA; priv: privado
jq -nc --arg pt "$(b64 '<html><body>PT</body></html>')" --arg en "$(b64 '<html><body>EN</body></html>')" \
  --arg es "$(b64 '<html><body>ES</body></html>')" \
  '{id:"col#pa", title:"Eco", public:true, statement_langs:["pt","en","es"], statement_html_b64:$pt,
    statements:{en:{title:"Echo", html_b64:$en}, es:{title:"", html_b64:$es}},
    samples:[{name:"sample1", input:"3\n", output:"3\n"}], time_limits:{c:1}, tags:["#x"]}' > "$J/col#pa.json"
jq -nc --arg pt "$(b64 '<html><body>SO PT</body></html>')" \
  '{id:"col#pb", title:"Só", public:true, statement_langs:["pt"], statement_html_b64:$pt, samples:[], time_limits:{c:2}}' > "$J/col#pb.json"
jq -nc --arg pt "$(b64 '<html><body>PT E</body></html>')" \
  '{id:"col#pe", title:"Vazio", public:true, statement_langs:["pt","en"], statement_html_b64:$pt,
    statements:{en:{title:"Empty", html_b64:""}}}' > "$J/col#pe.json"
jq -nc --arg pt "$(b64 '<html><body>SEGREDO</body></html>')" \
  '{id:"col#priv", title:"Prova", public:false, statement_langs:["pt","en"], statement_html_b64:$pt,
    statements:{en:{title:"Exam", html_b64:$pt}}}' > "$J/col#priv.json"
fx_user "$FIX/treino" aluno s "Aluno"
printf 'CONTEST=%q\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' treino aluno Aluno "$EPOCHSECONDS" > "$SESS/tok1"

echo "== sem lang: o corpo de sempre =="
call "id=col%23pa"
ck "200"                                                  '[[ "$(code)" == 200 ]]'
ck "corpo BYTE A BYTE = {success:true} + json"            '[[ "$BODY" == "$(jq -c "{success:true} + ." "$J/col#pa.json")" ]]'
ck "ETag e Cache-Control private, no-cache"               '[[ -n "$(hdr ETag)" && "$(hdr Cache-Control)" == "private, no-cache" ]]'
ET_FULL="$(hdr ETag)"

echo "== lang=en: um idioma só =="
call "id=col%23pa&lang=en" "" tok1
ck "statement EN (lang, título, corpo)"                   '[[ "$(jq -r .statement.lang <<<"$BODY")" == en && "$(jq -r .statement.title <<<"$BODY")" == Echo && "$(dec .statement.html_b64)" == *">EN<"* ]]'
ck "sem statements nem statement_html_b64"                '[[ "$(jq -c "[has(\"statements\"), has(\"statement_html_b64\")]" <<<"$BODY")" == "[false,false]" ]]'
ck "titles: pt, en e o es VAZIO caindo no PT"             '[[ "$(jq -c .titles <<<"$BODY")" == "{\"pt\":\"Eco\",\"en\":\"Echo\",\"es\":\"Eco\"}" ]]'
ck "metadados de sempre (title PT, samples, TL, langs)"   '[[ "$(jq -c "[.title, (.samples|length), .time_limits.c, (.statement_langs|length), .success]" <<<"$BODY")" == "[\"Eco\",1,1,3,true]" ]]'
ET_EN="$(hdr ETag)"
call "id=col%23pa&lang=es"
ck "lang=es: o ES (título vazio = o PT)"                  '[[ "$(jq -r .statement.lang <<<"$BODY")" == es && "$(jq -r .statement.title <<<"$BODY")" == Eco && "$(dec .statement.html_b64)" == *">ES<"* ]]'
call "id=col%23pa&lang=pt"
ck "lang=pt: o PT"                                        '[[ "$(jq -r .statement.lang <<<"$BODY")" == pt && "$(dec .statement.html_b64)" == *">PT<"* ]]'
ET_PT="$(hdr ETag)"
call "id=col%23pb&lang=en"
ck "problema só em PT, lang=en: cai no PT"                '[[ "$(jq -r .statement.lang <<<"$BODY")" == pt && "$(dec .statement.html_b64)" == *">SO PT<"* && "$(jq -c .titles <<<"$BODY")" == "{\"pt\":\"Só\"}" ]]'
call "id=col%23pe&lang=en"
ck "tradução EN vazia: cai no PT e o EN some dos títulos" '[[ "$(jq -r .statement.lang <<<"$BODY")" == pt && "$(jq -c .titles <<<"$BODY")" == "{\"pt\":\"Vazio\"}" ]]'

echo "== part =="
call "id=col%23pa&lang=en&part=statement"
ck "part=statement: só id/statement/statement_langs/titles" '[[ "$(jq -c "keys" <<<"$BODY")" == "[\"id\",\"statement\",\"statement_langs\",\"success\",\"titles\"]" && "$(jq -r .statement.lang <<<"$BODY")" == en ]]'
ET_ST="$(hdr ETag)"
call "id=col%23pa&part=statement"
ck "part=statement sem lang = PT"                         '[[ "$(jq -r .statement.lang <<<"$BODY")" == pt ]]'
call "id=col%23pa&part=meta"
ck "part=meta: sem enunciado, com samples e titles"       '[[ "$(jq -c "[has(\"statement\"), has(\"statements\"), has(\"statement_html_b64\"), (.samples|length), (.titles|length)]" <<<"$BODY")" == "[false,false,false,1,3]" ]]'
ET_META="$(hdr ETag)"
ck "um ETag por forma"                                    '[[ "$(printf "%s\n" "$ET_FULL" "$ET_EN" "$ET_PT" "$ET_ST" "$ET_META" | sort -u | wc -l)" == 5 ]]'

echo "== entrada inválida e privado =="
call "id=col%23pa&lang=xx";          ck "lang=xx: 400 lang_invalid"   '[[ "$(code)" == 400 && "$(jq -r .error.code <<<"$BODY")" == lang_invalid ]]'
call "id=col%23pa&part=all";         ck "part=all: 400 part_invalid"  '[[ "$(code)" == 400 && "$(jq -r .error.code <<<"$BODY")" == part_invalid ]]'
call "id=col%23pa&lang=EN";          ck "lang em maiúscula: 400"      '[[ "$(code)" == 400 ]]'
for q in "" "&lang=en" "&lang=pt&part=statement" "&part=meta"; do
  call "id=col%23priv$q"; ck "privado$q: 404 sem o enunciado" '[[ "$(code)" == 404 && "$BODY" != *SEGREDO* && "$BODY" != *"U0VHUkVETw"* ]]'
done
call "id=col%23nada&lang=en";        ck "inexistente: 404"            '[[ "$(code)" == 404 ]]'

echo "== 304 =="
call "id=col%23pa&lang=en" "$ET_EN"
ck "If-None-Match forte: 304 sem corpo"                   '[[ "$(code)" == 304 && -z "$BODY" && "$(hdr ETag)" == "$ET_EN" ]]'
call "id=col%23pa&lang=en" "W/$ET_EN"
ck "o fraco (W/, do gzip do nginx): 304"                  '[[ "$(code)" == 304 ]]'
call "id=col%23pa&lang=en" "\"outro\", W/$ET_EN"
ck "numa lista: 304"                                      '[[ "$(code)" == 304 ]]'
call "id=col%23pa&lang=en" "$ET_PT"
ck "ETag de OUTRO idioma: 200"                            '[[ "$(code)" == 200 ]]'
call "id=col%23pa" "$ET_FULL"
ck "a forma de sempre também ganha 304"                   '[[ "$(code)" == 304 ]]'
# o json muda (republicação): o ETag velho não vale mais
sleep 1; jq -c '.title="Eco 2"' "$J/col#pa.json" > "$J/t" && mv "$J/t" "$J/col#pa.json"
call "id=col%23pa&lang=en" "$ET_EN"
ck "json republicado: o ETag velho dá 200"                '[[ "$(code)" == 200 && "$(jq -r .titles.pt <<<"$BODY")" == "Eco 2" ]]'
# PORTÃO ANTES DO 304: despublicado com MESMA data e MESMO tamanho (o ETag não muda) = 404, nunca 304
ET_NOW="$(hdr ETag)"; mt="$(stat -c %Y "$J/col#pa.json")"
jq -c '.public=false | .title="Eco"' "$J/col#pa.json" > "$J/t" && mv "$J/t" "$J/col#pa.json"; touch -d "@$mt" "$J/col#pa.json"
call "id=col%23pa&lang=en"; DBG="etag=$(hdr ETag) antes=$ET_NOW"
ck "(o ETag do despublicado é o mesmo — o teste vale)"    '[[ "$(code)" == 404 ]]'
call "id=col%23pa&lang=en" "$ET_NOW"
ck "despublicado com o ETag certo: 404, nunca 304"        '[[ "$(code)" == 404 ]]'
jq -c '.public=true | .title="Eco 2"' "$J/col#pa.json" > "$J/t" && mv "$J/t" "$J/col#pa.json"

echo "== log de atividade =="
: > "$FIX/treino/var/activity-$(date -u +%Y-%m).log"
call "id=col%23pb";                             ck "sem lang: problem-view id=…"            '[[ "$(views "id=col#pb")" == 1 ]]'
call "id=col%23pb&lang=en" "" tok1;             ck "lang=en: problem-view id=… lang=en"     '[[ "$(views "id=col#pb lang=en")" == 1 ]]'
ck "…com o login de quem abriu"                 '[[ "$(LOG | awk -F"\t" "\$4==\"id=col#pb lang=en\"{print \$2}")" == aluno ]]'
call "id=col%23pb&lang=en&part=statement";      ck "part=statement: NÃO registra"           '[[ "$(LOG | grep -c "part\|col#pb lang=en")" == 1 ]]'
call "id=col%23pb&part=meta";                   ck "part=meta: registra"                    '[[ "$(views "id=col#pb")" == 2 ]]'
call "id=col%23pb&lang=pt"; et="$(hdr ETag)"; call "id=col%23pb&lang=pt" "$et"
ck "304 também registra a visita"               '[[ "$(code)" == 304 && "$(views "id=col#pb lang=pt")" == 2 ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail > 0 ? 1 : 0 ))
