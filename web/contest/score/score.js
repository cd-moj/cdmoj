// contest/score/score.js — placar do contest. Lê ?c=. Busca /contest/score (TXT),
// 1ª linha = modo, despacha para o renderizador certo. Busca, filtro de região,
// refresh 30–60s e o MOVIMENTO (15/12/2026): a atualização do poll vira uma sequência de quadros, uma mudança por
// vez (score-steps.js), com a linha deslizando até a posição nova e o balão subindo no acerto (score-motion.js).
import { apiGet, apiGetText, apiGetTextMeta } from '/shared/api.js';
import { status, logout } from '/shared/auth.js';
import { el, fmtDate, fmtCountdown as fmtLeft } from '/shared/ui.js';
import { flagManifest, flagName } from '/shared/flags.js';
import { mountContestUserChip } from '/shared/contest-shell.js';
import { mountSiteFooter } from '/shared/site-footer.js';
import { baseOrigin, contestHost } from '/shared/contest-host.js';
import { parseICPC, renderICPC } from './score-icpc.js';
import { medalOf } from './reveal-model.js';
// a LÓGICA dos filtros (enriquecer times, casar bandeira/sede/escola) mora em score-filters.js —
// fonte única com a Participação Virtual; aqui ficam só o ESTADO da página e a barra
import * as F from './score-filters.js';
import { classifiedMap } from './score-classified.js';
import { parseOBI, renderOBI } from './score-obi.js';
import { parseGeneric, renderGeneric } from './score-generic.js';
import { T, setLang, getLang, uiLocale } from '/shared/i18n.js';
import { navLabel } from '/shared/nav-i18n.js';
import { serverNow, serverNowMs } from '/shared/server-clock.js';   // contagem pelo relógio do SERVIDOR (shared/server-clock.js)
import { snapRows, flipRows, cellsOf, cellChanges, applyCellFx, releaseBalloons, reducedMotion } from './score-motion.js';
import { planSteps } from './score-steps.js';
import { balloonColorHex } from './score-colors.js';

const qs = new URLSearchParams(location.search);
const CONTEST = (window.__MOJ_CONTEST || qs.get('c') || '');
let basic = null;
let isAuth = false;
let regions = [];
let teamsMeta = [];      // regras regex -> país/escola
let teamsDir = {};       // /contest/teams: login -> {team,univ_short,univ_full,flag,region,has_logo}
let activeCountry = '';
let activeSchool = '';
let anonMode = false;       // placar anônimo (agregado, sem desempenho individual)
let serverAnon = false;     // a API mandou SÓ o agregado (SCORE_ANON, fora da organização): não há o que alternar
let forcedAnon = false;     // contest força o modo anônimo (não-admin não desliga)
// região ativa: {name?, regex?} — casa por NOME (== sede do time, /contest/teams) OU regex
// no login. Persistida como JSON; valor legado (string crua) é tratado como regex.
let activeRegion = (() => {
  const v = localStorage.getItem('moj_score_region_' + CONTEST); if (!v) return null;
  try { const o = JSON.parse(v); return (o && (o.name || o.regex)) ? o : null; } catch { return { regex: v }; }
})();
let searchTerm = '';
// "Desabilitar animação" fica lembrada por contest (a caixa vem marcada de volta no F5)
let noAnim = localStorage.getItem('moj_score_noanim_' + CONTEST) === '1';
// COORTES: qual visão de placar pedir ao servidor. '' = a do login (o servidor decide);
// 'oficial' = só as coortes públicas; 'geral' = tudo (só vale p/ quem já pode ver tudo);
// <id de coorte> = placar paralelo dela. `?view=` na URL abre já naquele placar (link direto
// p/ "o placar dos individuais"); o servidor valida o valor, aqui é só a preferência inicial.
let cohortView = (qs.get('view') || '').replace(/[^a-z0-9_-]/gi, '');
let genPlace = null;        // login -> posição no placar GERAL (só em placar de coorte)
let classified = null;      // login -> [{chip, via, sede, stage, draft}] — classificação PUBLICADA, um chip por estágio
// MEDALHAS (lib/medals.sh): os números do placar Geral do telão, SÓ no placar FINAL — quem diz que é final é o servidor
// (`final` do /contest/medals: acabou para todas as sedes e sem congelamento; juiz recebe o completo no meio da prova).
// Pergunta só quando pode ser: depois do fim e com o placar aberto para este espectador, no máx. 1×/min (o "Descongelar
// tudo" da cerimônia transforma o placar aberto em final com a página aberta). `medalsFinal` = já é final: não pergunta mais.
let MEDALS = null, medalsAt = 0, medalsFinal = false, ROLE = '';
let frozenView = false;     // ESTE espectador recebeu o placar congelado (X-MOJ-Frozen) —
                            // gateia o 📷: foto só aparece com o placar aberto (R4, 2026-08-30)
let refreshTimer = null;
// MOVIMENTO: `displayed` = o quadro que está na tela (o `parsed` ou um quadro do meio da sequência); `seqT` = os
// quadros agendados (morrem em qualquer render que não seja o do poll); `boardKey` = coorte+modo+problemas — mudou
// (troca de coorte, início da prova) ⇒ não anima, é outro placar.
let displayed = null, seqT = [], boardKey = '', seqEnd = 0;   // seqEnd = quando o último quadro agendado sai
// ROBUSTEZ DO POLL (05/11/2026, véspera da LATAM): um erro (429 do quebra-circuito numa rajada, 502, rede) NÃO para mais
// o poll nem apaga o placar — antes o catch trocava a tabela por "Falha ao carregar" e voltava sem reagendar: a aba
// ficava sem placar até o F5, e o F5 em massa é a própria rajada. Agora o placar anterior fica, o aviso #scoreStale
// aparece e o poll tenta de novo com espera crescente (10–20 s, 20–40 s, teto 30–60 s); o 1º sucesso volta ao ritmo
// normal. `pollGen` mata a cadeia velha quando outra começa (início da prova, troca de coorte) — eram duas em paralelo.
let pollGen = 0, pollFails = 0, everRendered = false;
// peças do boot que FALHARAM (mesma rajada): sem elas o placar fica sem brasão/bandeira/sede/balão até o F5. Cada poll
// bem-sucedido as pede de novo (uma vez por poll) até virem. nome -> caminho
const BOOT_RETRY = {};
// 401/403 não se resolve sozinho (sessão derrubada, papel sem acesso à peça): repedir a cada poll era um pedido inútil
// para sempre — abas do placar da LATAM com a sessão derrubada pediam o navbuttons ~1.800 vezes por dia cada (15/11/2026).
// A peça fica de fora até o F5; o placar público segue atualizando. Só falha de rede, 429 e 5xx voltam ao BOOT_RETRY.
function bootRetryable(e) {
  const s = e && e.status;
  return s !== 401 && s !== 403;
}


