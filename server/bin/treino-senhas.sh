#!/bin/bash
# treino-senhas.sh — a passagem das senhas do Treino Livre para hash (docs/ADMIN.md, "Senhas do Treino Livre"). Só quem opera o servidor roda.
#   treino-senhas.sh                 situação: quantas em texto, em hash, desabilitadas; quantas fracas (só leitura)
#   treino-senhas.sh converter       a PRÉVIA do que o --apply faz (só leitura)
#   treino-senhas.sh converter --apply
#       1. cria o segredo do servidor (run/secrets/password.pepper), se não existe
#       2. marca as contas .admin de senha fraca para troca obrigatória (as sessões delas em contests caem; a do treino fica,
#          e só alcança a troca) e grava a lista das outras fracas (só logins)
#       3. liga PASSWORD_HASH=y no conf do treino (daí em diante toda senha nova já nasce em hash)
#       4. converte as contas; a senha de cada pessoa continua a mesma. Varre de novo até não sobrar nenhuma em texto
#       5. confere TODAS as convertidas: a senha lida antes abre a conta depois
# Pode ser repetido: conta já em hash fica como está, e a que trocou de senha no meio do caminho também.
# ⚠ Depois do passo 3 não se volta para uma versão do código anterior a esta: ela não sabe ler o hash.
set -u
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
_DIR="$HERE/../api/v1"
source "$_DIR/lib/common.sh"; source "$_DIR/lib/roles.sh"; source "$_DIR/lib/auth.sh"; source "$_DIR/lib/users.sh"
source "$_DIR/lib/session-index.sh"; source "$_DIR/lib/team-host.sh"
set +o noglob
CMD="${1:-situacao}"; APPLY=0; [[ "${2:-}" == --apply ]] && APPLY=1
case "$CMD" in situacao|converter) ;; *) sed -n '2,15s/^# \{0,1\}//p' "$0"; exit 2;; esac
T="$CONTESTSDIR/treino"; [[ -f "$T/conf" && -d "$T/users" ]] || { echo "não achei o treino em $T" >&2; exit 1; }
W="$(mktemp -d)" || exit 1; chmod 700 "$W"; trap 'rm -rf "$W"' EXIT
say(){ printf '%s\n' "$*"; }

# a senha como o login a lê: o `$(…)` do bash corta o fim de linha do final e o byte zero, no guardado e no digitado
JQPW='def pw: (.password // "" | tostring | explode | map(select(. != 0)) | implode | until(endswith("\n") | not; .[:-1]));'
# varre <saída> — uma linha por conta, sem a senha na tela: login \t classe (texto|hash|desabilitada|sem) \t @base64 da senha (só texto)
varre(){
  find "$T/users" -mindepth 2 -maxdepth 2 -name account.json -print0 | sort -z \
    | xargs -0 -r jq -r --arg re "$_PW_RE" "$JQPW"' (input_filename | split("/") | .[-2]) as $l | pw as $p
        | [$l, (if $p == "" then "sem" elif ($p | startswith("!")) then "desabilitada" elif ($p | test($re)) then "hash" else "texto" end),
           (if $p == "" or ($p | startswith("!")) or ($p | test($re)) then "-" else ($p | @base64) end)] | @tsv' > "$1"
}
varre "$W/contas" || { echo "há account.json ilegível no treino: conserte antes" >&2; exit 1; }
nq(){ awk -F'\t' -v c="$1" '$2 == c { n++ } END { print n + 0 }' "$W/contas"; }
: > "$W/fracas"; : > "$W/fracas-admin"
while IFS=$'\t' read -r l k b; do
  [[ "$k" == texto ]] || continue
  p="$(printf '%s' "$b" | base64 -d)"; why=""; pw_policy_to why "$l" "$p"
  [[ -n "$why" ]] || continue
  if [[ "$l" == *.admin ]]; then printf '%s\n' "$l" >> "$W/fracas-admin"; else printf '%s\t%s\n' "$l" "$why" >> "$W/fracas"; fi
done < "$W/contas"
unset p b

say "contas: $(wc -l < "$W/contas") · em texto: $(nq texto) · em hash: $(nq hash) · desabilitadas: $(nq desabilitada) · sem senha: $(nq sem)"
say "senhas novas em hash (PASSWORD_HASH no conf): $(pw_hash_on treino && echo ligado || echo desligado)"
say "segredo do servidor: $([[ -s "$PASSWORD_PEPPER_FILE" ]] && echo "existe ($PASSWORD_PEPPER_FILE)" || echo "não existe")"
say "senhas em texto que a regra nova recusaria: $(wc -l < "$W/fracas-admin") de .admin, $(wc -l < "$W/fracas") das outras contas"
[[ -s "$W/fracas-admin" ]] && sed 's/^/  .admin fraca: /' "$W/fracas-admin"
say "trocas obrigatórias pendentes: $(find "$T/users" -mindepth 2 -maxdepth 2 -name .must-change-password | wc -l)"
[[ "$CMD" == converter ]] || exit 0
if (( ! APPLY )); then say; say "PRÉVIA: nada foi gravado. Com --apply: marca as .admin fracas, liga o hash e converte $(nq texto) contas."; exit 0; fi

