#!/bin/bash
# smoke-score-steps.js.sh — "UMA MUDANÇA POR VEZ" do placar ao vivo (web/contest/score/score-steps.js, 15/12/2026).
# A atualização do poll vira uma sequência de quadros; os do meio são reordenados no navegador e o ÚLTIMO tem de ser
# o placar do servidor, intocado. Extrai o código REAL (planSteps + numberICPC/numberOBI + parseICPC/parseOBI) e roda
# no node. Garante:
#   · sem mudança, outro modo ou outros problemas = um quadro só (o do servidor);
#   · tentativa sem acerto sai no 1º quadro; os acertos, um por quadro, na ordem do instante do acerto;
#   · quadro do meio: reordenado pela regra do gerador e renumerado (empate compartilha; convidado não consome);
#   · o último quadro É o objeto do servidor (===) e nada do `prev`/`next` é alterado;
#   · `max` limita os quadros (placar grande).
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
D="$ROOT/web/contest/score"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "score-steps: node ausente — pulando"; exit 0; }
{ sed -n '/^export function parseICPC(/,/^}/p; /^export function numberICPC(/,/^}/p' "$D/score-icpc.js"
  sed -n '/^export function parseOBI(/,/^}/p; /^export function numberOBI(/,/^}/p' "$D/score-obi.js"
  grep -E "^const SYS = " "$D/score-icpc.js"
  grep -v '^import ' "$D/score-steps.js"
} | sed 's/^export //' > "$T/lib.js"
# parseOBI usa outro SYS: o do ICPC é superconjunto (as colunas a mais não existem no TXT do OBI)
cat "$T/lib.js" - > "$T/t.js" <<'JS'
const out = [];
const ok = (k, c) => out.push(k + '=' + (c ? 1 : 0));
const H = 'flag:username:univ short:team name:univ full:A:B:Total:Penalty:LastAC:guest';
const P = (rows) => parseICPC([H, ...rows], {}, true, false);
// prev: a 1º (1 AC), b e c zerados, g convidado
const prev = P(['br:a:U:Alfa:U:1/600::1:10:10:', 'br:b:U:Beta::::0:0:0:', 'br:c:U:Gama:::1/-:0:0:0:', 'br:g:U:Conv:::::0:0:0:1']);
const snap = JSON.stringify(prev);
// next: c tentou de novo (sem acerto), g (convidado) acertou B a 1 min, b acertou B aos 5 e A aos 20 — b fica em 1º
const next = P(['br:b:U:Beta::1/1200:1/300:2:25:20:', 'br:g:U:Conv:::1/60:1:1:1:1', 'br:a:U:Alfa:U:1/600::1:10:10:', 'br:c:U:Gama:::2/-:0:0:0:']);
const nsnap = JSON.stringify(next);
ok('same', planSteps(next, next, { max: 10 }).length === 1);
ok('mode', planSteps({ ...prev, mode: 'obi' }, next, { max: 10 })[0] === next);
ok('probs', planSteps({ ...prev, probShorts: ['A'] }, next, { max: 10 }).length === 1);
const st = planSteps(prev, next, { max: 10 });
// quadros: [c tentou] [g acertou a 1 min] [b acertou (instante = o mais antigo dos novos, 300 s) = o do servidor]
ok('count', st.length === 3);
ok('last_is_server', st[st.length - 1] === next);
const order = (s) => s.teams.map((t) => t.username).join(',');
const place = (s, u) => s.teams.find((t) => t.username === u).place;
// 1º quadro: só a tentativa do c — ninguém se mexe, a célula muda
ok('quiet_first', order(st[0]) === 'a,b,c,g' && st[0].teams.find((t) => t.username === 'c').probs.B === '2/-');
// 2º quadro: g (convidado) aplicado: sobe sem tomar posição — a segue 1º
ok('guest_frame', order(st[1]).startsWith('g,a') && place(st[1], 'a') === 1 && place(st[1], 'g') == null);
ok('no_mutation', JSON.stringify(prev) === snap && JSON.stringify(next) === nsnap);
// empate no quadro do meio: dois times com o mesmo (total, penalidade, último AC) compartilham a posição
const p2 = P(['br:x:U:X:::::0:0:0:', 'br:y:U:Y:::::0:0:0:', 'br:z:U:Z:::::0:0:0:']);
const n2 = P(['br:x:U:X::1/600::1:10:10:', 'br:y:U:Y::1/600::1:10:10:', 'br:z:U:Z:::1/1800:1:30:30:']);
const s2 = planSteps(p2, n2, { max: 10 });
ok('tie_count', s2.length === 3);   // x e y no MESMO instante: um quadro por acerto, na ordem do servidor
ok('chrono', s2.length === 3 && s2[0].teams[0].username === 'x' && order(s2[1]).startsWith('x,y'));
const s3 = planSteps(P(['br:x:U:X:::::0:0:0:', 'br:y:U:Y:::::0:0:0:']), P(['br:y:U:Y::1/600::1:10:10:', 'br:x:U:X::1/600::1:10:10:']), { max: 10 });
ok('tie_place', s3.length === 2 && s3[0].teams.length === 2);
// max: 5 acertos em 2 quadros
const many = P(['br:a:U:A:::::0:0:0:', 'br:b:U:B:::::0:0:0:', 'br:c:U:C:::::0:0:0:', 'br:d:U:D:::::0:0:0:', 'br:e:U:E:::::0:0:0:']);
const manyN = P(['br:a:U:A::1/60::1:1:1:', 'br:b:U:B::1/120::1:2:2:', 'br:c:U:C::1/180::1:3:3:', 'br:d:U:D::1/240::1:4:4:', 'br:e:U:E::1/300::1:5:5:']);
ok('max2', planSteps(many, manyN, { max: 2 }).length === 2);
ok('max1', planSteps(many, manyN, { max: 1 }).length === 1);
ok('max10', planSteps(many, manyN, { max: 10 }).length === 5);
// quadro do meio renumerado: depois do 1º acerto (a aos 1 min), a é 1º e os outros dividem o 2º
const m = planSteps(many, manyN, { max: 10 });
ok('renumber', place(m[0], 'a') === 1 && place(m[0], 'b') === 2 && place(m[0], 'e') === 2);
// OBI: sobe a nota
const HO = 'username:team name:A:B:Total';
const o1 = parseOBI([HO, 'p:P:10:0:10', 'q:Q:0:0:0']), o2 = parseOBI([HO, 'q:Q:100:0:100', 'p:P:10:0:10']);
const os = planSteps(o1, o2, { max: 10 });
ok('obi', os[os.length - 1] === o2 && os.length === 1);
print(out.join(' '));
JS
out="$("$JSRUN" "$T/t.js" 2>&1)"
PASS=0; FAIL=0
chk(){ if [[ " $out " == *" $1=1 "* ]]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FALHOU: $2" >&2; fi; }
chk same           "sem mudança: um quadro só"
chk mode           "outro modo: um quadro só, o do servidor"
chk probs          "outros problemas: um quadro só"
chk count          "tentativa + 2 acertos = 3 quadros"
chk last_is_server "o último quadro É o placar do servidor (===)"
chk quiet_first    "a tentativa sem acerto sai no 1º quadro, sem mexer na ordem"
chk guest_frame    "convidado sobe no quadro do meio sem consumir posição"
chk no_mutation    "prev/next intocados"
chk tie_count      "acertos no mesmo instante: um quadro por acerto"
chk chrono         "…na ordem do servidor"
chk tie_place      "empate no quadro do meio"
chk max2           "max=2: 5 acertos em 2 quadros"
chk max1           "max=1: um quadro"
chk max10          "max=10: um acerto por quadro"
chk renumber       "quadro do meio renumerado (empate compartilha a posição)"
chk obi            "OBI: o último quadro é o do servidor"
[[ $FAIL -eq 0 ]] || echo "saída: $out" >&2
echo "score-steps: $PASS ok, $FAIL falhas"; [[ $FAIL -eq 0 ]]
