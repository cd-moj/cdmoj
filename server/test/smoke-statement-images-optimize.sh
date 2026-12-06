#!/bin/bash
# smoke-statement-images-optimize.sh — bin/statement-images-optimize.sh (06/12/2026): as CÓPIAS de enunciado dentro dos
# contests ganham a mesma redução de imagens do renderizador (mojtools/statement-images.py). Afirma:
#   • prévia (sem --apply): lista os contests em aberto (e o sem fim), NÃO grava nada;
#   • --apply: o enunciado do contest em aberto encolhe, segue HTML fechado, com o mesmo número de imagens; trilha no
#     admin-audit; o contest ENCERRADO e o treino ficam intocados;
#   • idempotente: rodar de novo não muda nada; --only filtra.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"
: "${MOJTOOLS_DIR:=$(cd "$ROOT/../../mojtools" 2>/dev/null && pwd)}"; export MOJTOOLS_DIR
command -v pandoc >/dev/null 2>&1 || { echo "statement-images-optimize: sem pandoc — pulando"; exit 0; }
CV="$(command -v magick || command -v convert)"; [[ -n "$CV" ]] || { echo "statement-images-optimize: sem ImageMagick — pulando"; exit 0; }
[[ -f "$MOJTOOLS_DIR/statement-images.py" ]] || { echo "FAIL: mojtools sem statement-images.py ($MOJTOOLS_DIR)"; exit 1; }
FIX="$(mktemp -d)"; trap 'rm -rf "$FIX"' EXIT
export CONTESTSDIR="$FIX/c" RUNDIR="$FIX/run"
mkdir -p "$RUNDIR" "$FIX/pkg/docs"
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${DBG:-}"; ((fail++)); fi; }
# um enunciado como o da IX CFP: PNG de 1280 px exibido com 202 px, embutido no tamanho original
"$CV" -size 1280x1067 gradient:'#f4f8ff-#dde8ff' -fill '#1b4f9c' -draw 'circle 300,300 300,120' "$FIX/pkg/docs/d.png" 2>/dev/null
printf 'Texto.\n\n<img src="d.png" width="202px">\n\n## Entrada\nx\n\n## Saída\ny\n' > "$FIX/pkg/docs/enunciado.md"
MOJ_STMT_IMG=0 bash "$MOJTOOLS_DIR/render-statement.sh" "$FIX/pkg/docs/enunciado.md" md "" "T" pt > "$FIX/orig.html"
NOW="$(date +%s)"
mkc(){ # mkc <id> <fim|vazio>
  mkdir -p "$CONTESTSDIR/$1/enunciados"
  { printf 'CONTEST_ID=%s\nCONTEST_START=%s\n' "$1" "$((NOW-86400))"; [[ -n "$2" ]] && printf 'CONTEST_END=%s\n' "$2"; } > "$CONTESTSDIR/$1/conf"
  cp "$FIX/orig.html" "$CONTESTSDIR/$1/enunciados/org#p.html"; }
mkc aberto "$((NOW+86400))"; mkc fechado "$((NOW-3600))"; mkc semfim ""; mkc treino ""
sum(){ md5sum "$CONTESTSDIR"/*/enunciados/*.html | awk '{print $1}' | tr '\n' ' '; }
nimg(){ grep -o 'data:image/' "$1" | wc -l; }
S0="$(sum)"

echo "== prévia =="
OUT="$(bash "$ROOT/bin/statement-images-optimize.sh" 2>&1)"; DBG="$OUT"
ck "lista o contest em aberto e o sem fim; não o encerrado nem o treino" '[[ "$OUT" == *aberto* && "$OUT" == *semfim* && "$OUT" != *" fechado "* && "$OUT" != *"   treino"* ]]'
ck "…e não grava nada" '[[ "$(sum)" == "$S0" ]]'

echo "== --apply =="
OUT="$(bash "$ROOT/bin/statement-images-optimize.sh" --apply 2>&1)"; DBG="$OUT"
A="$CONTESTSDIR/aberto/enunciados/org#p.html"
ck "o enunciado do contest em aberto encolheu (menos da metade)" '(( $(stat -c %s "$A") * 2 < $(stat -c %s "$FIX/orig.html") ))'
ck "…segue HTML fechado, com a mesma imagem" 'grep -q "</html>" "$A" && [[ $(nimg "$A") == $(nimg "$FIX/orig.html") ]]'
ck "o encerrado e o treino ficaram intocados" 'cmp -s "$CONTESTSDIR/fechado/enunciados/org#p.html" "$FIX/orig.html" && cmp -s "$CONTESTSDIR/treino/enunciados/org#p.html" "$FIX/orig.html"'
ck "trilha no admin-audit do contest" 'grep -q "statement-images.*enunciados=1" "$CONTESTSDIR/aberto/var/admin-audit.log"'
ck "nenhum temporário largado" '[[ -z "$(find "$CONTESTSDIR" -name ".img.*")" ]]'
S1="$(sum)"
OUT="$(bash "$ROOT/bin/statement-images-optimize.sh" --apply 2>&1)"; DBG="$OUT"
ck "idempotente: de novo, nada muda" '[[ "$(sum)" == "$S1" && "$OUT" == *"0 enunciado(s)"* ]]'
OUT="$(bash "$ROOT/bin/statement-images-optimize.sh" --only '^fechado$' 2>&1)"; DBG="$OUT"
ck "--only no encerrado: nada a fazer" '[[ "$OUT" == *"0 contest(s)"* ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail > 0 ? 1 : 0 ))
