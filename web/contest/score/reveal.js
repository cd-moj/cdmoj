// contest/score/reveal.js — CERIMÔNIA DE REVELAÇÃO nativa (estilo ICPC resolver, sem Java), no visual de TELÃO
// (15/12/2026; protótipo aprovado pelo Ribas). Admin/juiz/telão: carrega o placar CONGELADO (view=public) e o
// COMPLETO, mais a sequência de envios pós-freeze (/contest/reveal-runs), e revela de baixo para cima:
//   · o cursor para no time; o 1º Espaço DESTACA a célula pendente mais à esquerda; cada Espaço seguinte abre UM
//     envio (errado conta como tentativa; o aceito resolve, o balão sobe e o time sobe — a câmera vai junto);
//   · time sem mais nada a revelar = posição FIXADA: a TELA DA FOTO (foto do time; sem foto, o brasão da instituição;
//     sem os dois, o nome), com a posição final, os números e a linha dele embaixo, tocando a música do time (a padrão
//     do contest se o time não mandou). Espaço fecha e o cursor sobe. No Auto a foto espera a música, até 15 s.
// A lógica (ordem, posições, o que cada passo abre) é PURA e testada: reveal-model.js (smoke-reveal-model.gjs.sh).
// Esta página só desenha e marca o tempo de cada evento.
// .cstaff (chefe de sede): tudo com &scope=mine — a API recorta as duas visões e a sequência aos times da sede e só
// libera o completo depois que o contest termina para TODAS as sedes e, com o telão do Animeitor em uso, depois que o
// .animeitor LIBERA a revelação (site_reveal_open). "Descongelar tudo" publica o completo (admin; fim geral + 1 min).
// MEDALHAS (/contest/medals, lib/medals.sh): admin/juiz/telão usam os números do placar Geral da mesa do telão; o chefe
// de sede, os da SEDE dele (pela posição dentro da sede), que ele mesmo ajusta numa caixa desta página antes do 1º
// passo — inclusive antes de a revelação abrir. A medalha cai na tela da foto e fica na linha do time.
import { el } from '/shared/ui.js';
import { T, setLang, getLang, uiLocale } from '/shared/i18n.js';
import { apiGet, apiGetText, apiGetTextMeta, apiPost, getToken } from '/shared/api.js';
import { status } from '/shared/auth.js';
import { parseICPC, medalSpan, medalName } from './score-icpc.js';
import { balloonColorHex, balloonDot, balloonSVG, paintSolvedCell } from './score-colors.js';
import { flagEl, flagName, flagNamesReady } from '/shared/flags.js';
import { scoreCols, cellTitle } from './score-cols.js';
import { serverNow } from '/shared/server-clock.js';   // contagem pelo relógio do SERVIDOR (shared/server-clock.js)
import * as F from './score-filters.js';
import { snapRows, flipRows, cellChanges, applyCellFx, releaseBalloons, reducedMotion, balloonArt } from './score-motion.js';
import { createReveal, stepReveal, standings, pendingTotals, setMedals } from './reveal-model.js';

const CONTEST = new URLSearchParams(location.search).get('c') || '';
const G = { contest: CONTEST, auth: true };
const enc = encodeURIComponent;
const app = document.getElementById('app');
const $ = (id) => document.getElementById(id);

let S = null;                       // a cerimônia (reveal-model.js)
let BAL = {}, BSTYLE = 'icon', CNAME = '';
const INFO = new Map();             // login -> {photo, logo, flagTitle} (diretório de times + teams-meta)
let shown = { order: [], places: new Map() };   // o que está NA TELA (a 1ª metade do "revelou e subiu" usa)
let queue = [], qT = null, autoOn = false, autoT = null, lastKind = '';
let photo = null;                   // {el, t0, ms} — a tela da foto aberta
let musicOn = localStorage.getItem('moj_reveal_music') !== '0';
const audio = new Audio(); audio.preload = 'auto';
let fadeTok = 0;
let MED = null, medLock = null;     // a resposta do /contest/medals; medLock = trava a caixa do chefe quando a cerimônia começa
let medTimer = null;                 // relê o /contest/medals até a cerimônia começar (a mesa pode mudar os números)
// no Auto, quanto cada tipo de passo fica na tela antes do próximo (a foto: a música, até 15 s)
const AUTO = { start: 700, move: 500, select: 850, tick: 1000, reveal: 800 };
const reduced = () => reducedMotion();

const SOLVED = /^(\d+)\/(\d+)\/?\*?$/;
const QCELL = /^(\d+)\/-\?(\d+)$/;  // célula com fila: "<erros conhecidos>/-?<a revelar>" (reveal-model.js)
const FRZ = /^(\d+)\/-\?$/;
const FAIL = /^\d+\/-$/;

// ---- texto ---------------------------------------------------------------------------------------------------
function ord(n) {
  const l = getLang();
  if (l === 'en') { const s = n % 100 >= 11 && n % 100 <= 13 ? 'th' : ({ 1: 'st', 2: 'nd', 3: 'rd' })[n % 10] || 'th'; return n + s; }
  return n + (l === 'es' ? '.º' : 'º');
}
const nm = (t) => t.teamName || t.username;
const placeTxt = (p) => (p && p.place != null ? ord(p.place) : T('convidado', 'guest', 'invitado'));
function setStatus(msg) {
  const st = $('status'); if (!st) return;
  if (msg) { st.textContent = msg; return; }
  if (S.finished) st.textContent = T('Cerimônia concluída — placar final revelado. 🎉', 'Ceremony complete — final scoreboard revealed. 🎉', 'Ceremonia completa — marcador final revelado. 🎉');
  else if (S.cursor < 0) st.textContent = T('Pronto. Espaço/→ (ou ▶ Auto) para revelar de baixo para cima.', 'Ready. Space/→ (or ▶ Auto) to reveal from bottom to top.', 'Listo. Espacio/→ (o ▶ Auto) para revelar de abajo hacia arriba.');
  else { const t = shown.order[S.cursor]; if (t) st.textContent = T('Revelando: ', 'Revealing: ', 'Revelando: ') + nm(t) + ' (' + placeTxt(shown.places.get(t.username)) + ')'; }
}
function updatePending() {
  const p = pendingTotals(S), box = $('revPend'); if (!box) return;
  box.textContent = p.cells + T(' célula(s) · ', ' cell(s) · ', ' celda(s) · ') + p.subs + T(' envio(s) a revelar', ' submission(s) to reveal', ' envío(s) por revelar');
}

