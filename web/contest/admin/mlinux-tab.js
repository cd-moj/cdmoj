// contest/admin/mlinux-tab.js — painel 🖥️ mlinux (nutellaboot): panorama das máquinas das
// sedes (specs, editores, série da prova), coleta, configuração da chave e COMANDOS.
//
// É usado em DOIS lugares: o painel do admin (Máquinas › mlinux) e a página avulsa
// /contest/mlinux/ (cstaff/staff — o servidor já entrega `sedes[]` recortado ao escopo
// e `can_admin:false` esconde config/coleta/frota; a trava de verdade é a API).
// As SEÇÕES do panorama moram em web/lib/mlinux-view.js (compartilhadas com o relatório).
//
// ATUALIZAÇÃO EM LUGAR (regra da casa): quatro caixas fixas (config, coleta, comandos,
// panorama); cada uma troca só quando a sua assinatura muda. Durante a coleta o poll de 3 s
// mexe SÓ na caixa de coleta — até 05/09 ele refazia o painel inteiro (recorte e formulário de
// comando iam junto).
import { apiGet, apiPost } from '/shared/api.js';
import { el } from '/shared/ui.js';
import { T, uiLocale } from '/shared/i18n.js';
import { swapIf, sigOf } from '/shared/admin-ui.js';
import { mlinuxSections, MLINUX_CSS } from '/lib/mlinux-view.js';

const enc = encodeURIComponent;

// DISCO BAIXO (NutellaBoot 9d831b6, 03/12/2026): o destravar da sede e o comando para todas PULAM a máquina com pouco
// espaço na home — `skipped` (continuou como estava: TRAVADA no destravar) e `unverified` (destravou, mas o disco medido
// é de antes da limpeza). Sem isto a tela dizia "destravadas" e as puladas seguiam travadas sem aviso. Forçar = a ação
// na máquina (o seletor de máquina). `r` = a resposta do POST /contest/nutella; null = nada a avisar.
const gbTxt = (mb) => (typeof mb === 'number' ? (mb / 1024).toFixed(1).replace('.', T(',', '.', ',')) + ' GB' : '?');
export function lowDiskBox(r) {
  const lst = (key) => Object.entries((r && r.sedes) || {}).flatMap(([k, v]) => ((v && v[key]) || []).map((m) => `${m.mac} (${k}, ${gbTxt(m.home_free_mb)})`));
  const sk = lst('skipped'), un = lst('unverified');
  // resposta 2xx que o MOJ não conseguiu ler: não dá para saber quem foi pulado — avisa em vez de calar
  const ilg = Object.entries((r && r.sedes) || {}).filter(([, v]) => v && v.unreadable && v.status >= 200 && v.status < 300).map(([k]) => k);
  if (!sk.length && !un.length && !ilg.length) return null;
  const box = el('div', { class: 'small warn-box', style: 'margin-top:.3rem' });
  if (ilg.length) box.append(el('div', {}, el('b', {}, T('⚠ Resposta ilegível do nutellaboot em: ', '⚠ Unreadable nutellaboot response at: ', '⚠ Respuesta ilegible de nutellaboot en: ')),
    ilg.join(', '), T(' — não dá para saber se alguma máquina foi pulada; confira as máquinas dessa(s) sede(s).',
      ' — there is no way to tell whether any machine was skipped; check the machines of that site (or sites).',
      ' — no se puede saber si alguna máquina fue omitida; revisa las máquinas de esa(s) sede(s).')));
  if (sk.length) box.append(el('div', {}, el('b', {}, T(`⚠ ${sk.length} máquina(s) PULADA(S) por pouco espaço em disco (continuam como estavam): `,
    `⚠ ${sk.length} machine(s) SKIPPED for low disk space (left as they were): `, `⚠ ${sk.length} máquina(s) OMITIDA(S) por poco espacio en disco (siguen como estaban): `)),
    sk.join(', '), T(' — para forçar, escolha a máquina acima e repita.', ' — to force it, pick the machine above and repeat.', ' — para forzarlo, elige la máquina arriba y repite.')));
  if (un.length) box.append(el('div', {}, T(`${un.length} máquina(s) sem confirmação de disco (o último status é de antes da limpeza; confira): `,
    `${un.length} machine(s) without disk confirmation (the last status predates the cleanup; check them): `,
    `${un.length} máquina(s) sin confirmación de disco (el último estado es anterior a la limpieza; revísalas): `), un.join(', ')));
  return box;
}

