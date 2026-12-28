#!/bin/bash
# server/daemons/judged.sh — Daemon ASSÍNCRONO de julgamento (consumidor do spool).
#
# A API (server/api/v1/handlers/submit.sh) ENFILEIRA a submissão no $SPOOLDIR e
# retorna {submission_id,status:"queued"} na hora (não bloqueia). Este daemon é o
# consumidor: observa o spool com inotifywait (push) e, para cada arquivo novo:
#   1. lê o JSON {contest,login,problem_id,filename,code_b64,lang,time,id};
#   2. chama judge_run (server/judge-gw/judge.sh) p/ obter o veredicto;
#   3. troca a linha provisória "Not Answered Yet" terminada em ":<id>" no
#      users/<login>/history pelo veredicto real (match seguro
#      pelo sufixo ":<id>", reescrita atômica via mv);
#   4. recomputa users/<login>/metrics.json (fonte do placar);
#   5. arquiva a fonte decodificada em users/<login>/submissions/<id>.<lang>;
#   6. chama server/score/build.sh <contest> se existir (ignora se ainda não há);
#   7. move o arquivo de spool p/ $SPOOLDONEDIR.
# Arquivos ":rejulgar:" são tratados igual (re-julga + atualiza).
#
# (inotifywait -m PERSISTENTE via coproc: evento durante o dreno não se perde; re-drain de
# WATCH_REDRAIN_SECS=10 s é só rede de segurança.) Sem inotifywait? loop de polling. --once processa 1 arquivo e sai
# (testabilidade). Aditivo e file-based: NÃO altera api/** nem mojtools/**.
#
# Uso:
#   bash judged.sh            # daemon (inotify, ou polling se faltar inotifywait)
#   bash judged.sh --once     # processa exatamente 1 arquivo do spool e sai
#   bash judged.sh --drain    # processa tudo que já está no spool e sai (sem watch)

set -u

DAEMON_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"   # .../server/daemons
SERVER_DIR="$(cd "$DAEMON_DIR/.." && pwd)"                     # .../server

# config base (respeita overrides de ambiente)
_COMMON_CONF="$SERVER_DIR/etc/common.conf"
[[ -r "$_COMMON_CONF" ]] && source "$_COMMON_CONF"

[[ -n "${MOJ_WORKROOT:-}" ]] || source "$SERVER_DIR/api/v1/lib/workroot.sh"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"
: "${RUNDIR:=$MOJ_WORKROOT/run}"
: "${SPOOLDIR:=$RUNDIR/spool/submissions}"
: "${SPOOLDONEDIR:=$RUNDIR/spool/submissions-done}"
: "${SCORE_BUILD:=$SERVER_DIR/score/build.sh}"
# Janela de COALESCÊNCIA do rebuild do placar (s). O build.sh relê ~3000 arquivos + monta o
# placar inteiro (~0,7s p/ 1152 users, ~1s p/ 1500) — antes ele rodava INLINE a CADA veredicto,
# então a ingestão travava em ~1,4 veredictos/s (o daemon é serial). Agora o rebuild é
# coalescido: no máx. 1× a cada SCORE_COALESCE_S por contest. Numa rajada de 50 veredictos =
# 1 rebuild, não 50. O trabalho por-veredicto que sobra (metrics_recompute de 1 usuário,
# ~2ms + write_result) não bloqueia mais. Nada se perde: metrics_recompute já tocou
# .score-dirty, então o placar pulado é regenerado pelo próximo veredicto após a janela OU
# pelo /contest/score (regen preguiçoso). 0 desliga a coalescência (volta ao inline).
: "${SCORE_COALESCE_S:=5}"

# gateway de julgamento (expõe judge_run; honra $JUDGE_BACKEND)
JUDGE_GW="$SERVER_DIR/judge-gw/judge.sh"
# shellcheck source=/dev/null
source "$JUDGE_GW"

# escalonador in-daemon (fila por prioridade + registro de workers) + ingestão pull
source "$SERVER_DIR/judge-gw/sched-lib.sh"
# store por-usuário (user_dir, user_history_*, metrics_*) — write-path universal
source "$SERVER_DIR/api/v1/lib/users.sh"
# partição do escritor por hash(login) — a MESMA lib dos handlers (shard_of_login)
source "$SERVER_DIR/api/v1/lib/spool-shard.sh"
# o que vai para revisão no veredicto manual — a MESMA regra da API/tela (rr_file_hold)
source "$SERVER_DIR/api/v1/lib/review-rules.sh"
# trava de sede: a varredura das reivindicações vencidas (sl_sweep) — a MESMA lib do router/login
source "$SERVER_DIR/api/v1/lib/site-lock.sh"

# ===== SHARDS do escritor (2026-08-30) =====================================================
# JUDGED_SHARDS=K (>1) particiona o daemon em K workers por hash(login) — o teto serial de
# ~820 veredictos/min vira ~K×820 porque os dados são POR USUÁRIO (ver lib/spool-shard.sh).
# JUDGED_SHARD=k identifica o worker (0..K-1); sem ele e com K>1, o processo vira SUPERVISOR
# (spawna os K workers e propaga sinais). Worker 0 drena a RAIZ do spool e ROTEIA p/ os
# irmãos o que produtores legados deixarem lá; worker k>0 drena só $SPOOLDIR/s<k>.
: "${JUDGED_SHARD:=}"
MY_SPOOL="$SPOOLDIR"
if [[ -n "$JUDGED_SHARD" && "$JUDGED_SHARD" != 0 ]]; then
  MY_SPOOL="$SPOOLDIR/s$JUDGED_SHARD"
fi

# roteia um arquivo da RAIZ p/ o shard do dono (worker 0). Ecoa o shard do dono; move se ≠ 0.
# login por KIND: submit/rejulgar = campo 4 do NOME (zero forks); result/setverdict = 1
# extração do JSON (só no caminho legado — os produtores quentes já gravam no shard certo).
route_root_file() {
  # (dois `local`: numa declaração só, o `${f##*/}` expandiria ANTES de o `f` receber o $1 — só dava certo
  # porque quem chama tem um `f` com o mesmo arquivo; ver o incidente do agente em 28/09/2026)
  local f="$1"; local base="${f##*/}" login="" k
  local _f1 _f2 _f3 _f4 _f5
  IFS=: read -r _f1 _f2 _f3 _f4 _f5 _ <<<"$base"
  case "$_f5" in
    submit|rejulgar) login="$_f4" ;;
    result|setverdict)
      login="$(jq -r '.login // .username // empty' "$f" 2>/dev/null)" ;;
    *) login="" ;;   # synctreino/desconhecido: fica no shard 0
  esac
  [[ -n "$login" ]] || { printf 0; return 0; }
  k="$(shard_of_login "$login")"
  if [[ "$k" != 0 ]]; then
    mkdir -p "$SPOOLDIR/s$k" 2>/dev/null
    mv -f "$f" "$SPOOLDIR/s$k/$base" 2>/dev/null
  fi
  printf '%s' "$k"
}

# rede de segurança p/ config-mismatch: dirs s<j> com j >= K (API configurada com K maior
# que o daemon) voltam à raiz e são re-roteados pelo módulo K vigente. Barato: só dirs.
sweep_orphan_shards() {
  local d j f
  for d in "$SPOOLDIR"/s*/; do
    [[ -d "$d" ]] || continue
    j="${d%/}"; j="${j##*/s}"
    [[ "$j" =~ ^[0-9]+$ ]] || continue
    (( j >= ${JUDGED_SHARDS:-1} )) || continue
    for f in "$d"*; do [[ -f "$f" ]] && mv -f "$f" "$SPOOLDIR/${f##*/}" 2>/dev/null; done
  done
}
: "${RESULTSDIR:=$RUNDIR/results}"
# INTAKE_MODE=legacy|queue (global); INTAKE_QUEUE_CONTESTS="c1 c2" habilita por contest.
: "${INTAKE_MODE:=legacy}"

