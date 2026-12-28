#!/bin/bash
# HTML de AUTOR (28/12/2026): quem pré-visualiza é quem pode escrever problema, e do texto só sai o que está na lista do mojtools (html-safe.lua) —
# no preview, na notícia, na folha/capa/caderno da prova e no que o servidor converte para ODT/PDF. E o pacote recebido só entra com link simbólico
# que fique dentro dele. As regras do filtro em si: mojtools/test-html-safe.sh.
set -u
HERE="$(dirname "$(readlink -f "$0")")"; ROOT="$(cd "$HERE/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
command -v pandoc >/dev/null 2>&1 || { echo "SKIP: sem pandoc"; exit 0; }
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT; T="$W/c/treino"
export CONTESTSDIR="$W/c" SESSIONDIR="$W/s" RUNDIR="$W/r" MOJ_PROBLEMS_DIR="$W/p" MOJ_JOBS_SYNC=1
: "${MOJTOOLS_DIR:=$(cd "$ROOT/../../mojtools" && pwd)}"; export MOJTOOLS_DIR
source "$HERE/fixture.sh"
mkdir -p "$T/var" "$W"/{s,r,fora}; printf 'CONTEST_ID=treino\n' > "$T/conf"; printf 'SEGREDO-FIXTURE\n' > "$W/fora/s.txt"; cp "$W/fora/s.txt" "$W/fora/s.png"; SB="$(base64 -w0 < "$W/fora/s.txt" | cut -c1-16)"
u(){ fx_user "$T" "$1" s "$1"; printf 'CONTEST=treino\nLOGIN=%q\nUSERFULLNAME=%q\nLOGINAT=%q\n' "$1" "$1" "$EPOCHSECONDS" > "$W/s/tok-$1"; }
u autora; u membro; u comum; u chefe.admin
printf '{"threshold":0,"allow":["autora"],"deny":[]}' > "$T/var/contest-perms.json"
printf '{"col":{"members":["autora","membro"],"admins":["autora"],"public_allowed":true,"title":"Col"},"comum":{"members":["comum"],"admins":["comum"],"public_allowed":false,"title":"comum"}}' > "$T/var/orgs.json"
P="$W/p/col/pa"; mkdir -p "$P/docs"; printf 'oi\n' > "$P/docs/enunciado.md"
PNG=iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==
base64 -d <<<"$PNG" > "$P/docs/fig.png"
call(){ OUT="$(PATH_INFO="$2" REQUEST_METHOD="$3" QUERY_STRING="${4:-}" HTTP_AUTHORIZATION="${1:+Bearer tok-$1}" bash "$ROUTER" <<<"${5:-}" 2>/dev/null)"
  ST="$(sed -n '1s/^Status: \([0-9]*\).*/\1/p' <<<"$OUT")"; BODY="$(awk 'f{print} /^\r?$/{f=1}' <<<"$OUT")"; CODE="$(jq -r '.error.code // ""' <<<"$BODY" 2>/dev/null)"; }
prev(){ call "$1" /problems/preview POST "" "$2"; H="$(jq -r '.html_b64 // ""' <<<"$BODY" | base64 -d 2>/dev/null)"; }
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: $ST $CODE ${H:0:200}"; ((fail++)); fi; }

echo "== quem pré-visualiza =="
prev comum '{"enunciado_md":"x"}';                       ck "conta sem permissão de criar: 403" '[[ $ST == 403 && $CODE == create_forbidden && -z "$H" ]]'
prev comum '{"enunciado_md":"x","id":"comum#nao-existe"}'; ck "…também com id da própria org que não existe" '[[ $ST == 403 ]]'
prev comum '{"enunciado_md":"x","id":"col#pa"}';          a="$ST$CODE"; prev comum '{"enunciado_md":"x","id":"col#zz"}'
ck "problema alheio e problema que não existe: o mesmo 404" '[[ $a == 404not_found && "$ST$CODE" == "$a" ]]'
prev comum '{"enunciado_md":"x","id":"semcerquilha"}';     ck "id sem org#problema: 400" '[[ $ST == 400 ]]'
prev membro '{"enunciado_md":"![](fig.png)","id":"col#pa"}'; ck "quem edita o problema, mesmo sem poder criar: 200, com a figura do pacote" '[[ $ST == 200 ]] && grep -q "$PNG" <<<"$H"'
prev membro '{"enunciado_md":"x","id":"col#novo"}';        ck "…mas problema que ainda não existe é de quem pode criar" '[[ $ST == 403 ]]'
prev autora '{"enunciado_md":"x"}';                       ck "quem pode criar: 200 sem id" '[[ $ST == 200 && -n "$H" ]]'
prev autora '{"kind":"editorial","markdown":"# I"}';      ck "a resolução segue a mesma regra" '[[ $ST == 200 ]]'; prev comum '{"kind":"editorial","markdown":"# I"}'; ck "…nos dois sentidos" '[[ $ST == 403 ]]'

echo "== o que a prévia devolve =="
for f in md org tex; do
  case "$f" in md) t="![]($W/fora/s.png) <img src=\"$W/fora/s.png\"> [x]{src=\"$W/fora/s.txt\"} <script>1</script> [b]{onclick=\"x\"}";; org) t="#+include: \"$W/fora/s.txt\"";; tex) t="\\input{$W/fora/s.txt}";; esac
  prev autora "$(jq -cn --arg t "$t" --arg f "$f" '{enunciado_md:$t, enunciado_format:$f, examples:[{input:"1",output:"1",explanation:$t}]}')"
  ck "$f: 200, sem arquivo do servidor, script nem evento (texto e explicação)" '[[ $ST == 200 ]] && ! grep -qE "SEGREDO|$SB|<script|<[^>]*onclick" <<<"$H"'
