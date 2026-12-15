// contest/score/score-obi.js — renderizador OBI (células = pontos).
// Header (após remover marcadores): [flag:]username[:univ short]:team name:<SHORTS...>:Total
import { el } from '/shared/ui.js';
import { T } from '/shared/i18n.js';
import { flagEl } from '/shared/flags.js';
import { sonicEnabled, sonicImgHTML } from '/shared/sonic.js';
import { setMediaSrc, mediaLink } from '/shared/media-auth.js';
import { filterTeams } from './score-icpc.js';
import { scoreCols } from './score-cols.js';

function escHtml(s) { return String(s).replace(/[<>&"']/g, c => ({ '<': '&lt;', '>': '&gt;', '&': '&amp;', '"': '&quot;', "'": '&#39;' })[c]); }

const SYS = ['flag', 'username', 'univ short', 'team name', 'univ full', 'total'];

export function parseOBI(lines) {
  if (lines.length < 1) return null;
  const headerRaw = lines[0].split(':');
  let start = 0;
  while (start < headerRaw.length && /^(desc|asc)$/i.test(headerRaw[start].trim())) start++;
  const header = headerRaw.slice(start);

  const idx = (name) => header.findIndex(h => h.trim().toLowerCase() === name);
  const iFlag = idx('flag'), iUser = idx('username'), iUnivS = idx('univ short'),
        iTeam = idx('team name'), iUnivF = idx('univ full'), iTotal = idx('total');
  const probEnd = iTotal >= 0 ? iTotal : header.length;
  const probIdx = [];
  for (let i = 0; i < probEnd; i++) if (!SYS.includes(header[i].trim().toLowerCase())) probIdx.push(i);
  const probShorts = probIdx.map(i => header[i]);

  const teams = lines.slice(1).filter(Boolean).map(line => {
    const v = line.split(':');
    const t = {
      flag: iFlag >= 0 ? (v[iFlag] || '') : '',
      username: iUser >= 0 ? (v[iUser] || '') : '',
      univShort: iUnivS >= 0 ? (v[iUnivS] || '') : '',
      teamName: iTeam >= 0 ? (v[iTeam] || '') : '',
      univFull: iUnivF >= 0 ? (v[iUnivF] || '') : '',
      total: iTotal >= 0 ? (v[iTotal] || '') : '',
      probs: {},
    };
    probIdx.forEach((ci, k) => { t.probs[probShorts[k]] = v[ci] || ''; });
    return t;
  });
  numberOBI(teams);
  return { mode: 'obi', probShorts, teams, hasFlag: iFlag >= 0, hasUnivShort: iUnivS >= 0, hasUnivFull: iUnivF >= 0 };
}

// numberOBI(teams) — carimba t.place numa lista JÁ ORDENADA (o parse e os quadros do "uma por vez").
// Ranking de competição: empate (mesmo total) compartilha a posição e CONSOME —
// N empatados em P ⇒ o próximo é P+N (regra única com o placar ICPC, 2026-08-31)
export function numberOBI(teams) {
  teams.forEach((t, i) => {
    const prev = i > 0 ? teams[i - 1] : null;
    t.place = (prev && prev.total === t.total) ? prev.place : i + 1;
  });
  return teams;
}

export function renderOBI(parsed, opts) {
  const { searchTerm = '', regionFn = null, genPlace = null, showPhotos = false } = opts || {};
  let teams = filterTeams(parsed.teams, searchTerm);
  if (regionFn) teams = teams.filter(regionFn);

  // filtro ativo renumera (R1): nº grande = posição no recorte (ordem do parse),
  // .plg = a posição geral; genPlace (coorte×geral) só sem filtro — nunca 3 números
  const filtered = !!(searchTerm && searchTerm.trim()) || !!regionFn;
  const sliceMap = new Map();
  if (filtered) {
    teams.slice().sort((a, b) => (a.place || 0) - (b.place || 0))
      .forEach((t, i) => sliceMap.set(t.username, i + 1));
  }

  const table = el('table', { class: 'score m-obi' });
  table.dataset.shown = String(teams.length);          // contador da barra de filtros
  table.dataset.total = String(parsed.teams.length);
  // larguras por <colgroup> (table-layout:fixed) — o placar não rola para o lado
  scoreCols(table, parsed.probShorts.length, { flag: !!parsed.hasFlag, penalty: false });
  const headRow = el('tr', {}, el('th', {}, '#',
    (filtered || genPlace) ? el('span', { class: 'plg' }, T('Geral', 'Overall', 'General')) : null));
  if (parsed.hasFlag) headRow.append(el('th', { title: T('Bandeira', 'Flag', 'Bandera') }, ''));
  headRow.append(el('th', {}, T('Equipe', 'Team', 'Equipo')));
  const sonic = sonicEnabled(parsed.balloons);
  parsed.probShorts.forEach(pb => headRow.append(sonic
    ? el('th', { class: 'prob', html: sonicImgHTML(pb) + ' ' + escHtml(pb) })
    : el('th', { class: 'prob' }, pb)));
  headRow.append(el('th', {}, 'Total'));
  table.append(el('thead', {}, headRow));

  const tb = el('tbody');
  teams.forEach(t => {
    const tr = el('tr', { id: 'tr-team-' + t.username.replace(/\W/g, '_'), 'data-u': t.username });
    const shownPlace = filtered ? sliceMap.get(t.username) : t.place;
    if (shownPlace === 1 && Number(t.total) > 0) tr.classList.add('lead-row');
    if (filtered) {
      tr.append(el('td', { class: 'cl-place' }, String(sliceMap.get(t.username) || ''),
        el('span', { class: 'plg',
          title: T('Posição no placar completo (sem o filtro)', 'Position in the full scoreboard (without the filter)', 'Posición en el marcador completo (sin el filtro)') }, String(t.place))));
    } else {
      const gp = genPlace ? genPlace[t.username] : null;
      tr.append(el('td', { class: 'cl-place' }, String(t.place),
        gp != null ? el('span', { class: 'plg',
          title: T('Posição no placar geral', 'Position in the overall scoreboard', 'Posición en el marcador general') }, String(gp)) : null));
    }
    if (parsed.hasFlag) {
      const flagTd = el('td', {});
      if (t.flag) { const fi = flagEl(t.flag, { height: 18, title: t.flagTitle || t.flag }); if (fi) flagTd.append(fi); }
      tr.append(flagTd);
    }
    const safeLogo = /^(data:image\/|\/|https?:)/.test(t.schoolLogo || '') ? String(t.schoolLogo).replace(/"/g, '') : '';
    // o brasão sai da string de HTML e vira NÓ (o `setMediaSrc` põe o src e o `lazy` nativo).
    // O `safeLogo` valida a URL porque o `rule.logo` do teams-meta é escolha do admin.
    // ⚠ o `lazy` não é enfeite: sem ele o 1º render de uma prova grande pediria uma imagem — um
    // fork de bash sob fcgiwrap — por LINHA do placar.
    const logoImg = safeLogo ? el('img', { alt: '', loading: 'lazy',
      style: 'height:16px;vertical-align:middle;margin-right:4px;border-radius:2px',
      onerror: (e) => e.target.remove() }) : null;
    const label = (parsed.hasUnivShort && t.univShort ? `[${escHtml(t.univShort)}] ` : '') + escHtml(t.teamName || t.username);
    const teamTd = el('td', { class: 'team',
      title: [(parsed.hasUnivFull && t.univFull) || '', t.username].filter(Boolean).join(' · '), html: label });
    if (logoImg) { teamTd.prepend(logoImg, ' '); setMediaSrc(logoImg, safeLogo, { lazy: true, onerror: () => logoImg.remove() }); }
    // 📷 = foto do time, SÓ com o placar aberto (opts.showPhotos = !frozen — R4, 2026-08-30)
    if (showPhotos && t.photoUrl) {
      teamTd.append(' ', mediaLink(t.photoUrl,
        { title: T('Ver a foto do time', 'View team photo', 'Ver la foto del equipo'), style: 'text-decoration:none' }, '📷'));
    }
    tr.append(teamTd);
    parsed.probShorts.forEach(sn => {
      const v = t.probs[sn] || '';
      const n = parseInt(v, 10);
      if (v !== '' && n > 0) {
        const td = el('td', { class: 'cell ok', title: sn + ': ' + v, 'data-sn': sn, 'data-v': v }, el('span', { class: 'pv' }, v));
        td.style.cssText = 'background:#dde9ff;color:#1346aa;font-weight:700'; tr.append(td);
      } else if (v === '0') {
        const td = el('td', { class: 'cell c-try', title: sn + ': 0', 'data-sn': sn, 'data-v': v }, el('span', { class: 'pv' }, v));
        td.style.cssText = 'background:#fbe7e9;color:#c4314b;font-weight:700'; tr.append(td);
      } else tr.append(el('td', { class: 'cell', title: sn, 'data-sn': sn, 'data-v': v }, ''));
    });
    tr.append(el('td', { class: 'cell tot', 'data-sn': '_tot', 'data-v': t.total }, el('span', { class: 'tv' }, t.total)));
    tb.append(tr);
  });
  table.append(tb);
  return table;
}