# ---- helpers de write-path (store por-usuário) ----------------------------
# mojlog em REPOUSO é GZIP (2026-09-16: 54 GB de report.html em produção, comprime a 29 %).
# Leitores aceitam .html.gz e .html legado (resolve_submission; submission/log.sh serve com
# Content-Encoding). Escrita ATÔMICA (tmp+mv): o leitor nunca vê gz pela metade.
# report_out_path <c> <login> <problem> <id> : caminho absoluto do report .html.gz.
report_out_path() {
  printf '%s/mojlog/%s.html.gz' "$(user_dir "$1" "$2")" "$4"
}
# report_html_rel <c> <login> <problem> <id> : caminho relativo gravado no result/review json.
report_html_rel() {
  printf 'mojlog/%s.html.gz' "$4"
}
# write_report_gz <b64> <destino .html.gz> : decodifica e grava comprimido, atômico (vazio = nada).
write_report_gz() {
  local b64="$1" out="$2" tmp; [[ -n "$b64" ]] || return 0
  [[ -d "${out%/*}" ]] || mkdir -p "${out%/*}" 2>/dev/null
  tmp="${out%/*}/.${out##*/}.tmp.${BASHPID}"
  if printf '%s' "$b64" | base64 -d 2>/dev/null | gzip -6 > "$tmp" 2>/dev/null && [[ -s "$tmp" ]]; then mv -f "$tmp" "$out"; else rm -f "$tmp"; fi
  return 0
}
# record_verdict <c> <login> <tempo> <problem> <lang> <verdict> <sub_epoch> <id> : finaliza no history.
record_verdict() {
  local c="$1" login="$2" tempo="$3" prob="$4" lang="$5" verdict="$6" se="$7" id="$8"
  user_history_replace "$c" "$login" "$id" "$tempo:$prob:$lang:$verdict:$se:$id"
  metrics_recompute "$c" "$login"
}
# record_provisional <c> <login> <tempo> <problem> <lang> <sub_epoch> <id> : marca "Not Answered Yet".
record_provisional() {
  local c="$1" login="$2" tempo="$3" prob="$4" lang="$5" se="$6" id="$7"
  user_history_replace "$c" "$login" "$id" "$tempo:$prob:$lang:Not Answered Yet:$se:$id"
  metrics_recompute "$c" "$login"   # placar lê só metrics: PENDING precisa aparecer já
}
# schedule_score_rebuild <contest> — rebuild COALESCIDO do placar (ver SCORE_COALESCE_S).
# Substitui o `bash build.sh` inline por-veredicto. Gate no mtime do PRÓPRIO placar.txt: se
# foi reconstruído há menos de SCORE_COALESCE_S (pelo daemon OU pelo handler /contest/score,
# que também regrava placar.txt), pula. Assim a ingestão não bloqueia no build e a entrega de
# veredicto deixa de ser limitada pelo tempo de placar. build.sh grava atômico (mktemp+mv),
# então um build coalescido e o regen preguiçoso do handler nunca se corrompem.
schedule_score_rebuild() {
  local contest="$1"
  [[ -e "$SCORE_BUILD" ]] || return 0
  local out="$CONTESTSDIR/$contest/var/placar.txt"
  if (( SCORE_COALESCE_S > 0 )) \
     && [[ -n "$(find "$out" -newermt "-$SCORE_COALESCE_S seconds" 2>/dev/null)" ]]; then
    return 0   # placar reconstruído há < janela; o próximo evento/visita cobre o resto
  fi
  # DESTACADO (2026-08-27): o build rodava INLINE aqui — e este processo é o consumidor SERIAL
  # da fila de veredictos. Com o build medido em 4,4 s na escala da Maratona (2.355 contas,
  # 3 visões) e a janela de coalescência em 5 s, a ingestão passaria ~metade do tempo parada
  # montando placar — de volta ao gargalo que o SCORE_COALESCE_S existia para matar, só que
  # maior. O filho carrega o flock do handler (.placar.lock) p/ nunca haver dois builds do
  # mesmo contest; se outro build está em voo, este simplesmente não nasce (-n).
  # ⚠ fds DENTRO do parêntese (a lição do setsid sob CGI vale p/ daemon também: sem isso o
  # filho herda os fds do daemon e aparece preso em ferramentas que esperam o pipe fechar).
  ( setsid bash -c '
      exec 9>>"$1.lock" 2>/dev/null || exit 0
      flock -n 9 || exit 0
      bash "$2" "$3"' _ "$CONTESTSDIR/$contest/var/.placar" "$SCORE_BUILD" "$contest" \
      </dev/null >/dev/null 2>&1 & ) 2>/dev/null
}
# hist_line_by_id <c> <login> <id> : ecoa a linha de history da submissão (normalizada p/ 7 campos
# <tempo>:<login>:<prob>:<lang>:<verdict>:<sub_epoch>:<id>, com login preenchido), ou vazio.
hist_line_by_id() {
  local c="$1" login="$2" id="$3"
  local hf; hf="$(user_hist_file "$c" "$login")"
  awk -F: -v id="$id" -v u="$login" '$NF==id{
    v=$4; for(i=5;i<=NF-2;i++) v=v":"$i;
    print $1":"u":"$2":"$3":"v":"$(NF-1)":"$NF; exit}' "$hf" 2>/dev/null
}

log() { local _ts; printf -v _ts '%(%H:%M:%S)T' -1; echo "[judged $_ts] $*" >&2; }

# clog <contest> <action> <details> : registra um evento do daemon NO LOG DO CONTEST
# (mesmo arquivo/formato da auditoria do admin, com who="judged") p/ o admin do contest
# enxergar problemas — descartes, erros de juiz, rejulgar que falhou. Sanitiza tab/newline.
clog() {
  local c="$1" action="$2" det="${3//$'\t'/ }"; det="${det//$'\n'/ }"
  [[ "$c" =~ ^[A-Za-z0-9._-]+$ && "$c" != *..* ]] || return 0
  mkdir -p "$CONTESTSDIR/$c/var" 2>/dev/null
  printf '%s\t%s\t%s\t%s\n' "$EPOCHSECONDS" "judged" "$action" "$det" \
    >> "$CONTESTSDIR/$c/var/admin-audit.log" 2>/dev/null || true
}

mkdir -p "$SPOOLDIR" "$SPOOLDONEDIR" "$MY_SPOOL" 2>/dev/null

# valida id de contest antes de tocar contests/<id>/... (evita path traversal).
valid_contest_id() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] && [[ "$1" != *..* ]]; }

# contest_is_demo <c> — conf com DEMO=1? Leitura BUILTIN, sem fork e sem `source` (o conf leva
# `printf %q` e nunca é sourceado fora do caminho de contest). ⚠ Reimplementado aqui de
# propósito: o daemon NÃO carrega `api/v1/lib/common.sh` (só users.sh + o judge-gw), então o
# `conf_value` de lá não existe neste processo — a primeira versão desta guarda chamava-o e
# morria com "command not found", deixando o gate mudo (pego pelo teste, não em produção).
contest_is_demo() {
  local f="$CONTESTSDIR/$1/conf" line v
  [[ -r "$f" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == DEMO=* ]] || continue
    v="${line#DEMO=}"; v="${v//\'/}"; v="${v//\"/}"
    [[ "$v" == 1 ]] && return 0
    return 1
  done < "$f"
  return 1
}

# queue_mode_for <contest> : 0 se o intake deste contest deve ir p/ a fila (pull).
queue_mode_for() {
  [[ "${INTAKE_MODE:-legacy}" == queue ]] && return 0
  case " ${INTAKE_QUEUE_CONTESTS:-} " in *" $1 "*) return 0;; esac
  return 1
}

# archive_source <contest> <id> <login> <problem> <lang> <code_b64>
# Arquiva a fonte decodificada em users/<login>/submissions/<id>.<lang>.
archive_source() {
  local contest="$1" id="$2" login="$3" problem="$4" lang="$5" code_b64="$6"
  [[ -n "$code_b64" ]] || return 0
  local llang dest tmp
  llang="$(printf '%s' "$lang" | tr '[:upper:]' '[:lower:]')"
  dest="$(user_dir "$contest" "$login")/submissions/$id.${llang:-txt}"
  mkdir -p "$(dirname "$dest")" 2>/dev/null
  tmp="$dest.tmp.$$"
  if printf '%s' "$code_b64" | base64 -d > "$tmp" 2>/dev/null; then mv -f "$tmp" "$dest"; else rm -f "$tmp"; fi
}

# intake_enqueue ... : enfileira a submissão na banda do CONTEST_PRIORITY (não bloqueia).
intake_enqueue() {
  local json="$1" contest="$2" id="$3" login="$4" problem="$5" lang="$6" filename="$7" code_b64="$8"
  local prio="${CONTEST_PRIORITY:-lista-publica}"
  archive_source "$contest" "$id" "$login" "$problem" "$lang" "$code_b64"
  # pool de juízes EFETIVO (override do problema -> pool do contest -> todas): vira
  # allowed_hosts no job; o q_claim só entrega a host listado (estrito por default).
  # CONTEST_JUDGES vem do conf sourced pelo chamador; tolerante a id 'repo#prob'/'repo/prob'.
  local ah='[]' pjf="$CONTESTSDIR/$contest/problem-judges.json"
  if [[ -f "$pjf" ]]; then
    ah="$(jq -c --arg p "$problem" '
      . as $m | ([$p, ($p|gsub("#";"/")), ($p|gsub("/";"#"))] | unique) as $vs
      | ([ $vs[] | $m[.] // empty ] | .[0]) // []' "$pjf" 2>/dev/null)"
    [[ -n "$ah" ]] || ah='[]'
  fi
  if [[ "$ah" == '[]' && -n "${CONTEST_JUDGES:-}" ]]; then
    ah="$(printf '%s\n' $CONTEST_JUDGES | grep -v '^$' | jq -R . | jq -cs .)"
    [[ -n "$ah" ]] || ah='[]'
  fi
  # REGRA DO VEREDICTO do contest (VERDICT_RULE=first no conf, 09/11/2026): vai no job e o agente a repassa ao
  # build-and-test (MOJ_VERDICT_RULE) — o do 1º teste que falhou. Ausente = o mais grave (o job de sempre, sem campo).
  local vr=""; [[ "${VERDICT_RULE:-}" == first ]] && vr=first
  # a FONTE vai ao jq por ARQUIVO (--rawfile): `--arg b` estoura ARG_MAX >~96 KiB e o job
  # sairia vazio/mudo — a mesma classe do incidente 2026-08-19 no /submit
  local job _bf; _bf="$(mktemp)"; printf '%s' "$code_b64" > "$_bf"
  job="$(jq -cn --arg id "$id" --arg c "$contest" --arg p "$problem" --arg login "$login" \
    --arg lang "$lang" --arg f "${filename:-solution}" --rawfile b "$_bf" \
    --arg prio "$prio" --argjson now "$EPOCHSECONDS" --argjson ah "$ah" --arg vr "$vr" \
    '{id:$id, contest:$c, problem_id:$p, login:$login, lang:$lang, filename:$f,
      code_b64:$b, priority:$prio, enqueued_at:$now}
     + (if ($ah|length) > 0 then {allowed_hosts:$ah} else {} end)
     + (if $vr != "" then {verdict_rule:$vr} else {} end)')"
  rm -f "$_bf"
  if [[ -z "$job" ]]; then
    log "intake_enqueue: job vazio (jq falhou) id=$id — Judge Error em vez de silêncio"
    clog "$contest" intake-falhou "id=$id login=$login prob=$problem motivo=job-vazio"
    record_verdict "$contest" "$login" "$EPOCHSECONDS" "$problem" "$lang" "Judge Error" "$EPOCHSECONDS" "$id"
    schedule_score_rebuild "$contest"; return 1
  fi
  q_enqueue "$id" "$prio" "$job" "$(deprio_delay "$contest" "$id" "$login" "$prio")"
}

# deprio_delay <contest> <id> <login> <prio> -> atraso (s) do job na fila. PROVA não tem teto de envios (o teto
# é do treino e das listas, no /submit); em troca, o time com MUITAS pendentes perde prioridade (01/10/2026):
# com mais de SUBMIT_DEPRIO_PENDING (5) envios esperando o juiz — a linha deste já está no history, o /submit a
# grava antes de responder, então é "a partir do 6º"; conta só até a linha DESTE envio, então um spool represado
# não adianta os cinco primeiros —, o job entra na MESMA banda como se tivesse chegado
# SUBMIT_DEPRIO_DELAY (120) s depois. Conforme os veredictos saem, o próximo volta ao normal (conta a cada envio).
# SUBMIT_DEPRIO_PENDING=0 desliga. Gêmeo em Python: deprio_delay() do daemons/spool-drain.py.
deprio_delay() {
  local contest="$1" id="$2" login="$3" prio="$4" lim dl n
  case "$prio" in prova|super) ;; *) echo 0; return;; esac
  lim="${SUBMIT_DEPRIO_PENDING:-5}"; lim="${lim//[^0-9]/}"; lim="${lim:-5}"
  dl="${SUBMIT_DEPRIO_DELAY:-120}"; dl="${dl//[^0-9]/}"; dl="${dl:-120}"
  (( lim > 0 && dl > 0 )) || { echo 0; return; }
  n="$(user_queue_pending "$contest" "$login" "$id")"; n="${n//[^0-9]/}"; n="${n:-0}"
  if (( n > lim )); then
    log "deprio id=$id contest=$contest login=$login pendentes=$n atraso=${dl}s"
    clog "$contest" envio-deprio "id=$id login=$login pendentes=$n atraso=${dl}s"
    echo "$dl"; return
  fi
  echo 0
}

