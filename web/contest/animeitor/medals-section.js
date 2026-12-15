// contest/animeitor/medals-section.js — 🏅 MEDALHAS DA REVELAÇÃO POR SEDE, na mesa do telão (.animeitor e admin; a API
// corta o resto). Cada chefe de sede (.cstaff) revela a SUA sede na cerimônia (/contest/score/reveal.html, scope=mine)
// e as medalhas vão pela posição DENTRO da sede, com os números desta tabela. A mesa define todas; o chefe ajusta a
// dele numa caixa da própria página de revelação, antes do 1º passo. Sede sem números = sem medalhas.
// O placar Geral (o da revelação da organização e do placar ao vivo final) segue com os números de "Placares e sedes".
// Dados: GET/POST /contest/medals (lib/medals.sh). Independente da seção do Animeitor: o servidor do telão fora do ar
// não esconde esta tabela.
import { apiGet, apiPost } from '/shared/api.js';
import { el } from '/shared/ui.js';
import { T, uiLocale } from '/shared/i18n.js';

const enc = encodeURIComponent;

export function makeMedalsSection(CONTEST, G) {
  const U = '/contest/medals?contest=' + enc(CONTEST);
  const root = el('div', { class: 'section', id: 'anMedals' });
  const msg = el('div', { class: 'small', style: 'margin:.4rem 0' });
  const say = (txt, cls) => { msg.className = 'small ' + (cls || ''); msg.textContent = txt || ''; };
  let D = null;

  async function load() {
    D = await apiGet(U + '&scope=all', G);
    render();
  }

  const okNums = (n) => n.every((x) => Number.isInteger(x) && x >= 0 && x <= 100000) && n[0] <= n[1] && n[1] <= n[2];
  const whenBy = (s) => (s.by ? s.by + (s.at ? ' · ' + new Date(s.at * 1000).toLocaleString(uiLocale(), { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' }) : '') : '—');

  function siteRow(s) {
    const inp = (k, lbl) => el('input', { type: 'number', min: '0', max: '100000', step: '1', style: 'width:4.5rem', 'aria-label': lbl + ' · ' + s.name,
      value: Number.isInteger(s[k]) ? String(s[k]) : '' });
    const io = inp('ouro', T('ouro até', 'gold up to', 'oro hasta')), ip = inp('prata', T('prata até', 'silver up to', 'plata hasta')),
      ib = inp('bronze', T('bronze até', 'bronze up to', 'bronce hasta'));
    const who = el('td', { class: 'small' }, whenBy(s));
    const send = async (body) => {
      say('…');
      try {
        const r = await apiPost(U, Object.assign({ site: s.name }, body), G);
        const n = r.site || {};
        s.ouro = n.ouro ?? null; s.prata = n.prata ?? null; s.bronze = n.bronze ?? null; s.by = n.by || null; s.at = n.at || null;
        [io, ip, ib].forEach((i, j) => { const v = [s.ouro, s.prata, s.bronze][j]; i.value = Number.isInteger(v) ? String(v) : ''; });
        who.textContent = whenBy(s);
        say(body.clear ? T(`${s.name}: sem medalhas.`, `${s.name}: no medals.`, `${s.name}: sin medallas.`)
          : T(`${s.name}: medalhas salvas.`, `${s.name}: medals saved.`, `${s.name}: medallas guardadas.`));
      } catch (e) { say((e && e.message) || T('falhou', 'failed', 'falló'), 'error-box'); }
    };
    const save = el('button', { class: 'btn', type: 'button' }, T('salvar', 'save', 'guardar'));
    save.addEventListener('click', () => {
      const n = [io, ip, ib].map((i) => (i.value === '' ? NaN : Number(i.value)));
      if (!okNums(n)) {
        say(T(`${s.name}: use inteiros, cada um maior ou igual ao anterior (a última colocação de cada medalha).`,
          `${s.name}: use whole numbers, each one greater than or equal to the previous (the last place of each medal).`,
          `${s.name}: usa enteros, cada uno mayor o igual al anterior (el último puesto de cada medalla).`), 'error-box');
        return;
      }
      send({ ouro: n[0], prata: n[1], bronze: n[2] });
    });
    const clr = el('button', { class: 'btn ghost', type: 'button', title: T('sem medalhas nesta sede', 'no medals at this site', 'sin medallas en esta sede') },
      T('limpar', 'clear', 'limpiar'));
    clr.addEventListener('click', () => send({ clear: true }));
    return el('tr', {},
      el('td', {}, s.name),
      el('td', { class: 'n' }, String(s.teams || 0)),
      el('td', { class: 'small' }, (s.chiefs || []).length ? s.chiefs.join(', ')
        : el('span', { class: 'muted' }, T('nenhum chefe com esta sede', 'no chief with this site', 'ningún jefe con esta sede'))),
      el('td', { class: 'n' }, io), el('td', { class: 'n' }, ip), el('td', { class: 'n' }, ib),
      who, el('td', {}, el('div', { class: 'row', style: 'gap:.3rem;flex-wrap:nowrap' }, save, clr)));
  }

  function render() {
    root.innerHTML = '';
    const g = D && D.geral;
    const sites = (D && D.sites) || [];
    root.append(
      el('h2', {}, T('🏅 Medalhas da revelação por sede', '🏅 Reveal medals per site', '🏅 Medallas de la revelación por sede')),
      el('p', { class: 'note' }, T('Cada chefe de sede (.cstaff) revela a própria sede e entrega as medalhas pela posição DENTRO dela, com os números desta tabela: a última colocação que recebe cada medalha (empate divide). Sede sem números fica sem medalhas. O chefe também pode ajustar os números da sede dele na página da revelação, antes de começar; tudo fica no registro de auditoria.',
        'Each site chief (.cstaff) reveals their own site and gives the medals by position WITHIN it, with the numbers in this table: the last place that gets each medal (ties share it). A site with no numbers has no medals. The chief can also adjust their site numbers on the reveal page, before starting; everything goes to the audit log.',
        'Cada jefe de sede (.cstaff) revela su propia sede y entrega las medallas por la posición DENTRO de ella, con los números de esta tabla: el último puesto que recibe cada medalla (el empate la comparte). Una sede sin números queda sin medallas. El jefe también puede ajustar los números de su sede en la página de la revelación, antes de empezar; todo queda en el registro de auditoría.')),
      el('p', { class: 'small' }, g
        ? T(`Placar Geral (revelação da organização e placar final): ouro até o ${g.ouro}º · prata até o ${g.prata}º · bronze até o ${g.bronze}º — muda em "Placares e sedes".`,
          `Overall scoreboard (organization reveal and final scoreboard): gold up to #${g.ouro} · silver up to #${g.prata} · bronze up to #${g.bronze} — change it in "Scoreboards and sites".`,
          `Marcador General (revelación de la organización y marcador final): oro hasta el ${g.ouro}º · plata hasta el ${g.prata}º · bronce hasta el ${g.bronze}º — se cambia en "Marcadores y sedes".`)
        : T('Placar Geral sem medalhas: salve os placares em "Placares e sedes" para a revelação da organização e o placar final mostrarem medalhas.',
          'Overall scoreboard without medals: save the scoreboards in "Scoreboards and sites" so the organization reveal and the final scoreboard show medals.',
          'Marcador General sin medallas: guarda los marcadores en "Marcadores y sedes" para que la revelación de la organización y el marcador final muestren medallas.')),
      sites.length
        ? el('div', { class: 'chart-wrap' }, el('table', { class: 'moj' },
          el('thead', {}, el('tr', {},
            el('th', {}, T('Sede', 'Site', 'Sede')), el('th', { class: 'n' }, T('Times', 'Teams', 'Equipos')),
            el('th', {}, T('Chefe(s)', 'Chief(s)', 'Jefe(s)')),
            el('th', { class: 'n' }, T('Ouro até', 'Gold up to', 'Oro hasta')), el('th', { class: 'n' }, T('Prata até', 'Silver up to', 'Plata hasta')),
            el('th', { class: 'n' }, T('Bronze até', 'Bronze up to', 'Bronce hasta')),
            el('th', {}, T('Alterado por', 'Changed by', 'Modificado por')), el('th', {}, ''))),
          el('tbody', {}, ...sites.map(siteRow))))
        : el('p', { class: 'muted small' }, T('Nenhuma sede: os times não têm sede e nenhum chefe tem escopo de uma sede.',
          'No sites: the teams have no site and no chief is scoped to one site.', 'Ninguna sede: los equipos no tienen sede y ningún jefe tiene alcance de una sede.')),
      (D && (D.other_chiefs || []).length)
        ? el('p', { class: 'small' }, '⚠ ' + T('Chefes cujo escopo não é UMA sede (regex ou várias sedes) — a revelação deles sai sem medalhas: ',
          'Chiefs whose scope is not ONE site (regex or several sites) — their reveal has no medals: ',
          'Jefes cuyo alcance no es UNA sede (regex o varias sedes) — su revelación sale sin medallas: ') + D.other_chiefs.join(', '))
        : '',
      msg);
  }

  return { node: root, load };
}
