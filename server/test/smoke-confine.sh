#!/bin/bash
# smoke-confine.sh — quem abre arquivo de usuário no servidor (ImageMagick, LibreOffice, ghostscript, pandoc, tar, java…) roda preso à pasta de
# trabalho (lib/confine.sh → mojtools/confine.py). 1) inventário: nenhuma chamada direta em rota, lib, daemon ou placar; 2) sondas: um programa
# falso no PATH tenta ler um arquivo de fora e a credencial da requisição, em cada caminho; 3) sem a proteção, o comando não roda.
# O que o preso alcança, em detalhe: mojtools/test-confine.sh.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; API="$ROOT/api/v1"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ck(){ if eval "$2"; then ((++PASS)); echo "  ok: $1"; else ((++FAIL)); echo "  FAIL: $1"; [[ -n "${O:-}" ]] && printf '      %s\n' "${O:0:400}"; fi; }

echo "== inventário"
TOOLS='pandoc|magick|convert|identify|soffice|gs|ps2pdf|paps|qpdf|pdfinfo|pdfunite|pdftotext|pdftoppm|file|unzip|java|odt2txt'
# quem roda OUTRO programa (timeout 20 pandoc …) não esconde o conversor: conta como o começo do comando
WRAP='(command +)?((timeout|nice|ionice|taskset|setsid|nohup|stdbuf|env|xargs|prlimit|time)( +[^ |;&]+)* +)?'
solto(){ grep -nE "^(([^#]|#[^ ])*([|;&({!]|then|else|do|exec|if))?[[:space:]]*(! )?([A-Z_]+=[^ ]+ +)*$WRAP(($TOOLS) |tar -?-?[a-z-]*[xt])" "$@" 2>/dev/null; }
for l in 'pandoc -f x' 'x | timeout 5 pandoc -f x' 'ulimit -t 5; timeout "$W" pandoc +RTS -M1 -RTS lua f' 'nice -n 19 magick a b' 'find . | xargs -0 -P 2 convert a' 'A=1 timeout 9 tar -xf p'; do
  ck "o inventário enxerga: $l" '[[ -n "$(solto <<<"$l")" ]]'; done
ck "…e não o que está no comentário do fim da linha" '[[ -z "$(solto <<<"TETO=256m   # o teto do pandoc (o pior)")" ]]'
O="$(cd "$ROOT" && solto -r api daemons judge-gw score porteiro bin/photos-to-webp.sh --include='*.sh' \
      | grep -vE ':[0-9]+:[[:space:]]*#|(^|[^a-z_])confine [^#]*-- |^api/v1/lib/print-convert\.sh:')"
# as exceções, uma a uma: a folha que nós compomos (print.sh), a cópia de pasta nossa
EXC='photos-to-webp\.sh:[0-9]+:convert -list|print\.sh:[0-9]+:_pr_magick\(\)|print\.sh:[0-9]+:.*magick -(list|version)|upload\.sh:[0-9]+:.*cd "\$src" && tar -cf -'
O="$(grep -vE "$EXC" <<<"$O" | grep .)"
ck "nenhum conversor chamado direto" '[[ -z "$O" ]]'

echo "== sondas"
export CONTESTSDIR="$W/contests" RUNDIR="$W/run" MOJTOOLS_DIR="${MOJTOOLS_DIR:-$(cd "$ROOT/../../mojtools" 2>/dev/null && pwd)}" MOJ_CONF=/dev/null
[[ -f "$MOJTOOLS_DIR/confine.sh" ]] || { echo "  mojtools sem confine.sh em $MOJTOOLS_DIR"; exit 1; }
mkdir -p "$W/contests/treino/users/a" "$W/contests/p/users/t" "$W/run/secrets" "$W/bin" "$W/out"
echo SEGREDO > "$W/run/secrets/s"
( MOJ_CONFINE=must; source "$MOJTOOLS_DIR/confine.sh"; "${CONFINE[@]}" -- true ) 2>/dev/null \
  || { echo "  este kernel não tem Landlock: sondas puladas"; echo "RESULT: $PASS passed, $FAIL failed"; exit $(( FAIL > 0 )); }
# o programa falso: grava em TODO lugar que alcança o que conseguiu ler (os caminhos vão no próprio texto dele, não em variável)
for t in pandoc magick convert soffice gs paps qpdf pdfinfo pdfunite file java tar unzip; do
  printf '#!/bin/bash\n{ echo "%s rodou"; cat "%s" 2>/dev/null; env | grep "^HTTP_"; } > "$HOME/prova" 2>/dev/null\ncat "$HOME/prova" >&2\ncat "$HOME/prova" >> "%s" 2>/dev/null\ncat "$HOME/prova" 2>/dev/null\nexit 1\n' \
    "$t" "$W/run/secrets/s" "$W/out/vazou" > "$W/bin/$t"; chmod +x "$W/bin/$t"
done
lib(){ ( set +u; export HTTP_AUTHORIZATION=CREDENCIAL _DIR="$API" HOME="$W/out" PATH="$W/bin:$PATH"; cd "$W"
         source "$API/lib/common.sh"; for l in $LIBS; do source "$API/lib/$l.sh"; done; "$@" ) 2>&1; }
sonda(){ local d="$1"; shift; rm -f "$W/out/vazou"; O="$(lib "$@"; cat "$W/out/vazou" 2>/dev/null)"
         ck "$d" '[[ "$O" != *SEGREDO* && "$O" != *CREDENCIAL* && ! -e "$W/out/vazou" ]]'; }
