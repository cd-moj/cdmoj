// shared/ui.js — helpers de DOM, formatação e área de autenticação (compartilhados).
import { t, T, uiLocale } from './i18n.js';
import { status, login, logout, getToken, passwordErrorText } from './auth.js';
import { apiGet } from './api.js';

// `el` mora em shared/dom.js (sem dependência de rede, p/ ser reaproveitado no relatório
// offline) e é RE-EXPORTADO aqui: `import { el } from '/shared/ui.js'` segue valendo.
export { el } from './dom.js';
import { el } from './dom.js';

// classe de cor pelo veredicto (regras do design log)
export function verdictClass(v) {
  const s = (v || '').toLowerCase();
  if (s.startsWith('accepted')) return 'v-ok';
  if (s.startsWith('wrong') || s.includes('runtime')) return 'v-err';
  if (s.startsWith('time limit') || s.startsWith('memory')) return 'v-warn';
  if (s.startsWith('compilation') || s.startsWith('language')) return 'v-err';
  if (isPending(v)) return 'v-pending';
  return '';
}
export function isPending(v) {
  const s = (v || '').toLowerCase();
  return s.includes('not answered') || s.includes('queue') || s.includes('running');
}
// veredicto SEM o sufixo de score (",100p" / " (...)" / ". Pontos...") -> rótulo limpo p/ exibir.
// `classe¦texto` (veredicto manual com texto p/ o time, lib/verdict.sh) -> o texto.
export function verdictShort(v) {
  const s = v || '';
  if (s.includes('¦')) return s.slice(s.indexOf('¦') + 1).trim();
  return s.replace(/,.*$/, '').replace(/\s*\(.*$/, '').trim();
}
// classe canônica de `classe¦texto` (o que pontua); string sem marcador volta inteira
export const verdictClassOf = (v) => String(v || '').split('¦')[0];
// score embutido no veredicto (o "<N>p") -> número, ou null se não houver. Fallback p/ o resumo.
export function verdictScore(v) {
  const m = /(-?\d+)p(?:\b|\.|$)/.exec(v || '');
  return m ? parseInt(m[1], 10) : null;
}
// detalhe por grupo (subtarefas), EXPLÍCITO sobre quem pontuou (modo obi):
// "✓ Grupo 1 (30/30) · ✗ Grupo 2 (0/20) · Grupo 3: não executado".
// earned>0 = pontuou (✓) · earned==0 = rodou e não pontuou (✗) · earned null = não executado.
// max null (results legados) = mostra só o ganho.
export function groupsText(groups) {
  if (!Array.isArray(groups) || !groups.length) return '';
  return groups.map((g, i) => {
    const n = `${T('Grupo', 'Group', 'Grupo')} ${i + 1}`;
    if (g.earned == null) return `${n}: ${T('não executado', 'not run', 'no ejecutado')}`;
    const val = g.max != null ? `${g.earned}/${g.max}` : String(g.earned);
    return `${g.earned > 0 ? '✓' : '✗'} ${n} (${val})`;
  }).join(' · ');
}
// "resumo" amigável do julgamento (do /submission/summary): heurístico, pontos+grupos ou
// testes — renderiza o que a API der (a redação por modo é do servidor). '' se sem dados.
export function resumoText(s) {
  if (!s) return '';
  if (s.heur_score != null) return `Score ${s.heur_score}` + (s.heur_adjusted != null ? ` · ${T('ajustado', 'adjusted', 'ajustado')} ${s.heur_adjusted}` : '');
  if (s.score_kind === 'points' || (Array.isArray(s.groups) && s.groups.length)) {
    const pts = s.score != null ? `${s.score}${s.score_max != null ? '/' + s.score_max : ''} ${T('pontos', 'points', 'puntos')}` : '';
    const g = groupsText(s.groups);
    return pts && g ? `${pts} · ${g}` : (pts || g);
  }
  if (s.total != null && s.total > 0) return `${T('Passou em', 'Passed', 'Aprobado')} ${s.correct != null ? s.correct : 0}/${s.total} ${T('testes', 'tests', 'pruebas')}` + (s.score != null ? ` (${s.score}%)` : '');
  if (s.score != null) return `${s.score}%`;
  return '';
}
export function fmtDate(epoch) {
  const d = new Date(Number(epoch) * 1000);
  return isNaN(d.getTime()) ? '-' : d.toLocaleString(uiLocale());
}

// Cronômetro de prova ("Termina em", "Começa em", login): segundos -> "MM:SS", "HH:MM:SS" ou, de
// 24 h para cima, "Nd HH:MM:SS". Antes as horas acumulavam ("1447:04:14" num contest de 2 meses).
// Só dias: mês e ano não têm tamanho fixo, e o cronômetro tem de ser exato.
export function fmtCountdown(sec) {
  sec = Math.max(0, Math.floor(Number(sec) || 0));
  const d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600),
        m = Math.floor((sec % 3600) / 60), s = sec % 60;
  const p = (x) => String(x).padStart(2, '0');
  if (d > 0) return `${d}d ${p(h)}:${p(m)}:${p(s)}`;
  return h > 0 ? `${p(h)}:${p(m)}:${p(s)}` : `${p(m)}:${p(s)}`;
}

