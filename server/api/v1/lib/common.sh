# lib/common.sh — utilidades base da API MOJ (sourced pelo router e handlers).
# Carrega config e fornece helpers de resposta (CGI), JSON, validação.

set -o noglob   # ids podem conter chars de glob; evita expansão acidental
# o embrulho do jq (ARG_MAX vira arquivo; erro calado vai ao log) — lib/jq-safe.sh, ANTES de qualquer jq
source "${BASH_SOURCE[0]%/*}/jq-safe.sh"

# --- config ---------------------------------------------------------------
if [[ "${BASH_SOURCE[0]}" == /* && "${BASH_SOURCE[0]}" != *"/./"* && "${BASH_SOURCE[0]}" != *"/../"* ]]; then
  _LIBDIR="${BASH_SOURCE[0]%/*}"          # idem: sem dirname nem subshell
else
  _LIBDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
source "$_LIBDIR/workroot.sh"      # MOJ_WORKROOT: a raiz do workspace, pela posição do checkout
source "$_LIBDIR/confine.sh"       # confine/file_mime/img_make: quem abre arquivo de usuário roda preso
: "${MOJ_CONF:=$_LIBDIR/../../../etc/common.conf}"
[[ -f "$MOJ_CONF" ]] && source "$MOJ_CONF"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"
# senhas legíveis (palavra + 4 dígitos): a lista viaja com o código (a imagem copia o mojinho-bot/)
: "${PASSWORD_WORDLIST:=${_LIBDIR%/server/api/v1/lib}/mojinho-bot/palavras-para-senha}"
: "${SESSIONDIR:=$MOJ_WORKROOT/run/sessions}"
: "${SPOOLDIR:=$MOJ_WORKROOT/run/spool/submissions}"
# defaults DERIVADOS do próprio checkout (_LIBDIR = server/api/v1/lib), nunca caminho de dev
# hardcoded: na imagem de produção (/opt/moj/cdmoj) o caminho de dev NÃO EXISTE e o SCOREDIR
# quebrado fazia TODO regen_locked executar script inexistente, mudo (rc engolido) — os caches
# de response-stats/calib-activity/statistics/panorama nunca nasciam e os painéis serviam o
# fallback zerado p/ sempre. Env (imagem/quadlet) continua vencendo o default.
: "${NEWSDIR:=$_LIBDIR/../../../var/news}"
: "${SCOREDIR:=$_LIBDIR/../../../score}"
: "${DEFAULT_SCORE_MODE:=icpc}"
export CONTESTSDIR SCOREDIR   # herdados por sub-processos (ex.: server/score/build.sh)

# --- FUSO: toda hora que o servidor ESCREVE para gente ---------------------
# A imagem é debian-slim sem TZ ⇒ o processo rodava em UTC e TUDO que o servidor imprimia p/
# humano saía 3 h à frente do relógio de Brasília: a DM do convite, o checklist pré-prova, a data
# do caderno, o relatório final. (A web nunca sofreu disso — ela formata no relógio do browser.)
# Epoch não muda: o que muda é só a renderização (date, jq strflocaltime, awk strftime).
: "${MOJ_TZ:=America/Sao_Paulo}"
export TZ="$MOJ_TZ"

# Diretório do zoneinfo que VALIDA nomes de fuso (testes apontam p/ uma árvore falsa).
: "${MOJ_ZONEINFO:=/usr/share/zoneinfo}"
# tz_canon <nome> — ecoa o nome IANA ATUAL do fuso, ou rc 1 se não existe. Aceita o nome ANTIGO
# (`America/Buenos_Aires`, `Asia/Calcutta`, `Europe/Kiev`): o Chrome os usa até no fuso do próprio
# navegador, e a imagem (Debian trixie, sem tzdata-legacy) não tem esses arquivos — o mapa antigo→atual
# vem das linhas `L <atual> <antigo>` do tzdata.zi. Quem grava CONTEST_TZ grava SEMPRE o nome que o
# zoneinfo da imagem tem (o `date` com nome desconhecido cai mudo em UTC).
tz_canon(){
  local v="$1" t
  [[ "$v" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+){0,2}$ ]] || return 1
  [[ -f "$MOJ_ZONEINFO/$v" ]] && { printf '%s' "$v"; return 0; }
  [[ -r "$MOJ_ZONEINFO/tzdata.zi" ]] || return 1
  t="$(awk -v a="$v" '$1 == "L" && $3 == a { print $2; exit }' "$MOJ_ZONEINFO/tzdata.zi" 2>/dev/null)"
  [[ -n "$t" && "$t" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+){0,2}$ && -f "$MOJ_ZONEINFO/$t" ]] || return 1
  printf '%s' "$t"
}
# contest_tz <c> — fuso DO CONTEST (CONTEST_TZ no conf), com fallback p/ o MOJ_TZ.
# Validado contra o zoneinfo: nome inválido faria `date` cair mudo em UTC.
contest_tz(){
  local v; v="$( ( CONTEST_TZ=""; source "$CONTESTSDIR/$1/conf" 2>/dev/null; printf '%s' "${CONTEST_TZ:-}" ) )"
  if [[ -n "$v" && "$v" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+){0,2}$ && -f "$MOJ_ZONEINFO/$v" ]]
    then printf '%s' "$v"; else printf '%s' "$MOJ_TZ"; fi
}
# contest_locale_ok <v> — idioma de INTERFACE que um contest pode fixar (LOCALE do conf). Fonte única dos
# escritores (settings, config, create/duplicate/template): valor fora da lista = 422, nunca descarte mudo.
# (É o eixo da interface; o dos documentos/enunciados é DOC_LANGS/STMT_LANGS, outro.)
CONTEST_LOCALES=(pt en es)
contest_locale_ok(){ [[ "$1" == pt || "$1" == en || "$1" == es ]]; }
# fmt_epoch <epoch> <formato-date> [contest] — data legível no fuso certo (vazio se não for epoch)
fmt_epoch(){
  [[ "$1" =~ ^[0-9]+$ ]] && (( $1 > 0 )) || return 0
  if [[ -n "${3:-}" ]]; then TZ="$(contest_tz "$3")" date -d "@$1" "+$2" 2>/dev/null
  else date -d "@$1" "+$2" 2>/dev/null; fi
}

# --- liveness do daemon de julgamento -------------------------------------
# O `pgrep` só enxerga o judged quando ele roda no MESMO namespace de PID que a API. No deploy
# recomendado (imagem podman) são DOIS containers — moj-api e moj-judged — e a API JAMAIS veria
# o processo: o painel o daria por morto e os alertas gritariam "daemon parado" p/ sempre.
# Por isso o daemon bate um heartbeat em $RUNDIR/judged.alive (que está no volume compartilhado)
# e aqui aceitamos os dois sinais. Fonte única: usada por /index/status e por lib/alerts.sh.
: "${RUNDIR:=$MOJ_WORKROOT/run}"
: "${JUDGED_ALIVE_FILE:=$RUNDIR/judged.alive}"
: "${JUDGED_ALIVE_TTL:=120}"          # s; o daemon re-drena (e bate) a cada WATCH_REDRAIN_SECS=30
: "${JUDGED_PGREP_PAT:=server/daemons/judged.sh}"   # o teste troca por um padrão impossível p/ simular o daemon morto
daemon_judged_alive() {
  pgrep -f "$JUDGED_PGREP_PAT" >/dev/null 2>&1 && return 0
  local m; m="$(stat -c %Y "$JUDGED_ALIVE_FILE" 2>/dev/null)"
  [[ -n "$m" ]] || return 1
  (( EPOCHSECONDS - m <= JUDGED_ALIVE_TTL ))
}

# --- resposta (CGI) -------------------------------------------------------
# CGI: emitimos "Status:" (fcgiwrap/nginx traduzem p/ status HTTP) + Content-Type.
respond() {  # respond <code> <reason> <content-type>
  printf 'Status: %s %s\r\n' "${1:-200}" "${2:-OK}"
  printf 'Content-Type: %s\r\n' "${3:-application/json; charset=utf-8}"
  type cli_headers &>/dev/null && cli_headers   # X-Moj-Cli-* só p/ requisição de CLI (lib/cli-version.sh)
  printf '\r\n'
}
emit_json(){ respond "${1:-200}" "${2:-OK}" "application/json; charset=utf-8"; }
emit_text(){ respond "${1:-200}" "${2:-OK}" "text/plain; charset=utf-8"; }
emit_html(){ respond "${1:-200}" "${2:-OK}" "text/html; charset=utf-8"; }

_reason() {
  case "$1" in
    200) echo OK;; 201) echo Created;; 400) echo "Bad Request";;
    401) echo Unauthorized;; 403) echo Forbidden;; 404) echo "Not Found";;
    405) echo "Method Not Allowed";; 409) echo Conflict;; 413) echo "Payload Too Large";;
    422) echo "Unprocessable Entity";; 429) echo "Too Many Requests";;
    500) echo "Internal Server Error";; 503) echo "Service Unavailable";;
    *) echo Error;;
  esac
}

# fail <http-status> <message> [error-code] — envelope de erro + encerra.
# `_fail_hook <http> <código>`, se o handler o definir, roda UMA vez antes da resposta (o auth/login registra a
# tentativa recusada). Função só existe na requisição que a definiu: o molde roda cada uma num subshell.
# _drain_body — consome o corpo da requisição que o handler NÃO leu. Quando o handler recusa antes do read_body
# (sem login, papel errado, contest fechado) e a bash sai sem ler o stdin, o fcgiwrap troca a resposta por um 502
# opaco ("An error occurred while reading the request"): foram os 24 × 502 do upload de foto do Chile (07/11/2026),
# onde o certo era o 401/403 com o motivo. Limitado ao CONTENT_LENGTH; corpo já lido = stdin em EOF, sai na hora.
# SÓ no processo principal: um `fail` dentro de `$(…)` encerra só o subshell, e o handler ainda vai ler o corpo.
_drain_body() {
  [[ "$BASHPID" == "$$" ]] || return 0
  local n="${CONTENT_LENGTH:-0}"
  [[ "$n" =~ ^[0-9]+$ ]] && (( n > 0 )) || return 0
  case "${REQUEST_METHOD:-}" in POST|PUT|PATCH) head -c "$n" > /dev/null 2>&1 || true ;; esac
}

fail() {
  local code="${1:-400}" msg="$2" ecode="${3:-$1}" x="${FAIL_EXTRA:-}"
  _drain_body
  if [[ -z "${_FAIL_HOOK_RAN:-}" ]] && declare -F _fail_hook >/dev/null; then
    _FAIL_HOOK_RAN=1; _fail_hook "$code" "$ecode" 2>/dev/null || true
  fi
  # CLI ANTIGA (sem marcador no UA, não lê cabeçalho): a dica "rode moj update" vai NA mensagem
  type cli_status_compute &>/dev/null && { cli_status_compute; msg="$msg${CLI_HINT:-}"; }
  # FAIL_EXTRA (objeto JSON, opcional): campos a mais DENTRO de `error` — o 409 stale_rev do editor
  # diz quem mudou e quando. JSON inválido é ignorado (o erro sai assim mesmo).
  if [[ -n "$x" ]]; then jq -e 'type == "object"' >/dev/null 2>&1 <<<"$x" || x='{}'; else x='{}'; fi   # sem extra: nem roda o jq
  emit_json "$code" "$(_reason "$code")"
  jq -cn --arg m "$msg" --arg c "$ecode" --argjson x "$x" '{success:false, error:({message:$m, code:$c} + $x)}'
  exit 0
}

# ok_json <jq-filter> [jq-args...] — envelope de sucesso: {success:true} + (filter)
# ex.: ok_json '{token:$t, name:$n}' --arg t "$UUID" --arg n "$NAME"
#
# MONTA O CORPO ANTES DO CABEÇALHO (arquivo temporário, não variável — corpo grande não
# precisa caber na memória do shell). Antes o `emit_json 200 OK` vinha primeiro e QUALQUER
# falha do jq — o caso real: argumento acima do teto de 128KiB do `--argjson` — virava um
# **200 com corpo vazio**, que o front só sabe reportar como "Resposta inválida do servidor",
# sem rastro em log nenhum. Agora falha vira 500 `build_fail` e o stderr do jq vai para o
# error.log. (Corpo grande NÃO é motivo de falha: use --slurpfile/--rawfile — ver ok_json_slurp.)
ok_json() {
  local filter="$1"; shift
  # O corpo é montado ANTES do cabeçalho (regra da casa: quem emite 200 e só depois roda o jq
  # não tem mais como dizer 500 — falha vira "200 com lista vazia", que o cliente lê como "você
  # não tem nada"). A captura é em VARIÁVEL, não em arquivo: o mktemp+cat+rm custava TRÊS
  # processos em toda resposta da API, e a variável dá a mesma garantia. Corpo grande cabe —
  # o que não pode passar por argv é a ENTRADA do jq (ARG_MAX), e p/ isso existe ok_json_slurp.
  local _b
  _b="$(jq -cn "$@" "{success:true} + ($filter)")" || fail 500 "Falha ao montar a resposta" "build_fail"
  [[ -n "$_b" ]] || fail 500 "Falha ao montar a resposta" "build_fail"
  OK_JSON_BODY="$_b"          # p/ quem quiser guardar a resposta (ver resp_cache_store)
  emit_json 200 OK
  printf '%s\n' "$_b"
}

# ok_json_slurp <jq-filter> <nome> <json-grande> [jq-args...] — igual ao ok_json, mas o valor
# GRANDE entra por --slurpfile (arquivo) em vez de --argjson. O jq tem teto de **128KiB POR
# ARGUMENTO**: todo agregado de N arquivos (pares do jplag, times, clarifications, fila de
# impressão, banco de problemas) passa disso num contest grande e o jq falha. No filtro, o
# valor aparece como $<nome>[0] — o slurpfile entrega um ARRAY de documentos.
# ex.: ok_json_slurp '{teams:$t[0]}' t "$teams"
ok_json_slurp() {
  local filter="$1" name="$2" big="$3"; shift 3
  local _sf; _sf="$(mktemp)" || fail 500 "Falha ao montar a resposta" "build_fail"
  printf '%s' "${big:-null}" > "$_sf"
  ok_json "$filter" --slurpfile "$name" "$_sf" "$@"
  rm -f "$_sf"
}

# --- cache de RESPOSTA (rotas do lote de boot) -----------------------------
# Rotas que todo carregamento de página pede e cujo corpo é o MESMO p/ muita gente. O aluno na
# contagem regressiva aperta F5 em vez de esperar, então este lote é o que decide o pico.
#
# DUAS REGRAS, e as duas são de segurança:
#   1. VARIANTE — se o corpo muda por papel/sessão, o arquivo de cache muda junto (o nome leva a
#      variante). Ignorar isso faz o GET de um juiz vazar p/ um competidor;
#   2. FRESCOR PELAS ENTRADAS — em vez de confiar em alguém lembrar de invalidar, compara-se o
#      cache com os arquivos que o alimentam (`-nt` é builtin do bash: zero processos). O teto de
#      idade é a rede p/ o que não é arquivo daqui (TL de juiz, pacote no treino, relógio).
#
# resp_cache_fresh <arquivo> <ttl_s> <entrada>... -> 0 se pode servir do cache
#   3. PRESENÇA DAS ENTRADAS — `-nt` não enxerga arquivo APAGADO (o balloons.json removido deixava
#      o cache com enableSonic:true p/ sempre, 2026-09-14). resp_cache_store grava em `<cache>.inputs`
#      um bitmap "1"/"0" por entrada, na ordem; aqui o bitmap atual é comparado (builtins, zero
#      processos). Cache sem `.inputs` (escrito por chamador antigo) segue só pelo -nt.
#      O porteiro (moj-porteiro.py cache_fresh) espelha a regra — mesma ORDEM de entradas.
resp_cache_fresh(){
  local cf="$1" ttl="$2"; shift 2
  [[ -s "$cf" ]] || return 1
  local f
  for f in "$@"; do [[ -e "$f" && "$f" -nt "$cf" ]] && return 1; done
  if [[ -s "$cf.inputs" ]]; then
    local want="" have; for f in "$@"; do [[ -e "$f" ]] && want+=1 || want+=0; done
    have="$(<"$cf.inputs")"; [[ "$have" == "$want" ]] || return 1
  fi
  # ttl 0 = SEM teto de idade: só p/ rota cujas entradas cobrem 100% do que muda o corpo (e aí
  # o próprio arquivo do handler entra como entrada, p/ um deploy invalidar). O teto existe p/ o
  # que NÃO é arquivo deste contest — fase da prova pelo relógio, TL reportado por um juiz — e
  # custa um `find` por requisição, que nessas rotas é o processo mais caro que sobra.
  (( ttl > 0 )) || return 0
  [[ -n "$(find "$cf" -newermt "-$ttl seconds" 2>/dev/null)" ]] || return 1
  return 0
}
# resp_cache_store <arquivo> <corpo> [entrada]... — grava por tmp+mv (leitor concorrente nunca vê
# pela metade). Com as entradas (as MESMAS e na MESMA ordem do resp_cache_fresh), grava também o
# bitmap de presença em <arquivo>.inputs — ANTES do corpo (um leitor que veja o corpo já vê o bitmap).
resp_cache_store(){
  local cf="$1" body="$2"; shift 2
  mkdir -p "${cf%/*}" 2>/dev/null
  if (( $# )); then
    local f bits=""; for f in "$@"; do [[ -e "$f" ]] && bits+=1 || bits+=0; done
    printf '%s' "$bits" > "$cf.inputs.tmp.${BASHPID}" 2>/dev/null && mv -f "$cf.inputs.tmp.${BASHPID}" "$cf.inputs" 2>/dev/null
  fi
  printf '%s' "$body" > "$cf.tmp.${BASHPID}" 2>/dev/null && mv -f "$cf.tmp.${BASHPID}" "$cf" 2>/dev/null \
    || rm -f "$cf.tmp.${BASHPID}" 2>/dev/null
  return 0
}

# --- NOME de exibição (time, escola) --------------------------------------
# O placar e o relatório são TXT separados por ':' (desc:asc:flag:username:univ short:team name:…), então
# um ':' cru no nome desalinharia as colunas. Até 04/10/2026 cada caminho fazia uma coisa (recusava, pulava
# a linha do lote sem dizer por quê, trocava por espaço — "localhost:6767" virava "localhost 6767" —, ou
# gravava cru); o TCP 2026 tropeçou nisso. Decisão do Ribas: TODO caminho que grava nome troca ':' por '∶'
# (U+2236 RATIO — igual na tela, o que o organizador fazia à mão) e avisa. Tab/quebra de linha viram espaço.
# Senha e email continuam sem ':' (não são exibição). Os bytes do '∶' vão por escape: `$'∶'` depende do
# locale do bash, e a imagem roda em POSIX.
NAME_COLON=$'\xe2\x88\xb6'
# name_clean <var-saída> <texto> — zero fork; NAME_CLEAN_COLON=1 se trocou algum ':' (p/ a resposta avisar)
name_clean(){
  local -n _nc_out="$1"; local _nc_s="$2"     # (local com prefixo: o nameref não pode sombrear a var do chamador)
  NAME_CLEAN_COLON=0; [[ "$_nc_s" == *:* ]] && NAME_CLEAN_COLON=1
  _nc_s="${_nc_s//:/$NAME_COLON}"; _nc_s="${_nc_s//[$'\t\n\r']/ }"
  _nc_s="${_nc_s#"${_nc_s%%[! ]*}"}"; _nc_s="${_nc_s%"${_nc_s##*[! ]}"}"
  _nc_out="$_nc_s"
}
# o mesmo, como filtro jq (p/ quem já está num jq): `… | <NAME_CLEAN_JQ>`
NAME_CLEAN_JQ='gsub(":"; "∶") | gsub("[\t\n\r]"; " ") | gsub("^ +| +$"; "")'

# --- validação / paths ----------------------------------------------------
valid_id() {  # id seguro (sem traversal). Permite #, @, ., +, -, _ (usados em ids).
  [[ "$1" =~ ^[A-Za-z0-9._@#+-]+$ ]] && [[ "$1" != *..* ]]
}
# valid_login <login> — o login de uma conta NOVA (criar ou trocar). É o valid_id (sem `..`) + NÃO começa com `.` nem
# com `-`: com ponto inicial a conta fica OCULTA de todo glob `*` do store por usuário (listagens, placar, varreduras)
# e, com `..` no meio, o login (valid_id) a recusa para sempre; com hífen inicial o nome vira OPÇÃO nos comandos dos
# scripts de manutenção (`mv`, `grep` sem `--`). Relato de 15/10/2026: a troca de login aceitou `.....` (e aceitaria
# `-rf`/`.x`) e a conta nunca mais entrou. Só p/ login NOVO — buscar/agir em conta existente segue no valid_id (há
# logins antigos com `#` e `@`).
valid_login() { valid_id "$1" && [[ "$1" != [.-]* ]]; }
# safe_src_filename <nome> — normaliza o NOME DE ARQUIVO DA FONTE que o aluno mandou.
#
# É ENTRADA HOSTIL e viaja longe: vai no job, o agente do juiz materializa o arquivo com ELE
# (`judge/agent/moj-agent.sh`), o build-and-test o copia p/ dentro da jaula e os
# `mojtools/lang/*/compile.sh` baseados em make o entregam ao `/bin/sh`. Um `l(1).cpp` — a marca
# que o NAVEGADOR gruda em download repetido, que o time nem escolheu — virava
# `g++ … l(1).cpp -o l` e dava **Compilation Error** (relato de time, 2026-08-24); com espaço
# quebra em mais pontos (o make usa whitespace como separador de lista: lá dentro não tem
# conserto). O juiz também foi blindado, mas quem garante o nome sadio é a porta.
#
# Faz, nesta ordem: basename (sem traversal) · tira espaço/controle · tira o "(N)" final do stem
# · remove metacaractere de shell/make · vazio vira "solution".
#
# ⚠ A remoção é por LISTA NEGRA de ASCII, nunca `[^[:alnum:]…]`: sob fcgiwrap o locale é `C`,
# onde `[:alnum:]` é ASCII puro — a lista branca comeria o `ç` de `Solução.java` em produção e
# passaria no dev (UTF-8). E o nome importa de verdade em JAVA, onde o arquivo tem de casar a
# classe pública — daí preservar acento não ser capricho.
safe_src_filename() {
  local n="${1##*/}" stem ext="" o="" c i
  n="${n//[[:space:]]/}"; n="${n//[[:cntrl:]]/}"
  if [[ "$n" == *.* ]]; then ext="${n##*.}"; stem="${n%.*}"; else stem="$n"; fi
  while [[ "$stem" =~ ^(.+)\([0-9]+\)$ ]]; do stem="${BASH_REMATCH[1]}"; done
  local bad='()[]{}<>|&;$`"'"'"'\*?!#~^%=:,/'
  for ((i = 0; i < ${#stem}; i++)); do c="${stem:i:1}"; [[ "$bad" == *"$c"* ]] || o+="$c"; done
  stem="$o"; o=""
  for ((i = 0; i < ${#ext}; i++)); do c="${ext:i:1}"; [[ "$bad" == *"$c"* ]] || o+="$c"; done
  ext="$o"
  [[ -n "$stem" ]] || stem="solution"
  if [[ -n "$ext" ]]; then printf '%s.%s' "$stem" "$ext"; else printf '%s' "$stem"; fi
}
require_contest() {  # require_contest <id>
  valid_id "$1" || fail 400 "Invalid contest id" "contest_invalid"
  [[ -d "$CONTESTSDIR/$1" && -f "$CONTESTSDIR/$1/conf" ]] \
    || fail 404 "Contest not found" "contest_notfound"
}
# carrega o conf do contest em variáveis (CONTEST_NAME, CONTEST_TYPE, PROBS, ...)
load_contest_conf() { source "$CONTESTSDIR/$1/conf"; }
# conf_value <contest> <CHAVE> -> valor de `CHAVE=…` como o `source` o veria, SEM PROCESSO NENHUM.
# O conf é *sourced* em outros caminhos, mas aqui não pode ser (é o caminho de auth: conteúdo de
# usuário não vira código) — e o par grep|cut custava DOIS processos numa checagem que roda em
# TODA rota pública de contest. `$(<arquivo)` é caso especial do bash: lê sem forkar.
# Fiel ao `source` (auditoria do painel, 03/10/2026):
#   - a ÚLTIMA linha da chave vence (era a 1ª: um `CONTEST_END=` acrescentado ao fim valia p/ o `source` e não p/
#     os leitores daqui — webcast, animeitor, trava de sede);
#   - o escape do `printf %q` sai (`\X` -> `X`): `SCORE_FULL_USERS=alice\ bob` dava "alice\ bob" e só o ÚLTIMO
#     login recebia o placar completo. Valor `$'…'` (não-ASCII) fica como está.
conf_value() { local __cv_r; conf_value_to __cv_r "$1" "$2"; printf '%s' "$__cv_r"; return 0; }
# conf_value_to <var> <contest> <CHAVE> — o MESMO, gravando em <var> (nameref): ZERO fork, nem o subshell do `$(…)`.
# É o que deixa o `mod_on` (módulo desligado desliga a regra, 03/10/2026) entrar em rota quente.
conf_value_to() {
  local -n __cv_ref="$1"
  local __cv_f="$CONTESTSDIR/$2/conf" __cv_k="$3=" __cv_line __cv_v="" __cv_o __cv_i __cv_c __cv_hit=0
  __cv_ref=""
  [[ -r "$__cv_f" ]] || return 0
  while IFS= read -r __cv_line || [[ -n "$__cv_line" ]]; do
    [[ "$__cv_line" == "$__cv_k"* ]] || continue
    __cv_v="${__cv_line#"$__cv_k"}"; __cv_hit=1
  done < "$__cv_f"
  (( __cv_hit )) || return 0
  __cv_v="${__cv_v//\'/}"; __cv_v="${__cv_v//\"/}"
  if [[ "$__cv_v" == *\\* && "$__cv_v" != \$* ]]; then
    __cv_o=""
    for (( __cv_i=0; __cv_i<${#__cv_v}; __cv_i++ )); do
      __cv_c="${__cv_v:__cv_i:1}"
      if [[ "$__cv_c" == \\ ]]; then __cv_i=$((__cv_i+1)); __cv_c="${__cv_v:__cv_i:1}"; fi
      __cv_o+="$__cv_c"
    done
    __cv_v="$__cv_o"
  fi
  __cv_ref="$__cv_v"
  return 0
}
# contest SUPER SECRETO (conf SECRET=1): fora das listagens públicas (home/arquivo/status);
# placar e visual (balloons/regions/teams-meta) exigem sessão DO contest. Lido SEM source
# (caminho quente e de auth — padrão do _users_source).
contest_is_secret() { [[ "$(conf_value "$1" SECRET)" == 1 ]]; }
# gate dos endpoints públicos quando o contest é secreto: exige sessão válida DAQUELE contest.
require_not_secret_or_auth() {  # <contest>
  contest_is_secret "$1" || return 0
  load_session 2>/dev/null && [[ "$SESSION_CONTEST" == "$1" ]] && return 0
  fail 401 "Contest privado — faça login para ver" "secret_login_required"
}
score_mode_of() {  # ecoa o modo de placar do contest (default DEFAULT_SCORE_MODE)
  local t; t="$(. "$CONTESTSDIR/$1/conf" 2>/dev/null; printf '%s' "${CONTEST_TYPE:-}")"
  case "$t" in
    icpc|obi|treino|heuristic|outro|custom) printf '%s' "$t";;
    lista-publica|lista-privada) printf 'treino';;
    *) printf '%s' "$DEFAULT_SCORE_MODE";;
  esac
}

# --- cache preguiçoso (regenera só quando a fonte muda) -------------------
# Espelha o comportamento legado do MOJ: o processamento (placar/estatísticas) só
# é refeito quando houve modificação na fonte (history/conf); senão serve o que já
# está pronto. E se nada foi gerado ainda, gera na hora (lazy).
#
# stale_cache <cache> <fonte...> : 0 (stale) se o cache não existe OU alguma fonte
# é mais nova que ele (mtime). 1 (fresco) caso contrário.
# score_sources_newer <contest> <placar> — 0 se alguma FONTE do placar mudou depois dele.
# Mesmas fontes que o `regen_locked` do /contest/score passa ao `stale_cache`; existe p/ o
# handler poder perguntar isso SEM processo nenhum antes de pagar o `find` do piso.
score_sources_newer() {
  local c="$1" f="$2" s
  for s in "$CONTESTSDIR/$c/var/.score-dirty" "$CONTESTSDIR/$c/conf"; do
    [[ -e "$s" && "$s" -nt "$f" ]] && return 0
  done
  return 1
}
stale_cache() {
  local cache="$1"; shift
  [[ -f "$cache" ]] || return 0
  local s
  for s in "$@"; do [[ -e "$s" && "$s" -nt "$cache" ]] && return 0; done
  return 1
}

# regen_locked <lockfile> <fonte...> -- <comando...> : se o cache estiver velho,
# adquire um flock (evita rebuild concorrente — cache stampede), reconfere e roda o
# comando de geração. O 1º argumento da lista de fontes é tratado como o próprio
# cache p/ a reconferência. Silencioso; nunca aborta a request se a geração falha.
regen_locked() {
  local lock="$1"; shift
  local cache="$1"
  local -a srcs=() cmd=()
  while (( $# )); do [[ "$1" == "--" ]] && { shift; break; }; srcs+=("$1"); shift; done
  cmd=("$@")
  stale_cache "$cache" "${srcs[@]:1}" || return 0
  mkdir -p "$(dirname "$lock")" 2>/dev/null
  # ⚠ ESPERADOR NÃO ESTACIONA (2026-08-27, teste de carga de 10k): quando o cache JÁ EXISTE,
  # quem não pega o lock serve o VELHO na hora (`flock -n`) — um constrói, os demais respondem
  # em ms. Antes era `flock -w 20` para todos: com o placar de 10k linhas custando 9,7 s por
  # build e veredicto tocando o dirty sem parar, cada requisição estacionava um worker do
  # fcgiwrap na fila do lock — o pool inteiro (64) virou sala de espera e TODAS as rotas
  # afundaram (usuários reais a p95 6 s; o teste foi abortado). Servir um placar/estatística
  # alguns segundos velho é doutrina aceita (é o mesmo contrato do SCORE_SERVE_FLOOR_S);
  # estacionar o pool não é. Só o PRIMEIRO build (cache inexistente) continua esperando:
  # ali não há o que servir.
  local _wait=(-n)
  [[ -s "$cache" ]] || _wait=(-w 20)
  (
    flock "${_wait[@]}" 9 || exit 0
    stale_cache "$cache" "${srcs[@]:1}" || exit 0   # double-check após o lock
    "${cmd[@]}" >/dev/null 2>&1 || true
  ) 9>"$lock"
}

# score_kick_rebuild <contest> — força um rebuild COMPLETO do placar (recompute em massa dos
# metrics incluído) mesmo com um build em voo. Existe por causa da CORRIDA DE MTIME que
# prendeu o descongelamento na Maratona (29/08/2026): o admin zera FREEZE_TIME no conf, mas
# um build já em voo (disparado por veredicto) termina DEPOIS da escrita — placar.txt e
# .metrics-stamp saem MAIS NOVOS que o conf, calculados com os metrics PRÉ-mudança ⇒ toda
# comparação -nt diz "fresco" e o placar congelado vira permanente. As três garantias:
#   1. rm do .metrics-stamp — `! -f STAMP` é gatilho incondicional do recompute em massa no
#      build.sh, imune a comparação de mtime;
#   2. touch no .score-dirty — invalida caches derivados (pendentes/home/estatística);
#   3. build DESTACADO com flock QUE ESPERA (-w 300, não -n): entra na fila ATRÁS do build
#      em voo e roda depois dele, já com o conf novo. (O -n do caminho de leitura serve o
#      velho de propósito; aqui a missão é garantir que o novo EXISTA.) Se um build travado
#      segurar o lock >300 s, o filho desiste — o stamp removido garante o recompute no
#      próximo gatilho de qualquer origem.
score_kick_rebuild() {
  local c="$1" cdir="$CONTESTSDIR/$1"
  rm -f "$cdir/var/.metrics-stamp" 2>/dev/null
  touch "$cdir/var/.score-dirty" 2>/dev/null
  # fds dentro do parêntese (lição do setsid sob CGI): o filho não pode herdar o socket.
  ( setsid bash -c '
      exec 9>>"$1" 2>/dev/null || exit 0
      flock -w 300 9 || exit 0
      bash "$2" "$3"' _ "$cdir/var/.placar.lock" "$SCOREDIR/build.sh" "$c" \
      </dev/null >/dev/null 2>&1 & ) 2>/dev/null
}

# score_build_bg <contest> — monta o placar COMPLETO destacado, se ninguém o estiver montando
# (`flock -n` no MESMO .placar.lock do regen_locked e do judged). É o pré-aquecimento da largada
# (15/10/2026, ensaio de escrita de 800 times): sem var/placar.txt, o 1º build acontecia no segundo
# do início, com centenas de times pedindo o placar — e sem cache não há o que servir, então todos
# esperavam no `regen_locked` (-w 20), os workers do fcgiwrap estacionavam no lock e TODAS as rotas
# bash (submit, history, fila do staff) esperavam junto (~11 s no ensaio). Chamado pelo ramo
# PRÉ-INÍCIO do /contest/score e pela varredura pré-início do judged quando o placar não existe.
# Antes do início só a organização vê o placar completo (a vitrine é outro arquivo), então montá-lo
# cedo não revela nada. MOJ_JOBS_SYNC=1 = na hora (testes).
score_build_bg() {
  local c="$1" cdir="$CONTESTSDIR/$1"
  if [[ "${MOJ_JOBS_SYNC:-0}" == 1 ]]; then
    ( exec 9>>"$cdir/var/.placar.lock" && flock -n 9 && bash "$SCOREDIR/build.sh" "$c" >/dev/null 2>&1 ) 2>/dev/null
    return 0
  fi
  # fds dentro do parêntese (lição do setsid sob CGI): o filho não pode herdar o socket.
  ( setsid bash -c '
      exec 9>>"$1" 2>/dev/null || exit 0
      flock -n 9 || exit 0
      bash "$2" "$3"' _ "$cdir/var/.placar.lock" "$SCOREDIR/build.sh" "$c" \
      </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}

# --- util -----------------------------------------------------------------
urldecode() { local s="${1//+/ }"; printf '%b' "${s//%/\\x}"; }
# b64_strip_data_prefix <NOME-da-var> — tira o prefixo data:...;base64, de upload SEM pagar
# o O(n²) do `${var#data:*;base64,}` em string grande (~4,2 s/MB² quando o prefixo NÃO está
# lá e o bash varre a string inteira — incidente do import, 28/08/2026, 5,2 MB = ~10 min de
# CPU). A guarda barata: só tenta o strip quando o começo É um data-url — aí o casamento
# fecha nos primeiros ~30 chars e o custo é trivial. Corpo realmente GRANDE nem deve passar
# por variável (use read_body_file + sed no stream, ver import.sh).
b64_strip_data_prefix(){
  local -n _v="$1"
  [[ "${_v:0:5}" == "data:" && "${_v:0:100}" == *";base64,"* ]] && _v="${_v#data:*;base64,}"
  return 0
}

read_body(){ cat -; }
# read_body_file — grava o corpo num ARQUIVO temporário e ecoa o CAMINHO. Obrigatório nos POSTs
# GRANDES (o pacote de um problema chega a 100+ MB de JSON). Com o corpo numa VARIÁVEL, cada
# `jq … <<<"$body"` é um here-string: o bash REGRAVA os 100 MB num temp e o jq RE-PARSEIA tudo —
# o handler de push fazia isso 36 vezes (~50s de CPU + 3,6 GB de I/O) e estourava o
# fastcgi_read_timeout, deixando o pacote META-APLICADO. Com o corpo em arquivo, todo jq lê o
# arquivo direto (`jq … < "$f"`) e dá p/ passar por --slurpfile. Quem chama remove o arquivo.
read_body_file(){ local f; f="$(mktemp)"; cat - > "$f"; printf '%s' "$f"; }
# render_markdown_html [link|embed] [pasta das figuras] — markdown do stdin -> fragmento HTML no stdout, pelo safe-html.sh do mojtools (o mesmo do
# enunciado): `--sandbox`, HTML cru desligado e só o que está na lista do html-safe.lua. link (padrão) = página do site (notícia): a figura fica como
# endereço, quem a busca é o navegador. embed = documento que o SERVIDOR converte (folha, capa, caderno, resolução): figura embutida ou nenhuma.
render_markdown_html() {
  declare -F safe_html_pandoc >/dev/null || source "${MOJTOOLS_DIR:-$MOJ_WORKROOT/mojtools}/safe-html.sh" || return 1
  safe_html_pandoc "${1:-link}" "${2:-}" -f markdown-raw_html
}
require_method() {  # require_method <METHOD>
  [[ "${REQUEST_METHOD:-GET}" == "$1" ]] || fail 405 "Use $1" "method_not_allowed"
}

# audit_log <action> <details> — registra ação administrativa (treino) com quem fez.
# Formato tab-sep: epoch \t admin_login \t action \t details
# Sessão de OUTRO contest ganha ` sess=<contest>` no fim dos details (formato inalterado: 4 colunas): o login
# sozinho não identifica a conta — o `<criador>.admin` de cada contest é uma conta LOCAL. Sessão do treino (o normal
# aqui) não ganha nada.
audit_log() {
  local who="${SESSION_LOGIN:-?}" det="${2//$'\t'/ }"
  det="${det//$'\n'/ }"
  [[ -n "${SESSION_CONTEST:-}" && "$SESSION_CONTEST" != treino ]] && det+=" sess=$SESSION_CONTEST"
  mkdir -p "$CONTESTSDIR/treino/var" 2>/dev/null
  printf '%s\t%s\t%s\t%s\n' "$EPOCHSECONDS" "$who" "$1" "$det" \
    >> "$CONTESTSDIR/treino/var/admin-audit.log" 2>/dev/null || true
}

# activity_log <event> <details> — LOG DE ATIVIDADE do treino: eventos de LEITURA
# (problem-view, log-view, source-download) que escalam com page-view. SEPARADO do
# admin-audit (dominado por report de máquina) e ROTACIONADO POR MÊS no próprio nome
# (var/activity-YYYY-MM.log). TSV: epoch \t login("anon" sem sessão) \t event \t details \t ip.
# Consumido pelo feed /treino/admin/activity-log (kind=read). Evento novo de leitura na
# plataforma ⇒ instrumente com ESTE helper.
activity_log() {
  local who="${SESSION_LOGIN:-anon}" det="${2//$'\t'/ }" ym ip="-"
  det="${det//$'\n'/ }"
  # idem audit_log; o log-view/source-download de contest já trazem `c=<contest>` — não repete
  [[ -n "${SESSION_CONTEST:-}" && "$SESSION_CONTEST" != treino && " $det " != *" c=$SESSION_CONTEST "* ]] \
    && det+=" sess=$SESSION_CONTEST"
  printf -v ym '%(%Y-%m)T' "$EPOCHSECONDS"
  declare -F client_ip >/dev/null 2>&1 && ip="$(client_ip)"
  mkdir -p "$CONTESTSDIR/treino/var" 2>/dev/null
  printf '%s\t%s\t%s\t%s\t%s\n' "$EPOCHSECONDS" "$who" "$1" "$det" "${ip:--}" \
    >> "$CONTESTSDIR/treino/var/activity-$ym.log" 2>/dev/null || true
}

# audit_log_to <contest> <action> <details> — auditoria de um contest específico
# (contests/<contest>/var/admin-audit.log). Usado pelas ações do admin do contest.
audit_log_to() {
  local c="$1" who="${SESSION_LOGIN:-?}" det="${3//$'\t'/ }"
  det="${det//$'\n'/ }"
  valid_id "$c" || return 0
  # a regra do audit_log: sessão de OUTRO contest (que não o do log) ganha ` sess=<contest>` — o login sozinho não
  # separa o `<criador>.admin` de cada contest (ex.: contest-priority/relatorio-* gravam no log do treino)
  [[ -n "${SESSION_CONTEST:-}" && "$SESSION_CONTEST" != "$c" ]] && det+=" sess=$SESSION_CONTEST"
  [[ -d "$CONTESTSDIR/$c/var" ]] || mkdir -p "$CONTESTSDIR/$c/var" 2>/dev/null   # o mkdir era um fork por linha de audit
  printf '%s\t%s\t%s\t%s\n' "$EPOCHSECONDS" "$who" "$2" "$det" \
    >> "$CONTESTSDIR/$c/var/admin-audit.log" 2>/dev/null || true
}
