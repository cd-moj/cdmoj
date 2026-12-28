# GET/POST /contest/admin/settings?contest=<id>  (admin DO contest)
# GET  -> configurações editáveis do contest.
# POST -> atualiza só os campos presentes no body (cada um validado) + auditoria.
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"
is_admin || fail 403 "Apenas o admin do contest" "admin_required"
source "$_LIBDIR/contest-create.sh"
source "$_LIBDIR/contest-gate.sh"

if [[ "${REQUEST_METHOD:-GET}" == GET ]]; then
  CONTEST_NAME=""; CONTEST_START=0; CONTEST_END=0; LOGIN_START_TIME=""; LOGIN_ENABLED=""; CONTEST_TZ=""
  FREEZE_TIME=""; LOCALE=""; SHOWLOG=""; SHOWEDITOR=""; LOGIN_UA_SUBSTRING=""; SCORE_ANON=""; SHOWTL=""; LANGUAGES=""; SCORE_FULL_USERS=""; BACKUP=""; PRINT=""; MANUAL_VERDICT=""; SECRET=""; CONTEST_JUDGES=""; BALLOONS_DURING_FREEZE=""; SCORE_BALLOON_STYLE=""; VERDICT_RULE=""; PRINT_FORMAT=""
  PENALTY_MINUTES=""; PENALTY_VERDICTS="__unset"; GUEST_NUMBERING=""; STATEMENT_LANGS=""; CONTEST_PRIORITY=""
  load_contest_conf "$contest"
  source "$_LIBDIR/contest-statement.sh"
  langs_json='[]'; [[ -n "$LANGUAGES" ]] && langs_json="$(printf '%s\n' $LANGUAGES | grep -v '^$' | jq -R . | jq -cs .)"
  jdg_json='[]'; [[ -n "$CONTEST_JUDGES" ]] && jdg_json="$(printf '%s\n' $CONTEST_JUDGES | grep -v '^$' | jq -R . | jq -cs .)"
  sfu_json='[]'; [[ -n "$SCORE_FULL_USERS" ]] && sfu_json="$(printf '%s\n' $SCORE_FULL_USERS | grep -v '^$' | jq -R . | jq -cs .)"
  # penalidade ICPC: default (var ausente) = 20 min / PENALTY_CODES_DEFAULT; '' = lista vazia
  [[ "$PENALTY_MINUTES" =~ ^[0-9]+$ ]] || PENALTY_MINUTES=20
  [[ "$PENALTY_VERDICTS" == "__unset" ]] && PENALTY_VERDICTS="$PENALTY_CODES_DEFAULT"
  pvd_json="$(jq -cn --arg pv "$PENALTY_VERDICTS" '$pv|split(" ")|map(select(length>0))')"
  # quantos balões a regra do freeze já suprimiu (o admin precisa VER isso antes de decidir)
  source "$_LIBDIR/print.sh"; BLN_FROZEN="$(pr_balloons_frozen_count "$contest")"
  BLN_FROZEN="${BLN_FROZEN//[^0-9]/}"; BLN_FROZEN="${BLN_FROZEN:-0}"
  ok_json '{name:$nm, start:$st, end:$en, login_start:$ls, login_enabled:$le, freeze:$fz, locale:$loc, locale_set:$locset, tz:$tz,
            show_log:$sl, show_editor:$se, login_ua_substring:$ua, score_anon:$sa,
            show_tl:$stl, languages:$langs, judges:$jdg, score_full_users:$sfu, allow_backup:$ab, allow_print:$ap, manual_verdict:$mv,
            secret:$sec, mode:$mode, penalty_minutes:$pm, penalty_verdicts:$pvd, review_judges:$rj,
            balloons_during_freeze:$bdf, balloons_frozen:$bfz, balloon_style:$bsty, verdict_rule:$vrule, print_format:$pfmt, modules:$mods,
            freeze_release_at:$fra, guest_numbering:$gnum, statement_langs:$slangs, statement_langs_mode:$smode, default_statement_lang:$sdef,
            priority:(if $prio == "" then "lista-publica" else $prio end), priority_set:($prio != ""), priority_locked:($prio == "super")}' \
    --arg prio "$CONTEST_PRIORITY" \
    --arg smode "$(cs_mode "$contest")" \
    --argjson slangs "$(jq -cn --arg s "$(cs_norm "$STATEMENT_LANGS")" '$s|split(" ")')" \
    --arg sdef "$(cs_default "$contest" "$(cs_norm "$STATEMENT_LANGS")")" \
    --argjson gnum "$([[ "$GUEST_NUMBERING" == 1 ]] && echo true || echo false)" \
    --argjson fra "$(freeze_release_at "$contest")" \
    --argjson mods "$(mod_list_json "$contest")" \
    --arg bsty "$([[ "$SCORE_BALLOON_STYLE" == fill ]] && echo fill || echo icon)" \
    --arg vrule "$([[ "$VERDICT_RULE" == first ]] && echo first || echo worst)" \
    --arg pfmt "$([[ "$PRINT_FORMAT" == html ]] && echo html || echo pdf)" \
    --argjson bdf "$([[ "$BALLOONS_DURING_FREEZE" == 1 ]] && echo true || echo false)" \
    --argjson bfz "$BLN_FROZEN" \
    --arg mode "$(contest_score_mode "$contest")" \
    --argjson pm "$PENALTY_MINUTES" --argjson pvd "$pvd_json" \
    --argjson rj "$([[ "${REVIEW_JUDGES:-}" =~ ^[1-5]$ ]] && echo "$REVIEW_JUDGES" || echo 2)" \
    --arg nm "$CONTEST_NAME" --argjson st "${CONTEST_START:-0}" --argjson en "${CONTEST_END:-0}" \
    --argjson ls "${LOGIN_START_TIME:-0}" --argjson fz "${FREEZE_TIME:-0}" --arg loc "${LOCALE:-pt}" --argjson locset "$([[ -n "$LOCALE" ]] && echo true || echo false)" \
    --arg tz "$(contest_tz "$contest")" \
    --argjson le "$([[ "$LOGIN_ENABLED" == n ]] && echo false || echo true)" \
    --argjson sl "$([[ "$(showlog_effective "$contest")" == 0 ]] && echo false || echo true)" \
    --argjson se "$([[ "$SHOWEDITOR" == 0 ]] && echo false || echo true)" \
    --arg ua "$LOGIN_UA_SUBSTRING" \
    --argjson sa "$([[ "$SCORE_ANON" == 1 ]] && echo true || echo false)" \
    --argjson stl "$([[ "$SHOWTL" == 0 ]] && echo false || echo true)" \
    --argjson langs "$langs_json" --argjson jdg "$jdg_json" --argjson sfu "$sfu_json" \
    --argjson ab "$([[ "$BACKUP" == 0 ]] && echo false || echo true)" \
    --argjson ap "$([[ "$PRINT" == 0 ]] && echo false || echo true)" \
    --argjson mv "$([[ "$MANUAL_VERDICT" == 1 ]] && echo true || echo false)" \
    --argjson sec "$([[ "$SECRET" == 1 ]] && echo true || echo false)"
  exit 0
