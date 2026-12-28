#!/bin/bash
# lib/workroot.sh: os caminhos padrão saem da POSIÇÃO do checkout, nunca de um caminho de máquina no código.
# Copia o server/ para outro lugar e confere que tudo passa a apontar para lá, sem variável nenhuma no ambiente.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"   # .../server
W="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ck(){ if [[ "$2" == "$3" ]]; then echo "  ok: $1"; ((pass++)); else printf '  FAIL: %s\n     esperado: %s\n     obtido:   %s\n' "$1" "$3" "$2"; ((fail++)); fi; }
mkdir -p "$W/cdmoj" "$W/contests" "$W/run" "$W/moj-problems" "$W/mojtools"
( cd "$ROOT/.." && tar -c --exclude='server/test' --exclude='server/bin/fcgiwrap' server mojinho-bot/palavras-para-senha ) | tar -x -C "$W/cdmoj"
S="$W/cdmoj/server"; L="$S/api/v1/lib"
mkdir -p "$S/var/news"   # a imagem sai sem var/ (dado de runtime): sem o diretório, o readlink -f abaixo devolve vazio
# ambiente LIMPO: nada do shell de quem roda a suíte pode responder no lugar do padrão
limpo(){ env -i PATH="$PATH" HOME="$W" "$@"; }
V='for v in CONTESTSDIR RUNDIR MOJ_PROBLEMS_DIR MOJTOOLS_DIR SESSIONDIR SPOOLDIR; do printf "%s " "${!v:-VAZIO}"; done; readlink -f "$NEWSDIR"'
QUER="$W/contests $W/run $W/moj-problems $W/mojtools $W/run/sessions $W/run/spool/submissions $S/var/news"

echo "== a raiz pela posição =="
ck "lib por caminho absoluto"        "$(limpo bash -c 'source "$1/workroot.sh"; echo "$MOJ_WORKROOT"' _ "$L")" "$W"
ck "lib por caminho com .."          "$(limpo bash -c 'source "$1/../api/v1/lib/workroot.sh"; echo "$MOJ_WORKROOT"' _ "$S/score")" "$W"
ck "lib por caminho relativo"        "$(cd "$L" && limpo bash -c 'source ./workroot.sh; echo "$MOJ_WORKROOT"')" "$W"
ck "o ambiente vence"                "$(limpo MOJ_WORKROOT=/outra bash -c 'source "$1/workroot.sh"; echo "$MOJ_WORKROOT"' _ "$L")" "/outra"

echo "== os padrões =="
ck "common.sh (API)"                 "$(limpo bash -c 'source "$1/common.sh"; '"$V" _ "$L")" "$QUER"
ck "common.conf sozinho (daemons)"   "$(limpo bash -c 'source "$1/etc/common.conf"; '"$V" _ "$S")" "$QUER"
ck "common.sh sem o common.conf"     "$(limpo MOJ_CONF=/nao/existe bash -c 'source "$1/common.sh"; echo "$CONTESTSDIR $SPOOLDIR $(readlink -f "$NEWSDIR")"' _ "$L")" \
                                     "$W/contests $W/run/spool/submissions $S/var/news"
ck "variável do ambiente vence"      "$(limpo RUNDIR=/r CONTESTSDIR=/c bash -c 'source "$1/common.sh"; echo "$CONTESTSDIR $SESSIONDIR"' _ "$L")" "/c /r/sessions"

echo "== a API responde de lá, sem variável nenhuma =="
ck "GET /index/status"               "$(limpo PATH_INFO=/index/status REQUEST_METHOD=GET bash "$S/api/v1/router.sh" </dev/null 2>/dev/null | head -1 | tr -d '\r')" "Status: 200 OK"

echo "== a regra, no código =="
eu="/home/""ribas"
ck "nenhum caminho da máquina de quem programa" "$(cd "$ROOT/.." && grep -rnI "$eu" server mojinho-bot deploy docs README.md --include='*' --exclude='bot.conf' --exclude='token' --exclude-dir=html | head -5)" ""
sem=""
while IFS= read -r f; do
  case "$f" in "$ROOT"/api/v1/handlers/*|*/lib/workroot.sh|"$ROOT"/test/*|"$ROOT"/bin/install-*) continue;; esac
  g="$(grep -nE 'workroot\.sh"' "$f" | head -1 | cut -d: -f1)"
  u="$(grep -nE '^[^#]*\$\{?MOJ_WORKROOT/' "$f" | head -1 | cut -d: -f1)"
  [[ -n "$u" ]] || continue
  [[ -n "$g" ]] && (( g < u )) || sem+=" ${f#"$ROOT"/}"
done < <(grep -rlE '\$\{?MOJ_WORKROOT' "$ROOT" --include='*.sh' --include='*.conf')
ck "quem usa \$MOJ_WORKROOT carrega a lib antes" "$sem" ""

echo; echo "RESULT: $pass ok, $fail fail"; (( fail == 0 ))