function navHref(url) {
  const c = encodeURIComponent(CONTEST);
  const map = {
    '/': `/contest/?c=${c}`, '/score': `/contest/score/?c=${c}`,
    '/all_submissions': `/contest/allsubmissions/?c=${c}`, '/stats': `/contest/statistics/?c=${c}`,
    '/pending': `/contest/judge/?c=${c}`, '/logout': '#logout',
  };
  if (map[url]) return map[url];
  return url + (url.includes('?') ? '&' : '?') + 'c=' + c;
}
let NAVBTNS = []; // últimos botões pintados — re-render quando o idioma muda (moj:lang)
function renderNav(buttons) {
  NAVBTNS = buttons;
  const nav = document.getElementById('contestNav'); nav.innerHTML = '';
  const here = location.pathname.replace(/\/+$/, '');
  buttons.forEach(b => {
    const href = navHref(b.url);
    const label = navLabel(b.url, b.label);
    if (href === '#logout') { nav.append(el('a', { href: '#', onclick: async (e) => { e.preventDefault(); await logout(CONTEST); location.href = '/contest/?c=' + encodeURIComponent(CONTEST); } }, label)); return; }
    const active = href.split('?')[0].replace(/\/+$/, '') === here;
    nav.append(el('a', { href, class: active ? 'active' : '' }, label));
  });
}
document.addEventListener('moj:lang', () => { if (NAVBTNS.length) renderNav(NAVBTNS); });

function startCountdown() {
  const eln = document.getElementById('contestCountdown');
  const pre = document.getElementById('prestartNotice');
  const preLeft = document.getElementById('prestartLeft');
  let wasBefore = false;
  const tick = () => {
    const now = serverNow();
    // PRÉ-INÍCIO: o servidor já serve a vitrine (times SEM colunas de problema); aqui é só
    // o aviso + a contagem regressiva até o start. Ao zerar, busca o placar de verdade.
    const toStart = (basic.start_time || 0) - now;
    if (toStart > 0) {
      eln.textContent = T('Começa em: ', 'Starts in: ', 'Comienza en: ') + fmtLeft(toStart);
      preLeft.textContent = fmtLeft(toStart);
      pre.classList.remove('hidden');
      wasBefore = true;
      setTimeout(tick, 1000);
      return;
    }
    // no início todo placar aberto pediria o /contest/score no MESMO segundo: espalha em até 1,5 s (o contest.js faz igual)
    if (wasBefore) { wasBefore = false; pre.classList.add('hidden'); setTimeout(pollScore, Math.random() * 1500); }
    const left = (basic.end_time || 0) - now;
    if (left > 0) { eln.textContent = T('Termina em: ', 'Ends in: ', 'Termina en: ') + fmtLeft(left); setTimeout(tick, 1000); }
    else eln.textContent = T('Competição encerrada', 'Contest ended', 'Competencia terminada');
  };
  tick();
}

// ---- regiões -----------------------------------------------------------------
// t está na sede ativa? Pela regra ÚNICA de sedes (score-filters.js › regionOptions: a sede gravada
// vence, senão a regex mais funda; pai = soma dos filhos). A sede guardada ({name, regex}) é resolvida
// para a opção da árvore atual (que traz os logins do nó); sem opção correspondente, o casamento antigo.
function curRegion() { return activeRegion ? (F.regionResolve(regionOptions(), activeRegion) || activeRegion) : null; }
function setRegion(r) {
  activeRegion = (r && (r.name || r.regex)) ? { name: r.name || '', regex: r.regex || '' } : null;
  if (activeRegion) localStorage.setItem('moj_score_region_' + CONTEST, JSON.stringify(activeRegion));
  else localStorage.removeItem('moj_score_region_' + CONTEST);
  reRender();
}
// sedes para o <select>: a ÁRVORE do regions.json (achatada, subregião indentada — é a curadoria
// do organizador e pode filtrar por regex) mais as sedes que aparecem no placar e não estão lá.
function regionOptions() { return F.regionOptions(regions, (parsed && parsed.teams) || []); }