fi

require_method POST
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
declare -a CH AUD
has(){ jq -e "has(\"$1\")" >/dev/null 2>&1 <<<"$body"; }
# só grava (e só AUDITA) o que MUDA: o formulário manda tudo a cada Salvar e a auditoria marcava toda chave como
# mudada — não dava p/ saber o que alguém de fato trocou (auditoria do painel, 03/10/2026). conf_value devolve o
# valor como o `source` o vê (sem o escape do %q); valor `$'…'` (não-ASCII) não compara e é regravado, como antes.
# O audit leva o valor ANTERIOR (`CHAVE=antes→depois`; `—` = não estava no conf); a resposta (`changed`) segue só o novo.
setvar(){ local _old; _old="$(conf_value "$contest" "$1")"
  [[ "$_old" == "$2" ]] && grep -q "^$1=" "$CONTESTSDIR/$contest/conf" 2>/dev/null && return 0
  grep -q "^$1=" "$CONTESTSDIR/$contest/conf" 2>/dev/null || _old="—"
  cc_set_conf_var "$contest" "$1" "$2"; CH+=("$1=$2"); AUD+=("$1=${_old}→$2"); }
delvar(){ grep -q "^$1=" "$CONTESTSDIR/$contest/conf" 2>/dev/null || return 0
  local _old; _old="$(conf_value "$contest" "$1")"
  cc_del_conf_var "$contest" "$1"; CH+=("$1=padrao"); AUD+=("$1=${_old}→padrao"); }

