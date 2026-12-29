# lib/pwhash.sh — a SENHA das contas (28/12/2026): hash no Treino Livre, regra de senha nova, senha gerada e o
# limite de tentativas. Guia de operação: docs/ADMIN.md, "Senhas do Treino Livre".
#
# HASH — só o TREINO, e só com `PASSWORD_HASH=y` no conf dele (quem liga é o server/bin/treino-senhas.sh). O campo é o
# mesmo `.password` do account.json; o que muda é o conteúdo, que diz sozinho o que é:
#   $scrypt$ln=15,r=8,p=1,k=<chave>$<sal>$<hash>   hash (server/bin/pw-hash.py; a senha vai SEMPRE pelo stdin) — só no treino:
#                                                  em conta de contest é um texto como outro qualquer
#   !<qualquer coisa>                              conta desabilitada: nunca confere
#   o resto                                        texto legível: contests (as etiquetas dependem dele)
# Quem LÊ `.password` só p/ saber se está vazia ou se começa com `!` não muda. Quem GRAVA passa pelo ponto único:
# `account_merge`/`user_create` (lib/users.sh) selam o arquivo ANTES do mv (`account_seal`); escritor de account.json
# que não passa por eles chama a `account_seal` (users-bulk). Sem o segredo ou sem o python a gravação FALHA — nunca
# cai para o texto. O que uma PESSOA digita nunca vale como hash pronto nem como marca de desabilitada: `pw_reserved`, na
# porta de cada rota (pw_policy_or_fail), e a account_seal só aceita hash que já era o da conta ou o que o próprio servidor
# acabou de calcular (PW_SEALED).

: "${PASSWORD_PEPPER_FILE:=${RUNDIR:-${MOJ_WORKROOT:-}/run}/secrets/password.pepper}"
_PW_TOOL="${BASH_SOURCE[0]%/*}/../../../bin/pw-hash.py"
_PW_RE='^\$scrypt\$ln=[0-9]{1,2},r=[0-9]{1,2},p=[0-9]{1,2},k=[A-Za-z0-9]{1,16}\$[A-Za-z0-9+/]{22}==\$[A-Za-z0-9+/]{43}=$'

pw_is_hash(){ [[ "$1" =~ $_PW_RE ]]; }
# pw_reserved <senha> — 0 = começa com o que o campo usa para outra coisa: não pode ser senha de ninguém
pw_reserved(){ [[ "$1" == '!'* || "$1" == '$scrypt$'* ]]; }
# pw_hash_on <contest> — as senhas novas deste contest são gravadas em hash? O segredo no lugar já responde: conf ilegível por um
# instante não pode fazer uma senha sair em texto.
# (grep, e não o conf_value: os scripts de bin/ e score/ sourceiam a users.sh sem a common.sh)
pw_hash_on(){ [[ "$1" == treino ]] || return 1; [[ -e "$PASSWORD_PEPPER_FILE" ]] || grep -qxE "PASSWORD_HASH=[\"']?y[\"']?" "$CONTESTSDIR/treino/conf" 2>/dev/null; }
_pw_tool(){ PASSWORD_PEPPER_FILE="$PASSWORD_PEPPER_FILE" python3 -I "$_PW_TOOL" "$1"; }

# pw_match <dona> <guardado> <digitado> — 0 confere | 1 não confere | 2 não deu para conferir (segredo ausente, sem python).
# <dona> = o contest onde a senha mora: só a do treino é hash.
pw_match(){
  [[ -n "$2" && "$2" != '!'* ]] || return 1
  if [[ "$1" != treino || "$2" != '$scrypt$'* ]]; then [[ "$2" == "$3" ]]; return; fi
  printf '%s\n%s' "$2" "$3" | _pw_tool verify
  case $? in 0) return 0;; 10) return 1;; *) return 2;; esac
}

# account_seal <contest> <arquivo novo> [<account.json atual>] — troca o `.password` legível pelo hash, se o contest usa hash.
# Vazia ou `!…` = não mexe. Já em hash: só o que a conta já tinha, ou o de PW_SEALED (lote calculado pelo pw_seal_lines).
# rc 1 = não selou: quem chama NÃO publica o arquivo.
account_seal(){
  pw_hash_on "$1" || return 0
  local p h t
  p="$(jq -r '.password // "" | tostring' "$2" 2>/dev/null)" || return 1
  [[ -z "$p" || "$p" == '!'* ]] && return 0
  if [[ "$p" == '$scrypt$'* ]]; then
    pw_is_hash "$p" && { [[ "$p" == "${PW_SEALED:-}" ]] || { [[ -n "${3:-}" ]] && [[ "$p" == "$(jq -r '.password // ""' "$3" 2>/dev/null)" ]]; }; }
    return
  fi
  h="$(printf '%s' "$p" | _pw_tool hash)" || return 1
  pw_is_hash "$h" || return 1
  t="$(mktemp "$2.XXXXXX")" || return 1
  jq -c --arg h "$h" '.password = $h' "$2" > "$t" && mv -f "$t" "$2" || { rm -f "$t"; return 1; }
}