// ---- país / escola (teams-meta) ---------------------------------------------
// EXPLÍCITO primeiro (/contest/teams — o `.team` por-usuário + assets): preenche o que o
// TXT não trouxe, marca a sede (t._region, filtro por nome) e aponta o BRASÃO p/ a rota
// team-logo. O teams-meta (regex) roda depois, só nos vazios.
// O 📷 VOLTOU (R4, 2026-08-30 — revoga a decisão de 2026-08-24 de tirá-lo): photoUrl é
// preenchido de has_photo e o render só o mostra com o placar ABERTO (opts.showPhotos =
// !frozenView) — durante o freeze a foto denunciaria quem está presente/ativo.
function applyTeamsDir(p) { F.applyTeamsDir(p, teamsDir, CONTEST); }
function applyTeamsMeta(p) { F.applyTeamsMeta(p, teamsMeta); }
// casamento ESTRITO (igual ao do relatório): quem não tem o dado NÃO casa. Era
// `t._country !== undefined && …`, então time sem bandeira aparecia em QUALQUER filtro de
// bandeira — pedir "Santa Catarina" trazia de volta todo mundo sem bandeira.
const eqi = F.eqi;
// Bandeira casa por HIERARQUIA (2026-08-30): valor sem hífen é PAÍS e agrega os estados
// (br casa br E br-*) — time brasileiro declara bandeira de ESTADO e "filtrar o Brasil"
// tem de juntá-los; valor com hífen (br-pr) segue exato. Mesma regra do by_country das
// estatísticas (prefixo) e do filtro do relatório.
function countryMatch(t) { return F.countryMatch(t, activeCountry); }
function combinedFilterFn() {
  if (!activeRegion && !activeCountry && !activeSchool) return null;
  const ar = curRegion();
  return (t) => {
    if (ar && !F.regionMatch(t, ar)) return false;
    if (!countryMatch(t)) return false;
    if (activeSchool && !eqi(t._school, activeSchool)) return false;
    return true;
  };
}
// UMA barra de filtros, com os MESMOS controles do relatório offline (coorte, bandeira,
// universidade, sede, busca) + contador de times visíveis e "limpar". As opções vêm dos times
// PRESENTES no placar exibido: trocar de coorte reconstrói as listas.
// ⚠ A barra NÃO é reconstruída sem necessidade (2026-08-30): o pollScore (30-60s) chama
// isto a cada ciclo, e reconstruir FECHAVA o dropdown aberto na mão do usuário. A barra
// nova é montada num contêiner avulso e comparada com a da tela: igual ⇒ só re-sincroniza
// os values; mudou com o usuário interagindo nela ⇒ adia p/ o próximo ciclo.
function fLabel(txt, ctl) { return el('label', {}, txt, ctl); }
let filtersSig = '';
function renderFilters() {
  const realBar = document.getElementById('scoreFilters');
  if (!realBar) return;
  const isBoard = parsed && (parsed.mode === 'icpc' || parsed.mode === 'obi');
  realBar.classList.toggle('hidden', !!anonMode);   // no anônimo não há linha p/ filtrar
  const bar = document.createElement('div');

  // COORTE (troca o placar no servidor: cada visão tem posição e ⭐ próprias — filtrar linha
  // daria estrela errada, ver lib/cohorts.sh). Duas fontes: convidados × placares paralelos.
  const coh = basic && basic.cohort;
  const svs = (basic && basic.score_views) || [];
  let viewSel = null;
  // os ids são os MESMOS do relatório offline (fView/fFlag/fUniv/fRegion/fQ/fCount): a barra é a
  // mesma coisa nos dois lugares, e é por eles que a bancada de teste mexe nos controles.
  if (coh && (coh.views || []).length > 1) {
    viewSel = el('select', { id: 'fView' },
      el('option', { value: 'geral' }, T('Geral (com convidados)', 'Overall (with guests)', 'General (con invitados)')),
      el('option', { value: 'oficial' }, T('Oficial', 'Official', 'Oficial')));
    viewSel.value = cohortView || 'geral';
  } else if (svs.length > 1) {
    viewSel = el('select', { id: 'fView' }, el('option', { value: '' }, T('Geral (todos)', 'Overall (everyone)', 'General (todos)')),
      ...svs.map((v) => el('option', { value: v.id }, v.name || v.id)));
    viewSel.value = cohortView || '';
  }
  if (viewSel) {
    viewSel.addEventListener('change', () => { cohortView = viewSel.value; pollScore(); });
    bar.append(fLabel(T('Placar:', 'Board:', 'Marcador:'), viewSel));
  }

  const rops = isBoard ? regionOptions() : [];
  if (isBoard) {
    // seletor de bandeira HIERÁRQUICO: país primeiro (agrega os estados no casamento —
    // countryMatch), estados dele indentados logo abaixo (seleção exata)
    const flags = [...new Set(parsed.teams.map(t => String(t._country || '').toLowerCase()).filter(Boolean))];
    const schools = [...new Set(parsed.teams.map(t => t._school).filter(Boolean))].sort();
    if (flags.length) {
      const byC = new Map();
      flags.forEach(c => { const cc = c.split('-')[0]; if (!byC.has(cc)) byC.set(cc, []); if (c !== cc) byC.get(cc).push(c); });
      const sel = el('select', { id: 'fFlag' }, el('option', { value: '' }, T('todas', 'all', 'todas')));
      [...byC.keys()].sort((a, b) => flagLabel(a).localeCompare(flagLabel(b))).forEach(cc => {
        sel.append(el('option', { value: cc }, flagLabel(cc)));
        byC.get(cc).sort((a, b) => flagLabel(a).localeCompare(flagLabel(b)))
          .forEach(st => sel.append(el('option', { value: st }, '  ' + flagLabel(st))));
      });
      sel.value = activeCountry;
      sel.addEventListener('change', () => { activeCountry = sel.value; reRender(); });
      bar.append(fLabel(T('Bandeira:', 'Flag:', 'Bandera:'), sel));
    }
    if (schools.length) {
      const sel = el('select', { id: 'fUniv' }, el('option', { value: '' }, T('todas', 'all', 'todas')),
        ...schools.map(s => el('option', { value: s }, s)));
      sel.value = activeSchool;
      sel.addEventListener('change', () => { activeSchool = sel.value; reRender(); });
      bar.append(fLabel(T('Universidade:', 'University:', 'Universidad:'), sel));
    }
    if (rops.length) {
      const sel = el('select', { id: 'fRegion' }, el('option', { value: '' }, T('todas', 'all', 'todas')),
        ...rops.map((r, i) => el('option', { value: String(i) },
          ' '.repeat(r.depth * 2) + (r.name || r.regex))));
      const cur = rops.indexOf(F.regionResolve(rops, activeRegion));
      sel.value = activeRegion && cur >= 0 ? String(cur) : '';
      sel.addEventListener('change', () => setRegion(sel.value === '' ? null : rops[Number(sel.value)]));
      bar.append(fLabel(T('Sede:', 'Site:', 'Sede:'), sel));
    }
  }

  const q = el('input', { id: 'fQ', class: 'filter', type: 'search',
    placeholder: T('buscar time, universidade, login…', 'search team, university, login…', 'buscar equipo, universidad, usuario…') });
  q.value = searchTerm;
  q.addEventListener('input', () => { searchTerm = q.value; reRender(); });
  bar.append(q);
  bar.append(el('button', { id: 'fClear', type: 'button', onclick: () => {
    activeCountry = ''; activeSchool = ''; searchTerm = ''; setRegion(null); renderFilters();
  } }, T('limpar filtros', 'clear filters', 'limpiar filtros')));
  bar.append(el('span', { class: 'fcount', id: 'fCount' }, ''));

  // sincroniza os CONTROLES EXISTENTES com o estado (caminho do "não reconstruir"): só
  // escreve quando difere — .value em input focado mexeria no cursor de quem digita
  const sync = () => {
    const setv = (id, v) => { const e = realBar.querySelector('#' + id); if (e && e.value !== v) e.value = v; };
    const vs = realBar.querySelector('#fView');
    if (vs && vs.options.length) {
      const want = cohortView || vs.options[0].value;
      if (vs.value !== want) vs.value = want;
    }
    setv('fFlag', activeCountry); setv('fUniv', activeSchool); setv('fQ', searchTerm);
    const rr = realBar.querySelector('#fRegion');
    if (rr) {
      const cur = rops.indexOf(F.regionResolve(rops, activeRegion));
      const want = activeRegion && cur >= 0 ? String(cur) : '';
      if (rr.value !== want) rr.value = want;
    }
  };
  const sig = bar.innerHTML;
  if (sig === filtersSig && realBar.childNodes.length) { sync(); return; }
  if (realBar.childNodes.length && realBar.contains(document.activeElement)) { sync(); return; }
  filtersSig = sig;
  realBar.innerHTML = '';
  while (bar.firstChild) realBar.append(bar.firstChild);
}
function flagLabel(c) { return flagName(c); }
// contador: quantos times a seleção deixou visíveis. Com filtro ativo o placar RENUMERA
// (R1, 2026-08-30 — revoga o "nunca renumera"): nº grande = posição no recorte, .plg = a
// geral; no ICPC a ★ passa a ser a do recorte, e o contador avisa.
function updateCount(shown, total, filtered) {
  const c = document.getElementById('fCount');
  if (!c) return;
  c.textContent = (shown === total && !filtered)
    ? T(`${total} times`, `${total} teams`, `${total} equipos`)
    : T(`Mostrando ${shown} de ${total} times`, `Showing ${shown} of ${total} teams`, `Mostrando ${shown} de ${total} equipos`)
      + (filtered && parsed && parsed.mode === 'icpc' ? T(' · ★ = 1º do recorte', ' · ★ = 1st in selection', ' · ★ = 1º del recorte') : '');
}

