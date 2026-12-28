#!/bin/bash
# smoke-reveal-model.js.sh — a máquina de estados da CERIMÔNIA DE REVELAÇÃO (web/contest/score/reveal-model.js,
# 15/12/2026), com o código REAL (reveal-model + parseICPC/numberICPC + sortICPC) no node. Garante:
#   · a cerimônia inteira termina com a tabela na ORDEM e com os NÚMEROS do placar completo do servidor;
#   · cada time ganha UMA tela da foto, com a posição FINAL do servidor (convidado sem posição; campeão = o 1º);
#   · com a sequência da rota, um envio por aperto: 1º aperto destaca, os seguintes abrem um envio cada;
#   · a contagem "a revelar" é a do CONGELADO (F − pre): tentativa depois do acerto não encolhe a contagem antes da
#     hora (a plateia deduziria o acerto); quando o aceito abre, a sobra some;
#   · sem sequência, ou com números que não fecham com o completo, a célula abre num passo (como antes);
#   · MEDALHA na tela da foto pela posição final e os números do telão (empate divide; convidado e 0 resolvido não
#     levam; números trocam só antes do 1º passo) — e ela fica com o time.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
D="$ROOT/web/contest/score"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "reveal-model: node ausente — pulando"; exit 0; }
{ sed -n '/^export function parseICPC(/,/^}/p; /^export function numberICPC(/,/^}/p' "$D/score-icpc.js"
  grep -E "^const SYS = " "$D/score-icpc.js"
  sed -n '/^export function sortICPC(/,/^}/p' "$D/score-steps.js"
  grep -v '^import ' "$D/reveal-model.js"
} | sed 's/^export //' > "$T/lib.js"
cat "$T/lib.js" - > "$T/t.js" <<'JS'
const out = [];
const ok = (k, c) => out.push(k + '=' + (c ? 1 : 0));
const H = 'flag:username:univ short:team name:univ full:A:B:Total:Penalty:LastAC:guest';
const P = (rows) => parseICPC([H, ...rows], {}, true, false);
// freeze aos 60 min. x: WA antes, depois N e Y em A (vai ao 2º); b: Y em B e uma tentativa DEPOIS do acerto
// (o congelado mostra 2/-?); a: N em B (não resolve); g: convidado, Y em A; d: sem sequência (passo único)
const frozen = P(['br:a:U:Alfa:Uni:1/300:1/-?:1:5:5:', 'br:x:U:Xis:Uni:3/-?:1/600:1:10:10:',
  'br:b:U:Beta:Uni:1/1200:2/-?:1:20:20:', 'br:c:U:Ce:Uni:1/2400::1:40:40:',
  'br:g:U:Gue:Uni:1/-?::0:0:0:1', 'br:d:U:De:Uni:1/-?::0:0:0:']);
const full = P(['br:b:U:Beta:Uni:1/1200:1/3900:2:85:65:', 'br:x:U:Xis:Uni:3/4200:1/600:2:120:70:',
  'br:a:U:Alfa:Uni:1/300:1/-:1:5:5:', 'br:c:U:Ce:Uni:1/2400::1:40:40:',
  'br:g:U:Gue:Uni:1/3660::1:61:61:1', 'br:d:U:De:Uni:1/3960::1:66:66:']);
const runs = { x: { A: { pre: 1, post: 'NY' } }, a: { B: { pre: 0, post: 'N' } }, b: { B: { pre: 0, post: 'Y' } },
  g: { A: { pre: 0, post: 'Y' } } };
const S = createReveal(frozen, full, runs, { pen: 20 });
const team = (u) => S.teams.find((t) => t.username === u);
ok('queues', !!team('x').q.A && !!team('a').q.B && !!team('b').q.B && !!team('g').q.A && team('d').q.A === null);
ok('count_from_frozen', team('b').cells.B === '0/-?2' && team('x').cells.A === '1/-?2');
ok('totals0', pendingTotals(S).cells === 5 && pendingTotals(S).subs === 2 + 1 + 2 + 1 + 1);
const ev = [];
for (let k = 0; k < 200; k++) { const e = stepReveal(S); ev.push(e); if (e.kind === 'finish' || e.kind === 'done') break; }
const order = standings(S).map((t) => t.username).join(',');
ok('final_order', order === full.teams.map((t) => t.username).join(','));
ok('final_numbers', S.teams.every((t) => { const f = full.teams.find((z) => z.username === t.username);
  return t.total === String(f.total) && t.penalty === String(f.penalty) && t.lastac === String(f.lastac)
    && JSON.stringify(t.cells) === JSON.stringify(f.probs); }));