// ---- o placar ------------------------------------------------------------------------------------------------
function cellTd(t, sn) {
  const v = t.cells[sn] || '';
  const td = el('td', { class: 'cell', 'data-sn': sn, 'data-v': v });
  const pv = (txt) => el('span', { class: 'pv' }, txt);
  let m;
  if (SOLVED.test(v)) {
    const fts = v.endsWith('*'), sv = fts ? v.slice(0, -1) : v;
    td.classList.add('ok'); td.title = cellTitle(sn, sv, T);
    if (fts) td.append(el('span', { class: 'fts' }, '★'));
    const color = balloonColorHex(BAL, sn);
    if (BSTYLE === 'icon' && color) td.append(balloonDot(color));   // o ponto vem ANTES do número
    td.append(pv(sv));
    // contorno de 2px no modo 'fill': é PROJETOR, 1px some da plateia; no 'icon', o verde escuro do telão
    paintSolvedCell(td, color, { style: BSTYLE, fts, ring: 2 });
    if (BSTYLE !== 'fill') { td.style.background = 'var(--rv-ok)'; td.style.color = 'var(--rv-okink)'; }
    if (fts && BSTYLE !== 'fill') td.style.boxShadow = 'inset 0 0 0 2px var(--rv-gold)';
  } else if ((m = QCELL.exec(v))) {
    // c-frz: no celular a célula vira "?" (e não o ✗ das tentativas)
    td.classList.add('c-try', 'prob-wait-cell', 'c-frz');
    td.title = sn + ': ' + m[2] + T(' envio(s) a revelar', ' submission(s) to reveal', ' envío(s) por revelar')
      + (+m[1] ? ' · ' + m[1] + T(' errado(s) já conhecido(s)', ' known wrong', ' equivocado(s) ya conocido(s)') : '');
    td.append(el('span', { class: 'wq' }, +m[1] ? m[1] + ' ✗' : ' '), pv(m[2] + ' ?'));
  } else if ((m = FRZ.exec(v))) {
    td.classList.add('c-try', 'prob-wait-cell', 'c-frz');
    td.title = sn + T(': resultado ainda não revelado', ': result not revealed yet', ': resultado aún no revelado');
    td.append(pv(m[1] + ' ?'));
  } else if (FAIL.test(v)) {
    // errou (já revelado ou antes do congelamento): vermelho, como no resolver do ICPC
    td.classList.add('c-try', 'c-fail'); td.title = cellTitle(sn, v, T);
    td.append(pv(v.replace(/\/-$/, '')));
  } else { td.title = sn; td.append(pv(v)); }
  return td;
}

// a coluna #: a medalha ENTREGUE (S.awarded, depois da tela da foto) vence o 🏆; `isNew` = ela acabou de cair na linha
function placeTd(p, champion, medal, isNew) {
  if (medal && p.place != null) {
    const td = el('td', { class: 'cl-place' }, medalSpan(p.place, medal, '', !!isNew)); td.dataset.m = medal; return td;
  }
  return el('td', { class: 'cl-place' }, champion && p.place === 1 ? '🏆' : p.place != null ? String(p.place)
    : (p.gplace != null ? el('span', { class: 'gplace', title: T('posição entre os convidados', 'position among guest teams', 'posición entre los equipos invitados') }, String(p.gplace)) : '–'));
}
const awardedOf = (u) => (S && S.awarded.get(u)) || null;
function rowEl(t, p, champion) {
  const tr = el('tr', { 'data-u': t.username });
  if (p.place === 1 && Number(t.total) > 0) tr.classList.add('lead-row');
  tr.append(placeTd(p, champion, awardedOf(t.username)));
  const ftd = el('td', {}); if (t.flag) { const fi = flagEl(t.flag, { height: 16, title: flagName(t.flag) }); if (fi) ftd.append(fi); }
  tr.append(ftd);
  tr.append(el('td', { class: 'team', title: [t.univFull || '', t.username].filter(Boolean).join(' · ') },
    (t.univShort ? '[' + t.univShort + '] ' : '') + nm(t)));
  S.probShorts.forEach((sn) => tr.append(cellTd(t, sn)));
  tr.append(el('td', { class: 'cell tot', 'data-sn': '_tot', 'data-v': String(t.total) }, el('span', { class: 'tv' }, String(t.total))),
            el('td', { class: 'cell pen' }, el('span', { class: 'pv' }, String(t.penalty))));
  return tr;
}
function buildTable(order, places, o = {}) {
  const table = el('table', { class: 'score m-icpc' });
  // mesmas larguras do placar (table-layout:fixed): no projetor TODAS as colunas aparecem
  scoreCols(table, S.probShorts.length, { flag: true, penalty: true });
  const hr = el('tr', {}, el('th', {}, '#'), el('th', {}, ''), el('th', {}, T('Equipe', 'Team', 'Equipo')));
  S.probShorts.forEach((sn) => {
    const c = balloonColorHex(BAL, sn), th = el('th', { class: 'prob' });
    if (c) th.insertAdjacentHTML('beforeend', balloonSVG(c) + ' ');
    th.append(sn); hr.append(th);
  });
  hr.append(el('th', {}, 'Total'), el('th', {}, T('Penal.', 'Pen.', 'Pen.')));
  table.append(el('thead', {}, hr));
  const tb = el('tbody');
  order.forEach((t) => tb.append(rowEl(t, places.get(t.username) || {}, o.champion)));
  table.append(tb);
  return table;
}

const placesOf = (list) => new Map(list.map((t) => [t.username, { place: t.place, gplace: t.gplace }]));
const host = () => $('revBoard');
const tableOf = () => host().querySelector('table.score');
const rowOf = (u) => host().querySelector('tbody tr[data-u="' + CSS.escape(u) + '"]');
const tdOf = (u, sn) => host().querySelector('tbody tr[data-u="' + CSS.escape(u) + '"] td[data-sn="' + CSS.escape(sn) + '"]');
const motionOpts = () => ({ host: host(), view: $('revView'), mode: 'icpc', maxBalloons: 4, color: (sn) => balloonColorHex(BAL, sn) });
// [y, altura] da linha dentro do #revBoard, SEM o transform do FLIP (offsetTop ignora transform)
function rowY(u) {
  const tr = rowOf(u), tb = tableOf(); if (!tr || !tb) return null;
  return [tr.offsetTop + tb.offsetTop, tr.offsetHeight];
}