// ---- placar anônimo (agregado: distribuição + quartis, sem nomes) ------------
// AGREGADO do placar anônimo — o MESMO formato que a API manda a quem não é da organização (var/placar-anon.json,
// gerado pelo build.sh): {mode, n, supported, problems, per_problem, dist, q}. A organização, que recebe o TXT,
// calcula o mesmo daqui p/ o "Anônimo" local; quem não é recebe só isto (o corte é na API desde 03/10/2026).
export function aggregateOf(p) {
  const supported = p.mode === 'icpc' || p.mode === 'obi';
  const isSolved = p.mode === 'icpc' ? (v) => /^\d+\/\d+\/?\*?$/.test(v || '') : (v) => { const n = parseInt(v, 10); return v !== '' && n > 0; };
  const teams = (p.teams || []).filter((t) => !t.guest);
  const solves = supported ? teams.map((t) => p.probShorts.filter((sn) => isSolved(t.probs[sn])).length) : [];
  const n = teams.length, sorted = solves.slice().sort((a, b) => b - a);
  const at = (q) => (sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(q * sorted.length))] : 0);
  const dist = {}; solves.forEach((k) => { dist[k] = (dist[k] || 0) + 1; });
  const per = {}; (p.probShorts || []).forEach((sn) => { per[sn] = supported ? teams.filter((t) => isSolved(t.probs[sn])).length : 0; });
  return { anon: true, mode: p.mode, n, supported, problems: p.probShorts || [], per_problem: per, dist,
    q: { p25: at(0.25), median: at(0.5), p75: at(0.75), max: sorted[0] || 0 } };
}
export function renderAnon(a) {
  const box = document.getElementById('scoreContainer'); box.innerHTML = '';
  if (!a.supported) { box.innerHTML = `<span class="muted">${T('Modo anônimo é só p/ ICPC/OBI.', 'Anonymous mode is ICPC/OBI only.', 'El modo anónimo es solo para ICPC/OBI.')}</span>`; return; }
  const n = a.n || 0, q = a.q || {}, dist = a.dist || {};
  const probCounts = (a.problems || []).map((sn) => ({ sn, c: (a.per_problem || {})[sn] || 0 }));
  const card = (big, sub) => el('div', { style: 'flex:1;min-width:110px;background:#fff;border:1px solid #e3e9f2;border-radius:10px;padding:.7rem .9rem' },
    el('div', { style: 'font-size:1.7rem;font-weight:800;line-height:1' }, String(big)), el('div', { style: 'color:#64748b;font-size:.82rem' }, sub));
  const bar = (pc) => el('span', { style: 'display:inline-block;height:.7em;background:#1e57c4;border-radius:3px;min-width:2px;vertical-align:middle;width:' + pc + '%' });
  box.append(el('div', { style: 'background:#eef3fb;border-radius:8px;padding:.5rem .7rem;margin-bottom:.6rem;color:#334155' },
    '🔒 ' + T('Placar anônimo — desempenho individual oculto.', 'Anonymous scoreboard — individual performance hidden.', 'Marcador anónimo — desempeño individual oculto.')));
  box.append(el('div', { style: 'display:flex;gap:.8rem;flex-wrap:wrap;margin-bottom:.4rem' },
    card(n, T('participantes', 'participants', 'participantes')), card('≥' + (q.p25 || 0), T('top 25% resolveu', 'top 25% solved', 'top 25% resolvió')),
    card(q.median || 0, T('mediana', 'median', 'mediana')), card('≥' + (q.p75 || 0), T('75% resolveu ≥', '75% solved ≥', '75% resolvió ≥')), card(q.max || 0, T('máximo', 'max', 'máximo'))));
  const dtb = el('tbody');
  Object.keys(dist).map(Number).sort((a, b) => a - b).forEach((k) => {
    const pc = n ? Math.round(dist[k] / n * 100) : 0;
    dtb.append(el('tr', {}, el('td', {}, k + ' ' + T('problema(s)', 'problem(s)', 'problema(s)')), el('td', {}, String(dist[k])), el('td', {}, bar(pc), ' ' + pc + '%')));
  });
  box.append(el('h3', { style: 'margin:1rem 0 .3rem' }, T('Distribuição (quantos resolveram quantos)', 'Distribution', 'Distribución')),
    el('table', { class: 'score' }, el('thead', {}, el('tr', {}, el('th', {}, T('Resolvidos', 'Solved', 'Resueltos')), el('th', {}, T('Participantes', 'Participants', 'Participantes')), el('th', {}, '%'))), dtb));
  const ptb = el('tbody');
  probCounts.forEach((x) => { const pc = n ? Math.round(x.c / n * 100) : 0; ptb.append(el('tr', {}, el('td', {}, el('b', {}, x.sn)), el('td', {}, String(x.c)), el('td', {}, bar(pc), ' ' + pc + '%'))); });
  box.append(el('h3', { style: 'margin:1rem 0 .3rem' }, T('Resolvedores por problema', 'Solvers per problem', 'Solucionadores por problema')),
    el('table', { class: 'score' }, el('thead', {}, el('tr', {}, el('th', {}, T('Problema', 'Problem', 'Problema')), el('th', {}, T('Resolveram', 'Solved', 'Resolvieron')), el('th', {}, '%'))), ptb));
}

