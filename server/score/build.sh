#!/usr/bin/env bash
#
# build.sh <contest> [--prestart]
#
# Dispatcher for the MOJ multi-mode scoreboard generators.
#
#   "add a scoreboard mode = add one updatescore-<mode>.sh"
#
# Reads the contest conf, decides the scoreboard MODE from CONTEST_TYPE,
# calls the matching updatescore-<mode>.sh <contest> (which prints ONE TXT
# whose first line is the bare mode), and installs the result atomically as
#
#   contests/<contest>/var/placar.txt
#
# Prints the path of the generated board.
#
# Env:
#   CONTESTSDIR   base dir of contests (default: $MOJ_WORKROOT/contests)
#   CONTEST_TYPE  may be exported to override the conf value (used for testing)
#
set -u
source "$(dirname "${BASH_SOURCE[0]}")/../api/v1/lib/jq-safe.sh"   # o embrulho do jq (lib/jq-safe.sh)

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- base dir of contests (env override allowed) --------------------------
[[ -n "${MOJ_WORKROOT:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../api/v1/lib/workroot.sh"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"
export CONTESTSDIR

die() { echo "build.sh: $*" >&2; exit 1; }

CONTEST="${1:-}"
[[ -n "$CONTEST" ]] || die "usage: build.sh <contest> [--prestart]"
# --prestart: gera SÓ var/placar-prestart.txt — o quadro PRÉ-INÍCIO (vitrine de times, ZERO
# colunas de problema; a regra é que o placar nunca revela a quantidade de problemas antes de
# a competição começar). Servido por /contest/score quando contest_phase == before.
PRESTART=0
[[ "${2:-}" == --prestart ]] && PRESTART=1

# --- validate contest id (no path traversal before sourcing conf) ---------
case "$CONTEST" in
  *[!A-Za-z0-9._-]* | "" | .* ) die "invalid contest id: '$CONTEST'" ;;
esac

CONTESTDIR="$CONTESTSDIR/$CONTEST"
CONF="$CONTESTDIR/conf"
[[ -f "$CONF" ]] || die "no conf for contest '$CONTEST' ($CONF)"

# --- read CONTEST_TYPE ----------------------------------------------------
# An exported CONTEST_TYPE (e.g. from the environment, for testing) wins over
# the conf; otherwise read it straight from the conf without sourcing the
# whole file (the conf also runs arbitrary array assignments).
if [[ -n "${CONTEST_TYPE:-}" ]]; then
  RAW_TYPE="$CONTEST_TYPE"
else
  RAW_TYPE="$(sed -n 's/^[[:space:]]*CONTEST_TYPE=//p; s/^[[:space:]]*SCORE_MODE=//p' "$CONF" | tail -1)"
fi
# strip surrounding quotes / whitespace, lowercase
RAW_TYPE="${RAW_TYPE%\"}"; RAW_TYPE="${RAW_TYPE#\"}"
RAW_TYPE="${RAW_TYPE%\'}"; RAW_TYPE="${RAW_TYPE#\'}"
RAW_TYPE="$(printf '%s' "$RAW_TYPE" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"

# --- map CONTEST_TYPE -> scoreboard MODE ----------------------------------
# Adding a mode = add an updatescore-<mode>.sh and (optionally) a case here.
case "$RAW_TYPE" in
  icpc)                         MODE=icpc ;;
  obi)                          MODE=obi ;;
  heuristic|flia)               MODE=heuristic ;;
  treino|lista-publica|lista-privada|lista|"") MODE=treino ;;
  outro|custom)                 MODE=outro ;;
  *)
    # treino is what an unrecognised value falls back to only when the field
    # is missing; per the plan a *missing* type means a classic ICPC contest.
    if [[ -z "$RAW_TYPE" ]]; then MODE=icpc; else MODE=icpc; fi
    ;;
esac
# NOTE: per the plan, a *missing* CONTEST_TYPE means a legacy ICPC contest.
[[ -z "$RAW_TYPE" ]] && MODE=icpc

