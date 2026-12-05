// steps/admin.js — passo 4: conta admin do contest (obrigatória; sufixo .admin forçado no servidor).
import { el } from '/shared/ui.js';
import { T } from '/shared/i18n.js';

// adminFromCopy(draft, mine) -> {login, from} quando o admin do contest novo VEM DA CÓPIA das contas: contas próprias,
// "levar as contas" de um contest que tem esse .admin (o `admin_logins` do /mine) e senha vazia (o servidor grava a de
// lá: lib/contest-create.sh, caso [d]). Aí o passo 4 não tem o que fazer: a navegação o pula e ele só mostra o resumo
// (05/12/2026, relato do Daniel Saad). `adminOverride` = a pessoa pediu para trocar o admin ou a senha. null = o de sempre.
export function adminFromCopy(d, mine) {
  if (!d || d.userMode === 'shared' || !d.usersCopyFrom || d.adminOverride) return null;
  const a = d.admin || {};
  if ((a.password || '').trim()) return null;
  let login = (a.login || '').trim();
  if (!login) return null;
  if (!login.endsWith('.admin')) login += '.admin';
  const c = (mine || []).find((x) => x.id === d.usersCopyFrom);
  return c && (c.admin_logins || []).includes(login) ? { login, from: c.id } : null;
}

export function makeStepAdmin(ctx) {
  const a = ctx.draft.admin;
  const fc = adminFromCopy(ctx.draft, ctx.mine);
  if (fc) {
    return { el: el('div', { class: 'section' },
      el('h2', {}, T('4 · Admin do contest', '4 · Contest admin', '4 · Admin de la competencia')),
      el('div', { class: 'notice' },
        el('b', {}, '✓ '), el('code', {}, fc.login),
        T(` vem do contest "${fc.from}" com a mesma senha, junto com as outras contas. Nada a fazer aqui.`,
          ` comes from the contest "${fc.from}" with the same password, along with the other accounts. Nothing to do here.`,
          ` viene de la competencia "${fc.from}" con la misma contraseña, junto con las demás cuentas. Nada que hacer aquí.`)),
      el('div', { class: 'row', style: 'margin-top:.5rem' },
        el('button', { class: 'btn ghost', onclick: () => { ctx.draft.adminOverride = true; ctx.goto(ctx.stepIndex('admin')); } },
          T('usar outro admin ou outra senha', 'use another admin or another password', 'usar otro admin u otra contraseña')))) };
  }
  const aLogin = el('input', { value: a.login || '', placeholder: T('login do admin (terá sufixo .admin)', 'admin login (will get the .admin suffix)', 'usuario del admin (llevará el sufijo .admin)') });
  aLogin.addEventListener('input', () => { a.login = aLogin.value; });
  // vazio + "levar as contas" (passo 3) com este login lá = a senha que ele já tem (lib/contest-create.sh, caso [d])
  const aPass = el('input', { value: a.password || '', placeholder: T('(vazio: gerada — ou a de lá, se levar as contas)', '(empty: generated — or the one from there, if bringing accounts)', '(vacío: generada — o la de allí, si traes las cuentas)') });
  aPass.addEventListener('input', () => { a.password = aPass.value; });
  const aName = el('input', { value: a.fullname || '', placeholder: T('nome do admin', 'admin name', 'nombre del admin') });
  aName.addEventListener('input', () => { a.fullname = aName.value; });
  const aGen = el('button', { class: 'btn ghost', onclick: async () => { const pw = await ctx.genPasswords(1); if (pw[0]) { aPass.value = pw[0]; a.password = pw[0]; } } }, T('gerar', 'generate', 'generar'));
  const root = el('div', { class: 'section' },
    el('h2', {}, T('4 · Admin do contest ', '4 · Contest admin ', '4 · Admin de la competencia '), el('span', { class: 'small muted' }, T('(obrigatório)', '(required)', '(obligatorio)'))),
    el('p', { class: 'muted small' }, T('Conta exclusiva para administrar o contest (sempre criada, mesmo no modo compartilhado; conta .admin já existente é reutilizada sem trocar a senha).', 'Account dedicated to administering the contest (always created, even in shared mode; an existing .admin account is reused without changing its password).', 'Cuenta exclusiva para administrar la competencia (siempre se crea, incluso en modo compartido; una cuenta .admin ya existente se reutiliza sin cambiar la contraseña).')),
    el('div', { class: 'grid2' },
      el('div', { class: 'field' }, el('label', {}, T('Login', 'Login', 'Usuario')), aLogin),
      el('div', { class: 'field' }, el('label', {}, T('Nome', 'Name', 'Nombre')), aName)),
    el('div', { class: 'field' }, el('label', {}, T('Senha', 'Password', 'Contraseña')), el('div', { class: 'row' }, aPass, aGen)));
  return { el: root };
}
