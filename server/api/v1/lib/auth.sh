# lib/auth.sh — sessões por token (Bearer), guardadas em $SESSIONDIR (modo 700).
# Padrão: header `Authorization: Bearer <token>` (HTTP_AUTHORIZATION).
# Compat: aceita header não-padrão `Bearer: <token>` (HTTP_BEARER) do sistema antigo.

# _bearer_token_to <var> — o token da requisição numa variável, SEM processo (nameref). O `$(_bearer_token)` custava um
# fork por requisição autenticada; o _bearer_token segue como atalho p/ quem precisa do valor no stdout.
_bearer_token_to() {
  local -n _btv="$1"; local a="${HTTP_AUTHORIZATION:-}"
  if [[ "$a" == "Bearer "* ]]; then _btv="${a#Bearer }"; else _btv="${HTTP_BEARER:-}"; fi
}
_bearer_token() { local t=""; _bearer_token_to t; printf '%s' "$t"; }

SESSION_TOKEN=""; SESSION_CONTEST=""; SESSION_LOGIN=""; SESSION_NAME=""; SESSION_AT=""
# SESSION_ACTOR = a PESSOA por trás da sessão quando ela não é o próprio login: num contest
# com times (lib/registration.sh), o membro entra com a credencial dele e a sessão é do TIME —
# SESSION_LOGIN é o time (é o competidor: placar, balões, impressão) e SESSION_ACTOR é quem
# estava no teclado. Vazio = sessão comum.
SESSION_ACTOR=""
SESSION_IP=""; SESSION_UA_B64=""; SESSION_MKEY=""

# _session_account_alive <contest> <login> — a conta da sessão ainda EXISTE?
# Sessão do MOJ não expira, então sem este teste ela continua autenticada como um login que
# já não existe: foi assim que uma sessão aberta ANTES de uma troca de handle seguiu submetendo
# com o nome velho e o /submit (mkdir -p) RECRIOU o diretório do usuário renomeado (fantasma
# sem account.json, que ainda aparecia como "solver" nas estatísticas).
# ⚠ O teste tem de ser AQUI, não no submit: em contest com USERS_FROM o participante
# compartilhado tem dir local SEM account.json de propósito (a identidade vem da fonte — ver
# sc_users em score/score-common.sh), e um user_exists cru barraria submissão legítima.
# A fonte só é consultada quando o account.json local falta: custo zero no caminho comum.
# E, pela fonte, conta de PAPEL só vive se _shared_role_ok (28/09/2026): a sessão já aberta do `.admin`
# de outro professor, ou de um `.judge` do treino, morre na próxima requisição.
_session_account_alive() {
  local c="$1" u="$2" src
  [[ -n "$c" && -n "$u" ]] || return 1
  valid_id "$c" && valid_id "$u" || return 1
  [[ -f "$CONTESTSDIR/$c/users/$u/account.json" ]] && return 0
  src="$(_users_source "$c")"
  [[ "$src" != "$c" && -f "$CONTESTSDIR/$src/users/$u/account.json" ]] || return 1
  _shared_role_ok "$c" "$u"
}

# CONTEST COMPARTILHADO × PAPÉIS (28/09/2026). Num contest com USERS_FROM a senha pode ser conferida na
# FONTE (o treino) — e o papel vem só do SUFIXO do login. Sem este corte, qualquer `.admin`/`.judge`/
# `.staff` do treino entrava com esse papel em TODO contest compartilhado: na produção, 9 `.admin` de
# autores × 14 contests — o admin de um professor administrava a prova de outro. Agora, pela fonte, conta
# de papel só entra se for o admin DONO do contest (SHARED_ADMIN, ou o derivado do `owner` em contest
# antigo) ou um SUPERADMIN. Juiz/staff/co-organizador de contest compartilhado = conta LOCAL (Pessoas ›
# Contas). Competidores seguem entrando pela conta do treino.
# shared_admin_login <c> — o `.admin` do treino que administra o contest compartilhado.
shared_admin_login() {
  local a o=""; a="$(conf_value "$1" SHARED_ADMIN)"
  if [[ -z "$a" ]]; then
    [[ -r "$CONTESTSDIR/$1/owner" ]] && IFS= read -r o < "$CONTESTSDIR/$1/owner"
    [[ -n "$o" ]] && a="${o%.admin}.admin"
  fi
  printf '%s' "$a"
}
# _shared_role_ok <c> <login> — esse login pode entrar pela conta da FONTE? (não-papel: sempre)
_shared_role_ok() {
  is_reserved_role_login "$2" || return 0
  [[ "$2" == "$(shared_admin_login "$1")" ]] && return 0
  superadmin_login "$2"
}