export function makeMlinuxTab(CONTEST) {
  const G = { contest: CONTEST, auth: true };
  const panel = el('div', {});
  let RESP = null;          // último GET /contest/nutella
  let RTREE = [];           // árvore de regions.json (mesma hierarquia do placar)
  let sel = { kind: 'g', key: '' };   // g=global · n=nó da árvore · s=sede
  let pollT = null;
  const SK = {};            // esqueleto: style, cfg, collect, cmd, pan, err

  // -- hierarquia: árvore (ordem/indentação do placar) + sedes fora dela no fim ---------
  function nodeOpts() {
    const d = RESP && RESP.data;
    if (!d) return [];
    const have = d.by_node || {};
    const sedeSet = new Set((d.sedes || []).map((s) => s.name.toLowerCase()));
    const out = [];
    const walk = (list, depth) => (list || []).forEach((r) => {
      if (r.name) {
        if (sedeSet.has(r.name.toLowerCase())) out.push({ kind: 's', key: r.name, depth });
        else if (Object.prototype.hasOwnProperty.call(have, r.name)) out.push({ kind: 'n', key: r.name, depth });
      }
      if (Array.isArray(r.subregions) && r.subregions.length) walk(r.subregions, depth + 1);
    });
    walk(RTREE, 0);
    const seen = new Set(out.map((o) => o.key.toLowerCase()));
    (d.sedes || []).map((s) => s.name).sort((a, b) => a.localeCompare(b)).forEach((n) => {
      if (!seen.has(n.toLowerCase())) out.push({ kind: 's', key: n, depth: 0 });
    });
    return out;
  }
  function currentAgg() {
    const d = RESP && RESP.data;
    if (!d) return null;
    if (sel.kind === 'n') return (d.by_node || {})[sel.key] || d.global;
    if (sel.kind === 's') return (d.sedes || []).find((s) => s.name === sel.key) || d.global;
    return d.global;
  }

  // -- cartão de configuração (só admin; chave é WRITE-ONLY) ----------------------------
  function configCard() {
    const msg = el('span', { class: 'small' });
    const url = el('input', { type: 'text', size: '38', value: (RESP && RESP.url) || '',
      placeholder: 'https://nutellaboot…' });
    const key = el('input', { type: 'password', size: '30', placeholder: RESP && RESP.configured
      ? T('chave gravada — digite p/ trocar', 'key stored — type to replace', 'clave guardada — escribe para reemplazar') : 'nb3s_… / nb3a_…' });
    // site-images do evento: OBRIGATÓRIO com chave de serviço (ela não lista as sedes do serviço);
    // com chave de administração é opcional e só restringe a coleta. Pré-preenche com a última coleta.
    const known = (RESP && RESP.images && RESP.images.length) ? RESP.images
      : ((RESP && RESP.data && RESP.data.sedes) || []).map((x) => x.id);
    const imgs = el('input', { type: 'text', size: '46', value: known.join(' '),
      placeholder: T('ids das site-images, separados por espaço', 'site-image ids, space separated', 'ids de site-images, separados por espacio') });
    const save = async (remove) => {
      msg.textContent = '…';
      try {
        const body = { action: 'config', url: url.value.trim(), images: imgs.value.trim() };
        if (remove) body.key = '';
        else if (key.value.trim()) body.key = key.value.trim();
        const r = await apiPost('/contest/nutella?contest=' + enc(CONTEST), body, G);
        msg.textContent = r.configured ? T('✓ configurado', '✓ configured', '✓ configurado') : T('✓ chave removida', '✓ key removed', '✓ clave eliminada');
        key.value = ''; load();
      } catch (e) { msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido'); }
    };
    return el('div', { class: 'section' },
      el('h2', {}, T('⚙️ Integração', '⚙️ Integration', '⚙️ Integración'),
        ' ', RESP && RESP.configured ? el('span', { class: 'pill ok' }, T('configurada', 'configured', 'configurada'))
          : el('span', { class: 'pill' }, T('sem chave', 'no key', 'sin clave'))),
      el('div', { class: 'row', style: 'gap:.5rem;flex-wrap:wrap;align-items:center' },
        el('label', {}, 'URL ', url), el('label', {}, T('Chave ', 'Key ', 'Clave '), key),
        RESP && RESP.key_kind ? el('span', { class: 'pill ' + (RESP.key_kind === 'service' ? 'ok' : 'warn'),
          title: RESP.key_kind === 'service'
            ? T('Chave de serviço: só os escopos e as imagens que a administração do nutellaboot liberou.',
                'Service key: only the scopes and images the nutellaboot administration granted.',
                'Clave de servicio: solo los alcances e imágenes que la administración de nutellaboot otorgó.')
            : T('Chave de ADMINISTRAÇÃO: faz tudo no nutellaboot, em todas as sedes. Prefira uma chave de serviço (nb3s_…) com machines:read, commands:write, bindings:write, roster:read e roster:write nas imagens do evento.',
                'ADMINISTRATION key: can do anything in nutellaboot, on every site. Prefer a service key (nb3s_…) with machines:read, commands:write, bindings:write, roster:read and roster:write on the event images.',
                'Clave de ADMINISTRACIÓN: puede hacer cualquier cosa en nutellaboot, en todas las sedes. Prefiere una clave de servicio (nb3s_…) con machines:read, commands:write, bindings:write, roster:read y roster:write en las imágenes del evento.') },
          RESP.key_kind === 'service' ? T('chave de serviço', 'service key', 'clave de servicio') : T('chave de administração', 'administration key', 'clave de administración')) : null),
      el('div', { class: 'row', style: 'gap:.5rem;flex-wrap:wrap;align-items:center;margin-top:.4rem' },
        el('label', {}, T('Site-images do evento ', 'Event site-images ', 'Site-images del evento '), imgs),
        el('button', { class: 'btn', onclick: () => save(false) }, T('Salvar', 'Save', 'Guardar')),
        RESP && RESP.configured
          ? el('button', { class: 'btn ghost', onclick: () => save(true) }, T('remover chave', 'remove key', 'eliminar clave')) : null,
        msg),
      el('div', { class: 'small muted', style: 'margin-top:.3rem' },
        T('Site-images: opcional — o nutellaboot lista as sedes do glob da chave; preencha só para restringir.',
          'Site-images: optional — nutellaboot lists the sites of the key glob; fill it only to restrict.',
          'Site-images: opcional — nutellaboot lista las sedes del glob de la clave; complétalo solo para restringir.')));
  }

  // -- cartão de coleta (só admin) ------------------------------------------------------
  function collectCard() {
    const st = (RESP && RESP.status) || null;
    const msg = el('span', { class: 'small' });
    let stTxt = T('nunca coletado', 'never collected', 'nunca recolectado');
    if (st && st.running) stTxt = T('coletando… ', 'collecting… ', 'recolectando… ') + (st.phase || '');
    else if (st && st.ok) stTxt = T('última coleta: ', 'last collection: ', 'última recolección: ') + new Date((st.finished_at || 0) * 1000).toLocaleString(uiLocale());
    else if (st && st.ok === false) stTxt = T('FALHOU: ', 'FAILED: ', 'FALLÓ: ') + (st.error || '');
    const btn = el('button', { class: 'btn', disabled: !(RESP && RESP.configured) || !!(st && st.running),
      onclick: async () => {
        msg.textContent = '…';
        try { await apiPost('/contest/nutella?contest=' + enc(CONTEST), { action: 'collect' }, G); msg.textContent = ''; load(); }
        catch (e) { msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido'); }
      } }, T('📥 Coletar agora', '📥 Collect now', '📥 Recolectar ahora'));
    return el('div', { class: 'section' },
      el('h2', {}, T('📥 Coleta', '📥 Collection', '📥 Recolección')),
      el('div', { class: 'row', style: 'gap:.6rem;align-items:center' }, btn,
        el('span', { class: 'small muted' }, stTxt), msg));
  }

  // -- vínculo máquina↔time publicado no login (só admin) --------------------------------
  // O agente novo do mlinux põe o MAC no UA; o login do time diz em que máquina ele está e o MOJ
  // publica isso no nutellaboot (lib/nutella-bind.sh). Aqui: o estado, o liga/desliga e a republicação.
  function bindCard() {
    const b = RESP && RESP.bind; if (!b || !(RESP && RESP.configured)) return null;
    const msg = el('span', { class: 'small' });
    const lg = b.log || {};
    const act = async (body, okTxt) => {
      msg.className = 'small'; msg.textContent = '…';
      try { const r = await apiPost('/contest/nutella?contest=' + enc(CONTEST), body, G); msg.textContent = okTxt(r); load(); }
      catch (e) { msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido'); }
    };
    const parts = [b.enabled ? T('ligado', 'on', 'activado') : T('DESLIGADO', 'OFF', 'DESACTIVADO'),
      T(`${b.published} máquinas vinculadas`, `${b.published} machines linked`, `${b.published} máquinas vinculadas`)];
    if (b.queued) parts.push(T(`${b.queued} na fila`, `${b.queued} queued`, `${b.queued} en cola`));
    if (lg.noroster) parts.push(T(`${lg.noroster} recusadas: time fora do roster da imagem`, `${lg.noroster} refused: team not in the image roster`, `${lg.noroster} rechazadas: equipo fuera del roster de la imagen`));
    if (lg.image_unknown) parts.push(T(`${lg.image_unknown} de imagem que não é deste contest`, `${lg.image_unknown} from an image not in this contest`, `${lg.image_unknown} de una imagen que no es de esta competencia`));
    if (lg.error) parts.push(T(`${lg.error} erros do serviço`, `${lg.error} service errors`, `${lg.error} errores del servicio`));
    return el('div', { class: 'section' },
      el('h2', {}, T('🔗 Vínculo máquina-time', '🔗 Machine-team link', '🔗 Vínculo máquina-equipo')),
      el('p', { class: 'ml-note' }, T('Quando um time faz login numa máquina do mlinux, o MOJ informa ao nutellaboot qual time está nela. A tela de bloqueio da máquina passa a mostrar o time. Só funciona com o agente novo do mlinux e com o time no roster da imagem.',
        'When a team logs in on an mlinux machine, MOJ tells nutellaboot which team is on it. The machine lock screen then shows the team. It needs the new mlinux agent and the team in the image roster.',
        'Cuando un equipo inicia sesión en una máquina mlinux, MOJ le informa a nutellaboot qué equipo está en ella. La pantalla de bloqueo de la máquina pasa a mostrar el equipo. Solo funciona con el agente nuevo de mlinux y con el equipo en el roster de la imagen.')),
      el('div', { class: 'small', style: 'margin:.2rem 0 .4rem' }, parts.join(' · ')),
      el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
        el('button', { class: 'btn ghost', onclick: () => act({ action: 'config', bind: !b.enabled }, () => '') },
          b.enabled ? T('desligar', 'turn off', 'desactivar') : T('ligar', 'turn on', 'activar')),
        el('button', { class: 'btn ghost', title: T('Envia ao nutellaboot os times de cada sede (da última coleta). Não mexe em roster já preenchido.', 'Sends the teams of each site (from the last collection) to nutellaboot. Does not touch a roster that already has entries.', 'Envía a nutellaboot los equipos de cada sede (de la última recolección). No modifica un roster que ya tenga entradas.'),
          onclick: () => act({ action: 'push-roster' }, (r) => T(`roster: ${r.pushed} enviadas, ${r.kept} mantidas, ${r.failed} falharam`, `roster: ${r.pushed} sent, ${r.kept} kept, ${r.failed} failed`, `roster: ${r.pushed} enviadas, ${r.kept} mantenidas, ${r.failed} fallaron`)
            + ((r.empty || []).length ? T(` · sem time (nada enviado): ${r.empty.join(', ')}`, ` · no team (nothing sent): ${r.empty.join(', ')}`, ` · sin equipo (nada enviado): ${r.empty.join(', ')}`) : '')) },
        T('📋 enviar roster', '📋 send roster', '📋 enviar roster')),
        el('button', { class: 'btn ghost', title: T('Reenvia o vínculo de todo login já feito (use depois de enviar o roster).', 'Resends the link of every login already made (use it after sending the roster).', 'Reenvía el vínculo de cada inicio de sesión ya hecho (úsalo después de enviar el roster).'),
          onclick: () => act({ action: 'push-bindings' }, (r) => T(`${r.queued} vínculos na fila de envio`, `${r.queued} links queued`, `${r.queued} vínculos en cola de envío`)) },
        T('🔁 republicar vínculos', '🔁 republish links', '🔁 republicar vínculos')),
        msg));
  }

  // -- alertas das máquinas em tempo real: webhook do nutellaboot → MOJ (só admin) --------
  function hookCard() {
    const w = RESP && RESP.webhook; if (!w || !(RESP && RESP.configured)) return null;
    const msg = el('span', { class: 'small' });
    // a rota do webhook não atende pelo subdomínio do contest: o palpite tira o "<contest>." da frente
    const guess = String(location.origin || '').replace('//' + CONTEST + '.', '//');
    const base = el('input', { type: 'text', value: guess, size: 34, 'aria-label': T('URL pública do MOJ', 'MOJ public URL', 'URL pública del MOJ') });
    const act = async (body) => {
      msg.className = 'small'; msg.textContent = '…';
      try {
        const r = await apiPost('/contest/nutella?contest=' + enc(CONTEST), Object.assign({ action: 'webhooks-install', base_url: base.value.trim() }, body), G);
        msg.textContent = T(`${r.ok} sede(s) ok, ${r.failed} falharam`, `${r.ok} site(s) ok, ${r.failed} failed`, `${r.ok} sede(s) ok, ${r.failed} fallaron`);
        // nenhuma sede aceitou: não há webhook instalado (a chave precisa do escopo webhooks:write)
        if (!body.remove && !r.ok) { msg.className = 'small error-box'; msg.textContent += T(' — nada instalado', ' — nothing installed', ' — nada instalado'); }
        load();
      } catch (e) {
        msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido');
      }
    };
    return el('div', { class: 'section' },
      el('h2', {}, T('🔌 Alertas das máquinas em tempo real', '🔌 Real-time machine alerts', '🔌 Alertas de máquinas en tiempo real')),
      el('p', { class: 'ml-note' }, T('O nutellaboot avisa o MOJ quando uma máquina levanta um alerta (pendrive, celular, rede por USB, identidade repetida) e quando reinicia, some ou volta. Tudo aparece em Máquinas › Anomalias; os alertas, durante a prova, chegam ao dono do contest pelo Telegram. A chave gravada acima precisa do escopo webhooks:write.',
        'Nutellaboot tells MOJ when a machine raises an alert (USB storage, phone, USB network, duplicate identity) and when it reboots, disappears or comes back. Everything shows in Machines › Anomalies; alerts reach the contest owner on Telegram during the contest. The key saved above needs the webhooks:write scope.',
        'Nutellaboot le avisa a MOJ cuando una máquina genera una alerta (almacenamiento USB, teléfono, red por USB, identidad duplicada) y cuando se reinicia, desaparece o vuelve. Todo aparece en Máquinas › Anomalías; las alertas llegan al dueño de la competencia por Telegram durante la competencia. La clave guardada arriba necesita el alcance webhooks:write.')),
      el('div', { class: 'small', style: 'margin:.2rem 0 .4rem' },
        (w.installed ? T(`instalado em ${w.sites || 0} sede(s)`, `installed on ${w.sites || 0} site(s)`, `instalado en ${w.sites || 0} sede(s)`) : T('não instalado', 'not installed', 'no instalado')) + ' · ' + T(`${w.events} alertas recebidos`, `${w.events} alerts received`, `${w.events} alertas recibidas`)
),
      el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
        el('label', { class: 'small' }, T('URL pública do MOJ: ', 'MOJ public URL: ', 'URL pública de MOJ: '), base),
        el('button', { class: 'btn ghost', onclick: () => act({}) }, w.installed ? T('reinstalar', 'reinstall', 'reinstalar') : T('instalar', 'install', 'instalar')),
        w.installed ? el('button', { class: 'btn ghost', onclick: () => act({ remove: true }) }, T('remover', 'remove', 'quitar')) : null,
        msg));
  }

  // -- comandos (admin: qualquer sede + frota; c/staff: as próprias — a API corta) ------
  // RÓTULOS do catálogo do NutellaBoot (06/11/2026). `cantouch`/`donottouch` SAEM da lista: por …/commands eles só
  // falam com o agente, e a tela volta ao estado da trava do SERVIDOR na mesma volta do long-poll (era o "destrava e
  // retrava" da LATAM). Travar/destravar de verdade = os botões 🔒/🔓 (POST …/lock|unlock). `danger` = apaga dados:
  // pede o id da sede digitado.
  const HIDE_OPS = new Set(['cantouch', 'donottouch']);
  const OPS = {
    precontest: { danger: true, label: () => T('Iniciar prova — APAGA as homes, liga o firewall e trava a tela', 'Start contest — ERASES the home dirs, enables the firewall and locks the screen', 'Iniciar prueba — BORRA los homes, activa el firewall y bloquea la pantalla') },
    cleanhomenow: { danger: true, label: () => T('Limpar as homes agora — APAGA o trabalho dos times', 'Clean the home dirs now — ERASES the teams\' work', 'Limpiar los homes ahora — BORRA el trabajo de los equipos') },
    enablefirewall: { label: () => T('Ligar o firewall', 'Enable the firewall', 'Activar el firewall') },
    disablefirewall: { label: () => T('Desligar o firewall', 'Disable the firewall', 'Desactivar el firewall') },
    mlreboot: { label: () => T('Reiniciar a máquina', 'Reboot the machine', 'Reiniciar la máquina') },
    mlpoweroff: { label: () => T('Desligar a máquina', 'Power off the machine', 'Apagar la máquina') },
  };
  const opLabel = (op) => (OPS[op] ? OPS[op].label() + ' (' + op + ')' : op);
  function commandCard() {
    const d = RESP && RESP.data;
    if (!d || !d.sedes || !d.sedes.length) return null;
    const msg = el('div', { class: 'small' });
    const selSede = el('select', {},
      ...(RESP.can_admin ? [el('option', { value: 'all' }, T('🌐 TODAS AS SEDES DO CONTEST', '🌐 ALL SITES OF THIS CONTEST', '🌐 TODAS LAS SEDES DE ESTA COMPETENCIA'))] : []),
      ...d.sedes.map((s) => el('option', { value: s.id }, s.name + ' (' + s.id + ')')));
    if (RESP.can_admin && d.sedes.length) selSede.value = d.sedes[0].id;
    const selMac = el('select', {}, el('option', { value: '' }, T('todas as máquinas', 'all machines', 'todas las máquinas')));
    const selOp = el('select', {}, el('option', { value: '' }, '…'));
    const fillMacs = () => {
      selMac.innerHTML = ''; selMac.append(el('option', { value: '' }, T('todas as máquinas', 'all machines', 'todas las máquinas')));
      const sede = d.sedes.find((s) => s.id === selSede.value);
      ((sede && sede.machines) || []).forEach((m) => selMac.append(el('option', { value: m.mac }, m.mac)));
    };
    const fillOps = async () => {
      const img = selSede.value === 'all' ? (d.sedes[0] || {}).id : selSede.value;
      if (!img) return;
      try {
        const r = await apiGet('/contest/nutella?contest=' + enc(CONTEST) + '&catalog=' + enc(img), G);
        selOp.innerHTML = '';
        (r.allowed || []).filter((op) => !HIDE_OPS.has(op)).forEach((op) => selOp.append(el('option', { value: op }, opLabel(op))));
      } catch { /* catálogo indisponível: select fica vazio e o POST diria o porquê */ }
    };
    selSede.addEventListener('change', () => { fillMacs(); fillOps(); });
    fillMacs(); fillOps();
    const alvoTxt = (img, mac) => {
      const sede = d.sedes.find((s) => s.id === img);
      return img === 'all' ? T(`TODAS as máquinas das ${d.sedes.length} sedes DESTE contest`, `ALL machines in the ${d.sedes.length} sites of THIS contest`, `TODAS las máquinas en las ${d.sedes.length} sedes de ESTA competencia`)
        : mac ? T(`a máquina ${mac} (${sede ? sede.name : img})`, `machine ${mac} (${sede ? sede.name : img})`, `la máquina ${mac} (${sede ? sede.name : img})`)
          : T(`as ${sede ? sede.seen : '?'} máquinas de ${sede ? sede.name : img}`, `the ${sede ? sede.seen : '?'} machines of ${sede ? sede.name : img}`, `las ${sede ? sede.seen : '?'} máquinas de ${sede ? sede.name : img}`);
    };
    // 🔒/🔓 = a TRAVA DO SERVIDOR (POST …/lock|unlock): persistente (sobrevive a reboot) até a ordem contrária
    const lockBtn = (act) => el('button', { class: 'btn' + (act === 'unlock' ? '' : ' ghost'), onclick: async () => {
      const img = selSede.value, mac = selMac.value;
      if (!img) return;
      if (mac && img === 'all') { msg.className = 'small error-box'; msg.textContent = T('Escolha a sede da máquina.', 'Pick the machine\'s site.', 'Elige la sede de la máquina.'); return; }
      const alvo = alvoTxt(img, mac);
      // eslint-disable-next-line no-alert
      if (!confirm(act === 'unlock' ? T(`DESTRAVAR a tela de ${alvo}?`, `UNLOCK the screen of ${alvo}?`, `¿DESBLOQUEAR la pantalla de ${alvo}?`)
        : T(`TRAVAR a tela de ${alvo}?`, `LOCK the screen of ${alvo}?`, `¿BLOQUEAR la pantalla de ${alvo}?`))) return;
      msg.className = 'small'; msg.textContent = '…';
      try {
        const body = { action: act, image: img }; if (mac) body.mac = mac;
        const r = await apiPost('/contest/nutella?contest=' + enc(CONTEST), body, G);
        const bad = Object.entries(r.sedes || {}).filter(([, v]) => !(v.status >= 200 && v.status < 300));
        msg.className = 'small' + (bad.length ? ' error-box' : '');
        msg.textContent = (act === 'unlock' ? T(`🔓 telas destravadas em ${r.ok || 0} sede(s)`, `🔓 screens unlocked in ${r.ok || 0} site(s)`, `🔓 pantallas desbloqueadas en ${r.ok || 0} sede(s)`)
          : T(`🔒 telas travadas em ${r.ok || 0} sede(s)`, `🔒 screens locked in ${r.ok || 0} site(s)`, `🔒 pantallas bloqueadas en ${r.ok || 0} sede(s)`))
          + (bad.length ? T(' — recusado em: ', ' — refused at: ', ' — rechazado en: ') + bad.map(([k, v]) => k + ' (HTTP ' + v.status + (v.detail ? ': ' + v.detail : '') + ')').join(', ') : '');
        const ld = lowDiskBox(r); if (ld) msg.append(ld);
      } catch (e) { msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido'); }
    } }, act === 'unlock' ? T('🔓 Destravar telas', '🔓 Unlock screens', '🔓 Desbloquear pantallas') : T('🔒 Travar telas', '🔒 Lock screens', '🔒 Bloquear pantallas'));
    const btn = el('button', { class: 'btn', onclick: async () => {
      const op = selOp.value, img = selSede.value, mac = selMac.value;
      if (!op || !img) return;
      const alvo = alvoTxt(img, mac);
      if (OPS[op] && OPS[op].danger) {
        // APAGA DADOS: o id da sede (ou TODAS) digitado — o "OK" de um confirm é fácil demais de dar sem ler
        const want = img === 'all' ? T('TODAS', 'ALL', 'TODAS') : img;
        // eslint-disable-next-line no-alert
        const got = prompt(T(`"${opLabel(op)}" em ${alvo}.\nIsto APAGA dados das máquinas. Digite ${want} para confirmar:`,
          `"${opLabel(op)}" on ${alvo}.\nThis ERASES data on the machines. Type ${want} to confirm:`,
          `"${opLabel(op)}" en ${alvo}.\nEsto BORRA datos de las máquinas. Escribe ${want} para confirmar:`));
        if ((got || '').trim() !== want) { msg.className = 'small'; msg.textContent = T('Cancelado (confirmação não confere).', 'Cancelled (confirmation did not match).', 'Cancelado (la confirmación no coincide).'); return; }
      } else {
        // eslint-disable-next-line no-alert
        if (!confirm(T(`Enviar "${opLabel(op)}" para ${alvo}?`, `Send "${opLabel(op)}" to ${alvo}?`, `¿Enviar "${opLabel(op)}" a ${alvo}?`))) return;
      }
      msg.textContent = '…';
      try {
        const body = { action: 'command', op, image: img };
        if (mac) body.mac = mac;
        const r = await apiPost('/contest/nutella?contest=' + enc(CONTEST), body, G);
        // o servidor manda UMA ordem por sede e conta quem aceitou: sede recusada aparece pelo nome
        const bad = Object.entries(r.sedes || {}).filter(([, v]) => !(v.status >= 200 && v.status < 300));
        const nm = Object.values(r.sedes || {}).reduce((a, v) => a + (v.machines || 0), 0);
        msg.className = 'small' + (bad.length ? ' error-box' : '');
        msg.textContent = T(`✓ "${op}" enviado a ${nm} máquina(s) em ${r.ok || 0} sede(s)`, `✓ "${op}" sent to ${nm} machine(s) in ${r.ok || 0} site(s)`, `✓ "${op}" enviado a ${nm} máquina(s) en ${r.ok || 0} sede(s)`)
          + (bad.length ? T(' — recusado em: ', ' — refused at: ', ' — rechazado en: ') + bad.map(([k, v]) => k + ' (HTTP ' + v.status + (v.detail ? ': ' + v.detail : '') + ')').join(', ') : '');
        const ld = lowDiskBox(r); if (ld) msg.append(ld);
        // quem EXECUTOU: pergunta ao serviço por 60 s (as máquinas buscam a ordem no long-poll, em segundos);
        // atualiza EM LUGAR a linha de acompanhamento — serviço antigo (sem a rota) só não mostra
        const ids = Object.entries(r.sedes || {}).filter(([, v]) => v.command_id).map(([k, v]) => [k, v.command_id]);
        if (ids.length) {
          const line = el('div', { class: 'small muted' }); msg.append(el('br'), line);
          let n = 0; const tick = async () => {
            const parts = [];
            for (const [k, cid] of ids) {
              try { const s = (await apiPost('/contest/nutella?contest=' + enc(CONTEST), { action: 'command-status', image: k, command_id: cid }, G)).status || {}; const sm = s.summary || {};
                parts.push(`${k}: ${sm.acked || 0}/${s.machines || 0}` + T(' executaram', ' executed', ' ejecutaron') + (sm.expired ? T(`, ${sm.expired} caducaram`, `, ${sm.expired} expired`, `, ${sm.expired} caducaron`) : '')); }
              catch (e) { parts.push(k + ': ' + (e.code === 'upstream_error' ? T('sem acompanhamento (serviço antigo)', 'no tracking (old service)', 'sin seguimiento (servicio antiguo)') : (e.message || '?'))); return; }
            }
            line.textContent = parts.join(' · ');
            if (++n < 12 && parts.some((p) => !/^(\S+): (\d+)\/\2 /.test(p))) setTimeout(tick, 5000);
          }; tick();
        }
      } catch (e) { msg.className = 'small error-box'; msg.textContent = e.message || T('falha', 'failed', 'fallido'); }
    } }, T('▶ Enviar comando', '▶ Send command', '▶ Enviar comando'));
    return el('div', { class: 'section' },
      el('h2', {}, T('🕹️ Comandos nas máquinas', '🕹️ Machine commands', '🕹️ Comandos de máquinas')),
      el('div', { class: 'small muted', style: 'margin:.1rem 0 .4rem' },
        T('O comando entra na fila do nutellaboot e a máquina executa no próximo contato. Tudo é auditado.',
          'The command is queued in nutellaboot and runs on the machine\'s next contact. Everything is audited.',
          'El comando entra en la cola de nutellaboot y se ejecuta en el próximo contacto de la máquina. Todo queda auditado.'),
        ' ',
        T('A trava de tela fica no servidor do nutellaboot e vale até a ordem contrária, inclusive depois de reiniciar: use 🔒/🔓. "Iniciar prova" também trava.',
          'The screen lock lives on the nutellaboot server and holds until the opposite order, even after a reboot: use 🔒/🔓. "Start contest" also locks.',
          'El bloqueo de pantalla vive en el servidor de nutellaboot y vale hasta la orden contraria, incluso tras reiniciar: usa 🔒/🔓. "Iniciar prueba" también bloquea.')),
      el('div', { class: 'row', style: 'gap:.5rem;flex-wrap:wrap;align-items:center' },
        el('label', {}, T('Sede ', 'Site ', 'Sede '), selSede), el('label', {}, T('Máquina ', 'Machine ', 'Máquina '), selMac),
        lockBtn('lock'), lockBtn('unlock')),
      el('div', { class: 'row', style: 'gap:.5rem;flex-wrap:wrap;align-items:center;margin-top:.4rem' },
        el('label', {}, T('Comando ', 'Command ', 'Comando '), selOp), btn),
      msg);
  }

  function panorama() {
    const d = RESP && RESP.data;
    if (!d) {
      return el('div', { class: 'section' }, el('p', { class: 'muted' },
        RESP && RESP.configured
          ? T('Nenhuma coleta ainda — rode "Coletar agora".', 'No collection yet — run "Collect now".', 'Ninguna recolección todavía — ejecuta "Recolectar ahora".')
          : T('Configure a chave do nutellaboot para começar.', 'Set the nutellaboot key to begin.', 'Configura la clave de nutellaboot para empezar.')));
    }
    const opts = nodeOpts();
    const bar = el('div', { class: 'fbar' });
    const selN = el('select', { id: 'fRegion' }, el('option', { value: 'g|' }, T('— geral —', '— overall —', '— general —')),
      ...opts.map((o) => el('option', { value: o.kind + '|' + o.key },
        '  '.repeat(o.depth) + o.key)));
    selN.value = sel.kind === 'g' ? 'g|' : sel.kind + '|' + sel.key;
    if (selN.selectedIndex < 0) { sel = { kind: 'g', key: '' }; selN.value = 'g|'; }
    selN.addEventListener('change', () => {
      const [k, ...rest] = selN.value.split('|');
      sel = { kind: k, key: rest.join('|') }; render();
    });
    const lk = d.link || {};
    bar.append(el('label', {}, T('Recorte: ', 'Selection: ', 'Selección: '), selN),
      el('span', { class: 'fcount' },
        T(`coletado ${new Date((d.collected_at || 0) * 1000).toLocaleString(uiLocale())}`,
          `collected ${new Date((d.collected_at || 0) * 1000).toLocaleString(uiLocale())}`,
          `recolectado ${new Date((d.collected_at || 0) * 1000).toLocaleString(uiLocale())}`)
        + (lk.mode === 'ua' ? T(` · vínculo máquina-time: ${lk.linked}/${lk.present} times presentes (${lk.coverage}%)`, ` · machine-team link: ${lk.linked}/${lk.present} present teams (${lk.coverage}%)`, ` · vínculo máquina-equipo: ${lk.linked}/${lk.present} equipos presentes (${lk.coverage}%)`)
          : d.version >= 2 ? T(' · sem vínculo máquina-time', ' · no machine-team link', ' · sin vínculo máquina-equipo') : '')));
    const box = el('div', {});
    // sede que o serviço NÃO devolveu nesta coleta (rede, escopo da chave): avisa — sumir calada não pode
    if ((d.skipped || []).length) box.append(el('p', { class: 'ml-note', style: 'color:var(--warn,#b9770e)' },
      T(`⚠ Sem dados nesta coleta: ${d.skipped.join(', ')}. Confira o escopo da chave e colete de novo.`,
        `⚠ No data in this collection: ${d.skipped.join(', ')}. Check the key scope and collect again.`,
        `⚠ Sin datos en esta recolección: ${d.skipped.join(', ')}. Revisa el alcance de la clave y recolecta de nuevo.`)));
    // a view recebe o cache INTEIRO + a árvore + o recorte: as tabelas "por recorte" comparam
    // os filhos do nó (subregiões com dado, ou as sedes dele) — mesmo contrato do relatório
    mlinuxSections(currentAgg(), { showMachines: sel.kind === 's', window: d.window, contest: d.contest,
      link: d.link, data: d, tree: RTREE, sel })
      .forEach((s) => box.append(s));
    return el('div', {}, bar, box);
  }

  function skeleton() {
    SK.style = el('style', {}, MLINUX_CSS);
    SK.err = el('div', {}); SK.cfg = el('div', {}); SK.collect = el('div', {}); SK.bind = el('div', {}); SK.hook = el('div', {}); SK.cmd = el('div', {}); SK.pan = el('div', {});
    panel.innerHTML = '';
    panel.append(SK.style, SK.err, SK.cfg, SK.collect, SK.bind, SK.hook, SK.cmd, SK.pan);
  }

  // cada caixa troca só quando a SUA assinatura muda; a coleta em andamento só mexe na dela
  function render() {
    const d = (RESP && RESP.data) || null, adm = !!(RESP && RESP.can_admin), st = (RESP && RESP.status) || null;
    swapIf(SK.cfg, sigOf(adm, RESP && RESP.configured, RESP && RESP.url), () => (adm ? configCard() : null));
    swapIf(SK.collect, sigOf(adm, RESP && RESP.configured, st), () => (adm ? collectCard() : null));
    swapIf(SK.bind, sigOf(adm, RESP && RESP.configured, RESP && RESP.bind), () => (adm ? bindCard() : null));
    swapIf(SK.hook, sigOf(adm, RESP && RESP.configured, RESP && RESP.webhook, RESP && RESP.key_kind), () => (adm ? hookCard() : null));
    swapIf(SK.cmd, sigOf(adm, d && (d.sedes || []).map((s) => [s.id, s.name, s.seen, ((s.machines || []).map((m) => m.mac))])), () => commandCard());
    swapIf(SK.pan, sigOf(RESP && RESP.configured, d && d.collected_at, d && d.version, d && d.link, d && d.window, sel, RTREE), () => panorama());
    if (st && st.running && !pollT) pollT = setTimeout(() => { pollT = null; if (!panel.hidden) load(); }, 3000);
  }

  async function load() {
    if (!SK.style) { skeleton(); SK.pan.append(el('p', { class: 'muted' }, T('Carregando…', 'Loading…', 'Cargando…'))); }
    try {
      const [r, rg] = await Promise.all([
        apiGet('/contest/nutella?contest=' + enc(CONTEST), G),
        apiGet('/contest/regions?contest=' + enc(CONTEST), G).catch(() => null),
      ]);
      RESP = r;
      RTREE = rg ? (Array.isArray(rg) ? rg : (rg.regions || [])) : [];
      SK.err.innerHTML = '';
      render();
    } catch (e) {
      SK.err.innerHTML = '';
      SK.err.append(el('div', { class: 'error-box' }, e.message || T('falha ao carregar', 'failed to load', 'falló al cargar')));
    }
  }
  return { panel, load };
}
