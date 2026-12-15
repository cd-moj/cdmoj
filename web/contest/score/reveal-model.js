// contest/score/reveal-model.js — a CERIMÔNIA DE REVELAÇÃO como máquina de estados PURA (sem DOM; 15/12/2026).
// A tela (reveal.js) só desenha e marca o tempo de cada evento; a ordem, as posições e o que cada passo abre moram
// aqui, testados no gjs (server/test/smoke-reveal-model.gjs.sh).
//
// VERDADE = o par congelado × completo do /contest/score. O que a rota /contest/reveal-runs acrescenta é só QUANTOS
// passos a célula tem: `pre` (tentativas que contam antes do freeze) e `post` (os envios depois dele, N/Y, parando no
// 1º Y). Com a sequência, a célula abre UM ENVIO por aperto (decisão do Ribas): o 1º aperto destaca a célula, cada
// aperto seguinte abre um envio — errado conta como tentativa, o aceito resolve. Sem a sequência (rota recusada,
// "?" de envio sem veredicto, números que não fecham com o completo) a célula se revela num aperto só, como antes.
//
// A contagem que aparece na célula é a do placar CONGELADO: `F/-?` já soma TODA tentativa feita depois do freeze,
// inclusive as que vieram depois de um acerto (lib/users.sh, vw()). Então os envios "a revelar" são F − pre, e não o
// tamanho da sequência — senão a plateia veria que a contagem encolheu e deduziria o acerto antes da hora. Quando o
// aceito abre, as tentativas que sobraram somem (não contam depois do acerto).
//
// ORDEM = a do gerador (sortICPC: resolvidos, penalidade, minuto do último AC) com empate pela posição no placar
// COMPLETO — no fim da cerimônia a tabela é exatamente a do servidor. A célula revelada soma resolvido/penalidade/
// último AC; quando o time não tem mais nada a revelar, os três números passam a ser os do placar completo (a conta
// do servidor manda). Posição = numberICPC (empate compartilha e consome; convidado não consome). A posição que a
// TELA DA FOTO anuncia é a FINAL do servidor (`fin.place`): com empate, a da tela pode mudar quando um empatado de
// cima ainda melhora.
import { numberICPC } from './score-icpc.js';
import { sortICPC } from './score-steps.js';

const SOLVED = /^(\d+)\/(\d+)\/?\*?$/;
const FROZEN = /^(\d+)\/-\?$/;
const lead = (v) => { const n = parseInt(String(v || ''), 10); return Number.isFinite(n) ? n : 0; };

// MEDALHAS (lib/medals.sh; números do telão): cfg = {ouro, prata, bronze} = a ÚLTIMA colocação de cada medalha, ou
// null = sem medalhas. Empate divide a posição (numberICPC), então divide a medalha; convidado (posição null) e time
// que não resolveu nenhum problema não recebem. Fonte única: a cerimônia e o placar ao vivo final chamam esta.
export function medalOf(place, solved, cfg) {
  if (!cfg || !Number.isInteger(place) || place < 1 || !(Number(solved) > 0)) return null;
  const n = (k) => (Number.isInteger(cfg[k]) && cfg[k] >= 0 ? cfg[k] : 0);
  return place <= n('ouro') ? 'ouro' : place <= n('prata') ? 'prata' : place <= n('bronze') ? 'bronze' : null;
}