const fixed = ev.filter((e) => e.kind === 'fixed');
ok('one_photo_each', fixed.length === 6 && new Set(fixed.map((e) => e.team.username)).size === 6);
ok('photo_place', fixed.every((e) => e.place === (full.teams.find((z) => z.username === e.team.username).place ?? null)));
ok('guest_no_place', fixed.find((e) => e.team.username === 'g').place === null);
ok('champion', fixed.filter((e) => e.champion).map((e) => e.team.username).join() === 'b');
ok('photo_order', fixed.map((e) => e.team.username).join(',') === 'd,g,c,a,x,b');
// x: destaca, abre o N (tick, falta 1), abre o Y e sobe
const xe = ev.filter((e) => e.team && e.team.username === 'x' && e.sn === 'A');
ok('x_beats', xe.map((e) => e.kind).join(',') === 'select,tick,reveal' && xe[1].left === 1 && xe[2].ok && xe[2].i === 2 && xe[2].to < xe[2].from);
// b: o aceito vem no 1º envio de 2 — a sobra some
const be = ev.filter((e) => e.team && e.team.username === 'b' && e.sn === 'B');
ok('b_ac_first', be.map((e) => e.kind).join(',') === 'select,reveal' && be[0].n === 2 && be[1].ok && be[1].i === 1 && be[1].to === 0);
// a: o único envio não é aceito — a célula vira a do completo (1/-)
const ae = ev.filter((e) => e.team && e.team.username === 'a' && e.sn === 'B');
ok('a_wrong', ae.map((e) => e.kind).join(',') === 'select,reveal' && ae[1].ok === false);
// d: sem sequência — destaca e abre de uma vez
const de = ev.filter((e) => e.team && e.team.username === 'd');
ok('d_fallback', de[0].kind === 'select' && de[0].n === null && de[1].kind === 'reveal' && de[1].i === null && de[1].ok);
ok('ends', ev[ev.length - 1].kind === 'finish' && ev[ev.length - 2].kind === 'fixed' && ev[ev.length - 2].team.username === 'b'
  && pendingTotals(S).cells === 0 && stepReveal(S).kind === 'done');
// sequência que não fecha com o completo (x: pre 0 + NY = 2 tentativas, o completo diz 3) => passo único
const S2 = createReveal(frozen, full, { x: { A: { pre: 0, post: 'NY' } }, b: { B: { pre: 0, post: '?' } } }, { pen: 20 });
ok('mismatch_fallback', S2.teams.find((t) => t.username === 'x').q.A === null && S2.teams.find((t) => t.username === 'b').q.B === null);
// resolvida nas duas visões, só a ★ difere (a estrela depende da visão): não é passo nem acerto novo
const fz2 = P(['br:a:U:Alfa:Uni:1/300*:1/-?:1:5:5:', 'br:b:U:Beta:Uni:1/1200:2/-?:1:20:20:']);
const fu2 = P(['br:b:U:Beta:Uni:1/1200*:1/3900:2:85:65:', 'br:a:U:Alfa:Uni:1/300:1/-:1:5:5:']);
const S4 = createReveal(fz2, fu2, { a: { B: { pre: 0, post: 'N' } }, b: { B: { pre: 0, post: 'Y' } } }, { pen: 20 });
const ev4 = []; for (let k = 0; k < 50 && !S4.finished; k++) ev4.push(stepReveal(S4));
const rv4 = ev4.filter((e) => e.kind === 'reveal' || e.kind === 'select');
ok('star_only_not_step', rv4.every((e) => e.sn === 'B') && S4.teams.find((t) => t.username === 'a').cells.A === '1/5'
  && standings(S4).map((t) => t.username).join() === 'b,a' && S4.teams.every((t) => { const f = fu2.teams.find((z) => z.username === t.username);
    return t.total === String(f.total) && t.penalty === String(f.penalty) && JSON.stringify(t.cells) === JSON.stringify(f.probs); }));
const bA = createReveal(fz2, fu2, null, { pen: 20 }).teams.find((t) => t.username === 'b');
ok('star_only_no_double', bA.total === '1' && bA.cells.A === '1/20*');
// sem rota (runs = null): tudo em passo único, e a cerimônia termina igual
const S3 = createReveal(frozen, full, null, { pen: 20 });
for (let k = 0; k < 200 && !S3.finished; k++) stepReveal(S3);
ok('no_runs_same_end', standings(S3).map((t) => t.username).join(',') === order);
// MEDALHAS: a ÚLTIMA colocação de cada uma; empate na fronteira divide; convidado e 0 resolvido não levam; null = nada
const M = { ouro: 1, prata: 2, bronze: 4 };
ok('medal_rule', medalOf(1, 3, M) === 'ouro' && medalOf(2, 3, M) === 'prata' && medalOf(3, 3, M) === 'bronze'
  && medalOf(4, 3, M) === 'bronze' && medalOf(5, 3, M) === null && medalOf(null, 3, M) === null
  && medalOf(1, 0, M) === null && medalOf(1, '2', M) === 'ouro' && medalOf(1, 3, null) === null
  && medalOf(1, 3, { ouro: 0, prata: 0, bronze: 1 }) === 'bronze' && medalOf(2, 3, { ouro: 0, prata: 0, bronze: 1 }) === null);
