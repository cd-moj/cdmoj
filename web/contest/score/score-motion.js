// contest/score/score-motion.js — o MOVIMENTO do placar: a linha que desliza até a posição nova, a célula que
// mudou e o balão que sobe no acerto. FONTE ÚNICA do placar ao vivo (score.js) e da cerimônia de revelação
// (reveal.js) — o protótipo aprovado pelo Ribas em 15/12/2026 é o molde.
//
// Técnica: FLIP. Antes de trocar a tabela, `snapRows` anota onde cada linha estava NA TELA (chave = `data-u`, o
// login cru que os renderizadores carimbam no <tr>); depois da troca, `flipRows` põe cada linha de volta no lugar
// antigo com `transform` e a solta até o lugar novo. Só anima o que aparece na tela (linha que sai e chega fora da
// janela troca sem animar; a que entra vem da borda) — num placar de 2.000 times o resto não custa nada.
//
// "A tela" é a janela, ou a caixa com rolagem que o chamador passar em `view` (a cerimônia de revelação põe o placar
// numa caixa própria): `viewBand(view)` dá a faixa visível.
//
// Quem decide SE anima é o chamador (caixa "Desabilitar animação", `prefers-reduced-motion`, aba oculta); daqui só
// sai movimento quando pedido. CSS: bloco "MOVIMENTO DO PLACAR" do /shared/ui.css (classes `mo-*`).
import { balloonEdge } from './score-colors.js';

const RM = typeof matchMedia === 'function' ? matchMedia('(prefers-reduced-motion: reduce)') : null;
export const reducedMotion = () => !!(RM && RM.matches);

// snapRows(scope) -> Map login -> topo da linha na TELA (px). `scope` = o contêiner da tabela.
export function snapRows(scope) {
  const m = new Map();
  if (!scope) return m;
  scope.querySelectorAll('tbody tr[data-u]').forEach((tr) => m.set(tr.dataset.u, tr.getBoundingClientRect().top));
  return m;
}

const durOf = (d) => Math.min(1250, 600 + Math.sqrt(d) * 13);
// a faixa VISÍVEL [topo, base] em coordenadas da tela: a janela, ou a caixa `view` cortada pela janela
function viewBand(view) {
  const wh = window.innerHeight || 800;
  if (!view) return [0, wh];
  const r = view.getBoundingClientRect();
  return [Math.max(0, r.top), Math.min(wh, r.bottom)];
}

// flipRows(tbody, before, {trail, view}) -> duração (ms) da maior viagem; 0 = nada se mexeu.
// trail: a linha que SUBIU fica com um rastro verde que se apaga (o "subiu" do resolver do ICPC).
export function flipRows(tbody, before, opts = {}) {
  if (!tbody || !before || !before.size) return 0;
  const [vt, vb] = viewBand(opts.view);
  const moves = [];
  for (const tr of tbody.rows) {
    const u = tr.dataset.u; if (u == null) continue;
    let from = before.get(u); if (from == null) continue;
    const r = tr.getBoundingClientRect(), to = r.top;
    if (Math.abs(from - to) < 1) continue;
    const lo = vt - r.height, hi = vb;
    const inFrom = from > lo && from < hi, inTo = to > lo && to < hi;
    if (!inFrom && !inTo) continue;               // longe da tela: troca sem animar
    if (!inFrom) from = from < lo ? lo : hi;      // entra pela borda da tela
    moves.push([tr, from - to]);
  }
  if (!moves.length) return 0;
  for (const [tr, dy] of moves) {
    tr.style.transition = 'none'; tr.style.transform = 'translateY(' + dy + 'px)';
    tr.classList.add('mo-mv'); if (dy > 0) tr.classList.add('mo-up');
  }
  tbody.getBoundingClientRect();                  // força o layout com as linhas no lugar ANTIGO
  let longest = 0;
  for (const [tr, dy] of moves) {
    const d = durOf(Math.abs(dy)); longest = Math.max(longest, d);
    tr.style.transition = 'transform ' + d + 'ms cubic-bezier(.2,.7,.2,1)'; tr.style.transform = '';
    let done = false;
    const end = () => {
      if (done) return; done = true;
      tr.classList.remove('mo-mv', 'mo-up'); tr.style.transition = ''; tr.style.transform = '';
      if (dy > 0 && opts.trail) { tr.classList.add('mo-trail'); setTimeout(() => tr.classList.remove('mo-trail'), 2000); }
    };
    tr.addEventListener('transitionend', (e) => { if (e.target === tr) end(); }, { once: true });
    setTimeout(end, d + 80);
  }
  return longest;
}

