# POST /auth/login?contest=<id>   body: {username, password}
require_method POST
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"

body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "Invalid JSON body" "bad_json"
u="$(jq -r '.username // empty' <<<"$body")"
p="$(jq -r '.password // empty' <<<"$body")"
[[ -n "$u" && -n "$p" ]] || fail 400 "Missing credentials" "creds_missing"
# daqui em diante, toda recusa (senha, conta expirada, gate, abertura do login, inscrição, endereço) vai ao
# var/login-refused.log do contest — o admin vê a tentativa e o motivo (Pessoas › Sessões › Log de acessos)
_fail_hook(){ login_refused_log "$contest" "$u" "$2" "$1"; }

# senha errada = 401; senha errada vezes demais para este login daqui = 429 too_many_attempts (error.retry_after);
# sem como conferir (segredo do servidor ausente) = 503, que não é culpa de quem digitou (lib/auth.sh, lib/pwhash.sh)
check_password_or_fail "$contest" "$u" "$p" 401 "Wrong user or password" "bad_creds"
# troca obrigatória (.admin do treino com senha fraca): a senha do treino só abre o TREINO até ser trocada
[[ "$CRED_HOME" == treino && "$contest" != treino ]] && pc_pending "$u" && fail 403 "$PC_MSG" "password_change_required"

# conta GERIDA com expiração vencida não entra (docs/CONTAS-GERIDAS.md); 1 jq só p/ quem
# tem .managed.expires_at — custo desprezível no caminho quente
_mexp="$(account_field "$contest" "$u" '.managed.expires_at')"; _mexp="${_mexp//[^0-9]/}"
[[ -n "$_mexp" ]] && (( _mexp < EPOCHSECONDS )) \
  && fail 403 "Conta expirada — fale com o responsável que a criou" "account_expired"

# Gate por USER-AGENT. Racional: o browser da máquina de prova manda um UA único; só quem tem
# aquele UA loga. O esperado é POR SEDE — a imagem de cada sede carrega um pedaço do próprio
# login do time (teambrspso001 -> "brspso") —, com override por sede e lista de isentos:
# lib/ua-gate.sh resolve tudo e cai no LOGIN_UA_SUBSTRING legado quando não há ua-gate.json.
# Papéis privilegiados seguem isentos (precisam entrar para configurar).
source "$_LIBDIR/ua-gate.sh"
source "$_LIBDIR/registration.sh"
# o esperado é capturado UMA vez: é o teste do gate (ug_ok inline) e, depois do alias, o critério
# "este login está sujeito ao gate" da sessão única (vazio = sem gate p/ ele: off, isento, papel
# ou sem regra). O `mode` sozinho NUNCA decide (é enforce por default sem arquivo, p/ o legado valer):
# ele só separa, entre quem TEM esperado, barrar (enforce) de apenas observar (observe).
# MEMBRO de time inscrito: o gate é o do TIME (a sede e o padrão de login são da conta do time — com o login
# da pessoa o esperado saía vazio e o membro entrava de qualquer máquina; auditoria do painel, 03/10/2026)
_uglogin="$u"
if reg_enabled "$contest"; then
  _ugt="$(reg_team_of "$contest" "$u")"
  [[ -n "$_ugt" ]] && user_exists "$contest" "$_ugt" && _uglogin="$_ugt"
fi
_ugexp="$(ug_expected "$contest" "$_uglogin")"
# modo e sessão única num jq só (só p/ quem tem esperado). `observe` resolve o esperado mas NÃO barra nem
# derruba sessão — é o modo de olhar (painel e anomalias) sem risco.
_ugmode=off; _ugsingle=false
if [[ -n "$_ugexp" ]]; then
  IFS=$'\x01' read -r _ugmode _ugsingle <<<"$(jq -r '"\(.mode)\u0001\(.single_session != false)"' <<<"$(ug_get "$contest")")"
fi
if [[ -n "$_ugexp" && "$_ugmode" == enforce ]]; then
  _ua="${HTTP_USER_AGENT:-}"
  [[ "${_ua,,}" == *"${_ugexp,,}"* ]] \
    || fail 403 "Login bloqueado: este navegador/máquina não está autorizado para o contest (sede errada?)" "ua_gate"
fi