// A TABELA SÓ SE REFAZ INTEIRA no início e no fim (e se a tela se perder do modelo). Nos passos, muda só o que mudou —
// a célula aberta, a linha que sobe, a coluna # —: num placar de 600 times refazer tudo custava ~150 ms por Espaço.
function paint(order, places, f = {}) {
  const old = tableOf();
  const before = f.anim && !reduced() && old ? snapRows(host()) : null;
  const table = buildTable(order, places, f);
  if (old) old.replaceWith(table); else host().prepend(table);
  shown = { order, places };
  placeCursor();
  const dur = before ? flipRows(table.tBodies[0], before, { trail: true, view: $('revView') }) : 0;
  setStatus(f.msg); updatePending();
  return dur;
}
function paintNow(f) { const list = standings(S); return paint(list, placesOf(list), f); }

// a linha do time com os números atuais do modelo; com `fx`, a célula que mudou ganha o efeito e o acerto solta o balão
function patchRow(t, fx) {
  const tr = rowOf(t.username); if (!tr) { paintNow({}); return; }
  const u = t.username, prev = new Map();
  tr.querySelectorAll('td[data-sn]').forEach((td) => prev.set(u + '|' + td.dataset.sn, td.dataset.v || ''));
  const fresh = rowEl(t, shown.places.get(u) || {}, false);
  if (tr.classList.contains('lead-row')) fresh.classList.add('lead-row');
  tr.replaceWith(fresh);
  if (fx && !reduced()) {
    const spawn = applyCellFx(cellChanges(prev, tableOf(), 'icpc', new Set([u])), motionOpts());
    releaseBalloons(host(), spawn, 300, true);
  }
  updatePending();
}

// a nova ordem do modelo: só a linha que andou troca de lugar (FLIP), e a coluna # / o líder se acertam
function reorder(msg) {
  const list = standings(S), pl = placesOf(list), tb = tableOf() && tableOf().tBodies[0];
  if (!tb) return paint(list, pl, { msg });
  const before = reduced() ? null : snapRows(host());
  const byU = new Map(list.map((t) => [t.username, t]));
  // a linha que está fora de lugar vai para antes do seu sucessor na lista (os outros não mudam de ordem entre si)
  const rows = [...tb.rows];
  if (rows.length !== list.length) return paint(list, pl, { msg });
  const trOf = new Map(rows.map((tr) => [tr.dataset.u, tr]));   // um mapa, não uma busca no DOM por linha
  if (list.some((t) => !trOf.has(t.username))) return paint(list, pl, { msg });
  for (let i = list.length - 2; i >= 0; i--) {
    const tr = trOf.get(list[i].username), next = trOf.get(list[i + 1].username);
    if (tr.nextElementSibling !== next) tb.insertBefore(tr, next);
  }
  for (const tr of tb.rows) {
    const p = pl.get(tr.dataset.u) || {}, t = byU.get(tr.dataset.u), td = tr.querySelector('.cl-place');
    const want = p.place != null ? String(p.place) : (p.gplace != null ? String(p.gplace) : '–'), m = awardedOf(tr.dataset.u);
    if (td && (td.textContent !== want || (td.dataset.m || null) !== m)) td.replaceWith(placeTd(p, false, m));
    tr.classList.toggle('lead-row', p.place === 1 && !!t && Number(t.total) > 0);
  }
  shown = { order: list, places: pl };
  placeCursor();
  const dur = before ? flipRows(tb, before, { trail: true, view: $('revView') }) : 0;
  setStatus(msg); updatePending();
  return dur;
}

function placeCursor() {
  const cur = $('revCursor'), t = !S.finished && S.cursor >= 0 ? shown.order[S.cursor] : null;
  const pos = t && rowY(t.username);
  cur.hidden = !pos; if (!pos) return;
  cur.style.top = (pos[0] - 3) + 'px'; cur.style.height = (pos[1] + 6) + 'px';
}
function markSel(u, sn) {
  host().querySelectorAll('td.rv-sel').forEach((td) => td.classList.remove('rv-sel', 'rv-tick'));
  const td = u ? tdOf(u, sn) : null; if (td) td.classList.add('rv-sel');
}

// ---- câmera: o placar rola dentro do #revView, acompanhando o cursor e o time que sobe --------------------------
function camera(y, frac) {
  const view = $('revView');
  const top = Math.max(0, Math.min(view.scrollHeight - view.clientHeight, y + host().offsetTop - view.clientHeight * frac));
  view.scrollTo({ top, behavior: reduced() ? 'auto' : 'smooth' });
}
function follow() {
  if (S.cursor < 0 || S.finished) return;
  const t = shown.order[S.cursor], pos = t && rowY(t.username);
  if (pos) camera(pos[0], 0.62);
}
// o time subiu para fora da janela: a câmera vai até ele e, depois da viagem, volta ao cursor
function followTeam(t, dur) {
  const view = $('revView'), pos = rowY(t.username); if (!pos) return;
  const yy = pos[0] + host().offsetTop;
  if (yy >= view.scrollTop && yy <= view.scrollTop + view.clientHeight - 40) return;
  camera(pos[0], 0.3);
  queue.unshift([Math.max(1300, dur + 500), follow]);
}

// ---- passos com tempo: Espaço no meio de um passo executa o resto dele na hora --------------------------------
function qStart(steps) { queue = steps.slice(); qNext(); }
function qNext() {
  if (!queue.length) { qT = null; if (autoOn && !S.finished) scheduleAuto(); return; }
  qT = setTimeout(() => { const [, fn] = queue.shift(); fn(); qNext(); }, reduced() ? 0 : queue[0][0]);
}
function qFlush() { clearTimeout(qT); qT = null; while (queue.length) { const [, fn] = queue.shift(); fn(); } }
function scheduleAuto() {
  clearTimeout(autoT);
  if (lastKind === 'fixed' && photo) {
    const wait = () => { if (!autoOn || !photo) return; if (Date.now() - photo.t0 >= photo.ms) step(); else autoT = setTimeout(wait, 250); };
    autoT = setTimeout(wait, 250); return;
  }
  autoT = setTimeout(step, AUTO[lastKind] || 600);
}
function setAuto(on) {
  autoOn = on; clearTimeout(autoT);
  const b = $('autoBtn'); if (b) b.textContent = on ? T('⏸ Pausar', '⏸ Pause', '⏸ Pausar') : '▶ Auto';
  if (on && !qT && S && !S.finished) scheduleAuto();
}

