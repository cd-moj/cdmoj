#!/bin/bash
# smoke-treino-recuperar.sh — "Esqueci o login ou a senha" do TREINO (07/12/2026): a página estática
# web/treino/recuperar/ ensina o /trocarsenha do mojinho, e ela, o topo (web/shared/ui.js) e o bot têm de dizer a MESMA
# coisa. Afirma, sem subir nada:
#   · o @ do botão é o TELEGRAM_BOT_USERNAME padrão (server/etc/common.conf) — a página é estática, não o lê;
#   · a conversa de exemplo é a resposta do bot (as linhas "Nova senha para", "login:", "senha:", "Acesse:");
#   · conta sem Telegram não se recupera: a página manda ao cadastro e NÃO oferece e-mail (decisão do Ribas);
#   · a página não consulta conta (nenhum fetch/apiGet/apiPost no JS dela — "esse login existe?" não);
#   · o topo só oferece o link no treino, e o convite dentro do erro só no bad_creds;
#   · o bot, quando o Telegram não tem conta, manda conferir o Telegram do cadastro e aponta a página.
# O comportamento na tela (link, erro, link avulso escondido, login certo redesenha o topo) foi conferido no Chrome.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
pass=0; fail=0
ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1"; ((fail++)); fi; }
H="$ROOT/web/treino/recuperar/index.html"; J="$ROOT/web/treino/recuperar/recuperar.js"
U="$ROOT/web/shared/ui.js"; B="$ROOT/mojinho-bot/mojinho-api.sh"; C="$ROOT/server/etc/common.conf"

echo "== a página =="
ck "existe (html + js)" '[[ -s "$H" && -s "$J" ]]'
bot="$(sed -n 's/.*TELEGRAM_BOT_USERNAME:=\([A-Za-z0-9_]*\).*/\1/p' "$C" | head -1)"
ck "o @ do bot é o do common.conf ($bot)" '[[ -n "$bot" ]] && grep -q "href=\"https://t.me/$bot\"" "$H" && grep -q "@$bot<" "$H"'
ck "ensina o /trocarsenha" 'grep -q "<code id=\"cmd\">/trocarsenha</code>" "$H"'
# a conversa de exemplo: cada linha da resposta do bot está na página
for l in 'Nova senha para <i>' 'login: <b>' 'senha: <code>' 'Acesse: '; do
  ck "conversa = bot: '$l'" 'grep -qF "$l" "$B" && grep -qF "$l" "$H"'
done
ck "sem Telegram: manda ao cadastro" 'grep -q "href=\"/treino/cadastro/\"" "$H"'
ck "não oferece e-mail (nem mailto nem contato)" '! grep -qiE "mailto:|@naquadah|/version.json" "$H" "$J"'
ck "não consulta conta" '! grep -qE "fetch\\(|apiGet|apiPost" "$J"'
# (o i18n-coverage.sh faz o mesmo no web/ inteiro; aqui, com um parser de HTML — tag de várias linhas não engana)
miss="$(python3 -I - "$H" <<'PYH'
import sys
from html.parser import HTMLParser
class P(HTMLParser):
    def __init__(s): super().__init__(); s.bad = []; s.n = 0
    def handle_starttag(s, tag, attrs):
        a = dict(attrs)
        for k in a:
            if k.startswith('data-en'):
                s.n += 1
                if 'data-es' + k[len('data-en'):] not in a: s.bad.append(tag + ' ' + k)
p = P(); p.feed(open(sys.argv[1], encoding='utf-8').read())
print(p.n, ' '.join(p.bad))
PYH
)"
ck "trilíngue: todo data-en tem o data-es na mesma tag ($miss)" '[[ "$miss" =~ ^[1-9][0-9]*\ ?$ ]]'

echo "== o topo (renderAuthArea) =="
ck "o link do topo leva à página" 'grep -q "href: '"'"'/treino/recuperar/'"'"'" "$U"'
ck "só no treino" 'awk "/forgot = el\\(/{print prev} {prev=\$0}" "$U" | grep -q "contest === '"'"'treino'"'"'"'
ck "convite no erro só com bad_creds" 'grep -q "contest === '"'"'treino'"'"' && e.code === '"'"'bad_creds'"'"'" "$U"'

echo "== o bot =="
nl="$(awk '/status" == not_linked/{f=1; next} f && /set_text/{print; exit}' "$B")"
ck "sem vínculo: aponta a página" '[[ "$nl" == *"/treino/recuperar/"* ]]'
ck "sem vínculo: manda conferir o Telegram do cadastro" '[[ "$nl" == *"outra conta do Telegram"* ]]'
ck "/start cita o /trocarsenha" 'awk "/^start\\(\\)/,/^}/" "$B" | grep -q "/trocarsenha"'

echo "RESULT: $pass passed, $fail failed"
(( fail == 0 ))