# --- A PORTA DO CONTEST (é a API que corta; o countdown do front é só conveniência) ------
# LOGIN_ENABLED/LOGIN_START_TIME existiam só no conf e no desenho da tela — quem chamasse a
# API direto entrava assim mesmo. Agora valem aqui, junto do roster de inscritos
# (lib/registration.sh). Conta de PAPEL nunca é barrada: o organizador precisa entrar antes
# de todo mundo (e p/ configurar a prova).
if ! is_reserved_role_login "$u"; then
  # \x01 como separador: campo vazio no meio DESLOCA os seguintes quando o IFS é tab (ver CLAUDE.md)
  _dc="$( ( LOGIN_ENABLED=""; LOGIN_START_TIME=""; source "$CONTESTSDIR/$contest/conf" 2>/dev/null
            printf '%s\x01%s' "${LOGIN_ENABLED:-}" "${LOGIN_START_TIME:-}" ) )"
  IFS=$'\x01' read -r _le _ls <<<"$_dc"
  [[ "$_le" == n ]] && fail 403 "O acesso a este contest está fechado" "login_disabled"
  [[ "$_ls" =~ ^[0-9]+$ ]] && (( EPOCHSECONDS < _ls )) \
    && fail 403 "O acesso a este contest ainda não abriu" "login_not_open"
  # reg_gate_active: no AQUECIMENTO a porta fica aberta (qualquer conta da fonte entra e brinca);
  # a inscrição só é exigida quando a PROVA entra no ar. Quem passou pelo aquecimento sem se
  # inscrever é varrido na promoção (reg_sweep_unregistered) — sessão não expira sozinha.
  if reg_gate_active "$contest" && ! reg_is_registered "$contest" "$u"; then
    case "$(reg_window_state "$contest")" in
      open|late) fail 403 "Você não está inscrito neste contest — a inscrição ainda está aberta na página do contest" "not_registered" ;;
      soon)      fail 403 "As inscrições deste contest ainda não abriram" "registration_not_open" ;;
      *)         fail 403 "As inscrições deste contest estão encerradas" "registration_closed" ;;
    esac
  fi
fi

# --- ALIAS DE TIME: o membro autentica com a credencial DELE e a sessão vira a do TIME ----
# O competidor é o time (uma linha no placar, um balão, uma fila de impressão); a pessoa fica
# registrada como ATOR, p/ o organizador saber quem estava no teclado.
actor=""
if reg_enabled "$contest"; then
  _team="$(reg_team_of "$contest" "$u")"
  if [[ -n "$_team" ]] && user_exists "$contest" "$_team"; then
    # TIME desabilitado (Pessoas › Contas): o membro autentica com a credencial DELE, então a senha `!…` do time não
    # barrava ninguém — quem barra é a marca (mesma resposta de senha errada: não confirma nada)
    [[ "$(account_field "$contest" "$_team" '.disabled')" == true ]] && fail 401 "Wrong user or password" "bad_creds"
    actor="$u"; u="$_team"
  fi
fi

# --- TIME SÓ PELO ENDEREÇO DO CONTEST (lib/team-host.sh): fora do subdomínio, nada de sessão --------------------
# Depois da senha e do alias: o audit registra só credencial VERDADEIRA usada pelo endereço errado, e o time (não a
# pessoa) é quem a regra olha — a mesma conta que o router barraria a cada requisição.
th_login_check "$contest" "$u" "$actor"

name="$(user_fullname "$contest" "$u")"
# --- SESSÃO ÚNICA POR TIME (só com gate p/ este login + single_session) ------------------
# Login novo em MÁQUINA diferente derruba a sessão anterior do time (troca por defeito
# continua funcionando; recarga na mesma máquina não derruba nada). Criação + revogação sob o
# lock por (contest,login) — dois logins simultâneos não se revogam mutuamente. O índice só
# vale semeado; sem marcador, a 1ª vez semeia (flock -n: quem não pegar segue sem revogar).
_revoked=0; _sfd=""
_single=0
if [[ -n "$_ugexp" && "$_ugmode" == enforce && "$_ugsingle" == true ]] && ! is_reserved_role_login "$u"; then
  _single=1
fi
if (( _single )); then
  sess_index_seeded "$contest" || sess_seed_index "$contest" || _single=0
fi
if (( _single )); then
  _sfd="$(sess_lock "$contest" "$u")" || _sfd=""