# pw_seal_lines <contest> — LOTE: uma senha por linha no stdin -> o que gravar em `.password`, na mesma ordem (hash no
# treino; a própria senha nos contests). Quem grava diz que o hash é nosso: `PW_SEALED="$h" user_create … "$h"`. 500 contas
# em ~10 s em vez de uma chamada do python por conta.
pw_seal_lines(){ if pw_hash_on "$1"; then jq -Rr '@base64' | _pw_tool lines; else cat; fi; }

# --- senha gerada -----------------------------------------------------------------------------------------------
_pw_words(){   # <n> — n palavras da lista (minúsculas sem acento), com hífen no meio; a que faltar (sem a lista) são 6 letras sorteadas
  local wl="${PASSWORD_WORDLIST:-}" n="$1" w out=""
  while IFS= read -r w; do [[ -n "$w" ]] && out+="${out:+-}$w" && n=$((n-1)); done \
    < <([[ -f "$wl" ]] && shuf -n "$n" --random-source=/dev/urandom "$wl" 2>/dev/null | tr -cd 'a-z0-9\n')
  for (( ; n>0; n-- )); do out+="${out:+-}$(head -c 64 /dev/urandom | base64 | tr -dc 'a-z' | head -c 6)"; done
  printf '%s' "$out"
}
# A lista (mojinho-bot/palavras-para-senha) tem 2048 palavras: cada uma vale 11 bits, e os 4 dígitos, 13. Estes saem do gerador do
# SISTEMA (SRANDOM; o RANDOM do bash se prevê a partir de poucos valores).
# contest: uma palavra + 4 dígitos (24 bits), para digitar da etiqueta; a senha vale naquela prova.
pw_gen_contest(){ printf '%s%04d' "$(_pw_words 1)" "$(( ${SRANDOM:-$RANDOM} % 10000 ))"; }
# treino: QUATRO palavras (44 bits; abacate-cogumelo-moldura-trombeta). Vale em todo o MOJ, e a pessoa copia da conversa com o mojinho.
pw_gen_treino(){ _pw_words 4; }
# conta gerida (menor de idade, sem Telegram): duas palavras + 4 dígitos (35 bits). Quem digita é a criança, de um papel.
pw_gen_gerida(){ printf '%s-%04d' "$(_pw_words 2)" "$(( ${SRANDOM:-$RANDOM} % 10000 ))"; }

# --- regra da senha ESCOLHIDA (treino) --------------------------------------------------------------------------
# pw_policy_to <var> <login> <senha> — deixa em <var> "" (serve), "pass_short" ou "pass_weak". Mínimo 8; conta de papel
# (.admin/.judge/…) 12. Fraca = o próprio login, só algarismos, um pedaço repetido, ou começo de lista conhecida.
PW_MIN=8
pw_policy_to(){
  local -n _pwp="$1"; local l="${2,,}" p="${3,,}" core half i; _pwp=""; PW_MIN=8
  is_reserved_role_login "$2" && PW_MIN=12
  (( ${#3} >= PW_MIN )) || { _pwp=pass_short; return 0; }
  _pwp=pass_weak
  [[ "$p" == "$l" || "$p" == "${l%.*}" ]] && return 0
  core="${p//[^a-z]/}"
  [[ "$p" =~ ^[0-9]+$ ]] && return 0
  [[ -n "$core" && ( "$core" == "${l//[^a-z]/}" || "$core" == "$(printf '%s' "${l%.*}" | tr -cd 'a-z')" ) ]] && return 0
  case "$core" in
    senha|minhasenha|senhas|password|passwd|pass|qwerty|qwertyuiop|asdf|asdfgh|asdfghjkl|zxcvbn|abc|abcd|abcdef|abcdefgh|admin|teste|test|mudar|trocar|moj|treino|treinolivre|maratona|brasil|iloveyou|teamo) return 0;;
  esac
  for (( i=1; i<=4; i++ )); do   # aaaaaaaa, abababab, abcabcabc, 12341234…
    half="${p:0:i}"; [[ -z "${p//"$half"/}" ]] && return 0
  done
  _pwp=""
}
# pw_policy_or_fail <contest> <login> <senha> — a porta das rotas que recebem senha. O começo reservado vale em todo lugar; a
# regra de força, só no treino (a senha de um contest é da organização dele).
pw_policy_or_fail(){
  local why=""
  pw_reserved "$3" && fail 422 "A senha não pode começar com '!' nem com '\$scrypt\$'" pass_reserved
  [[ "$1" == treino ]] || return 0
  pw_policy_to why "$2" "$3"
  case "$why" in
    pass_short) FAIL_EXTRA="{\"min\":$PW_MIN}" fail 422 "Senha muito curta (mínimo $PW_MIN caracteres)" pass_short;;
    pass_weak)  fail 422 "Senha fácil de adivinhar: não use o login, só números, repetições nem palavras óbvias" pass_weak;;
  esac
}