GEN="$HERE/updatescore-$MODE.sh"
[[ -f "$GEN" ]] || die "no generator for mode '$MODE' ($GEN)"

# --- generate the board(s) ------------------------------------------------
# placar.txt = público (com freeze). placar-full.txt = COMPLETO (sem freeze), servido
# aos privilegiados (.admin/.judge + allowlist do conf) — só gerado quando há FREEZE_TIME.
OUT="$CONTESTDIR/var/placar.txt"
FULL="$CONTESTDIR/var/placar-full.txt"
mkdir -p "$CONTESTDIR/var" || die "cannot create var dir"

# FREEZE_TIME do conf (sem sourcear arrays): se >0, também geramos o placar completo.
FREEZE_RAW="$(sed -n 's/^[[:space:]]*FREEZE_TIME=//p' "$CONF" | tail -1)"
FREEZE_RAW="$(printf '%s' "$FREEZE_RAW" | tr -cd '0-9')"

# --- metrics freshness ------------------------------------------------------
# Os geradores leem users/*/metrics.json (mantidos incrementais pelo daemon). Se o que as
# métricas usam do CONF mudou depois do último recompute em massa (FREEZE_TIME — a visão
# frozen vive DENTRO do metrics — ou PENALTY_VERDICTS), recomputa todo mundo uma vez e
# carimba var/.metrics-stamp com a ASSINATURA desses dois (metrics_conf_sig). Até 15/10/2026
# qualquer edição do conf (nome, horário de login, linguagens…) refazia o contest inteiro; agora
# conf mais novo com a MESMA assinatura só anda o carimbo. Quem muda freeze/penalidade pela API
# ainda apaga o carimbo (settings, rodadas, score_kick_rebuild) — o rm continua forçando.
# Também cobre o 1º build de um contest importado/backfill (stamp ausente).
#
# ⚠ E cobre o DEPLOY que muda o FORMATO do metrics: a `lib/users.sh` entra como entrada, do mesmo
# jeito que o `${BASH_SOURCE[0]}` entra na validade do cache de impressão. Sem isso, um campo novo
# só apareceria quando cada usuário recebesse um veredicto — e o consumidor, que não sabe
# distinguir "não há" de "ainda não calculado", degrada por segurança. Foi o caso do
# `pending_min_epoch` (25/08/2026): sem ele o placar segura a estrela de first-to-solve, e o
# deploy apagaria a estrela de todo mundo até o próximo veredicto de cada time.
source "$HERE/../api/v1/lib/users.sh"
STAMP="$CONTESTDIR/var/.metrics-stamp"
_ULIB="$HERE/../api/v1/lib/users.sh"
# (pré-início não lê métricas — 0 colunas de problema; pula o recompute em massa)
if (( ! PRESTART )); then
  _SIG="$(metrics_conf_sig "$CONTEST")"; _OSIG=""
  [[ -f "$STAMP" ]] && read -r _OSIG < "$STAMP" 2>/dev/null
  if [[ ! -f "$STAMP" || "$_ULIB" -nt "$STAMP" ]] || { [[ "$CONF" -nt "$STAMP" ]] && [[ "$_OSIG" != "$_SIG" ]]; }; then
    # ⚠ quem tem METRICS é quem tem HISTORY neste contest, NÃO quem tem account.json local: em
    # contest com `USERS_FROM` o participante compartilhado tem dir local SEM account.json (de
    # propósito), então o `list_users` devolvia 12 de 79 no ensaio-times-2026 e o recompute em
    # massa passava longe justamente de quem compete. Era bug silencioso e antigo — editar o
    # FREEZE_TIME não refazia a visão congelada desses times —, que só apareceu quando o
    # `pending_min_epoch` novo ficou ausente para eles. Mesma enumeração do `sc_cells` (o
    # metrics_recompute_all varre users/*/history). UM jq p/ o contest todo (ver lib/users.sh).
    metrics_recompute_all "$CONTEST"
    printf '%s\n' "$_SIG" > "$STAMP"
  elif [[ "$CONF" -nt "$STAMP" ]]; then
    touch "$STAMP"     # o conf mudou, mas não no que as métricas usam: nada a recomputar
  fi