function preloadCursor() {
  const t = standings(S)[S.cursor], i = t && INFO.get(t.username);
  if (i && i.photo) { const img = new Image(); img.decoding = 'async'; img.src = i.photo; }
}

// um passo da cerimônia (Espaço, →, botão, clique na foto ou o Auto)
function step() {
  clearTimeout(autoT); qFlush();
  if (!S) return;
  const e = stepReveal(S);
  lastKind = e.kind;
  switch (e.kind) {
    case 'done': setAuto(false); return;
    case 'start': if (medLock) medLock(); clearInterval(medTimer); qStart([[0, () => { paintNow({}); follow(); preloadCursor(); }]]); break;
    // a foto fecha e o cursor sobe: a tabela não muda (o time fixado já está com os números finais)
    case 'move': closePhoto(); qStart([[0, () => { placeCursor(); setStatus(); follow(); preloadCursor(); }]]); break;
    case 'finish':
      closePhoto(); setAuto(false);
      qStart([[0, () => { paintNow({ anim: true, champion: true }); camera(0, 0); }]]); break;
    case 'select': {
      const pos = placeTxt(shown.places.get(e.team.username));
      qStart([[0, () => {
        markSel(e.team.username, e.sn);
        setStatus(nm(e.team) + ' (' + pos + ') · ' + T('problema ', 'problem ', 'problema ') + e.sn + ' · '
          + (e.n != null ? e.n + T(' envio(s) depois do congelamento', ' submission(s) after the freeze', ' envío(s) después del congelamiento')
            : T('resultado escondido', 'hidden result', 'resultado oculto')));
      }]]);
      break;
    }
    case 'tick':
      qStart([[0, () => {
        const td = tdOf(e.team.username, e.sn), fresh = cellTd(e.team, e.sn);
        fresh.classList.add('rv-sel'); if (!reduced()) fresh.classList.add('rv-tick');
        if (td) td.replaceWith(fresh); else paintNow({});
        setStatus(nm(e.team) + ' · ' + T('problema ', 'problem ', 'problema ') + e.sn + ': '
          + T('envio ', 'submission ', 'envío ') + e.i + T(' de ', ' of ', ' de ') + e.n
          + T(' não foi aceito — faltam ', ' was not accepted — left: ', ' no fue aceptado — faltan ') + e.left);
        updatePending();
      }]]);
      break;
    case 'reveal': {
      const msg = nm(e.team) + ' · ' + T('problema ', 'problem ', 'problema ') + e.sn + ': ' + (e.ok
        ? T('ACEITO', 'ACCEPTED', 'ACEPTADO') + (e.i ? T(' no envio ', ' on submission ', ' en el envío ') + e.i + T(' de ', ' of ', ' de ') + e.n : '') + '!'
        : (e.n ? T('nenhum dos ', 'none of the ', 'ninguno de los ') + e.n + T(' envio(s) foi aceito', ' submission(s) was accepted', ' envío(s) fue aceptado')
          : T('não resolveu', 'not solved', 'no resolvió')));
      // 1º tempo: a célula abre no lugar; 2º: o time sobe (ou só a coluna # se acerta, num empate desfeito)
      qStart([[0, () => { patchRow(e.team, true); setStatus(msg); }],
        [850, () => {
          const list = standings(S), up = e.to !== e.from;
          const d = reorder(up ? nm(e.team) + T(' sobe para ', ' moves up to ', ' sube al ') + placeTxt(placesOf(list).get(e.team.username)) : msg);
          if (up) followTeam(e.team, d);
        }]]);
      break;
    }
    // a posição fixou: a linha fica com os números finais do servidor (o modelo os encaixa) e abre a tela da foto
    case 'fixed': qStart([[0, () => { patchRow(e.team, false); openPhoto(e); }]]); break;
  }
}

