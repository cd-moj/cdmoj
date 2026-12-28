#!/usr/bin/env bash
#
# score-common.sh — tiny shared helpers for the updatescore-<mode>.sh family.
#
# Sourced (not executed) by each generator. Keeps the per-mode scripts small
# without duplicating the conf/PROBS parsing. No mode-specific logic lives here.
#
# After `sc_load <contest>` the following are set:
#
#   CONTESTSDIR        base dir (env override honoured)
#   CONTEST            the contest id
#   CONTESTDIR         $CONTESTSDIR/$CONTEST
#   CONTEST_START      epoch (0 if unset in conf)
#   PROBS              the flat 5-tuple array from the conf
#   SC_PIDX[]          flat-array start index of each problem
#   SC_SHORT[]         short name of each problem (PROBS[idx+3])
#   SC_FULL[]          full name of each problem (PROBS[idx+2])
#   SC_CANON[]         canonical 'collection#problem' id of each problem (the form
#                      the async pipeline writes to history/data; '#' = treino parity)
#   SC_NPROB           number of problems
#
# The numeric probid is the index where a 5-tuple starts in PROBS, i.e. the
# judge dispatcher does SITE=${PROBS[PROBID]} / IDSITE=${PROBS[PROBID+1]}.

[[ -n "${MOJ_WORKROOT:-}" ]] || source "$(dirname "${BASH_SOURCE[0]}")/../api/v1/lib/workroot.sh"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"

sc_die() { echo "${SC_PROG:-updatescore}: $*" >&2; exit 1; }

sc_valid_id() {
  case "$1" in
    *[!A-Za-z0-9._-]* | "" | .* ) return 1 ;;
    *) return 0 ;;
  esac
}