# ===== Veredicto MANUAL (.judge): segura o veredicto computado p/ revisão de 2 juízes ======

# auto_allows <contest> <cid> <lang> <verdict> : 0 se este (problema, linguagem, veredicto) sai
# AUTOMÁTICO. A regra mora em lib/review-rules.sh (rr_file_hold): v2 = OPT-OUT (auto-verdicts.json
# lista o que vai para REVISÃO; sem arquivo, tudo automático; erro do juiz sempre revisão); v1 (o
# formato antigo, opt-in) segue valendo até alguém salvar pela tela nova. Arquivo ilegível = segura.
auto_allows() { ! rr_file_hold "$@"; }

# should_hold <contest> <login> <cid> <lang> <verdict> : 0 se deve SEGURAR p/ revisão manual.
# Condições: MANUAL_VERDICT=1 no conf, submissor NÃO-privilegiado, veredicto real (não erro de
# juiz), e NÃO permitido pela matriz auto. Lê MANUAL_VERDICT via grep (ingest_result não dá source).
should_hold() {
  local contest="$1" login="$2" prob="$3" lang="$4" verdict="$5" vcanon="${6:-$5}" mv _line
  # dieta 2026-08-30: era grep|cut (2 execs POR RESULTADO); leitura builtin, molde do
  # contest_is_demo logo abaixo (o conf_value do common.sh não existe neste processo)
  mv=""
  while IFS= read -r _line || [[ -n "$_line" ]]; do
    [[ "$_line" == MANUAL_VERDICT=* ]] || continue
    mv="${_line#MANUAL_VERDICT=}"; break
  done < "$CONTESTSDIR/$contest/conf" 2>/dev/null
  mv="${mv//\'/}"; mv="${mv//\"/}"
  [[ "$mv" == 1 ]] || return 1
  is_reserved_role_login "$login" && return 1   # conta de papel (registro server/etc/roles.tsv)
  # transientes não viram item de revisão. ERROS de juiz (Judge Error/No_Servers) AGORA são
  # SEGURADOS no modo manual: não vazam p/ o competidor (ele vê só 'Not Answered Yet') — o juiz
  # vê o erro no painel e re-julga. O auto-veredicto casa pelo CANÔNICO (sem o sufixo de score).
  case "$verdict" in "Not Answered Yet"|"On queue"|"Running"|"") return 1;; esac
  auto_allows "$contest" "$prob" "$lang" "$vcanon" && return 1
  return 0
}

# write_review_item <contest> <id> <login> <cid> <lang> <sub_epoch> <verdict> : cria/atualiza
# contests/<c>/review/<id>.json (fila de revisão) e audita verdict-held.
write_review_item() {
  local contest="$1" id="$2" login="$3" prob="$4" lang="$5" sub_epoch="$6" verdict="$7"
  local dir="$CONTESTSDIR/$contest/review"; mkdir -p "$dir"
  local rel; rel="$(report_html_rel "$contest" "$login" "$prob" "$id")"
  jq -cn --arg id "$id" --arg c "$contest" --arg l "$login" --arg p "$prob" --arg lang "$lang" \
    --argjson se "${sub_epoch:-0}" --arg v "$verdict" --arg rel "$rel" --argjson now "$EPOCHSECONDS" \
    '{id:$id, contest:$c, login:$l, problem_id:$p, lang:$lang, sub_epoch:$se,
      computed_verdict:$v, report_html:$rel,
      created_at:$now, status:"open", claimants:[], votes:[], conflict:false,
      released_verdict:null, released_by:null, released_at:null}' \
    > "$dir/.$id.tmp" && mv -f "$dir/.$id.tmp" "$dir/$id.json"
  clog "$contest" verdict-held "id=$id login=$login prob=$prob lang=$lang verdict=$verdict"
}

# consume_setverdict <json> : aplica o veredicto manual decidido (2 juízes / chefe) à submissão.
# Finaliza pelo MESMO escritor único (record_verdict) + write_result_json (p/ entrar no timeline
# de auditoria) e marca review/<id>.json como released. Herda metadados da linha :id do history.
consume_setverdict() {
  local json="$1" contest verdict id username problem
  # dieta 2026-08-30: eram 5 jq -r avulsos re-parseando o mesmo JSON — a MESMA extração
  # única do ingest_result (join por \x01; verdict pode ter espaço/():, nunca \x01)
  IFS=$'\x01' read -r contest verdict id username problem < <(
    jq -j '[.contest // "", .verdict // "", .id // "", .username // "", .problem_id // ""]
           | join("\u0001")' <<<"$json" 2>/dev/null)
  valid_contest_id "$contest" || { log "setverdict: contest inválido"; return 1; }
  [[ -n "$verdict" ]] || { log "setverdict: sem verdict"; return 1; }
  local cdir="$CONTESTSDIR/$contest" line=""
  [[ -n "$username" ]] && line="$(hist_line_by_id "$contest" "$username" "$id")"
  if [[ -z "$line" && -n "$id" && -f "$cdir/review/$id.json" ]]; then
    local rl; rl="$(jq -r '.login // empty' "$cdir/review/$id.json" 2>/dev/null)"
    [[ -n "$rl" ]] && line="$(hist_line_by_id "$contest" "$rl" "$id")"
  fi
  [[ -n "$line" ]] || { log "setverdict: submissão não achada (id=$id user=$username prob=$problem)"; clog "$contest" verdict-set-falhou "id=$id user=$username prob=$problem motivo=sem-history"; return 1; }
  local tempo h_login h_prob h_lang _v sub_epoch h_id
  IFS=: read -r tempo h_login h_prob h_lang _v sub_epoch h_id <<<"$line"
  [[ -n "$id" ]] || id="$h_id"
  record_verdict "$contest" "$h_login" "$tempo" "$h_prob" "$h_lang" "$verdict" "$sub_epoch" "$id"
  # verdict_canon = a CLASSE (antes do ¦), verdict_team = o texto que o time vê (depois do ¦)
  local rjson; rjson="$(jq -cn --arg id "$id" --arg c "$contest" --arg p "$h_prob" --arg l "$h_login" \
    --arg lang "$h_lang" --arg v "$verdict" \
    '{id:$id, contest:$c, problem_id:$p, login:$l, lang:$lang, verdict:$v, host:"manual",
      verdict_canon:($v|split("¦")[0]), verdict_team:(if ($v|test("¦")) then ($v|split("¦")|.[1:]|join("¦")) else null end)}')"
  write_result_json "$contest" "$id" "$h_login" "$h_prob" "$rjson"
  local rf="$cdir/review/$id.json"
  if [[ -f "$rf" ]]; then
    jq -c --arg v "$verdict" --argjson at "$EPOCHSECONDS" '.status="released" | .released_verdict=$v | .released_at=$at' "$rf" > "$rf.tmp" && mv -f "$rf.tmp" "$rf"
  fi
  schedule_score_rebuild "$contest"
  clog "$contest" verdict-released "id=$id verdict=$verdict"
  log "setverdict aplicado id=$id contest=$contest verdict=$verdict"
  return 0
}

