// contest/backup/backup.js — página de BACKUP de arquivos do usuário (não-privilegiado).
// Guardar versões de solução, listar, baixar e remover. Só o próprio usuário (e a organização) vê os seus.
// OBSERVAÇÃO (16/12/2026): cada envio pode levar uma linha, como a mensagem de um commit; na lista
// ela é o título da linha e o arquivo/tamanho/data vão embaixo (sem observação = o nome, como antes).
// Texto do usuário entra SEMPRE como texto (el() cria text node) — nunca innerHTML.
import { apiGet, apiPost, getToken } from '/shared/api.js';
import { el } from '/shared/ui.js';
import { fileToBase64 } from '/shared/auth.js';
import { initContestShell } from '/shared/contest-shell.js';
import { T, uiLocale } from '/shared/i18n.js';

const qs = new URLSearchParams(location.search);
const CONTEST = (window.__MOJ_CONTEST || qs.get('c') || '');
const app = document.getElementById('app');
const G = { contest: CONTEST, auth: true };
const fmtDate = (e) => new Date((+e || 0) * 1000).toLocaleString(uiLocale());
const NOTE_MAX = 120;                                   // o servidor corta no mesmo teto (code points)
const nchars = (s) => [...(s || '')].length;

async function downloadAuthed(path, filename) {
  const r = await fetch('/api/v1' + path, { headers: { 'Authorization': 'Bearer ' + (getToken(CONTEST) || '') } });
  if (!r.ok) { alert(T('Falha no download (HTTP ', 'Download failed (HTTP ', 'Error de descarga (HTTP ') + r.status + ')'); return; }
  const blob = await r.blob(); const url = URL.createObjectURL(blob);
  const a = el('a', { href: url, download: filename }); document.body.append(a); a.click();
  setTimeout(() => { a.remove(); URL.revokeObjectURL(url); }, 0);
}

const listBox = el('div', {});
async function loadList() {
  let r;
  try { r = await apiGet('/contest/backup?contest=' + encodeURIComponent(CONTEST), G); }
  catch (e) { listBox.innerHTML = ''; listBox.append(el('div', { class: 'error-box' }, T('Falha ao listar: ', 'Failed to list: ', 'No se pudo listar: ') + (e.message || T('erro', 'error', 'error')))); return; }
  const items = r.backups || [];
  listBox.innerHTML = '';
  if (!items.length) { listBox.append(el('p', { class: 'muted' }, T('Nenhum arquivo guardado ainda.', 'No files stored yet.', 'Todavía no hay archivos guardados.'))); return; }
  listBox.append(el('div', { class: 'small muted', style: 'margin:.2rem 0' }, items.length + T(' arquivo(s).', ' file(s).', ' archivo(s).')));
  items.forEach((b) => {
    const kb = b.size ? Math.max(1, Math.round(b.size / 1024)) + ' KB' : '';
    const note = typeof b.note === 'string' ? b.note : '';
    const when = (kb ? kb + ' · ' : '') + fmtDate(b.time);
    const main = note
      ? el('div', { class: 'bk-main' }, el('div', { class: 'bk-lead' }, note),
          el('div', { class: 'bk-meta' }, el('span', { class: 'bk-file' }, b.name), ' · ' + when))
      : el('div', { class: 'bk-main' }, el('div', { class: 'bk-lead bk-name' }, b.name),
          el('div', { class: 'bk-meta' }, when));
    listBox.append(el('div', { class: 'bk-row' },
      main,
      el('span', { class: 'bk-acts' },
        el('a', { href: '#', onclick: (e) => { e.preventDefault(); downloadAuthed('/contest/backup-file?contest=' + encodeURIComponent(CONTEST) + '&id=' + encodeURIComponent(b.id), b.name); } }, T('⬇ baixar', '⬇ download', '⬇ descargar')),
        ' · ',
        el('a', { href: '#', class: 'small', 'aria-label': T('Remover ', 'Remove ', 'Eliminar ') + b.name, onclick: async (e) => { e.preventDefault(); if (!confirm(T('Remover "', 'Remove "', 'Eliminar "') + b.name + '"?')) return; try { await apiPost('/contest/backup?contest=' + encodeURIComponent(CONTEST), { action: 'delete', id: b.id }, G); loadList(); } catch (ex) { alert(ex.message || T('falha', 'failed', 'fallido')); } } }, '✕'))));
  });
}