// ---- a TELA DA FOTO --------------------------------------------------------------------------------------------
function initials(s) {
  const w = String(s || '').split(/\s+/).filter((x) => /^\p{Lu}/u.test(x));
  return (w.length ? w.map((x) => x[0]).join('') : String(s || '?').slice(0, 2)).slice(0, 3).toUpperCase();
}
function openPhoto(e) {
  closePhoto(true);
  const t = e.team, info = INFO.get(t.username) || {};
  const mode = info.photo ? 'foto' : info.logo ? 'brasao' : 'nome-so';
  const lugar = e.place != null ? ord(e.place) : T('Convidado', 'Guest', 'Invitado');
  const ft = el('div', { class: 'ft ft-' + mode, role: 'dialog', 'aria-label': nm(t) + ' — ' + lugar });
  const bg = el('div', { class: 'ft-bg' });
  if (mode === 'foto') bg.append(el('img', { class: 'ft-foto', src: info.photo, alt: '' }));
  else if (mode === 'brasao') bg.append(el('img', { class: 'ft-logo', src: info.logo, alt: '' }));
  else bg.append(el('div', { class: 'ft-iniciais' }, initials(nm(t))));
  const nameBox = el('div', { class: 'ft-nome' });
  if (t.flag) { const fi = flagEl(t.flag, { height: 40, title: flagName(t.flag) }); if (fi) nameBox.append(fi); }
  nameBox.append(el('span', {}, nm(t)));
  const solved = Number(t.total) || 0;
  const inst = [t.univFull || t.univShort || '', t.flag ? flagName(t.flag) : '',
    solved + (solved === 1 ? T(' problema', ' problem', ' problema') : T(' problemas', ' problems', ' problemas')),
    t.penalty + T(' de penalidade', ' penalty', ' de penalización')].filter(Boolean).join(' · ');
  const linha = el('div', { id: 'ftLinha' }, buildTable([t], new Map([[t.username, { place: e.place, gplace: e.gplace }]])));
  const md = e.medal ? el('div', { class: 'ft-medalha', role: 'img', 'aria-label': medalName(e.medal) }) : '';
  if (md) md.innerHTML = medalArt(e.medal);
  ft.append(bg, el('div', { class: 'ft-grad' }), el('div', { class: 'ft-festa' }),
    el('div', { class: 'ft-top' },
      el('div', { class: 'ft-lugar' }, lugar, el('small', {}, e.place != null
        ? T('lugar', 'place', 'lugar') + (e.medal ? ' · ' + medalName(e.medal) : '') : '')),
      md, el('div', { class: 'ft-marca' }, CNAME)),
    el('div', { class: 'ft-base' },
      e.champion ? el('span', { class: 'ft-campeao' }, T('🏆 Campeão', '🏆 Champion', '🏆 Campeón')) : '',
      nameBox, el('div', { class: 'ft-inst' }, inst), linha),
    el('div', { class: 'ft-dica' }, T('Espaço para continuar', 'Space to continue', 'Espacio para continuar')));
  ft.addEventListener('click', () => step());
  document.body.append(ft);
  photo = { el: ft, t0: Date.now(), ms: 4000, u: t.username, medal: e.medal || null };
  setStatus(nm(t) + T(' termina em ', ' finishes in ', ' termina en ') + (e.place != null ? ord(e.place) + T(' lugar', ' place', ' lugar') : T('— convidado', '— guest', '— invitado'))
    + (e.medal ? ' — ' + medalName(e.medal).toLowerCase() : '') + '.');
  if (e.champion) festa(ft.querySelector('.ft-festa'));
  playMusic(t);
}
function closePhoto(now) {
  if (!photo) return;
  const ft = photo.el, u = photo.u, medal = photo.medal; photo = null;
  stopMusic(now);
  // a medalha da tela da foto CAI na linha do time (e fica: S.awarded)
  if (medal && !now) {
    const tr = rowOf(u), td = tr && tr.querySelector('.cl-place');
    if (td) td.replaceWith(placeTd(shown.places.get(u) || {}, false, medal, !reduced()));
  }
  if (now || reduced()) ft.remove();
  else { ft.classList.add('sai'); setTimeout(() => ft.remove(), 320); }
}
// a medalha grande da tela da foto (fita + disco), no desenho do protótipo aprovado
const MEDC = { ouro: ['#fff2b0', '#F5C02C', '#a8740a'], prata: ['#ffffff', '#cfd5de', '#7d8794'], bronze: ['#ffd2a8', '#cd7f3a', '#7a4318'] };
function medalArt(k) {
  const [a, b, c] = MEDC[k], id = 'rvmd-' + k;
  return '<svg viewBox="0 0 100 160" aria-hidden="true"><defs><radialGradient id="' + id + '" cx="38%" cy="32%" r="72%"><stop offset="0" stop-color="' + a + '"/><stop offset=".55" stop-color="' + b + '"/><stop offset="1" stop-color="' + c + '"/></radialGradient></defs>'
    + '<path d="M18 0h24l22 72H40z" fill="#1d4e89"/><path d="M58 0h24L60 72H36z" fill="#b3261e"/><path d="M36 64h28v12H36z" fill="' + c + '"/>'
    + '<circle cx="50" cy="112" r="44" fill="url(#' + id + ')" stroke="' + c + '" stroke-width="3"/><circle cx="50" cy="112" r="33" fill="none" stroke="' + c + '" stroke-opacity=".55" stroke-width="2.5"/>'
    + '<path d="M50 90l6.5 13.2 14.6 2.1-10.6 10.3 2.5 14.5L50 123.3l-13 6.8 2.5-14.5-10.6-10.3 14.6-2.1z" fill="' + c + '" fill-opacity=".75"/></svg>';
}

// ---- MEDALHAS: os números em vigor (aviso p/ a mesa; caixa editável p/ o chefe de sede) ----------------------------
const numsOf = (x) => (x && Number.isInteger(x.ouro) && Number.isInteger(x.prata) && Number.isInteger(x.bronze)
  ? { ouro: x.ouro, prata: x.prata, bronze: x.bronze } : null);
