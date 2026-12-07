// treino/recuperar/recuperar.js — "Esqueceu o login ou a senha?" do treino (07/12/2026). A página é ESTÁTICA (não
// consulta conta nenhuma); aqui só: o login do topo (como as outras páginas do treino), o botão Copiar do /trocarsenha
// e o endereço do site na conversa de exemplo (o bot manda o MOJ_WEB, que é a origem desta página em produção).
import { renderAuthArea } from '/shared/ui.js';
import { T } from '/shared/i18n.js';

const $ = (id) => document.getElementById(id);

const auth = $('authArea');
if (auth) renderAuthArea(auth, 'treino', () => { location.href = '/treino/'; });

document.querySelectorAll('.rc-chat .site').forEach((e) => { e.textContent = location.origin; });

const btn = $('copyCmd');
const cmd = $('cmd');
if (btn && cmd) btn.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(cmd.textContent.trim());
  } catch {
    // sem área de transferência (http, navegador antigo): deixa o comando SELECIONADO p/ copiar à mão
    const r = document.createRange(); r.selectNodeContents(cmd);
    const s = getSelection(); s.removeAllRanges(); s.addRange(r);
    return;
  }
  btn.textContent = T('Copiado ✓', 'Copied ✓', 'Copiado ✓'); btn.classList.add('ok');
  setTimeout(() => { btn.textContent = T('Copiar', 'Copy', 'Copiar'); btn.classList.remove('ok'); }, 1800);
});
