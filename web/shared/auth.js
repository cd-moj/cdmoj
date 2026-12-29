// shared/auth.js — login/status/logout sobre a API.
import { apiPost, apiGet, setToken, clearToken, getToken } from './api.js';
import { startStaffAlert } from './staff-alert.js';
import { T } from './i18n.js';

export { getToken };

export async function login(contest, username, password) {
  const j = await apiPost('/auth/login?contest=' + encodeURIComponent(contest),
                          { username, password }, { contest });
  if (j.token) setToken(contest, j.token);
  return j;
}

// passwordErrorText(e) — a frase (pt/en/es) dos erros de SENHA da API: login, troca da própria senha. '' = não é um
// deles (quem chama mostra a mensagem do servidor). Regras: server/api/v1/lib/pwhash.sh.
export function passwordErrorText(e) {
  const d = (e && e.data) || {};
  const min = Math.max(1, Math.ceil((Number(d.retry_after) || 0) / 60));
  switch (e && e.code) {
    case 'bad_creds': return T('Usuário ou senha incorretos', 'Wrong user or password', 'Usuario o contraseña incorrectos');
    case 'too_many_attempts': return T(`Muitas tentativas com senha errada para este login. Tente de novo em ${min} min.`,
      `Too many attempts with a wrong password for this login. Try again in ${min} min.`,
      `Demasiados intentos con contraseña incorrecta para este usuario. Intenta de nuevo en ${min} min.`);
    case 'auth_unavailable': return T('Não foi possível conferir a senha agora. Tente de novo em instantes.',
      'The password could not be checked right now. Try again in a moment.', 'No fue posible verificar la contraseña ahora. Intenta de nuevo en un momento.');
    case 'password_change_required': return T('Sua senha do Treino Livre precisa ser trocada antes: entre no Treino Livre e troque em Perfil.',
      'Your Free Training password must be changed first: log in to Free Training and change it in Profile.',
      'Primero debes cambiar tu contraseña del Entrenamiento libre: entra al Entrenamiento libre y cámbiala en Perfil.');
    case 'bad_old': return T('Senha atual incorreta', 'Current password is wrong', 'La contraseña actual es incorrecta');
    case 'pass_short': return T(`Senha muito curta: use pelo menos ${d.min || 8} caracteres.`, `Password too short: use at least ${d.min || 8} characters.`,
      `Contraseña demasiado corta: usa al menos ${d.min || 8} caracteres.`);
    case 'pass_weak': return T('Senha fácil de adivinhar: não use o seu login, só números, repetições nem palavras óbvias.',
      'Password too easy to guess: do not use your login, only digits, repetitions or obvious words.',
      'Contraseña fácil de adivinar: no uses tu usuario, solo números, repeticiones ni palabras obvias.');
    case 'pass_same': return T('A senha nova é igual à atual.', 'The new password is the same as the current one.', 'La contraseña nueva es igual a la actual.');
    case 'pass_reserved': return T('A senha não pode começar com “!” nem com “$scrypt$”.', 'The password cannot start with “!” or “$scrypt$”.', 'La contraseña no puede comenzar con “!” ni con “$scrypt$”.');
    case 'pass_colon': return T('A senha não pode conter “:”.', 'The password cannot contain “:”.', 'La contraseña no puede contener “:”.');
    default: return '';
  }
}

// status(contest, {alerts}) — `alerts:false` p/ página PROJETADA ou embutida (revelação, telão do
// Animeitor, janela de editor), onde o banner da organização não pode aparecer.
export async function status(contest, opts = {}) {
  if (!getToken(contest)) return { logged_in: false };
  try {
    const st = await apiGet('/auth/status?contest=' + encodeURIComponent(contest),
                            { contest, auth: true });
    // chokepoint de auth: liga o alerta global da organização (juiz/chefe/admin/.mon: clarification sem
    // resposta, voto pendente, conflito) em QUALQUER página que consulta o status (best-effort, idempotente).
    try { startStaffAlert(contest, st, opts); } catch { /* alerta é opcional */ }
    // troca de senha obrigatória (.admin do treino): a API recusa todo o resto, então a pessoa vai direto para onde se troca
    if (st.must_change_password && contest === 'treino' && !location.pathname.startsWith('/treino/perfil')) {
      location.replace('/treino/perfil/');
    }
    return st;
  } catch (e) {
    // TIME FORA DO ENDEREÇO DO CONTEST (403 host_required, lib/team-host.sh): o token daqui não serve mais — some, e
    // a tela de login mostra o endereço certo (error.url)
    if (e && e.code === 'host_required') {
      clearToken(contest);
      return { logged_in: false, host_required: true, url: (e.data && e.data.url) || '' };
    }
    return { logged_in: false };
  }
}

export async function logout(contest) {
  try { await apiPost('/auth/logout', {}, { contest, auth: true }); } catch {}
  clearToken(contest);
}

// utilitário: lê arquivo -> base64 (sem o prefixo data:)
export function fileToBase64(file) {
  return new Promise((resolve, reject) => {
    const fr = new FileReader();
    fr.onload = () => resolve(String(fr.result).split(',')[1] || '');
    fr.onerror = reject;
    fr.readAsDataURL(file);
  });
}
export function textToBase64(text) {
  return btoa(unescape(encodeURIComponent(text)));
}
