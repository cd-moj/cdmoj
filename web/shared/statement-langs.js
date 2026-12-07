// shared/statement-langs.js — IDIOMA DO ENUNCIADO (pt/en/es), o eixo dos DOCUMENTOS — não o da
// interface (i18n.js, também pt|en|es, mas é outra escolha). O pacote pode trazer docs/enunciado.<lang>.md; o treino serve
// `statement_langs` + `statements{<lang>:{title,html_b64}}`; o contest oferece a lista
// `STATEMENT_LANGS` e o corpo sai de /contest/statement?lang=. Aqui mora o que as três telas
// (treino, contest, editor) repetem: a allowlist, os rótulos, a escolha lembrada e os chips.
import { el } from '/shared/dom.js';
import { T, getLang } from '/shared/i18n.js';

export const STMT_LANGS = ['pt', 'en', 'es'];
export const STMT_SHORT = { pt: 'PT', en: 'EN', es: 'ES' };
export const stmtName = (l) => ({ pt: T('Português', 'Portuguese', 'Portugués'), en: T('Inglês', 'English', 'Inglés'), es: T('Espanhol', 'Spanish', 'Español') }[l] || l);
export const stmtHtmlLang = (l) => (l === 'en' ? 'en' : l === 'es' ? 'es' : 'pt-br');
const KEY = 'moj_stmt_lang';

export function rememberStmtLang(l) { try { localStorage.setItem(KEY, l); } catch { /* storage indisponível */ } }
function remembered() { try { return localStorage.getItem(KEY) || ''; } catch { return ''; } }

// pickStmtLang(disponíveis, default) — a ordem: ?lang= da URL › escolha lembrada › default do
// servidor (LOCALE do contest) › idioma da interface › o 1º disponível. Só devolve idioma da lista.
export function pickStmtLang(avail, def) {
  const list = (avail && avail.length) ? avail : ['pt'];
  const ok = (l) => l && list.includes(l);
  let q = ''; try { q = new URLSearchParams(location.search).get('lang') || ''; } catch { /* */ }
  for (const c of [q, remembered(), def, getLang()]) if (ok(c)) return c;
  return list[0];
}

// makeStmtLangChips(disponíveis, atual, onPick) -> <div class="stmt-chips"> (vazio se só 1 idioma)
export function makeStmtLangChips(avail, cur, onPick) {
  const box = el('div', { class: 'stmt-chips', role: 'group', 'aria-label': T('Idioma do enunciado', 'Statement language', 'Idioma del enunciado') });
  const list = (avail && avail.length) ? avail : ['pt'];
  if (list.length < 2) return box;
  list.forEach((l) => {
    const b = el('button', { type: 'button', class: 'stmt-chip' + (l === cur ? ' active' : ''), title: stmtName(l), lang: stmtHtmlLang(l) }, STMT_SHORT[l] || l.toUpperCase());
    b.dataset.lang = l;
    // O ativo é lido do DOM na hora do clique — `cur` é só o estado INICIAL. Comparar com o
    // parâmetro congelava o idioma de partida: depois de PT→ES o chip PT "já estava ativo" e o
    // clique morria (relato do Ribas, 15/09).
    b.addEventListener('click', () => { if (b.classList.contains('active')) return; onPick(l); });
    box.append(b);
  });
  return box;
}
export function setChipsActive(box, cur) {
  if (!box) return;
  [...box.querySelectorAll('.stmt-chip')].forEach((b) => b.classList.toggle('active', b.dataset.lang === cur));
}

// ---- TREINO: o enunciado de UM idioma por vez (07/12/2026) ----
// O /treino/problem?lang=<l> responde `statement:{lang,title,html_b64}` de um idioma só (o pedido, ou o PT quando o
// problema não o tem) e a troca busca `&part=statement` — antes a página baixava TODOS os idiomas para mostrar um
// (o tcp-2026#l-tcp: 3,8 MB comprimidos, 1,0 MB num idioma). Servidor ANTIGO (os minutos entre o git pull e a imagem
// nova, ou um rollback) ignora o parâmetro e devolve todos (`statement_html_b64` + `statements{}`): os dois funcionam.
// Fonte única da página do problema e da participação virtual.
//
// stmtWanted() = o idioma a PEDIR antes de saber quais o problema tem (mesma ordem do pickStmtLang).
export const stmtWanted = () => pickStmtLang(STMT_LANGS, 'pt');
const stmtOk = (s) => !!s && typeof s.html_b64 === 'string' && typeof s.lang === 'string';
function stmtFromFull(p, l) {   // a resposta completa (servidor antigo): o idioma l, ou o PT
  const tr = (l !== 'pt' && p && p.statements && p.statements[l]) || null;
  if (tr && tr.html_b64) return { lang: l, title: tr.title || p.title || '', html_b64: tr.html_b64 };
  return { lang: 'pt', title: (p && p.title) || '', html_b64: (p && p.statement_html_b64) || '' };
}
// treinoStatements(p, fetchLang) -> {langs, first, best(), get(l)}. p = a resposta do /treino/problem; fetchLang(l) =
// Promise da resposta do `part=statement`. get(l) guarda cada idioma: voltar a ele não usa a rede. best() = o idioma
// da escolha (pickStmtLang com os idiomas DO problema) — quase sempre o `first`; difere só quando o `?lang=` da URL
// não existe no problema e o lembrado existe (aí busca o lembrado); se a busca falhar, fica o `first`.
export function treinoStatements(p, fetchLang) {
  const langs = Array.isArray(p.statement_langs) && p.statement_langs.length ? p.statement_langs : ['pt'];
  const full = !stmtOk(p.statement);
  const cache = new Map();
  const first = full ? stmtFromFull(p, pickStmtLang(langs, 'pt')) : p.statement;
  cache.set(first.lang, first);
  async function get(l) {
    if (cache.has(l)) return cache.get(l);
    let s;
    if (full) s = stmtFromFull(p, l);
    else { const r = await fetchLang(l); s = stmtOk(r && r.statement) ? r.statement : stmtFromFull(r, l); }
    cache.set(l, s); if (!cache.has(s.lang)) cache.set(s.lang, s);
    return s;
  }
  async function best() { try { return await get(pickStmtLang(langs, 'pt')); } catch { return first; } }
  return { langs, first, best, get };
}
// treinoStmtChips(st, cur, render) -> o <div> dos chips (vazio com um idioma só). A troca é assíncrona: o chip acende
// no clique; o clique mais NOVO vence (a resposta velha que chega depois é descartada); falhou = o texto atual fica,
// o chip volta e aparece um aviso. A escolha só é lembrada quando o idioma chega.
export function treinoStmtChips(st, cur, render) {
  let seq = 0, shown = cur;
  const msg = el('span', { class: 'small stmt-err', role: 'status' });
  msg.hidden = true;
  const chips = makeStmtLangChips(st.langs, cur, async (l) => {
    const my = ++seq;
    setChipsActive(chips, l); msg.hidden = true;
    let s;
    try { s = await st.get(l); }
    catch {
      if (my !== seq) return;
      setChipsActive(chips, shown);
      msg.textContent = T('Não foi possível carregar o enunciado neste idioma. Tente de novo.',
        'Could not load the statement in this language. Try again.',
        'No se pudo cargar el enunciado en este idioma. Inténtalo de nuevo.');
      msg.hidden = false;
      return;
    }
    if (my !== seq) return;
    shown = s.lang; rememberStmtLang(l); setChipsActive(chips, s.lang); render(s);
  });
  if (st.langs.length > 1) chips.append(msg);
  return chips;
}
