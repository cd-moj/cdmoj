#!/bin/bash
# animeitor-feed.sh [--once] — o ALIMENTADOR do telão: manda à API do Animeitor o RELÓGIO e as
# SUBMISSÕES de cada contest com o alimentador ligado. Doc: docs/ANIMEITOR.md.
#
# POR QUE EXISTE: o servidor do Animeitor não avança o relógio sozinho ("a controller or feeder must
# send updates") e não puxa nada do juiz — quem fala é o MOJ.
#
# DESENHO
#   · UM processo p/ todos os contests (flock em $RUNDIR/animeitor/feed.lock: subir duas vezes é no-op).
#   · FORA do caminho do julgamento: o judged nunca espera a rede do telão. Se o Animeitor cair, a
#     prova não sente — o alimentador recua (1, 2, 4… até 30 s) e retoma sozinho.
#   · Só olha $RUNDIR/animeitor/active/<contest> (marcador do `start` da rota /contest/animeitor/api):
#     nada de varrer 1.500 diretórios de contest por segundo.
#   · por contest, a cada `feed.clock_s` (1 s): PATCH …/time (timeout 3 s; depois do fim o relógio
#     pára, e o envio cai p/ 1 a cada 30 s); a cada `feed.runs_s` (2 s): as runs, SÓ se algum
#     `history` mudou (find -newer carimbo) — e só o delta (lib/animeitor.sh: an_push_runs); a cada
#     60 s: se o roster/regiões/coortes/config mudaram, republica (an_publish é idempotente por hash).
#     Run recusada por `unknown_team` força a republicação na hora.
#   · CONFERÊNCIA (an_verify: o Animeitor tem todas as runs? — sede a sede, pelo runs_secret): durante a
#     prova a cada `feed.verify_s` (300 s); com a prova encerrada p/ TODAS as sedes, a cada 60 s até a
#     conferência FINAL passar (tudo bate e nada pendente = o "validado" do reveleitor) e, depois dela, só
#     quando algum `history` mudar (rejulgamento). Roda DESTACADA (um GET por sede pode levar segundos e o
#     relógio dos outros contests não espera) sob `flock -n` por contest; o que faltar/divergir volta ao
#     delta e a passada de runs seguinte o manda.
#   · 24 h depois do fim da prova o contest sai sozinho (rejulgamento pós-prova ainda corrige runs).
#
# Sobe pelo deploy/moj-entrypoint (laço com respawn; ANIMEITOR_FEED_DISABLE=1 desliga) e, no dev,
# pela unit server/etc/systemd/moj-animeitor-feed.service. `--once` = uma passada (testes).
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_conf="$HERE/../etc/common.conf"; [[ -f "$_conf" ]] && source "$_conf"
[[ -n "${MOJ_WORKROOT:-}" ]] || source "$HERE/../api/v1/lib/workroot.sh"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"
: "${RUNDIR:=$MOJ_WORKROOT/run}"
export CONTESTSDIR RUNDIR
LIB="$HERE/../api/v1/lib"
source "$LIB/common.sh" 2>/dev/null
source "$LIB/cohorts.sh"
source "$LIB/animeitor.sh"