# --- limite de tentativas ---------------------------------------------------------------------------------------
# Conta por CREDENCIAL × origem: `$RUNDIR/login-guard/<dona da senha>/<login>/<ip>`, uma linha "epoch navegador" por
# tentativa. <ip> = o IPv4 ou a rede /64 do IPv6. Login que não existe cai numa de 64 gavetas (`.sem-conta-N`): o que se digita
# no campo de login às vezes é a senha, e não vira nome de arquivo. A dona é o contest onde a senha mora (num contest que usa as contas do treino, o treino): N contests não
# dão N vezes mais tentativas. Dois tetos na janela (LOGIN_FAIL_WINDOW, 10 min): LOGIN_FAIL_MAX (10) por navegador
# naquele IP e LOGIN_FAIL_IP_MAX (40) somando os navegadores — um laboratório inteiro sai por UM IP. ⚠ Limite conhecido: quem está
# na MESMA rede consegue, errando de propósito, deixar um login esperando até 10 min (com 10 erros, se a máquina se apresenta
# igual; com 40, qualquer uma). Quem já está dentro não cai, de outra rede entra, e senha nova dada pelo admin libera na hora.
# Não há teto por IP somando logins: seria o jeito de uma pessoa fechar o login da sala inteira.
# A tentativa é contada ANTES de conferir (sob flock) e apagada se a senha estava certa: 100 pedidos ao mesmo tempo
# não passam todos pela conta vazia. Tentativa barrada não conta — insistir não estende a espera.
# Senha nova (qualquer porta) zera a conta. Desligar sem restart: `touch $RUNDIR/login-guard/off`; por env, LOGIN_FAIL_MAX=0.
: "${LOGIN_FAIL_MAX:=10}"
: "${LOGIN_FAIL_IP_MAX:=40}"
: "${LOGIN_FAIL_WINDOW:=600}"
_lg_dir(){ printf '%s/login-guard' "${RUNDIR:-${MOJ_WORKROOT:-}/run}"; }
_lg_ua_to(){ local -n _lgu="$1"; _lgu="${HTTP_USER_AGENT:-}"; _lgu="${_lgu//[^A-Za-z0-9.\/]/_}"; (( ${#_lgu} <= 160 )) || _lgu="${_lgu: -160}"; _lgu="${_lgu:-_}"; }

# _lg_ip_to <var> — a origem: o IPv4, ou os 4 primeiros grupos do IPv6 (quem recebe um IPv6 recebe a rede /64 inteira)
_lg_ip_to(){
  local -n _lgi="$1"; local _a _h _t; local -a _p=() _q=()
  _a="$(client_ip)"; _a="${_a,,}"; [[ "$_a" == *:*.* ]] && _a="${_a##*:}"      # IPv4 escrito dentro de um IPv6
  if [[ "$_a" == *:* ]]; then
    _h="${_a%%::*}"; _t=""; [[ "$_a" == *::* ]] && _t="${_a#*::}"
    IFS=: read -ra _p <<<"$_h"; IFS=: read -ra _q <<<"$_t"
    while (( ${#_p[@]} + ${#_q[@]} < 8 )); do _p+=(0); done
    _p+=("${_q[@]}"); _a="${_p[0]:-0}_${_p[1]:-0}_${_p[2]:-0}_${_p[3]:-0}"
  fi
  _lgi="${_a:-local}"
}
_lg_gaveta_to(){ local -n _lgg="$1"; local _i _n=7 _c; for (( _i=0; _i<${#2}; _i++ )); do printf -v _c '%d' "'${2:_i:1}"; _n=$(( (_n * 31 + _c) & 65535 )); done; _lgg=".sem-conta-$(( _n % 64 ))"; }

# lg_enter <dona> <login> [sem-conta] — 0 = pode tentar (já contada; LG_FILE/LG_MARK p/ o lg_ok) | 1 = barrado (LG_RETRY segundos).
# Sem onde gravar, deixa passar: é um freio, não a tranca.
lg_enter(){
  LG_FILE=""; LG_MARK=""; LG_RETRY=0
  local d ip ua who="$2" fd line e now="$EPOCHSECONDS" w="$LOGIN_FAIL_WINDOW" a b
  local -a keep=() own=()
  [[ "$LOGIN_FAIL_MAX" =~ ^[0-9]+$ ]] && (( LOGIN_FAIL_MAX > 0 )) || return 0
  d="$(_lg_dir)"; [[ -e "$d/off" ]] && return 0
  (( ${#2} <= 200 )) || return 0
  _lg_ip_to ip; [[ -z "${3:-}" ]] || _lg_gaveta_to who "$2"
  _lg_ua_to ua
  d="$d/$1/$who"; [[ -d "$d" ]] || ( umask 077; mkdir -p "$d" ) 2>/dev/null || return 0
  exec {fd}>>"$d/$ip.lock" || return 0
  flock -w 5 "$fd" || { exec {fd}>&-; return 0; }
  if [[ -f "$d/$ip" ]]; then
    while IFS= read -r line; do
      e="${line%% *}"; [[ "$e" =~ ^[0-9]+$ ]] && (( e > now - w )) || continue
      keep+=("$line"); [[ "${line#* }" == "$ua "* ]] && own+=("$e")
    done < "$d/$ip"
  fi
  a=0; b=0
  (( ${#own[@]} >= LOGIN_FAIL_MAX ))     && a=$(( own[${#own[@]}-LOGIN_FAIL_MAX] + w - now ))
  (( ${#keep[@]} >= LOGIN_FAIL_IP_MAX )) && { line="${keep[${#keep[@]}-LOGIN_FAIL_IP_MAX]}"; b=$(( ${line%% *} + w - now )); }
  LG_RETRY=$(( a > b ? a : b ))
  if (( LG_RETRY > 0 )); then exec {fd}>&-; return 1; fi
  LG_RETRY=0; LG_MARK="$ua $BASHPID.${SRANDOM:-$RANDOM}"
  { (( ${#keep[@]} )) && printf '%s\n' "${keep[@]}"; printf '%s %s\n' "$now" "$LG_MARK"; } > "$d/$ip" 2>/dev/null
  LG_FILE="$d/$ip"
  exec {fd}>&-
  # faxina de quem já passou da janela (1 em 64; a pasta vazia sai na vez seguinte)
  (( ${SRANDOM:-$RANDOM} % 64 == 0 )) && find "$(_lg_dir)" -mindepth 2 \( -type f -mmin +60 -o -type d -empty -mmin +60 \) -delete 2>/dev/null
  return 0
}
# lg_ok [all] — a senha estava certa: sai a tentativa contada (e, com `all`, as deste navegador)
lg_ok(){
  [[ -n "${LG_FILE:-}" && -f "$LG_FILE" ]] || return 0
  local fd line ua; local -a keep=()
  ua="${LG_MARK% *}"
  exec {fd}>>"$LG_FILE.lock" || return 0
  flock -w 5 "$fd" || { exec {fd}>&-; return 0; }
  while IFS= read -r line; do
    [[ "${line#* }" == "$LG_MARK" ]] && continue
    [[ "${1:-}" == all && "${line#* }" == "$ua "* ]] && continue
    keep+=("$line")
  done < "$LG_FILE"
  if (( ${#keep[@]} )); then printf '%s\n' "${keep[@]}" > "$LG_FILE"; else rm -f "$LG_FILE"; fi
  exec {fd}>&-
}
# lg_clear <dona> <login> — senha nova: a conta das tentativas recomeça
lg_clear(){ declare -F valid_id >/dev/null && valid_id "$1" && valid_id "$2" || return 0; local d; d="$(_lg_dir)/$1/$2"; [[ -d "$d" ]] && rm -rf "$d"; return 0; }

# --- troca obrigatória (contas .admin do treino) ----------------------------------------------------------------
# Um ARQUIVO ao lado do account.json (o teste não custa processo): `users/<login>/.must-change-password`. Enquanto ele
# existe, a sessão do treino só alcança o que serve para trocar a senha (`pc_guard`, no router) e a senha não abre
# contest que usa as contas do treino. Sai quando a PRÓPRIA pessoa troca a senha (ou a recupera pelo Telegram).
pc_file(){ printf '%s/treino/users/%s/.must-change-password' "$CONTESTSDIR" "$1"; }
pc_pending(){ [[ "$1" == *.admin && -e "$CONTESTSDIR/treino/users/$1/.must-change-password" ]]; }
PC_MSG="Sua senha precisa ser trocada antes de continuar: entre no Treino Livre pelo site e troque em Perfil (/treino/perfil/)"
pc_guard(){
  local tok="" c="" l=""
  case "$1" in auth/*|treino/profile|treino/profile/password|treino/profile/photo) return 0;; esac
  _bearer_token_to tok
  [[ -n "$tok" ]] && valid_id "$tok" && [[ -f "$SESSIONDIR/$tok" ]] || return 0
  _sess_peek "$SESSIONDIR/$tok" c l
  [[ "$c" == treino && -n "$l" ]] && valid_id "$l" && pc_pending "$l" || return 0
  fail 403 "$PC_MSG" "password_change_required"
}