// --- avatar do treino: foto de perfil ou círculo de iniciais (cor estável) ---
export function colorFromName(s) {
  s = String(s || ''); let h = 0;
  for (let i = 0; i < s.length; i++) h = (h * 31 + s.charCodeAt(i)) >>> 0;
  return `hsl(${h % 360} 55% 42%)`;
}
export function initialsOf(name, login) {
  const src = String(name || login || '?').replace(/\[[^\]]*\]/g, '').trim() || String(login || '?');
  const parts = src.split(/\s+/).filter(Boolean);
  return ((parts[0] || '?')[0] + (parts.length > 1 ? parts[parts.length - 1][0] : '')).toUpperCase();
}
// <span> com a foto (com fallback automático p/ iniciais; sem chamada extra de API)
// hasPhoto: se false, evita a requisição de imagem (renderiza iniciais direto);
// se omitido, tenta a foto e cai para iniciais no erro (404).
// `src` = de onde vem a foto (o `photo_url` do /auth/status). Ausente = a foto do perfil do TREINO. Página de contest
// SEMPRE passa o src: lá a conta é o time, e a rota do treino é recusada no subdomínio (17/10/2026).
export function avatarEl(login, name, size = 26, hasPhoto, src) {
  const span = el('span', { class: 'avatar-mini', style: `width:${size}px;height:${size}px;font-size:${Math.round(size * 0.42)}px` });
  const showInitials = () => {
    span.innerHTML = ''; span.classList.add('ini');
    span.style.background = colorFromName(login || name);
    span.textContent = initialsOf(name, login);
  };
  if (!login || hasPhoto === false) { showInitials(); return span; }
  // `loading` ANTES do `src` (o el() aplica na ordem): com o src primeiro o navegador já começa a baixar.
  // Preguiçoso porque lista GRANDE de avatares derrubava o treino: a aba Sessões do /treino/admin/ pedia a
  // foto de 1.201 contas num minuto e o anteparo do nginx (treino ≤ 16) devolveu 429 a 1.040 (25/09/2026).
  const img = el('img', { alt: '', loading: 'lazy', decoding: 'async', src: src || ('/api/v1/treino/profile/photo?user=' + encodeURIComponent(login)) });
  img.addEventListener('error', showInitials);
  span.append(img);
  return span;
}

// dropdown mínimo: liga um <button> gatilho a um painel — abre/fecha no clique, fecha em
// clique-fora e Esc. Não há componente de menu no projeto; este é o primeiro (reusável).
// Registra os listeners de documento só enquanto aberto (não empilha em re-render).
export function attachDropdown(trigger, panel, wrap, opts = {}) {
  const onDoc = (e) => { if (!wrap.contains(e.target)) close(); };
  const onKey = (e) => { if (e.key === 'Escape') { close(); trigger.focus(); } };
  function close() {
    if (!panel.classList.contains('open')) return;
    panel.classList.remove('open');
    trigger.setAttribute('aria-expanded', 'false');
    if (opts.fixedPos) { panel.style.position = ''; panel.style.top = ''; panel.style.right = ''; panel.style.left = ''; }
    document.removeEventListener('click', onDoc);
    document.removeEventListener('keydown', onKey);
  }
  function open() {
    panel.classList.add('open');
    // fixedPos: posiciona por JS relativo ao TRIGGER, em position:fixed — escapa o clip da
    // tira rolável do topbar mobile (overflow-x:auto clipa o outro eixo) e o overflow-x:clip
    // do body quando o chip está à esquerda. O topbar é sticky, então a âncora não se move.
    if (opts.fixedPos) {
      const r = trigger.getBoundingClientRect();
      panel.style.position = 'fixed';
      panel.style.top = (r.bottom + 6) + 'px';
      panel.style.right = Math.max(8, window.innerWidth - r.right) + 'px';
      panel.style.left = 'auto';
      requestAnimationFrame(() => {         // clamp: não deixar sair pela esquerda
        const pr = panel.getBoundingClientRect();
        if (pr.left < 8) { panel.style.right = 'auto'; panel.style.left = '8px'; }
      });
    }
    trigger.setAttribute('aria-expanded', 'true');
    document.addEventListener('click', onDoc);
    document.addEventListener('keydown', onKey);
  }
  trigger.addEventListener('click', (e) => { e.stopPropagation(); panel.classList.contains('open') ? close() : open(); });
  return { open, close };
}