// ---- células -----------------------------------------------------------------------------------------------
// O que cada célula virou: a classe de efeito sai da TRANSIÇÃO (era × ficou), nunca só do valor novo.
const SOLVED = /^\d+\/\d+\*?$/;
export function cellKind(v, mode) {
  v = String(v || '');
  if (mode === 'obi') return v === '' ? 'empty' : (parseInt(v, 10) > 0 ? 'ok' : 'try');
  if (!v) return 'empty';
  if (SOLVED.test(v)) return 'ok';
  if (/^\d+\/-\?/.test(v)) return 'frz';
  if (/^\d+\/-/.test(v)) return 'try';
  return 'other';
}

// cellChanges(prevCells, table, mode) -> [{td, kind, was, v, sn, u, fts}] das células que MUDARAM.
// prevCells: Map 'login|sn' -> valor, do quadro anterior (`cellsOf`). Célula de quem não existia antes não conta
// (time novo no placar não é "acerto").
export function cellChanges(prevCells, table, mode, only) {
  const out = [];
  if (!prevCells || !table) return out;
  for (const tr of table.tBodies[0] ? table.tBodies[0].rows : []) {
    const u = tr.dataset.u; if (u == null || (only && !only.has(u))) continue;
    for (const td of tr.querySelectorAll('td[data-sn]')) {
      const key = u + '|' + td.dataset.sn;
      if (!prevCells.has(key)) continue;
      const was = prevCells.get(key), v = td.dataset.v || '';
      if (was === v) continue;
      out.push({ td, u, sn: td.dataset.sn, was, v, kind: td.dataset.sn === '_tot' ? 'tot' : cellKind(v, mode), wasKind: cellKind(was, mode) });
    }
  }
  return out;
}

// cellsOf(table) -> Map 'login|sn' -> valor (o "antes" do próximo quadro)
export function cellsOf(table) {
  const m = new Map();
  if (!table || !table.tBodies[0]) return m;
  for (const tr of table.tBodies[0].rows) {
    const u = tr.dataset.u; if (u == null) continue;
    for (const td of tr.querySelectorAll('td[data-sn]')) m.set(u + '|' + td.dataset.sn, td.dataset.v || '');
  }
  return m;
}

// applyCellFx(changes, {host, color(sn), maxBalloons, mode, view}) -> [{x, y, color}] — marca as células e devolve
// onde soltar os balões (`releaseBalloons`). ⚠ Chame ANTES do `flipRows`: a posição do balão é a FINAL da célula —
// depois do FLIP a linha está de volta no lugar antigo (às vezes fora da tela) e o balão nunca sairia.
// ACERTO novo: brilho + o ponto infla + (na tela) um balão desenhado SOBE da célula — o ponto da cor fica, o balão
// grande só existe no instante do acerto (decisão do Ribas). ★ nova: a estrela gira. Tentativa nova: tremida
// vermelha. Resto (congelado, nota, total): um pulo discreto.
export function applyCellFx(changes, o = {}) {
  const spawn = [];
  const [vt, vb] = viewBand(o.view);
  const hostBox = o.host ? o.host.getBoundingClientRect() : null;
  for (const c of changes) {
    const cls = [];
    if (c.kind === 'ok' && c.wasKind !== 'ok') {
      cls.push('mo-ac');
      if (o.mode !== 'obi' && hostBox && spawn.length < (o.maxBalloons ?? 8)) {
        const r = c.td.getBoundingClientRect(), color = o.color ? o.color(c.sn) : '';
        if (color && r.bottom > vt && r.top < vb) spawn.push({ x: r.left - hostBox.left + r.width / 2, y: r.top - hostBox.top, color });
      }
    } else if (c.kind === 'try' && (c.wasKind !== 'try' || triesOf(c.v) > triesOf(c.was))) cls.push('mo-wa');
    else cls.push('mo-pop');
    if (c.kind === 'ok' && /\*$/.test(c.v) && !/\*$/.test(c.was)) c.td.querySelector('.fts')?.classList.add('mo-new');
    c.td.classList.add(...cls);
  }
  return spawn;
}
// releaseBalloons(host, spawn, delay, dark) — solta os balões que o applyCellFx marcou (depois do FLIP, com o atraso
// da viagem: o balão sobe quando a linha já chegou)
export function releaseBalloons(host, spawn, delay = 0, dark = false) {
  (spawn || []).forEach((b) => floatBalloon(host, b.x, b.y, b.color, delay, dark));
}
const triesOf = (v) => parseInt(String(v || ''), 10) || 0;

