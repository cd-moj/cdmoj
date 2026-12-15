// contest/score/score-steps.js — "UMA MUDANÇA POR VEZ" no placar ao vivo (decisão do Ribas, 15/12/2026).
//
// O placar chega a cada 30–60 s como um TXT inteiro: entre dois polls vários times mudaram juntos. Para a plateia
// enxergar quem subiu, a atualização vira uma SEQUÊNCIA de quadros — cada quadro aplica a mudança de um time (ou de
// um grupo, num placar grande) sobre o anterior. Os quadros do meio são reordenados AQUI, com a mesma regra do
// gerador (resolvidos ↓, penalidade ↑, minuto do último AC ↑; empate = a ordem que está NA TELA, para nada se mexer
// à toa — time que não estava lá vem depois, na ordem do servidor); o ÚLTIMO quadro é
// sempre o `parsed` do servidor, intocado — a classificação que fica na tela é a dele, nunca a desta conta.
//
// Ordem: as mudanças sem acerto novo (tentativa, congelado) saem juntas no 1º quadro — não movem linha nenhuma —;
// as com acerto saem na ordem do instante do acerto (probSecs). Função PURA (sem DOM): smoke-score-steps.gjs.sh.
import { numberICPC } from './score-icpc.js';
import { numberOBI } from './score-obi.js';

const sig = (t) => JSON.stringify([t.probs, t.total, t.penalty, t.lastac, t.guest, t.teamName, t.flag]);
const SOLVED = /^\d+\/\d+\*?$/;

// planSteps(prev, next, {max}) -> [estado, …, next]. `estado` = cópia rasa de `next` com outra lista de times.
// Sem `prev` comparável (outro modo, outros problemas), sem mudança ou `max` <= 1: [next].
export function planSteps(prev, next, opts = {}) {
  const max = Math.max(1, opts.max | 0 || 1);
  if (!next || !prev || prev.mode !== next.mode || (next.mode !== 'icpc' && next.mode !== 'obi')) return [next];
  if ((prev.probShorts || []).join('\u0001') !== (next.probShorts || []).join('\u0001')) return [next];
  if (max <= 1) return [next];
  const old = new Map(prev.teams.map((t) => [t.username, t]));
  // desempate dos quadros do meio: a posição NA TELA (prev); quem não estava, depois, na ordem do servidor
  const rank = new Map(prev.teams.map((t, i) => [t.username, i]));
  next.teams.forEach((t, i) => { if (!rank.has(t.username)) rank.set(t.username, 1e6 + i); });
  const changes = [];
  next.teams.forEach((t, i) => {
    const o = old.get(t.username);
    if (o && sig(o) === sig(t)) return;
    let at = -1;   // instante do acerto NOVO mais antigo (s); -1 = sem acerto novo
    if (next.mode === 'icpc') {
      for (const sn of next.probShorts) {
        if (!SOLVED.test(t.probs[sn] || '') || (o && SOLVED.test(o.probs[sn] || ''))) continue;
        const s = t.probSecs && t.probSecs[sn];
        if (typeof s === 'number' && (at < 0 || s < at)) at = s;
      }
    } else if (!o || Number(t.total) > Number(o.total)) at = i;   // OBI: sem instante — a ordem do servidor
    changes.push({ t, at, i });
  });
  if (!changes.length) return [next];
  const quiet = changes.filter((c) => c.at < 0);
  const loud = changes.filter((c) => c.at >= 0).sort((a, b) => a.at - b.at || a.i - b.i);
  // grupos: o "quieto" num só; os acertos repartidos em até `max - (quieto ? 1 : 0)` quadros
  const groups = [];
  if (quiet.length) groups.push(quiet);
  const room = Math.max(1, max - groups.length);
  const per = Math.ceil(loud.length / room) || 1;
  for (let k = 0; k < loud.length; k += per) groups.push(loud.slice(k, k + per));
  if (groups.length <= 1) return [next];
  const cur = new Map(old);
  const states = [];
  groups.slice(0, -1).forEach((g) => {
    g.forEach((c) => cur.set(c.t.username, c.t));
    states.push(frame(next, [...cur.values()], rank));
  });
  states.push(next);
  return states;
}

// sortICPC(list, rank) — a ORDEM do gerador (updatescore-icpc.sh): resolvidos ↓, penalidade ↑, minuto do último AC
// ↑; empate = `rank` (Map login -> índice; quem não está nele vai para o fim). Ordena NO LUGAR. Fonte única dos
// quadros do placar ao vivo e da cerimônia de revelação (reveal-model.js).
export function sortICPC(list, rank) {
  const far = 1e9;
  const r = (t) => (rank && rank.has(t.username) ? rank.get(t.username) : far);
  return list.sort((a, b) => (Number(b.total) || 0) - (Number(a.total) || 0)
    || (Number(a.penalty) || 0) - (Number(b.penalty) || 0)
    || (Number(a.lastac) || 0) - (Number(b.lastac) || 0)
    || r(a) - r(b));
}

// um quadro: ordena pela regra do gerador e renumera (sem mexer nos objetos de `prev`/`next`)
function frame(next, teams, rank) {
  const far = 1e9;
  const r = (t) => (rank.has(t.username) ? rank.get(t.username) : far);
  const list = teams.map((t) => ({ ...t }));
  if (next.mode === 'icpc') {
    sortICPC(list, rank);
    numberICPC(list, !!next.guestNumbering);
  } else {
    list.sort((a, b) => (Number(b.total) || 0) - (Number(a.total) || 0) || r(a) - r(b));
    numberOBI(list);
  }
  return { ...next, teams: list, _frame: true };
}