// área de autenticação no topbar: menu do usuário (avatar ▾) com perfil/admin/gestão/criar/sair,
// ou o login inline. onChange() é chamado após login/logout p/ a página recarregar seu estado — e ele TEM de
// redesenhar o topo também (chamar o renderAuthArea de novo com o mesmo onChange, ou location.reload()): este módulo
// não se redesenha sozinho, e sem isso o formulário ficava na tela depois de um login certo (07/12/2026: home, problema,
// estatísticas do problema, perfil e inscrição).
export async function renderAuthArea(mount, contest, onChange) {
  mount.innerHTML = '';
  const st = await status(contest);
  const doLogout = async () => { await logout(contest); onChange && onChange(); };
  if (st.logged_in) {
    // fora do site principal (contexto de contest genérico): só nome + sair, sem menu
    if (contest !== 'treino') {
      mount.append(el('span', { class: 'small' }, st.name || st.login),
        el('button', { class: 'btn ghost', onclick: doLogout }, t('logout')));
      return st;
    }
    // UMA chamada de permissão decide Gestão de Problemas E Criar contest
    let canCreate = false;
    try { const perm = await apiGet('/treino/contest-create/permission', { contest: 'treino', auth: true }); canCreate = !!(perm && perm.can_create); }
    catch { /* sem permissão de criação */ }

    const wrap = el('span', { class: 'user-menu' });
    const trigger = el('button', { class: 'user-menu-btn', 'aria-haspopup': 'true', 'aria-expanded': 'false', title: st.login || '' },
      avatarEl(st.login, st.name, 26, st.has_photo), el('span', { class: 'un' }, st.name || st.login), el('span', { class: 'caret' }, '▾'));
    const panel = el('div', { class: 'menu-panel', role: 'menu' });
    wrap.append(trigger, panel);
    const dd = attachDropdown(trigger, panel, wrap, { fixedPos: true });
    const item = (href, label) => el('a', { class: 'menu-item', role: 'menuitem', href }, label);
    if (st.login) panel.append(item('/treino/stat/?user=' + encodeURIComponent(st.login), '📊 ' + T('Minhas estatísticas', 'My statistics', 'Mis estadísticas')));
    if (canCreate) panel.append(item('/problemas/', '🗂 ' + T('Gestão de Problemas', 'Problem Management', 'Gestión de Problemas')));
    panel.append(item('/treino/perfil/', '⚙ ' + T('Perfil', 'Profile', 'Perfil')));
    if (st.is_admin) panel.append(item('/treino/admin/', '🛡 ' + T('Admin', 'Admin', 'Admin')));
    if (canCreate) panel.append(item('/treino/criar/', '➕ ' + T('Criar contest', 'Create contest', 'Crear competencia')));
    panel.append(el('div', { class: 'menu-sep' }));
    panel.append(el('button', { class: 'menu-item', role: 'menuitem', onclick: () => { dd.close(); doLogout(); } }, t('logout')));
    mount.append(wrap);
    return st;
  }
  const u = el('input', { placeholder: t('user'), autocomplete: 'username' });
  const p = el('input', { type: 'password', placeholder: t('password'), autocomplete: 'current-password' });
  const msg = el('span', { class: 'small' });
  let forgot = null;   // treino: o link "Esqueceu?" embaixo do "Criar conta" (abaixo)
  const go = async () => {
    msg.textContent = ''; msg.className = 'small';
    if (forgot) forgot.hidden = false;
    try { await login(contest, u.value.trim(), p.value); onChange && onChange(); }
    catch (e) {
      // a frase da interface (pt/en/es); erro que não é de senha mostra a mensagem do servidor
      msg.textContent = ' ' + (passwordErrorText(e) || e.message || t('wrong_login'));
      msg.className = 'small error-box';
      // treino + usuário OU senha errados (o bad_creds não diz qual): o caminho de quem esqueceu vai DENTRO da
      // mensagem e o link avulso some enquanto ela está na tela. Outra falha (429, conta expirada, rede) não ganha o
      // convite — a senha pode estar certa, e o /trocarsenha a trocaria à toa.
      if (contest === 'treino' && e.code === 'bad_creds') {
        msg.append(' ', el('a', { href: '/treino/recuperar/', class: 'auth-forgot-err' },
          T('Esqueceu o login ou a senha?', 'Forgot your login or password?', '¿Olvidaste tu usuario o contraseña?')));
        if (forgot) forgot.hidden = true;
      }
    }
  };
  p.addEventListener('keydown', (e) => { if (e.key === 'Enter') go(); });
  const kids = [u, p, el('button', { class: 'btn', onclick: go }, t('login')), msg];
  // cadastro self-service existe só no treino (backend em handlers/treino/signup/*)
  // e "esqueci a senha" (a página estática /treino/recuperar/, que manda ao /trocarsenha do mojinho) também: no
  // contest a conta é da organização. Os dois links empilhados numa coluna estreita: no celular o topo não ganha linha.
  if (contest === 'treino') {
    forgot = el('a', {
      class: 'small', href: '/treino/recuperar/',
      title: T('Esqueci o login ou a senha', 'Forgot my login or password', 'Olvidé mi usuario o contraseña'),
    }, T('Esqueceu?', 'Forgot?', '¿Olvidaste?'));   // curto: no celular a coluna tem a largura do "Criar conta"
    kids.push(el('span', { class: 'auth-links' }, el('a', {
      class: 'small', href: '/treino/cadastro/',
      title: T('Criar uma conta no Treino Livre', 'Create a Free Training account', 'Crear una cuenta en el Entrenamiento libre'), style: 'font-weight:700',
    }, t('create_account')), forgot));
  }
  mount.append(...kids);
  return st;
}