# write_result_json ... : grava o results/<id>.json canônico (sem o b64, com ref do HTML).
write_result_json() {
  local contest="$1" id="$2" login="$3" problem="$4" json="$5"
  local out rel resdir
  rel="$(report_html_rel "$contest" "$login" "$problem" "$id")"
  resdir="$(user_dir "$contest" "$login")/results"
  mkdir -p "$resdir" "$RESULTSDIR" 2>/dev/null
  out="$(jq -c --arg login "$login" --arg prob "$problem" --arg rel "$rel" --argjson now "$EPOCHSECONDS" '
    del(.report_html_b64)
    + { login:(.login // $login), problem_id:(.problem_id // $prob),
        report_html:$rel, finalized_at:$now }' \
    <<<"$json" 2>/dev/null)"
  [[ -n "$out" ]] || return 0
  local tmp="$resdir/.$id.tmp"
  printf '%s' "$out" > "$tmp" && mv -f "$tmp" "$resdir/$id.json"
  # dieta 2026-08-30: hardlink quando os dois moram no mesmo fs (em prod são volumes
  # DIFERENTES — contests × run — e o ln falha: cai no cp de sempre)
  ln -f "$resdir/$id.json" "$RESULTSDIR/$id.json" 2>/dev/null \
    || cp -f "$resdir/$id.json" "$RESULTSDIR/$id.json" 2>/dev/null || true
}

# testrun_finalize <result-json> : resultado de um TEST-RUN de autoria (contest sentinela
# _testrun, enfileirado por /problems/test-run). Funde no registro run/testrun/<id>.json e
# salva o report.html — NUNCA toca history/metrics/placar (não é submissão de ninguém).
testrun_finalize() {
  local json="$1" id reg dir="${TESTRUN_DIR:-$RUNDIR/testrun}"
  id="$(jq -r '.id // empty' <<<"$json")"
  [[ "$id" =~ ^[a-f0-9]{32}$ ]] || { log "testrun: id inválido"; return 1; }
  reg="$dir/$id.json"
  [[ -s "$reg" ]] || { log "testrun: registro ausente id=$id — resultado descartado"; return 1; }
  mkdir -p "$dir/r" 2>/dev/null
  local hb; hb="$(jq -r '.report_html_b64 // empty' <<<"$json")"
  local hasrep=false
  if [[ -n "$hb" ]] && printf '%s' "$hb" | base64 -d > "$dir/r/$id.html" 2>/dev/null \
     && [[ -s "$dir/r/$id.html" ]]; then hasrep=true; else rm -f "$dir/r/$id.html"; fi
  # merge resultado→registro por ARQUIVO (o vetor tests pode ser grande — nunca argv)
  local rf tmp; rf="$(mktemp)"; tmp="$reg.tmp.$$"
  jq -c 'del(.report_html_b64)' <<<"$json" > "$rf" 2>/dev/null
  if ( umask 077; jq -c --slurpfile r "$rf" --argjson now "$EPOCHSECONDS" --argjson rep "$hasrep" \
        '. + ($r[0] // {} | del(.id, .contest, .login))
         + {status:"done", finished_at:$now, report:$rep}' "$reg" > "$tmp" 2>/dev/null ) \
     && [[ -s "$tmp" ]]; then
    mv -f "$tmp" "$reg"
  else rm -f "$tmp"; log "testrun: merge falhou id=$id"; fi
  rm -f "$rf"
  log "testrun concluído id=$id verdict=$(jq -r '.verdict // "?"' <<<"$json")"
}

# ingest_result <result-json> : finaliza um julgamento vindo do worker (modelo pull).
# Único escritor do history. Herda tempo/login/prob/lang/epoch da linha provisória.
ingest_result() {
  local json="$1"
  local id contest host verdict h_login h_prob h_lang tempo sub_epoch line hist
  # UMA extração p/ todos os campos escalares (Maratona 29/08: eram ~8 jq POR RESULT — cada
  # um re-parseia o JSON INTEIRO, report_html_b64 incluso — e o daemon afundou a ~20 ops/min
  # com o spool crescendo na prova; a classe é a mesma do "1 jq por id" do summary). O b64
  # vem por último e o read o toma como resto; \x01 nunca ocorre nos campos (verdict é
  # single-line por construção).
  local _ext j_prob j_lang hb_all
  _ext="$(jq -j '[ (.id // ""), (.contest // ""), (.host // ""), (.verdict // "Judge Error"),
                   (.verdict_canon // ""), (.login // ""), (.problem_id // ""),
                   ((.lang // "")|ascii_upcase), (.report_html_b64 // "") ]
                 | join("\u0001")' <<<"$json")"
  local vcanon j_login
  IFS=$'\x01' read -r id contest host verdict vcanon j_login j_prob j_lang hb_all <<<"$_ext"
  # TEST-RUN de autoria: desvia ANTES de qualquer contest/history (sentinela _testrun)
  if [[ "$contest" == "_testrun" ]]; then testrun_finalize "$json"; return $?; fi
  [[ -n "$verdict" ]] || verdict="Judge Error"
  # canônico (sem score) p/ casar o auto-veredicto; fallback: tira o sufixo ,Np do verdict.
  [[ -n "$vcanon" ]] || vcanon="${verdict%%,*}"
  valid_contest_id "$contest" || { log "result: contest inválido"; return 1; }
  [[ -n "$id" ]] || { log "result: sem id"; return 1; }
  local cdir="$CONTESTSDIR/$contest"
  line="$(hist_line_by_id "$contest" "$j_login" "$id")"
  IFS=: read -r tempo h_login h_prob h_lang _ sub_epoch _ <<<"$line"
  [[ -n "$h_login" ]] || h_login="$j_login"
  [[ -n "$h_prob"  ]] || h_prob="$j_prob"
  [[ -n "$h_lang"  ]] || h_lang="$j_lang"
  [[ -n "$sub_epoch" ]] || sub_epoch="$EPOCHSECONDS"
  [[ -n "$tempo" ]] || tempo="$sub_epoch"
  # MODO VEREDICTO MANUAL: segura o veredicto computado p/ revisão de 2 juízes (não finaliza).
  if should_hold "$contest" "$h_login" "$h_prob" "$h_lang" "$verdict" "$vcanon"; then
    write_report_gz "$hb_all" "$(report_out_path "$contest" "$h_login" "$h_prob" "$id")"
    write_review_item "$contest" "$id" "$h_login" "$h_prob" "$h_lang" "$sub_epoch" "$verdict"
    [[ -n "$host" ]] && q_done "$host" "$id"
    log "veredicto SEGURADO p/ revisão id=$id contest=$contest verdict=$verdict"
    return 0
  fi
  record_verdict "$contest" "$h_login" "$tempo" "$h_prob" "$h_lang" "$verdict" "$sub_epoch" "$id"
  write_report_gz "$hb_all" "$(report_out_path "$contest" "$h_login" "$h_prob" "$id")"
  write_result_json "$contest" "$id" "$h_login" "$h_prob" "$json"
  [[ -n "$host" ]] && q_done "$host" "$id"
  schedule_score_rebuild "$contest"
  log "result ingerido id=$id contest=$contest verdict=$verdict"
  return 0
}

# ---------------------------------------------------------------------------
# process_spool_file <abs-path-do-arquivo-de-spool>
# Retorna 0 se processou (e moveu p/ done), 1 se pulou.
# ---------------------------------------------------------------------------
process_spool_file() {
  local f="$1"
  local base; base="${f##*/}"

  # higiene: ignora dotfiles e temporários ".in.*" (escrita atômica do submit.sh)
  case "$base" in
    .*|*.tmp|.in.*) return 1 ;;
  esac
  [[ -f "$f" ]] || return 1

  # Nome: <contest>:<epoch>:<id>:<login>:<comando>:<problemid>:<FILETYPE>
  # comando ∈ {submit, rejulgar}. Lemos os dados de verdade do JSON (conteúdo).
  local comando _b1 _b2 _b3 _b4
  IFS=: read -r _b1 _b2 _b3 _b4 comando _ <<<"$base"

  # comando "synctreino": atualização dos problemas do treino (NFS) via update-request.
  # O arquivo de spool é vazio; tratamos antes de tentar ler JSON.
  if [[ "$comando" == synctreino ]]; then
    local sycontest; sycontest="$(cut -d: -f1 <<<"$base")"
    upd_request "${TREINO_REPO:-}" "${sycontest:-treino}" "synctreino" >/dev/null
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    log "synctreino -> update-request (repo='${TREINO_REPO:-todos}')"
    return 0
  fi

  # comando "rejulgar": o arquivo de spool é VAZIO (só marcador). Reconstruímos a submissão
  # original (metadados do history + fonte arquivada) e RE-JULGAMOS, atualizando a MESMA linha
  # (match por :<id>). Sem isto o rejulgar não fazia NADA (JSON vazio -> descartado).
  local json
  if [[ "$comando" == rejulgar ]]; then
    local rc rid rlogin; rc="$(cut -d: -f1 <<<"$base")"; rid="$(cut -d: -f3 <<<"$base")"; rlogin="$(cut -d: -f4 <<<"$base")"
    if ! valid_contest_id "$rc"; then log "rejulgar: contest inválido em $base"; mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null; return 1; fi
    local rline; rline="$(hist_line_by_id "$rc" "$rlogin" "$rid")"
    if [[ -z "$rline" ]]; then log "rejulgar: $rid não está no history de $rc"; clog "$rc" rejulgar-falhou "id=$rid motivo=sem-history"; mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null; return 1; fi
    local r_tempo r_login r_prob r_lang r_sub
    IFS=: read -r r_tempo r_login r_prob r_lang _ r_sub _ <<<"$rline"
    local r_llang r_src r_b64=""
    r_llang="$(printf '%s' "$r_lang" | tr '[:upper:]' '[:lower:]')"
    r_src="$(user_dir "$rc" "$r_login")/submissions/$rid.${r_llang:-txt}"
    [[ -f "$r_src" ]] && r_b64="$(base64 -w0 < "$r_src" 2>/dev/null)"
    if [[ -z "$r_b64" ]]; then log "rejulgar: fonte ausente p/ $rid ($r_src)"; clog "$rc" rejulgar-falhou "id=$rid motivo=sem-fonte src=$r_src"; mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null; return 1; fi
    # provisório "Not Answered Yet" -> aparece como PENDENTE na Situação enquanto re-julga
    record_provisional "$rc" "$r_login" "$r_tempo" "$r_prob" "$r_lang" "$r_sub" "$rid"
    local _rbf; _rbf="$(mktemp)"; printf '%s' "$r_b64" > "$_rbf"   # nunca por argv (ARG_MAX)
    json="$(jq -cn --arg c "$rc" --arg l "$r_login" --arg p "$r_prob" --arg lang "$r_lang" \
      --rawfile b "$_rbf" --arg fn "solution.${r_llang:-txt}" --argjson t "${r_sub:-$EPOCHSECONDS}" --arg id "$rid" \
      '{contest:$c, login:$l, problem_id:$p, filename:$fn, code_b64:$b, lang:$lang, time:$t, id:$id}')"
    rm -f "$_rbf"
    comando=submit   # daqui em diante: trata como submit (enfileira/julga + troca a linha :id)
  else
    # JSON do conteúdo (submit/result normais)
    json="$(cat "$f" 2>/dev/null)"
    if ! jq -e . >/dev/null 2>&1 <<<"$json"; then
      log "JSON inválido/vazio em $base — descartado (cmd=$comando)"
      clog "$(cut -d: -f1 <<<"$base")" spool-descartado "base=$base cmd=$comando motivo=json-invalido-ou-vazio"
      # SUBMIT nunca morre mudo: o aluno está vendo "Not Answered Yet" — os metadados estão no
      # NOME do arquivo, então a linha vira Judge Error (não penaliza; ele reenvia). Foi o
      # descarte silencioso que deixou 6 submissões pendentes p/ sempre em 2026-08-19.
      if [[ "$comando" == submit ]]; then
        local d_c d_ep d_id d_login d_prob d_ft
        IFS=: read -r d_c d_ep d_id d_login _ d_prob d_ft <<<"$base"
        if valid_contest_id "$d_c" && [[ -n "$d_id" && -n "$d_login" ]]; then
          record_verdict "$d_c" "$d_login" "${d_ep:-$EPOCHSECONDS}" "$d_prob" "$d_ft" "Judge Error" "${d_ep:-$EPOCHSECONDS}" "$d_id"
          touch "$CONTESTSDIR/$d_c/var/.score-dirty" 2>/dev/null   # invalida o cache de pendentes
          schedule_score_rebuild "$d_c"
          clog "$d_c" spool-judge-error "id=$d_id login=$d_login prob=$d_prob (spool corrompido -> Judge Error)"
        fi
      fi
      mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
      return 1
    fi
  fi

  # ---- comando "result": ingestão do veredicto vindo do worker (modelo pull) ----
  if [[ "$comando" == result ]]; then
    ingest_result "$json"
    # done/ guarda o result SEM o report_html_b64 (o mojlog já foi persistido no store do time):
    # com ele, um mês da Maratona eram 72 GB de cópia redundante (2026-09-16). Ninguém relê o
    # conteúdo de done/ — só existência/contagem/mtime.
    if jq -c 'del(.report_html_b64)' "$f" > "$SPOOLDONEDIR/.$base.tmp" 2>/dev/null; then
      mv -f "$SPOOLDONEDIR/.$base.tmp" "$SPOOLDONEDIR/$base" 2>/dev/null && rm -f "$f"
    else rm -f "$SPOOLDONEDIR/.$base.tmp"; mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null; fi
    return 0
  fi

  # ---- comando "setverdict": aplica o veredicto manual decidido (2 juízes / juiz-chefe) ----
  if [[ "$comando" == setverdict ]]; then
    consume_setverdict "$json"
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    return 0
  fi

  local contest login problem filename code_b64 lang id
  # UMA extração (era 6 jq re-parseando o JSON inteiro — fonte b64 inclusa — por submissão;
  # ver o comentário-irmão no ingest_result). b64 por último = resto do read.
  local _sext
  _sext="$(jq -j '[ (.contest // ""), (.login // ""), (.problem_id // ""),
                    (.filename // ""), (.lang // ""), (.code_b64 // "") ]
                  | join("\u0001")' <<<"$json")"
  IFS=$'\x01' read -r contest login problem filename lang code_b64 <<<"$_sext"
  id="$(     jq -r '.id         // empty' <<<"$json")"

  # fallback: se o JSON não trouxe algo, deriva do nome do arquivo de spool.
  [[ -z "$contest" ]] && contest="$(cut -d: -f1 <<<"$base")"
  [[ -z "$id"      ]] && id="$(     cut -d: -f3 <<<"$base")"
  [[ -z "$login"   ]] && login="$(  cut -d: -f4 <<<"$base")"
  [[ -z "$problem" ]] && problem="$(cut -d: -f6 <<<"$base")"
  [[ -z "$lang"    ]] && lang="$(   cut -d: -f7 <<<"$base")"

  if ! valid_contest_id "$contest"; then
    log "contest inválido '$contest' em $base — descartado"
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    return 1
  fi
  if [[ -z "$id" || -z "$login" || -z "$problem" ]]; then
    log "campos faltando (id/login/problem) em $base — descartado"
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    return 1
  fi

  local cdir="$CONTESTSDIR/$contest"
  local _ud; _ud="$(user_dir "$contest" "$login")"
  [[ -d "$_ud/submissions" && -d "$_ud/mojlog" && -d "$_ud/results" ]] \
    || mkdir -p "$_ud/submissions" "$_ud/mojlog" "$_ud/results" 2>/dev/null

  log "julgando $base (contest=$contest login=$login prob=$problem lang=$lang id=$id cmd=${comando:-submit})"

  # ---- carrega do conf: CONTEST_START (tempo), CONTEST_PRIORITY/CONTEST_JUDGES (fila pull).
  # (source seguro: já validamos contest; o conf é confiável no deploy.) As vars CONTEST_END/
  # CONTEST_TYPE/MOJCONTESTSERVERS ficam declaradas local só p/ o source não vazá-las global.
  local CONTEST_START="" CONTEST_END="" CONTEST_TYPE="" MOJCONTESTSERVERS="" CONTEST_PRIORITY="" CONTEST_JUDGES="" VERDICT_RULE=""
  if [[ -r "$cdir/conf" ]]; then
    # shellcheck source=/dev/null
    source "$cdir/conf" 2>/dev/null || true
  fi

  # ---- INTAKE (modo fila): enfileira p/ o escalonador in-daemon (pull) ----------
  # Em vez de julgar agora (bloqueante), enfileira na banda de prioridade; um worker
  # puxa no heartbeat. O resultado volta depois pelo comando "result".
  if [[ "$comando" == submit ]] && queue_mode_for "$contest"; then
    intake_enqueue "$json" "$contest" "$id" "$login" "$problem" "$lang" "$filename" "$code_b64"
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    log "enfileirado (queue, prio=${CONTEST_PRIORITY:-lista-publica}) $base"
    return 0
  fi

  # ---- (2) chama o juiz ----------------------------------------------------
  # Diz ao gateway onde gravar o report.html auto-contido (servido pela API em
  # mojlog/*<id>*). Backends que não produzem report ignoram esta variável.
  export JUDGE_REPORT_OUT="$(report_out_path "$contest" "$login" "$problem" "$id")"
  mkdir -p "$(dirname "$JUDGE_REPORT_OUT")" 2>/dev/null
  local verdict
  verdict="$(judge_run "$contest" "$problem" "$lang" "$code_b64" "${filename:-solution}")"
  [[ -z "$verdict" ]] && verdict="Judge Error (empty verdict)"
  log "veredicto p/ id=$id: $verdict"
  # erros de juiz (pacote ausente, sandbox, sem servidor...) vão p/ o log DO CONTEST,
  # p/ o admin identificar o problema na aba Auditoria.
  case "$verdict" in
    "Judge Error"*|"No_Servers"*) clog "$contest" judge-error "id=$id login=$login prob=$problem lang=$lang verdict=$verdict" ;;
  esac

  # tempo (campo 1 do history): minutos/segundos desde o início do contest, como
  # no julgador legado. Sem CONTEST_START, usa o epoch (igual ao submit.sh).
  local sub_epoch tempo
  sub_epoch="$(jq -r '.time // empty' <<<"$json")"
  [[ -z "$sub_epoch" ]] && sub_epoch="$(cut -d: -f2 <<<"$base")"
  if [[ -n "${CONTEST_START:-}" && "$CONTEST_START" =~ ^[0-9]+$ && "$sub_epoch" =~ ^[0-9]+$ ]]; then
    tempo=$(( sub_epoch - CONTEST_START ))
  else
    tempo="$sub_epoch"
  fi

  # MODO VEREDICTO MANUAL (caminho inline/legacy): segura p/ revisão de 2 juízes.
  # Sem JSON de resultado aqui: o canônico sai do próprio veredicto (corta o sufixo ,Np).
  if should_hold "$contest" "$login" "$problem" "$lang" "$verdict" "${verdict%%,*}"; then
    archive_source "$contest" "$id" "$login" "$problem" "$lang" "$code_b64"   # fonte p/ os juízes verem
    write_review_item "$contest" "$id" "$login" "$problem" "$lang" "$sub_epoch" "$verdict"
    mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
    log "veredicto SEGURADO p/ revisão (inline) id=$id contest=$contest verdict=$verdict"
    return 0
  fi

  # ---- (3) finaliza no history (troca a provisória :<id> pela definitiva) ----
  # users/<login>/history (login implícito) + metrics.json.
  record_verdict "$contest" "$login" "$tempo" "$problem" "$lang" "$verdict" "$sub_epoch" "$id"

  # ---- (4b) results/<id>.json do sidecar estruturado (dev = prod: alimenta o resumo) --------
  local metaf="$cdir/mojlog/$id-$login-$problem.meta.json"
  if [[ -f "$metaf" ]]; then
    local rjson
    rjson="$(jq -c --arg id "$id" --arg c "$contest" --arg p "$problem" --arg l "$login" \
      --arg lang "$lang" --arg v "$verdict" \
      '. + {id:$id, contest:$c, problem_id:$p, login:$l, lang:$lang, verdict:$v, host:"inline"}' \
      "$metaf" 2>/dev/null)"
    [[ -n "$rjson" ]] && write_result_json "$contest" "$id" "$login" "$problem" "$rjson"
    rm -f "$metaf"
  fi

  # ---- (5) arquiva a fonte decodificada (ramo store-v2 x legado em archive_source) ----
  archive_source "$contest" "$id" "$login" "$problem" "$lang" "$code_b64"

  # ---- (6) recalcula placar (COALESCIDO — ver schedule_score_rebuild) -------
  schedule_score_rebuild "$contest"

  # ---- (7) arquiva o arquivo de spool --------------------------------------
  mv -f "$f" "$SPOOLDONEDIR/$base" 2>/dev/null
  log "concluído $base -> $SPOOLDONEDIR/"
  return 0
}

# ---------------------------------------------------------------------------
# Modos de execução
# ---------------------------------------------------------------------------

# pega o "próximo" arquivo elegível do MEU spool (ignora dotfiles/.in.*/.tmp e DIRETÓRIOS —
# com shards, os s<k>/ moram dentro da raiz e não podem travar a varredura do worker 0).
# Worker 0 com K>1: arquivo da raiz que pertence a outro shard é ROTEADO aqui mesmo (1 mv)
# e a varredura segue — o dono o pega no giro dele.
next_spool_file() {
  local f b k
  for f in "$MY_SPOOL"/*; do
    [[ -f "$f" ]] || continue
    b="${f##*/}"          # dieta 2026-08-30: era $(basename) — 1 fork+exec POR ARQUIVO
    case "$b" in .*|*.tmp|.in.*) continue ;; esac
    if (( ${JUDGED_SHARDS:-1} > 1 )) && [[ "${JUDGED_SHARD:-0}" == 0 ]]; then
      k="$(route_root_file "$f")"
      [[ "$k" == 0 ]] || continue   # era de outro shard: já foi movido
    fi
    printf '%s\n' "$f"
    return 0
  done
  return 1
}

# --drain: processa tudo que já está no spool e sai.
drain_spool() {
  local f processed=0
  while f="$(next_spool_file)"; do
    process_spool_file "$f" && ((processed++))
    # se process pulou (retornou 1) sem mover, evita loop infinito:
    [[ -e "$f" ]] && case "$(basename "$f")" in .*|*.tmp|.in.*) ;; *) ! [[ -e "$f" ]] || break ;; esac
  done
  log "drain: $processed arquivo(s) processado(s)"
}