done

echo "== notícia =="
call chefe.admin /treino/admin/news/preview POST "" "$(jq -cn --arg p "$W" '{body:"![](/img/a.png) [l](javascript:x) `<script>1</script>`{=html} [b]{onclick=\"x\"} **ok** ![](\($p)/fora/s.png)"}')"; H="$(jq -r '.html_b64 // ""' <<<"$BODY" | base64 -d)"
ck "sai pela lista; a figura do site fica como endereço" '[[ $ST == 200 ]] && grep -q "<strong>ok</strong>" <<<"$H" && grep -q "src=\"/img/a.png\"" <<<"$H" && ! grep -qE "<script|onclick|javascript|$SB" <<<"$H"'

echo "== documentos da prova =="
docs(){ ( export _DIR="$ROOT/api/v1"; _LIBDIR="$_DIR/lib"; set +u; source "$_LIBDIR/common.sh"; source "$_LIBDIR/contest-docs.sh"; "$@" ) 2>/dev/null; }
H="$(printf '![]('"$W"'/fora/s.png) **ok** `<b>x</b>`{=html} ![](data:image/png;base64,%s)\n' "$PNG" | docs render_markdown_html embed)"; ST=; CODE=
ck "embed: só figura embutida" 'grep -q "<strong>ok" <<<"$H" && grep -q "$PNG" <<<"$H" && ! grep -qE "$SB|src=\"[^d]" <<<"$H"'
H="$(docs render_markdown_html embed "$P/docs" <<<'![](fig.png)')"; ck "…e a do pacote, na resolução" 'grep -q "$PNG" <<<"$H"'
printf '<!DOCTYPE html><html><head><style>b{color:red;background:url(file://%s/fora/s.png)}</style></head><body><p>texto <img src="%s/fora/s.png"/> <img src="data:image/png;base64,%s"/><iframe src="file://%s/fora/s.txt"></iframe></p></body></html>' "$W" "$W" "$PNG" "$W" > "$W/d.html"
docs _doc_html2odt "$W/d.html" "$W/d.odt"
H="$(python3 -I - "$W/d.odt" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); n = z.namelist()
print('segredo', any(b'SEGREDO' in z.read(x) for x in n), 'texto', b'texto' in z.read('content.xml'), 'figuras', sum(x.startswith('Pictures/') and x.endswith('.png') for x in n))
PY
)"
ck "HTML para ODT: a figura embutida entra, arquivo do servidor não" '[[ "$H" == "segredo False texto True figuras 1" ]]'
H="$(docs _doc_for_soffice < "$W/d.html")"
ck "HTML para o LibreOffice: nada aponta para fora" 'grep -q "texto" <<<"$H" && grep -q "color:red" <<<"$H" && grep -q "data:image/png" <<<"$H" && ! grep -q "$W" <<<"$H" && ! grep -q "<iframe" <<<"$H"'

echo "== link simbólico no pacote recebido =="
mk(){ rm -rf "$W/x"; mkdir -p "$W/x/pk"/{docs,tests/input,tests/output,sols/good,scripts/c}; printf 'oi\n' > "$W/x/pk/docs/enunciado.md"; echo 1 > "$W/x/pk/tests/input/sample1"; echo 1 > "$W/x/pk/tests/output/sample1"; echo '#!/bin/bash' > "$W/x/pk/scripts/c/run.sh"; ln -s c "$W/x/pk/scripts/cpp"; }
up(){ tar -C "$W/x" -czf "$W/t.tgz" "${2:-pk}"; call autora /problems/upload POST "" "$(jq -cn --arg i "$1" --rawfile t <(base64 -w0 "$W/t.tgz") '{id:$i, tar_b64:$t}')"; H="$BODY"; }
mk; up autora#bom; ck "scripts/cpp -> c entra como link" '[[ $ST == 200 && "$(readlink "$W/p/autora/bom/scripts/cpp")" == c ]]'
n=0; for x in docs/enunciado.md tests/input/sample1 tests/output/sample1 scripts/fora author; do mk; ln -sfn "$W/fora/s.txt" "$W/x/pk/$x"; up "autora#ruim"; [[ $ST == 400 && $CODE == link_unsafe && ! -d "$W/p/autora/ruim" ]] && ((n++)); done
ck "para fora, em qualquer pasta: 400 e nada é gravado" '[[ $n == 5 ]]'
mk; mkdir "$W/x/../vizinho" 2>/dev/null; ln -s ../../vizinho "$W/x/pk/docs/v"; up autora#ruim; ck "relativo que sai do pacote: 400" '[[ $ST == 400 && $CODE == link_unsafe ]]'
rm -rf "$W/x"; mkdir "$W/x"; ln -s "$W/fora" "$W/x/pk"; up autora#ruim; ck "a própria pasta do pacote como link: 400" '[[ $ST == 400 && $CODE == link_unsafe ]]'
rm -rf "$W/x"; mkdir -p "$W/x/k"/{statement,data/sample}; printf 'name: K\n' > "$W/x/k/problem.yaml"; ln -s "$W/fora/s.txt" "$W/x/k/statement/problem.pt.md"; tar -C "$W/x" -czf "$W/t.tgz" k
call autora /problems/import POST "" "$(jq -cn --rawfile t <(base64 -w0 "$W/t.tgz") '{repo:"autora", prob:"kat", tar_b64:$t}')"; H="$BODY"
ck "importação de pacote ICPC: a mesma regra" '[[ $ST == 422 && ! -d "$W/p/autora/kat" ]] && grep -q "link simb" <<<"$BODY"'
echo "RESULT: pass=$pass fail=$fail"; ((fail == 0))