novo=0; [[ -e "$PASSWORD_PEPPER_FILE" ]] || novo=1
mkdir -p "$(dirname "$PASSWORD_PEPPER_FILE")" && _pw_tool init || { echo "falha no segredo do servidor; nada foi mudado" >&2; exit 1; }
# prova de ida e volta ANTES de mexer em conta
h="$(printf 'prova' | _pw_tool hash)" && pw_match treino "$h" prova; r1=$?; pw_match treino "${h:-x}" outra; r2=$?
(( r1 == 0 && r2 == 1 )) || { (( novo )) && rm -f "$PASSWORD_PEPPER_FILE"; echo "o hash não confere com ele mesmo; nada foi mudado" >&2; exit 1; }
while IFS= read -r l; do ( umask 077; : > "$(pc_file "$l")" ); done < "$W/fracas-admin"
# a sessão que uma delas já tem num contest que usa as contas do treino cai: a trava da troca vale na do treino
if [[ -s "$W/fracas-admin" && -d "$SESSIONDIR" ]]; then
  while IFS= read -r l; do printf 'LOGIN=%s\nLOGIN=%q\n' "$l" "$l"; done < "$W/fracas-admin" | sort -u > "$W/pat"
  grep -rlxFf "$W/pat" "$SESSIONDIR" 2>/dev/null | while IFS= read -r f; do
    _c=""; _l=""; _sess_peek "$f" _c _l; [[ -n "$_c" && "$_c" != treino && "$(_users_source "$_c")" == treino ]] && printf '%s\t%s\n' "$_c" "$_l"
  done | sort -u > "$W/sess"
  ns=0; while IFS=$'\t' read -r c l; do n="$(remove_contest_sessions "$c" "$l")"; ns=$(( ns + ${n:-0} )); done < "$W/sess"
  say "sessões de contest encerradas (contas marcadas): $ns"
fi
if [[ -s "$W/fracas" ]]; then
  mkdir -p "$RUNDIR/secrets"; ( umask 077; cp "$W/fracas" "$RUNDIR/secrets/senhas-fracas.tsv" ); say "logins de senha fraca (para o aviso): $RUNDIR/secrets/senhas-fracas.tsv"
fi
if ! grep -qx 'PASSWORD_HASH=y' "$T/conf"; then      # no conf mesmo com o segredo no lugar: sem ele, a gravação falha em vez de sair em texto
  c="$(mktemp "$T/conf.XXXXXX")" && { grep -v '^PASSWORD_HASH=' "$T/conf"; echo 'PASSWORD_HASH=y'; } > "$c" \
    && bash -n "$c" && chmod --reference="$T/conf" "$c" && mv -f "$c" "$T/conf" || { rm -f "$c"; echo "falha ao gravar o conf; nada foi convertido" >&2; exit 1; }
fi
grep -qx 'PASSWORD_HASH=y' "$T/conf" || { echo "o conf não ligou; nada foi convertido" >&2; exit 1; }

# converte_passo — as contas em texto de $W/contas; soma em $n, $pulou e $falha, e acrescenta "hash base64" ao $W/feitas
n=0; pulou=0; falha=0; : > "$W/feitas"
converte_passo(){
  local l b h f t
  awk -F'\t' '$2 == "texto"' "$W/contas" > "$W/alvo"
  cut -f3 "$W/alvo" | _pw_tool lines > "$W/hashes" && [[ "$(wc -l < "$W/alvo")" == "$(wc -l < "$W/hashes")" ]] || return 1
  while IFS=$'\t' read -r l _ b h; do
    f="$T/users/$l/account.json"; t="$(mktemp "$f.XXXXXX")" || { falha=$((falha+1)); continue; }
    # só troca se a senha ainda é a que foi lida: quem trocou a senha neste meio-tempo já tem outra
    # (o par vai por arquivo: argumento de processo aparece na lista de processos)
    printf '%s\n%s' "$b" "$h" > "$W/par"
    if jq -c --rawfile x "$W/par" "$JQPW"' ($x | split("\n")) as $x
         | if (pw | @base64) == $x[0] then .password = $x[1] else error("mudou") end' "$f" > "$t" 2>/dev/null; then
      if mv -f "$t" "$f"; then n=$((n+1)); printf '%s %s\n' "$h" "$b" >> "$W/feitas"; else falha=$((falha+1)); fi
    else rm -f "$t"; pulou=$((pulou+1)); fi
  done < <(paste "$W/alvo" "$W/hashes")
}
# conta criada, ou senha trocada, entre a leitura e a gravação do conf ainda saiu em texto: varre até zerar
for volta in 1 2 3 4 5; do
  converte_passo || { echo "falha ao calcular os hashes na volta $volta; as contas que faltam seguem em texto e entram normalmente (rode de novo)" >&2; exit 1; }
  varre "$W/contas" || { echo "não consegui reler as contas (rode de novo)" >&2; exit 1; }
  [[ "$(nq texto)" == 0 ]] && break
done
resta="$(nq texto)"
say "convertidas: $n · mudaram no meio: $pulou · falhas: $falha · ainda em texto: $resta"
_pw_tool check < "$W/feitas" > "$W/conf" || { echo "a conferência não terminou" >&2; exit 1; }
ruim="$(grep -cvx ok "$W/conf")"
say "conferidas: $(wc -l < "$W/conf") de $n, $ruim sem conferir"
say "GUARDE UMA CÓPIA de $PASSWORD_PEPPER_FILE fora desta máquina: sem ele nenhuma senha do treino confere."
(( falha == 0 && ruim == 0 && resta == 0 )) && [[ "$(wc -l < "$W/conf")" == "$n" ]]