# ===== RECONCILIADOR de pendência velha ====================================================
# Nada no pipeline pode ficar "Not Answered Yet" para sempre: se um job se perdeu (spool
# corrompido de antes do fail-closed, juiz que morreu com o job, bug futuro), ALGUÉM tem de
# notar. A cada RECONCILE_EVERY_S (600), para cada contest com pendência (count_pending>0,
# que é cacheado e barato), toda linha pendente mais velha que PENDING_TTL_MIN (15) e sem
# rastro vivo em spool/ | queue/ | assigned/ é resolvida:
#   - fonte arquivada existe  -> re-enfileira UMA vez (marcador rejulgar; a 2ª expiração do
#                                MESMO id não insiste — vira Judge Error);
#   - sem fonte               -> Judge Error direto (o aluno reenvia).
# Tudo vai p/ o clog do contest — o log conta a história (incidente 2026-08-19: 6 presas mudas).
: "${PENDING_TTL_MIN:=15}"
: "${RECONCILE_EVERY_S:=600}"
_RECONCILE_LAST=0
_recon_tried_dir="$RUNDIR/.reconciled"   # ids já re-enfileirados (1 tentativa por id)

# --- GC do spool JÁ PROCESSADO ---------------------------------------------------------------
# O `submissions-done/` guarda o job depois de processado — com a FONTE dentro e, nos `result`,
# o relatório inteiro em base64. Nunca era limpo: em 24/08/2026 eram **7,4 GB** em 6.789
# arquivos, o mais antigo de 12 de ABRIL (37 passavam de 50 MB; o maior tinha 200 MB).
# É evidência de incidente — foi lendo isto que se explicou a fila travada de julho —, então a
# varredura é preguiçosa, no molde do `run/testrun/`. Retenção: 30 → **7 dias** (2026-09-16: com
# 30 dias e o report dentro do result, agosto deixou 76 GB em done/; hoje o result entra SEM o
# report, e 7 dias bastam p/ a evidência de incidente). `SPOOL_DONE_KEEP_DAYS=0` desliga.
# Apaga só o que JÁ SAIU do pipeline: nunca toca em $SPOOLDIR.
: "${SPOOL_DONE_KEEP_DAYS:=7}"
: "${SPOOL_GC_EVERY_S:=3600}"
_SPOOL_GC_LAST=0