// empate em 2º (dois times dividem a posição 2, prata até 2): os DOIS levam prata; o seguinte é 4º
const tie = P(['br:p:U:P:Uni:1/10:1/10:2:20:10:', 'br:q:U:Q:Uni:1/10::1:10:10:', 'br:r:U:R:Uni::1/10:1:10:10:',
  'br:s:U:S:Uni:1/50::1:50:50:', 'br:z:U:Z:Uni:::0:0:0:', 'br:h:U:H:Uni:1/5::1:5:5:1']);
const S5 = createReveal(tie, tie, null, { pen: 20, medals: { ouro: 1, prata: 2, bronze: 4 } });
const ev5 = []; for (let k = 0; k < 80 && !S5.finished; k++) ev5.push(stepReveal(S5));
const md5 = Object.fromEntries(ev5.filter((e) => e.kind === 'fixed').map((e) => [e.team.username, e.medal]));
ok('medal_tie', md5.p === 'ouro' && md5.q === 'prata' && md5.r === 'prata' && md5.s === 'bronze' && md5.z === null && md5.h === null);
ok('medal_stays', S5.awarded.get('q') === 'prata' && S5.awarded.get('p') === 'ouro' && !S5.awarded.has('z') && !S5.awarded.has('h'));
// os números trocam ANTES do 1º passo; depois, não
const S6 = createReveal(tie, tie, null, { pen: 20 });
const t6a = setMedals(S6, { ouro: 4, prata: 4, bronze: 4 }); stepReveal(S6);
const t6b = setMedals(S6, null);
const ev6 = []; for (let k = 0; k < 80 && !S6.finished; k++) ev6.push(stepReveal(S6));
ok('medal_snapshot', t6a && !t6b && ev6.filter((e) => e.kind === 'fixed' && e.medal === 'ouro').length === 4);
ok('medal_none', S.awarded.size === 0 && fixed.every((e) => e.medal === null));
print(out.join(' '));
JS
out="$("$JSRUN" "$T/t.js" 2>&1)"
PASS=0; FAIL=0
chk(){ if [[ " $out " == *" $1=1 "* ]]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FALHOU: $2" >&2; fi; }
chk queues            "fila por célula pendente com sequência; sem ela, null"
chk count_from_frozen "a contagem a revelar é a do congelado (F − pre), não o tamanho da sequência"
chk totals0           "pendências: 5 células, 7 envios"
chk final_order       "no fim, a ORDEM do placar completo"
chk final_numbers     "no fim, total/penalidade/último AC e células do completo"
chk one_photo_each    "uma tela da foto por time"
chk photo_place       "a foto anuncia a posição FINAL do servidor"
chk guest_no_place    "convidado sem posição"
chk champion          "campeão = o 1º colocado"
chk photo_order       "fotos de baixo para cima"
chk x_beats           "x: destaca, um envio errado (falta 1), o aceito sobe"
chk b_ac_first        "b: aceito no 1º de 2 — a sobra some, sobe ao 1º"
chk a_wrong           "a: o único envio errado fecha a célula sem resolver"
chk d_fallback        "d: sem sequência, destaca e abre de uma vez"
chk ends              "a cerimônia termina (foto do campeão, finish, done) sem nada pendente"
chk mismatch_fallback "sequência que não fecha (ou com ?) = passo único"
chk no_runs_same_end  "sem a rota, termina na mesma ordem"
chk star_only_not_step "célula resolvida nas duas visões, só a ★ diferente: nenhum passo, números do completo"
chk star_only_no_double "…e o acerto não é contado de novo (total segue o do congelado)"
chk medal_rule        "medalha = a última colocação de cada uma; convidado, 0 resolvido e sem números = nada"
chk medal_tie         "empate na fronteira da prata: os dois levam prata"
chk medal_stays       "a medalha anunciada fica com o time (S.awarded)"
chk medal_snapshot    "os números trocam antes do 1º passo, não depois"
chk medal_none        "sem números, nenhuma medalha"
[[ $FAIL -eq 0 ]] || echo "saída: $out" >&2
echo "reveal-model: $PASS ok, $FAIL falhas"; [[ $FAIL -eq 0 ]]
