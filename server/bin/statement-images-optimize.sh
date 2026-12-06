#!/bin/bash
# statement-images-optimize.sh — reduz as imagens das CÓPIAS de enunciado que moram dentro dos contests
# (contests/<c>/enunciados/*.html) ao tamanho em que aparecem, com o MESMO otimizador do renderizador
# (mojtools/statement-images.py; 06/12/2026, IX CFP UnB: enunciados de até 3,1 MB por PNG de 1280 px exibido
# com 202 px). O reindex (reindex-all.sh) refaz os enunciados do BANCO; as cópias dos contests foram tiradas
# na criação e não passam por ele — é para elas que este script existe.
#
# Só contests que AINDA NÃO TERMINARAM (fim geral, prorrogações incluídas; sem fim = em aberto). Contest encerrado
# não muda: é registro do que o aluno viu. O treino não tem cópia (lê do banco).
#
# Uso: bash server/bin/statement-images-optimize.sh [--apply] [--only <regex-de-contest>]
#      Sem --apply é PRÉVIA: mede e lista, não grava nada. Com --apply grava por tmp+mv no próprio diretório
#      (troca atômica; quem lê vê o arquivo velho ou o novo, nunca a metade). Idempotente: rodar de novo não muda.
#      Rode como o usuário do servidor (dentro do container da API, onde estão o python3 e o ImageMagick).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_DIR="$HERE/../api/v1"
source "$_DIR/lib/common.sh"; source "$_DIR/lib/contest-gate.sh" 2>/dev/null
OPT="${MOJTOOLS_DIR:-}/statement-images.py"
APPLY=0; ONLY=""
while [[ $# -gt 0 ]]; do case "$1" in
  --apply) APPLY=1; shift;; --only) ONLY="${2:-}"; shift 2;;
  *) echo "opção desconhecida: $1" >&2; exit 2;; esac; done
[[ -f "$OPT" ]] || { echo "otimizador ausente: $OPT (MOJTOOLS_DIR)" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "sem python3" >&2; exit 1; }
set +o noglob
now="$EPOCHSECONDS"; tb=0; ta=0; nf=0; nc=0
echo ">> enunciados dos contests em aberto$( (( APPLY )) && echo ' — APLICANDO' || echo ' — prévia (nada é gravado; --apply grava)')"
for cdr in "$CONTESTSDIR"/*/; do
  c="${cdr%/}"; c="${c##*/}"
  [[ "$c" == treino || ! -f "$cdr/conf" || ! -d "$cdr/enunciados" ]] && continue
  [[ -n "$ONLY" && ! "$c" =~ $ONLY ]] && continue
  end="$(contest_end_all "$c" 2>/dev/null)"; [[ "$end" =~ ^[0-9]+$ ]] || end=0
  (( end > 0 && end <= now )) && continue
  cb=0; ca=0; cn=0
  for f in "$cdr"/enunciados/*.html; do
    [[ -f "$f" ]] || continue
    grep -q 'data:image/' "$f" 2>/dev/null || continue
    st="$(MOJ_STMT_IMG_CACHE="" python3 "$OPT" --check < "$f" 2>/dev/null)"
    sz="$(stat -c %s "$f")"
    # o ganho do arquivo = os bytes de imagem economizados × 4/3 (o base64)
    gain="$(jq -r '((.bytes - .bytes_after) * 4 / 3 | floor)' <<<"$st" 2>/dev/null)"; [[ "$gain" =~ ^[0-9]+$ ]] || gain=0
    (( gain > 0 )) || continue
    cn=$((cn+1)); cb=$((cb+sz)); ca=$((ca+sz-gain))
    printf '   %-40s %-44s %7d KB -> %7d KB\n' "$c" "$(basename "$f" | cut -c1-44)" $((sz/1024)) $(((sz-gain)/1024))
    if (( APPLY )); then
      t="$(mktemp "$cdr/enunciados/.img.XXXXXX")" || continue
      if MOJ_STMT_IMG_CACHE="" python3 "$OPT" < "$f" > "$t" 2>/dev/null && grep -q '</html>' "$t" && [[ -s "$t" ]] \
         && (( $(stat -c %s "$t") < sz )); then
        chmod --reference="$f" "$t" 2>/dev/null; mv -f "$t" "$f"
      else rm -f "$t"; echo "   ! $c/$(basename "$f"): não aplicado (saída inválida ou maior)" >&2; fi
    fi
  done
  (( cn )) || continue
  nc=$((nc+1)); nf=$((nf+cn)); tb=$((tb+cb)); ta=$((ta+ca))
  (( APPLY )) && audit_log_to "$c" statement-images "enunciados=$cn de=$((cb/1024))KB para=$((ca/1024))KB"
done
echo ">> $nc contest(s), $nf enunciado(s): $((tb/1024)) KB -> $((ta/1024)) KB$( (( APPLY )) && echo ' (aplicado)')"