fi

# memo do sc_users POR CHAVE DE VISÃO, compartilhado entre as gerações deste build (frozen+full
# × N visões re-rodavam a varredura de account.json — 0,5 s cada com 2.355 contas). O dir morre
# com o build; a chave inclui MOJ_COHORTS (a lista É diferente por coorte — ver score-common.sh).
SC_MEMO_DIR="$(mktemp -d)" || die "cannot create sc memo dir"
trap 'rm -rf "$SC_MEMO_DIR"' EXIT

# gen_one <outfile> <nofreeze:0|1> — roda o gerador (MOJ_NOFREEZE controla a visão
# frozen×completa dos metrics), instalando atômico com checagem do modo.
gen_one() {
  local out="$1" nofreeze="$2" tmp first
  tmp="$(mktemp "$out.XXXXXX")" || die "cannot create temp file next to $out"
  if ! MOJ_NOFREEZE="$nofreeze" MOJ_COHORTS="${VIEW_COHORTS:-}" MOJ_UNRANKED="${VIEW_UNRANKED:-}" \
       MOJ_GUEST_NUMBERING="$(sed -n 's/^[[:space:]]*GUEST_NUMBERING=//p' "$CONF" | tail -1 | tr -cd '0-9')" \
       MOJ_PRESTART="${MOJ_PRESTART:-}" MOJ_SC_USERS_DIR="$SC_MEMO_DIR" \
       bash "$GEN" "$CONTEST" > "$tmp"; then rm -f "$tmp"; die "generator failed: $GEN $CONTEST"; fi
  first="$(head -1 "$tmp")"
  # a linha 1 pode trazer flags depois do modo (ex.: `icpc s` = células em segundos, R6)
  [[ "$first" == "$MODE" || "$first" == "$MODE "* ]] || { rm -f "$tmp"; die "generator '$GEN' line 1 was '$first', expected '$MODE'"; }
  mv "$tmp" "$out" || { rm -f "$tmp"; die "cannot install board to $out"; }
  # VERSÃO COMPRIMIDA ao lado. O placar de 2000 times tem ~175 KB e é o corpo mais servido do
  # dia; sem isto o nginx recomprime o MESMO conteúdo a cada requisição (medido: 7% da vazão
  # da rota). Gravada DEPOIS do .txt e por tmp+mv — se falhar, o pior caso é o nginx comprimir
  # como antes, nunca servir um .gz de conteúdo diferente do .txt. O handler só a usa quando
  # ela não é mais VELHA que o .txt.
  gzip -6 -c < "$out" > "$out.gz.tmp.$$" 2>/dev/null && mv -f "$out.gz.tmp.$$" "$out.gz" 2>/dev/null \
    || rm -f "$out.gz.tmp.$$" "$out.gz" 2>/dev/null
  return 0
}

# gen_pair <out-frozen> <out-full> — o par de sempre (com freeze gera os dois; sem freeze,
# completo == público e o `-full` é removido).
gen_pair() {
  local out="$1" full="$2"
  if [[ -n "$FREEZE_RAW" ]] && (( FREEZE_RAW > 0 )); then
    gen_one "$full" 1     # completo (sem freeze) — gera primeiro
    gen_one "$out"  0     # público (com freeze)
  else
    rm -f "$full" "$full.gz" 2>/dev/null
    gen_one "$out" 0
  fi
}