spool_done_gc() {
  local now="$EPOCHSECONDS" n
  [[ "${JUDGED_SHARD:-0}" == 0 || -z "${JUDGED_SHARD:-}" ]] || return 0   # done/ é compartilhado: 1 GC basta
  (( SPOOL_DONE_KEEP_DAYS > 0 )) || return 0
  (( now - _SPOOL_GC_LAST >= SPOOL_GC_EVERY_S )) || return 0
  _SPOOL_GC_LAST="$now"
  [[ -d "$SPOOLDONEDIR" ]] || return 0
  # um `find` só: imprime um ponto por arquivo removido e o `wc -c` os conta (contar por linhas
  # seria frágil — nome de spool não tem \n, mas o ponto não depende disso).
  n="$(find "$SPOOLDONEDIR" -maxdepth 1 -type f -mtime "+$SPOOL_DONE_KEEP_DAYS" \
        -printf . -delete 2>/dev/null | wc -c)"
  n="${n//[^0-9]/}"
  (( ${n:-0} > 0 )) && log "spool-gc: removidos $n arquivo(s) de submissions-done/ com mais de ${SPOOL_DONE_KEEP_DAYS}d"
  # o log diário do embrulho do jq (lib/jq-safe.sh: run/jq-errors/AAAA-MM-DD.log) guarda 30 dias
  [[ -d "$RUNDIR/jq-errors" ]] && find "$RUNDIR/jq-errors" -maxdepth 1 -type f -name '*.log' -mtime +30 -delete 2>/dev/null
  return 0
}