// ---- render principal --------------------------------------------------------
let parsed = null;
// reRender(fromPoll) — `fromPoll === true` SÓ no caminho do poll: é a única chamada que anima. Busca, filtro,
// ordenação por coluna, anônimo e a caixa de animação chamam sem argumento: matam a sequência em curso e desenham
// o `parsed` direto (a tabela muda porque o usuário pediu, não porque a prova andou).
function reRender(fromPoll) {
  seqT.forEach(clearTimeout); seqT = []; seqEnd = 0;
  const box = document.getElementById('scoreContainer');
  if (!parsed) { displayed = null; box.innerHTML = `<span class="muted">${T('Placar indisponível.', 'Scoreboard unavailable.', 'Marcador no disponible.')}</span>`; return; }
  // modo anônimo é agregado: filtro de linha não se aplica, então a barra sai de cena (senão
  // ficaria um contador mentindo sobre um placar que não mostra times)
  const fb = document.getElementById('scoreFilters');
  if (fb) fb.classList.toggle('hidden', !!anonMode);
  if (anonMode) { displayed = null; renderAnon(aggregateOf(parsed)); return; }
  const key = [cohortView, parsed.mode, (parsed.probShorts || []).join(',')].join('|');
  const anim = fromPoll === true && motionOn() && !!displayed && key === boardKey && !document.hidden;
  boardKey = key;
  // placar grande: menos quadros — cada um redesenha a tabela inteira (~125 ms com 600 times, ~380 ms com 2.000,
  // medido em 15/12/2026); acima de 800 linhas, um quadro só (a linha ainda desliza e o balão ainda sobe)
  const n = (parsed.teams || parsed.rows || []).length;
  const steps = anim ? planSteps(displayed, parsed, { max: n > 800 ? 1 : n > 300 ? 3 : 10 }) : [parsed];
  paintBoard(steps[0], anim);
  // espaçamento: a sequência inteira cabe em ~12 s (o poll seguinte vem em 30–60 s)
  const gap = Math.max(900, Math.min(1600, 12000 / Math.max(1, steps.length - 1)));
  steps.slice(1).forEach((st, i) => seqT.push(setTimeout(() => paintBoard(st, motionOn() && !document.hidden), gap * (i + 1))));
  seqEnd = steps.length > 1 ? Date.now() + gap * (steps.length - 1) : 0;
}
const motionOn = () => !noAnim && !reducedMotion();

// paintBoard(state, anim) — desenha UM quadro. Com `anim`: as linhas saem de onde estavam (FLIP), as células que
// mudaram ganham o efeito e o acerto solta um balão.
function paintBoard(state, anim) {
  const box = document.getElementById('scoreContainer');
  const oldWrap = box.querySelector('.board-wrap');
  const before = anim && oldWrap ? snapRows(oldWrap) : null;
  const prevCells = anim && oldWrap ? cellsOf(oldWrap.querySelector('table.score')) : null;
  const opts = { searchTerm, regionFn: combinedFilterFn(), genPlace, classified,
    showPhotos: !frozenView,   // 📷 só com o placar ABERTO (R4)
    medal: state._frame ? null : medalFn(state),   // quadro do meio da sequência: posições de passagem, sem medalha
    style: (basic && basic.balloon_style) === 'fill' ? 'fill' : 'icon' };
  let table;
  if (state.mode === 'icpc') table = renderICPC(state, opts);
  else if (state.mode === 'obi') table = renderOBI(state, opts);
  else table = renderGeneric(state, opts);
  // .board-wrap (e NÃO .chart-wrap): o placar não rola para o lado — as larguras do
  // <colgroup> já garantem que tudo cabe, quebrando linha quando precisa.
  const wrap = el('div', { class: 'board-wrap' }, table);
  box.innerHTML = '';
  box.append(wrap);
  displayed = state;
  updateCount(Number(table.dataset.shown || 0), Number(table.dataset.total || 0),
    !!((searchTerm && searchTerm.trim()) || opts.regionFn));
  if (!anim) return;
  const spawn = applyCellFx(cellChanges(prevCells, table, state.mode), { host: wrap, mode: state.mode,
    color: (sn) => balloonColorHex(state.balloons || BALLOONS, sn) });
  const dur = flipRows(table.tBodies[0], before, { trail: true });
  releaseBalloons(wrap, spawn, dur ? dur * 0.55 : 120);
}

