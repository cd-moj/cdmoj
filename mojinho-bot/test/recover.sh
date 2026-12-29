#!/bin/bash
# recover.sh — os textos de RECUPERAÇÃO de conta do mojinho (07/12/2026; a página /treino/recuperar/ ensina o caminho
# e cita estas respostas). API falsa (funções sobrescritas depois de carregar o bot até o loop principal). Casos:
#   · /trocarsenha ok → login + senha nova + o endereço do treino;
#   · /trocarsenha sem vínculo → manda conferir o Telegram do cadastro e aponta /treino/recuperar/ e o cadastro;
#   · /trocarsenha em grupo → recusa sem chamar a API;
#   · /start sem nonce e /help → citam o /trocarsenha.
set -u
HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${3:-}"; ((fail++)); fi; }
printf 'BOT_TOKEN=mojb_fake\n' > "$T/bot.conf"
printf '123456:ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef\n' > "$T/token"   # token falso do Telegram (o bot exige o formato)
sed -n '1,/^# LOOP PRINCIPAL/p' "$HERE/../mojinho-api.sh" | sed 's|^BOTDIR=.*|BOTDIR="'"$T"'"|' > "$T/bot-funcs.sh"
sed -i 's|^\(\s*\)while true; do|\1: ; while false; do|' "$T/bot-funcs.sh"
source "$T/bot-funcs.sh" 2>/dev/null
MOJ_WEB="https://moj.example"; MOJ_CONTEST=treino; FROM_ID=777
# API falsa: o caso do teste em $T/resp; registra a rota chamada
api_json(){ printf '%s %s\n' "$1" "$2" >> "$T/calls"; cat "$T/resp"; printf '\nHTTP 200'; }
txt(){ jq -r '.text' <<<"$SUBMITJSON"; }
run(){ local f="$1" r="$2"; shift 2; : > "$T/calls"; SUBMITJSON=''; printf '%s' "$r" > "$T/resp"; "$f" "$@"; }

echo "== /trocarsenha com vínculo =="
REPLYTO=777
run trocarsenha '{"success":true,"status":"ok","login":"ana.souza","password":"a1b2c3d4"}'
ck "chamou o recover-password"            'grep -qx "POST /treino/recover-password" "$T/calls"'
ck "traz o login"                         '[[ "$(txt)" == *"login: <b>ana.souza</b>"* ]]'
ck "traz a senha nova"                    '[[ "$(txt)" == *"senha: <code>a1b2c3d4</code>"* ]]'
ck "traz o endereço do treino"            '[[ "$(txt)" == *"https://moj.example/treino/"* ]]'
ck "vai como HTML"                        '[[ "$(jq -r .parse_mode <<<"$SUBMITJSON")" == HTML ]]'

echo "== /trocarsenha sem vínculo =="
run trocarsenha '{"success":true,"status":"not_linked"}'
ck "diz que não está vinculado"           '[[ "$(txt)" == *"não está vinculado a nenhuma conta"* ]]'
ck "manda conferir o Telegram do cadastro" '[[ "$(txt)" == *"outra conta do Telegram"* ]]'
ck "aponta a página de ajuda"             '[[ "$(txt)" == *"https://moj.example/treino/recuperar/"* ]]'
ck "aponta o cadastro (conta nova)"       '[[ "$(txt)" == *"https://moj.example/treino/cadastro/"* ]]'

echo "== /trocarsenha num grupo =="
REPLYTO=-100123
run trocarsenha '{"success":true,"status":"ok","login":"x","password":"y"}'
ck "recusa no grupo"                      '[[ "$(txt)" == *"não pode ser usado em grupo"* ]]'
ck "sem chamar a API"                     '[[ ! -s "$T/calls" ]]'

echo "== /start sem nonce e /help =="
REPLYTO=777
run start '' ''
ck "/start fala do cadastro"              '[[ "$(txt)" == *"https://moj.example/treino/cadastro/"* ]]'
ck "/start cita o /trocarsenha"           '[[ "$(txt)" == *"<b>/trocarsenha</b>"* ]]'
ck "/start não chama a API"               '[[ ! -s "$T/calls" ]]'
run help '' ''
ck "/help: /trocarsenha dá login e senha" '[[ "$(txt)" == *"/trocarsenha</b> (login e senha nova)"* ]]'

echo "RESULT: $pass passed, $fail failed"
(( fail == 0 ))
