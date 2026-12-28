// contest/admin/problems-tab.js — "Prova › Problemas": a prova em si.
// Sanfona por problema (renomear, linguagens, pool de juízes, enunciado) + o painel
// compartilhado de busca/sorteio do banco (makeBankPanel, o mesmo do wizard).
import { el } from '/shared/ui.js';
import { apiGet, apiPost } from '/shared/api.js';
import { fileToBase64 } from '/shared/auth.js';
import { makeLangPicker, makeJudgePicker, makeBankPanel } from '/shared/contest-config/index.js';
import { T } from '/shared/i18n.js';
import { STMT_LANGS, STMT_SHORT, stmtName } from '/shared/statement-langs.js';
import { makeStatementLangsPanel } from '/contest/admin/statement-langs-panel.js';
import { makeTitleChips } from '/shared/problem-titles.js';

const enc = encodeURIComponent;

export function makeProblemsTab(CONTEST) {
  const G = { contest: CONTEST, auth: true };
  const panel = el('div', { class: 'section' }, el('h2', {}, T('📚 Problemas', '📚 Problems', '📚 Problemas')));
  const list = el('div', {});
  let PHASE = 'running';   // before | running | ended (GET admin/problems) — reordenar confirma fora do "before"

  async function act(p) {
    try { await apiPost('/contest/admin/problems?contest=' + enc(CONTEST), p, G); loadList(); }
    catch (e) { alert(e.message || T('falha', 'failed', 'fallido')); }
  }
  async function postProb(payload, msgEl, reload, okText) {
    if (msgEl) { msgEl.className = 'small'; msgEl.textContent = T('Salvando…', 'Saving…', 'Guardando…'); }
    try {
      await apiPost('/contest/admin/problems?contest=' + enc(CONTEST), payload, G);
      if (msgEl) msgEl.textContent = okText || T('✓ salvo', '✓ saved', '✓ guardado');
      if (reload) loadList();
    } catch (e) {
      if (msgEl) { msgEl.className = 'small error-box'; msgEl.textContent = e.message || T('falha', 'failed', 'fallido'); }
      else alert(e.message || T('falha', 'failed', 'fallido'));
    }
  }

  // reordenar com letras AUTOMÁTICAS troca as letras (A↔B): cor de balão e clarifications acompanham o problema
  // (servidor), mas os times conhecem os problemas pela letra — com a prova no ar, confirma antes
  const reorder = (o) => {
    if (PHASE !== 'before' && !confirm(T('A prova já começou: reordenar troca as LETRAS dos problemas (cores de balão e clarifications acompanham cada problema). Os times passam a ver as letras novas. Continuar?',
      'The contest has already started: reordering changes the problem LETTERS (balloon colours and clarifications follow each problem). Teams will see the new letters. Continue?',
      'La competencia ya empezó: reordenar cambia las LETRAS de los problemas (los colores de globo y las aclaraciones acompañan a cada problema). Los equipos verán las letras nuevas. ¿Continuar?'))) return;
    act({ action: 'reorder', order: o });
  };
  function problemAccordion(p, i, ps, letters) {
    const body = el('div', { class: 'acc-body hidden' });
    const tog = el('span', { class: 'acc-tog' }, '▶');
    const stop = (e) => e.stopPropagation();
    const head = el('div', { class: 'acc-head' },
      tog, el('b', {}, p.letter), ' ', el('span', {}, p.name || ''),
      el('span', { class: 'small muted', style: 'font-family:var(--mono); margin-left:.4rem' }, (p.source || 'cdmoj') + '/' + p.problem_id),
      el('span', { style: 'flex:1' }),
      el('button', { class: 'btn ghost', title: T('subir', 'move up', 'subir'), onclick: (e) => { stop(e); if (i > 0) { const o = letters.slice(); [o[i - 1], o[i]] = [o[i], o[i - 1]]; reorder(o); } } }, '↑'),
      el('button', { class: 'btn ghost', title: T('descer', 'move down', 'bajar'), onclick: (e) => { stop(e); if (i < ps.length - 1) { const o = letters.slice(); [o[i + 1], o[i]] = [o[i], o[i + 1]]; reorder(o); } } }, '↓'),
      el('button', { class: 'btn danger', title: T('remover', 'remove', 'quitar'), onclick: (e) => { stop(e); if (confirm(T('Remover ', 'Remove ', 'Quitar ') + p.letter + '?')) act({ action: 'remove', letter: p.letter }); } }, '✕'));
    head.addEventListener('click', () => { const hid = body.classList.toggle('hidden'); tog.textContent = hid ? '▶' : '▼'; });

    // --- renomear (nome E identificador: a letra pode ser custom — W1, Q… — e o reorder a preserva) ---
    // Com enunciado traduzido, os chips PT·EN·ES preenchem o nome com o título de um idioma (Renomear grava).
    const nameInp = el('input', { value: p.name || '', style: 'max-width:280px' });
    const tChips = makeTitleChips(p.titles, () => nameInp.value, (v) => { nameInp.value = v; });
    nameInp.addEventListener('input', () => { tChips.repaint && tChips.repaint(); });
    const letInp = el('input', { value: p.letter || '', maxlength: '3', style: 'width:4.5rem; font-family:var(--mono)' });
    const rnMsg = el('div', { class: 'small' });
    const saveRename = () => {
      const payload = { action: 'rename', letter: p.letter, name: nameInp.value };
      const nl = letInp.value.trim();
      if (nl && nl !== p.letter) payload.new_letter = nl;
      postProb(payload, rnMsg, true);
    };
    // --- linguagens (inline) ---
    const picker = makeLangPicker(p.languages || []);
    const lMsg = el('div', { class: 'small' });
    // --- pool de juízes (inline) ---
    const jPicker = makeJudgePicker(p.judges || [], G);
    const jMsg = el('div', { class: 'small' });
    // --- enunciado: atualizar do banco / enviar HTML / enviar PDF ---
    const sMsg = el('div', { class: 'small' });
    const htmlIn = el('input', { type: 'file', accept: '.html,.htm,text/html', style: 'max-width:200px' });
    const pdfIn = el('input', { type: 'file', accept: '.pdf,application/pdf', style: 'max-width:200px' });
    // idioma do arquivo enviado/removido: <skey>.html (PT) ou <skey>.<lang>.html
    const langSel = el('select', { title: T('Idioma do arquivo', 'File language', 'Idioma del archivo') },
      ...STMT_LANGS.map((l) => el('option', { value: l }, STMT_SHORT[l] + ' — ' + stmtName(l))));
    const sendStmt = async (payload) => postProb({ action: 'statement', letter: p.letter, lang: langSel.value, ...payload }, sMsg, false);

    body.append(
      el('div', { class: 'row', style: 'margin:.3rem 0; flex-wrap:wrap' },
        el('span', { class: 'small muted' }, T('Identificador:', 'Identifier:', 'Identificador:')), letInp,
        el('span', { class: 'small muted' }, T('Nome:', 'Name:', 'Nombre:')), nameInp, tChips,
        el('button', { class: 'btn ghost', onclick: saveRename }, T('Renomear', 'Rename', 'Renombrar')), rnMsg),
      el('div', { style: 'margin:.5rem 0' }, el('div', { class: 'small muted' }, T('💻 Linguagens (nenhuma marcada = herda do contest):', '💻 Languages (none checked = inherits from contest):', '💻 Lenguajes (ninguno marcado = hereda de la competencia):')),
        picker.el, el('div', { class: 'row' }, el('button', { class: 'btn', onclick: () => postProb({ action: 'langs', letter: p.letter, languages: picker.get() }, lMsg, false) }, T('Salvar linguagens', 'Save languages', 'Guardar lenguajes')), lMsg)),
      el('div', { style: 'margin:.5rem 0' }, el('div', { class: 'small muted' }, T('🖥️ Máquinas de juiz deste problema (nenhuma marcada = herda o pool do contest):', '🖥️ Judge machines for this problem (none checked = inherits the contest pool):', '🖥️ Máquinas de juez para este problema (ninguna marcada = hereda el pool de la competencia):')),
        jPicker.el, el('div', { class: 'row' }, el('button', { class: 'btn', onclick: () => postProb({ action: 'judges', letter: p.letter, judges: jPicker.get() }, jMsg, false) }, T('Salvar máquinas', 'Save machines', 'Guardar máquinas')), jMsg)),
      el('div', { style: 'margin:.5rem 0' }, el('div', { class: 'small muted' }, T('📄 Enunciado:', '📄 Statement:', '📄 Enunciado:')),
        el('div', { class: 'row', style: 'flex-wrap:wrap; gap:.4rem' },
          el('button', { class: 'btn ghost', title: T('Re-buscar do banco de problemas (regenera o enunciado em todos os idiomas)', 'Re-fetch from the problem bank (regenerates the statement in every language)', 'Volver a traer del banco de problemas (regenera el enunciado en todos los idiomas)'),
            onclick: () => postProb({ action: 'statement', letter: p.letter, refresh: true }, sMsg, false,
              T('✓ atualização pedida — o MOJ reindexa o problema e troca o enunciado em alguns segundos (o atual fica até lá)', '✓ refresh requested — MOJ reindexes the problem and swaps the statement in a few seconds (the current one stays until then)', '✓ actualización solicitada — el MOJ reindexa el problema y cambia el enunciado en unos segundos (el actual queda hasta entonces)')) }, T('↻ Atualizar do banco', '↻ Refresh from bank', '↻ Actualizar desde el banco')),
          el('span', { class: 'small muted' }, T('Idioma:', 'Language:', 'Lenguaje:')), langSel,
          el('span', { class: 'small muted' }, 'HTML:'), htmlIn,
          el('button', { class: 'btn ghost', title: T('Vale o corpo da página: texto, tabelas, fórmulas e imagens. Script, folha de estilo, formulário e quadro saem.', 'The page body is used: text, tables, formulas and images. Scripts, style sheets, forms and frames are removed.', 'Vale el cuerpo de la página: texto, tablas, fórmulas e imágenes. Se quitan scripts, hojas de estilo, formularios y marcos.'),
            onclick: async () => { if (!htmlIn.files[0]) { sMsg.className = 'small error-box'; sMsg.textContent = T('Escolha um .html', 'Choose a .html', 'Elige un .html'); return; } sendStmt({ html_b64: await fileToBase64(htmlIn.files[0]) }); } }, T('Enviar HTML', 'Send HTML', 'Enviar HTML')),
          el('span', { class: 'small muted' }, 'PDF:'), pdfIn,
          el('button', { class: 'btn ghost', onclick: async () => { if (!pdfIn.files[0]) { sMsg.className = 'small error-box'; sMsg.textContent = T('Escolha um .pdf', 'Choose a .pdf', 'Elige un .pdf'); return; } sendStmt({ pdf_b64: await fileToBase64(pdfIn.files[0]) }); } }, T('Enviar PDF', 'Send PDF', 'Enviar PDF')),
          // a API sempre aceitou remover o arquivo de um idioma (remove_html/remove_pdf), mas a tela não tinha o botão
          el('button', { class: 'btn ghost danger', title: T('Apaga o HTML e o PDF deste idioma no contest (o enunciado volta ao do banco na próxima abertura)', 'Deletes this language’s HTML and PDF in the contest (the statement goes back to the bank one at the next opening)', 'Borra el HTML y el PDF de este idioma en la competencia (el enunciado vuelve al del banco en la próxima apertura)'),
            onclick: () => { if (confirm(T('Remover o HTML e o PDF deste idioma (', 'Remove the HTML and PDF of this language (', '¿Quitar el HTML y el PDF de este idioma (') + langSel.value + ')?')) sendStmt({ remove_html: true, remove_pdf: true }); } },
            T('🗑 remover arquivos do idioma', '🗑 remove language files', '🗑 quitar archivos del idioma'))), sMsg));
    return el('div', { class: 'acc-item' }, head, body);
  }

  async function loadList() {
    list.innerHTML = ''; let r;
    try { r = await apiGet('/contest/admin/problems?contest=' + enc(CONTEST), G); PHASE = r.phase || 'running'; }
    catch { list.append(el('div', { class: 'error-box' }, T('Falha.', 'Failed.', 'Falló.'))); return; }
    const ps = r.problems || [];
    if (!ps.length) { list.append(el('div', { class: 'muted' }, T('Sem problemas.', 'No problems.', 'Sin problemas.'))); return; }
    const letters = ps.map((p) => p.letter);
    ps.forEach((p, i) => list.append(problemAccordion(p, i, ps, letters)));
  }

  // painel compartilhado de busca+sorteio: busca = públicos + PRIVADOS do dono do contest
  // (mesmo sujeito do gate de add — a busca lista exatamente o que pode entrar)
  const stmtLangs = makeStatementLangsPanel(CONTEST);   // lista de idiomas oferecidos + disponibilidade
  const bankApi = {
    meta: (q) => apiGet('/contest/admin/bank?contest=' + enc(CONTEST) + '&meta=1&' + new URLSearchParams(q || {}).toString(), G),
    draw: (p) => apiGet('/contest/admin/draw?contest=' + enc(CONTEST) + '&' + new URLSearchParams(p).toString(), G),
    search: (q) => apiGet('/contest/admin/bank?contest=' + enc(CONTEST) + '&limit=30&q=' + enc(q), G),
  };
  let bank = null;

  async function load() {
    if (!bank) {
      bank = makeBankPanel({
        api: bankApi,
        // sem `name`: o servidor dá o título no idioma da prova (cc_prob_title); os chips do Renomear trocam
        onAdd: (it) => act({ action: 'add', problem: { bank_id: it.id } }),
        searchLabel: T('Buscar problemas (públicos + os privados do dono do contest)', 'Search problems (public + the contest owner\'s private ones)', 'Buscar problemas (públicos + los privados del dueño de la competencia)'),
        searchPlaceholder: T('🔎 Buscar problemas (públicos + privados do dono) — título ou id…', '🔎 Search problems (public + owner\'s private) — title or id…', '🔎 Buscar problemas (públicos + privados del dueño) — título o id…'),
        noQueryFilter: (items) => items.filter((it) => it.private),
        privateLabel: T('incluir no sorteio os privados do dono do contest', 'include the contest owner\'s private problems in the draw', 'incluir en el sorteo los privados del dueño de la competencia'),
        emptyHint: T('o dono do contest não tem problemas privados — digite para buscar no banco público', 'the contest owner has no private problems — type to search the public bank', 'el dueño de la competencia no tiene problemas privados — escribe para buscar en el banco público'),
      });
      panel.append(list, stmtLangs.el, el('h3', { style: 'margin:1rem 0 .3rem' }, T('🏦 Adicionar do banco', '🏦 Add from bank', '🏦 Agregar del banco')), bank.el);
    }
    await Promise.all([loadList(), stmtLangs.load()]);
  }
  return { panel, load };
}