sc_load() {
  CONTEST="${1:-}"
  [[ -n "$CONTEST" ]] || sc_die "usage: ${SC_PROG:-updatescore} <contest>"
  sc_valid_id "$CONTEST" || sc_die "invalid contest id: '$CONTEST'"

  CONTESTDIR="$CONTESTSDIR/$CONTEST"
  [[ -f "$CONTESTDIR/conf" ]] || sc_die "no conf for '$CONTEST'"

  # defaults so the conf doesn't have to define everything
  CONTEST_START=0
  PROBS=()
  # shellcheck disable=SC1090
  source "$CONTESTDIR/conf" || sc_die "could not source conf"
  : "${CONTEST_START:=0}"

  SC_PIDX=(); SC_SHORT=(); SC_FULL=(); SC_CANON=()
  local i n=${#PROBS[@]} canon
  for ((i=0; i<n; i+=5)); do
    SC_PIDX+=("$i")
    SC_FULL+=("${PROBS[i+2]:-}")
    SC_SHORT+=("${PROBS[i+3]:-$((i/5))}")
    # SC_CANON = id canônico 'coleção#problema' (forma que o pipeline novo grava no
    # history/data). O statement_key (PROBS[i+4]) já é '#' nos contests novos; em
    # contests legados é o nome simples, então convertemos a barra do problem_id.
    canon="${PROBS[i+4]:-}"
    [[ "$canon" == *"#"* ]] || canon="${PROBS[i+1]//\//#}"
    SC_CANON+=("$canon")
  done
  SC_NPROB=${#SC_PIDX[@]}

  # MOJ_PRESTART=1 — quadro PRÉ-INÍCIO: o placar nunca revela a quantidade de problemas
  # antes de a competição começar. Zerar as tuplas aqui faz TODOS os geradores saírem sem
  # coluna de problema (vitrine de times: bandeira/sigla/nome, totais 0), sem tocar em cada um.
  if [[ "${MOJ_PRESTART:-}" == 1 ]]; then
    SC_PIDX=(); SC_SHORT=(); SC_FULL=(); SC_CANON=(); SC_NPROB=0
  fi
}

# sc_cells — emits one TSV row per (user, problem) from users/*/metrics.json in a
# single pass (find|xargs jq, login from input_filename — no ARG_MAX, no per-user fork).
# Columns:
#   login  probid  solved(0|1)  first_ac_epoch  counted  pending(0|1)  best_score(-|N)  heur_score(-|N)  heur_adj(F)  pending_min_epoch(0|N)
# View: MOJ_NOFREEZE=1 (or metrics without .frozen) = full; otherwise the frozen one.
# This is the ONLY scoreboard data source (replaces the old .d state files and data/).
sc_cells() {
  local d="$CONTESTDIR/users"
  [[ -d "$d" ]] || return 0
  find "$d" -mindepth 2 -maxdepth 2 -name metrics.json -print0 2>/dev/null \
  | xargs -0 -r jq -r --arg nofreeze "${MOJ_NOFREEZE:-0}" '
      (input_filename | split("/") | .[-2]) as $login
      | (.by_problem // {}) | to_entries[]
      | (if ($nofreeze == "1") or (.value.frozen == null) then .value
         else (.value + .value.frozen) end) as $v
      | [$login, .key,
         (if $v.solved then 1 else 0 end),
         ($v.first_ac_epoch // 0),
         ($v.counted // 0),
         (if $v.pending then 1 else 0 end),
         ($v.best_score // "-"),
         ($v.heur.score // "-"),
         ($v.heur.adjusted // 0),
         # 10ª coluna: a run NÃO JULGADA mais antiga deste problema. É o que permite pintar
         # first-to-solve só com CERTEZA — ver updatescore-icpc.sh. TRÊS estados, e a diferença
         # entre os dois últimos importa:
         #   N>0  pendente naquele epoch;
         #    0   campo presente e NULO = não há pendente que interesse a ESTA visão. Na visão
         #        congelada isso é comum e legítimo: `pending` lá soma os `hidden` (pós-freeze),
         #        mas run pós-freeze não pode roubar uma estrela pré-freeze;
         #   -1   campo AUSENTE = metrics escrito antes deste campo existir ⇒ desconhecido, e aí
         #        o consumidor é conservador (segura a estrela até o recompute chegar).
         (if ($v|has("pending_min_epoch")) then ($v.pending_min_epoch // 0) else -1 end)]
      | @tsv'
}

# sc_is_real_user <login>  -> 0 if it's a contestant row we should score.
# Skips passwd comments, role accounts (the registry, server/etc/roles.tsv) and the literal "admin".
declare -F role_suffix_to >/dev/null || source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../api/v1/lib/roles.sh"
sc_is_real_user() {
  local u="$1"
  [[ -z "$u" ]] && return 1
  [[ "$u" == \#* || "$u" == admin ]] && return 1
  is_reserved_role_login "$u" && return 1
  return 0
}

# sc_users  -> uma linha por time, campos separados por \x01 (SOH):
#   login \x01 fullname \x01 team \x01 univ_short \x01 univ_full \x01 flag \x01 cohort
#
# POR QUE \x01 E NÃO TAB: `IFS=$'\t' read -r a b c …` COLAPSA runs de tab (tab é IFS
# whitespace), então um campo vazio no meio DESLOCA todos os seguintes — um time com bandeira
# mas sem `univ_full` tinha a bandeira lida como univ_full (bug silencioso que existia antes da
# coorte e que a 7ª coluna escancarou). Separador não-whitespace preserva campo vazio.
#
# Source: users/*/account.json (batch find|xargs jq — no ARG_MAX, no per-user fork).
# Team metadata lives in account.json .team {name, univ_short, univ_full, flag} (optional;
# falls back to fullname). USERS_FROM: shared participants have a LOCAL user dir (history,
# created on first submit) without a local account.json — their identity comes from the
# source contest's account.json. Only "real" users are emitted (sc_is_real_user).
# Saída TSV: login, fullname, team, univ_short, univ_full, flag, **cohort** (7 campos).
sc_users() {
  # MEMO POR BUILD (2026-08-27): o build.sh roda o gerador COMPLETO 2× por VISÃO (frozen+full),
  # e cada geração pagava esta varredura de N account.json de novo (0,5 s × gerações, medido
  # com 2.355 contas — metade dos 4,4 s do build do mdp). Com MOJ_SC_USERS_DIR setado (só o
  # build.sh seta), o resultado é memoizado POR CHAVE DE VISÃO — ⚠ a saída DEPENDE de
  # MOJ_COHORTS/MOJ_UNRANKED (o corte de coorte acontece AQUI dentro; ver docs/SCOREBOARD.md),
  # então um memo único serviria a lista de uma coorte para outra e o placar de coorte sairia
  # com os times errados. Sem a env (gerador avulso, relatório, testes): comportamento de sempre.
  if [[ -n "${MOJ_SC_USERS_DIR:-}" && -d "$MOJ_SC_USERS_DIR" ]]; then
    local _k _f
    _k="$(printf '%s|%s' "${MOJ_COHORTS:-}" "${MOJ_UNRANKED:-}" | cksum | cut -d' ' -f1)"
    _f="$MOJ_SC_USERS_DIR/u$_k"
    if [[ ! -s "$_f" ]]; then
      _sc_users_compute > "$_f.tmp.$$" && mv -f "$_f.tmp.$$" "$_f" || { rm -f "$_f.tmp.$$"; _sc_users_compute; return; }
    fi
    cat "$_f"; return 0
  fi
  _sc_users_compute
}
_sc_users_compute() {
  local d="$CONTESTDIR/users"
  [[ -d "$d" ]] || return 0
  # USERS_FROM (lido por sed — o conf roda command substitution, nunca source aqui)
  local src srcdir=""
  src="$(sed -n 's/^[[:space:]]*USERS_FROM=//p' "$CONTESTDIR/conf" 2>/dev/null | tail -1)"
  src="${src//\'/}"; src="${src//\"/}"
  [[ -n "$src" ]] && sc_valid_id "$src" && [[ -d "$CONTESTSDIR/$src/users" ]] \
    && srcdir="$CONTESTSDIR/$src/users"

  # COORTE (times oficiais × convidados): o 7º campo. `.team.cohort` vence; senão a 1ª coorte
  # cujo regex casa o login; senão a default. Resolvido AQUI, no mesmo jq que já lê cada
  # account.json — nada de fork por usuário. `.regex` bindado antes do test (armadilha de
  # contexto de args do jq). MOJ_COHORTS="id id" filtra a saída; vazio = todas (comportamento
  # de sempre). É deste funil que saem o rank (ordem das linhas) e a ESTRELA de first-to-solve,
  # e é por isso que o corte por coorte tem de ser aqui e não no TXT pronto.
  local CH_JSON='{"cohorts":[]}'
  # só com o módulo `coortes` ligado (o conf já foi sourceado no sc_load; desligar desliga a regra, 03/10/2026)
  if [[ -s "$CONTESTDIR/cohorts.json" && ",${CONTEST_MODULES:-}," == *",coortes,"* ]]; then
    CH_JSON="$(jq -c '{cohorts:[ (.cohorts // [])[] | {id:(.id//""), regex:(.regex//""),
                       default:(.default == true)} | select(.id != "") ]}' \
                 "$CONTESTDIR/cohorts.json" 2>/dev/null)" || CH_JSON='{"cohorts":[]}'
    [[ -n "$CH_JSON" ]] || CH_JSON='{"cohorts":[]}'
  fi
  local ACCT_JQ='(.login // "") as $l
    | select(.disqualified != true)   # DESCLASSIFICADO some do placar (flag de 1ª classe)
    | [$l, .fullname//"", (.team.name // .fullname // ""),
       (.team.univ_short//""), (.team.univ_full//""), (.team.flag//""),
       ((.team.cohort // "") as $c
        | if $c != "" then $c
          else ((first($CH.cohorts[] | .regex as $rr
                       | select($rr != "" and (try ($l|test($rr;"i")) catch false)) | .id))
                // (first($CH.cohorts[] | select(.default) | .id)) // "") end)]
    | map(tostring | gsub("[\t\n\r]"; " ")) | join("\u0001")'
  {
    # contas locais em uma passada
    find "$d" -mindepth 2 -maxdepth 2 -name account.json -print0 2>/dev/null \
      | xargs -0 -r jq -r --argjson CH "$CH_JSON" "$ACCT_JQ"
    # participantes compartilhados: dir local sem account.json -> identidade da fonte
    if [[ -n "$srcdir" ]]; then
      ( set +o noglob 2>/dev/null; shopt -s nullglob
        local ud login
        for ud in "$d"/*/; do
          login="${ud%/}"; login="${login##*/}"
          [[ -f "$ud/account.json" ]] && continue
          [[ -f "$srcdir/$login/account.json" ]] || continue
          jq -r --argjson CH "$CH_JSON" "$ACCT_JQ" "$srcdir/$login/account.json" 2>/dev/null
        done )
    fi
  } | {
    local login full tn us uf flag coh
    local want=" ${MOJ_COHORTS:-} "
    while IFS=$'\001' read -r login full tn us uf flag coh; do
      sc_is_real_user "$login" || continue
      # filtro de VISÃO: só as coortes pedidas (vazio = todas)
      if [[ -n "${MOJ_COHORTS:-}" ]]; then
        [[ "$want" == *" ${coh:-} "* ]] || continue
      fi
      [[ -z "$tn" ]] && tn="$full"
      # ':' quebraria as colunas do TXT: nos NOMES vira '∶' (U+2236, igual na tela — o mesmo que a gravação faz
      # desde 04/10/2026, lib/common.sh name_clean; aqui cobre o dado antigo); na bandeira (código) some
      full="${full//:/$'\xe2\x88\xb6'}"; tn="${tn//:/$'\xe2\x88\xb6'}"; us="${us//:/$'\xe2\x88\xb6'}"; uf="${uf//:/$'\xe2\x88\xb6'}"; flag="${flag//:/}"
      printf '%s\x01%s\x01%s\x01%s\x01%s\x01%s\x01%s\n' \
        "$login" "$full" "$tn" "$us" "$uf" "$flag" "${coh:-}"
    done
  }
}

# sc_board_rows <placar.txt> -> TSV, uma linha por time, na ORDEM do placar:
#   seq  place  login  flag  univ_short  team  univ_full  total  penalty  lastac  attempted  guest
# O PARSER ÚNICO do TXT do placar (updatescore-icpc.sh): as colunas saem pelo NOME do cabeçalho (linha 2;
# os `desc`/`asc` do começo dele não existem nas linhas), nunca pela posição — a coluna `guest` só existe
# com coorte unranked na visão, e o classify-br.sh, que contava do fim (`$NF` = guest), lia o total errado
# e descartava quem tinha LastAC=1 quando ela faltava (achado em 30/09/2026).
#   place     = posição de COMPETIÇÃO entre os não-convidados (resolvidos + penalidade + minuto do último AC
#               iguais = mesma posição: 1, 2, 2, 4); convidado sai com place vazio e não consome posição;
#   attempted = 1 se alguma célula de problema não está vazia (tentou ao menos um problema);
#   guest     = 0|1 (ausente, "0", "false" e "no" = 0).
# POSIX awk (o relatório e o coletor mlinux podem rodar sob mawk).
sc_board_rows(){
  awk -F: '
    function trim(s){ gsub(/^[ \t]+|[ \t]+$/,"",s); return s }
    function col(i){ return i ? trim($(i)) : "" }
    NR==1{ next }
    NR==2{ n=split($0,H,":"); s=1
      while (s<=n) { h=trim(tolower(H[s])); if (h=="desc"||h=="asc") s++; else break }
      ncol=0; for(i=s;i<=n;i++){ ncol++; hdr[ncol]=H[i] }
      for(i=1;i<=ncol;i++){ h=trim(tolower(hdr[i]))
        if(h=="username")iuser=i; else if(h=="total")itot=i; else if(h=="penalty")ipen=i
        else if(h=="lastac")ilast=i; else if(h=="guest")iguest=i; else if(h=="flag")iflag=i
        else if(h=="univ short")ius=i; else if(h=="team name")iteam=i; else if(h=="univ full")iuf=i }
      # células de problema = as colunas entre "univ full" e "Total"
      pfirst=(iuf ? iuf+1 : 0); plast=(itot ? itot-1 : 0)
      next }
    NF==0{ next }
    {
      g=col(iguest); guest=(g!="" && g!="0" && tolower(g)!="false" && tolower(g)!="no") ? 1 : 0
      tot=col(itot); pen=col(ipen); lac=col(ilast)
      att=0; if (pfirst && plast >= pfirst) for (i=pfirst; i<=plast; i++) if (trim($(i)) != "") { att=1; break }
      seq++
      place=""
      if (!guest) {
        n_++
        if (n_>1 && tot==pt_ && pen==pp_ && lac==pl_) place=pc_
        else place=n_
        pt_=tot; pp_=pen; pl_=lac; pc_=place
      }
      printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\n", seq, place, col(iuser), col(iflag), col(ius), col(iteam), col(iuf), (tot==""?0:tot), (pen==""?0:pen), lac, att, guest
    }' "$1"
}

# sc_place_map <placar.txt> -> "login \t posição" (só quem tem posição; convidado não tem).
# Fonte ÚNICA da posição no placar geral p/ os consumidores fora do placar (relatório
# offline, coletor mlinux): MESMA regra de empate do rep_score_html do report-gen —
# resolvidos + penalidade + minuto do último AC; linha 1 = flag de modo, linha 2 = cabeçalho.
# Feito em cima do sc_board_rows (o parser único).
sc_place_map(){
  sc_board_rows "$1" | awk -F'\t' '$12 == 0 && $3 != "" { printf "%s\t%s\n", $3, $2 }'
}