// a medalha de cada time neste placar, ou null: só ICPC, placar final, a classificação OFICIAL (o geral ou ele com
// os convidados, que não consomem posição — placar paralelo de coorte tem outra classificação) e nunca o recorte do
// .diretor (a posição dele é a do recorte). Com filtro, a medalha segue a posição oficial (t.place), não a do recorte.
function medalFn(state) {
  if (!MEDALS || !medalsFinal || frozenView || !state || state.mode !== 'icpc' || ROLE === 'diretor') return null;
  if (cohortView && cohortView !== 'geral' && cohortView !== 'oficial') return null;
  return (t) => medalOf(t.place, t.total, MEDALS);
}
// true = virou final COM números (quem chama redesenha). Não segura o poll: roda depois do render.
async function maybeMedals() {
  if (medalsFinal || frozenView || ROLE === 'diretor' || !basic || !basic.end_time || serverNow() <= basic.end_time) return false;
  if (Date.now() - medalsAt < 55000) return false;
  medalsAt = Date.now();
  try {
    const r = await apiGet('/contest/medals?contest=' + encodeURIComponent(CONTEST), { contest: CONTEST, auth: isAuth });
    if (r && r.final) { medalsFinal = true; MEDALS = r.geral || null; return !!MEDALS; }
  } catch { /* sem a rota (servidor antigo, rede): sem medalha, como antes */ }
  return false;
}

// posição de cada login no placar GERAL (a visão que ESTE espectador recebe sem `?view=`).
// Serve p/ o placar de coorte mostrar as duas classificações, como o relatório offline.
async function fetchGenPlace() {
  genPlace = null;
  // só faz sentido num placar paralelo/de coorte; 'geral' e 'oficial' diferem só por convidado,
  // que não consome posição — a classificação é a mesma e o 2º número seria ruído.
  if (!cohortView || cohortView === 'geral' || cohortView === 'oficial') return;
  let txt = '';
  try { txt = await apiGetText('/contest/score?contest=' + encodeURIComponent(CONTEST), { contest: CONTEST, auth: isAuth }); }
  catch { return; }
  const lines = txt.replace(/\r/g, '').split('\n');
  const mode = (lines[0] || '').trim().toLowerCase();
  const data = lines.slice(1).filter(Boolean);
  if (!data.length) return;
  let p = null;
  if (/^icpc/.test(mode)) p = parseICPC(data, BALLOONS, mode.split(/\s+/).includes('s'), mode.split(/\s+/).includes('g'));
  else if (/^obi/.test(mode)) p = parseOBI(data);
  if (!p) return;
  const m = {};
  p.teams.forEach(t => { if (t.username && t.place != null) m[t.username] = t.place; });
  genPlace = Object.keys(m).length ? m : null;
}
// AVISO DE FREEZE. Quem decide é o servidor (cabeçalho `X-MOJ-Frozen` do /contest/score): a
// página não tem como saber se ESTE espectador recebeu o placar congelado ou o completo. Sem o
// aviso, o competidor lê um placar parado nos últimos 60 minutos achando que é o placar de
// verdade — e é justamente o momento mais tenso da prova.
function setFrozenNotice(on) {
  const box = document.getElementById('freezeNotice');
  if (!box) return;
  box.classList.toggle('hidden', !on);
  if (!on) return;
  const t = (basic && basic.freeze_time) || 0;
  const el2 = document.getElementById('freezeSince');
  if (el2) el2.textContent = t ? new Date(t * 1000).toLocaleTimeString(uiLocale()) : '';
}