fi
tok="$(create_session "$contest" "$u" "$name" "$actor")"
if (( _single )) && [[ -n "$_sfd" ]]; then
  _revoked="$(sess_revoke_others "$contest" "$u" "$tok" "$(sess_machine_key "$(client_ip)" "${HTTP_USER_AGENT:-}")")"
  sess_unlock "$_sfd"
fi
_revoked="${_revoked//[^0-9]/}"; _revoked="${_revoked:-0}"
# TRAVA DE SEDE POR IP (SITE_LOCK no conf): este login reivindica o IP de origem p/ o contest
# até o fim da prova (+folga) — lib/site-lock.sh; a 1ª reivindicação do IP vai ao audit
_slc="$(sl_claim "$contest" "$(client_ip)" "$u")"
# log de acesso (tab-sep: epoch, login, ip, ua_b64[, ator]) — a 5ª coluna só existe em sessão
# de time; os leitores (access-log, machines, audit) cortam em $1..$4 e a ignoram.
mkdir -p "$CONTESTSDIR/$contest/var"
printf '%s\t%s\t%s\t%s%s\n' "$EPOCHSECONDS" "$u" "$(client_ip)" \
  "$(printf '%s' "${HTTP_USER_AGENT:-}" | base64 -w0)" "${actor:+$'\t'$actor}" \
  >> "$CONTESTSDIR/$contest/var/access.log" 2>/dev/null || true
unset -f _fail_hook   # daqui em diante o login já entrou: um erro adiante não é tentativa recusada
# NutellaBoot: o UA do agente novo do mlinux termina no MAC, então ESTE login diz em que máquina o
# time está — vai p/ uma fila e um drenador destacado publica o `binding` no serviço (lib/
# nutella-bind.sh; o login não espera rede). As duas guardas são builtin: login comum não paga nada.
if [[ "${HTTP_USER_AGENT:-}" == *MLinux/* && -s "$CONTESTSDIR/$contest/secrets/nutellaboot.key" ]]; then
  source "$_LIBDIR/nutella-bind.sh"; nb_bind_enqueue "$contest" "$u"
fi
# Contest (≠ treino): a resposta leva o kit da submissão OFFLINE do moj-comp — hora do
# servidor (a CLI mede o desvio do relógio local), a chave PÚBLICA do contest e um beacon
# de tempo assinado (piso do carimbo offline). Ver lib/contest-offline.sh e docs/API.md.
# Falha de openssl degrada p/ a resposta clássica (offline indisponível, login normal).
if [[ "$contest" != treino ]]; then
  source "$_LIBDIR/contest-offline.sh"
  _opub=""; _obeacon=""
  _opubf="$(SESSION_LOGIN="$u" offline_ensure_keys "$contest" 2>/dev/null)" && _opub="$(cat "$_opubf" 2>/dev/null)"
  [[ -n "$_opub" ]] && _obeacon="$(SESSION_LOGIN="$u" offline_beacon "$contest" "$u" 2>/dev/null)"
  if [[ -n "$_opub" && -n "$_obeacon" ]]; then
    ok_json '{token:$t, logged_in:true, username:$u, name:$n, contest:$c,
              server_utc:$st, offline_pubkey_pem:$pk, beacon:$b, revoked:$rv}
             + (if $ac == "" then {} else {actor:$ac, is_team:true} end)' \
      --arg t "$tok" --arg u "$u" --arg n "$name" --arg c "$contest" --arg ac "$actor" \
      --argjson st "$EPOCHSECONDS" --arg pk "$_opub" --arg b "$_obeacon" --argjson rv "$_revoked"
    exit 0
  fi
fi
# `actor` só aparece em sessão de TIME: o cliente mostra "fulano · competindo por <time>"
# `revoked` = sessões do MESMO time em OUTRA máquina derrubadas por este login (sessão única)
ok_json '{token:$t, logged_in:true, username:$u, name:$n, contest:$c, server_utc:$st, revoked:$rv}
         + (if $ac == "" then {} else {actor:$ac, is_team:true} end)' \
  --arg t "$tok" --arg u "$u" --arg n "$name" --arg c "$contest" --arg ac "$actor" \
  --argjson st "$EPOCHSECONDS" --argjson rv "$_revoked"