# load_session -> 0 se autenticado (popula SESSION_*), 1 caso contrário.
load_session() {
  _bearer_token_to SESSION_TOKEN
  [[ -n "$SESSION_TOKEN" ]] || return 1
  valid_id "$SESSION_TOKEN" || return 1
  local f="$SESSIONDIR/$SESSION_TOKEN"
  [[ -f "$f" ]] || return 1
  local CONTEST="" LOGIN="" USERFULLNAME="" LOGINAT="" ACTOR="" IP="" UA_B64="" MKEY=""
  source "$f"
  SESSION_CONTEST="$CONTEST"; SESSION_LOGIN="$LOGIN"
  SESSION_NAME="$USERFULLNAME"; SESSION_AT="$LOGINAT"; SESSION_ACTOR="$ACTOR"
  # origem da sessão (IP/UA/chave de máquina do LOGIN): o /submit compara com a origem da
  # requisição p/ a trilha de "submissão de outra máquina" (lib/session-index.sh)
  SESSION_IP="$IP"; SESSION_UA_B64="$UA_B64"; SESSION_MKEY="$MKEY"
  [[ -n "$SESSION_LOGIN" ]] || return 1
  _session_account_alive "$SESSION_CONTEST" "$SESSION_LOGIN"
}

require_auth() { load_session || fail 401 "Not authenticated" "auth_required"; }
require_auth_contest() {  # require_auth_contest <contest>
  require_auth
  [[ "$SESSION_CONTEST" == "$1" ]] || fail 403 "Not logged into this contest" "auth_contest"
}