# --- AQUECIMENTO AUTOMÁTICO antes do início (TCP 2026, 03/10/2026) -------------------------------------
# A oficial começou com juízes FRIOS (problema que um juiz nunca calibrou espera a calibração na 1ª submissão) e o
# organizador não achou o botão. ~WARM_LEAD_S antes do CONTEST_START (default 15 min) o shard 0 dispara o
# bin/warm-judges.sh (o MESMO núcleo do botão, jw_warm) UMA vez por início (carimbo var/.warm-prestart = o epoch
# do início; rodada nova = início novo = aquece de novo). SÓ contest de PROVA (CONTEST_PRIORITY prova/super). Custo: UM `grep` sobre todos os confs a cada
# WARM_SWEEP_EVERY_S — nunca um processo por contest (a lição do reconciliador). AUTO_WARM_JUDGES=0 desliga.
: "${WARM_LEAD_S:=900}"
: "${WARM_SWEEP_EVERY_S:=120}"
_WARM_LAST=0
WARM_SH="$SERVER_DIR/bin/warm-judges.sh"
# _warm_priority_ok <c> — o contest é PROVA (CONTEST_PRIORITY prova ou super)? Leitura BUILTIN do conf, como o
# contest_is_demo (o daemon não carrega o common.sh); ausente = lista-publica = não.
_warm_priority_ok() {
  local f="$CONTESTSDIR/$1/conf" line v=""
  [[ -r "$f" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == CONTEST_PRIORITY=* ]] && { v="${line#CONTEST_PRIORITY=}"; v="${v//[\'\"]/}"; }
  done < "$f"
  [[ "$v" == prova || "$v" == super ]]
}
prestart_warm_sweep() {
  [[ "${AUTO_WARM_JUDGES:-1}" == 0 ]] && return 0
  [[ "${JUDGED_SHARD:-0}" == 0 && -f "$WARM_SH" ]] || return 0
  local now="$EPOCHSECONDS" line f c v st
  (( now - _WARM_LAST >= WARM_SWEEP_EVERY_S )) || return 0
  _WARM_LAST="$now"
  while IFS= read -r line; do
    f="${line%%:CONTEST_START=*}"; v="${line#*:CONTEST_START=}"; v="${v//[^0-9]/}"
    [[ -n "$v" ]] || continue
    (( v > now && v - now <= WARM_LEAD_S )) || continue
    c="${f%/conf}"; c="${c##*/}"
    valid_contest_id "$c" || continue
    # o placar COMPLETO montado ANTES da largada (15/10/2026, ensaio de 800 times): sem ele o 1º build
    # acontece no segundo do início, com todos pedindo o placar — e sem cache não há o que servir (ver
    # score_build_bg na common.sh). Vale p/ todo contest que começa em breve, DEMO e lista inclusive.
    if [[ ! -s "$CONTESTSDIR/$c/var/placar.txt" ]]; then
      if [[ -n "${_WARM_SYNC:-}" ]]; then bash "$SCORE_BUILD" "$c" </dev/null >/dev/null 2>&1   # --prestart-warm
      else schedule_score_rebuild "$c"; fi
    fi
    st=""; [[ -f "$CONTESTSDIR/$c/var/.warm-prestart" ]] && read -r st < "$CONTESTSDIR/$c/var/.warm-prestart"
    [[ "$st" == "$v" ]] && continue
    contest_is_demo "$c" && continue
    # SÓ PROVA (decisão do Ribas, 03/10/2026): lista de aula fica com o botão — dez listas às 8h mandariam uma
    # calibração por par juiz×problema de todas elas às 7h45, cada uma ocupando um slot
    _warm_priority_ok "$c" || continue
    mkdir -p "$CONTESTSDIR/$c/var" 2>/dev/null
    printf '%s\n' "$v" > "$CONTESTSDIR/$c/var/.warm-prestart" 2>/dev/null || continue
    log "aquecimento automático: $c começa em $(( (v - now) / 60 )) min — aquecendo os juízes"
    if [[ -n "${_WARM_SYNC:-}" ]]; then bash "$WARM_SH" "$c" auto-inicio </dev/null >>"$RUNDIR/warm-judges.log" 2>&1
    else ( bash "$WARM_SH" "$c" auto-inicio </dev/null >>"$RUNDIR/warm-judges.log" 2>&1 & ) 2>/dev/null; fi
  done < <(grep -H -m1 '^CONTEST_START=' "$CONTESTSDIR"/*/conf 2>/dev/null)
}

# --- TRAVA DE SEDE: reivindicação vencida sai do run/site-lock (29/10/2026) ---------------------------------------
# Vencida não prende ninguém (sl_check e o porteiro a ignoram); ela fica SITE_LOCK_KEEP_EXPIRED_S (7 dias) p/ o painel
# mostrar o balanço da prova e depois sai. Shard 0, um `find` a cada SITE_LOCK_SWEEP_EVERY_S (o lock é o do IP).
: "${SITE_LOCK_SWEEP_EVERY_S:=600}"
_SL_SWEEP_LAST=0
site_lock_sweep() {
  [[ "${JUDGED_SHARD:-0}" == 0 && -d "$RUNDIR/site-lock" ]] || return 0
  (( EPOCHSECONDS - _SL_SWEEP_LAST >= SITE_LOCK_SWEEP_EVERY_S )) || return 0
  _SL_SWEEP_LAST="$EPOCHSECONDS"
  local n; n="$(sl_sweep 2>/dev/null)"; n="${n//[^0-9]/}"
  (( ${n:-0} > 0 )) && log "trava de sede: $n arquivo(s) com reivindicação vencida limpo(s)"
  return 0
}

# _recon_pending <c> -> _RPN (nº de pendentes do contest), pela MESMA regra de cache do count_pending
# (lib/users.sh: var/.pending-count vale enquanto var/.score-dirty não for mais novo), mas por builtins:
# cache válido = um `read`; sem users/ = 0; só o cache sujo/ausente paga o count_pending (que o refaz).
_recon_pending() {
  local c="$1" cache="$CONTESTSDIR/$1/var/.pending-count" v=""
  _RPN=0
  [[ -d "$CONTESTSDIR/$c/users" ]] || return 0
  if [[ -f "$cache" && ! "$CONTESTSDIR/$c/var/.score-dirty" -nt "$cache" ]]; then
    read -r v < "$cache" 2>/dev/null || true
  else
    v="$(count_pending "$c" 2>/dev/null)"
  fi
  v="${v//[^0-9]/}"; _RPN="${v:-0}"
}

reconcile_stale_pending() {
  local now="$EPOCHSECONDS"
  (( now - _RECONCILE_LAST >= RECONCILE_EVERY_S )) || return 0
  _RECONCILE_LAST="$now"
  mkdir -p "$_recon_tried_dir" 2>/dev/null
  local cdir c n
  for cdir in "$CONTESTSDIR"/*/; do
    c="${cdir%/}"; c="${c##*/}"
    valid_contest_id "$c" || continue
    # contest de DEMONSTRAÇÃO: o `/contest/admin/seed` cria pendente DE PROPÓSITO (`verdicts.
    # pending`) — é a célula "?" que quem desenvolve telão precisa para testar o freeze. Sem esta
    # linha o reconciliador os varria 15 min depois (49 viraram Judge Error no zz-seed-teste em
    # 24/08) e o cliente ficava testando contra um placar que muda sozinho. Não há o que
    # reconciliar aqui: submissão sintética nunca teve job no pipeline.
    # "tem pendente?" SEM PROCESSO quando o cache de pendentes vale (o caso de quase todos): eram um
    # subshell + `cat` POR CONTEST — 1.517 contests × 2 shards a cada 10 min = ~27 s com o daemon a 110%,
    # o "judged a 1 núcleo" das coletas do TCP 2026 (03/10/2026). Só recalcula (count_pending) com o cache
    # sujo/ausente; e o DEMO (lê o conf inteiro) só p/ quem tem pendente.
    _recon_pending "$c"
    (( _RPN > 0 )) || continue
    contest_is_demo "$c" && continue
    local hf login line tempo prob lang se id age
    for hf in "$cdir"users/*/history; do
      [[ -f "$hf" ]] || continue
      login="${hf%/history}"; login="${login##*/}"
      # com shards, cada worker reconcilia SÓ os próprios logins (senão dois workers
      # re-enfileirariam/carimbariam o mesmo pendente — corrida no history)
      if (( ${JUDGED_SHARDS:-1} > 1 )); then
        [[ "$(shard_of_login "$login")" == "${JUDGED_SHARD:-0}" ]] || continue
      fi
      grep -qE ':(Not Answered Yet|On queue|on queue|Running|running):' "$hf" 2>/dev/null || continue
      while IFS= read -r line; do
        # campos SEGUROS da linha (verdict pode conter ':'): 1=tempo 2=prob 3=lang NF-1=se NF=id
        IFS=$'\x01' read -r tempo prob lang se id \
          <<<"$(awk -F: '{printf "%s\x01%s\x01%s\x01%s\x01%s", $1, $2, $3, $(NF-1), $NF}' <<<"$line")"
        [[ -n "$id" && "$se" =~ ^[0-9]+$ ]] || continue
        age=$(( now - se ))
        (( age > PENDING_TTL_MIN * 60 )) || continue
        # rastro vivo? (spool de entrada, fila do cluster, assigned de algum juiz — OU a fila
        # de REVISÃO: em MANUAL_VERDICT o veredicto computado fica SEGURADO em review/<id>.json
        # esperando voto humano, e o history segue pendente DE PROPÓSITO. Sem esta guarda o
        # reconciliador re-julgava a run segurada e aos 30 min carimbava Judge Error por cima
        # de submissão perfeitamente julgada — aconteceu no warmup da Maratona, 29/08, minutos
        # antes da prova. Revisão não tem idade máxima: quem decide é o juiz.)
        if compgen -G "$SPOOLDIR/*:$id:*" >/dev/null 2>&1 \
           || compgen -G "$SPOOLDIR/s*/*:$id:*" >/dev/null 2>&1 \
           || compgen -G "$QUEUEDIR/*/*_$id.json" >/dev/null 2>&1 \
           || compgen -G "$ASSIGNEDDIR/*/*_$id.json" >/dev/null 2>&1 \
           || [[ -f "$CONTESTSDIR/$c/review/$id.json" ]]; then
          continue
        fi
        local llang src; llang="$(printf '%s' "$lang" | tr '[:upper:]' '[:lower:]')"
        src="$(user_dir "$c" "$login")/submissions/$id.${llang:-txt}"
        if [[ -s "$src" && ! -e "$_recon_tried_dir/$id" ]]; then
          : > "$_recon_tried_dir/$id"
          : > "$MY_SPOOL/$c:$se:$id:$login:rejulgar:$prob:$lang"   # login é MEU ⇒ meu spool
          log "reconciler: pendente ${age}s sem rastro — re-enfileirado id=$id ($c/$login)"
          clog "$c" pendente-reenfileirado "id=$id login=$login prob=$prob idade=${age}s"
        else
          record_verdict "$c" "$login" "$tempo" "$prob" "$lang" "Judge Error" "$se" "$id"
          touch "$CONTESTSDIR/$c/var/.score-dirty" 2>/dev/null   # invalida o cache de pendentes
          schedule_score_rebuild "$c"
          log "reconciler: pendente ${age}s irrecuperável — Judge Error id=$id ($c/$login)"
          clog "$c" pendente-judge-error "id=$id login=$login prob=$prob idade=${age}s fonte=$([[ -s $src ]] && echo re-tentada || echo ausente)"
        fi
      done < <(grep -E ':(Not Answered Yet|On queue|on queue|Running|running):' "$hf" 2>/dev/null)
    done
  done
}