async function pollScore() {
  clearTimeout(refreshTimer);
  const gen = ++pollGen;
  let txt = '';
  try {
    const r = await apiGetTextMeta('/contest/score?contest=' + encodeURIComponent(CONTEST)
      + (cohortView ? '&view=' + encodeURIComponent(cohortView) : ''),
      { contest: CONTEST, auth: isAuth });
    if (gen !== pollGen) return;            // outra cadeia começou enquanto esta esperava: esta morre aqui
    txt = r.text;
    frozenView = r.headers.get('X-MOJ-Frozen') === '1';
    setFrozenNotice(frozenView);
    // PLACAR ANÔNIMO cortado NA API: quem não é da organização recebe só o agregado (JSON), nunca o TXT com nomes
    if (r.headers.get('X-MOJ-Anon') === '1') {
      serverAnon = true; anonMode = true; parsed = null;
      const fb = document.getElementById('scoreFilters'); if (fb) fb.classList.add('hidden');
      let agg = null; try { agg = JSON.parse(txt); } catch { agg = null; }
      if (agg) renderAnon(agg);
      else document.getElementById('scoreContainer').innerHTML = `<span class="muted">${T('Placar ainda não gerado.', 'Scoreboard not generated yet.', 'El marcador aún no se ha generado.')}</span>`;
      pollOk();
      refreshTimer = setTimeout(pollScore, 30000 + Math.random() * 30000);
      return;
    }
  }
  catch (e) {
    if (gen !== pollGen) return;
    const box = document.getElementById('scoreContainer');
    if (basic && basic.secret && (!isAuth || (e && (e.status === 401 || e.status === 403)))) {
      // contest SUPER SECRETO: o placar exige sessão do contest — convite ao login, sem erro cru
      box.innerHTML = `<div class="section" style="text-align:center"><h2>🔒 ${T('Contest privado', 'Private contest', 'Competencia privada')}</h2>
        <p class="muted">${T('Entre no contest para ver o placar.', 'Log in to the contest to view the scoreboard.', 'Inicia sesión en la competencia para ver el marcador.')}</p>
        <p><a class="btn" href="/contest/?c=${encodeURIComponent(CONTEST)}">${T('Entrar →', 'Log in →', 'Iniciar sesión →')}</a></p></div>`;
      return;
    }
    // o placar anterior FICA (sem ele, o erro); o poll segue com espera crescente
    if (!everRendered) box.innerHTML = `<span class="error-box">${T('Falha ao carregar o placar — tentando de novo.', 'Failed to load scoreboard — retrying.', 'Error al cargar el marcador — reintentando.')}</span>`;
    else { const st = document.getElementById('scoreStale'); if (st) st.classList.remove('hidden'); }
    pollFails++;
    const base = Math.min(30000, 10000 * 2 ** (pollFails - 1));
    refreshTimer = setTimeout(pollScore, base + Math.random() * base);
    return;
  }

  const lines = txt.replace(/\r/g, '').split('\n');
  const mode = (lines[0] || '').trim().toLowerCase();
  const dataLines = lines.slice(1).filter(Boolean);

  if (!dataLines.length) {
    // só o modo (placar ainda não gerado)
    parsed = null;
    document.getElementById('scoreContainer').innerHTML = `<span class="muted">${T('Placar ainda não gerado.', 'Scoreboard not generated yet.', 'El marcador aún no se ha generado.')}</span>`;
  } else if (/^icpc/.test(mode)) {
    // flag `s` na linha do modo = células em SEGUNDOS (R6) — o parse exibe minutos
    parsed = parseICPC(dataLines, BALLOONS, mode.split(/\s+/).includes('s'), mode.split(/\s+/).includes('g'));
  } else if (/^obi/.test(mode)) {
    parsed = parseOBI(dataLines);
  } else {
    // treino / heuristic / outro / qualquer outro -> genérico
    parsed = parseGeneric(dataLines, mode || 'outro');
  }
  await retryBoot();
  if (gen !== pollGen) return;
  if (parsed) {
    if (!parsed.balloons) parsed.balloons = BALLOONS;
    applyTeamsDir(parsed); applyTeamsMeta(parsed);
    await fetchGenPlace();
    if (gen !== pollGen) return;
    // a mesma classificação nos dois placares (nada a informar) ⇒ não mostra a 2ª posição
    if (genPlace && parsed.teams.every(t => t.place == null || genPlace[t.username] === t.place)) genPlace = null;
    renderFilters(); reRender(true);   // o ÚNICO render que anima (a prova andou)
    // medalhas: o pedido não segura o placar. Se virou final no meio de uma sequência (o descongelamento chega com
    // ela), o último quadro já sai com as medalhas; depois dela, um redesenho direto as põe.
    if (/^icpc/.test(mode)) maybeMedals().then((on) => { if (on && gen === pollGen && Date.now() >= seqEnd) reRender(); });
  }

  pollOk();
  refreshTimer = setTimeout(pollScore, 30000 + Math.random() * 30000); // 30–60s
}
// o poll deu certo: zera a espera crescente e tira o aviso de placar desatualizado
function pollOk() {
  pollFails = 0; everRendered = true;
  const st = document.getElementById('scoreStale'); if (st) st.classList.add('hidden');
}
// pede de novo as peças do boot que falharam (ver BOOT_RETRY); quem chega é aplicado antes do render deste poll
async function retryBoot() {
  const names = Object.keys(BOOT_RETRY);
  if (!names.length) return;
  await Promise.all(names.map(async (n) => {
    let r;
    try { r = await apiGet(BOOT_RETRY[n], { contest: CONTEST, auth: isAuth }); } catch (e) { if (!bootRetryable(e)) delete BOOT_RETRY[n]; return; }
    delete BOOT_RETRY[n];
    applyBootPiece(n, r);
  }));
}
function applyBootPiece(n, r) {
  if (n === 'navbuttons') { const b = Array.isArray(r) ? r : ((r && r.buttons) || []); if (b.length) renderNav(b); }
  else if (n === 'balloons') BALLOONS = r ? (r.balloons || r) : {};
  else if (n === 'regions') regions = r ? (Array.isArray(r) ? r : (r.regions || [])) : [];
  else if (n === 'teams-meta') teamsMeta = r ? (r.rules || (Array.isArray(r) ? r : [])) : [];
  else if (n === 'teams') teamsDir = (r && r.teams) || {};
  else if (n === 'classification') classified = classifiedMap(r);
}