# PAPÉIS = o SUFIXO do login, pelo REGISTRO ÚNICO (server/etc/roles.tsv → lib/roles.sh: role_of, role_can, ROLE_RE,
# is_reserved_role_login). Os is_* abaixo são embrulhos de uma linha sobre ele — os chamadores não mudaram.
declare -F role_suffix_to >/dev/null || source "${BASH_SOURCE[0]%/*}/roles.sh"
is_admin(){ [[ "$SESSION_LOGIN" == *.admin ]]; }
# is_platform_admin — ".admin DO TREINO" (metadados/visibilidade do acervo: ver orgs/get.sh,
# orgs/members.sh GET, judge/list.sh). `is_admin` sozinho é só o sufixo e vale p/ o `<criador>.admin` LOCAL de
# QUALQUER contest (papel é isento do host-lock); o acervo do treino se amarra a `SESSION_CONTEST==treino`.
# ⚠ NÃO é "pode gerenciar" — gestão real (org_can_manage, coll_can_manage) é só dono OU `is_platform_superadmin`,
# mesmo dentro do treino. Autoria mora no treino — o choke de CONTEST é o router (segmentos problems/orgs); isto é
# a trava gêmea de lib.
is_platform_admin(){ [[ "${SESSION_CONTEST:-}" == treino ]] && is_admin; }
# author_treino_record <contest> <login> <rota> — trilha da RECUSA cross-contest em /problems|/orgs
# (router.sh), teto 1 linha/5min por login+rota (molde do team-host-block em lib/team-host.sh — uma
# rajada de pedidos não enche o admin-audit.log). Custo zero no caminho feliz: só chamada no
# caminho de recusa. `SESSION_LOGIN=…` no prefixo do comando faz o `audit_log` (que sempre lê
# $SESSION_LOGIN) atribuir a linha ao login de verdade, mesmo antes de qualquer `load_session` rodar.
author_treino_record(){
  local c="$1" l="$2" route="$3" d f now last=0
  d="${RUNDIR:-}/author-guard"; [[ -n "${RUNDIR:-}" ]] || return 0
  mkdir -p "$d" 2>/dev/null
  f="$d/$(printf '%s_%s' "$l" "$route" | tr -c 'A-Za-z0-9._-' '_')"
  [[ -f "$f" ]] && read -r last < "$f" 2>/dev/null
  [[ "$last" =~ ^[0-9]+$ ]] || last=0
  now="$EPOCHSECONDS"
  (( now - last >= 300 )) || return 0
  printf '%s' "$now" > "$f" 2>/dev/null
  SESSION_LOGIN="$l" audit_log "author-treino-block" "contest=$c route=$route"
}
# SUPER-ADMINS (2026-09-15): lista `SUPERADMINS` no conf do TREINO (logins separados por espaço; só
# quem tem o servidor edita — bootstrap deliberado, sem UI). É `.admin` E está na lista. Poderes:
# vê/remove/duplica contest de QUALQUER dono na aba Contests do painel do treino (o `.admin` comum
# vê os seus e os de criadores sem papel de admin) e é o único que cria contest com id `icpc*`.
superadmin_login(){ # <login>
  local l="$1" list; [[ "$l" == *.admin ]] || return 1
  list="$(conf_value treino SUPERADMINS)"; list="${list//\\/}"; list="${list//,/ }"
  [[ " $list " == *" $l "* ]]
}
is_superadmin(){ superadmin_login "$SESSION_LOGIN"; }
# is_platform_superadmin — SUPERADMIN numa sessão DO TREINO. É o atalho global de GESTÃO do acervo
# (org_can_manage/coll_can_manage) e a flag `can_manage` que a UI mostra (orgs/list, problems/collections):
# o mesmo predicado nas duas pontas, senão a tela oferece o botão que a API recusa. O `is_superadmin`
# sozinho só confere o NOME na lista, e numa sessão de contest o `.admin` é conta LOCAL que o criador batiza
# como quiser (ver require_treino_superadmin) — a amarração ao treino é o que prova.
is_platform_superadmin(){ is_platform_admin && is_superadmin; }
# treino_role_write_ok <contest> <login> — pode a sessão criar/remover ou trocar a SENHA de <login> em <contest>?
# Conta de PAPEL do TREINO (o super-admin incluso) só pelo super-admin numa sessão do treino, ou pela própria conta.
# Fora de requisição autenticada (bin/, daemons, cadastro e recuperação pelo Telegram, que é o próprio dono) não se
# aplica. Cumprida no CAMINHO DE ESCRITA (user_create e account_merge que grava `.password`, lib/users.sh) e checada
# antes nas rotas, que dizem o 403.
treino_role_write_ok(){
  [[ "$1" == treino ]] && is_reserved_role_login "$2" && [[ -n "${SESSION_LOGIN:-}" && "$2" != "$SESSION_LOGIN" ]] \
    || return 0
  is_platform_superadmin
}
# .cjudge (juiz-chefe) HERDA os poderes de juiz; .admin também é juiz (o `julgar` do registro).
is_judge(){ role_can julgar; }
is_chief(){ [[ "$SESSION_LOGIN" == *.cjudge ]]; }
is_admin_or_chief(){ is_admin || is_chief; }
is_staff(){ [[ "$SESSION_LOGIN" == *.staff ]]; }
# .cstaff (chefe de staff de uma sede) NÃO herda .staff: ele VÊ (etiquetas com senha, fila de
# staff, cerimônia de revelação da sede) mas não AGE — handlers testam is_cstaff explicitamente.
is_cstaff(){ [[ "$SESSION_LOGIN" == *.cstaff ]]; }
is_mon(){ [[ "$SESSION_LOGIN" == *.mon ]]; }
# .animeitor = quem opera o TELÃO. Não submete e não julga: vê o placar SEMPRE DESCONGELADO
# (é ele quem conduz a revelação), gere as FOTOS dos times e as chaves do webcast que alimenta
# o sistema Animeitor. Não herda nada e nada herda dele — handlers testam is_animeitor.
is_animeitor(){ [[ "$SESSION_LOGIN" == *.animeitor ]]; }
# os papéis de 09/11/2026 (todos com ESCOPO por sede/país/região, no staff-filters.json — ver roles.tsv):
is_foto(){ [[ "$SESSION_LOGIN" == *.foto ]]; }            # sobe/troca a FOTO dos times do escopo
is_musica(){ [[ "$SESSION_LOGIN" == *.musica ]]; }        # sobe/troca a MÚSICA dos times do escopo
is_sistemas(){ [[ "$SESSION_LOGIN" == *.sistemas ]]; }    # Máquinas das sedes do escopo (leitura + comandos)
is_diretor(){ [[ "$SESSION_LOGIN" == *.diretor ]]; }      # placar SEM freeze só do recorte (posição/★ do recorte)
# is_reserved_role_login <login> (lib/roles.sh) — 0 se o login termina num SUFIXO DE PAPEL do registro. Usos:
# (a) o auto-cadastro NUNCA cria papel por sufixo (signup web/bot) e (b) os handlers de admin de contest NÃO tratam
# conta privilegiada como aluno (disable/troca de senha em massa/logout em massa). NÃO trava o /admin/adduser.
# Em awk/jq/grep use "$ROLE_RE" — nunca a lista escrita à mão (smoke-roles-registry.sh reprova).
# require_admin = SÓ o sufixo `.admin`, de QUALQUER contest: serve às rotas /contest/admin/*, em que o contest
# alvo é o da própria sessão. Rota de PLATAFORMA (juízes, fila geral, /ops) NUNCA usa isto — todo criador de
# contest ganha um `<criador>.admin` LOCAL, e até 16/10/2026 esse admin local configurava/desligava juízes,
# matava slot e cancelava calibração pelas /ops. Plataforma = require_treino_admin / require_treino_superadmin.
require_admin(){ require_auth; is_admin || fail 403 "Admin only" "admin_required"; }
# require_treino_admin — sessão DO TREINO de um `.admin` (o portão do painel /treino/admin e da leitura das /ops).
require_treino_admin(){
  require_auth_contest treino
  is_admin || fail 403 "Apenas administradores do treino" "admin_required"
}
# require_treino_superadmin — o mesmo + SUPERADMINS do conf do treino. Só vale com sessão do TREINO: numa sessão de
# contest o `.admin` é conta LOCAL e o nome não prova nada (o superadmin_login olha só o nome).
require_treino_superadmin(){
  require_treino_admin
  is_superadmin || fail 403 "Só o super-admin da plataforma pode fazer isto" "superadmin_required"
}
require_judge(){ require_auth; is_judge || fail 403 "Judge only" "judge_required"; }
require_chief(){ require_auth; is_chief || fail 403 "Chief judge only" "chief_required"; }

