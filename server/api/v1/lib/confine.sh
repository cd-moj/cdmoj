# lib/confine.sh — programa que ABRE arquivo de usuário (pandoc, ImageMagick, LibreOffice, ghostscript, tar…) roda preso à pasta de trabalho
# dele, sem rede e sem o ambiente da requisição (28/12/2026). Sourced pelo common.sh; quem impõe é o mojtools/confine.py (Landlock + seccomp).
#   confine --rw "$pasta" -- soffice …       confine --ro "$pdf" -- pdfinfo "$pdf"       (as opções: cabeçalho do confine.py)
# Regra: rota ou lib nova que chame um desses passa por aqui — o smoke-confine.sh tem o inventário. Fica de fora só a folha que NÓS compomos
# (o `_pr_magick` da capa e do balão: nenhum arquivo de fora entra nela).
# No servidor o kernel TEM de prender (`must`): sem Landlock o comando falha, em vez de rodar solto. Dev em sistema sem Landlock:
# `export MOJ_CONFINE=off`.
: "${MOJ_CONFINE:=must}"; export MOJ_CONFINE
_CONFINE_LIB="${BASH_SOURCE[0]%/*}"; [[ "$_CONFINE_LIB" == /* ]] || _CONFINE_LIB="$(cd "$_CONFINE_LIB" && pwd)"
[[ -n "${MOJ_WORKROOT:-}" ]] || source "$_CONFINE_LIB/workroot.sh"      # lib usada sem o common.sh (teste, ferramenta)
CONFINE_REFODT="$_CONFINE_LIB/../../../etc/caderno-reference.odt"
# o que é nosso e o programa precisa ler: os filtros e scripts desta pasta e o documento de referência
[[ ":${MOJ_CONFINE_RO:-}:" == *":$_CONFINE_LIB:"* ]] || MOJ_CONFINE_RO="$_CONFINE_LIB:$CONFINE_REFODT${MOJ_CONFINE_RO:+:$MOJ_CONFINE_RO}"   # soma ao do ambiente
export MOJ_CONFINE_RO
confine(){
  [[ -n "${CONFINE+x}" ]] || source "${MOJTOOLS_DIR:-$MOJ_WORKROOT/mojtools}/confine.sh" || return 126
  "${CONFINE[@]}" "$@"
}

# file_mime <arquivo> -> "tipo/subtipo<TAB>codificação" (o `file` também abre o arquivo dos outros). "" se ele não respondeu.
file_mime(){
  local m; m="$(confine --ro "$1" -- file -b --mime "$1" 2>/dev/null)" || return 1
  [[ "$m" == */*';'*charset=* ]] || return 1
  printf '%s\t%s' "${m%%;*}" "${m##*charset=}"
}
# mime_is <arquivo> <tipo>… — 0 se o CONTEÚDO é um deles
mime_is(){
  local m t; m="$(file_mime "$1")" || return 1; m="${m%%$'\t'*}"; shift
  for t in "$@"; do [[ "$m" == "$t" ]] && return 0; done; return 1
}

# img_make <entrada> <formato> <saída> <opções do ImageMagick…> — converte a imagem numa pasta vazia e só então a põe no lugar.
# rc!=0 = não saiu imagem DESSE formato (o convert sem o delegate escreve outro, calado), e a saída não é tocada.
img_make(){
  local in="$1" fmt="$2" out="$3" w m rc=1; shift 3
  w="$(mktemp -d)" || return 1
  local im=magick; command -v magick >/dev/null 2>&1 || im=convert
  if confine --rw "$w" --ro "$in" -- "$im" "$in" "$@" "$fmt:$w/out" 2>/dev/null && [[ -s "$w/out" && ! -L "$w/out" ]]; then
    m="$(file_mime "$w/out")"; m="${m%%$'\t'*}"
    [[ "$m" == "image/${fmt,,}" || "$m-$fmt" == image/png-PNG32 ]] && mv -f "$w/out" "$out" && rc=0
  fi
  rm -rf "$w"; return "$rc"
}