// os números que valem p/ esta cerimônia: os da sede (chefe) ou os do Geral do telão (o resto). O .diretor revela o
// RECORTE dele (posições do recorte): os números do Geral dariam medalha a posições que não são as do placar — sem medalha.
const medalCfg = (med, cstaff, recorte) => (!med || recorte ? null : cstaff ? numsOf(med.site) : numsOf(med.geral));
function medalText(c) {
  return T('ouro até o ' + c.ouro + 'º · prata até o ' + c.prata + 'º · bronze até o ' + c.bronze + 'º',
    'gold up to #' + c.ouro + ' · silver up to #' + c.prata + ' · bronze up to #' + c.bronze,
    'oro hasta el ' + c.ouro + 'º · plata hasta el ' + c.prata + 'º · bronce hasta el ' + c.bronze + 'º');
}
// admin/juiz/telão: só o aviso (quem muda é a mesa do telão, no placar Geral). `update(med)` = a releitura.
function medalNote(med, recorte) {
  const box = el('span', { class: 'rv-medinfo small', title: T('Números do placar Geral da mesa do telão (Animeitor): a última colocação que recebe cada medalha', 'Numbers from the Overall scoreboard on the big-screen desk (Animeitor): the last place that gets each medal', 'Números del marcador General de la mesa de la pantalla (Animeitor): el último puesto que recibe cada medalla') });
  box.update = (m) => {
    const c = medalCfg(m, false, recorte);
    box.textContent = recorte ? T('🏅 sem medalhas no recorte', '🏅 no medals in a partial scoreboard', '🏅 sin medallas en el recorte')
      : c ? '🏅 ' + medalText(c) : T('🏅 sem medalhas (o telão não salvou o placar Geral)', '🏅 no medals (the big-screen desk has not saved the Overall scoreboard)', '🏅 sin medallas (la pantalla no guardó el marcador General)');
  };
  box.update(med);
  return box;
}
// o chefe de sede: a caixa da SEDE dele (a sede vem da sessão; a API recusa outra). Trava quando a cerimônia começa.
// `update(med)` = a releitura: troca os números na caixa — menos enquanto o chefe digita (o que ele salvar vale).
function medalBox(med) {
  const box = el('span', { class: 'rv-medbox small' });
  box.update = () => {};
  if (!med || med.scope !== 'one') {
    box.append(T('🏅 sem medalhas: seu escopo não é de uma sede só', '🏅 no medals: your scope is not a single site', '🏅 sin medallas: tu alcance no es una sola sede'));
    return box;
  }
  let dirty = false, locked = false;
  const inp = (lbl) => { const i = el('input', { type: 'number', min: '0', max: '100000', step: '1', 'aria-label': lbl });
    i.addEventListener('input', () => { dirty = true; }); return i; };
  const io = inp(T('ouro até', 'gold up to', 'oro hasta')), ip = inp(T('prata até', 'silver up to', 'plata hasta')), ib = inp(T('bronze até', 'bronze up to', 'bronce hasta'));
  const fill = () => { const c = numsOf(med.site) || {}; [[io, 'ouro'], [ip, 'prata'], [ib, 'bronze']].forEach(([i, k]) => { i.value = c[k] != null ? String(c[k]) : ''; }); };
  const msg = el('span', { class: 'muted' });
  const by = () => { const s = med.site; msg.textContent = s && s.by ? T('por ', 'by ', 'por ') + s.by + (s.at ? ' · ' + new Date(s.at * 1000).toLocaleTimeString(uiLocale(), { hour: '2-digit', minute: '2-digit' }) : '')
    : T('sem números = sem medalhas', 'no numbers = no medals', 'sin números = sin medallas'); };
  const send = async (body, btn) => {
    btn.blur();
    try {
      const r = await apiPost('/contest/medals?contest=' + enc(CONTEST), body, G);
      med.site = r.site || null; dirty = false;
      if (S) setMedals(S, numsOf(med.site));
      fill(); by();
    } catch (e) { msg.textContent = e.message || T('falhou', 'failed', 'falló'); }
  };
  const save = el('button', { class: 'btn ghost', type: 'button' }, T('salvar', 'save', 'guardar'));
  save.addEventListener('click', () => {
    const n = [io, ip, ib].map((i) => (i.value === '' ? NaN : Number(i.value)));
    if (!n.every((x) => Number.isInteger(x) && x >= 0) || n[0] > n[1] || n[1] > n[2]) {
      msg.textContent = T('inteiros, cada um ≥ o anterior (a última colocação de cada medalha)', 'whole numbers, each ≥ the previous one (the last place of each medal)', 'enteros, cada uno ≥ el anterior (el último puesto de cada medalla)'); return;
    }
    send({ ouro: n[0], prata: n[1], bronze: n[2] }, save);
  });
  const clr = el('button', { class: 'btn ghost', type: 'button' }, T('sem medalhas', 'no medals', 'sin medallas'));
  clr.addEventListener('click', () => { io.value = ip.value = ib.value = ''; send({ clear: true }, clr); });
  box.append('🏅 ' + T('Medalhas da sede ', 'Medals for site ', 'Medallas de la sede ') + (med.site_name || '') + ': ',
    T('ouro até ', 'gold up to ', 'oro hasta '), io, T('º · prata até ', ' · silver up to ', 'º · plata hasta '), ip,
    T('º · bronze até ', ' · bronze up to ', 'º · bronce hasta '), ib, T('º', '', 'º'), save, clr, msg);
  fill(); by();
  box.update = (m) => {
    if (locked || !m || m.scope !== 'one') return;
    med.site = m.site || null;
    if (!dirty && !box.contains(document.activeElement)) fill();
    by();
  };
  // trava mostrando os números que VALEM (os salvos): o que o chefe digitou e não salvou não entra na cerimônia
  medLock = () => { locked = true; fill(); [io, ip, ib, save, clr].forEach((x) => { x.disabled = true; }); msg.textContent = T('a cerimônia começou: valem os números do início', 'the ceremony has started: the numbers from the start apply', 'la ceremonia empezó: valen los números del inicio'); };
  return box;
}
// relê as medalhas a cada 15 s até a cerimônia começar (o 'start' para o timer): a mesa do telão muda os números depois
// que a página abriu, e a caixa velha do chefe salvaria por cima. `widget` = a caixa ou o aviso.
function medPoll(widget, scopeQ, cstaff, recorte) {
  clearInterval(medTimer);
  medTimer = setInterval(async () => {
    if (document.hidden || (S && (S.cursor >= 0 || S.finished))) return;
    let m = null;
    try { m = await apiGet('/contest/medals?contest=' + enc(CONTEST) + scopeQ, G); } catch { return; }
    if (!m || (S && (S.cursor >= 0 || S.finished))) return;
    MED = m; widget.update(m);
    if (S) setMedals(S, medalCfg(m, cstaff, recorte));
  }, 15000);
}

// o campeão: os balões dos problemas sobem pela tela dele
function festa(box) {
  if (!box || reduced()) return;
  const H = (box.clientHeight || innerHeight) + 260;
  for (let i = 0; i < 28; i++) {
    const sn = S.probShorts[i % S.probShorts.length], c = balloonColorHex(BAL, sn) || '#F5C02C', w = 34 + Math.random() * 40;
    const b = el('div', { class: 'sobe' }); b.innerHTML = balloonArt(c, true);
    b.style.cssText = 'left:' + (Math.random() * 96) + '%;width:' + w + 'px;height:' + (w * 1.75) + 'px;--h:' + H + 'px;--dx:'
      + (Math.random() * 80 - 40) + 'px;--d:' + (4.2 + Math.random() * 3) + 's;--del:' + (Math.random() * 2.2) + 's';
    box.append(b);
  }
}

// música do time: a rota devolve a do time ou a PADRÃO do contest; o navegador só toca depois de um gesto na página
// (o operador já apertou Espaço/clicou). Sem metadados (erro de rede), a foto fica os 4 s de sempre.
audio.addEventListener('loadedmetadata', () => {
  if (photo && Number.isFinite(audio.duration) && audio.duration > 0) photo.ms = Math.min(15000, Math.max(4000, audio.duration * 1000 + 600));
});
function playMusic(t) {
  fadeTok++;
  if (!musicOn) return;
  try { audio.pause(); } catch { /* nada tocando */ }
  audio.volume = 1;
  audio.src = '/api/v1/contest/team-music?contest=' + enc(CONTEST) + '&user=' + enc(t.username);
  audio.play().catch(() => { /* sem gesto ainda, ou sem música: a foto segue muda */ });
}
function stopMusic(now) {
  const tok = ++fadeTok;
  if (audio.paused) return;
  if (now || reduced()) { audio.pause(); return; }
  const iv = setInterval(() => {
    if (tok !== fadeTok) { clearInterval(iv); return; }
    const v = audio.volume - 0.1;
    if (v <= 0) { clearInterval(iv); audio.pause(); audio.volume = 1; } else audio.volume = v;
  }, 40);
}