# loop principal: inotify (push) com fallback p/ polling.
# HISTÓRICO: até 03/09/2026 era DRENA-então-ESPERA-UM-evento (inotifywait SEM -m, um exec por
# giro). Medido em produção: ~15% das submissões E ~15% dos results esperavam o re-drain de
# 30 s — o `.in.*` do escritor atômico (cp) acordava o laço, o dreno não achava nada elegível,
# e o `mv` final caía no buraco entre o fim do dreno e o novo exec do inotifywait. Era o "piso
# de 30 s" do veredicto (p50 33 s com juiz de 9 s).
# AGORA: UM inotifywait -m PERSISTENTE (coproc) alimenta um pipe; o laço drena e depois faz
# `read -t` no pipe. Evento que chega DURANTE o dreno fica no pipe — nada se perde; o timeout
# (WATCH_REDRAIN_SECS, agora 10 s) é só rede de segurança (escritor noutro namespace, watcher
# morto). Se o inotifywait morrer (EOF no pipe), é re-sobe com 1 s de backoff.
# heartbeat: a API precisa saber que o daemon está vivo, mas o `pgrep` dela NÃO enxerga este
# processo quando ela roda em OUTRO container (PID namespace separado — que é justamente o
# deploy recomendado: moj-api + moj-judged). Batemos num arquivo do $RUNDIR (volume
# compartilhado) a cada giro do laço; quem lê é o daemon_judged_alive() do lib/common.sh.
: "${JUDGED_ALIVE_FILE:=$RUNDIR/judged.alive}"
: "${WATCH_REDRAIN_SECS:=10}"
# com shards: TODO worker bate o alive global (qualquer um vivo = daemon vivo p/ a API) e o
# próprio judged.alive.s<k> — é o que permite alertar shard morto individualmente.
beat(){
  : > "$JUDGED_ALIVE_FILE" 2>/dev/null || true
  [[ -n "${JUDGED_SHARD:-}" ]] && { : > "$JUDGED_ALIVE_FILE.s$JUDGED_SHARD" 2>/dev/null || true; }
}

# watcher persistente: coproc com inotifywait -m; INW_FD = ponta de leitura; INW_PID é do bash
# (ele o APAGA — e fecha os fds — quando colhe o coproc morto; por isso toda referência é
# ${INW_PID:-}). Não fechamos fd algum "à mão": redirect que falha num `exec` ENCERRA o shell
# em silêncio (foi assim que a 1ª versão morria ao re-subir o watcher).
INW_FD=""
inw_start() {
  local _p="${INW_PID:-}"
  [[ -n "$_p" ]] && { kill "$_p" 2>/dev/null; wait "$_p" 2>/dev/null; }
  coproc INW { exec inotifywait -m -q -e create -e moved_to --format '%f' "$MY_SPOOL" 2>/dev/null; }
  INW_FD="${INW[0]}"
  return 0
}
# inw_wait: espera UM evento (ou o re-drain) e esvazia os que já estão no pipe. rc 0 = evento
# ou timeout (drena de novo); rc 1 = watcher morreu (re-subir).
inw_wait() {
  local ev rc
  [[ -n "${INW_PID:-}" ]] || return 1          # o bash já colheu o coproc: morreu
  IFS= read -r -t "$WATCH_REDRAIN_SECS" -u "$INW_FD" ev 2>/dev/null; rc=$?
  if (( rc == 0 )); then
    # rajada: consome o que já está no pipe — o dreno que vem a seguir vê TODOS os arquivos
    while IFS= read -r -t 0.01 -u "$INW_FD" ev 2>/dev/null; do :; done
    return 0
  fi
  (( rc > 128 )) && return 0          # timeout: re-drain de segurança
  return 1                            # EOF/fd fechado: inotifywait caiu
}

watch_loop() {
  local f
  beat
  if command -v inotifywait >/dev/null 2>&1; then
    log "watch: inotifywait -m persistente em $MY_SPOOL (shard ${JUDGED_SHARD:-0}/${JUDGED_SHARDS:-1}; re-drena a cada ${WATCH_REDRAIN_SECS}s)"
    inw_start
    while true; do
      beat
      # beat POR ARQUIVO: um dreno de backlog longo (Maratona 29/08: 2.000+ no spool) passava
      # minutos sem voltar ao topo do laço e o judged.alive envelhecia — alerta falso de
      # "daemon caído" com ele trabalhando no limite.
      while f="$(next_spool_file)"; do beat; process_spool_file "$f" || break; done
      reconcile_stale_pending
      spool_done_gc
      prestart_warm_sweep
      site_lock_sweep
      if (( ${JUDGED_SHARDS:-1} > 1 )) && [[ "${JUDGED_SHARD:-0}" == 0 ]]; then sweep_orphan_shards; fi
      if ! inw_wait; then
        log "watch: inotifywait terminou — re-subindo em 1s (o re-drain segurou a fila)"
        sleep 1; inw_start
      fi
    done
  else
    log "watch: inotifywait AUSENTE — fallback p/ polling (1s)"
    while true; do
      beat
      while f="$(next_spool_file)"; do process_spool_file "$f" || break; done
      reconcile_stale_pending
      spool_done_gc
      prestart_warm_sweep
      site_lock_sweep
      if (( ${JUDGED_SHARDS:-1} > 1 )) && [[ "${JUDGED_SHARD:-0}" == 0 ]]; then sweep_orphan_shards; fi
      sleep 1
    done
  fi
}

# espera (até timeout) por um arquivo elegível, p/ o modo --once em testes.
wait_for_one() {
  local timeout="${ONCE_TIMEOUT:-30}" waited=0 f
  while (( waited < timeout )); do
    if f="$(next_spool_file)"; then printf '%s\n' "$f"; return 0; fi
    sleep 0.2
    waited="$(awk -v w="$waited" 'BEGIN{print w+1}')"
  done
  return 1
}

# SUPERVISOR (JUDGED_SHARDS=K>1 sem JUDGED_SHARD): spawna os K workers com o MESMO modo e
# propaga TERM/INT. Um worker que morre é re-spawnado (backoff 5 s) — shard parado = fatia
# de usuários sem veredicto, que é pior que daemon caído inteiro (o alerta global não vê).
# Em --drain/--once/--reconcile os filhos rodam a tarefa e o supervisor espera todos.
supervise_shards() {
  local mode="${1:-}" k pids=()
  log "supervisor: ${JUDGED_SHARDS} shards (modo ${mode:---watch})"
  trap 'kill "${pids[@]}" 2>/dev/null; wait; exit 0' TERM INT
  if [[ -z "$mode" || "$mode" == --watch || "$mode" == --daemon ]]; then
    while true; do
      pids=()
      for (( k=0; k<JUDGED_SHARDS; k++ )); do
        JUDGED_SHARD="$k" bash "$0" "$mode" & pids+=($!)
      done
      wait -n 2>/dev/null   # um worker caiu: derruba os irmãos e re-spawna o conjunto
      log "supervisor: worker de shard morreu — reiniciando o conjunto em 5s"
      kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null
      sleep 5
    done
  else
    for (( k=0; k<JUDGED_SHARDS; k++ )); do
      JUDGED_SHARD="$k" bash "$0" "$mode" & pids+=($!)
    done
    wait
  fi
}

main() {
  if (( ${JUDGED_SHARDS:-1} > 1 )) && [[ -z "${JUDGED_SHARD:-}" ]]; then
    case "${1:-}" in ""|--watch|--daemon|--drain|--once|--reconcile) supervise_shards "${1:-}"; exit 0;; esac
  fi
  case "${1:-}" in
    --once)
      log "modo --once: processa 1 arquivo e sai (SPOOLDIR=$SPOOLDIR, backend=$JUDGE_BACKEND)"
      local f
      if f="$(next_spool_file)" || f="$(wait_for_one)"; then
        process_spool_file "$f"
        exit $?
      fi
      log "--once: nenhum arquivo no spool"
      exit 1
      ;;
    --drain)
      drain_spool
      exit 0
      ;;
    --reconcile)
      # roda o reconciliador de pendência velha UMA vez e sai (operação/testes)
      _RECONCILE_LAST=-999999
      reconcile_stale_pending
      exit 0
      ;;
    --prestart-warm)
      # a varredura do aquecimento automático antes do início UMA vez e sai (operação/testes; SÍNCRONA — no laço
      # do daemon o aquecimento vai destacado, aqui quem chamou espera o resultado)
      _WARM_LAST=-999999; _WARM_SYNC=1
      prestart_warm_sweep
      exit 0
      ;;
    --site-lock-sweep)
      # a varredura das reivindicações vencidas da trava de sede UMA vez e sai (operação/testes)
      _SL_SWEEP_LAST=-999999
      site_lock_sweep
      exit 0
      ;;
    --gc)
      # limpa o spool processado UMA vez e sai (operação/testes). `--gc-dry` só LISTA.
      _SPOOL_GC_LAST=-999999
      spool_done_gc
      exit 0
      ;;
    --gc-dry)
      # o que o --gc apagaria, sem apagar (é o que se olha antes da primeira limpeza)
      find "$SPOOLDONEDIR" -maxdepth 1 -type f -mtime "+${SPOOL_DONE_KEEP_DAYS:-30}" \
        -printf '%TY-%Tm-%Td  %10s  %f\n' 2>/dev/null | sort | tail -20
      printf 'total: %s arquivo(s), %s\n' \
        "$(find "$SPOOLDONEDIR" -maxdepth 1 -type f -mtime "+${SPOOL_DONE_KEEP_DAYS:-30}" 2>/dev/null | wc -l)" \
        "$(find "$SPOOLDONEDIR" -maxdepth 1 -type f -mtime "+${SPOOL_DONE_KEEP_DAYS:-30}" -printf '%s\n' 2>/dev/null | awk '{s+=$1} END{printf "%.1f GB", s/1073741824}')"
      exit 0
      ;;
    ""|--watch|--daemon)
      watch_loop
      ;;
    -h|--help)
      grep -E '^# (Uso|  bash)' "$0" | sed 's/^# //'
      exit 0
      ;;
    *)
      echo "argumento desconhecido: $1 (use --once|--drain|--reconcile|--watch)" >&2
      exit 2
      ;;
  esac
}

main "$@"