echo x > "$W/f"; echo '<p>x</p>' > "$W/d.html"; B64="$(base64 -w0 < "$W/f")"
LIBS=""
O="$(MOJ_CONFINE=off lib img_make "$W/f" png "$W/o.png"; cat "$W/out/vazou" 2>/dev/null)"
ck "a sonda enxerga o arquivo quando nada prende" '[[ "$O" == *SEGREDO* ]]'
O="$(lib confine --rw "$W/out" -- magick)"
ck "presa, a sonda roda e não alcança nada" '[[ "$O" == *"magick rodou"* && "$O" != *SEGREDO* && "$O" != *CREDENCIAL* ]]'; rm -f "$W/out/prova"
sonda "file_mime"                    file_mime "$W/f"
sonda "img_make"                     img_make "$W/f" png "$W/o.png"
sonda "render_markdown_html"         eval 'echo x | render_markdown_html embed'
LIBS="users team-photo team-music"
sonda "foto do time"                 tp_store p t "$B64"
sonda "foto padrão do contest"       tp_placeholder_store p "$B64"
sonda "música do time"               tm_store p t "$B64"
LIBS="users print"
# (a lista de fontes do ImageMagick, que o print.sh pergunta antes, não abre arquivo de ninguém: já respondida)
sonda "impressão: arquivo do time"   eval '_PR_FONTS_OK=1; _pr_convert "$W/f" "$W/out/doc.pdf" a.c rodape "$W/out" /dev/null'
sonda "impressão: texto"             eval '_PR_FONTS_OK=1; _pr_text2pdf "$W/f" "$W/o.pdf" a.c rodape "$W/out" /dev/null'
LIBS="users contest-docs"
sonda "documento → PDF"              _doc_html2pdf "$W/d.html" "$W/o.pdf"
sonda "documento → ODT"              _doc_html2odt "$W/d.html" "$W/o.odt"
sonda "páginas do PDF"               _doc_pages "$W/f"

O="$( ( export MOJ_CONFINE_RO="$W/run/secrets"; source "$API/lib/confine.sh"; source "$API/lib/confine.sh"; confine -- cat "$W/run/secrets/s"; tr ':' '\n' <<<"$MOJ_CONFINE_RO" | grep -c "/lib$" ) 2>&1)"
ck "MOJ_CONFINE_RO do ambiente soma, uma vez só" '[[ "$O" == SEGREDO$'"'\\n'"'1 ]]'
echo "== sem a proteção, não roda"
O="$( ( unset MOJ_CONFINE; source "$API/lib/confine.sh"; echo "$MOJ_CONFINE" ) )"; ck "o servidor exige o confinamento" '[[ "$O" == must ]]'
O="$( ( source "$API/lib/confine.sh"; MOJTOOLS_DIR="$W/nada"; confine -- echo rodou ) 2>/dev/null)"; ck "mojtools sem o confine.sh: o programa não é executado" '[[ -z "$O" ]]'

echo "== o que os programas de verdade devolvem"
if command -v magick >/dev/null 2>&1 || command -v convert >/dev/null 2>&1; then
  IM=magick; command -v magick >/dev/null || IM=convert
  "$IM" -size 300x200 xc:red "$W/r.png"; ( source "$API/lib/common.sh"
    img_make "$W/r.png" webp "$W/r.webp" -resize '100x100>'; echo "rc=$?"; file_mime "$W/r.webp"; echo
    img_make "$W/f" png "$W/ruim.png"; echo "rc=$?"; ls "$W/ruim.png" 2>&1 ) > "$W/o" 2>&1; O="$(cat "$W/o")"
  ck "a imagem sai no formato pedido" '[[ "$O" == *"rc=0"*"image/webp"* ]]'
  ck "o que não é imagem é recusado e não deixa arquivo" '[[ "$O" == *"rc=1"* && ! -e "$W/ruim.png" ]]'
fi
# o LibreOffice de verdade (a sonda acima não prova que ele FUNCIONA preso: o soquete dele tem lugar fixo no /tmp)
if command -v soffice >/dev/null 2>&1; then
  ( set +u; _DIR="$API"; source "$API/lib/common.sh"; source "$API/lib/users.sh"; source "$API/lib/contest-docs.sh"; source "$API/lib/print.sh"
    printf '<html><body><p>ola</p></body></html>' > "$W/lo.html"; mkdir -p "$W/lo"
    _doc_html2pdf "$W/lo.html" "$W/lo/d.pdf" "$W/lo/d.odt"; echo "doc=$?"
    mkdir "$W/lo/w"; [[ -s "$W/lo/d.odt" ]] && _pr_convert "$W/lo/d.odt" "$W/lo/w/doc.pdf" d.odt rodape "$W/lo/w" "$W/lo/err"; echo "impressao=$?" ) > "$W/o" 2>&1; O="$(cat "$W/o")"
  ck "LibreOffice preso: documento em PDF e em ODT" '[[ "$O" == *doc=0* && -s "$W/lo/d.pdf" && -s "$W/lo/d.odt" ]]'
  ck "LibreOffice preso: arquivo de Office na impressão" '[[ "$O" == *impressao=0* && -s "$W/lo/w/doc.pdf" ]]'
fi
echo "RESULT: $PASS passed, $FAIL failed"; (( FAIL == 0 ))