// createReveal(frozen, full, runs, {pen, medals}) — frozen/full = parseICPC das duas visões; runs = o `.runs` da rota
// (ou null); medals = o cfg do medalOf (ou null)
export function createReveal(frozen, full, runs, opts = {}) {
  const pen = Number.isInteger(opts.pen) ? opts.pen : 20;
  const rank = new Map(full.teams.map((t, i) => [t.username, i]));
  const fmap = new Map(full.teams.map((t) => [t.username, t]));
  const mk = (src, f) => ({
    username: src.username, teamName: src.teamName, univShort: src.univShort, univFull: src.univFull,
    flag: src.flag, guest: !!(f || src).guest,
    cells: f === src ? {} : { ...src.probs },
    full: { ...((f && f.probs) || src.probs) },
    secs: { ...((f && f.probSecs) || {}) },
    total: String(src === f ? 0 : (src.total || 0)), penalty: String(src === f ? 0 : (src.penalty || 0)),
    lastac: String(src === f ? 0 : (src.lastac || 0)),
    fin: f ? { total: String(f.total || 0), penalty: String(f.penalty || 0), lastac: String(f.lastac || 0),
      place: f.place ?? null, gplace: f.gplace ?? null } : null,
    q: {}, done: false,
  });
  const teams = frozen.teams.map((t) => mk(t, fmap.get(t.username)));
  const have = new Set(teams.map((t) => t.username));
  full.teams.forEach((t) => { if (!have.has(t.username)) teams.push(mk(t, t)); });   // só no completo
  const probShorts = full.probShorts;
  teams.forEach((t) => {
    probShorts.forEach((sn) => {
      const v = t.cells[sn] || '', fv = t.full[sn] || '';
      if (v === fv) return;
      // já resolvida no congelado (e contada nos números dele): não é revelação — difere do completo só pela ★
      // (que depende da visão: um convidado de coorte privada, por exemplo) ou por rejulgamento. Vale o completo desde
      // já, sem passo; revelar contaria o acerto de novo e anunciaria um ACEITO que não aconteceu agora.
      if (SOLVED.test(v)) { t.cells[sn] = fv; return; }
      t.q[sn] = queueOf(v, fv, runs && runs[t.username] && runs[t.username][sn]);
      if (t.q[sn]) t.cells[sn] = shown(t.q[sn]);
    });
  });
  const S = { teams, probShorts, rank, pen, guestNum: !!full.guestNumbering, cursor: -1, sel: null, fixed: null,
    finished: false, medals: opts.medals || null, awarded: new Map() };
  standings(S);
  return S;
}
// setMedals(S, cfg) — troca os números ANTES do 1º passo (o chefe de sede ajusta na própria página); depois de começar,
// a cerimônia segue com os do início (uma medalha já anunciada não muda). rc = trocou?
export function setMedals(S, cfg) {
  if (S.cursor >= 0 || S.finished) return false;
  S.medals = cfg || null; return true;
}

// a fila de UMA célula, ou null (= revela num passo). v = a célula congelada, fv = a completa.
function queueOf(v, fv, r) {
  const m = FROZEN.exec(v);
  if (!m || !r || !Number.isInteger(r.pre) || r.pre < 0 || typeof r.post !== 'string' || !/^[NY]+$/.test(r.post)) return null;
  const y = r.post.indexOf('Y'), solved = SOLVED.test(fv);
  if (solved ? y !== r.post.length - 1 : y >= 0) return null;
  if (r.pre + r.post.length !== lead(fv)) return null;               // as tentativas do completo
  const n = lead(m[1]) - r.pre;                                       // o que o congelado diz que falta
  if (n < r.post.length || (!solved && n !== r.post.length)) return null;
  return { pre: r.pre, post: r.post.split('').map((c) => c === 'Y'), n, opened: 0, wrong: 0 };
}
// o que a célula mostra enquanto há envio a abrir: "<erros conhecidos>/-?<a revelar>"
const shown = (q) => (q.pre + q.wrong) + '/-?' + (q.n - q.opened);

export const pendingOf = (S, t) => S.probShorts.filter((sn) => (t.cells[sn] || '') !== (t.full[sn] || ''));
export function pendingTotals(S) {
  let cells = 0, subs = 0;
  S.teams.forEach((t) => pendingOf(S, t).forEach((sn) => { cells++; subs += t.q[sn] ? t.q[sn].n - t.q[sn].opened : 1; }));
  return { cells, subs };
}