# _users_source <contest> — fonte dos usuários: USERS_FROM do conf (ex.: treino) se válido,
# senão o próprio contest. Lido com grep (NÃO faz source do conf no caminho de auth).
_users_source() {
  local c="$1" src
  src="$(conf_value "$c" USERS_FROM)"       # builtin (sem grep): roda no caminho de auth
  if [[ -n "$src" ]] && valid_id "$src" && [[ "$src" != "$c" ]] && [[ -d "$CONTESTSDIR/$src/users" ]]; then
    printf '%s' "$src"
  else printf '%s' "$c"; fi
}

# verify_password <contest> <login> <pass> — confere o users/<login>/account.json do PRÓPRIO
# contest (O(1)) e, se houver USERS_FROM, cai para a fonte compartilhada (ex.: treino).
# valid_id no login ANTES de montar caminho (input do usuário — sem traversal). Senha guardada com
# prefixo '!' = conta desativada (nunca confere, digite-se o que for). Senha em HASH (treino) ou legível
# (contests): quem compara é o pw_match (lib/pwhash.sh). rc 0 confere · 1 não confere · 2 não deu para conferir.
# Senha LOCAL não-vazia é AUTORITATIVA (28/09/2026): não há fallback p/ a fonte. É o que faz o bloqueio de
# um participante compartilhado funcionar (a desabilitação grava `!…` no overlay local) e o que faz uma
# conta local criada pelo admin valer só com a senha dela. Pela fonte, conta de papel só com _shared_role_ok.
verify_password() {
  _cred_lookup "$1" "$2" || return 1
  pw_match "$CRED_HOME" "$CRED_STORED" "$3"
}
# _cred_lookup <contest> <login> — CRED_STORED = o que está guardado; CRED_HOME = o contest DONO da senha (o próprio ou
# a fonte USERS_FROM: é por ele que as tentativas são contadas). rc 1 = login inválido, sem senha, ou papel que não
# entra pela fonte (CRED_HOME fica preenchido mesmo assim: login inexistente também conta tentativa).
_cred_lookup(){
  CRED_STORED=""; CRED_HOME="$1"
  valid_id "$2" || return 1
  CRED_STORED="$(jq -r '.password // empty' "$CONTESTSDIR/$1/users/$2/account.json" 2>/dev/null)"
  [[ -n "$CRED_STORED" ]] && return 0
  local src; src="$(_users_source "$1")"
  [[ "$src" != "$1" ]] || return 1
  CRED_HOME="$src"
  _shared_role_ok "$1" "$2" || return 1
  CRED_STORED="$(jq -r '.password // empty' "$CONTESTSDIR/$src/users/$2/account.json" 2>/dev/null)"
  [[ -n "$CRED_STORED" ]]
}
# check_password <contest> <login> <senha> — a conferência das ROTAS (login, troca da própria senha): o verify_password
# com o limite de tentativas (lg_enter, lib/pwhash.sh). rc 0 confere · 1 não confere · 2 não deu para conferir ·
# 3 tentativas demais (LG_RETRY = segundos até poder tentar de novo). Rota nova que recebe senha usa ESTA.
check_password(){
  local found=1 rc
  valid_id "$2" || return 1
  _cred_lookup "$1" "$2" || found=0
  if (( found )); then lg_enter "$CRED_HOME" "$2"; else lg_enter "$CRED_HOME" "$2" sem-conta; fi || return 3
  (( found )) || return 1
  pw_match "$CRED_HOME" "$CRED_STORED" "$3"; rc=$?
  case "$rc" in 0) lg_ok all;; 2) lg_ok;; esac
  return "$rc"
}
# check_password_or_fail <contest> <login> <senha> <http> <mensagem> <código> — o mesmo, já com a resposta de cada caso
check_password_or_fail(){
  local rc; check_password "$1" "$2" "$3"; rc=$?
  case "$rc" in
    0) return 0;;
    3) FAIL_EXTRA="{\"retry_after\":$LG_RETRY}" \
         fail 429 "Muitas tentativas com senha errada para este login. Tente de novo em $(( (LG_RETRY + 59) / 60 )) min" too_many_attempts;;
    2) fail 503 "Não foi possível conferir a senha agora. Tente de novo em instantes" auth_unavailable;;
    *) fail "$4" "$5" "$6";;
  esac
}
user_fullname() {  # <contest> <login> — account.json próprio primeiro, depois USERS_FROM
  valid_id "$2" || return 1
  local n; n="$(jq -r '.fullname // empty' "$CONTESTSDIR/$1/users/$2/account.json" 2>/dev/null)"
  [[ -n "$n" ]] && { printf '%s' "$n"; return; }
  local src; src="$(_users_source "$1")"
  [[ "$src" != "$1" ]] && jq -r '.fullname // empty' "$CONTESTSDIR/$src/users/$2/account.json" 2>/dev/null
}