// ---- balão que sobe ----------------------------------------------------------------------------------------
const rgb = (x) => { x = String(x).replace('#', ''); if (x.length === 3) x = x.split('').map((c) => c + c).join(''); return [0, 2, 4].map((i) => parseInt(x.substr(i, 2), 16) || 0); };
const toHex = (a) => '#' + a.map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
const mix = (x, y, t) => { const a = rgb(x), b = rgb(y); return toHex(a.map((v, i) => v * (1 - t) + b[i] * t)); };
let gradSeq = 0;
// balloonArt(color, dark) -> SVG do balão com volume (gradiente próprio, id único por desenho). `dark` = sobre
// fundo escuro (telão): o barbante clareia e o contorno some (o contraste vem do fundo).
export function balloonArt(color, dark) {
  const id = 'mo-g' + (++gradSeq);
  const edge = dark ? mix(color, '#ffffff', 0.35) : balloonEdge(color);
  return '<svg viewBox="0 0 100 175" aria-hidden="true"><defs><radialGradient id="' + id + '" cx="35%" cy="30%" r="75%">' +
    '<stop offset="0" stop-color="' + mix(color, '#ffffff', 0.55) + '"/><stop offset=".45" stop-color="' + color + '"/>' +
    '<stop offset="1" stop-color="' + mix(color, '#000000', 0.45) + '"/></radialGradient></defs>' +
    '<path d="M50 98 C 60 118, 40 136, 52 152 S 46 168, 50 175" fill="none" stroke="' + (dark ? 'rgba(236,238,243,.6)' : '#8a94a6') + '" stroke-width="3"/>' +
    '<path d="M44 96 L56 96 L50 89 Z" fill="' + mix(color, '#000000', 0.3) + '"/>' +
    '<ellipse cx="50" cy="48" rx="40" ry="46" fill="url(#' + id + ')" stroke="' + edge + '" stroke-width="5"/>' +
    '<ellipse cx="36" cy="27" rx="9" ry="13" fill="rgba(255,255,255,.38)" transform="rotate(-25 36 27)"/></svg>';
}

// floatBalloon(host, x, y, color, delay, dark) — o balão nasce na célula (x,y relativos ao host) e sobe sumindo.
// O host precisa ser `position:relative` (o .board-wrap é); a camada `.mo-sky` é criada sob demanda.
export function floatBalloon(host, x, y, color, delay = 0, dark = false) {
  if (!host) return;
  let sky = host.querySelector(':scope > .mo-sky');
  if (!sky) { sky = document.createElement('div'); sky.className = 'mo-sky'; host.append(sky); }
  const b = document.createElement('div');
  b.className = 'mo-fly'; b.innerHTML = balloonArt(color, dark);
  b.style.left = x + 'px'; b.style.top = (y - 34) + 'px';
  b.style.setProperty('--dx', (Math.random() * 44 - 22) + 'px');
  b.style.setProperty('--rot', (Math.random() * 26 - 13) + 'deg');
  b.style.animationDelay = delay + 'ms';
  sky.append(b);
  setTimeout(() => b.remove(), delay + 2300);
}