// ---- boot --------------------------------------------------------------------
let BALLOONS = {};
async function boot() {
  if (!CONTEST) { document.body.innerHTML = '<div class="container"><div class="error-box">' + T('Contest não informado (use ?c=&lt;id&gt;).', 'No contest specified (use ?c=&lt;id&gt;).', 'No se indicó ninguna competencia (usa ?c=&lt;id&gt;).') + '</div></div>'; return; }
  try { basic = await apiGet('/contest/basic?contest=' + encodeURIComponent(CONTEST), {}); }
  catch { document.body.innerHTML = '<div class="container"><div class="error-box">' + T('Contest não encontrado.', 'Contest not found.', 'Competencia no encontrada.') + '</div></div>'; return; }
  if (basic.locale) setLang(basic.locale, { persist: false });
  document.title = T('Placar — ', 'Scoreboard — ', 'Marcador — ') + (basic.contest_name || 'Contest') + ' — MOJ';
  document.getElementById('contestTitle').textContent = basic.contest_name || 'Contest';
  document.getElementById('backBtn').href = '/contest/?c=' + encodeURIComponent(CONTEST);
  startCountdown();
  // PARTICIPAÇÃO VIRTUAL: o link (p/ o site PRINCIPAL: por subdomínio o token do treino não existe aqui) só aparece
  // quando o PORTÃO deixa — /contest/virtual roda o mesmo vr_load das rotas do virtual. Antes bastava "módulo ligado +
  // prova encerrada" e o link aparecia num contest com problema privado (07/10/2026). Só pergunta quando pode dar
  // certo (módulo ligado, prova encerrada), e não segura o placar: roda à parte.
  if ((basic.modules || []).includes('virtual') && basic.end_time && serverNowMs() / 1000 > basic.end_time) {
    apiGet('/contest/virtual?contest=' + encodeURIComponent(CONTEST), {}).then((v) => {
      if (!v || v.available !== true) return;
      // o virtual mora no site principal (sessão do treino): no subdomínio, o link sobe p/ ele
      document.getElementById('virtualLink').href = (contestHost() ? baseOrigin() : '') + '/treino/virtual/?c=' + encodeURIComponent(CONTEST);
      document.getElementById('virtualNotice').classList.remove('hidden');
    }).catch(() => {});
  }

  const st = await status(CONTEST);
  isAuth = !!st.logged_in;
  mountContestUserChip(st);   // nome · login no cabeçalho, como nas outras páginas (issue #29)
  ROLE = st.role || '';
  if (st.role === 'diretor') { const rh = document.getElementById('roleHelp'); if (rh) rh.classList.remove('hidden'); }
  mountSiteFooter().catch(() => {});
  document.getElementById('publicNotice').classList.toggle('hidden', isAuth);

  // nav + balões + regiões + times (auth quando possível; tolerante a falha)
  // a peça que FALHA (rajada: 429/502) vai p/ o BOOT_RETRY e o próximo poll bem-sucedido a pede de novo (401/403 não:
  // bootRetryable)
  const piece = (n) => { const path = '/contest/' + n + '?contest=' + encodeURIComponent(CONTEST);
    return apiGet(path, { contest: CONTEST, auth: isAuth }).catch((e) => { if (bootRetryable(e)) BOOT_RETRY[n] = path; return null; }); };
  const [nav, bc, rg, tm, td, mani, cls] = await Promise.all([
    piece('navbuttons'), piece('balloons'), piece('regions'), piece('teams-meta'), piece('teams'),
    flagManifest().catch(() => ({ countries: [], br_states: [] })),
    piece('classification'),
  ]);
  if (nav) { const buttons = Array.isArray(nav) ? nav : (nav.buttons || []); if (buttons.length) renderNav(buttons); }
  BALLOONS = bc ? (bc.balloons || bc) : {};
  regions = rg ? (Array.isArray(rg) ? rg : (rg.regions || [])) : [];
  teamsMeta = tm ? (tm.rules || (Array.isArray(tm) ? tm : [])) : [];
  teamsDir = (td && td.teams) || {};
  // classificação p/ as próximas fases (um chip por estágio): só o PUBLICADO chega aqui (o admin vê o
  // rascunho marcado)
  classified = classifiedMap(cls);
  // (nome da bandeira: flagName de shared/flags.js — fonte única; o mapa manual daqui colidia
  //  UF com país, issue #21)

  // controles (busca, bandeira, universidade, sede e coorte vivem na barra: renderFilters)
  // a caixa nasce com o que o usuário escolheu da última vez; desligar no meio de uma sequência a encerra já
  const na = document.getElementById('noAnim'); na.checked = noAnim;
  na.addEventListener('change', (e) => {
    noAnim = e.target.checked;
    localStorage.setItem('moj_score_noanim_' + CONTEST, noAnim ? '1' : '0');
    if (noAnim && seqT.length) reRender();
  });

  // modo anônimo: forçado pelo contest (não-admin não desliga) ou alternável localmente
  forcedAnon = !!(basic && basic.score_anon);
  anonMode = forcedAnon || localStorage.getItem('moj_score_anon_' + CONTEST) === '1';
  if (!(forcedAnon && !st.is_admin) && !serverAnon) {
    const cb = el('input', { type: 'checkbox' }); cb.checked = anonMode;
    cb.addEventListener('change', () => { anonMode = cb.checked; localStorage.setItem('moj_score_anon_' + CONTEST, cb.checked ? '1' : '0'); reRender(); });
    document.getElementById('noAnim').parentNode.parentNode.append(
      el('label', { class: 'small', style: 'margin-left:.6rem' }, cb, ' ' + T('Anônimo', 'Anonymous', 'Anónimo')));
  }

  // COORTES: o AVISO p/ quem é convidado (o seletor de placar mora na barra de filtros, junto
  // dos outros — quem escolhe a visão está filtrando o placar como quem escolhe uma bandeira).
  const coh = basic && basic.cohort;
  if (coh && (coh.unranked || !coh.public)) {
    const main = document.querySelector('main.container') || document.body;
    main.prepend(el('div', { class: 'alert', style: 'font-weight:600' },
      T(`🏅 Você está na categoria “${coh.name}” (convidado): aparece neste placar, mas fora da classificação oficial.`,
        `🏅 You are in the “${coh.name}” category (guest): you show up on this scoreboard, but outside the official ranking.`,
        `🏅 Estás en la categoría “${coh.name}” (invitado): apareces en este marcador, pero fuera de la clasificación oficial.`)));
  }

  // ordenação por clique no cabeçalho (delegação)
  document.getElementById('scoreContainer').addEventListener('click', (e) => {
    const th = e.target.closest('table.score th');
    if (!th || !parsed) return;
    sortByHeader(th);
  });

  await pollScore();
}

// ordenação simples por coluna clicada (placar já vem ordenado; isto é um extra do usuário)
let sortState = { key: null, asc: false };
function sortByHeader(th) {
  const ths = Array.from(th.parentNode.children);
  const colIndex = ths.indexOf(th); // 0 = '#'
  if (colIndex <= 0) { // voltar à ordem original do servidor
    sortState = { key: null, asc: false };
    reRender();
    return;
  }
  const key = th.textContent.trim();
  sortState.asc = (sortState.key === key) ? !sortState.asc : false;
  sortState.key = key;
  const dir = sortState.asc ? 1 : -1;
  const numCmp = (a, b) => {
    const na = parseFloat(a), nb = parseFloat(b);
    if (!Number.isNaN(na) && !Number.isNaN(nb)) return (na - nb) * dir;
    return String(a).localeCompare(String(b)) * dir;
  };
  if (parsed.mode === 'icpc' || parsed.mode === 'obi') {
    // colunas: 0=#,1=Bandeira(se houver)... usamos os campos conhecidos
    if (/^total$/i.test(key)) parsed.teams.sort((a, b) => numCmp(a.total, b.total));
    else if (parsed.probShorts.includes(key)) parsed.teams.sort((a, b) => numCmp(a.probs[key] || '', b.probs[key] || ''));
    else parsed.teams.sort((a, b) => numCmp((a.teamName || a.username), (b.teamName || b.username)));
  } else {
    const hi = parsed.header.findIndex(h => h.trim() === key);
    if (hi >= 0) parsed.rows.sort((a, b) => numCmp(a[hi] || '', b[hi] || ''));
  }
  reRender();
}

boot();