ONCE=0; [[ "${1:-}" == --once ]] && ONCE=1
D="$RUNDIR/animeitor"; ACTIVE="$D/active"; mkdir -p "$ACTIVE"
LOG="$D/feed.log"
log(){ printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG" 2>/dev/null
       [[ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 1048576 ]] && { tail -n 2000 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"; }; return 0; }

exec {LK}>"$D/feed.lock" || exit 1
flock -n "$LK" || { echo "animeitor-feed: já há um alimentador rodando" >&2; exit 0; }

declare -A T_CLOCK=() T_RUNS=() T_CFG=() T_VERIFY=() FAILS=() HOLD=() SIG=() CFG_MT=() C_URL=() C_EV=() C_CK=() C_RN=() C_VF=() FORCE=()
declare -A V_AT=() V_FIN=()     # a última conferência lida (relida só quando o arquivo muda)

# CAMINHO DE CADA SEGUNDO SEM PROCESSO (TCP 2026, 03/10/2026: ~5 jq + stat + find por segundo, relendo arquivos que
# quase nunca mudam). O cache é por CARIMBO: `[[ arquivo -nt carimbo ]]` é builtin; o carimbo (`: >`) também.
_cfg_load(){ # cacheia url/evento/cadência por contest; relê (UM jq) só quando o animeitor.json muda
  local c="$1" f="$CONTESTSDIR/$1/animeitor.json" st="$D/.cfg.$1.stamp" j ev ck rn vf
  [[ -n "${CFG_MT[$c]:-}" && -e "$st" && ! "$f" -nt "$st" ]] && return 0
  : > "$st" 2>/dev/null       # ANTES de ler: o que mudar durante a leitura recarrega na próxima volta
  j="$(an_cfg "$c")"
  IFS=$'\x01' read -r C_URL[$c] ev ck rn vf < <(jq -j '[(.url // ""), (.event // ""), (.feed.clock_s // "" | tostring),
      (.feed.runs_s // "" | tostring), (.feed.verify_s // "" | tostring)] | join("\u0001")' <<<"$j")
  C_EV[$c]="$(an_enc "$ev")"; C_CK[$c]="$ck"; C_RN[$c]="$rn"; C_VF[$c]="$vf"
  [[ "${C_CK[$c]}" =~ ^[0-9]+$ ]] || C_CK[$c]=1; [[ "${C_RN[$c]}" =~ ^[0-9]+$ ]] || C_RN[$c]=2; [[ "${C_VF[$c]}" =~ ^[0-9]+$ ]] || C_VF[$c]=300
  CFG_MT[$c]=1
}

_fail(){ # <c> <onde> <http> <msg> — recuo exponencial (teto 30 s); anota o erro no início da série
  local c="$1" n=$(( ${FAILS[$1]:-0} + 1 )) b; FAILS[$c]=$n
  b=$(( n > 5 ? 30 : (1 << (n - 1)) )); (( b > 30 )) && b=30
  HOLD[$c]=$(( EPOCHSECONDS + b ))
  if (( n == 1 || n % 10 == 0 )); then an_fail_note "$c" "$2" "$3" "$4"; log "$c: $2 falhou (HTTP $3) $4 — recuo ${b}s (série $n)"; fi
}
_ok(){ local c="$1"; if (( ${FAILS[$c]:-0} > 0 )); then log "$c: voltou depois de ${FAILS[$c]} falha(s)"; an_status_set "$c" 'del(.last_error)'; fi; FAILS[$c]=0; HOLD[$c]=0; }

_sig(){ # assinatura BARATA do que a publicação leva: o roster da visão `all` + mtime dos 3 jsons + conta mexida
  local c="$1" d="$CONTESTSDIR/$1" acc=""
  [[ -e "$d/var/animeitor-managed.json" ]] && acc="$(find "$d/users" -mindepth 2 -maxdepth 2 -name account.json -newer "$d/var/animeitor-managed.json" -print -quit 2>/dev/null)"
  { bash "$AN_RUNS_SH" "$c" all --teams 2>/dev/null; stat -c '%n %Y' "$d/regions.json" "$d/cohorts.json" "$d/animeitor.json" 2>/dev/null; printf '%s\n' "${acc:+conta-mexida}"; } | md5sum | cut -c1-32
}

feed_one(){
  local c="$1" d="$CONTESTSDIR/$1" now="$EPOCHSECONDS" st
  [[ -f "$d/conf" ]] || { rm -f "$ACTIVE/$c"; log "$c: contest sumiu — desligado"; return 0; }
  (( now < ${HOLD[$c]:-0} )) && return 0
  _cfg_load "$c"
  an_has_cred "$c" "${C_URL[$c]}" || return 0    # com a URL do cache: sem ela, a chave do MOJ relia o animeitor.json (jq) a cada segundo
  _an_times "$c"
  if (( AN_END > 0 && now > AN_END + 86400 )); then
    rm -f "$ACTIVE/$c"; an_cfg_save "$c" "$(jq -c '.enabled = false' <<<"$(an_cfg "$c")")"
    SESSION_LOGIN=auto-fim audit_log_to "$c" animeitor-feed "stop by=auto-fim motivo=24h_depois_do_fim"   # ação automática vai à trilha
    log "$c: 24 h depois do fim — alimentador desligado sozinho"; return 0
  fi

  # --- relógio --------------------------------------------------------------------------------
  local every="${C_CK[$c]}"; (( AN_END > 0 && now > AN_END )) && every=30      # prova encerrada: o relógio parou
  if (( now - ${T_CLOCK[$c]:-0} >= every )); then
    T_CLOCK[$c]="$now"
    local t=$(( now - AN_START )); (( t > AN_DUR )) && t=$AN_DUR
    printf '{"time_seconds":%d}' "$t" > "$D/$c.time.json"
    st="$(AN_URL="${C_URL[$c]}" AN_TIMEOUT="${AN_CLOCK_TIMEOUT:-3}" an_curl "$c" PATCH "/internal/events/${C_EV[$c]}/time" "$D/$c.time.json")"
    st="${st##*HTTP }"; st="${st%%[^0-9]*}"      # o código da última linha "HTTP <code>" (era tail|awk a cada segundo)
    printf '%s %s %s\n' "$now" "$t" "${st:-000}" > "$d/var/animeitor.clock" 2>/dev/null
    if [[ "$st" == 200 ]]; then _ok "$c"
    elif [[ "$st" == 404 ]]; then
      # o evento SUMIU lá (alguém apagou no console do Animeitor, ou o servidor perdeu o estado): não adianta
      # insistir no relógio — cai no bloco de configuração, que recria o evento (o managed diz que era nosso)
      # (o managed local dizia que tudo estava lá: zera o hash do EVENTO p/ a publicação não pular por "nada mudou")
      _fail "$c" relogio 404 "o evento não existe no Animeitor — republicando"; FORCE[$c]=1
      [[ -s "$d/var/animeitor-managed.json" ]] && jq -c '.event_hash = "" | .contests = {}' "$d/var/animeitor-managed.json" > "$d/var/animeitor-managed.json.tmp" 2>/dev/null \
        && mv -f "$d/var/animeitor-managed.json.tmp" "$d/var/animeitor-managed.json"; rm -f "$d/var/animeitor-sent.tsv" "$d/var/.animeitor-runs.stamp"
    else _fail "$c" relogio "${st:-000}" "o Animeitor não aceitou o relógio"; return 0; fi
  fi

  # --- configuração (roster/placares): a cada 60 s, ou JÁ quando uma run voltou por time desconhecido
  if (( now - ${T_CFG[$c]:-0} >= 60 )) || [[ "${FORCE[$c]:-0}" == 1 ]]; then
    T_CFG[$c]="$now"
    local s; s="$(_sig "$c")"
    if [[ "${SIG[$c]:-}" != "$s" || "${FORCE[$c]:-0}" == 1 ]]; then
      local of="$D/$c.publish.json"
      if an_publish "$c" "$of" 0; then SIG[$c]="$s"; [[ "$(jq -r '[.event.action, (.contests[]?.action)] | map(select(. != "unchanged")) | length' "$of" 2>/dev/null)" != 0 ]] && log "$c: configuração republicada"
      else log "$c: republicação recusada — $(jq -c '{event, erros: [.contests[]? | select(.action == "error") | .name]}' "$of" 2>/dev/null)"; fi
      rm -f "$of"; FORCE[$c]=0
    fi
  fi

  # --- runs: só se algum history mudou desde a última passada -----------------------------------
  if (( now - ${T_RUNS[$c]:-0} >= ${C_RN[$c]} )); then
    T_RUNS[$c]="$now"
    local stamp="$d/var/.animeitor-runs.stamp" changed=1 res
    if [[ -e "$stamp" && "${FORCE_RUNS:-0}" != 1 ]]; then
      changed=0; [[ -n "$(find "$d/users" -mindepth 2 -maxdepth 2 -name history -newer "$stamp" -print -quit 2>/dev/null)" ]] && changed=1
    fi
    if (( changed )); then
      # carimbo ANTES de ler: o que mudar durante a leitura entra na próxima
      touch "$stamp.new" 2>/dev/null
      res="$(AN_URL="${C_URL[$c]}" an_push_runs "$c")"
      if [[ $? -eq 0 ]]; then
        mv -f "$stamp.new" "$stamp" 2>/dev/null
        [[ "$(jq -r '.ignored // 0' <<<"$res")" != 0 ]] && { FORCE[$c]=1; rm -f "$stamp"; }     # roster atrasado: publica e manda de novo
        [[ "$(jq -r '.sent // 0' <<<"$res")" != 0 ]] && log "$c: runs $(jq -c '{sent, added, updated, ignored, removed}' <<<"$res")"
      else
        rm -f "$stamp.new"; _fail "$c" runs "$(jq -r '.http // "000"' <<<"$res" 2>/dev/null)" "$(jq -r '.error // "sem resposta"' <<<"$res" 2>/dev/null)"
      fi
    fi
  fi

  # --- conferência: o Animeitor tem todas as runs? (destacada) ------------------------------------
  (( now >= AN_START )) || return 0                                   # antes do início o serviço responde not_started
  local vfile due=0 vfin=false vat=0
  vfile="$(an_verify_file "$c")"
  if [[ -s "$vfile" ]]; then
    if [[ -z "${V_AT[$c]:-}" || ! -e "$D/.vf.$c.stamp" || "$vfile" -nt "$D/.vf.$c.stamp" ]]; then
      : > "$D/.vf.$c.stamp" 2>/dev/null
      read -r vat vfin < <(jq -r '"\(.at // 0) \(.final == true)"' "$vfile" 2>/dev/null)
      V_AT[$c]="${vat:-0}"; V_FIN[$c]="${vfin:-false}"
    fi
    vat="${V_AT[$c]}"; vfin="${V_FIN[$c]}"
  fi
  [[ "$vat" =~ ^[0-9]+$ ]] || vat=0
  (( ${T_VERIFY[$c]:-0} > vat )) && vat=${T_VERIFY[$c]}
  if (( AN_END == 0 || now < AN_END )); then (( now - vat >= ${C_VF[$c]} )) && due=1
  elif [[ "$vfin" != true ]]; then (( now - vat >= 60 )) && due=1
  else
    # já validada: só de novo se algum history mudou depois da conferência (rejulgamento pós-prova)
    (( now - vat >= 60 )) && [[ -n "$(find "$d/users" -mindepth 2 -maxdepth 2 -name history -newer "$vfile" -print -quit 2>/dev/null)" ]] && due=1
  fi
  (( due )) || return 0
  T_VERIFY[$c]="$now"
  # (redirect FORA do subshell: com ele dentro o filho herdaria os fds do pai — mesma regra do setsid dos handlers)
  # A trava da INSTÂNCIA fecha já no filho: a conferência pode durar mais que o pai (--once, reinício do serviço), e com
  # o descritor herdado o alimentador seguinte achava "já há um rodando" e saía sem mandar nada.
  ( exec {LK}>&-; exec {vl}>"$d/var/.animeitor-verify.lock" || exit 0; flock -n "$vl" || exit 0
    of="$(mktemp)"; AN_URL="${C_URL[$c]}" an_verify "$c" "$of" 1
    v="$(cat "$of" 2>/dev/null)"; rm -f "$of"
    case "$(jq -r .state <<<"$v" 2>/dev/null)" in
      ok)       [[ "$(jq -r .final <<<"$v")" == true ]] && log "$c: conferência FINAL ok — o Animeitor tem as $(jq -r .runs <<<"$v") runs" ;;
      diverge)  log "$c: conferência: $(jq -c '{missing, wrong, extra, repair}' <<<"$v") — reenviando" ;;
      error)    log "$c: conferência falhou — $(jq -r '.error // ""' <<<"$v")" ;;
    esac ) </dev/null >/dev/null 2>&1 &
  return 0
}

log "alimentador no ar (pid $$, once=$ONCE)"
while :; do
  # os contests ligados por GLOB (o `find | sort` eram 2 processos por segundo mesmo sem contest nenhum); o common.sh
  # liga o noglob — desligado só p/ montar a lista
  set +o noglob; _act=("$ACTIVE"/*); set -o noglob
  for _af in "${_act[@]}"; do
    [[ -f "$_af" ]] || continue
    c="${_af##*/}"; valid_id "$c" && feed_one "$c"
  done
  printf '%s\n' "$EPOCHSECONDS" > "$D/feed.alive" 2>/dev/null
  (( ONCE )) && break
  # dorme até a virada do próximo segundo (o relógio do telão anda em passos de 1 s, sem deriva)
  _us="${EPOCHREALTIME#*[.,]}"; _us="${_us:0:6}"; _us=$(( 10#${_us:-0} ))
  _rem=$(( 1000000 - _us )); (( _rem < 50000 )) && _rem=50000
  if (( _rem >= 1000000 )); then sleep 1; else sleep "0.$(printf '%06d' "$_rem")" 2>/dev/null || sleep 1; fi
done