# o módulo `esqueletos` EXIGE o editor embutido (lib/esqueletos.sh): desligar o editor com ele ligado é
# recusado ANTES de qualquer gravação (um 409 no meio deixaria o conf pela metade). A condição ESPELHA o
# `bset` abaixo — qualquer valor que não seja `true` desliga (string "false", 0, null…), não só o booleano.
if jq -e 'has("show_editor") and ((.show_editor | tostring) != "true")' >/dev/null 2>&1 <<<"$body" && mod_on "$contest" esqueletos; then
  fail 409 "O módulo Esqueletos de código está ligado e precisa do editor embutido: desligue o módulo antes (Central › Módulos)" "module_needs_editor"
fi

# --- VALIDAÇÃO de TUDO antes da 1ª gravação (auditoria do painel, 03/10/2026) -------------------------------
# O POST gravava campo a campo e validava no meio: um 422/409 tardio (fuso digitado errado, freeze travado) deixava
# gravados prioridade, nome, início, fim e idioma, perdia o resto e não auditava nada. Aqui só se CONFERE; as
# gravações abaixo repetem as mesmas regras (que, conferidas, não falham mais).
if has name; then v="$(jq -r '.name' <<<"$body")"; { [[ -n "$v" ]] && (( ${#v} <= 160 )); } || fail 422 "nome inválido" "name_invalid"; fi
for k in start end login_start freeze; do
  has "$k" || continue
  v="$(jq -r ".$k" <<<"$body")"; [[ "$v" =~ ^[0-9]+$ ]] || fail 422 "$k inválido" "int_invalid"
  [[ "$k" == freeze ]] && freeze_change_guard "$contest" "$v"
done
# a janela que VAI ficar no conf (o que veio + o que já está lá) termina depois de começar, como na criação e nas rodadas. Só quando ela
# muda: contest antigo com a janela torta segue podendo salvar o resto. Fim 0 = sem fim definido (contest-gate.sh)
if has start || has end; then
  jq -e --arg s "$(conf_value "$contest" CONTEST_START)" --arg e "$(conf_value "$contest" CONTEST_END)" '[$s, $e | tonumber? // null] as [$s0, $e0]
    | (if has("start") then .start | tonumber else $s0 end) as $s1 | (if has("end") then .end | tonumber else $e0 end) as $e1
    | $s1 == null or $e1 == null or $e1 == 0 or $e1 > $s1 or ($s1 == $s0 and $e1 == $e0)' >/dev/null 2>&1 <<<"$body" || fail 422 "o fim deve ser depois do início" "end_before_start"
fi
if has locale; then v="$(jq -r '.locale // ""' <<<"$body")"; [[ -z "$v" ]] || contest_locale_ok "$v" || fail 422 "locale inválido (pt, en ou es)" "locale_invalid"; fi
if has tz; then v="$(jq -r '.tz // ""' <<<"$body")"; [[ -z "$v" || "$v" == null ]] || tz_canon "$v" >/dev/null || fail 422 "fuso horário desconhecido (ex.: America/Santiago)" "tz_invalid"; fi
if has balloon_style; then [[ "$(jq -r '.balloon_style' <<<"$body")" =~ ^(icon|fill)$ ]] || fail 422 "balloon_style inválido (icon|fill)" "balloon_style_invalid"; fi
if has verdict_rule; then [[ "$(jq -r '.verdict_rule' <<<"$body")" =~ ^(first|worst)$ ]] || fail 422 "verdict_rule inválido (first|worst)" "verdict_rule_invalid"; fi
if has print_format; then [[ "$(jq -r '.print_format' <<<"$body")" =~ ^(pdf|html)$ ]] || fail 422 "print_format inválido (pdf|html)" "print_format_invalid"; fi
if has login_ua_substring; then v="$(jq -r '.login_ua_substring' <<<"$body")"; (( ${#v} <= 200 )) || fail 422 "substring muito longa" "ua_long"; fi
if has judges; then [[ "$(jq -r '(.judges // []) | map(select(type=="string") | select(test("^[A-Za-z0-9._-]+$"))) | join(" ")' <<<"$body")" == *..* ]] && fail 422 "hostname inválido" "judges_invalid"; fi
if has penalty_minutes; then v="$(jq -r '.penalty_minutes' <<<"$body")"; { [[ "$v" =~ ^[0-9]+$ ]] && (( v <= 100000 )); } || fail 422 "penalty_minutes inválido" "penalty_minutes_invalid"; fi
if has review_judges; then [[ "$(jq -r '.review_judges' <<<"$body")" =~ ^[1-5]$ ]] || fail 422 "review_judges inválido (1..5)" "review_judges_invalid"; fi
if has penalty_verdicts; then penalty_codes_normalize "$(jq -c '.penalty_verdicts' <<<"$body")" >/dev/null || fail 422 "penalty_verdicts inválido (use wa/tle/mle/rte/ce)" "penalty_verdicts_invalid"; fi

# PRIORIDADE no julgamento (lib/contest-create.sh cc_set_priority, 01/10/2026): o admin do contest escolhe entre
# lista-publica / lista-privada / prova. Super é do SUPER-ADMIN do treino (Painel do treino › Contests): aqui ela
# nunca é dada e, se o contest já está em Super, ninguém daqui a tira. Conferido ANTES de qualquer gravação;
# mudança vai à auditoria do contest e à trilha central do treino.
if has priority; then
  _prio="$(jq -r '.priority // ""' <<<"$body")"
  cc_priority_ok "$_prio" || fail 422 "Prioridade inválida (lista-publica, lista-privada ou prova)" "priority_invalid"
  _pnow="$(conf_value "$contest" CONTEST_PRIORITY)"; _pnow="${_pnow//\\/}"
  if [[ "$_pnow" == super && "$_prio" != super ]]; then
    fail 403 "Este contest tem prioridade Super, dada pelo super-admin do treino — só ele a muda (Painel do treino › Contests)" "priority_locked"
  fi
  [[ "$_prio" == super && "$_pnow" != super ]] && \
    fail 403 "A prioridade Super é exclusiva do super-admin do treino (Painel do treino › Contests)" "priority_forbidden"
  cc_set_priority "$contest" "$_prio" regras || fail 500 "Falha ao gravar a prioridade" "priority_write"
  (( CC_PRIO_CHANGED )) && { CH+=("CONTEST_PRIORITY=$_prio"); AUD+=("CONTEST_PRIORITY=${_pnow:-—}→$_prio"); }
fi

# fotografia do que invalida metrics/placar (freeze e penalidade) ANTES de gravar: se mudar,
# o rebuild no fim é FORÇADO via score_kick_rebuild — o gatilho passivo "conf mais novo que
# var/.metrics-stamp" perde p/ um build EM VOO, que termina depois desta escrita e carimba
# tudo "fresco" com metrics pré-mudança (corrida de mtime, Maratona 29/08).
score_snap(){ printf '%s:%s:%s' "$(conf_value "$contest" FREEZE_TIME)" \
  "$(conf_value "$contest" PENALTY_MINUTES)" "$(conf_value "$contest" PENALTY_VERDICTS)"; }
SCORE_WAS="$(score_snap)"

if has name; then v="$(jq -r '.name' <<<"$body")"; { [[ -n "$v" ]] && (( ${#v} <= 160 )); } || fail 422 "nome inválido" "name_invalid"; setvar CONTEST_NAME "$v"; fi
for pair in start:CONTEST_START end:CONTEST_END login_start:LOGIN_START_TIME freeze:FREEZE_TIME; do
  k="${pair%%:*}"; var="${pair#*:}"
  has "$k" && { v="$(jq -r ".$k" <<<"$body")"; [[ "$v" =~ ^[0-9]+$ ]] || fail 422 "$k inválido" "int_invalid"
    # freeze -> 0 = DESCONGELAR (cerimônia, Central), ou freeze em vigor empurrado p/ o futuro:
    # só a partir do fim geral + 1 min (lib/contest-gate.sh, comparação numérica)
    [[ "$k" == freeze ]] && freeze_change_guard "$contest" "$v"
    # login_start 0 = APAGAR a abertura própria (o login volta a abrir no início da rodada). Antes, esvaziar
    # o campo na tela não mandava a chave e a abertura velha ficava (TCP 2026: 10:50 da oficial no warmup)
    if [[ "$k" == login_start && "$v" == 0 ]]; then
      [[ -n "$(conf_value "$contest" LOGIN_START_TIME)" ]] && delvar LOGIN_START_TIME
      continue
    fi
    setvar "$var" "$v"; }
done
# idioma VAZIO = automático (a interface segue o navegador de cada um): apaga o LOCALE
has locale && { v="$(jq -r '.locale // ""' <<<"$body")"; if [[ -z "$v" ]]; then delvar LOCALE
  else contest_locale_ok "$v" || fail 422 "locale inválido (pt, en ou es)" "locale_invalid"; setvar LOCALE "$v"; fi; }
# FUSO da prova: governa TODA hora que o servidor escreve p/ gente sobre este contest (DM do
# convite, checklist pré-prova, caderno, relatório). Vazio = volta ao padrão da instalação
# (MOJ_TZ). Validado contra o zoneinfo (tz_canon): nome errado faria o `date` cair mudo em UTC; nome
# ANTIGO (o que o Chrome sugere, ex. America/Buenos_Aires) é aceito e gravado com o nome atual.
if has tz; then
  v="$(jq -r '.tz // ""' <<<"$body")"
  if [[ -z "$v" || "$v" == null ]]; then delvar CONTEST_TZ
  else
    v="$(tz_canon "$v")" || fail 422 "fuso horário desconhecido (ex.: America/Santiago)" "tz_invalid"
    setvar CONTEST_TZ "$v"
  fi
fi

# estado do veredicto manual ANTES de gravar: desligar com a fila cheia deixava as sobras
# seguradas p/ sempre (o juiz comum não consegue mais votar) — ver a varredura no fim.
MV_WAS=0; grep -qE '^MANUAL_VERDICT=1?\b' "$CONTESTSDIR/$contest/conf" 2>/dev/null && MV_WAS=1
# idem p/ a entrega de balão no freeze: LIGAR precisa soltar o que já ficou retido (varredura no fim)
BDF_WAS=0; grep -qE '^BALLOONS_DURING_FREEZE=1?\b' "$CONTESTSDIR/$contest/conf" 2>/dev/null && BDF_WAS=1

bset(){ # <jsonkey> <VAR> <on-value-p/-positivos>
  has "$1" || return 0
  local on; on="$(jq -r ".$1" <<<"$body")"
  if [[ "$on" == true ]]; then
    # SHOWLOG=true grava 1 EXPLÍCITO (não delvar): em modo icpc o default ausente é
    # OCULTO (showlog_effective) — religar precisa ficar registrado no conf.
    case "$2" in SHOWLOG) setvar SHOWLOG 1;; LOGIN_ENABLED|SHOWEDITOR|SHOWTL|BACKUP|PRINT) delvar "$2";; *) setvar "$2" "$3";; esac
  else
    case "$2" in LOGIN_ENABLED) setvar LOGIN_ENABLED n;; SHOWLOG) setvar SHOWLOG 0;; SHOWEDITOR) setvar SHOWEDITOR 0;; SHOWTL) setvar SHOWTL 0;; BACKUP) setvar BACKUP 0;; PRINT) setvar PRINT 0;; *) delvar "$2";; esac
  fi
}
# `show_code` (SHOWCODE) foi REMOVIDO em 2026-09-18: fonte/report/resumo alheios = só juiz/admin. A chave
# é ACEITA E IGNORADA (cliente/CLI antigos mandam o formulário inteiro — 422 quebraria o Salvar) e a
# linha morta sai do conf no primeiro save.
grep -q '^SHOWCODE=' "$CONTESTSDIR/$contest/conf" 2>/dev/null && delvar SHOWCODE
# `allow_late` (ALLOWLATEUSER) foi REMOVIDO em 2026-09-28: era o `adduser` do bot do MOJ antigo e nada o
# lia desde o store por-usuário (o "Permitir auto-cadastro" não fazia nada). Mesmo molde do SHOWCODE:
# a chave é aceita e ignorada, e a linha morta sai do conf no primeiro save.
grep -q '^ALLOWLATEUSER=' "$CONTESTSDIR/$contest/conf" 2>/dev/null && delvar ALLOWLATEUSER
bset score_anon  SCORE_ANON 1
bset login_enabled LOGIN_ENABLED _
bset show_log    SHOWLOG _
bset show_editor SHOWEDITOR _
bset show_tl     SHOWTL _
bset allow_backup BACKUP _
bset allow_print PRINT _
bset manual_verdict MANUAL_VERDICT 1
bset secret      SECRET 1
bset balloons_during_freeze BALLOONS_DURING_FREEZE 1
# convidados (coorte unranked) com NUMERAÇÃO PRÓPRIA no placar (issue #25): a 1ª linha do TXT
# ganha a flag `g` e o JS/relatório numeram os convidados na sequência deles (C1, C2…), sem
# tocar na oficial. Muda o TXT ⇒ rebuild forçado.
GN_WAS="$(conf_value "$contest" GUEST_NUMBERING)"
bset guest_numbering GUEST_NUMBERING 1
if has guest_numbering && [[ "$(conf_value "$contest" GUEST_NUMBERING)" != "$GN_WAS" ]]; then score_kick_rebuild "$contest"; fi
# como o placar pinta a célula resolvida: 'icon' (default, neutro + ponto da cor) | 'fill'
# (cor do balão no fundo + contorno). Ver docs/SCOREBOARD.md.
if has balloon_style; then
  v="$(jq -r '.balloon_style' <<<"$body")"
  [[ "$v" =~ ^(icon|fill)$ ]] || fail 422 "balloon_style inválido (icon|fill)" "balloon_style_invalid"
  if [[ "$v" == fill ]]; then setvar SCORE_BALLOON_STYLE fill; else delvar SCORE_BALLOON_STYLE; fi
fi
# REGRA DO VEREDICTO (09/11/2026): first = o do 1º teste que falhou (exemplos primeiro; o padrão dos contests NOVOS) ·
# worst = o do teste mais grave (o de sempre; a linha sai do conf). Vai no job ao enfileirar (judged/spool-drain) e o
# juiz a aplica — vale para os julgamentos e rejulgamentos DAQUI em diante.
if has verdict_rule; then
  v="$(jq -r '.verdict_rule' <<<"$body")"
  [[ "$v" =~ ^(first|worst)$ ]] || fail 422 "verdict_rule inválido (first|worst)" "verdict_rule_invalid"
  if [[ "$v" == first ]]; then setvar VERDICT_RULE first; else delvar VERDICT_RULE; fi
fi
# FORMATO DA FOLHA (09/11/2026, PROTÓTIPO a medir): html = a estação imprime a folha em HTML no navegador
# (/contest/staff/print-html), sem PDF no servidor; pdf (padrão) = o de sempre (a linha sai do conf).
if has print_format; then
  v="$(jq -r '.print_format' <<<"$body")"
  [[ "$v" =~ ^(pdf|html)$ ]] || fail 422 "print_format inválido (pdf|html)" "print_format_invalid"
  if [[ "$v" == html ]]; then setvar PRINT_FORMAT html; else delvar PRINT_FORMAT; fi
fi

if has login_ua_substring; then
  v="$(jq -r '.login_ua_substring' <<<"$body")"; v="${v//$'\n'/}"
  (( ${#v} <= 200 )) || fail 422 "substring muito longa" "ua_long"
  # o gate legado é do módulo `maquinas`: gravá-lo LIGA o módulo (desligado, a regra não vale — 03/10/2026)
  if [[ -n "$v" ]]; then setvar LOGIN_UA_SUBSTRING "$v"; mod_enable "$contest" maquinas; else delvar LOGIN_UA_SUBSTRING; fi
fi

# whitelist de linguagens do contest (ids canônicos minúsculos, espaço-separados; vazio = todas)
# (grafia antiga canonizada como no web/shared/languages.js LANG_ALIAS: py3/py2→py, cc/cxx/c++/hpp→cpp, h→c…)
if has languages; then
  lj="$(jq -r '{"py3":"py","py2":"py","python":"py","cc":"cpp","cxx":"cpp","c++":"cpp","hpp":"cpp","h":"c","bash":"sh","kts":"kt"} as $A
        | (.languages // []) | map(ascii_downcase | ($A[.] // .)
        | select(test("^[a-z0-9_+.-]+$"))) | unique | join(" ")' <<<"$body")"
  [[ -n "$lj" ]] && setvar LANGUAGES "$lj" || delvar LANGUAGES
fi

# pool de juízes do contest (hostnames do registro, espaço-separados; vazio = todas as
# máquinas). Consumido pelo daemon (allowed_hosts do job) e pelo TL de /contest/problems.
if has judges; then
  jv="$(jq -r '(.judges // []) | map(select(type=="string") | select(test("^[A-Za-z0-9._-]+$"))) | unique | join(" ")' <<<"$body")"
  [[ "$jv" == *..* ]] && fail 422 "hostname inválido" "judges_invalid"
  [[ -n "$jv" ]] && setvar CONTEST_JUDGES "$jv" || delvar CONTEST_JUDGES
fi

# logins que veem o placar COMPLETO (sem freeze) além de .admin/.judge (espaço-separados)
if has score_full_users; then
  su="$(jq -r '(.score_full_users // []) | map(select(test("^[A-Za-z0-9._@#+-]+$"))) | unique | join(" ")' <<<"$body")"
  [[ -n "$su" ]] && setvar SCORE_FULL_USERS "$su" || delvar SCORE_FULL_USERS
fi

# penalidade do placar ICPC (default = var ausente; editar em prova recomputa o placar:
# a mudança entra no score_snap e o fim do handler dispara score_kick_rebuild)
if has penalty_minutes; then
  v="$(jq -r '.penalty_minutes' <<<"$body")"
  { [[ "$v" =~ ^[0-9]+$ ]] && (( v <= 100000 )); } || fail 422 "penalty_minutes inválido" "penalty_minutes_invalid"
  if (( v == 20 )); then delvar PENALTY_MINUTES; else setvar PENALTY_MINUTES "$v"; fi
fi
# nº de juízes que VALIDAM cada veredicto na correção manual (quórum; 1..5, default 2 = ausente)
RJ_WAS="$(conf_value "$contest" REVIEW_JUDGES)"; [[ "$RJ_WAS" =~ ^[1-5]$ ]] || RJ_WAS=2
if has review_judges; then
  v="$(jq -r '.review_judges' <<<"$body")"
  [[ "$v" =~ ^[1-5]$ ]] || fail 422 "review_judges inválido (1..5)" "review_judges_invalid"
  if (( v == 2 )); then delvar REVIEW_JUDGES; else setvar REVIEW_JUDGES "$v"; fi
fi
if has penalty_verdicts; then
  pv="$(penalty_codes_normalize "$(jq -c '.penalty_verdicts' <<<"$body")")" \
    || fail 422 "penalty_verdicts inválido (use wa/tle/mle/rte/ce)" "penalty_verdicts_invalid"
  if [[ "$pv" == "$PENALTY_CODES_DEFAULT" ]]; then delvar PENALTY_VERDICTS; else setvar PENALTY_VERDICTS "$pv"; fi
fi

# DESLIGOU o veredicto manual? As sobras da fila não podem ficar presas: libera com o
# veredicto COMPUTADO o que ninguém contestou (sem voto e sem conflito) — é o que "automático"
# quer dizer. O que tem voto ou está em conflito FICA p/ o juiz-chefe (ali um humano já
# discordou da máquina) e volta na resposta p/ o admin saber que precisa de decisão.
RV_FREED=0; RV_LEFT=0
if [[ "$MV_WAS" == 1 ]] && has manual_verdict && [[ "$(jq -r '.manual_verdict' <<<"$body")" != true ]]; then
  source "$_LIBDIR/review.sh"
  read -r RV_FREED RV_LEFT < <(rv_release_uncontested "$contest" "$SESSION_LOGIN")
  RV_FREED="${RV_FREED//[^0-9]/}"; RV_FREED="${RV_FREED:-0}"
  RV_LEFT="${RV_LEFT//[^0-9]/}"; RV_LEFT="${RV_LEFT:-0}"
  (( RV_FREED > 0 || RV_LEFT > 0 )) && \
    audit_log_to "$contest" review-manual-off "liberadas=$RV_FREED pendentes=$RV_LEFT by=$SESSION_LOGIN"
fi

# LIGOU a entrega de balão durante o freeze? Os que ficaram retidos até agora têm de sair — senão
# a permissão valeria só p/ os ACs seguintes e o mesmo freeze teria dois pesos (time que resolveu
# antes de o admin liberar não ganharia balão; o de depois, sim). Apagar as lápides + o stamp faz
# a próxima abertura da fila materializar todos de uma vez (id determinístico, não duplica).
BLN_FREED=0
if [[ "$BDF_WAS" == 0 ]] && has balloons_during_freeze && [[ "$(jq -r '.balloons_during_freeze' <<<"$body")" == true ]]; then
  source "$_LIBDIR/print.sh"
  BLN_FREED="$(pr_balloons_release_frozen "$contest" "$SESSION_LOGIN")"
  BLN_FREED="${BLN_FREED//[^0-9]/}"; BLN_FREED="${BLN_FREED:-0}"
fi

# BAIXOU o quórum? O que já tem votos unânimes suficientes p/ o quórum novo é liberado agora (senão ficava "acordado"
# sem veredicto emitido, preso — auditoria do painel, 03/10/2026)
RV_AGREED=0
if has review_judges && [[ "$(jq -r '.review_judges' <<<"$body")" =~ ^[1-5]$ ]] && (( $(jq -r '.review_judges' <<<"$body") < RJ_WAS )); then
  source "$_LIBDIR/review.sh"
  RV_AGREED="$(rv_release_agreed "$contest" "quorum")"; RV_AGREED="${RV_AGREED//[^0-9]/}"; RV_AGREED="${RV_AGREED:-0}"
fi

# freeze/penalidade mudaram ⇒ recompute forçado + build destacado (ver o comentário do snap)
if [[ "$(score_snap)" != "$SCORE_WAS" ]]; then
  score_kick_rebuild "$contest"
fi

audit_log_to "$contest" settings "$( ((${#AUD[@]})) && { IFS=,; echo "${AUD[*]}"; } || echo nada )"
ok_json '{saved:true, changed:$c, review_released:($rf + $ra), review_pending:$rl, balloons_released:$bf}' \
  --argjson rf "$RV_FREED" --argjson rl "$RV_LEFT" --argjson bf "$BLN_FREED" --argjson ra "$RV_AGREED" \
  --argjson c "$( ((${#CH[@]})) && printf '%s\n' "${CH[@]}" | jq -R . | jq -cs . || echo '[]')"