// standings(S) -> a lista na ordem atual, com place/gplace carimbados (numberICPC)
export function standings(S) {
  const list = sortICPC(S.teams.slice(), S.rank);
  numberICPC(list, S.guestNum);
  return list;
}

function revealCell(S, t, sn) {
  t.cells[sn] = t.full[sn] || '';
  delete t.q[sn];
  const m = SOLVED.exec(t.cells[sn]);
  if (m) {
    const min = Math.floor((t.secs[sn] != null ? t.secs[sn] : +m[2] * 60) / 60);
    t.total = String(lead(t.total) + 1);
    t.penalty = String(lead(t.penalty) + (+m[1] - 1) * S.pen + min);
    t.lastac = String(Math.max(lead(t.lastac), min));
  }
  if (!pendingOf(S, t).length && t.fin) { t.total = t.fin.total; t.penalty = t.fin.penalty; t.lastac = t.fin.lastac; }
}

// stepReveal(S) -> evento. A tela anima conforme o `kind`:
//   start  · o cursor chega à última linha
//   select · 1º tempo: destaca a célula {team, sn, n}  (n = envios a revelar; null = revela de uma vez)
//   tick   · um envio NÃO aceito {team, sn, i, n, left}
//   reveal · a célula abre de vez {team, sn, ok, i, n, from, to}  (from/to = índice antes/depois; ok = resolveu)
//   fixed  · o time não tem mais nada a revelar: a TELA DA FOTO {team, place, gplace, champion, medal}
//            (medal = 'ouro'|'prata'|'bronze'|null; fica em S.awarded — a medalha anunciada fica com o time)
//   move   · a foto fecha e o cursor sobe · finish · passou do topo · done · já tinha terminado
export function stepReveal(S) {
  if (S.finished) return { kind: 'done' };
  if (S.fixed) {
    S.fixed = null; S.cursor--;
    if (S.cursor < 0) { S.finished = true; return { kind: 'finish' }; }
    return { kind: 'move' };
  }
  const order = standings(S);
  if (S.cursor < 0) {
    if (!order.length) { S.finished = true; return { kind: 'finish' }; }
    S.cursor = order.length - 1; return { kind: 'start' };
  }
  if (S.cursor >= order.length) S.cursor = order.length - 1;
  const t = order[S.cursor];
  const pend = pendingOf(S, t);
  if (!pend.length) {
    if (t.fin) { t.total = t.fin.total; t.penalty = t.fin.penalty; t.lastac = t.fin.lastac; }
    S.fixed = t;
    const place = t.fin ? t.fin.place : null;
    const medal = t.guest ? null : medalOf(place, t.fin ? t.fin.total : 0, S.medals);
    if (medal) S.awarded.set(t.username, medal);
    return { kind: 'fixed', team: t, place, gplace: t.fin ? t.fin.gplace : null, champion: !t.guest && place === 1, medal };
  }
  const sn = pend[0], key = t.username + '|' + sn, q = t.q[sn];
  if (S.sel !== key) { S.sel = key; return { kind: 'select', team: t, sn, n: q ? q.n - q.opened : null }; }
  const from = S.cursor;
  if (q) {
    const ok = q.post[q.opened]; q.opened++;
    const i = q.opened, n = q.n;
    if (!ok && q.opened < q.post.length) {                       // errado, e ainda há envio a abrir
      q.wrong++; t.cells[sn] = shown(q);
      return { kind: 'tick', team: t, sn, i, n, left: q.n - q.opened };
    }
    S.sel = null; revealCell(S, t, sn);
    return { kind: 'reveal', team: t, sn, ok: !!ok, i, n, from, to: standings(S).indexOf(t) };
  }
  S.sel = null; revealCell(S, t, sn);
  return { kind: 'reveal', team: t, sn, ok: SOLVED.test(t.cells[sn]), i: null, n: null, from, to: standings(S).indexOf(t) };
}