# IP do cliente = o da CONEXÃO (REMOTE_ADDR, que o nginx preenche com $remote_addr). NUNCA o X-Forwarded-For
# nem o X-Real-IP: não há proxy na frente do nginx de produção (decisão do Ribas, 03/10/2026), então esses
# cabeçalhos vêm do PRÓPRIO cliente — com eles a trava de sede se furava com um `X-Forwarded-For` forjado, e a
# chave de máquina `ip:`, o access.log e as anomalias gravavam o IP que o cliente quisesse (auditoria do painel).
# Se um dia houver proxy, a confiança é no nginx (`set_real_ip_from` + `real_ip_header`), nunca aqui.
# Sanitizado (só chars de IP) — o arquivo de sessão é "sourced", então nada de metachars.
client_ip(){
  local ip="${REMOTE_ADDR:-}"
  printf '%s' "$ip" | tr -cd '0-9a-fA-F.:'
}

# login_refused_log <contest> <login-digitado> <código> <http> — a TENTATIVA DE LOGIN RECUSADA (senha errada, login
# fechado ou ainda não aberto, gate de navegador, inscrição, endereço errado…) vai a var/login-refused.log do
# contest: epoch \t login \t ip \t ua_b64 \t código \t http. O login só entra se a conta EXISTE no contest (ou na
# fonte USERS_FROM) — senão `?`: o que se digita no campo de login às vezes é a senha. Ao passar de LOGIN_REFUSED_MAX
# (5 MiB) o arquivo GIRA para `.1` (uma geração guardada; o disco fica em 2× o teto) e a gravação segue no novo — um
# laço de tentativas não enche o disco nem cala a trilha. Leitor (só o atual): /contest/admin/access-log (`refused`)
# e, no treino, o /treino/admin/activity-log.
login_refused_log(){
  local c="$1" u="${2:-}" code="${3:-}" http="${4:-}" f sz who="?" src ua
  valid_id "$c" && [[ -d "$CONTESTSDIR/$c/var" ]] || return 0
  f="$CONTESTSDIR/$c/var/login-refused.log"
  if [[ -f "$f" ]]; then sz="$(stat -c %s "$f" 2>/dev/null)"
    (( ${sz:-0} < ${LOGIN_REFUSED_MAX:-5242880} )) || mv -f "$f" "$f.1" 2>/dev/null || true; fi
  if [[ -n "$u" ]] && valid_id "$u"; then
    if [[ -f "$CONTESTSDIR/$c/users/$u/account.json" ]]; then who="$u"
    else src="$(_users_source "$c")"; [[ "$src" != "$c" && -f "$CONTESTSDIR/$src/users/$u/account.json" ]] && who="$u"; fi
  fi
  ua="$(printf '%s' "${HTTP_USER_AGENT:-}" | head -c 512 | base64 -w0 2>/dev/null)"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$EPOCHSECONDS" "$who" "$(client_ip)" "$ua" "${code//[^A-Za-z0-9_]/}" "${http//[^0-9]/}" \
    >> "$f" 2>/dev/null || true
}

# create_session <contest> <login> <name> [actor] -> ecoa o token (uuid)
# <actor> só é gravado quando a sessão é de um TIME (o membro que autenticou) — ver
# SESSION_ACTOR acima e o alias em handlers/auth/login.sh.
# Grava também MKEY (chave de máquina do UA/IP — lib/session-index.sh) e indexa o token por
# login (é o que permite "sessão única por time" sem varrer o diretório no login).
create_session() {
  mkdir -p "$SESSIONDIR"; chmod 700 "$SESSIONDIR" 2>/dev/null
  local uuid; uuid="$(</proc/sys/kernel/random/uuid)"
  local ip ua mk
  ip="$(client_ip)"
  ua="$(printf '%s' "${HTTP_USER_AGENT:-}" | base64 -w0)"   # b64 p/ não injetar no source
  mk="$(sess_machine_key "$ip" "${HTTP_USER_AGENT:-}")"
  ( umask 077
    {
      printf 'CONTEST=%q\n'      "$1"
      printf 'LOGIN=%q\n'        "$2"
      printf 'USERFULLNAME=%q\n' "$3"
      printf 'LOGINAT=%q\n'      "$EPOCHSECONDS"
      printf 'IP=%q\n'           "$ip"
      printf 'UA_B64=%q\n'       "$ua"
      printf 'MKEY=%q\n'         "$mk"
      [[ -n "${4:-}" ]] && printf 'ACTOR=%q\n' "$4"
    } > "$SESSIONDIR/$uuid"
  )
  sess_index_add "$1" "$2" "$uuid"
  printf '%s' "$uuid"
}
destroy_session(){ [[ -n "${1:-}" ]] && valid_id "$1" && rm -f "$SESSIONDIR/$1"; }

# remove_contest_sessions <contest> [login…] -> ecoa o nº de sessões removidas.
# Sem login, remove todas do contest. Usado por deslogar/desabilitar/travar/resetar senha.
# É a varredura AUTORITATIVA (o índice de lib/session-index.sh é só o atalho do login; a entrada
# dele que ficar órfã é podada na leitura).
remove_contest_sessions(){
  local n; n="$(remove_contest_sessions_v "$@" | wc -l | tr -d '[:space:]')"
  printf '%s' "${n:-0}"
}
# remove_contest_sessions_v <contest> [login…] -> uma linha por sessão removida:
# token \t login \t mkey  (p/ quem precisa registrar o evento — logout-user, logout-mismatch).
# `RCS_KEEP_TOKEN=<token>` no ambiente poupa essa sessão (troca da própria senha: as OUTRAS caem).
#
# COM login: PRÉ-FILTRO POR TEXTO — UM `grep` sobre o diretório inteiro acha os arquivos com a linha
# `LOGIN=<login>` (a forma que o create_session grava, `%q`, e a crua), e só ESSES são lidos por
# `source` p/ a confirmação (contest e login exatos). A sessão NUNCA expira, então o diretório só
# cresce: em 19/09/2026 eram 21.254 arquivos, e o "nova senha" das contas geridas — que lia um por
# um, com um fork por arquivo — levava 38 s; o admin desistia antes de ver a senha gerada (relato do
# Ribas, conta `zan`: 6 resets e nenhuma senha vista). Sem login (todas do contest), o pré-filtro é
# pela linha `CONTEST=` (sess_files_of, lib/session-index.sh). O source é no MESMO processo, com as variáveis da sessão LOCAIS (nada vaza p/ o handler).
remove_contest_sessions_v(){
  local c="$1"; shift
  local -a want=(); local w q; for w in "$@"; do [[ -n "$w" ]] && want+=("$w"); done
  local -A W=(); for w in "${want[@]}"; do W["$w"]=1; done
  local f CONTEST LOGIN MKEY USERFULLNAME LOGINAT IP UA_B64 ACTOR
  local -a pats=(); for w in "${want[@]}"; do printf -v q '%q' "$w"; pats+=(-e "LOGIN=$q" -e "LOGIN=$w"); done
  while IFS= read -r -d '' f; do
    [[ -f "$f" ]] || continue
    CONTEST=""; LOGIN=""; MKEY=""; source "$f" 2>/dev/null
    [[ "$CONTEST" == "$c" ]] || continue
    if (( ${#want[@]} )); then [[ -n "$LOGIN" && -n "${W[$LOGIN]:-}" ]] || continue; fi
    [[ -n "${RCS_KEEP_TOKEN:-}" && "${f##*/}" == "$RCS_KEEP_TOKEN" ]] && continue   # a sessão de quem pediu fica
    rm -f "$f" && printf '%s\t%s\t%s\n' "${f##*/}" "$LOGIN" "$MKEY"
  done < <(if (( ${#want[@]} )); then
             find "$SESSIONDIR" -maxdepth 1 -type f -print0 2>/dev/null | xargs -0 -r grep -lxZF "${pats[@]}" 2>/dev/null
           else
             sess_files_of "$c"
           fi)
  return 0
}

# remove_account_sessions <fonte> <login> -> nº de sessões removidas: TODAS as da conta <login> de <fonte> — no
# contest <fonte> e nos que herdam os usuários dela (USERS_FROM), em que ela é o LOGIN ou o ATOR (time por alias).
# A população do rename_contest_sessions, com o pré-filtro por texto do remove_contest_sessions_v.
# `RCS_KEEP_TOKEN=<token>` poupa a sessão de quem pediu.
remove_account_sessions(){
  local src="$1" w="$2" q n=0 f CONTEST LOGIN USERFULLNAME LOGINAT IP UA_B64 MKEY ACTOR
  [[ -n "$src" && -n "$w" ]] || { printf '0'; return 0; }
  printf -v q '%q' "$w"
  while IFS= read -r -d '' f; do
    [[ -f "$f" ]] || continue
    CONTEST=""; LOGIN=""; ACTOR=""; source "$f" 2>/dev/null
    [[ -n "$CONTEST" && ( "$LOGIN" == "$w" || "$ACTOR" == "$w" ) ]] || continue
    [[ "$(_users_source "$CONTEST")" == "$src" ]] || continue
    [[ -n "${RCS_KEEP_TOKEN:-}" && "${f##*/}" == "$RCS_KEEP_TOKEN" ]] && continue
    rm -f "$f" && ((n++))
  done < <(find "$SESSIONDIR" -maxdepth 1 -type f -print0 2>/dev/null \
             | xargs -0 -r grep -lxZF -e "LOGIN=$q" -e "LOGIN=$w" -e "ACTOR=$q" -e "ACTOR=$w" 2>/dev/null)
  printf '%s' "$n"
}

# rename_contest_sessions <contest> <old> <new> -> ecoa o nº de sessões reescritas.
# A conta é um DIRETÓRIO (rename = mv); as sessões guardam o login em texto, então TODAS
# as sessões daquela conta têm de seguir o novo nome — não só o token da requisição que
# pediu a troca. Sem isso, a aba do outro computador (ou o token do moj-cli) continuava
# valendo com o login velho até alguém submeter por ela.
# Casa por FONTE de usuários: sessão de contest que herda os usuários de <contest>
# (USERS_FROM) é do mesmo login e também é reescrita.
rename_contest_sessions(){
  local c="$1" old="$2" new="$3"
  [[ -n "$c" && -n "$old" && -n "$new" && "$old" != "$new" ]] || { printf '0'; return 0; }
  local qnew; printf -v qnew '%q' "$new"
  ( set +o noglob; shopt -s nullglob
    local n=0 f tmp CONTEST LOGIN ACTOR
    for f in "$SESSIONDIR"/*; do
      [[ -f "$f" ]] || continue
      CONTEST=""; LOGIN=""; ACTOR=""; source "$f" 2>/dev/null
      # o ATOR também segue: numa sessão de time o login é o time e o ator é o membro
      [[ ( "$LOGIN" == "$old" || "$ACTOR" == "$old" ) && -n "$CONTEST" ]] || continue
      [[ "$(_users_source "$CONTEST")" == "$c" ]] || continue
      # a decisão é do bash (já temos os valores do source); o awk só reescreve a chave
      local dol=0 doa=0
      [[ "$LOGIN" == "$old" ]] && dol=1
      [[ "$ACTOR" == "$old" ]] && doa=1
      tmp="$(mktemp "$f.XXXXXX")" || continue
      if _NEWLOGIN="$qnew" _DOL="$dol" _DOA="$doa" awk '
             /^LOGIN=/ && ENVIRON["_DOL"] == "1" { print "LOGIN=" ENVIRON["_NEWLOGIN"]; next }
             /^ACTOR=/ && ENVIRON["_DOA"] == "1" { print "ACTOR=" ENVIRON["_NEWLOGIN"]; next }
             {print}' \
           "$f" > "$tmp" 2>/dev/null; then
        chmod 600 "$tmp" 2>/dev/null; mv -f "$tmp" "$f" && ((n++))
        # o índice por login (lib/session-index.sh) é chaveado pelo LOGIN: o token passa a
        # existir sob o nome novo (a entrada velha é podada na leitura, porque LOGIN difere)
        (( dol )) && sess_index_add "$CONTEST" "$new" "${f##*/}"
      else rm -f "$tmp"; fi
    done
    printf '%s' "$n" )
}