# PLACAR ANÔNIMO (SCORE_ANON=1; 03/10/2026, decisão do Ribas: cortar na API). Quem não é da organização recebe SÓ
# o agregado — nenhum login, nome nem linha de time: var/placar-anon.json (do placar PÚBLICO congelado) e, antes do
# início, var/placar-prestart-anon.json (só quantos). Mesmo parser do sc_board_rows: problemas = colunas entre
# "univ full" e "Total"; ICPC resolvido = `N/T` (o `N/-?` do freeze NÃO é resolvido); OBI = nota > 0. Os quartis
# saem prontos (uma lista de notas por time, ordenada, ainda seria nota individual numa turma de 8).
ANON=0; [[ "$(sed -n 's/^[[:space:]]*SCORE_ANON=//p' "$CONF" | tail -1 | tr -cd '0-9')" == 1 ]] && ANON=1
gen_anon() { # <placar.txt> <out.json> <frozen 0|1>
  local in="$1" out="$2" fz="${3:-0}" tmp
  [[ -f "$in" ]] || return 0
  tmp="$(mktemp "$out.XXXXXX")" || return 0
  awk -F: -v FZ="$fz" '
    function trim(s){ gsub(/^[ \t]+|[ \t]+$/,"",s); return s }
    NR==1{ split($0, M, " "); mode=M[1]; next }
    NR==2{ n=split($0,H,":"); s=1
      while (s<=n) { h=trim(tolower(H[s])); if (h=="desc"||h=="asc") s++; else break }
      for(i=s;i<=n;i++){ h=trim(tolower(H[i]))
        if(h=="univ full")iuf=i-s+1; else if(h=="total")itot=i-s+1; else if(h=="guest")ig=i-s+1 }
      off=s-1; pf=(iuf?iuf+1:0); pl=(itot?itot-1:0)
      for(i=pf;pl>=pf && i<=pl;i++){ np++; P[np]=trim(H[i+off]) }
      next }
    NF==0{ next }
    { g=(ig ? trim($(ig)) : ""); if (g!="" && g!="0" && tolower(g)!="false" && tolower(g)!="no") { guests++; next }
      teams++; k=0
      for(j=1;j<=np;j++){ c=trim($(pf+j-1))
        ok=(mode=="obi") ? (c!="" && c+0>0) : (c ~ /^[0-9]+\/[0-9]+\/?\*?$/)
        if (ok) { k++; PC[j]++ } }
      S[teams]=k }
    END{
      printf "M\t%s\t%d\t%d\t%s\n", mode, teams+0, guests+0, FZ
      for(j=1;j<=np;j++) printf "P\t%s\t%d\n", P[j], PC[j]+0
      for(t=1;t<=teams;t++) printf "S\t%d\n", S[t] }' "$in" 2>/dev/null \
  | jq -Rn '[inputs | split("\t")] as $L
      | ($L | map(select(.[0]=="M")) | first) as $m
      | ([$L[] | select(.[0]=="S") | .[1] | tonumber] | sort | reverse) as $s
      | ($s | length) as $n
      | def at($q): if $n == 0 then 0 else $s[[($n - 1), (($q * $n) | floor)] | min] end;
      { anon: true, mode: ($m[1] // ""), n: $n, guests: (($m[3] // "0") | tonumber), frozen: (($m[4] // "0") == "1"),
        supported: (($m[1] // "") == "icpc" or ($m[1] // "") == "obi"),
        problems: [$L[] | select(.[0]=="P") | .[1]],
        per_problem: ([$L[] | select(.[0]=="P") | {key: .[1], value: (.[2] | tonumber)}] | from_entries),
        dist: ($s | group_by(.) | map({key: (.[0] | tostring), value: length}) | from_entries),
        q: {p25: at(0.25), median: at(0.5), p75: at(0.75), max: ($s[0] // 0)} }' > "$tmp" 2>/dev/null
  if [[ -s "$tmp" ]]; then mv -f "$tmp" "$out"; else rm -f "$tmp"; fi
}

# COORTES (times oficiais × convidados): quando o contest tem coorte NÃO-pública, cada VISÃO
# ganha o seu par de placares — `var/placar[-full].txt` continua sendo a visão pública (nada
# mudou de nome para quem já lia), e cada visão extra vira `var/placar-view-<id>[-full].txt`.
# Sem cohorts.json (ou com todas as coortes públicas) isto roda exatamente as 1-2 passadas de
# sempre: nenhum custo novo. Ver server/api/v1/lib/cohorts.sh.
VIEW_COHORTS=""; VIEW_UNRANKED=""
CH_LIB="$HERE/../api/v1/lib/cohorts.sh"
if [[ -s "$CONTESTDIR/cohorts.json" && -r "$CH_LIB" ]]; then
  # shellcheck source=/dev/null
  source "$CH_LIB"
  export CONTESTSDIR
  # módulo `coortes` desligado: as coortes não valem (03/10/2026) — nada de visão, convidado nem coluna guest
  _ch_mod_on "$CONTEST" || unset -f ch_enabled ch_unranked_of_view 2>/dev/null
fi

# --prestart: uma passada só, com os envs da VISÃO PÚBLICA das coortes (coorte privada não
# pode aparecer antes do início) e sem par frozen/full (não há submissão antes do start).
if (( PRESTART )); then
  PRE="$CONTESTDIR/var/placar-prestart.txt"
  if declare -F ch_enabled >/dev/null && ch_enabled "$CONTEST"; then
    VIEW_COHORTS="$(ch_cohorts_of_view "$CONTEST" public)"
    VIEW_UNRANKED="$(ch_unranked_of_view "$CONTEST" public | tr '\n' ' ' | sed 's/ *$//')"
  fi
  MOJ_PRESTART=1 gen_one "$PRE" 1
  if (( ANON )); then gen_anon "$PRE" "$CONTESTDIR/var/placar-prestart-anon.json" 0; else rm -f "$CONTESTDIR/var/placar-prestart-anon.json"; fi
  echo "$PRE"
  exit 0
fi

if declare -F ch_enabled >/dev/null && ch_enabled "$CONTEST"; then
  mapfile -t VIEWS < <(ch_views "$CONTEST")
  for v in "${VIEWS[@]}"; do
    [[ -n "$v" ]] || continue
    VIEW_COHORTS="$(ch_cohorts_of_view "$CONTEST" "$v")"
    VIEW_UNRANKED="$(ch_unranked_of_view "$CONTEST" "$v" | tr '\n' ' ' | sed 's/ *$//')"
    if [[ "$v" == public ]]; then gen_pair "$OUT" "$FULL"
    else gen_pair "$(ch_view_file "$CONTEST" "$v")" "$(ch_view_file "$CONTEST" "$v" full)"; fi
  done
  # placares de visão que sobraram de uma coorte removida não podem seguir servíveis
  ( set +o noglob; shopt -s nullglob
    for f in "$CONTESTDIR"/var/placar-view-*.txt; do
      base="${f##*/placar-view-}"; base="${base%-full.txt}"; base="${base%.txt}"
      printf '%s\n' "${VIEWS[@]}" | grep -qxF "$base" || rm -f "$f" "$f.gz"
    done )
else
  rm -f "$CONTESTDIR"/var/placar-view-*.txt "$CONTESTDIR"/var/placar-view-*.txt.gz 2>/dev/null
  # coorte PÚBLICA extra-oficial (unranked) sem coorte privada/ranking: o placar público ainda leva a coluna guest
  # (o time aparece sem consumir posição) — sem isto a marca não tinha efeito nenhum (auditoria, 03/10/2026)
  if declare -F ch_unranked_of_view >/dev/null && [[ -s "$CONTESTDIR/cohorts.json" ]]; then
    VIEW_UNRANKED="$(ch_unranked_of_view "$CONTEST" public | tr '\n' ' ' | sed 's/ *$//')"
  fi
  gen_pair "$OUT" "$FULL"
fi
# o agregado do anônimo vem do placar PÚBLICO (o congelado, quando há freeze valendo)
if (( ANON )); then
  _afz=0; [[ -n "$FREEZE_RAW" ]] && (( FREEZE_RAW > 0 && EPOCHSECONDS >= FREEZE_RAW )) && _afz=1
  gen_anon "$OUT" "$CONTESTDIR/var/placar-anon.json" "$_afz"
else rm -f "$CONTESTDIR/var/placar-anon.json"; fi

echo "$OUT"