async function unfreezeAll() {
  if (!confirm(T('Descongelar TUDO: o placar público passa a mostrar o resultado completo (freeze desligado). Continuar?', 'Unfreeze EVERYTHING: the public scoreboard will show the full result (freeze off). Continue?', 'Descongelar TODO: el marcador público pasará a mostrar el resultado completo (freeze apagado). ¿Continuar?'))) return;
  try {
    await apiPost('/contest/admin/settings?contest=' + enc(CONTEST), { freeze: 0 }, G);
    setStatus(T('✓ freeze desligado — o placar público já mostra tudo.', '✓ freeze off — the public scoreboard now shows everything.', '✓ freeze apagado — el marcador público ahora muestra todo.'));
  } catch (e) { alert(e.message || T('falha (precisa ser admin)', 'failed (must be admin)', 'falló (debe ser admin)')); }
}

async function main() {
  if (!CONTEST) { app.textContent = T('Faltou ?c=<contest>', 'Missing ?c=<contest>', 'Falta ?c=<contest>'); return; }
  if (!getToken(CONTEST)) { app.textContent = T('Faça login no contest primeiro (admin/juiz/chefe de sede).', 'Log in to the contest first (admin/judge/site chief).', 'Inicia sesión en la competencia primero (admin/juez/jefe de sede).'); return; }
  // /contest/basic UMA vez, antes de qualquer texto: o LOCALE do contest impõe o idioma (como nas outras páginas de
  // contest) e dele saem também o nome, o estilo do balão e a penalidade (todo login do contest o lê)
  let basic = null;
  try { basic = await apiGet('/contest/basic?contest=' + enc(CONTEST), G); } catch { basic = null; }
  if (basic && basic.locale) setLang(basic.locale, { persist: false });
  CNAME = (basic && basic.contest_name) || '';
  let st = {};
  try { st = await status(CONTEST, { alerts: false }) || {}; } catch { st = {}; }   // tela projetada: sem banner
  const CSTAFF = !!(st.logged_in && st.is_cstaff && !st.is_judge && !st.is_admin);
  const RECORTE = st.role === 'diretor';   // o .diretor revela o recorte dele: sem medalhas (medalCfg)
  const scopeQ = CSTAFF ? '&scope=mine' : '';
  // as medalhas vêm junto (opcional: sem a rota, sem medalha) — o chefe ajusta as da sede antes de a revelação abrir
  const medP = apiGet('/contest/medals?contest=' + enc(CONTEST) + scopeQ, G).catch(() => null);
  let frozenTxt, fullTxt, fullFrozen = false;
  try {
    let fullMeta;
    [frozenTxt, fullMeta] = await Promise.all([
      apiGetText('/contest/score?contest=' + enc(CONTEST) + '&view=public' + scopeQ, G),
      apiGetTextMeta('/contest/score?contest=' + enc(CONTEST) + scopeQ, G),
    ]);
    fullTxt = fullMeta.text;
    // quem decide qual placar foi servido é o SERVIDOR (X-MOJ-Frozen): 1 na chamada "completa" =
    // a API não liberou o full p/ este login (o .cstaff antes do fim geral ou da liberação)
    fullFrozen = (fullMeta.headers && fullMeta.headers.get('X-MOJ-Frozen')) === '1';
    // placar ANÔNIMO (SCORE_ANON): fora da organização a API manda só o agregado — não há cerimônia
    if ((fullMeta.headers && fullMeta.headers.get('X-MOJ-Anon')) === '1') {
      app.textContent = T('Placar anônimo: a cerimônia de revelação fica só com a organização.', 'Anonymous scoreboard: the reveal ceremony is for the organization only.', 'Marcador anónimo: la ceremonia de revelación es solo para la organización.'); return;
    }
  } catch (e) { app.textContent = T('Falha ao carregar o placar: ', 'Failed to load the scoreboard: ', 'Error al cargar el marcador: ') + (e.message || T('erro', 'error', 'error')); return; }
  const fl = frozenTxt.split('\n'), ul = fullTxt.split('\n');
  // linha 1 pode trazer a flag `s` (célula em SEGUNDOS) — o parseICPC converte a exibição p/ minutos
  const modeWords = (s) => (s || '').trim().toLowerCase().split(/\s+/);
  if (modeWords(fl[0])[0] !== 'icpc' || modeWords(ul[0])[0] !== 'icpc') {
    app.textContent = T('A cerimônia é só para contests em modo icpc.', 'The ceremony is only for contests in icpc mode.', 'La ceremonia es solo para competencias en modo icpc.'); return;
  }
  // cstaff sem o full: a API serviu o congelado nas duas chamadas (X-MOJ-Frozen: 1). Montar a cerimônia assim
  // mostraria um placar parado, com "?" que nunca se revelam. Conveniência de UX — a garantia é o gate da API.
  MED = await medP;
  if (CSTAFF && fullFrozen) {
    app.textContent = (basic && (basic.end_time || 0) > serverNow())
      ? T('A revelação da sua sede abre quando o contest termina para todas as sedes.', "Your site's reveal opens when the contest ends for all sites.", 'La revelación de tu sede se abre cuando la competencia termina para todas las sedes.')
      : T('A revelação da sua sede ainda não foi liberada: ela abre quando a organização liberar a revelação às sedes.', "Your site's reveal has not been released yet: it opens when the organizers release the reveal to the sites.", 'La revelación de tu sede todavía no fue liberada: se abre cuando la organización libere la revelación a las sedes.');
    // as medalhas da sede já podem ser ajustadas (não precisam esperar a revelação abrir)
    const mb = medalBox(MED);
    app.append(el('div', { class: 'rv-bar', style: 'margin-top:.8rem' }, mb));
    medPoll(mb, scopeQ, true, false);
    return;
  }
  // cores, diretório de times (foto, brasão, bandeira) e a sequência de envios — tudo opcional: sem a sequência
  // (403 p/ quem não recebe o completo, servidor antigo) cada célula se revela num passo, como antes
  const [bc, td, tm, rr] = await Promise.all([
    apiGet('/contest/balloons?contest=' + enc(CONTEST), G).catch(() => null),
    apiGet('/contest/teams?contest=' + enc(CONTEST), G).catch(() => null),
    apiGet('/contest/teams-meta?contest=' + enc(CONTEST), G).catch(() => null),
    apiGet('/contest/reveal-runs?contest=' + enc(CONTEST) + scopeQ, G).catch(() => null),
    flagNamesReady().catch(() => null),   // o nome do país na tela da foto ("Argentina", não "AR")
  ]);
  BAL = (bc && bc.balloons) || {};
  if (basic && basic.balloon_style === 'fill') BSTYLE = 'fill';
  // a penalidade vem do /contest/basic, que todo login do contest lê (antes o .cstaff ficava nos 20 min de fallback:
  // em prova com outra penalidade, a ordem da cerimônia da sede saía errada)
  const PEN = basic && Number.isInteger(basic.penalty_minutes) ? basic.penalty_minutes : 20;
  const frozen = parseICPC(fl.slice(1), BAL, modeWords(fl[0]).includes('s'), modeWords(fl[0]).includes('g'));
  const full = parseICPC(ul.slice(1), BAL, modeWords(ul[0]).includes('s'), modeWords(ul[0]).includes('g'));
  if (!frozen || !full) { app.textContent = T('Placar vazio.', 'Empty scoreboard.', 'Marcador vacío.'); return; }
  const teamsDir = (td && td.teams) || {}, rules = tm ? (tm.rules || (Array.isArray(tm) ? tm : [])) : [];
  [frozen, full].forEach((p) => { F.applyTeamsDir(p, teamsDir, CONTEST); F.applyTeamsMeta(p, rules); });
  full.teams.concat(frozen.teams).forEach((t) => {
    if (!INFO.has(t.username)) INFO.set(t.username, { photo: t.photoUrl || '', logo: t.schoolLogo || '' });
  });
  S = createReveal(frozen, full, rr && rr.runs ? rr.runs : null, { pen: PEN, medals: medalCfg(MED, CSTAFF, RECORTE) });

  app.innerHTML = '';
  const stepBtn = el('button', { class: 'btn', type: 'button' }, T('⏭ Passo (espaço)', '⏭ Step (space)', '⏭ Paso (espacio)'));
  const autoBtn = el('button', { class: 'btn ghost', type: 'button', id: 'autoBtn' }, '▶ Auto');
  stepBtn.addEventListener('click', () => { stepBtn.blur(); step(); });
  autoBtn.addEventListener('click', () => { autoBtn.blur(); setAuto(!autoOn); if (autoOn && !qT) step(); });
  const music = el('input', { type: 'checkbox' }); music.checked = musicOn;
  music.addEventListener('change', () => { musicOn = music.checked; localStorage.setItem('moj_reveal_music', musicOn ? '1' : '0'); if (!musicOn) stopMusic(true); music.blur(); });
  const fsBtn = el('button', { class: 'btn ghost', type: 'button' }, T('⛶ Tela cheia', '⛶ Full screen', '⛶ Pantalla completa'));
  fsBtn.addEventListener('click', () => {
    fsBtn.blur();
    if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
    else document.documentElement.requestFullscreen().catch(() => {});
  });
  // descongelar é POST admin-only — o botão só aparece p/ admin; e só a partir do fim geral + 1 min
  // (freeze_release_at; o servidor recusa com 409 freeze_locked de qualquer jeito — aqui é só p/ explicar a hora)
  let unfreezeBtn = '';
  if (st.is_admin) {
    unfreezeBtn = el('button', { class: 'btn danger ghost', type: 'button', onclick: unfreezeAll }, T('🔓 Descongelar tudo (público)', '🔓 Unfreeze all (public)', '🔓 Descongelar todo (público)'));
    try {
      const cfg = await apiGet('/contest/admin/settings?contest=' + enc(CONTEST), G);
      const at = +(cfg && cfg.freeze_release_at) || 0;
      if (at && serverNow() < at) {
        unfreezeBtn.disabled = true;
        const hh = new Date(at * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
        unfreezeBtn.title = T('disponível a partir de ', 'available from ', 'disponible a partir de ') + hh + T(' (fim para todas as sedes + 1 min)', ' (end for every site + 1 min)', ' (fin para todas las sedes + 1 min)');
        unfreezeBtn.textContent = T('🔒 Descongelar a partir de ', '🔒 Unfreeze from ', '🔒 Descongelar a partir de ') + hh;
      }
    } catch { /* sem leitura das configurações: o servidor decide */ }
  }
  const noRuns = !(rr && rr.runs);
  const MEDW = CSTAFF ? medalBox(MED) : medalNote(MED, RECORTE);
  if (!RECORTE) medPoll(MEDW, scopeQ, CSTAFF, RECORTE);   // o .diretor fica sem medalha: nada a reler
  app.append(
    el('div', { class: 'rv-bar' }, stepBtn, autoBtn,
      el('label', { class: 'small' }, music, T('🎵 Música dos times', '🎵 Team music', '🎵 Música de los equipos')),
      fsBtn, unfreezeBtn,
      el('span', { class: 'muted small', id: 'revPend' }),
      CSTAFF ? el('span', { class: 'muted small' }, T('recorte da sede de ', 'site scope of ', 'alcance de sede de ') + (st.login || '')) : '',
      MEDW,
      noRuns ? el('span', { class: 'muted small', title: T('sem a sequência de envios: cada célula se revela de uma vez', 'without the submission sequence: each cell is revealed at once', 'sin la secuencia de envíos: cada celda se revela de una vez') }, T('· um passo por célula', '· one step per cell', '· un paso por celda')) : ''),
    el('div', { id: 'status', class: 'small' }),
    el('div', { id: 'revView' }, el('div', { id: 'revBoard', class: 'board-wrap' }, el('div', { id: 'revCursor', class: 'rv-cursor', hidden: true }))));
  document.addEventListener('keydown', (e) => {
    if (e.code !== 'Space' && e.code !== 'ArrowRight') return;
    if (e.target && /^(INPUT|TEXTAREA|SELECT)$/.test(e.target.tagName)) return;
    e.preventDefault();
    if (e.repeat) return;          // Espaço segurado não atropela as fotos
    step();
  });
  paintNow({});
}
main();
