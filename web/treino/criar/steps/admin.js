// steps/admin.js — passo 4: conta admin do contest (obrigatória; sufixo .admin forçado no servidor).
import { el } from '/shared/ui.js';
import { T } from '/shared/i18n.js';

export function makeStepAdmin(ctx) {
  const a = ctx.draft.admin;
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