function render() {
  app.innerHTML = '';
  const fileInput = el('input', { type: 'file' });
  const noteInput = el('input', { type: 'text', id: 'bkNote', class: 'bk-note', autocomplete: 'off', spellcheck: 'true',
    placeholder: T('Ex.: troquei a força bruta por BIT; passou nos exemplos', 'E.g.: swapped brute force for a BIT; passes the samples', 'Ej.: cambié la fuerza bruta por un BIT; pasa los ejemplos') });
  const counter = el('span', { class: 'bk-count' }, '0/' + NOTE_MAX);
  const syncCount = () => {
    if (nchars(noteInput.value) > NOTE_MAX) noteInput.value = [...noteInput.value].slice(0, NOTE_MAX).join('');
    const n = nchars(noteInput.value);
    counter.textContent = n + '/' + NOTE_MAX;
    counter.classList.toggle('near', n >= NOTE_MAX - 10);
  };
  noteInput.addEventListener('input', syncCount);
  const msg = el('span', { class: 'submit-steps' });
  const btn = el('button', { class: 'btn', type: 'button' }, T('Guardar arquivo', 'Store file', 'Guardar archivo'));
  btn.addEventListener('click', async () => {
    const f = fileInput.files && fileInput.files[0];
    if (!f) { msg.innerHTML = '<span class="error-box small">' + T('Escolha um arquivo.', 'Choose a file.', 'Elige un archivo.') + '</span>'; return; }
    btn.disabled = true; msg.textContent = T('Enviando…', 'Sending…', 'Enviando…');
    try {
      const note = noteInput.value.trim();
      await apiPost('/contest/backup?contest=' + encodeURIComponent(CONTEST), { filename: f.name, file_b64: await fileToBase64(f), ...(note ? { note } : {}) }, G);
      msg.textContent = T('✓ guardado', '✓ stored', '✓ guardado'); fileInput.value = ''; noteInput.value = ''; syncCount(); loadList();
    } catch (ex) { msg.innerHTML = '<span class="error-box small">' + (ex.message || T('falha', 'failed', 'fallido')) + '</span>'; }
    finally { btn.disabled = false; }
  });
  // Enter no campo da observação guarda (o input não está num <form>)
  noteInput.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); btn.click(); } });
  app.append(
    el('div', { class: 'section' },
      el('h2', {}, T('Enviar arquivo', 'Upload file', 'Subir archivo')),
      el('div', { class: 'bk-form' },
        el('div', { class: 'bk-up' }, fileInput),
        el('div', { class: 'bk-field' },
          el('label', { for: 'bkNote' }, T('Observação', 'Note', 'Observación'), ' ',
            el('span', { class: 'muted' }, T('(opcional)', '(optional)', '(opcional)'))),
          noteInput,
          el('div', { class: 'bk-hint' },
            el('span', {}, T('Uma linha, como a mensagem de um commit. Aparece na sua lista e para a organização.',
              'One line, like a commit message. Shown in your list and to the organizers.',
              'Una línea, como el mensaje de un commit. Aparece en tu lista y para la organización.')),
            counter)),
        el('div', { class: 'bk-up' }, btn, msg),
        el('p', { class: 'small muted', style: 'margin:0' }, T('Limite de 10 MB por arquivo.', '10 MB limit per file.', 'Límite de 10 MB por archivo.')))),
    el('div', { class: 'section' }, el('h2', {}, T('Meus arquivos', 'My files', 'Mis archivos')), listBox));
  loadList();
}

async function boot() {
  if (!CONTEST) { app.innerHTML = '<div class="error-box">' + T('Contest não informado.', 'Contest not specified.', 'Competencia no especificada.') + '</div>'; return; }
  const { st } = await initContestShell(CONTEST);
  if (!st || !st.logged_in) {
    app.innerHTML = '';
    app.append(el('div', { class: 'section' }, el('h2', {}, T('🔒 Entre no contest', '🔒 Enter the contest', '🔒 Entra a la competencia')),
      el('a', { class: 'btn', href: '/contest/?c=' + encodeURIComponent(CONTEST) }, T('Ir para o contest', 'Go to the contest', 'Ir a la competencia'))));
    return;
  }
  // sonda: se o admin desabilitou o backup, a API rejeita -> mostra aviso (sem formulário)
  try { await apiGet('/contest/backup?contest=' + encodeURIComponent(CONTEST), G); }
  catch (e) {
    if (e && e.code === 'backup_disabled') {
      app.innerHTML = '';
      app.append(el('div', { class: 'section' }, el('h2', {}, T('💾 Backup desabilitado', '💾 Backup disabled', '💾 Backup desactivado')),
        el('p', { class: 'muted' }, T('O administrador do contest desabilitou o backup de arquivos.', 'The contest administrator disabled file backup.', 'El administrador de la competencia desactivó el backup de archivos.'))));
      return;
    }
  }
  render();
}
boot();
