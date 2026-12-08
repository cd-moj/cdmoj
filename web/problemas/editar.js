// problemas/editar.js — editor de problemas (autoria keyless; git escondido).
// Layout em ABAS (Enunciado · Testes & Pontuação · Soluções · Limites · Publicação) com uma
// barra de PRONTIDÃO fixa (o que já está pronto e o que falta). Suporta limite de memória (MEMLIMITMB) e
// PONTUAÇÃO POR GRUPOS (subtasks estilo OBI: cada grupo de testes tem um peso → tests/score).
import { apiGet, apiPost, ApiError, getToken } from '/shared/api.js';
import { status, fileToBase64, textToBase64 } from '/shared/auth.js';
import { el, renderAuthArea, fmtDate } from '/shared/ui.js';
import { createEditor } from '/shared/editor.js';
import { makeLangPicker } from '/shared/contest-config/lang-picker.js';
import { openHtmlReport } from '/shared/submission-links.js';
import { T, uiLocale } from '/shared/i18n.js';
import { orgCreateErr } from '/problemas/org-errors.js';
import { STMT_LANGS, STMT_SHORT, stmtName } from '/shared/statement-langs.js';
import { decorateSamples } from '/shared/statement-samples.js';
import { makeTestRun, testsTable } from '/problemas/testrun.js';
import { expectPill, expectWant, expectGot, summaryText, validatorText, pendingLabel, tlMethodName } from '/problemas/readiness.js';
import { makeIssues } from '/problemas/issues.js';

const CONTEST = 'treino';
let MODE = 'new', ID = '', REPO = '', OWNER = '', EDITABLE = true, REPOS = [], loadedPublic = false;
let langPicker = null;                                       // restrição de linguagem de submissão por-problema
let enunEd = null, editEd = null;                            // enunciado (modo single) + resolução/editorial
// modo "separado" (Descrição/Entrada/Saída/Observações) é POR IDIOMA (pedido do Ribas, 15/09): o PT usa
// os mounts fixos do HTML (#enunModular); cada tradução ganha o seu bloco, criado ao separar.
let stmtModeOf = {};                                          // lang -> 'single' | 'modular' (ausente = single)
let modEds = {};                                              // lang -> {descricao, entrada, saida, observacoes} (CodeMirror)
let modBoxes = {};                                            // lang -> contêiner das 4 seções (pt = #enunModular)
let transSingle = {};                                         // lang -> mount do editor único da tradução
let TESTS_DIRS = [];                                         // nomes dos testes com entrada em diretório (renderTestsDirs)
let PENDING_EDITORIAL = '';                                  // editorial carregado, aplicado quando a aba Resolução abre
// TRADUÇÕES do enunciado/editorial (docs/enunciado.<lang>.md, docs/solucao.<lang>.md, docs/notes/<sample>.<lang>.md,
// titles{<lang>} no meta): TRANS[lang] = {title, enunciado_md, editorial_md, notes:{sampleN: md}}; a nota
// traduzida vive no DOM do exemplo (.exexpl-l[data-lang]) e é colhida no save; idioma removido vai como null.
let TRANS = {}; const TRANS_REMOVED = new Set();
let curStmtLang = 'pt', curEdLang = 'pt';                     // idioma ativo na aba Enunciado / Resolução
let transEd = {}, transEdEd = {};                             // lang -> CodeMirror (enunciado / editorial traduzidos)
let scrEntries = [];   // scripts/ (correção especial) — EDITÁVEL na sub-aba "⚙ correção" (Soluções & Correção) via `scripts_files` (round-trip completo: conteúdo/exec/symlink; binário preservado)
let SCR_TEMPLATES = null;   // cache de GET /problems/script-templates (carrega 1x)
let ISSUES = null;          // aba "🐞 Issues" (problemas/issues.js): a revisão da banca; issue aberta = não pronto
let TRUN = null;            // sub-aba "🧪 testar no juiz" (problemas/testrun.js): solução avulsa no juiz, fora do pacote
let COLLS = [];
let collFilter = { q: '', mine: false, manage: false, course: false };  // filtro dos chips de coleção
let CAN_CREATE = false;
let FMT = 'md';                       // formato do enunciado (md|org|tex) — preservado no save
let SCORE = { enabled: false, groups: [] };   // pontuação por grupos (espelho do DOM)
let VAL = { validated: 'na', calibrated: 'na' };   // estado p/ a barra de prontidão
let PSTAT = null;   // a linha deste problema no /problems/status?id= (ready/pending/sols/inputs)
let LASTVAL = null, LASTINFO = null, LASTCALIB = null;   // últimos dados de validação/calibração
let RUNNING = '';                                        // '', 'calibrate' ou 'publish' — em execução no juiz
let calibTimer = null, calibPollMs = 0, calibStart = 0, calibBusy = false;   // polling do resultado
let CALIB_LIVE = [];                                     // [{host,since,state}] EM VOO agora, do servidor
let SAVED_AT = 0;                                        // epoch do último Salvar (versão nova do pacote)
// REVISÃO do pacote que este editor carregou (source.rev). Vai como `base_rev` no Salvar e no envio de
// .tar: se outra pessoa (web ou CLI) mudou o problema depois, o servidor responde 409 `stale_rev` e a
// tela oferece recarregar ou salvar por cima — ninguém apaga o trabalho do outro sem saber.
let REV = '';
let JUDGES = [];                                          // juízes do registro (calibração direcionada)
const OPEN_LOGS = new Set();                              // hosts com "ver log" aberto (sobrevive ao re-render do polling)
const OPEN_SOLS = new Set();                              // soluções com a tabela de testes aberta (idem)
let LAST_RENDER_SIG = '';                                 // assinatura do painel: só reconstrói quando MUDA (não a cada poll)
const CALIB_SCROLL = {};                                  // scrollTop do log de cada juiz, p/ restaurar no re-render

const qs = () => new URLSearchParams(location.search);
const splitList = (s) => (s || '').split(',').map(x => x.trim()).filter(Boolean);
const $ = (id) => document.getElementById(id);
const setMsg = (t, cls) => { const m = $('msg'); m.textContent = t; m.className = 'small ' + (cls || ''); };
const b64ToUtf8 = (b) => { try { return new TextDecoder().decode(Uint8Array.from(atob(b), c => c.charCodeAt(0))); } catch { return ''; } };
// extensão de arquivo -> modo de realce (cobre todas as linguagens aceitas pelo juiz)
const EXT2CM = {
  py: 'python', cpp: 'cpp', cc: 'cpp', cxx: 'cpp', c: 'cpp', h: 'cpp', hpp: 'cpp', java: 'java',
  rs: 'rust', go: 'go', js: 'javascript', md: 'markdown', cs: 'csharp', hs: 'haskell',
  ml: 'ocaml', mli: 'ocaml', pas: 'pascal', p: 'pascal', pp: 'pascal', sh: 'shell', bash: 'shell',
  apl: 'apl', dyalog: 'apl', s: 'gas', asm: 'gas', pl: 'prolog', pro: 'prolog', swipl: 'prolog',
};
const cmFor = (fn) => EXT2CM[(String(fn).split('.').pop() || '').toLowerCase()] || '';
// seletor de linguagem do editor de soluções — uma entrada por linguagem aceita
const LANG_OPTS = [['', T('texto', 'text', 'texto')], ['cpp', 'C / C++'], ['python', 'Python'], ['java', 'Java'],
  ['csharp', 'C#'], ['go', 'Go'], ['rust', 'Rust'], ['haskell', 'Haskell'], ['ocaml', 'OCaml'],
  ['pascal', 'Pascal'], ['prolog', 'Prolog'], ['shell', 'Shell / Bash'], ['apl', 'APL'],
  ['gas', 'Assembly (MIPS / RISC-V)'], ['javascript', 'JavaScript'], ['markdown', 'Markdown']];
const SOL_CATS = [['good', T('good — deve ser ACEITA', 'good — must be ACCEPTED', 'good — debe ser ACEPTADA')], ['wrong', T('wrong — deve FALHAR', 'wrong — must FAIL', 'wrong — debe FALLAR')], ['slow', T('slow — estoura o TEMPO', 'slow — exceeds the TIME', 'slow — excede el TIEMPO')], ['pass', T('pass — aceitas (não calibram)', 'pass — accepted (do not calibrate)', 'pass — aceptadas (no calibran)')], ['upcoming', T('upcoming — em desenvolvimento', 'upcoming — in development', 'upcoming — en desarrollo')]];
const DEFNAME = { good: 'sol.cpp', wrong: 'wa.cpp', slow: 'slow.cpp', pass: 'alt.cpp', upcoming: 'wip.cpp' };
// selo com o resultado que cada categoria de solução deve obter no juiz
const SOL_BADGE = {
  good: ['sb-good', T('devem ser aceitas (Accepted) — definem o tempo-limite do problema', 'must be accepted (Accepted) — they define the problem time limit', 'deben ser aceptadas (Accepted) — definen el tiempo límite del problema')],
  wrong: ['sb-wrong', T('devem falhar (Wrong Answer ou erro de execução)', 'must fail (Wrong Answer or runtime error)', 'deben fallar (Wrong Answer o error de ejecución)')],
  slow: ['sb-slow', T('devem estourar o tempo (Time Limit Exceeded)', 'must exceed the time (Time Limit Exceeded)', 'deben exceder el tiempo (Time Limit Exceeded)')],
  pass: ['sb-pass', T('também são aceitas, mas não entram na calibração do tempo', 'also accepted, but do not enter time calibration', 'también son aceptadas, pero no entran en la calibración del tiempo')],
  upcoming: ['sb-upcoming', T('em desenvolvimento — o juiz não as executa', 'in development — the judge does not run them', 'en desarrollo — el juez no las ejecuta')],
};
// DERIVADO de SOL_CATS p/ nunca dessincronizar (a causa do bug que travava a página)
let solEditors = Object.fromEntries(SOL_CATS.map(([c]) => [c, []]));

// ---- conf (configurações do problema) -----------------------------------------------------
const confVal = (text, key) => { const e = key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'); const m = (text || '').match(new RegExp('^\\s*' + e + '\\s*=\\s*(.*)$', 'm')); return m ? m[1].trim().replace(/^"(.*)"$/, '$1').replace(/^'(.*)'$/, '$1') : null; };
// `top`: chave AUSENTE entra na 1ª linha, não na última — a regra do tl-checksum p/ as linhas que ficam FORA do
// carimbo (TLMETHOD): o resto do conf não muda um byte. O servidor ainda normaliza o fim do conf ao gravar (um \n
// final, lib/problems.sh nl1); conf de upload com outro final muda o carimbo uma vez, como qualquer edição.
function confUpsert(text, key, value, top) {
  const lines = (text || '').split('\n'), e = key.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), re = new RegExp('^\\s*' + e + '\\s*=');
  const idx = lines.findIndex(l => re.test(l));
  if (value === null || value === '') { if (idx >= 0) lines.splice(idx, 1); }
  // valor IGUAL ao da linha (aspas à parte) = a linha fica como está: `.05+1` virava `".05+1"` e `'2 + 0.1'` virava
  // `"2 + 0.1"` — outros bytes no conf = outro tl-checksum = recalibração a cada Salvar sem ter mexido (08/12/2026)
  else if (idx >= 0 && (confVal(lines[idx], key) || '').trim() === value) { /* intocada */ }
  else { const v = /[\s+]/.test(value) ? `"${value}"` : value, line = key + '=' + v; if (idx >= 0) lines[idx] = line; else if (top) lines.unshift(line); else lines.push(line); }
  return lines.join('\n').replace(/\n{3,}/g, '\n\n');
}
// FUNCTION_LANGS (docs/PACOTE.md, "Submissão de função"): as linguagens em que o aluno envia SÓ a função —
// o editor do aluno abre VAZIO nelas. Declarada pelo autor; o template de função a preenche ao ser aplicado.
const CF_TEXT = [['cf_memlimit', 'MEMLIMITMB'], ['cf_stack', 'STACKLIMITMB'], ['cf_calibrafactor', 'TLMOD[calibrafactor]'], ['cf_calibrationtl', 'CALIBRATIONTL'], ['cf_ulimit_u', 'ULIMITS[-u]'], ['cf_ulimit_f', 'ULIMITS[-f]'], ['cf_maxparallel', 'MAXPARALLELTESTS'], ['cf_cpuneeded', 'CPUNEEDED'], ['cf_fnlangs', 'FUNCTION_LANGS'],
  ['cf_kattis_a', 'KATTIS_AC_TO_TIME_LIMIT'], ['cf_kattis_b', 'KATTIS_TIME_LIMIT_TO_TLE'], ['cf_kattis_r', 'KATTIS_TIME_RESOLUTION'],
  ['cf_walltl', 'WALLTL']];
// [id, chave, DEFAULT quando AUSENTE, valores aceitos, no TOPO?] — escolha entre valores, no molde do CF_YN: só grava o
// que difere do default ou já estava no conf; valor fora da lista mostra o default (é o que o juiz faz).
// TLMETHOD (docs/PACOTE.md "Métodos de TL"): moj (o padrão) | kattis; entra no TOPO do conf (fora do tl-checksum).
// TLCLOCK ("Relógio do TL", 05/11/2026): wall (o padrão) | cpu; DENTRO do carimbo (mudar recalibra), no fim do conf.
const CF_SEL = [['cf_tlmethod', 'TLMETHOD', 'moj', ['moj', 'kattis'], true], ['cf_tlclock', 'TLCLOCK', 'wall', ['wall', 'cpu'], false]];
// os parâmetros do Kattis só aparecem com o método Kattis; o teto mínimo de parede, só com o relógio de CPU
function applyTlMethod() {
  if ($('cf_kattis_box')) $('cf_kattis_box').hidden = $('cf_tlmethod').value !== 'kattis';
  if ($('cf_walltl_box') && $('cf_tlclock')) $('cf_walltl_box').hidden = $('cf_tlclock').value !== 'cpu';
}
// [id, chave, DEFAULT quando a chave está AUSENTE] — TRI-ESTADO (24/09/2026): chave ausente = o default
// do juiz (ALLOWPARALLELTEST/TLERERUN ausentes = ligados; STOPWHEN/SAMENUMA ausentes = desligados). O
// checkbox mostra o efetivo, e salvar só ESCREVE a chave quando o valor difere do default ou quando ela
// já estava no conf — antes, qualquer clique na aba gravava TODOS os checkboxes como =y/=n explícitos
// (e um ALLOWPARALLELTEST ausente aparecia DESMARCADO, embora signifique ligado).
// TLUNIFIED (docs/PACOTE.md "TL único", 05/11/2026): o mesmo TL em toda linguagem; ausente = por linguagem.
const CF_YN = [['cf_tlunified', 'TLUNIFIED', 'n'], ['cf_allowparallel', 'ALLOWPARALLELTEST', 'y'], ['cf_tlererun', 'TLERERUN', 'y'], ['cf_stopwa', 'STOPWHEN_WA', 'n'], ['cf_stoptle', 'STOPWHEN_TLE', 'n'], ['cf_stopre', 'STOPWHEN_RE', 'n'], ['cf_samenuma', 'SAMENUMA', 'n']];
const CF_FLAG = [['cf_allowtle', 'ALLOWTLEDURINGCALIBRATION']];   // y ou ausente
// SAMPLE=no: o problema declara que NÃO tem exemplos (função, interativo, linguagem própria…) — o
// enunciado não mostra a caixa e não há exemplo p/ baixar; ausente = tem exemplos (sample*). A
// mesma regra do mojtools/statement-langs.sh (stmt_no_samples) — mexeu numa, mexa na outra.
const sampleOff = (text) => /^(no|n|nao|não|false|0)$/i.test((confVal(text, 'SAMPLE') || '').trim());
function applySampleMode() {
  const off = $('cf_nosample').checked;
  if ($('sampleOffNote')) $('sampleOffNote').hidden = !off;
}
const ynOf = (text, k, def) => { const v = (confVal(text, k) || '').trim().toLowerCase(); return v === 'y' || v === 'n' ? v : def; };
function confToFields(text) {
  CF_TEXT.forEach(([id, k]) => { $(id).value = confVal(text, k) || ''; });
  CF_YN.forEach(([id, k, def]) => { $(id).checked = ynOf(text, k, def) === 'y'; });
  CF_FLAG.forEach(([id, k]) => { $(id).checked = (confVal(text, k) || '').toLowerCase() === 'y'; });
  CF_SEL.forEach(([id, k, def, vals]) => { const v = (confVal(text, k) || '').trim().toLowerCase(); $(id).value = vals.includes(v) ? v : def; });
  applyTlMethod();
  $('cf_nosample').checked = sampleOff(text); applySampleMode();
  limitsWarn();
}
// Aviso AO VIVO da aba Limites: MEMLIMITMB e CPUNEEDED contra os juízes de hoje (judge_capacity, a MESMA regra
// do escalonador no servidor). Acima da máquina = nenhum juiz comporta, as submissões dariam Judge Error;
// acima de UM slot = cada teste ocupa mais slots e espera mais na fila. Incidente de 30/09/2026: 15 problemas
// com MEMLIMITMB=262144 (KB digitado no campo de MB) travaram uma lista, e nada avisava o autor.
// (JCAP mora AQUI, dentro do bloco de conf que o smoke-limits-tab.gjs.sh recorta e roda no gjs.)
let JCAP = null;    // judge_capacity do /problems/status: o que os juízes de hoje comportam
function limitsWarn() {
  const put = (id, list) => {
    const box = $(id); if (!box) return;
    box.textContent = '';
    list.forEach(([cls, text]) => box.append(el('div', { class: 'pill ' + cls, style: 'white-space:normal;margin-top:.4rem' }, text)));
  };
  const cap = JCAP, mem = [], cpu = [];
  if (cap && cap.judges > 0) {
    const m = parseInt(($('cf_memlimit').value || '').trim(), 10), k = parseInt(($('cf_cpuneeded').value || '').trim(), 10);
    if (m > 0 && cap.max_mem_mb > 0 && m > cap.max_mem_mb) {
      mem.push(['no', T(`MEMLIMITMB=${m} MB: nenhum juiz comporta (o maior aceita ~${cap.max_mem_mb} MB) — as submissões dariam Judge Error. A unidade é MB: 256 MB é 256, não 262144.`,
        `MEMLIMITMB=${m} MB: no judge can run it (the largest accepts ~${cap.max_mem_mb} MB) — submissions would get Judge Error. The unit is MB: 256 MB is 256, not 262144.`,
        `MEMLIMITMB=${m} MB: ningún juez lo soporta (el más grande acepta ~${cap.max_mem_mb} MB) — los envíos darían Judge Error. La unidad es MB: 256 MB es 256, no 262144.`)]);
    } else if (m > 0 && cap.slot_mem_mb > 0 && m > cap.slot_mem_mb) {
      const n = Math.ceil(Math.max(600, m + 64) / (cap.slot_mem_mb + 64));
      mem.push(['warn', T(`MEMLIMITMB=${m} MB passa do que um slot de juiz comporta (~${cap.slot_mem_mb} MB): cada teste vai ocupar ~${n} slots, e a submissão espera mais na fila.`,
        `MEMLIMITMB=${m} MB is more than one judge slot holds (~${cap.slot_mem_mb} MB): each test will take ~${n} slots, and submissions wait longer in the queue.`,
        `MEMLIMITMB=${m} MB supera lo que un slot de juez soporta (~${cap.slot_mem_mb} MB): cada prueba va a ocupar ~${n} slots, y el envío espera más en la cola.`)]);
    }
    if (k > 0 && cap.max_cpus > 0 && k > cap.max_cpus) {
      cpu.push(['no', T(`CPUNEEDED=${k}: nenhum juiz tem tantas CPUs (o maior tem ${cap.max_cpus}) — as submissões dariam Judge Error.`,
        `CPUNEEDED=${k}: no judge has that many CPUs (the largest has ${cap.max_cpus}) — submissions would get Judge Error.`,
        `CPUNEEDED=${k}: ningún juez tiene tantas CPUs (el más grande tiene ${cap.max_cpus}) — los envíos darían Judge Error.`)]);
    } else if (k > 0 && $('cf_samenuma') && $('cf_samenuma').checked && cap.max_node_cpus > 0 && k > cap.max_node_cpus) {
      cpu.push(['no', T(`CPUNEEDED=${k} com SAMENUMA: o maior nó NUMA de um juiz tem ${cap.max_node_cpus} CPUs — as submissões dariam Judge Error.`,
        `CPUNEEDED=${k} with SAMENUMA: the largest NUMA node of a judge has ${cap.max_node_cpus} CPUs — submissions would get Judge Error.`,
        `CPUNEEDED=${k} con SAMENUMA: el nodo NUMA más grande de un juez tiene ${cap.max_node_cpus} CPUs — los envíos darían Judge Error.`)]);
    }
  }
  // relógio de CPU num problema paralelo: o user+sys SOMA as threads (o validate-problem reprova o pacote)
  const kk = parseInt((($('cf_cpuneeded') || {}).value || '').trim(), 10);
  if (kk > 1 && $('cf_tlclock') && $('cf_tlclock').value === 'cpu') {
    cpu.push(['no', T(`TLCLOCK=cpu com CPUNEEDED=${kk}: no problema paralelo o tempo de CPU soma as threads — use o relógio de parede. O pacote é reprovado assim.`,
      `TLCLOCK=cpu with CPUNEEDED=${kk}: in a parallel problem CPU time adds up the threads — use the wall clock. The package fails validation like this.`,
      `TLCLOCK=cpu con CPUNEEDED=${kk}: en un problema paralelo el tiempo de CPU suma los hilos — usa el reloj de pared. El paquete no pasa la validación así.`)]);
  }
  put('cf_mem_warn', mem); put('cf_cpu_warn', cpu);
}
function syncConfFromFields() {
  let c = $('confRaw').value;
  CF_TEXT.forEach(([id, k]) => { c = confUpsert(c, k, $(id).value.trim()); });
  CF_YN.forEach(([id, k, def]) => {
    const v = $(id).checked ? 'y' : 'n', present = confVal(c, k) !== null;
    c = confUpsert(c, k, (v === def && !present) ? null : v);   // igual ao default e ausente: fica ausente
  });
  CF_FLAG.forEach(([id, k]) => { c = confUpsert(c, k, $(id).checked ? 'y' : null); });
  CF_SEL.forEach(([id, k, def, , top]) => {
    const v = $(id).value || def, present = confVal(c, k) !== null;
    c = confUpsert(c, k, (v === def && !present) ? null : v, top);
  });
  c = confUpsert(c, 'SAMPLE', $('cf_nosample').checked ? 'no' : null);
  $('confRaw').value = c; applySampleMode(); applyTlMethod();
}
const hiddenFile = (multiple) => { const i = el('input', { type: 'file' }); if (multiple) i.multiple = true; i.hidden = true; return i; };
function langSelect(value) { const s = el('select', { class: 'small' }); LANG_OPTS.forEach(([id, l]) => s.append(el('option', { value: id }, l))); s.value = value || ''; return s; }
const showNote = (html) => { const n = $('note'); n.style.display = ''; n.innerHTML = html; };

// ---- abas ---------------------------------------------------------------------------------
function setupTabs() {
  $('tabnav').addEventListener('click', (e) => { const b = e.target.closest('.tab'); if (b) showTab(b.dataset.tab); });
}
function showTab(name) {
  document.querySelectorAll('.tab').forEach(t => t.classList.toggle('on', t.dataset.tab === name));
  document.querySelectorAll('.tabpane').forEach(p => { p.hidden = (p.dataset.pane !== name); });
  if (name === 'resol') { ensureEditorial(); renderEdLangBar(); }   // editor da resolução é carregado ao abrir a aba
  if (name === 'hist') loadHistory();        // histórico git é carregado ao abrir a aba
  if (name === 'issues' && ISSUES) ISSUES.load();   // issues: carregadas ao abrir a aba
}

// ---- enunciado: um editor só (padrão) ou seções separadas (opt-in), em QUALQUER idioma ---------
// Template de problema NOVO: já vem com as seções esperadas pelo portão de validação.
const STMT_TEMPLATE = '(descreva o problema)\n\n## Entrada\n\n(descreva a entrada)\n\n## Saída\n\n(descreva a saída)\n\n## Observações\n\n(restrições e limites)\n';
// cabeçalhos que cada idioma escreve ao juntar (o validador aceita entrada|input e saída|salida|output)
const SEC_HEAD = { pt: { entrada: 'Entrada', saida: 'Saída', observacoes: 'Observações' },
                   en: { entrada: 'Input', saida: 'Output', observacoes: 'Notes' },
                   es: { entrada: 'Entrada', saida: 'Salida', observacoes: 'Observaciones' } };
const SEC_KEYS = ['descricao', 'entrada', 'saida', 'observacoes'];
const noAccent = (s) => String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '');
// divide um enunciado em {descrição, entrada, saída, observações} por cabeçalhos `## ` reconhecidos (pt/en/es)
function splitStatement(md) {
  md = String(md || '').replace(/^\s*%[^\n]*\n?/, '');     // remove "% Título" legado
  const sec = { descricao: [], entrada: [], saida: [], observacoes: [] };
  let cur = 'descricao';
  for (const line of md.split('\n')) {
    const m = line.match(/^#{1,3}\s+(.+?)\s*$/);
    if (m) {
      const t = noAccent(m[1]).toLowerCase();
      let k = null;
      if (/^(entrada|input)\b/.test(t)) k = 'entrada';
      else if (/^(saida|salida|output)\b/.test(t)) k = 'saida';
      else if (/^(observ|notas|restri|note|constraint)/.test(t)) k = 'observacoes';
      if (k) { cur = k; continue; }    // cabeçalho reconhecido troca de seção (descarta a linha do '##')
    }
    sec[cur].push(line);               // '##' não reconhecido fica onde está (nada se perde)
  }
  const j = (a) => a.join('\n').replace(/^\n+|\n+$/g, '');
  return { descricao: j(sec.descricao), entrada: j(sec.entrada), saida: j(sec.saida), observacoes: j(sec.observacoes) };
}
// recombina os 4 campos num enunciado canônico no idioma (omite seções vazias; SEM `% Título`)
function combineStatement(s, lang) {
  const H = SEC_HEAD[lang] || SEC_HEAD.pt; const p = [];
  if ((s.descricao || '').trim()) p.push(s.descricao.trim());
  if ((s.entrada || '').trim()) p.push(`## ${H.entrada}\n\n` + s.entrada.trim());
  if ((s.saida || '').trim()) p.push(`## ${H.saida}\n\n` + s.saida.trim());
  if ((s.observacoes || '').trim()) p.push(`## ${H.observacoes}\n\n` + s.observacoes.trim());
  return p.length ? p.join('\n\n') + '\n' : '';
}
const stmtModeOfLang = (l) => stmtModeOf[l] || 'single';
// enunciado atual de um idioma conforme o modo — fonte única p/ save, preview, árvore e prontidão
function statementOf(l) {
  if (stmtModeOfLang(l) === 'modular' && modEds[l]) {
    const e = modEds[l]; const s = {}; SEC_KEYS.forEach(k => { s[k] = e[k].getValue(); });
    return combineStatement(s, l);
  }
  if (l === 'pt') return enunEd ? enunEd.getValue() : '';
  return transEd[l] ? transEd[l].getValue() : (TRANS[l] ? TRANS[l].enunciado_md || '' : '');
}
const currentStatement = () => statementOf('pt');
const transStatement = (l) => statementOf(l);
// cria (uma vez) os 4 editores do idioma: PT nos mounts fixos do HTML; tradução num bloco próprio
async function ensureModular(l) {
  if (modEds[l]) return;
  let box; const mounts = {};
  if (l === 'pt') {
    box = $('enunModular');
    Object.assign(mounts, { descricao: $('descMount'), entrada: $('entMount'), saida: $('saiMount'), observacoes: $('obsMount') });
  } else {
    const H = SEC_HEAD[l] || SEC_HEAD.pt;
    const field = (k, label, sec) => { mounts[k] = el('div', { class: 'editor-mount' + (sec ? ' sec' : '') }); return el('div', { class: 'field' }, el('label', {}, label), mounts[k]); };
    box = el('div', {},
      field('descricao', T('Descrição', 'Description', 'Descripción')),
      field('entrada', T(`Entrada (vira ## ${H.entrada})`, `Input (becomes ## ${H.entrada})`, `Entrada (se convierte en ## ${H.entrada})`), true),
      field('saida', T(`Saída (vira ## ${H.saida})`, `Output (becomes ## ${H.saida})`, `Salida (se convierte en ## ${H.saida})`), true),
      field('observacoes', T(`Observações (vira ## ${H.observacoes}) — opcional`, `Notes (becomes ## ${H.observacoes}) — optional`, `Observaciones (se convierte en ## ${H.observacoes}) — opcional`), true));
    box.style.display = 'none';
    (transWrap(l) || $('transEdMounts')).append(box);
  }
  modBoxes[l] = box; modEds[l] = {};
  for (const k of SEC_KEYS) {
    modEds[l][k] = await createEditor(mounts[k], { doc: '', cm: 'markdown', images: k === 'descricao' });
    mounts[k].addEventListener('input', l === 'pt' ? updateReady : updatePkgInfo);
  }
}
// mostra o editor certo do idioma ativo (único × separado) e o rótulo do botão
function showStmtEditors() {
  const l = curStmtLang, mod = stmtModeOfLang(l) === 'modular', pt = l === 'pt';
  $('enunMount').style.display = (pt && !mod) ? '' : 'none';
  $('enunModular').style.display = (pt && mod) ? '' : 'none';
  if (!pt) {
    [...$('transEdMounts').children].forEach(d => { d.style.display = d.dataset.lang === l ? '' : 'none'; });
    if (transSingle[l]) transSingle[l].style.display = mod ? 'none' : '';
    if (modBoxes[l]) modBoxes[l].style.display = mod ? '' : 'none';
  }
  const btn = $('stmtToggle');
  if (btn) btn.textContent = mod ? T('⊟ Juntar num só', '⊟ Merge into one', '⊟ Unir en uno') : T('✂ Separar em seções', '✂ Split into sections', '✂ Separar en secciones');
}
async function toggleStmtMode() {
  const l = curStmtLang;
  if (l !== 'pt' && !transEd[l]) return;
  if (stmtModeOfLang(l) === 'single') {
    const s = splitStatement(statementOf(l));            // ainda único: lê o texto inteiro
    await ensureModular(l);
    SEC_KEYS.forEach(k => modEds[l][k].setValue(s[k]));
    stmtModeOf[l] = 'modular';
  } else {
    const md = statementOf(l);                            // ainda separado: combina os 4
    (l === 'pt' ? enunEd : transEd[l]).setValue(md);
    stmtModeOf[l] = 'single';
  }
  showStmtEditors(); updateReady(); updatePkgInfo();
}
async function ensureEditorial() {
  if (!editEd) editEd = await createEditor($('editMount'), { doc: PENDING_EDITORIAL || '', cm: 'markdown', images: true });
}

// ---- idiomas do enunciado (traduções) --------------------------------------------------------
const transLangs = () => STMT_LANGS.filter(l => l !== 'pt' && TRANS[l]);
function stmtChip(l, active, onclick, add) {
  const b = el('button', { type: 'button', class: 'stmt-chip' + (active ? ' active' : '') + (add ? ' add' : ''),
    title: add ? T('adicionar ', 'add ', 'agregar ') + stmtName(l) : stmtName(l), onclick }, (add ? '+ ' : '') + STMT_SHORT[l]);
  return b;
}
function renderStmtLangBar() {
  const bar = $('stmtLangBar'); if (!bar) return; bar.innerHTML = '';
  bar.append(stmtChip('pt', curStmtLang === 'pt', () => switchStmtLang('pt')));
  STMT_LANGS.filter(l => l !== 'pt').forEach(l => {
    if (TRANS[l]) bar.append(stmtChip(l, curStmtLang === l, () => switchStmtLang(l)));
    else bar.append(stmtChip(l, false, () => { addTransLang(l); switchStmtLang(l); }, true));
  });
}
function addTransLang(l) {
  if (TRANS[l]) return;
  TRANS[l] = { title: '', enunciado_md: '', editorial_md: '', notes: {} }; TRANS_REMOVED.delete(l);
  refreshExampleTrans(); renderEdLangBar(); updatePkgInfo();
}
function removeTransLang(l) {
  if (!TRANS[l]) return;
  if (!confirm(T(`Remover a tradução ${STMT_SHORT[l]} (enunciado, editorial, explicações e título)? Efetiva ao salvar.`, `Remove the ${STMT_SHORT[l]} translation (statement, editorial, explanations and title)? Applied on save.`, `¿Quitar la traducción ${STMT_SHORT[l]} (enunciado, editorial, explicaciones y título)? Se aplica al guardar.`))) return;
  delete TRANS[l]; TRANS_REMOVED.add(l);
  delete transEd[l]; delete transEdEd[l]; delete modEds[l]; delete modBoxes[l]; delete transSingle[l]; delete stmtModeOf[l];
  [...$('transEdMounts').children].forEach(d => { if (d.dataset.lang === l) d.remove(); });
  [...$('transEdEdMounts').children].forEach(d => { if (d.dataset.lang === l) d.remove(); });
  if (curEdLang === l) curEdLang = 'pt';
  switchStmtLang('pt'); refreshExampleTrans(); renderEdLangBar(); updatePkgInfo();
}
async function switchStmtLang(l) {
  if (l !== 'pt' && !TRANS[l]) l = 'pt';
  // guarda o título do idioma que sai (o campo é compartilhado)
  if (curStmtLang !== 'pt' && TRANS[curStmtLang]) TRANS[curStmtLang].title = $('transTitle').value;
  curStmtLang = l; renderStmtLangBar();
  const pt = l === 'pt';
  $('transMount').style.display = pt ? 'none' : '';
  $('transHint').style.display = pt ? 'none' : '';
  if (!pt) {
    $('transTitle').value = TRANS[l].title || '';
    $('transTitle').placeholder = $('ptitle').value || 'Hello World';
    if (!transEd[l]) {
      // um EMBRULHO por idioma (dataset.lang): dentro, o editor único e, ao separar, o bloco das 4 seções
      const wrap = el('div', {}); wrap.dataset.lang = l;
      const m = el('div', { class: 'editor-mount' }); m.style.height = '36rem'; m.style.minHeight = '36rem';
      wrap.append(m); $('transEdMounts').append(wrap); transSingle[l] = m;
      transEd[l] = await createEditor(m, { doc: TRANS[l].enunciado_md || '', cm: 'markdown', images: true });
      m.addEventListener('input', updatePkgInfo);
    }
  }
  showStmtEditors();
}
const transWrap = (l) => [...$('transEdMounts').children].find(d => d.dataset.lang === l) || null;
const transEditorial = (l) => (transEdEd[l] ? transEdEd[l].getValue() : (TRANS[l] ? TRANS[l].editorial_md || '' : ''));
// nota traduzida de cada exemplo: um textarea por idioma dentro do exemplo (aba Testes); a chave é
// a POSIÇÃO (sampleN), a mesma que o servidor dá aos exemplos ao salvar
function refreshExampleTrans() {
  const langs = transLangs();
  [...$('examples').querySelectorAll('.ex')].forEach((row, i) => {
    let box = row.querySelector('.exexpl-trans');
    if (!box) { box = el('div', { class: 'exexpl-trans' }); const btn = row.querySelector('button'); if (btn) btn.before(box); else row.append(box); }
    const have = {}; [...box.querySelectorAll('textarea.exexpl-l')].forEach(t => { have[t.dataset.lang] = t.value; });
    box.innerHTML = '';
    langs.forEach(l => {
      const initial = have[l] !== undefined ? have[l] : ((TRANS[l].notes || {})['sample' + (i + 1)] || '');
      const ta = el('textarea', { class: 'exexpl-l', placeholder: T('vazio = mostra a explicação em português', 'empty = shows the Portuguese explanation', 'vacío = muestra la explicación en portugués'), oninput: updatePkgInfo }, initial);
      ta.dataset.lang = l;
      box.append(el('div', {}, el('label', { class: 'small' }, T('explicação em ', 'explanation in ', 'explicación en ') + STMT_SHORT[l] + ' (' + stmtName(l) + ')'), ta));
    });
  });
}
function collectTransNotes(l) {
  const out = {};
  [...$('examples').querySelectorAll('.ex')].forEach((row, i) => {
    const ta = row.querySelector(`textarea.exexpl-l[data-lang="${l}"]`);
    if (ta && ta.value.trim()) out['sample' + (i + 1)] = ta.value;
  });
  return out;
}
const collectTranslations = () => {
  const out = {};
  transLangs().forEach(l => { out[l] = { title: (curStmtLang === l ? $('transTitle').value : TRANS[l].title || '').trim(),
    enunciado_md: transStatement(l), editorial_md: transEditorial(l), notes: collectTransNotes(l) }; });
  TRANS_REMOVED.forEach(l => { if (!TRANS[l]) out[l] = null; });
  return out;
};
// editorial por idioma (aba Resolução): PT = editMount; traduções = um mount por idioma. A barra é a
// MESMA do enunciado (pedido do Ribas, 24/09): PT + os idiomas que existem + "+ EN/+ ES" p/ os que
// faltam — adicionar aqui cria a tradução (addTransLang) sem exigir o enunciado traduzido; o servidor
// grava só docs/solucao.<l>.md. (Antes a barra só listava idiomas com enunciado e sumia sem eles.)
function renderEdLangBar() {
  const bar = $('edLangBar'); if (!bar) return; bar.innerHTML = '';
  if (curEdLang !== 'pt' && !TRANS[curEdLang]) curEdLang = 'pt';
  bar.append(stmtChip('pt', curEdLang === 'pt', () => switchEdLang('pt')));
  STMT_LANGS.filter(l => l !== 'pt').forEach(l => {
    if (TRANS[l]) bar.append(stmtChip(l, curEdLang === l, () => switchEdLang(l)));
    else bar.append(stmtChip(l, false, () => { addTransLang(l); switchEdLang(l); }, true));
  });
  const rm = $('edRemove');
  if (rm) {
    // style.display, não só `hidden`: o display do .btn vence o atributo e sobrava um botão vazio em PT
    rm.hidden = curEdLang === 'pt'; rm.style.display = rm.hidden ? 'none' : '';
    if (curEdLang !== 'pt') rm.textContent = T(`✕ remover o editorial em ${STMT_SHORT[curEdLang]}`, `✕ remove the ${STMT_SHORT[curEdLang]} editorial`, `✕ quitar el editorial en ${STMT_SHORT[curEdLang]}`);
  }
}
// esvazia SÓ o editorial do idioma ativo (enunciado, notas e título traduzidos ficam — apagar a tradução
// inteira é o "✕ remover este idioma" da aba Enunciado). Vazio = o servidor apaga docs/solucao.<l>.md.
function removeEdLang() {
  const l = curEdLang; if (l === 'pt' || !TRANS[l]) return;
  if (!confirm(T(`Apagar o editorial em ${STMT_SHORT[l]}? O enunciado traduzido fica. Efetiva ao salvar.`, `Delete the ${STMT_SHORT[l]} editorial? The translated statement stays. Applied on save.`, `¿Borrar el editorial en ${STMT_SHORT[l]}? El enunciado traducido se mantiene. Se aplica al guardar.`))) return;
  if (transEdEd[l]) transEdEd[l].setValue('');
  TRANS[l].editorial_md = '';
  updatePkgInfo();
}
async function switchEdLang(l) {
  if (l !== 'pt' && !TRANS[l]) l = 'pt';
  curEdLang = l; renderEdLangBar();
  $('editMount').style.display = l === 'pt' ? '' : 'none';
  [...$('transEdEdMounts').children].forEach(d => { d.style.display = d.dataset.lang === l ? '' : 'none'; });
  if (l === 'pt') return;
  if (!transEdEd[l]) {
    const m = el('div', { class: 'editor-mount' }); m.dataset.lang = l; $('transEdEdMounts').append(m);
    transEdEd[l] = await createEditor(m, { doc: TRANS[l].editorial_md || '', cm: 'markdown', images: true });
    m.addEventListener('input', updatePkgInfo);
  }
}
async function edPreview() {
  const btn = $('edPreview'); btn.disabled = true; setMsg(T('Renderizando…', 'Rendering…', 'Renderizando…'));
  try {
    const md = curEdLang === 'pt' ? (editEd ? editEd.getValue() : PENDING_EDITORIAL) : transEditorial(curEdLang);
    const pbody = { kind: 'editorial', markdown: md, lang: curEdLang };
    if (ID) pbody.id = ID;
    const j = await apiPost('/problems/preview', pbody, { contest: CONTEST, auth: true });
    const html = b64ToUtf8(j.html_b64 || ''); const pb = $('previewBody');
    try { const d = new DOMParser().parseFromString(html, 'text/html'); pb.innerHTML = d.body ? d.body.innerHTML : html; } catch { pb.innerHTML = html; }
    decorateSamples(pb);   // o preview é o HTML servido: os botões "Copiar" aparecem como para o aluno
    $('previewModal').style.display = ''; setMsg('');
  } catch (e) { setMsg((e instanceof ApiError ? e.message : T('Falha ao renderizar', 'Failed to render', 'Error al renderizar')), 'error'); }
  finally { btn.disabled = false; }
}

// ---- barra de prontidão -------------------------------------------------------------------
const scoreSum = () => SCORE.groups.reduce((s, g) => s + (g.weight || 0), 0);
function readyItems() {
  const hasEnun = !!currentStatement().trim();
  const nEx = $('examples').querySelectorAll('.ex').length;
  const nTs = $('tests').querySelectorAll('.ex').length + TESTS_DIRS.length;
  const nGood = (solEditors.good || []).length;
  const limOK = !!($('cf_memlimit').value.trim() || $('cf_calibrafactor').value.trim());
  const items = [
    { tab: 'enun', label: T('Enunciado', 'Statement', 'Enunciado'), s: hasEnun ? 'ok' : 'todo' },
    $('cf_nosample').checked
      ? { tab: 'limits', label: T('Sem exemplos (SAMPLE=no)', 'No samples (SAMPLE=no)', 'Sin ejemplos (SAMPLE=no)'), s: 'na' }
      : { tab: 'tests', label: T('Exemplos', 'Samples', 'Ejemplos'), s: nEx ? 'ok' : 'todo' },
    { tab: 'tests', label: T('Testes', 'Tests', 'Pruebas'), s: nTs ? 'ok' : 'todo' },
    { tab: 'sols', label: T('Solução good', 'good solution', 'Solución good'), s: nGood ? 'ok' : 'todo' },
  ];
  if (SCORE.enabled) items.push({ tab: 'tests', label: T('Pontuação', 'Scoring', 'Puntuación'), s: (SCORE.groups.length && scoreSum() > 0) ? 'ok' : 'todo' });
  items.push({ tab: 'limits', label: T('Limites', 'Limits', 'Límites'), s: limOK ? 'ok' : 'na' });
  // "Validado" enganava: é a conferência ESTÁTICA do pacote (arquivos, seções, testes emparelhados,
  // exemplos) — não roda solução nenhuma. Quem roda é a calibração: TL + Soluções + Entradas.
  items.push({ tab: 'pub', label: T('Pacote', 'Package', 'Paquete'), s: VAL.validated === 'todo' ? 'bad' : VAL.validated,
    title: T('Conferência estática do pacote: enunciado, exemplos, testes emparelhados, solução good presente. Não roda nada — quem roda as soluções é a calibração.',
             'Static check of the package: statement, samples, paired tests, good solution present. It runs nothing — calibration is what runs the solutions.',
             'Verificación estática del paquete: enunciado, ejemplos, pruebas emparejadas, solución good presente. No ejecuta nada — quien ejecuta las soluciones es la calibración.') });
  items.push({ tab: 'pub', label: T('Calibrado', 'Calibrated', 'Calibrado'), s: VAL.calibrated,
    title: T('Um juiz mediu o tempo-limite rodando as soluções good.', 'A judge measured the time limit by running the good solutions.', 'Un juez midió el tiempo límite ejecutando las soluciones good.') });
  items.push({ tab: 'pub', ...solsReady() });
  const inp = inputsReady(); if (inp) items.push({ tab: 'pub', ...inp });
  if (ID && PSTAT) {
    const ni = PSTAT.open_issues || 0;
    items.push({ tab: 'issues', label: ni ? T(`Issues (${ni} abertas)`, `Issues (${ni} open)`, `Issues (${ni} abiertas)`) : 'Issues', s: ni ? 'bad' : 'ok',
      title: T('Issues abertas precisam ser resolvidas (fechadas) para o problema ficar pronto.', 'Open issues must be resolved (closed) for the problem to be ready.', 'Las issues abiertas deben resolverse (cerrarse) para que el problema quede listo.') });
  }
  items.push({ tab: 'pub', label: T('Público', 'Public', 'Público'), s: loadedPublic ? 'ok' : 'na' });
  return items;
}
// relê a linha deste problema no Painel (pending/ready) — depois de mexer nas issues
async function refreshPstat() {
  if (!ID) return;
  try {
    const st = await apiGet('/problems/status?id=' + encodeURIComponent(ID), { contest: CONTEST, auth: true });
    PSTAT = (st.problems || []).find(p => p.id === ID) || PSTAT; updateReady();
  } catch { /* best-effort: a barra fica como estava */ }
}
// SOLUÇÕES × o que a categoria pede (o `sols` do /problems/status, calculado no servidor)
function solsReady() {
  const st = PSTAT && PSTAT.sols && PSTAT.sols.state;
  const title = T('Cada solução fez o que a categoria dela pede? (good/pass aceitas no tempo, slow estoura o tempo, wrong é reprovada) — conferido na calibração.',
                  'Did each solution do what its category requires? (good/pass accepted in time, slow exceeds the time, wrong is rejected) — checked by calibration.',
                  '¿Cada solución hizo lo que su categoría pide? (good/pass aceptadas a tiempo, slow excede el tiempo, wrong es rechazada) — verificado en la calibración.');
  const label = T('Soluções', 'Solutions', 'Soluciones');
  if (VAL.calibrated === 'run') return { label, s: 'run', title };
  if (st === 'ok' || st === 'note') return { label, s: 'ok', title };
  if (st === 'bad') return { label: label + ` (${PSTAT.sols.bad} ✗)`, s: 'bad', title };
  if (st === 'partial' || st === 'stale') return { label, s: 'todo', title: title + '\n' + pendingLabel('sols_unchecked') };
  return { label, s: 'na', title };
}
// ENTRADAS: o validador de entrada (scripts/validator.cpp) que a calibração rodou; sem validador = cinza
function inputsReady() {
  const i = PSTAT && PSTAT.inputs; if (!i) return null;
  const label = T('Entradas', 'Inputs', 'Entradas');
  const title = T('O validador de entrada (scripts/validator.cpp, testlib) aprovou todos os testes?', 'Did the input validator (scripts/validator.cpp, testlib) accept every test?', '¿El validador de entrada (scripts/validator.cpp, testlib) aprobó todas las pruebas?');
  if (i.state === 'ok') return { label, s: 'ok', title };
  if (i.state === 'invalid') return { label: label + ` (${i.invalid} ✗)`, s: 'bad', title };
  if (i.state === 'error') return { label, s: 'bad', title: validatorText(i) };
  if (i.state === 'none') return { label, s: 'na', title: validatorText(i) };
  return { label, s: 'na', title };
}
// o selo final: PRONTO ou a lista de pendências (as mesmas que a confirmação de publicar mostra)
function readySeal() {
  if (!ID || !PSTAT || !Array.isArray(PSTAT.pending)) return null;
  const p = PSTAT.pending;
  if (!p.length) return el('span', { class: 'rdy seal ok', title: T('Pacote conferido, calibrado, soluções e entradas conforme, sem issue aberta.', 'Package checked, calibrated, solutions and inputs as expected, no open issue.', 'Paquete verificado, calibrado, soluciones y entradas conformes, sin issue abierta.') },
    el('span', { class: 'dot' }), el('span', {}, T('✓ Pronto', '✓ Ready', '✓ Listo')));
  return el('span', { class: 'rdy seal todo', title: p.map(pendingLabel).join('\n') },
    el('span', { class: 'dot' }), el('span', {}, T(`${p.length} pendência${p.length === 1 ? '' : 's'}`, `${p.length} pending`, `${p.length} pendiente(s)`)));
}
function updateReady() {
  const box = $('ready'); if (!box) return;
  box.innerHTML = '';
  readyItems().forEach(it => box.append(el('span', { class: 'rdy ' + it.s, title: it.title || T('ir para a aba', 'go to the tab', 'ir a la pestaña'), onclick: () => showTab(it.tab) },
    el('span', { class: 'dot' }), el('span', {}, it.label))));
  const seal = readySeal(); if (seal) { seal.onclick = () => showTab('pub'); box.append(seal); }
  const nEx = $('examples').querySelectorAll('.ex').length, nTs = $('tests').querySelectorAll('.ex').length + TESTS_DIRS.length;
  $('tabTestsMini').textContent = (nEx + nTs) ? `(${nEx}+${nTs})` : '';
  const ns = SOL_CATS.reduce((a, [c]) => a + (solEditors[c] || []).length, 0);
  $('tabSolsMini').textContent = ns ? `(${ns})` : '';
  // CALIBRAR enquanto já há uma em voo: o servidor deduplica contra o que está na FILA, então o
  // clique não faria nada — o botão diz isso em vez de fingir que disparou. Quem SALVOU depois do
  // pedido continua podendo pedir (a que está rodando pegou a versão anterior).
  const cb = $('calibrate');
  if (cb) {
    const busy = calibRunning() && !savedSinceCalib();
    cb.disabled = !!busy;
    cb.title = busy ? T('Já há uma calibração deste problema em andamento — o resultado aparece sozinho.',
                        'A calibration of this problem is already running — the result shows up by itself.',
                        'Ya hay una calibración de este problema en curso — el resultado aparece solo.') : '';
  }
}
// salvou DEPOIS que a calibração em voo começou? então pedir outra é legítimo (é outra versão)
const savedSinceCalib = () => CALIB_LIVE.length > 0 && SAVED_AT > 0
  && SAVED_AT > Math.min(...CALIB_LIVE.map(c => c.since || 0));

// ---- exemplos (sample, aparecem no enunciado) --------------------------------------------
function exampleRow(input = '', output = '', explanation = '') {
  const row = el('div', { class: 'ex' },
    el('div', { class: 'grid2' },
      el('div', {}, el('label', { class: 'small' }, T('entrada', 'input', 'entrada')), el('textarea', { class: 'exin' }, input)),
      el('div', {}, el('label', { class: 'small' }, T('saída', 'output', 'salida')), el('textarea', { class: 'exout' }, output))),
    el('div', {}, el('label', { class: 'small' }, T('explicação (opcional, Markdown — aparece logo após o exemplo no enunciado)', 'explanation (optional, Markdown — appears right after the sample in the statement)', 'explicación (opcional, Markdown — aparece justo después del ejemplo en el enunciado)')),
      el('textarea', { class: 'exexpl', oninput: updateReady }, explanation)),
    el('button', { class: 'btn ghost', type: 'button', onclick: () => { row.remove(); updatePkgInfo(); } }, T('remover exemplo', 'remove sample', 'quitar ejemplo')));
  return row;
}
const addExample = (i = '', o = '', x = '') => { $('examples').append(exampleRow(i, o, x)); refreshExampleTrans(); updatePkgInfo(); };
const collectExamples = () => [...$('examples').querySelectorAll('.ex')].map(r => ({
  input: r.querySelector('.exin').value, output: r.querySelector('.exout').value,
  explanation: r.querySelector('.exexpl') ? r.querySelector('.exexpl').value : '' })).filter(e => e.input !== '' || e.output !== '');

// ---- pontuação por grupos (subtasks) ------------------------------------------------------
const groupKey = (s) => ((s || '').toLowerCase().replace(/[^a-z0-9]+/g, '') || 'g');
const escapeRe = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const globToRe = (g) => new RegExp('^' + g.split('*').map(escapeRe).join('.*') + '$');
// um grupo pode ter VÁRIOS globs separados por vírgula (ex.: "a_*, b_*"); casa se QUALQUER um bate
const splitGlobs = (g) => (g || '').split(',').map(s => s.trim()).filter(Boolean);
const matchGroups = (name) => SCORE.groups.filter(g => splitGlobs(g.glob).some(gl => globToRe(gl).test(name)));

function addGroupRow(g = { name: '', weight: '', glob: '' }) {
  const nameI = el('input', { type: 'text', value: g.name || '', placeholder: T('ex: facil', 'e.g. easy', 'ej: facil') });
  const wI = el('input', { type: 'text', value: (g.weight ?? '') + '', placeholder: '0' });
  const globI = el('input', { type: 'text', value: g.glob || '', placeholder: g.name ? groupKey(g.name) + '_*' : T('nome_*', 'name_*', 'nombre_*') });
  const tr = el('tr', {},
    el('td', {}, nameI), el('td', { class: 'w' }, wI), el('td', {}, globI),
    el('td', { class: 'act' }, el('a', { href: '#', onclick: (e) => { e.preventDefault(); tr.remove(); syncScore(); } }, '✕')));
  const onName = () => { globI.placeholder = (nameI.value.trim() ? groupKey(nameI.value) + '_*' : T('nome_*', 'name_*', 'nombre_*')); syncScore(); };
  nameI.addEventListener('input', onName); wI.addEventListener('input', syncScore); globI.addEventListener('input', syncScore);
  tr._get = () => ({ name: nameI.value.trim(), weight: parseInt(wI.value, 10) || 0, glob: globI.value.trim() || (nameI.value.trim() ? groupKey(nameI.value) + '_*' : '') });
  $('scoreGroups').append(tr);
  return tr;
}
const collectGroups = () => [...$('scoreGroups').querySelectorAll('tr')].map(tr => tr._get()).filter(g => g.name);
function syncScore() {
  SCORE.enabled = $('scoreEnabled').checked;
  SCORE.groups = collectGroups();
  $('scoreBox').style.display = SCORE.enabled ? '' : 'none';
  const tot = scoreSum();
  const t = $('scoreTotal');
  t.textContent = tot > 0 ? `${T('o problema vale', 'the problem is worth', 'el problema vale')} ${tot} ${T('ponto(s) no total', 'point(s) in total', 'punto(s) en total')}` : T('defina os pesos dos grupos', 'set the group weights', 'define los pesos de los grupos');
  t.className = 'small gtotal ' + (tot > 0 ? 'ok' : 'no');
  refreshTestGroupSelects(); updateReady(); updatePkgInfo();
}
function refreshTestGroupSelects() {
  const show = $('scoreEnabled').checked;
  [...$('tests').querySelectorAll('.ex')].forEach(row => {
    const gsel = row._gsel; if (!gsel) return;
    const cur = gsel.value || row._wantGroup || ''; row._wantGroup = '';
    gsel.innerHTML = '';
    gsel.append(el('option', { value: '' }, T('auto (pelo padrão)', 'auto (by pattern)', 'auto (por patrón)')));
    SCORE.groups.forEach(g => { if (g.name) gsel.append(el('option', { value: g.name }, g.name)); });
    gsel.value = SCORE.groups.some(g => g.name === cur) ? cur : '';
    if (row._gwrap) row._gwrap.style.display = show ? '' : 'none';
    updateTestHint(row);
  });
}
function updateTestHint(row) {
  const ghint = row._ghint, gsel = row._gsel; if (!ghint) return;
  if (!$('scoreEnabled').checked) { ghint.textContent = ''; return; }
  if (gsel.value) { ghint.textContent = T('(fixado)', '(fixed)', '(fijado)'); ghint.style.color = ''; return; }
  const m = matchGroups((row._nameI ? row._nameI.value : '').trim());
  if (m.length === 1) { ghint.textContent = '→ ' + m[0].name; ghint.style.color = '#7ee2a0'; }
  else if (m.length === 0) { ghint.textContent = T('⚠ sem grupo', '⚠ no group', '⚠ sin grupo'); ghint.style.color = '#ffd98a'; }
  else { ghint.textContent = T('⚠ casa ', '⚠ matches ', '⚠ coincide con ') + m.length + T(' grupos', ' groups', ' grupos'); ghint.style.color = '#ffd98a'; }
}

// ---- testes ocultos -----------------------------------------------------------------------
function testRow(name = '', input = '', output = '', group = '') {
  const nameI = el('input', { type: 'text', value: name, placeholder: T('nome', 'name', 'nombre'), style: 'max-width:11rem' });
  const inT = el('textarea', { class: 'tin' }, input), outT = el('textarea', { class: 'tout' }, output);
  const li = hiddenFile(false), lo = hiddenFile(false);
  const gsel = el('select', { class: 'tgroup small' });
  const ghint = el('span', { class: 'tghint small muted' });
  const gwrap = el('span', { class: 'tgwrap row', style: 'gap:.3rem;align-items:center;display:none' },
    el('span', { class: 'small muted' }, T('grupo:', 'group:', 'grupo:')), gsel, ghint);
  const row = el('div', { class: 'ex' },
    el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
      el('span', { class: 'small' }, T('teste', 'test', 'prueba')), nameI, gwrap,
      el('button', { class: 'btn ghost', type: 'button', onclick: () => { row.remove(); updatePkgInfo(); } }, T('remover', 'remove', 'quitar'))),
    el('div', { class: 'grid2' },
      el('div', {}, el('label', { class: 'small' }, T('entrada ', 'input ', 'entrada '), el('span', { class: 'linklike', style: 'cursor:pointer', onclick: () => li.click() }, T('(carregar)', '(load)', '(cargar)'))), inT),
      el('div', {}, el('label', { class: 'small' }, T('saída ', 'output ', 'salida '), el('span', { class: 'linklike', style: 'cursor:pointer', onclick: () => lo.click() }, T('(carregar)', '(load)', '(cargar)'))), outT)),
    li, lo);
  row._nameI = nameI; row._gsel = gsel; row._ghint = ghint; row._gwrap = gwrap; row._wantGroup = group;
  nameI.addEventListener('change', () => { updatePkgInfo(); updateTestHint(row); });
  nameI.addEventListener('input', () => updateTestHint(row));
  gsel.addEventListener('change', () => { updateTestHint(row); updateReady(); });
  li.addEventListener('change', async () => { if (li.files[0]) { inT.value = await li.files[0].text(); if (!nameI.value) nameI.value = li.files[0].name.replace(/\.[^.]*$/, ''); updatePkgInfo(); } });
  lo.addEventListener('change', async () => { if (lo.files[0]) outT.value = await lo.files[0].text(); });
  return row;
}
// teste OMITIDO (source com tests=meta): a linha nasce sem conteúdo, com o tamanho e um botão
// que busca só aquele teste (/problems/test). Enquanto não for carregado, o save NÃO o reenvia
// (fica marcado com _omitted) — o servidor preserva o que já está lá.
function omittedTestRow(t) {
  const kb = (n) => (n >= 1048576 ? (n / 1048576).toFixed(1) + ' MB' : Math.max(1, Math.round((n || 0) / 1024)) + ' KB');
  const row = el('div', { class: 'ex' });
  const btn = el('button', { class: 'btn ghost', type: 'button' }, T('carregar conteúdo', 'load content', 'cargar contenido'));
  row.append(el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
    el('span', { class: 'small' }, T('teste', 'test', 'prueba')),
    el('b', {}, t.name),
    el('span', { class: 'small muted' }, `${T('entrada', 'input', 'entrada')} ${kb(t.size_in)} · ${T('saída', 'output', 'salida')} ${kb(t.size_out)}`),
    btn));
  row._omitted = true; row._name = t.name; row._group = t.group || '';
  btn.addEventListener('click', async () => {
    btn.disabled = true; btn.textContent = T('carregando…', 'loading…', 'cargando…');
    try {
      const j = await apiGet('/problems/test?id=' + encodeURIComponent(ID) + '&name=' + encodeURIComponent(t.name),
        { contest: CONTEST, auth: true });
      const full = testRow(t.name, j.input || '', j.output || '', row._group);
      row.replaceWith(full); refreshTestGroupSelects(); updatePkgInfo();
    } catch (e) {
      btn.disabled = false; btn.textContent = T('falhou — tentar de novo', 'failed — retry', 'falló — reintentar');
      setMsg(T('Falha ao carregar o teste: ', 'Failed to load test: ', 'Error al cargar la prueba: ') + (e && e.message || e), 'error');
    }
  });
  return row;
}
// testes com a entrada em DIRETÓRIO (`tests_dirs` do source; tests/input/<nome>/ lido pelo run.sh do pacote): não viram
// texto, então não entram na lista — o servidor os preserva a cada Salvar e eles só mudam pelo envio do pacote (08/12/2026)
const renderTestsDirs = () => {
  const box = $('testsDirs'); if (!box) return;
  const n = TESTS_DIRS.length, names = TESTS_DIRS.join(', ');
  box.hidden = !n;
  box.textContent = n ? T(`${n} teste(s) com a entrada em DIRETÓRIO (${names}): o editor não os mostra nem os altera — são preservados ao salvar e só mudam pelo envio do pacote (moj upload).`,
    `${n} test(s) whose input is a DIRECTORY (${names}): the editor does not show or change them — they are kept when you save and only change by uploading the package (moj upload).`,
    `${n} prueba(s) con la entrada en un DIRECTORIO (${names}): el editor no las muestra ni las cambia — se conservan al guardar y solo cambian al subir el paquete (moj upload).`) : '';
};
const renderTests = (tests) => {
  $('tests').innerHTML = '';
  (tests || []).forEach(t => $('tests').append(t && t.omitted ? omittedTestRow(t) : testRow(t.name, t.input, t.output, t.group || '')));
  refreshTestGroupSelects();
};
const addTest = () => { $('tests').append(testRow()); refreshTestGroupSelects(); updatePkgInfo(); };
// testes NÃO carregados (omitidos) viram {name, keep:true} — o servidor mantém o conteúdo atual
// em vez de receber vazio (que apagaria o teste).
const collectTests = () => [...$('tests').querySelectorAll('.ex')].map(r => {
  if (r._omitted) {
    const o = { name: r._name, keep: true };
    if ($('scoreEnabled').checked && r._group) o.group = r._group;
    return o;
  }
  const o = { name: (r._nameI ? r._nameI.value : '').trim(), input: r.querySelector('.tin').value, output: r.querySelector('.tout').value };
  if ($('scoreEnabled').checked && r._gsel && r._gsel.value) o.group = r._gsel.value;
  return o;
}).filter(t => t.keep || t.input !== '' || t.output !== '');
async function loadTestPairs(files) {
  const map = {};
  for (const f of files) {
    const base = f.name.replace(/\.(in|out|txt|a|ans|sol)$/i, ''); const isOut = /\.(out|ans|a|sol)$/i.test(f.name);
    map[base] = map[base] || { name: base }; map[base][isOut ? 'output' : 'input'] = await f.text();
  }
  Object.values(map).forEach(t => $('tests').append(testRow(t.name, t.input || '', t.output || '')));
  refreshTestGroupSelects(); updatePkgInfo();
}

// ---- soluções: sub-abas por categoria + arquivos colapsáveis (editor criado sob demanda) --
let solTab = SOL_CATS[0][0];
function showSolCat(cat) {
  solTab = cat;
  document.querySelectorAll('.subtab').forEach(t => t.classList.toggle('on', t.dataset.cat === cat));
  document.querySelectorAll('.solpanel').forEach(p => { p.hidden = (p.dataset.cat !== cat); });
  if (cat === 'trun' && TRUN) TRUN.show();
}
function updateSolCounts() {
  SOL_CATS.forEach(([cat]) => { const e = $('solcount-' + cat); if (e) { const n = (solEditors[cat] || []).length; e.textContent = n ? String(n) : ''; } });
  const s = $('solcount-scr'); if (s) s.textContent = scrEntries.length ? String(scrEntries.length) : '';
}
async function toggleAllSols(cat, open) { for (const e of (solEditors[cat] || [])) await e.setOpen(open); }
async function renderSols(sols) {
  sols = sols || {}; solEditors = Object.fromEntries(SOL_CATS.map(([c]) => [c, []]));
  const wrap = $('solsWrap'); wrap.innerHTML = '';
  const nav = el('div', { class: 'subtabs' });
  SOL_CATS.forEach(([cat]) => {
    const [bcls] = SOL_BADGE[cat] || ['sb-pass', ''];
    nav.append(el('button', { class: 'subtab', type: 'button', 'data-cat': cat, onclick: () => showSolCat(cat) },
      el('span', { class: 'sol-badge ' + bcls }, cat), el('span', { class: 'subcount', id: 'solcount-' + cat })));
  });
  // sub-aba do MODO DE CORREÇÃO (correção especial, scripts/): mesmo mecanismo das categorias —
  // o painel (#scrPanel, data-cat="scr") vive FORA do wrap p/ sobreviver ao re-render
  nav.append(el('span', { class: 'subsep' }, '·'),
    el('button', { class: 'subtab', type: 'button', 'data-cat': 'scr', title: T('modo de correção: checker, comparador, interativo… (scripts/ do pacote)', 'grading mode: checker, comparator, interactive… (package scripts/)', 'modo de corrección: checker, comparador, interactivo… (scripts/ del paquete)'), onclick: () => showSolCat('scr') },
      el('span', { class: 'sol-badge sb-scr' }, T('⚙ correção', '⚙ grading', '⚙ corrección')), el('span', { class: 'subcount', id: 'solcount-scr' })),
    // sub-aba do TEST-RUN (solução avulsa no juiz, fora do pacote): painel #trunPanel, também fora do wrap
    el('button', { class: 'subtab', type: 'button', 'data-cat': 'trun', title: T('roda uma solução avulsa no juiz, fora do pacote (o moj testrun da CLI)', 'runs a loose solution on the judge, outside the package (the CLI moj testrun)', 'ejecuta una solución suelta en el juez, fuera del paquete (el moj testrun de la CLI)'), onclick: () => showSolCat('trun') },
      el('span', { class: 'sol-badge sb-scr' }, T('🧪 testar no juiz', '🧪 test on the judge', '🧪 probar en el juez'))));
  wrap.append(nav);
  for (const [cat] of SOL_CATS) {
    const [, btxt] = SOL_BADGE[cat] || ['', ''];
    const rows = el('div', { id: 'sol-' + cat });
    const fi = hiddenFile(true); fi.addEventListener('change', () => loadSolFiles(cat, fi.files));
    wrap.append(el('div', { class: 'solpanel', 'data-cat': cat, hidden: true },
      el('p', { class: 'small muted', style: 'margin:.2rem 0 .4rem' }, btxt),
      el('div', { class: 'row', style: 'gap:.4rem;flex-wrap:wrap;align-items:center;margin-bottom:.3rem' },
        el('button', { class: 'btn ghost', type: 'button', onclick: () => addSol(cat, DEFNAME[cat], '', true) }, T('+ arquivo', '+ file', '+ archivo')),
        el('button', { class: 'btn ghost', type: 'button', onclick: () => fi.click() }, T('⬆ enviar', '⬆ upload', '⬆ subir')), fi,
        el('span', { style: 'flex:1' }),
        el('button', { class: 'btn ghost', type: 'button', onclick: () => toggleAllSols(cat, true) }, T('abrir todos', 'open all', 'abrir todos')),
        el('button', { class: 'btn ghost', type: 'button', onclick: () => toggleAllSols(cat, false) }, T('fechar todos', 'close all', 'cerrar todos'))),
      rows));
    for (const s of (sols[cat] || [])) await addSol(cat, s.filename, s.code, false);
  }
  showSolCat(solTab); updateSolCounts(); updatePkgInfo();
}
async function addSol(cat, fn, code, expand) {
  const fnInput = el('input', { type: 'text', value: fn || DEFNAME[cat], style: 'max-width:14rem' });
  const langSel = langSelect(cmFor(fnInput.value));
  const mount = el('div', { class: 'editor-mount', style: 'display:none' });
  const expandBtn = el('button', { class: 'btn ghost small', type: 'button', title: T('abrir/fechar editor', 'open/close editor', 'abrir/cerrar editor') }, '▸');
  const entry = { code: code || '', ed: null, row: null, fnInput, langSel, mount };
  const ensureEd = async () => { if (!entry.ed) entry.ed = await createEditor(mount, { doc: entry.code, cm: langSel.value || null, tab: 'indent' }); };
  entry.setOpen = async (open) => { if (open) await ensureEd(); mount.style.display = open ? '' : 'none'; expandBtn.textContent = open ? '▾' : '▸'; };
  entry.get = () => ({ filename: fnInput.value.trim(), code: entry.ed ? entry.ed.getValue() : entry.code });
  expandBtn.onclick = () => entry.setOpen(mount.style.display === 'none');
  const remount = async () => { if (!entry.ed) return; const c = entry.ed.getValue(); mount.innerHTML = ''; entry.ed = null; entry.code = c; if (mount.style.display !== 'none') await ensureEd(); };
  langSel.addEventListener('change', remount);
  fnInput.addEventListener('change', () => { langSel.value = cmFor(fnInput.value); remount(); updatePkgInfo(); });
  const row = el('div', { class: 'solrow' },
    el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' }, expandBtn, el('span', { class: 'small muted' }, T('arquivo', 'file', 'archivo')), fnInput, langSel,
      el('button', { class: 'btn ghost', type: 'button', title: T('testar esta versão no juiz, sem salvar (sub-aba 🧪)', 'test this version on the judge, without saving (🧪 sub-tab)', 'probar esta versión en el juez, sin guardar (subpestaña 🧪)'),
        onclick: async () => { if (!TRUN) return; showSolCat('trun'); await TRUN.prefill(fnInput.value.trim(), entry.ed ? entry.ed.getValue() : entry.code); } }, '🧪'),
      el('button', { class: 'btn ghost', type: 'button', onclick: () => { row.remove(); solEditors[cat] = (solEditors[cat] || []).filter(x => x !== entry); updateSolCounts(); updatePkgInfo(); } }, T('remover', 'remove', 'quitar'))),
    mount);
  entry.row = row;
  $('sol-' + cat).append(row);
  (solEditors[cat] || (solEditors[cat] = [])).push(entry);
  if (expand) await entry.setOpen(true);
  updateSolCounts(); updatePkgInfo();
}
const loadSolFiles = async (cat, files) => { for (const f of files) await addSol(cat, f.name, await f.text(), false); showSolCat(cat); };
function collectSols() { const o = {}; for (const [cat] of SOL_CATS) o[cat] = (solEditors[cat] || []).map(x => x.get()).filter(s => s.filename); return o; }

// ---- correção especial (scripts/) — lista editável + templates ------------------------------
// Cada entrada espelha um item de `scripts_files`: {path,content_b64,exec} ou {path,symlink}.
// Texto ganha editor CodeMirror (lazy); binário (b64 que não é UTF-8) fica preservado sem editor.
const b64ToUtf8Strict = (b) => { try { return new TextDecoder('utf-8', { fatal: true }).decode(Uint8Array.from(atob(b || ''), c => c.charCodeAt(0))); } catch { return null; } };
function addScript(f, expand) {
  const isLink = !!f.symlink;
  const text = isLink ? null : b64ToUtf8Strict(f.content_b64 || '');
  const isBin = !isLink && text === null;
  const pathInput = el('input', { type: 'text', value: f.path || '', placeholder: T('ex: compare.sh · c/compile.sh', 'e.g. compare.sh · c/compile.sh', 'ej: compare.sh · c/compile.sh'), style: 'max-width:16rem' });
  const entry = { pathInput, symlink: f.symlink || null, b64: f.content_b64 || '', code: text || '', isBin, ed: null };
  let row;
  if (isLink) {
    row = el('div', { class: 'solrow' }, el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
      el('span', { class: 'small muted' }, '🔗'), pathInput, el('span', { class: 'small muted' }, '→ ' + f.symlink),
      el('button', { class: 'btn ghost', type: 'button', onclick: () => { row.remove(); scrEntries = scrEntries.filter(x => x !== entry); updateSolCounts(); updatePkgInfo(); } }, T('remover', 'remove', 'quitar'))));
  } else {
    const execCb = el('input', { type: 'checkbox' }); execCb.checked = !!f.exec;
    entry.execCb = execCb;
    const mount = el('div', { class: 'editor-mount', style: 'display:none' });
    const expandBtn = el('button', { class: 'btn ghost small', type: 'button', title: T('abrir/fechar editor', 'open/close editor', 'abrir/cerrar editor') }, '▸');
    const ensureEd = async () => { if (!entry.ed) entry.ed = await createEditor(mount, { doc: entry.code, cm: cmFor(pathInput.value) || 'shell',
      // shell/sem extensão (compile.sh com receita de Makefile, `<<-EOF`): Tab = \t de verdade; linguagem: indenta
      tab: (cmFor(pathInput.value) || 'shell') === 'shell' ? 'literal' : 'indent' }); };
    entry.setOpen = async (open) => { if (open) await ensureEd(); mount.style.display = open ? '' : 'none'; expandBtn.textContent = open ? '▾' : '▸'; };
    expandBtn.onclick = () => entry.setOpen(mount.style.display === 'none');
    if (isBin) { expandBtn.disabled = true; expandBtn.title = T('binário — preservado como está', 'binary — preserved as is', 'binario — preservado tal cual'); }
    row = el('div', { class: 'solrow' }, el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
      expandBtn, el('span', { class: 'small muted' }, T('arquivo', 'file', 'archivo')), pathInput,
      isBin ? el('span', { class: 'small muted' }, `${T('(binário, ', '(binary, ', '(binario, ')}${Math.round((entry.b64.length * 3) / 4)} bytes)`) : '',
      el('label', { class: 'row small', style: 'gap:.3rem' }, execCb, T('executável', 'executable', 'ejecutable')),
      el('button', { class: 'btn ghost', type: 'button', onclick: () => { row.remove(); scrEntries = scrEntries.filter(x => x !== entry); updateSolCounts(); updatePkgInfo(); } }, T('remover', 'remove', 'quitar'))),
      mount);
    if (expand) entry.setOpen(true);
  }
  entry.row = row;
  entry.get = () => {
    const p = pathInput.value.trim(); if (!p) return null;
    if (entry.symlink) return { path: p, symlink: entry.symlink };
    if (entry.isBin) return { path: p, content_b64: entry.b64, exec: entry.execCb.checked };
    return { path: p, content_b64: textToBase64(entry.ed ? entry.ed.getValue() : entry.code), exec: entry.execCb.checked };
  };
  pathInput.addEventListener('change', updatePkgInfo);
  $('scrRows').append(row);
  scrEntries.push(entry);
  updateSolCounts(); updatePkgInfo();
}
function renderScripts(files) { scrEntries = []; $('scrRows').innerHTML = ''; (files || []).forEach(f => addScript(f, false)); updateSolCounts(); }
const collectScripts = () => scrEntries.map(e => e.get()).filter(Boolean);
async function loadScriptTemplates() {
  if (SCR_TEMPLATES) return SCR_TEMPLATES;
  try {
    const j = await apiGet('/problems/script-templates', { contest: CONTEST, auth: true });
    SCR_TEMPLATES = j.templates || [];
  } catch { SCR_TEMPLATES = []; }
  const sel = $('scrTplSel');
  SCR_TEMPLATES.forEach(t => sel.append(el('option', { value: t.key }, t.name)));
  return SCR_TEMPLATES;
}
// slot de um path de scripts/: compare | compile | run | summary (ver docs/correcao-especial.md
// — os templates são ADITIVOS por slot: aplicar um template preenche o slot dele e PRESERVA
// os demais; dois do MESMO slot = o último vence naquele slot)
function slotOfPath(p) {
  if (p === 'compare.sh' || p === 'checker.cpp') return 'compare';
  if (p === 'validator.cpp') return 'validator';   // validador de ENTRADA: não julga, compõe com tudo
  if (p === 'summary.sh') return 'summary';
  if (/\/compile\.sh$/.test(p)) return 'compile';
  if (/\/(run|prep)\.sh$/.test(p) || !p.includes('/')) return 'run';   // symlink de lang = run
  return 'outro';
}
async function applyScriptTemplate() {
  const key = $('scrTplSel').value; if (!key) return;
  const t = (SCR_TEMPLATES || []).find(x => x.key === key); if (!t) return;
  const cur = collectScripts();
  const tplPaths = new Set((t.files || []).map(f => f.path));
  const kept = cur.filter(f => !tplPaths.has(f.path));
  const replaced = cur.filter(f => tplPaths.has(f.path));
  // conflito estrutural: interativo (slot run) × submissão-de-função (compile por-lang)
  const tplSlots = new Set(t.slots || []);
  const curSlots = new Set(cur.map(f => slotOfPath(f.path)));
  let msg = `${T('Adicionar o template "', 'Add template "', 'Agregar la plantilla "')}${t.name}"?\n`;
  msg += T(`• ${(t.files || []).length} arquivo(s) do template entram`, `• ${(t.files || []).length} template file(s) go in`, `• ${(t.files || []).length} archivo(s) de la plantilla entran`);
  if (replaced.length) msg += T(` (${replaced.length} substituem arquivos de mesmo nome)`, ` (${replaced.length} replace same-name files)`, ` (${replaced.length} reemplazan archivos del mismo nombre)`);
  msg += '\n';
  if (kept.length) msg += T(`• ${kept.length} arquivo(s) atuais FICAM (os slots compõem)\n`, `• ${kept.length} current file(s) STAY (slots compose)\n`, `• ${kept.length} archivo(s) actuales SE MANTIENEN (los slots componen)\n`);
  if ((tplSlots.has('run') && curSlots.has('compile')) || (tplSlots.has('compile') && curSlots.has('run'))) {
    msg += T('⚠ ATENÇÃO: interativo × submissão-de-função NÃO compõem (o interativo controla a execução por linguagem). Confira o resultado!\n',
             '⚠ WARNING: interactive × function-submission do NOT compose (interactive owns per-language execution). Review the result!\n',
             '⚠ ATENCIÓN: interactivo × envío-de-función NO componen (el interactivo controla la ejecución por lenguaje). ¡Revisa el resultado!\n');
  }
  if (!confirm(msg)) return;
  renderScripts([...kept, ...(t.files || [])]);
  // template de SUBMISSÃO DE FUNÇÃO: as linguagens com driver entram no FUNCTION_LANGS (aba Limites), em
  // união com o que já estava — é ela que faz o editor do aluno abrir vazio nessas linguagens
  if (t.function) {
    const canon = (l) => (l === 'py3' || l === 'py2' ? 'py' : l);
    const have = ($('cf_fnlangs').value || '').split(/[\s,]+/).filter(Boolean);
    const add = (t.files || []).map((f) => (/^([^/]+)\/compile\.sh$/.exec(f.path) || [])[1]).filter(Boolean).map(canon);
    $('cf_fnlangs').value = [...new Set([...have, ...add])].join(',');
    syncConfFromFields();
  }
  const hint = $('scrTplHint');
  hint.style.display = '';
  hint.textContent = (t.description ? t.description + ' ' : '') + (t.conf_hints ? '💡 ' + t.conf_hints : '');
  setMsg(T('Template ADICIONADO (os demais scripts ficaram) — revise e salve.', 'Template ADDED (other scripts kept) — review and save.', 'Plantilla AGREGADA (los demás scripts se mantuvieron) — revisa y guarda.'), '');
}
function clearScripts() {
  if (!scrEntries.length) return;
  if (!confirm(T(`Remover TODOS os ${scrEntries.length} arquivo(s) de scripts/ (todos os slots)?`, `Remove ALL ${scrEntries.length} scripts/ file(s) (every slot)?`, `¿Quitar TODOS los ${scrEntries.length} archivo(s) de scripts/ (todos los slots)?`))) return;
  renderScripts([]);
  setMsg(T('scripts/ limpo — salve para efetivar.', 'scripts/ cleared — save to apply.', 'scripts/ vaciado — guarda para aplicar.'), '');
}

// ---- árvore do pacote (clicável -> troca de aba e rola até a seção) ------------------------
function flash(t) {
  if (!t) return;
  const pane = t.closest('.tabpane'); if (pane) showTab(pane.dataset.pane);
  const sp = t.closest('.solpanel'); if (sp) showSolCat(sp.dataset.cat);
  t.scrollIntoView({ behavior: 'smooth', block: 'center' }); t.classList.add('flash'); setTimeout(() => t.classList.remove('flash'), 1200);
}
const ul = (...kids) => el('ul', {}, ...kids.filter(Boolean));
const leaf = (label, target, opener) => el('li', {}, el('a', { onclick: () => { if (opener) opener(); flash(target); } }, label));
const dirNode = (label, ...kids) => el('li', {}, el('span', { class: 'dir' }, label), ul(...kids.filter(Boolean)));
function buildTree() {
  const exRows = [...$('examples').querySelectorAll('.ex')], tsRows = [...$('tests').querySelectorAll('.ex')];
  const testKids = [];
  if (exRows.length) testKids.push(dirNode(T('exemplos/', 'samples/', 'ejemplos/'), ...exRows.map((r, i) => leaf('sample' + (i + 1), r))));
  if (tsRows.length) testKids.push(dirNode(T('ocultos/', 'hidden/', 'ocultos/'), ...tsRows.map(r => leaf(((r._nameI ? r._nameI.value : '') || T('teste', 'test', 'prueba')), r))));
  if (SCORE.enabled) testKids.push(leaf('score', $('scoreGroups'), () => showTab('tests')));
  const solKids = SOL_CATS.map(([c]) => (solEditors[c] || []).length ? dirNode(c + '/', ...solEditors[c].map(s => leaf(s.get().filename || T('(sem nome)', '(no name)', '(sin nombre)'), s.row))) : null).filter(Boolean);
  // scripts/ (correção especial) — editável na sub-aba ⚙ de Soluções & Correção; agrupa por subpasta
  let scrNode = null;
  const scrItems = scrEntries.map(e => ({ p: e.pathInput.value.trim(), row: e.row })).filter(x => x.p);
  if (scrItems.length) {
    const byDir = {}, rootFiles = [];
    for (const it of scrItems) {
      const i = it.p.indexOf('/');
      if (i < 0) rootFiles.push({ ...it, label: it.p });
      else (byDir[it.p.slice(0, i)] || (byDir[it.p.slice(0, i)] = [])).push({ ...it, label: it.p.slice(i + 1) });
    }
    const scrKids = [
      ...Object.keys(byDir).sort().map(dir => dirNode(dir + '/', ...byDir[dir].map(it => leaf(it.label, it.row)))),
      ...rootFiles.map(it => leaf(it.label, it.row)),
    ];
    scrNode = dirNode('scripts/', ...scrKids);
  }
  const docsKids = [leaf('enunciado.md', stmtModeOfLang('pt') === 'modular' ? $('descMount') : $('enunMount'), () => switchStmtLang('pt'))];
  transLangs().forEach(l => docsKids.push(leaf(`enunciado.${l}.md`, $('transMount'), () => { showTab('enun'); switchStmtLang(l); })));
  // notas: docs/notes/<sample>.md (PT) e <sample>.<lang>.md (traduzidas) — o formato de autoria (não há mais JSON)
  const noteKids = [];
  exRows.forEach((r, i) => {
    const ta = r.querySelector('.exexpl'); if (ta && ta.value.trim()) noteKids.push(leaf(`sample${i + 1}.md`, r, () => showTab('tests')));
    [...r.querySelectorAll('textarea.exexpl-l')].forEach(t => { if (t.value.trim()) noteKids.push(leaf(`sample${i + 1}.${t.dataset.lang}.md`, r, () => showTab('tests'))); });
  });
  if (noteKids.length) docsKids.push(dirNode('notes/', ...noteKids));
  if (editEd ? editEd.getValue().trim() : (PENDING_EDITORIAL || '').trim()) docsKids.push(leaf('solucao.md', $('editMount'), () => { showTab('resol'); switchEdLang('pt'); }));
  transLangs().forEach(l => { if (transEditorial(l).trim()) docsKids.push(leaf(`solucao.${l}.md`, $('transEdEdMounts'), () => { showTab('resol'); switchEdLang(l); })); });
  const tree = ul(
    dirNode('docs/', ...docsKids),
    leaf('conf', $('confRaw'), () => { const d = $('confRaw').closest('details'); if (d) d.open = true; }),
    leaf('author', $('pauthor')), leaf('tags', $('ptags')),
    testKids.length ? dirNode('tests/', ...testKids) : null,
    solKids.length ? dirNode('sols/', ...solKids) : null,
    scrNode);
  return el('div', {}, el('div', { class: 'dir' }, ($('prob').value || T('problema', 'problem', 'problema')) + '/'), tree);
}
function updatePkgInfo() {
  if (!$('pkgInfo')) return;
  const ex = $('examples').querySelectorAll('.ex').length, ts = $('tests').querySelectorAll('.ex').length + TESTS_DIRS.length;
  const sc = SOL_CATS.map(([c]) => `${c}:${(solEditors[c] || []).length}`).join(' · ');
  $('pkgInfo').textContent = `${ex} ${T('exemplo(s)', 'sample(s)', 'ejemplo(s)')} · ${ts} ${T('teste(s) oculto(s)', 'hidden test(s)', 'prueba(s) oculta(s)')} · ${T('soluções', 'solutions', 'soluciones')} ${sc}` + (SCORE.enabled ? ` · ${T('pontuação:', 'scoring:', 'puntuación:')} ${SCORE.groups.length} ${T('grupo(s)', 'group(s)', 'grupo(s)')}/${scoreSum()}p` : '');
  if ($('pkgTree')) { $('pkgTree').innerHTML = ''; $('pkgTree').append(buildTree()); }
  updateReady();
}

// ---- montagem / coleta --------------------------------------------------------------------
const selectedOrg = () => REPOS.find(r => r.repo === REPO) || null;
const orgIsPrivate = () => { const o = selectedOrg(); return !!(o && o.public_allowed === false); };
// dica sob o seletor de org: sem nenhuma org não dá p/ salvar; org privada não deixa publicar
function updateRepoHint() {
  const hint = $('repoHint'); if (!hint) return;
  if (!REPOS.length && MODE === 'new') {
    hint.style.display = ''; hint.className = 'small'; hint.style.color = '#ffd98a';
    hint.innerHTML = T('Você ainda não tem nenhuma <b>org</b>. O problema é salvo <b>dentro de uma org</b> — clique <b>“+ nova org”</b> ali do lado para criar a primeira (ex.: uma por disciplina ou competição). Só depois o botão <b>Salvar</b> funciona.', 'You have no <b>org</b> yet. The problem is saved <b>inside an org</b> — click <b>“+ new org”</b> on the side to create the first one (e.g. one per course or competition). Only then does the <b>Save</b> button work.', 'Todavía no tienes ninguna <b>org</b>. El problema se guarda <b>dentro de una org</b> — haz clic en <b>“+ nueva org”</b> al lado para crear la primera (ej.: una por asignatura o competencia). Solo entonces funciona el botón <b>Guardar</b>.');
  } else if (orgIsPrivate()) {
    hint.style.display = ''; hint.className = 'small'; hint.style.color = '#ffd98a';
    hint.innerHTML = T('🔒 A org <b>', '🔒 The org <b>', '🔒 La org <b>') + REPO + T('</b> é <b>privada</b> — problemas nela não podem ficar públicos (anti-vazamento de prova). Um admin da org libera em Gestão de Problemas › Orgs.', '</b> is <b>private</b> — problems in it cannot become public (exam anti-leak). An org admin unlocks it in Problem Management › Orgs.', '</b> es <b>privada</b> — los problemas en ella no pueden quedar públicos (anti-filtración de examen). Un admin de la org lo habilita en Gestión de Problemas › Orgs.');
  } else hint.style.display = 'none';
}
function fillRepoSelect() {
  const sel = $('repo'); sel.innerHTML = '';
  if (!REPOS.length && !REPO) sel.append(el('option', { value: '' }, T('— nenhuma org — clique "+ nova org"', '— no org — click "+ new org"', '— ninguna org — haz clic en "+ nueva org"')));
  REPOS.forEach(r => sel.append(el('option', { value: r.repo }, r.repo + (r.mine ? '' : T(' (compartilhado)', ' (shared)', ' (compartido)')))));
  if (REPO && !REPOS.some(r => r.repo === REPO)) sel.append(el('option', { value: REPO }, REPO));
  if (REPO) sel.value = REPO; else REPO = REPOS.length ? (sel.value || '') : '';
  // a org é o prefixo do id: imutável na edição (selo fixo). Só no modo "novo" dá p/ escolher/criar.
  const editing = MODE === 'edit';
  sel.disabled = editing;
  if ($('newdir')) $('newdir').style.display = editing ? 'none' : '';
  updateRepoHint();
}
async function renderForm(d) {
  $('ptitle').value = d.title || ''; $('pauthor').value = d.author || '';
  $('ptags').value = (d.tags || []).join(', '); $('pcolls').value = (d.collections || []).join(', ');
  // linguagens permitidas ([] = todas): checkbox-grid reusado do config de contest (mostra pddl
  // automaticamente pois itera LANGUAGES). Picker vazio no save = [] = irrestrito.
  langPicker = makeLangPicker(d.languages || []);
  $('plangs').innerHTML = ''; $('plangs').append(langPicker.el);
  // enunciado: volta sempre p/ o modo "um editor só" (em todo idioma); problema NOVO já vem com o
  // template de seções. Os editores PT das seções ficam (mounts fixos); os das traduções vão com o DOM.
  stmtModeOf = {}; Object.keys(modEds).forEach(l => { if (l !== 'pt') { delete modEds[l]; delete modBoxes[l]; } }); transSingle = {};
  $('enunMount').style.display = ''; $('enunModular').style.display = 'none';
  if ($('stmtToggle')) $('stmtToggle').textContent = T('✂ Separar em seções', '✂ Split into sections', '✂ Separar en secciones');
  if (modEds.pt) SEC_KEYS.forEach(k => modEds.pt[k].setValue(''));
  const initMd = (d.enunciado_md && d.enunciado_md.trim()) ? d.enunciado_md : (MODE === 'new' ? STMT_TEMPLATE : '');
  $('enunMount').innerHTML = '';
  enunEd = await createEditor($('enunMount'), { doc: initMd, cm: 'markdown', images: true });
  // resolução (editorial): guarda; o editor é criado ao abrir a aba (e atualizado se já existir)
  PENDING_EDITORIAL = d.editorial_md || '';
  renderScripts(d.scripts_files || []);
  $('editMount').innerHTML = ''; editEd = null;
  // traduções: o servidor manda translations{<lang>:{title,enunciado_md,editorial_md?,notes?}}
  TRANS = {}; TRANS_REMOVED.clear(); transEd = {}; transEdEd = {}; curStmtLang = 'pt'; curEdLang = 'pt';
  $('transEdMounts').innerHTML = ''; $('transEdEdMounts').innerHTML = '';
  Object.entries(d.translations || {}).forEach(([l, t]) => {
    if (!STMT_LANGS.includes(l) || l === 'pt' || !t) return;
    TRANS[l] = { title: t.title || '', enunciado_md: t.enunciado_md || '', editorial_md: t.editorial_md || '', notes: t.notes || {} };
  });
  $('examples').innerHTML = ''; (d.examples || []).forEach(e => $('examples').append(exampleRow(e.input, e.output, e.explanation)));
  if (!(d.examples || []).length) $('examples').append(exampleRow());
  refreshExampleTrans(); renderStmtLangBar(); switchStmtLang('pt'); renderEdLangBar();
  // pontuação (antes dos testes, p/ os seletores de grupo já terem opções)
  $('scoreGroups').innerHTML = '';
  const sc = d.score || { enabled: false, groups: [] };
  (sc.groups || []).forEach(g => addGroupRow(g));
  $('scoreEnabled').checked = !!sc.enabled;
  renderTests(d.tests || []);
  TESTS_DIRS = Array.isArray(d.tests_dirs) ? d.tests_dirs : []; renderTestsDirs();
  await renderSols(d.sols || { good: [{ filename: 'sol.py', code: '' }] });
  $('confRaw').value = d.conf_text || ''; confToFields($('confRaw').value);
  loadedPublic = !!d.public; renderPubState();
  FMT = (d.format === 'org' || d.format === 'tex') ? d.format : 'md';
  syncScore();
  renderCollChips(); renderCollManage(); updatePkgInfo();
  if (FMT !== 'md') showNote(`${T('Enunciado em <b>', 'Statement in <b>', 'Enunciado en <b>')}${FMT === 'org' ? 'Org-mode' : 'LaTeX'}${T('</b> — preservado ao salvar; a pré-visualização renderiza nesse formato.', '</b> — preserved on save; the preview renders in this format.', '</b> — preservado al guardar; la vista previa se renderiza en ese formato.')}`);
}
const collectFields = () => {
  const enabled = $('scoreEnabled').checked;
  return {
    title: $('ptitle').value.trim(), author: $('pauthor').value.trim(),
    tags: splitList($('ptags').value), collections: splitList($('pcolls').value),
    languages: langPicker ? langPicker.get() : [],
    enunciado_md: currentStatement(), enunciado_format: FMT, examples: collectExamples(),
    editorial_md: editEd ? editEd.getValue() : PENDING_EDITORIAL,
    ...((transLangs().length || TRANS_REMOVED.size) ? { translations: collectTranslations() } : {}),   // ausente = não mexe
    tests: collectTests(), sols: collectSols(), conf_text: $('confRaw').value,
    score: { enabled, groups: enabled ? collectGroups() : [] },
    scripts_files: collectScripts(),   // correção especial — substitui scripts/ inteiro (round-trip)
  };
};

async function preview() {
  const btn = $('preview'); btn.disabled = true; setMsg(T('Renderizando…', 'Rendering…', 'Renderizando…'));
  try {
    // id junto: o servidor semeia as IMAGENS de docs/ do pacote no render — `![](fig.png)`
    // aparece no preview igual ao servido (imagem colada é data:URI e nunca dependeu disso)
    // idioma ativo: texto, título e explicações traduzidas (ausente = a PT, como o servido faz)
    const l = curStmtLang; const exs = $('cf_nosample').checked ? [] : collectExamples();   // SAMPLE=no: o servido não tem exemplos
    if (l !== 'pt') { const nt = collectTransNotes(l); exs.forEach((e, i) => { if (nt['sample' + (i + 1)]) e.explanation = nt['sample' + (i + 1)]; }); }
    const pbody = l === 'pt'
      ? { enunciado_md: currentStatement(), enunciado_format: FMT, examples: exs, title: $('ptitle').value.trim(), lang: 'pt' }
      : { enunciado_md: transStatement(l), enunciado_format: 'md', examples: exs, title: ($('transTitle').value || $('ptitle').value).trim(), lang: l };
    if (ID) pbody.id = ID;
    const j = await apiPost('/problems/preview', pbody, { contest: CONTEST, auth: true });
    const html = b64ToUtf8(j.html_b64 || ''); const pb = $('previewBody');   // .statement-content (CSS unificado), não iframe
    try { const d = new DOMParser().parseFromString(html, 'text/html'); pb.innerHTML = d.body ? d.body.innerHTML : html; } catch { pb.innerHTML = html; }
    decorateSamples(pb);   // o preview é o HTML servido: os botões "Copiar" aparecem como para o aluno
    $('previewModal').style.display = ''; setMsg('');
  } catch (e) { setMsg((e instanceof ApiError ? e.message : T('Falha ao renderizar', 'Failed to render', 'Error al renderizar')), 'error'); }
  finally { btn.disabled = false; }
}

// ---- validação & calibração (painel + prontidão, best-effort) -----------------------------
// Devolve o /problems/calib que ESTA chamada buscou (null se falhou): quem compara antes × depois (o salvar, em
// recalibIfOutdated) usa ele, nunca o LASTCALIB global — um poll que saiu antes do save e voltou depois o sobrescreve.
async function loadValidation() {
  if (!ID) { VAL = { validated: 'na', calibrated: 'na' }; LASTVAL = LASTINFO = LASTCALIB = PSTAT = null; renderVal(); updateReady(); return null; }
  const g = (pfx) => apiGet(pfx + encodeURIComponent(ID), { contest: CONTEST, auth: true }).catch(() => null);
  const [val, info, calib, st] = await Promise.all([     // 4 GETs em paralelo (antes era sequencial)
    g('/problems/validation?id='), g('/problems/get?id='), g('/problems/calib?id='), g('/problems/status?id='),
  ]);
  // a linha deste problema no Painel: sols/inputs/pending/ready (a MESMA regra que o Painel e a CLI usam)
  if (st && Array.isArray(st.problems)) PSTAT = st.problems.find(p => p.id === ID) || PSTAT;
  if (st && st.judge_capacity) { JCAP = st.judge_capacity; limitsWarn(); }
  if (PSTAT && $('tabIssuesMini')) $('tabIssuesMini').textContent = PSTAT.open_issues ? `(${PSTAT.open_issues})` : '';
  // ERRO DE REDE NÃO APAGA A TELA: um 500/timeout num tick deixava LASTCALIB=null e os cartões dos
  // juízes SUMIAM até o tick seguinte (o `.catch(() => null)` acima é best-effort de propósito).
  if (val) LASTVAL = val;
  if (info) LASTINFO = info;
  if (calib) { LASTCALIB = calib; CALIB_LIVE = Array.isArray(calib.calibrating) ? calib.calibrating : []; }
  const nHosts = ((LASTCALIB && LASTCALIB.hosts) || []).length;
  // o SERVIDOR é quem sabe se ainda está calibrando; 'publish' segue até os checks chegarem
  if (RUNNING === 'calibrate' && !calibRunning()) RUNNING = '';
  if (RUNNING === 'publish' && LASTVAL && Array.isArray(LASTVAL.checks) && LASTVAL.checks.length && !calibRunning()) RUNNING = '';
  VAL.validated = (RUNNING === 'publish') ? 'run' : ((LASTVAL && Array.isArray(LASTVAL.checks) && LASTVAL.checks.length) ? (LASTVAL.ok ? 'ok' : 'todo') : 'na');
  VAL.calibrated = (RUNNING || calibRunning()) ? 'run' : (nHosts ? 'ok' : 'na');
  maybeRenderVal(); updateReady();   // só reconstrói o painel se algo mudou (não a cada poll)
  return calib;
}
// dispara Calibrar/Validar e fica buscando o resultado sozinho (a calibração roda no juiz).
//
// QUEM DIZ QUE ACABOU É O SERVIDOR (`/problems/calib`: `being_calibrated` + `calibrating[]`), nunca
// o relógio do cliente. Antes a parada era "20 ticks de 4 s" (80 s) + "algum juiz reportou um `at`
// maior", e isso errava de quatro jeitos ao mesmo tempo (relatos do José Leite e do Arthur Botelho,
// 21/09/2026): (1) calibração real leva MINUTOS — medi 3 a 7 min no acervo da Maratona —, então aos
// 80 s o aviso sumia e o polling parava PARA SEMPRE, sem re-arme; (2) a âncora `calibPrevMax` lia o
// LASTCALIB em memória, que é null enquanto o boot não terminou ⇒ o 1º tick achava "novo" o `at`
// ANTIGO e declarava pronto em 4 s — era literalmente "a mensagem aparece e some"; (3) com N juízes,
// o primeiro a reportar encerrava tudo; (4) calibração que termina SEM TL novo (good que falhou, o
// caso de quem está consertando solução) não mexia no `at` e NUNCA era detectada.
const calibRunning = () => CALIB_LIVE.length > 0;
const CALIB_CEIL_MS = 15 * 60 * 1000;   // teto honesto: acima do UPD_TTL do servidor nada fica em voo
function stopPolling() { if (calibTimer) { clearInterval(calibTimer); calibTimer = null; } }
function armPolling(ms) { stopPolling(); calibPollMs = ms; calibTimer = setInterval(pollTick, ms); }
// começa (ou mantém) o polling quando há algo em voo — inclusive ao ABRIR a página com uma
// calibração já rodando, que antes não aparecia em lugar nenhum
function ensurePolling() {
  if (!(RUNNING || calibRunning())) { stopPolling(); return; }
  if (!calibTimer) { calibStart = Date.now(); armPolling(4000); }
}
async function pollTick() {
  if (calibBusy) return;                    // SERIALIZADO: resposta velha não sobrescreve a nova
  calibBusy = true;
  const was = RUNNING || calibRunning();
  try { await loadValidation(); } catch { /* best-effort: a próxima volta tenta de novo */ }
  finally { calibBusy = false; }
  const now = RUNNING || calibRunning();
  if (was && !now) {                        // transição rodando -> parado = acabou de verdade
    stopPolling(); renderVal(); updateReady();
    setMsg(T('Calibração concluída ✓', 'Calibration finished ✓', 'Calibración terminada ✓'), 'v-ok');
    return;
  }
  if (!now) { stopPolling(); return; }
  const elapsed = Date.now() - calibStart;
  if (elapsed > CALIB_CEIL_MS) {            // não some em silêncio: diz onde olhar (e volta no foco)
    stopPolling();
    setMsg(T('Ainda calibrando depois de 15 min — acompanhe no Painel de problemas.',
             'Still calibrating after 15 min — follow it on the problems panel.',
             'Aún calibrando después de 15 min — sigue el progreso en el Panel de problemas.'), '');
    return;
  }
  if (elapsed > 60000 && calibPollMs === 4000) armPolling(8000);   // primeiro minuto rápido, depois calmo
}
function startPolling() { stopPolling(); calibStart = Date.now(); armPolling(4000); }
// aba em segundo plano AFUNILA o setInterval (~1/min): ao voltar, confere na hora e re-arma — era
// por isso que "às vezes funciona, às vezes não" dependia de a aba estar visível
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState !== 'visible' || !ID) return;
  loadValidation().then(() => { if (RUNNING || calibRunning()) { if (!calibTimer) { calibStart = Date.now(); armPolling(4000); } } });
});
const tlLine = (tl) => Object.entries(tl || {}).filter(([k]) => k !== 'default').map(([k, v]) => `${k}: ${v}s`).join(' · ');
// OS DOIS MÉTODOS DE TL (docs/PACOTE.md "Métodos de TL"): o do conf (`tl_method` do /problems/calib) vale; o outro
// fica ao lado, p/ o autor comparar antes de trocar (a troca não recalibra: os juízes medem os dois).
const curMethod = () => ((LASTCALIB && LASTCALIB.tl_method) === 'kattis' ? 'kattis' : 'moj');
const altMethod = () => (curMethod() === 'kattis' ? 'moj' : 'kattis');
const hostTl = (h, m) => ((m || curMethod()) === 'kattis' ? (h.tl_kattis || {}) : (h.tl || {}));
// abre o report.html (rico) de uma solução, gerado na calibração daquele juiz, numa nova aba
async function openCalibReport(host, name) {
  try {
    const r = await fetch('/api/v1/problems/calib-report?id=' + encodeURIComponent(ID) + '&host=' + encodeURIComponent(host) + '&name=' + encodeURIComponent(name),
      { headers: { Authorization: 'Bearer ' + getToken(CONTEST) } });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    openHtmlReport(await r.text());   // blob, nunca srcdoc — ver shared/submission-links.js
  } catch (e) { setMsg(T('Falha ao abrir o report: ', 'Failed to open the report: ', 'Error al abrir el report: ') + e.message, 'error'); }
}
// nome amigável das linguagens (as chaves de TL são códigos curtos do juiz: c, cpp, py, …)
const TL_LANG_NAME = { c: 'C', cpp: 'C++', cc: 'C++', cxx: 'C++', py: 'Python', python: 'Python',
  py3: T('Python 3 (legado)', 'Python 3 (legacy)', 'Python 3 (legado)'), py2: T('Python 2 (legado)', 'Python 2 (legacy)', 'Python 2 (legado)'),
  java: 'Java', pas: 'Pascal', pascal: 'Pascal', hs: 'Haskell', go: 'Go', rs: 'Rust', js: 'JavaScript',
  cs: 'C#', ml: 'OCaml', sh: 'Shell', bash: 'Shell', apl: 'APL', pl: 'Prolog', prolog: 'Prolog',
  asm: 'Assembly', gas: 'Assembly', default: T('default (demais)', 'default (others)', 'default (los demás)') };
const tlLangName = (k) => TL_LANG_NAME[k] || k;
const tlSecs = (v) => { if (v == null || v === '') return '—'; const n = +v; return (Number.isFinite(n) ? +n.toFixed(4) : v) + 's'; };
// calibração POR EXTENSO de um juiz (h.sols): solução a solução, teste a teste — o mesmo
// vetor do `moj calib` / `moj --json calib` (integração com ferramentas externas).
function solsBlock(h) {
  const sols = h.sols || [];
  if (!sols.length) return null;
  const box = el('div', { class: 'small', style: 'margin-top:.3rem' });
  sols.forEach(s => {
    const key = h.host + '|' + (s.category || '?') + '/' + (s.file || '?');
    const tests = s.tests || [];
    // o juízo é do SERVIDOR (lib/calib-expect.sh: código de cada teste × categoria × TL efetivo)
    const pill = expectPill(s.expect);
    const tdet = el('div', { style: 'display:' + (OPEN_SOLS.has(key) ? '' : 'none') });
    if (tests.length) tdet.append(testsTable(tests));   // o MESMO visual do test-run (problemas/testrun.js)
    else tdet.append(el('p', { class: 'muted', style: 'margin:.1rem 0 .3rem 1.2rem' }, T('sem testes registrados.', 'no recorded tests.', 'sin pruebas registradas.')));
    const lbl = (open) => (open ? T('ocultar testes', 'hide tests', 'ocultar pruebas') : T('testes', 'tests', 'pruebas')) + ' (' + tests.length + ')';
    const tg = el('a', { href: '#', onclick: (e) => {
      e.preventDefault();
      const open = !OPEN_SOLS.has(key);
      if (open) OPEN_SOLS.add(key); else OPEN_SOLS.delete(key);
      tdet.style.display = open ? '' : 'none'; tg.textContent = lbl(open);
    } }, lbl(OPEN_SOLS.has(key)));
    const repName = (s.category || '') + '-' + (s.file || '');
    const want = expectWant(s.category, s.expect), got = expectGot(s.expect);
    // o juízo pelo OUTRO método (expect_alt): o que aconteceria se o autor trocasse o TLMETHOD
    const ap = expectPill(s.expect_alt);
    const alt = ap ? el('span', { class: 'pill ' + ap.cls, style: 'opacity:.8', title: expectGot(s.expect_alt) || ap.title || '' },
      tlMethodName(altMethod()) + ' ' + ap.label) : null;
    box.append(el('div', { class: 'solrow' },
      pill ? el('span', { class: 'pill ' + pill.cls, title: pill.title || '' }, pill.label) : el('span', { class: 'muted' }, '•'),
      alt,
      el('b', {}, (s.category || '?') + '/' + (s.file || '?')),
      el('span', { class: 'muted' }, s.verdict || ''),
      // calibração incremental: o resultado veio do memo do juiz (medido antes, não nesta calibração)
      s.reused_at ? el('span', { class: 'pill', title: T('Resultado reaproveitado de uma calibração anterior neste juiz (nada mudou nesta solução). Medido em ',
        'Result reused from an earlier calibration on this judge (nothing changed in this solution). Measured on ',
        'Resultado reaprovechado de una calibración anterior en este juez (nada cambió en esta solución). Medido el ')
        + new Date(s.reused_at * 1000).toLocaleString() }, '♻ ' + T('reaproveitado', 'reused', 'reaprovechado')) : null,
      tg,
      (h.reports || []).includes(repName)
        ? el('a', { href: '#', style: 'white-space:nowrap', onclick: (e) => { e.preventDefault(); openCalibReport(h.host, repName); } }, '📄 report')
        : null,
      // o que a categoria pede × o que aconteceu, DENTRO da caixa da solução (quebra de linha no flex)
      (want || got) ? el('div', { class: 'solexp' },
        want ? el('div', {}, want) : null,
        got ? el('div', { class: s.expect && s.expect.state === 'ok' ? '' : 'got' }, T('obtido: ', 'got: ', 'obtenido: ') + got) : null) : null),
      tdet);
  });
  return box;
}
// VALIDADOR DE ENTRADA de um juiz (hosts[].validator): a linha de resumo + as entradas reprovadas com a
// mensagem da testlib (dobradas). null = o juiz não rodou validador (calibração rápida / mojtools velho).
function validatorBlock(h) {
  const v = h.validator; if (!v) return null;
  const bad = (v.tests || []).filter(t => t.code !== 'OK');
  const cls = v.state === 'ok' ? 'ok' : (v.state === 'none' ? '' : 'no');
  const line = el('div', { class: 'solrow' },
    cls ? el('span', { class: 'pill ' + cls }, v.state === 'ok' ? '✓' : '✗') : el('span', { class: 'muted' }, '•'),
    el('b', {}, T('Entradas', 'Inputs', 'Entradas')), el('span', { class: v.state === 'none' ? 'muted' : '' }, validatorText(v)));
  if (!bad.length) return el('div', { class: 'small', style: 'margin-top:.3rem' }, line);
  const tb = el('tbody', {});
  bad.forEach(t => tb.append(el('tr', {}, el('td', {}, t.name || ''), el('td', { class: 'bad' }, t.code || ''),
    el('td', { class: 'vmsg' }, t.msg || ''))));
  return el('div', { class: 'small', style: 'margin-top:.3rem' }, line,
    el('details', { style: 'margin-left:1.2rem' }, el('summary', {}, T('entradas reprovadas', 'rejected inputs', 'entradas rechazadas') + ` (${bad.length})`),
      el('table', { class: 'soltests' }, el('thead', {}, el('tr', {}, el('th', {}, T('teste', 'test', 'prueba')),
        el('th', {}, T('resultado', 'result', 'resultado')), el('th', {}, T('mensagem do validador', 'validator message', 'mensaje del validador')))), tb)));
}
// quadro-resumo: tempo-limite por linguagem em cada juiz; o "servido" (o que o aluno vê) em negrito
function tlSummaryTable(hosts, served) {
  const langs = [...new Set([...Object.keys(served || {}), ...hosts.flatMap(h => Object.keys(hostTl(h)))])];
  if (!langs.length) return null;
  langs.sort((a, b) => (a === 'default') - (b === 'default') || a.localeCompare(b));   // 'default' por último
  const cpuOf = {}; JUDGES.forEach(j => { cpuOf[j.host] = j.cpu; });
  const servedOf = (lang) => {
    if (served && served[lang] != null) return served[lang];
    const vals = hosts.map(h => +(hostTl(h)[lang])).filter(Number.isFinite);
    return vals.length ? Math.max(...vals) : null;   // ainda não indexado: usa o máx entre juízes
  };
  // o tempo-limite servido pelo OUTRO método (efetivo, com o override) — "se trocar"
  const altEff = ((LASTCALIB && LASTCALIB.time_limits_by_method) || {})[altMethod()];
  const altOf = (lang) => (altEff && altEff.effective && altEff.effective[lang] != null) ? altEff.effective[lang] : null;
  const thead = el('tr', {}, el('th', {}, T('linguagem', 'language', 'lenguaje')), el('th', { class: 'served' }, T('servido (aluno)', 'served (student)', 'servido (estudiante)')),
    altEff ? el('th', { title: T('O tempo-limite se você trocar o método no conf (sem recalibrar).', 'The time limit if you switch the method in the conf (no recalibration).', 'El tiempo límite si cambias el método en el conf (sin recalibrar).') },
      T('se ', 'if ', 'si ') + tlMethodName(altMethod())) : null,
    ...hosts.map(h => el('th', {}, h.host, cpuOf[h.host] ? el('div', { class: 'cpu' }, cpuOf[h.host]) : null)));
  // TLOVERRIDE no conf: a coluna "servido" deixa de ser a medição e passa a ser a decisão do
  // autor — então cada linha sobreposta leva o selo, com o calibrado no title.
  const ovr = (LASTINFO && LASTINFO.tl_override) || {};
  const ovrOf = (lang) => ovr[lang] != null ? ovr[lang] : (ovr.default != null ? ovr.default : null);
  // TLMOD[<lang>.sum|.mult] no conf: o juiz soma/multiplica por cima do calibrado (o servido já inclui); o
  // override, quando há, é final e vence o ajuste — então o selo do TLMOD só sai sem override na linha.
  const mods = (LASTINFO && LASTINFO.tl_mods) || {};
  const modOf = (lang) => {
    const a = (mods.sum || {})[lang], m = (mods.mult || {})[lang];
    return [a != null ? (a < 0 ? '−' + Math.abs(a) : '+' + a) + 's' : '', m != null ? '×' + m : ''].filter(Boolean).join(' ');
  };
  const body = langs.map(lang => el('tr', {},
    el('td', {}, tlLangName(lang)),
    el('td', { class: 'served' }, el('b', {}, tlSecs(servedOf(lang))),
      ovrOf(lang) != null
        ? (() => { const s = el('span', { class: 'pill warn', style: 'margin-left:.3rem' }, '⚡');
                   const cal = hosts.map(h => +((h.tl || {})[lang])).filter(Number.isFinite);
                   s.title = T('Definido por você no conf (TLOVERRIDE). Medido pela calibração: ',
                               'Set by you in the conf (TLOVERRIDE). Measured by calibration: ',
                               'Definido por ti en el conf (TLOVERRIDE). Medido por la calibración: ')
                             + (cal.length ? tlSecs(Math.max(...cal)) : '—');
                   return s; })()
        : modOf(lang)
          ? el('span', { class: 'pill', style: 'margin-left:.3rem',
              title: T(`Ajuste do conf (TLMOD[${lang}.sum|.mult]): o juiz soma/multiplica isto por cima do tempo calibrado — o servido já inclui.`,
                       `Conf adjustment (TLMOD[${lang}.sum|.mult]): the judge adds/multiplies this on top of the calibrated time — the served value already includes it.`,
                       `Ajuste del conf (TLMOD[${lang}.sum|.mult]): el juez suma/multiplica esto sobre el tiempo calibrado — el servido ya lo incluye.`) },
              modOf(lang))
          : null),
    altEff ? el('td', { class: 'muted' }, tlSecs(altOf(lang))) : null,
    ...hosts.map(h => el('td', {}, tlSecs(hostTl(h)[lang])))));
  return el('div', { class: 'tlsummary-wrap' },
    el('div', { class: 'small muted', style: 'margin:.3rem 0 .2rem' }, T('Resumo por linguagem, pelo método ', 'Summary per language, by the ', 'Resumen por lenguaje, por el método ')
      + tlMethodName(curMethod()) + T(' (o do conf) — em negrito o tempo-limite que o estudante vê no enunciado:', ' method (the one in the conf) — in bold the time limit the student sees in the statement:', ' (el del conf) — en negrita el tiempo límite que el estudiante ve en el enunciado:')
      // relógio do TL (TLCLOCK=cpu): os tempos medidos e o TL são de CPU (user+sys) — o painel diz isso de cara
      + ((LASTCALIB && LASTCALIB.tl_clock) === 'cpu'
        ? T(' Relógio de CPU (TLCLOCK=cpu): os tempos e o tempo-limite são de CPU (user+sys); a parede é só um teto maior.',
            ' CPU clock (TLCLOCK=cpu): the times and the time limit are CPU time (user+sys); the wall clock is only a larger ceiling.',
            ' Reloj de CPU (TLCLOCK=cpu): los tiempos y el tiempo límite son de CPU (user+sys); el reloj de pared es solo un techo mayor.')
        : '')),
    el('table', { class: 'tlsummary' }, el('thead', {}, thead), el('tbody', {}, ...body)));
}
// assinatura do que o painel mostra: só reconstrói quando MUDA — senão o polling (a cada 4s)
// destruía o DOM e o scroll do log "voltava pro topo" / o botão de fechar brigava com o re-render.
// "· judge-sp1, há 3 min" — de `calibrating[]` (fila + em execução, inclusive a dirigida)
const minsSince = (t) => Math.max(0, Math.floor((Date.now() / 1000 - (t || 0)) / 60));
function calibWhere() {
  if (!CALIB_LIVE.length) return '';
  const named = CALIB_LIVE.filter(c => c.host);
  const parts = (named.length ? named : CALIB_LIVE).map(c => {
    const m = c.since ? (T(', há ', ', ', ', hace ') + minsSince(c.since) + T(' min', ' min ago', ' min')) : '';
    if (!c.host) return T('na fila', 'queued', 'en cola') + m;
    return c.host + (c.state === 'queued' ? T(' (na fila)', ' (queued)', ' (en cola)') : '') + m;
  });
  return ' · ' + parts.join(' · ') + '.';
}
// SIMULAÇÃO DO TEMPO-LIMITE (o servidor calcula: lib/tl-sim.sh; o /problems/calib serve tl_sim + tl_suggest): com os
// tempos desta calibração, como o TL sairia em outras configurações (fator do MOJ; resolução do Kattis), que soluções
// sairiam com o veredicto errado em cada uma, e a sugestão de cada método. "Aplicar" só PREENCHE os campos da aba
// Limites (o mesmo caminho de editar à mão): salvar grava o conf, e o fator ou os parâmetros do Kattis novos mudam a
// versão do pacote — o editor pede a recalibração sozinho (recalibIfOutdated); o método sozinho não muda a versão.
// Fica FORA do trecho que o smoke-limits-tab recorta (confVal … hiddenFile).
const tlsimLine = (tl) => {
  const e = Object.entries(tl || {}).filter(([k]) => k !== 'default');
  return e.length ? e.map(([k, v]) => `${tlLangName(k)} ${tlSecs(v)}`).join(' · ') : 'default ' + tlSecs((tl || {}).default);
};
function tlsimApply(fields) {
  Object.entries(fields).forEach(([id, v]) => { const e = $(id); if (e) { e.value = String(v); e.dispatchEvent(new Event('change')); } });
  applyTlMethod();
  setMsg(T('Campos preenchidos na aba Limites. Salve para gravar o conf: com o fator ou os parâmetros do Kattis novos, o editor recalibra sozinho depois de salvar; trocar só o método não recalibra.',
           'Fields filled in on the Limits tab. Save to write the conf: with a new factor or new Kattis parameters, the editor recalibrates by itself after saving; changing only the method does not recalibrate.',
           'Campos completados en la pestaña Límites. Guarda para grabar el conf: con un factor nuevo o parámetros de Kattis nuevos, el editor recalibra solo después de guardar; cambiar solo el método no recalibra.'), '');
}
function tlsimTable(rows, head, label) {
  const tb = rows.map(r => el('tr', r.current ? { style: 'font-weight:600' } : {},
    el('td', {}, label(r), r.current ? el('span', { class: 'pill', style: 'margin-left:.3rem' }, T('atual', 'current', 'actual')) : null),
    el('td', {}, tlsimLine(r.tl)),
    el('td', {}, r.ok ? '✓' : '✗ ' + (r.fail || []).join(', '),
      (r.unmeasured || []).length ? el('span', { class: 'muted', title: T('O teste morreu no teto de tempo da calibração antes de decidir: a calibração não mediu o bastante para dizer.', 'The test died at the calibration time ceiling before it could decide: the calibration did not measure enough to tell.', 'La prueba murió en el techo de tiempo de la calibración antes de decidir: la calibración no midió lo suficiente para saberlo.') },
        ' · ' + T('não medido: ', 'not measured: ', 'no medido: ') + r.unmeasured.join(', ')) : null)));
  return el('div', { class: 'tlsummary-wrap' }, el('table', { class: 'tlsummary' },
    el('thead', {}, el('tr', {}, el('th', {}, head), el('th', {}, T('tempo-limite', 'time limit', 'tiempo límite')),
      el('th', {}, T('soluções com veredicto errado', 'solutions with the wrong verdict', 'soluciones con veredicto equivocado')))),
    el('tbody', {}, ...tb)));
}
function renderTlSim() {
  const box = $('cf_tlsim_box'); if (!box) return;
  box.innerHTML = '';
  const c = LASTCALIB, st = c && c.tl_sim_state;
  if (!st) return;                                    // servidor anterior à simulação: nada a mostrar
  box.append(el('h5', { style: 'margin:.8rem 0 .2rem' }, T('Simulação do tempo-limite', 'Time-limit simulation', 'Simulación del tiempo límite')));
  const note = (t) => el('p', { class: 'small muted', style: 'margin:.2rem 0' }, t);
  if (st === 'calibrating') { box.append(note(T('Disponível quando a calibração terminar.', 'Available when the calibration ends.', 'Disponible cuando termine la calibración.'))); return; }
  if (st === 'error') { box.append(note(T('A simulação não pôde ser calculada com os dados desta calibração.', 'The simulation could not be computed with the data of this calibration.', 'La simulación no se pudo calcular con los datos de esta calibración.'))); return; }
  if (st !== 'ok' || !c.tl_sim) { box.append(note(T('Calibre o problema para simular outras configurações com os tempos medidos.', 'Calibrate the problem to simulate other settings with the measured times.', 'Calibra el problema para simular otras configuraciones con los tiempos medidos.'))); return; }
  const sim = c.tl_sim, sg = c.tl_suggest || {};
  box.append(note(T('Com os tempos que a calibração mediu (juízes ', 'With the times the calibration measured (judges ', 'Con los tiempos que midió la calibración (jueces ') + (sim.hosts || []).join(', ')
    + T('), como o tempo-limite sairia em cada configuração e que soluções sairiam com o veredicto errado. Nada roda de novo.', '), how the time limit would come out in each setting and which solutions would get the wrong verdict. Nothing runs again.', '), cómo saldría el tiempo límite en cada configuración y qué soluciones tendrían el veredicto equivocado. Nada se ejecuta de nuevo.')));
  if ((sim.overrides || []).includes('default')) box.append(note(T('O TLOVERRIDE[default] do conf decide o tempo-limite de toda linguagem: nenhuma configuração abaixo muda o julgamento.', 'The conf TLOVERRIDE[default] sets the time limit of every language: no setting below changes the judging.', 'El TLOVERRIDE[default] del conf decide el tiempo límite de todo lenguaje: ninguna configuración de abajo cambia la evaluación.')));
  const btn = (fields) => el('button', { type: 'button', class: 'btn small', style: 'margin-left:.4rem', onclick: () => tlsimApply(fields) }, T('aplicar', 'apply', 'aplicar'));
  const sline = (...kids) => el('p', { class: 'small', style: 'margin:.25rem 0 .7rem' }, ...kids);
  // ---- MOJ ----
  box.append(el('b', { class: 'small' }, T('Método MOJ: fator × pior tempo + 0,02 s', 'MOJ method: factor × worst time + 0.02 s', 'Método MOJ: factor × peor tiempo + 0,02 s')));
  box.append(tlsimTable(sim.moj.rows || [], T('fator', 'factor', 'factor'), (r) => r.cf + '×'));
  const iv = sim.moj.interval || {}, sm = sg.moj || {};
  const ivTxt = iv.min == null ? '' : (iv.max == null ? T(`Fatores que deixam tudo certo: a partir de ${iv.min} (piso: ${iv.min_by}).`, `Factors that keep everything right: from ${iv.min} (floor: ${iv.min_by}).`, `Factores que dejan todo correcto: desde ${iv.min} (piso: ${iv.min_by}).`)
    : T(`Fatores que deixam tudo certo: de ${iv.min} até abaixo de ${iv.max} (piso: ${iv.min_by}; teto: ${iv.max_by}).`, `Factors that keep everything right: from ${iv.min} to below ${iv.max} (floor: ${iv.min_by}; ceiling: ${iv.max_by}).`, `Factores que dejan todo correcto: desde ${iv.min} hasta menos de ${iv.max} (piso: ${iv.min_by}; techo: ${iv.max_by}).`));
  if (sm.state === 'keep') box.append(sline(T(`Sugestão: manter o fator atual (${sm.cf}). `, `Suggestion: keep the current factor (${sm.cf}). `, `Sugerencia: mantener el factor actual (${sm.cf}). `) + ivTxt));
  else if (sm.state === 'change') box.append(sline(T(`Sugestão: fator ${sm.cf}`, `Suggestion: factor ${sm.cf}`, `Sugerencia: factor ${sm.cf}`)
    + (sm.why === 'default_valid' ? T(' (o padrão da plataforma). ', ' (the platform default). ', ' (el predeterminado de la plataforma). ') : '. ') + ivTxt, btn({ cf_calibrafactor: sm.cf, cf_tlmethod: 'moj' })));
  else if (sm.state === 'conflict') box.append(sline(T(`Nenhum fator deixa tudo certo: a ${sm.pass} precisa de mais tempo do que a ${sm.slow} gasta. Revise as duas soluções.`, `No factor keeps everything right: ${sm.pass} needs more time than ${sm.slow} takes. Review both solutions.`, `Ningún factor deja todo correcto: ${sm.pass} necesita más tiempo del que ${sm.slow} gasta. Revisa las dos soluciones.`)));
  else if (sm.why === 'no_constraints') box.append(sline(T('Sem soluções pass ou slow para conferir: o fator atual serve.', 'No pass or slow solutions to check: the current factor works.', 'Sin soluciones pass o slow para verificar: el factor actual sirve.')));
  // ---- Kattis ----
  const kp = sim.kattis || {}, sk = sg.kattis || {};
  box.append(el('b', { class: 'small' }, T(`Método Kattis: o menor múltiplo da resolução ≥ ${kp.a} × pior tempo (margem da lenta ${kp.b}×)`, `Kattis method: the smallest multiple of the resolution ≥ ${kp.a} × worst time (slow margin ${kp.b}×)`, `Método Kattis: el menor múltiplo de la resolución ≥ ${kp.a} × peor tiempo (margen de la lenta ${kp.b}×)`)));
  box.append(tlsimTable(kp.rows || [], T('resolução', 'resolution', 'resolución'), (r) => r.r + ' s'));
  const kf = { cf_kattis_a: sk.a, cf_kattis_b: sk.b, cf_kattis_r: sk.r, cf_tlmethod: 'kattis' };
  if (sk.state === 'keep') box.append(sline(T(`Sugestão: manter a resolução atual (${sk.r} s), a maior que deixa tudo certo.`, `Suggestion: keep the current resolution (${sk.r} s), the largest that keeps everything right.`, `Sugerencia: mantener la resolución actual (${sk.r} s), la mayor que deja todo correcto.`)));
  else if (sk.state === 'change' && sk.why === 'largest_r') box.append(sline(T(`Sugestão: resolução ${sk.r} s, a maior que deixa tudo certo.`, `Suggestion: resolution ${sk.r} s, the largest that keeps everything right.`, `Sugerencia: resolución ${sk.r} s, la mayor que deja todo correcto.`), btn(kf)));
  else if (sk.state === 'change' && sk.why === 'adjust_a') box.append(sline(T(`Nenhuma resolução serve com o multiplicador ${kp.a}. Sugestão: multiplicador ${sk.a} com a resolução ${sk.r} s.`, `No resolution works with the multiplier ${kp.a}. Suggestion: multiplier ${sk.a} with resolution ${sk.r} s.`, `Ninguna resolución sirve con el multiplicador ${kp.a}. Sugerencia: multiplicador ${sk.a} con la resolución ${sk.r} s.`), btn(kf)));
  else if (sk.state === 'change' && sk.why === 'adjust_b') box.append(sline(T(`Nem a resolução nem o multiplicador resolvem. Sugestão: margem da lenta ${sk.b}×.`, `Neither the resolution nor the multiplier solves it. Suggestion: slow margin ${sk.b}×.`, `Ni la resolución ni el multiplicador lo resuelven. Sugerencia: margen de la lenta ${sk.b}×.`), btn(kf)));
  else if (sk.state === 'conflict') box.append(sline(T(`Nenhuma combinação deixa tudo certo: a ${sk.pass} precisa de mais tempo do que a ${sk.slow} gasta, com a margem. Revise as duas soluções.`, `No combination keeps everything right: ${sk.pass} needs more time than ${sk.slow} takes, with the margin. Review both solutions.`, `Ninguna combinación deja todo correcto: ${sk.pass} necesita más tiempo del que ${sk.slow} gasta, con el margen. Revisa las dos soluciones.`)));
}
function valRenderSig() {
  const hosts = (LASTCALIB && LASTCALIB.hosts) || [];
  const checks = (LASTVAL && LASTVAL.checks) || [];
  const served = (LASTINFO && (LASTINFO.time_limits || LASTINFO.tl)) || {};
  return JSON.stringify({
    id: ID,   // o 1º Salvar dá o id e MOSTRA o cartão (#calibsec) — sem isto, nada mais mudava e ele seguia escondido
    run: RUNNING,
    live: CALIB_LIVE.map(c => `${c.host}|${c.state}|${minsSince(c.since)}`),
    checks: checks.map(c => `${c.name}:${c.ok}:${c.detail || ''}`),
    hosts: hosts.map(h => `${h.host}|${h.at}|${h.stale}|${(h.log || '').length}|${(h.reports || []).length}|${tlLine(h.tl)}|${tlLine(h.tl_kattis)}|${(h.sols || []).map(s => `${s.category}/${s.file}:${s.verdict}:${(s.tests || []).length}:${(s.expect || {}).why}:${(s.expect_alt || {}).why}`).join(',')}|${JSON.stringify(h.validator || null)}`),
    summary: JSON.stringify((LASTCALIB && LASTCALIB.summary) || null),
    summary_alt: JSON.stringify((LASTCALIB && LASTCALIB.summary_alt) || null),
    method: (LASTCALIB && LASTCALIB.tl_method) || '',
    clock: (LASTCALIB && LASTCALIB.tl_clock) || '',
    bym: JSON.stringify((LASTCALIB && LASTCALIB.time_limits_by_method) || null),
    sim: JSON.stringify(LASTCALIB ? [LASTCALIB.tl_sim_state || null, LASTCALIB.tl_sim || null, LASTCALIB.tl_suggest || null] : null),
    classes: JSON.stringify((LASTCALIB && LASTCALIB.classes) || null),
    served: Object.entries(served).map(([k, v]) => `${k}=${v}`),
    ovr: Object.entries((LASTINFO && LASTINFO.tl_override) || {}).map(([k, v]) => `${k}=${v}`),
    mods: JSON.stringify((LASTINFO && LASTINFO.tl_mods) || {}),
  });
}
function maybeRenderVal() { if (valRenderSig() !== LAST_RENDER_SIG) renderVal(); }   // re-render só quando algo muda
function renderVal() {
  renderTlSim();   // a caixa da simulação mora na aba Limites; renderiza junto com o painel de calibração
  const box = $('valpanel'); if (!box) return;
  box.querySelectorAll('.caliblog').forEach(p => { CALIB_SCROLL[p.dataset.host] = p.scrollTop; });   // preserva o scroll do log
  box.innerHTML = '';
  const val = LASTVAL, info = LASTINFO, calib = LASTCALIB;
  const hosts = (calib && calib.hosts) || [];
  const served = (info && (info.time_limits || info.tl)) || {};   // o que o aluno vê (json servido)
  const checks = (val && Array.isArray(val.checks)) ? val.checks : [];
  // o CARTÃO (#calibsec: o título e os juízes onde calibrar, no HTML) é de problema salvo; sem nada ainda, o painel
  // diz o que fazer (antes ele sumia, e a calibração direcionada morava no fim da aba, longe daqui)
  const sec = $('calibsec'); if (sec) sec.style.display = ID ? '' : 'none';
  if (!ID) { LAST_RENDER_SIG = valRenderSig(); return; }
  // o aviso conta ONDE e HÁ QUANTO TEMPO: uma calibração leva minutos, e "Calibrando no juiz…" sem
  // mais nada, por 7 min, é indistinguível de "travou" (relatos de 21/09/2026)
  if (RUNNING || calibRunning()) box.append(el('div', { class: 'running' }, el('span', { class: 'spin' }),
    el('span', {}, (RUNNING === 'publish' ? T('Validando e calibrando no juiz…', 'Validating and calibrating on the judge…', 'Validando y calibrando en el juez…') : T('Calibrando no juiz…', 'Calibrating on the judge…', 'Calibrando en el juez…'))
      + calibWhere() + T(' a página atualiza sozinha quando terminar.', ' the page updates itself when done.', ' la página se actualiza sola cuando termine.'))));
  // resultado do quality gate (botão Validar) — é do PACOTE: o "validado" antigo levava o autor a achar
  // que as soluções tinham sido conferidas (relato do Arthur Botelho, 22/09/2026)
  if (checks.length) {
    box.append(el('div', { class: 'small', style: 'margin:.3rem 0 0' }, el('b', {}, T('Pacote', 'Package', 'Paquete')), ' — ',
      T('conferência estática: enunciado, exemplos, testes com entrada e saída, solução good presente. Não roda solução nenhuma — quem roda é a calibração (abaixo).',
        'static check: statement, samples, tests with input and output, good solution present. It runs no solution — calibration does (below).',
        'verificación estática: enunciado, ejemplos, pruebas con entrada y salida, solución good presente. No ejecuta ninguna solución — quien la ejecuta es la calibración (abajo).')));
    const list = el('ul', { class: 'checks' });
    checks.forEach(c => list.append(el('li', {}, el('span', { class: 'pill ' + (c.ok ? 'ok' : 'no') }, c.ok ? 'ok' : T('falha', 'fail', 'falla')), ' ' + (c.name || '') + (c.detail ? (' — ' + c.detail) : ''))));
    box.append(list);
  }
  // por juiz: tempo-limite calibrado + quando + log (como cada solução se comportou)
  if (hosts.length) {
    const sum = tlSummaryTable(hosts, served);   // quadro-resumo por linguagem (antes dos cards de cada juiz)
    if (sum) box.append(sum);
    // JUÍZES IDÊNTICOS (a mesma classe de hardware) julgam com o MESMO tempo-limite: o maior entre eles, que o
    // servidor põe em cada job (`classes` do /problems/calib). As colunas por juiz seguem sendo a medição de cada um.
    ((calib && calib.classes) || []).filter(c => (c.hosts || []).length > 1).forEach(c => box.append(el('div', { class: 'small muted', style: 'margin:.2rem 0' },
      T('Juízes idênticos (', 'Identical judges (', 'Jueces idénticos (') + c.hosts.join(', ')
        + T(') julgam com o mesmo tempo-limite, o maior entre eles: ', ') judge with the same time limit, the largest among them: ', ') juzgan con el mismo tiempo límite, el mayor entre ellos: ')
        + tlsimLine(curMethod() === 'kattis' ? (c.effective_kattis || c.tl_kattis) : (c.effective || c.tl)))));
    // A calibração IGNORA o override de propósito (o calibreitor exporta MOJ_CALIBRATING=1: ali
    // se mede de verdade). Sem este aviso, o autor lê os tempos dos cartões abaixo e conclui que
    // o override não pegou — foi exatamente o relato que gerou esta tela.
    const ovrAll = (info && info.tl_override) || {};
    if (Object.keys(ovrAll).length) box.append(el('div', { class: 'warn small', style: 'margin:.4rem 0' },
      '⚡ ', el('b', {}, T('Tempo-limite definido por você no conf: ', 'Time limit set by you in the conf: ', 'Tiempo límite definido por ti en el conf: ')),
      Object.entries(ovrAll).map(([k, v]) => `${k}=${(+v).toFixed(3)}s`).join(' · '),
      el('div', { class: 'small' },
        T('É ele que o juiz cobra e que o estudante lê. Os tempos dos cartões abaixo são a MEDIÇÃO da calibração, que roda sem o override de propósito — servem para você ver a folga de cada solução.',
          'That is what the judge enforces and what the student reads. The times in the cards below are the calibration MEASUREMENT, which deliberately runs without the override — they show you the headroom of each solution.',
          'Es el que el juez exige y el que el estudiante lee. Los tiempos de las tarjetas de abajo son la MEDICIÓN de la calibración, que corre sin el override a propósito — sirven para que veas el margen de cada solución.'))));
    box.append(el('div', { class: 'small muted', style: 'margin:.5rem 0 .2rem' }, `${T('Calibrado em ', 'Calibrated on ', 'Calibrado el ')}${hosts.length} ${T('juiz(es) — abra "ver log" para o comportamento de cada solução:', 'judge(s) — open "view log" to see each solution behavior:', 'juez(es) — abre "ver log" para ver el comportamiento de cada solución:')}`));
    // SOLUÇÕES × o que a categoria pede, somado entre os juízes da versão atual (o mesmo número do Painel)
    const smt = summaryText(calib && calib.summary);
    if (smt) {
      const sm = calib.summary;
      box.append(el('div', { class: 'solsum ' + (sm.bad ? 'bad' : ((sm.missing || []).length ? 'todo' : 'ok')) },
        el('b', {}, T('Soluções: ', 'Solutions: ', 'Soluciones: ')), smt));
    }
    // o mesmo juízo pelo OUTRO método de TL: o que mudaria se o autor trocasse o TLMETHOD (sem recalibrar)
    const sma = summaryText(calib && calib.summary_alt);
    if (sma) box.append(el('div', { class: 'small muted', style: 'margin:.1rem 0 .3rem' },
      T('Se trocar para o método ', 'If you switch to the ', 'Si cambias al método ') + tlMethodName(altMethod())
        + T(': ', ' method: ', ': ') + sma));
    hosts.forEach(h => {
      const isOpen = OPEN_LOGS.has(h.host);
      const det = el('div', { style: 'margin-top:.3rem;display:' + (isOpen ? '' : 'none') });
      det.append(h.log ? el('pre', { class: 'caliblog', 'data-host': h.host }, h.log) : el('p', { class: 'small muted' }, T('sem log deste juiz ainda.', 'no log from this judge yet.', 'sin log de este juez todavía.')));
      const toggle = el('a', { href: '#', class: 'small', onclick: (e) => {
        e.preventDefault();
        const open = !OPEN_LOGS.has(h.host);
        if (open) OPEN_LOGS.add(h.host); else OPEN_LOGS.delete(h.host);
        det.style.display = open ? '' : 'none'; toggle.textContent = open ? T('ocultar log', 'hide log', 'ocultar log') : T('ver log', 'view log', 'ver log');
      } }, isOpen ? T('ocultar log', 'hide log', 'ocultar log') : T('ver log', 'view log', 'ver log'));
      const head = el('div', { class: 'row', style: 'gap:.5rem;align-items:center;flex-wrap:wrap' },
        el('b', {}, h.host), el('span', { class: 'small' }, tlMethodName(curMethod()) + ': ' + (tlLine(hostTl(h)) || T('sem TL', 'no TL', 'sin TL'))),
        el('span', { class: 'small muted' }, '· ' + tlMethodName(altMethod()) + ': ' + (tlLine(hostTl(h, altMethod())) || T('sem TL', 'no TL', 'sin TL'))),
        h.at ? el('span', { class: 'small muted' }, '· ' + fmtDate(h.at)) : null,
        el('span', { style: 'flex:1' }), toggle);
      // sols estruturado: solução a solução, teste a teste (cada linha já linka o seu report);
      // juiz antigo sem o vetor cai na lista de reports + log texto de sempre
      // juiz que calibrou OUTRA versão do pacote: não desenha a lista de soluções (ela é de antes da
      // última mexida — foi o que fez um autor ver solução removida ainda sendo julgada, 20/09/2026)
      let sols = solsBlock(h);
      if (h.stale) {
        head.append(el('span', { class: 'verdict v-warn', style: 'font-size:.72rem;padding:.1rem .45rem',
          title: T('Este juiz calibrou uma versão anterior do pacote — as soluções mudaram desde então.',
                   'This judge calibrated an earlier version of the package — the solutions changed since then.',
                   'Este juez calibró una versión anterior del paquete — las soluciones cambiaron desde entonces.') },
          T('desatualizado — recalibre', 'outdated — recalibrate', 'desactualizado — recalibra')));
        // a lista NÃO pode aparecer como se fosse a de agora (é de antes do último Salvar: foi assim
        // que um autor viu solução removida ainda sendo julgada, 20/09) — mas esconder tudo deixava a
        // tela vazia depois de cada Salvar, e o autor lendo "nenhum log atualiza" (relato de 21/09).
        // Fica DOBRADA e rotulada: quem quiser ver o que rodou antes, abre.
        if (sols) sols = el('details', { class: 'small', style: 'margin-top:.25rem;opacity:.75' },
          el('summary', {}, T('calibração da versão anterior', 'calibration of the previous version', 'calibración de la versión anterior')
            + (h.at ? (T(' · há ', ' · ', ' · hace ') + minsSince(h.at) + T(' min', ' min ago', ' min')) : '')), sols);
      }
      const reps = el('div', { class: 'small', style: 'margin-top:.25rem' });
      if (!sols && (h.reports || []).length) {
        reps.append(el('span', { class: 'muted' }, T('report por solução: ', 'report per solution: ', 'report por solución: ')));
        h.reports.forEach(rn => reps.append(el('a', { href: '#', style: 'margin-right:.7rem;white-space:nowrap', onclick: (e) => { e.preventDefault(); openCalibReport(h.host, rn); } }, '📄 ' + rn)));
      }
      box.append(el('div', { class: 'judgecard' }, head, sols, h.stale ? null : validatorBlock(h), reps, det));
    });
  } else if (!RUNNING && !calibRunning()) box.append(el('p', { class: 'small muted' }, checks.length
    ? T('Ainda não calibrado — clique “Calibrar” na barra de baixo ou calibre nos juízes marcados acima.',
        'Not calibrated yet — click “Calibrate” on the bottom bar or calibrate on the judges checked above.',
        'Todavía no calibrado — haz clic en “Calibrar” en la barra de abajo o calibra en los jueces marcados arriba.')
    : T('Ainda não validado nem calibrado — use “Validar” ou “Calibrar” na barra de baixo, ou calibre nos juízes marcados acima.',
        'Not validated or calibrated yet — use “Validate” or “Calibrate” on the bottom bar, or calibrate on the judges checked above.',
        'Todavía no validado ni calibrado — usa “Validar” o “Calibrar” en la barra de abajo, o calibra en los jueces marcados arriba.')));
  // sem juízes calibrados mas com TL servido (legado): mostra o tempo-limite usado na correção
  if (!hosts.length && Object.keys(served).length) box.append(el('div', { class: 'small', style: 'margin-top:.4rem' }, T('Tempo-limite usado na correção: ', 'Time limit used for grading: ', 'Tiempo límite usado en la corrección: ') + tlLine(served)));
  box.querySelectorAll('.caliblog').forEach(p => { if (CALIB_SCROLL[p.dataset.host]) p.scrollTop = CALIB_SCROLL[p.dataset.host]; });   // restaura o scroll
  LAST_RENDER_SIG = valRenderSig();
}

// ---- pacote: baixar / enviar tar ----------------------------------------------------------
async function download() {
  if (!ID) { setMsg(T('Salve o problema antes de baixar.', 'Save the problem before downloading.', 'Guarda el problema antes de descargar.'), 'error'); return; }
  try {
    const r = await fetch('/api/v1/problems/download?id=' + encodeURIComponent(ID), { headers: { Authorization: 'Bearer ' + getToken(CONTEST) } });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const blob = await r.blob(), a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = ID.split('#').pop() + '.tar.gz'; a.click(); URL.revokeObjectURL(a.href);
  } catch (e) { setMsg(T('Falha ao baixar: ', 'Failed to download: ', 'Error al descargar: ') + e.message, 'error'); }
}

// ---- 🕘 histórico git (log, diff -p, baixar versão, restaurar) ----------------------------
let HIST_LOADED = false;
function b64utf8(b64) { return new TextDecoder().decode(Uint8Array.from(atob(b64), c => c.charCodeAt(0))); }
function diffPre(text) {
  // coloração leve do patch: +verde, -vermelho, @@/headers em destaque — textContent sempre (seguro)
  const pre = el('pre', { class: 'caliblog' });
  for (const ln of text.split('\n')) {
    let color = '';
    if (ln.startsWith('+') && !ln.startsWith('+++')) color = 'color:#2e7d32';
    else if (ln.startsWith('-') && !ln.startsWith('---')) color = 'color:#c62828';
    else if (ln.startsWith('@@') || ln.startsWith('diff ') || ln.startsWith('commit ')) color = 'font-weight:bold';
    pre.append(el('span', color ? { style: color } : {}, ln + '\n'));
  }
  return pre;
}
async function downloadAt(sha) {
  try {
    const r = await fetch('/api/v1/problems/download?id=' + encodeURIComponent(ID) + '&sha=' + sha,
      { headers: { Authorization: 'Bearer ' + getToken(CONTEST) } });
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const blob = await r.blob(), a = document.createElement('a');
    a.href = URL.createObjectURL(blob); a.download = ID.split('#').pop() + '-' + sha.slice(0, 7) + '.tar.gz';
    a.click(); URL.revokeObjectURL(a.href);
  } catch (e) { setMsg(T('Falha ao baixar a versão: ', 'Failed to download version: ', 'Error al descargar la versión: ') + e.message, 'error'); }
}
async function restoreAt(sha) {
  const ok = confirm(T('Restaurar a versão ' + sha.slice(0, 7) + '?\nIsso cria um commit NOVO por cima (a história não é reescrita). O flag de público e as coleções atuais são preservados.',
    'Restore version ' + sha.slice(0, 7) + '?\nThis creates a NEW commit on top (history is not rewritten). Current public flag and collections are preserved.',
    '¿Restaurar la versión ' + sha.slice(0, 7) + '?\nEsto crea un commit NUEVO encima (la historia no se reescribe). Se conservan la marca de público y las colecciones actuales.'));
  if (!ok) return;
  try {
    const j = await apiPost('/problems/restore', { id: ID, sha, confirm: sha }, { contest: CONTEST, auth: true });
    setMsg(T('Versão restaurada ✓ (novo commit ', 'Version restored ✓ (new commit ', 'Versión restaurada ✓ (nuevo commit ') + (j.sha || '') + ')', 'ok');
    await loadSource(ID);
    await loadHistory(true);
  } catch (e) { setMsg(T('Falha ao restaurar: ', 'Failed to restore: ', 'Error al restaurar: ') + (e instanceof ApiError ? e.message : e), 'error'); }
}
async function loadHistory(force) {
  const box = $('histList'); if (!box) return;
  if (HIST_LOADED && !force) return;
  if (!ID) { box.innerHTML = ''; box.append(el('span', { class: 'muted' }, T('Salve o problema para ter histórico.', 'Save the problem to have history.', 'Guarda el problema para tener historial.'))); return; }
  box.innerHTML = ''; box.append(el('span', { class: 'muted' }, T('Carregando…', 'Loading…', 'Cargando…')));
  try {
    const j = await apiGet('/problems/history?id=' + encodeURIComponent(ID), { contest: CONTEST, auth: true });
    HIST_LOADED = true;
    box.innerHTML = '';
    const commits = j.commits || [];
    if (!commits.length) { box.append(el('span', { class: 'muted' }, T('Sem commits ainda.', 'No commits yet.', 'Sin commits todavía.'))); return; }
    commits.forEach((c, i) => {
      const stats = (c.files ? c.files + 'a ' : '') + (c.insertions ? '+' + c.insertions + ' ' : '') + (c.deletions ? '−' + c.deletions : '');
      const diffBox = el('div', {});
      let diffOpen = false, diffLoaded = false;
      const btnDiff = el('button', { class: 'btn ghost', type: 'button', style: 'font-size:.82em;padding:.1rem .5rem' }, T('Ver diff', 'View diff', 'Ver diff'));
      btnDiff.onclick = async () => {
        diffOpen = !diffOpen;
        if (diffOpen && !diffLoaded) {
          diffBox.append(el('span', { class: 'muted small' }, T('Carregando diff…', 'Loading diff…', 'Cargando diff…')));
          try {
            const d = await apiGet('/problems/history?id=' + encodeURIComponent(ID) + '&sha=' + c.sha, { contest: CONTEST, auth: true });
            diffBox.innerHTML = '';
            diffBox.append(diffPre(b64utf8(d.diff_b64 || '')));
            if (d.truncated) diffBox.append(el('div', { class: 'small muted' }, T('(diff truncado em 400 KB)', '(diff truncated at 400 KB)', '(diff truncado en 400 KB)')));
            diffLoaded = true;
          } catch (e) { diffBox.innerHTML = ''; diffBox.append(el('span', { class: 'muted' }, T('Falha ao carregar o diff: ', 'Failed to load diff: ', 'Error al cargar el diff: ') + e.message)); }
        }
        diffBox.hidden = !diffOpen;
        btnDiff.textContent = diffOpen ? T('Fechar diff', 'Close diff', 'Cerrar diff') : T('Ver diff', 'View diff', 'Ver diff');
      };
      const btnDl = el('button', { class: 'btn ghost', type: 'button', style: 'font-size:.82em;padding:.1rem .5rem' }, T('Baixar .tar.gz', 'Download .tar.gz', 'Descargar .tar.gz'));
      btnDl.onclick = () => downloadAt(c.sha);
      const row = el('div', { style: 'border-top:1px solid var(--line,#ddd);padding:.45rem 0' },
        el('div', {},
          el('code', { class: 'small' }, c.sha.slice(0, 7)), ' ',
          el('b', {}, c.subject || '—'), ' ',
          el('span', { class: 'small muted' }, (c.author || '?') + ' · ' + (c.at ? fmtDate(c.at) : '') + (stats ? ' · ' + stats : ''))),
        el('div', { style: 'margin:.25rem 0;display:flex;gap:.4rem;flex-wrap:wrap' },
          btnDiff, btnDl,
          i === 0 ? el('span', { class: 'small muted', style: 'align-self:center' }, T('(versão atual)', '(current version)', '(versión actual)'))
                  : (() => { const b = el('button', { class: 'btn ghost', type: 'button', style: 'font-size:.82em;padding:.1rem .5rem' }, T('Restaurar…', 'Restore…', 'Restaurar…')); b.onclick = () => restoreAt(c.sha); return b; })()),
        diffBox);
      diffBox.hidden = true;
      box.append(row);
    });
  } catch (e) {
    box.innerHTML = '';
    box.append(el('span', { class: 'muted' }, T('Falha ao carregar o histórico: ', 'Failed to load history: ', 'Error al cargar el historial: ') + (e instanceof ApiError ? e.message : e)));
  }
}
async function uploadTar(file) {
  if (!file) return;
  let body;
  if (ID) body = { id: ID, ...(REV ? { base_rev: REV } : {}) };
  else {
    const prob = $('prob').value.trim(); REPO = $('repo').value;
    if (!REPO || !/^[a-z0-9][a-z0-9._-]*$/.test(prob)) { setMsg(T('Para enviar um .tar novo, escolha o diretório e o nome do problema.', 'To upload a new .tar, choose the directory and the problem name.', 'Para subir un .tar nuevo, elige el directorio y el nombre del problema.'), 'error'); return; }
    body = { repo: REPO, prob };
  }
  setMsg(T('Enviando pacote…', 'Uploading package…', 'Subiendo paquete…'));
  // o envio SUBSTITUI o pacote: como no Salvar, o painel relê o servidor (o loadSource não relia — ficava a
  // calibração de antes até recarregar a página) e, se o problema já era calibrado e a versão mudou, recalibra
  const prev = ID ? calibSnapshot() : null;
  const done = T('Pacote enviado e recarregado ✓', 'Package uploaded and reloaded ✓', 'Paquete subido y recargado ✓');
  const after = () => loadValidation().then((cal) => recalibIfOutdated(prev, cal, done)).then(ensurePolling, () => {});
  try { body.tar_b64 = await fileToBase64(file); }
  catch (e) { setMsg(T('Falha ao ler o arquivo', 'Failed to read the file', 'Error al leer el archivo'), 'error'); return; }
  await sendUpload(body, done, after);
}
// sendUpload — o POST do envio e os dois 409 que pedem uma decisão de quem envia: `stale_rev` (alguém mudou o problema
// depois que você o abriu → "enviar por cima" = force) e `dir_tests_dropped` (o pacote não traz testes com a entrada em
// DIRETÓRIO que o problema tem — o clone da CLI não os traz — e o envio os APAGARIA → confirmar = drop_dir_tests)
async function sendUpload(b, done, after) {
  try {
    const j = await apiPost('/problems/upload', b, { contest: CONTEST, auth: true });
    ID = j.id; MODE = 'edit'; history.replaceState({}, '', '?id=' + encodeURIComponent(ID));
    $('prob').disabled = true; $('title').textContent = T('Editar: ', 'Edit: ', 'Editar: ') + ID;
    await loadSource(ID); HIST_LOADED = false; setMsg(done, 'v-ok'); after();
  } catch (e) {
    if (e instanceof ApiError && e.code === 'dir_tests_dropped' && !b.drop_dir_tests) {
      const names = Array.isArray(e.data && e.data.dropped) ? e.data.dropped : [];
      const n = (e.data && e.data.count) || names.length;
      const list = names.slice(0, 8).join(', ') + (n > 8 ? ', …' : '');
      if (confirm(T(`O pacote enviado não traz ${n} teste(s) com a entrada em diretório que o problema tem:\n\n${list}\n\nEnviar assim APAGA esses testes. Enviar mesmo assim?`,
                    `The uploaded package lacks ${n} test(s) whose input is a directory in this problem:\n\n${list}\n\nUploading it DELETES those tests. Upload anyway?`,
                    `El paquete subido no trae ${n} prueba(s) con la entrada en un directorio que el problema tiene:\n\n${list}\n\nSubirlo así BORRA esas pruebas. ¿Subir de todos modos?`)))
        return sendUpload({ ...b, drop_dir_tests: true }, done, after);
      setMsg(T(`Não enviado: o pacote não traz ${n} teste(s) com a entrada em diretório (${list}). Envie um pacote que os tenha.`,
               `Not uploaded: the package lacks ${n} test(s) whose input is a directory (${list}). Upload a package that has them.`,
               `No subido: el paquete no trae ${n} prueba(s) con la entrada en un directorio (${list}). Sube un paquete que las tenga.`), 'error');
    } else if (e instanceof ApiError && e.code === 'stale_rev' && !b.force) {
      setMsg(T('Não enviado: o problema mudou desde que você o abriu.', 'Not uploaded: the problem changed since you opened it.', 'No subido: el problema cambió desde que lo abriste.'), 'error');
      showConflict(e, () => sendUpload({ ...b, force: true }, done, after));
    } else setMsg((e instanceof ApiError ? e.message : T('Falha no upload', 'Upload failed', 'Error al subir')) + (e.code ? ` (${e.code})` : ''), 'error');
  }
}

// ---- compartilhamento ---------------------------------------------------------------------
async function loadShare() {
  const box = $('shareBox'), me = REPOS.find(r => r.repo === REPO), isOwner = me ? me.mine : (OWNER === '');
  box.style.display = isOwner ? '' : 'none';
  if (!isOwner || !REPO) return;
  try { renderShareList((await apiGet('/problems/repo-collaborators?repo=' + encodeURIComponent(REPO), { contest: CONTEST, auth: true })).collaborators || []); }
  catch { $('shareList').textContent = ''; }
}
function renderShareList(list) {
  const box = $('shareList'); box.innerHTML = '';
  if (!list.length) { box.textContent = T('ninguém ainda.', 'nobody yet.', 'nadie todavía.'); return; }
  box.append(T('membros: ', 'members: ', 'miembros: '));
  list.forEach(u => box.append(el('span', { class: 'pill mut', style: 'margin-right:.3rem' }, u,
    el('a', { href: '#', style: 'margin-left:.3rem', onclick: async (e) => { e.preventDefault(); await share([], [u]); } }, '×'))));
}
async function share(add, remove) {
  try { const j = await apiPost('/problems/repo-collaborators', { repo: REPO, add, remove }, { contest: CONTEST, auth: true });
    renderShareList(j.collaborators || []); setMsg(T('compartilhamento atualizado ✓', 'sharing updated ✓', 'uso compartido actualizado ✓'), 'v-ok');
  } catch (e) { setMsg(e.message, 'error'); }
}

// ---- coleções & setters -------------------------------------------------------------------
const currentColls = () => splitList($('pcolls').value);
function setColls(list) { $('pcolls').value = [...new Set(list)].join(', '); renderCollChips(); renderCollManage(); }
async function loadColls() {
  try { COLLS = (await apiGet('/problems/collections', { contest: CONTEST, auth: true })).collections || []; } catch { COLLS = []; }
  renderCollChips(); renderCollManage();
}
function renderCollChips() {
  const box = $('myColls'); if (!box) return; box.innerHTML = '';
  const cur = currentColls();
  let names = [...new Set([...COLLS.filter(c => c.owner).map(c => c.name), ...cur])];
  const q = noAccent(collFilter.q).toLowerCase().trim();
  const active = q || collFilter.mine || collFilter.manage || collFilter.course;
  if (active) {
    names = names.filter(n => {
      if (cur.includes(n)) return true;                 // selecionada: sempre visível
      const c = COLLS.find(x => x.name === n);
      if (collFilter.mine   && !(c && c.mine))        return false;
      if (collFilter.manage && !(c && c.can_manage))  return false;
      if (collFilter.course && !(c && c.repo_course)) return false;
      if (!q) return true;
      const hay = noAccent(n + ' ' + ((c && c.title) || '') + ' ' + ((c && c.owner) || '')).toLowerCase();
      return hay.includes(q);
    });
  }
  if (!names.length) {
    box.append(el('span', { class: 'small muted' },
      active ? T('nenhuma coleção corresponde ao filtro.', 'no collection matches the filter.', 'ninguna colección coincide con el filtro.') : T('sem coleções ainda — crie uma abaixo.', 'no collections yet — create one below.', 'sin colecciones todavía — crea una abajo.')));
    return;
  }
  names.forEach(n => { const on = cur.includes(n);
    box.append(el('span', { class: 'collchip' + (on ? ' on' : ''), onclick: () => { const c = currentColls(); on ? setColls(c.filter(x => x !== n)) : setColls([...c, n]); } }, (on ? '✓ ' : '') + n)); });
}
const collChip = (u, onx) => el('span', { class: 'pill mut', style: 'margin-right:.3rem' }, u,
  el('a', { href: '#', style: 'margin-left:.3rem', onclick: async (e) => { e.preventDefault(); await onx(); } }, '×'));
// Coleções são só TAGS de agrupamento (m:n). A gestão de ACESSO (membros da org + trava de público)
// NÃO é aqui — fica na aba "Orgs" da gestão de problemas. Este painel só marca o problema em coleções.
function renderCollManage() {
  const box = $('collManage'); if (!box) return; box.innerHTML = '';
  box.append(el('span', { class: 'small muted' },
    T('Coleções são rótulos de agrupamento (um problema pode estar em várias) e não dão acesso. Quem pode EDITAR o problema é a sua ORG — gerencie membros e a trava de público em ', 'Collections are grouping labels (a problem can be in several) and grant no access. Who can EDIT the problem is your ORG — manage members and the public lock in ', 'Las colecciones son etiquetas de agrupamiento (un problema puede estar en varias) y no dan acceso. Quién puede EDITAR el problema es tu ORG — gestiona miembros y el bloqueo de público en ')),
    el('a', { href: '/problemas/#orgs' }, T('Gestão de Problemas › Orgs', 'Problem Management › Orgs', 'Gestión de Problemas › Orgs')), el('span', { class: 'small muted' }, '.'));
}
async function newColl() {
  const name = $('newCollName').value.trim();
  if (!name || name.length > 80) { setMsg(T('Nome de coleção inválido (1–80 caracteres; pode ter espaços).', 'Invalid collection name (1–80 characters; spaces allowed).', 'Nombre de colección inválido (1–80 caracteres; puede tener espacios).'), 'error'); return; }
  try {
    const j = await apiPost('/problems/collection-create', { name }, { contest: CONTEST, auth: true });
    COLLS.push({ name: j.name, owner: j.owner, mine: true, can_manage: true, count: 0 });
    setColls([...currentColls(), j.name]); $('newCollName').value = '';
    setMsg(T('Coleção criada ✓ — marque o problema nela e salve.', 'Collection created ✓ — tag the problem with it and save.', 'Colección creada ✓ — marca el problema en ella y guarda.'), 'v-ok');
  } catch (e) { setMsg(e.message, 'error'); }
}

// ---- visibilidade (público) — AÇÃO EXPLÍCITA, separada do salvar -------------------------
function renderPubState() {
  const st = $('pubState'), btn = $('pubToggle'); if (!st || !btn) return;
  if (loadedPublic) { st.textContent = T('🌐 PÚBLICO (treino livre)', '🌐 PUBLIC (free training)', '🌐 PÚBLICO (entrenamiento libre)'); st.style.color = '#1a7f37'; btn.textContent = T('tornar privado', 'make private', 'volver privado'); }
  else { st.textContent = T('🔒 privado (rascunho)', '🔒 private (draft)', '🔒 privado (borrador)'); st.style.color = ''; btn.textContent = T('tornar público', 'make public', 'volver público'); }
  // trava de público da ORG: se a org é privada, não dá p/ publicar (set-public devolve 403)
  const ph = $('pubOrgHint');
  if (ph) {
    if (!loadedPublic && orgIsPrivate()) {
      ph.style.display = '';
      ph.innerHTML = T('🔒 A org <b>', '🔒 The org <b>', '🔒 La org <b>') + REPO + T('</b> é <b>privada</b> — não é possível tornar público até um admin liberar o público da org em Gestão de Problemas › Orgs.', '</b> is <b>private</b> — cannot become public until an admin unlocks the org public in Problem Management › Orgs.', '</b> es <b>privada</b> — no se puede volver público hasta que un admin habilite el público de la org en Gestión de Problemas › Orgs.');
    } else ph.style.display = 'none';
  }
  // "Mover para outra org" só faz sentido em problema salvo e RASCUNHO (mover mudaria o id de um público em uso)
  const mv = $('moveorg');
  if (mv) mv.style.display = (MODE === 'edit' && ID && !loadedPublic) ? '' : 'none';
}
async function togglePublic() {
  if (MODE !== 'edit' || !ID) { setMsg(T('Salve o problema primeiro para poder publicar.', 'Save the problem first to be able to publish.', 'Guarda el problema primero para poder publicarlo.'), 'error'); return; }
  const makePublic = !loadedPublic;
  // NÃO PRONTO sinaliza e confirma (decisão do Ribas, 24/09/2026): nada bloqueia, mas quem publica vê
  // as pendências antes (as do /problems/status, frescas — o Painel pode ter mudado desde o load)
  if (makePublic) {
    try {
      const st = await apiGet('/problems/status?id=' + encodeURIComponent(ID), { contest: CONTEST, auth: true });
      PSTAT = (st.problems || []).find(p => p.id === ID) || PSTAT; updateReady();
    } catch { /* sem o status, segue só com a confirmação de sempre */ }
    const pend = (PSTAT && PSTAT.pending) || [];
    if (pend.length && !confirm(T('O problema ainda NÃO está pronto:\n\n', 'The problem is NOT ready yet:\n\n', 'El problema TODAVÍA NO está listo:\n\n')
        + pend.map(c => '• ' + pendingLabel(c)).join('\n')
        + T('\n\nPublicar mesmo assim?', '\n\nPublish anyway?', '\n\n¿Publicar de todas formas?'))) return;
  }
  if (makePublic && !confirm(T('⚠ TORNAR PÚBLICO publica "', '⚠ MAKING PUBLIC publishes "', '⚠ VOLVER PÚBLICO publica "') + ID + T('" no TREINO LIVRE — fica visível a TODOS.\n\nProblemas de prova devem ficar PRIVADOS até a prova passar. Confirmar a publicação?', '" in FREE TRAINING — visible to EVERYONE.\n\nExam problems must stay PRIVATE until the exam is over. Confirm publication?', '" en el ENTRENAMIENTO LIBRE — queda visible para TODOS.\n\nLos problemas de examen deben quedar PRIVADOS hasta que termine la prueba. ¿Confirmar la publicación?'))) return;
  const btn = $('pubToggle'); btn.disabled = true;
  try {
    await apiPost('/problems/set-public', { id: ID, public: makePublic }, { contest: CONTEST, auth: true });
    loadedPublic = makePublic; renderPubState(); updateReady();
    setMsg(makePublic ? T('Publicado no treino livre ✓ (validação no juiz)', 'Published to free training ✓ (validation on the judge)', 'Publicado en el entrenamiento libre ✓ (validación en el juez)') : T('Tornado privado ✓ (saiu do treino)', 'Made private ✓ (removed from training)', 'Vuelto privado ✓ (salió del entrenamiento)'), 'v-ok');
  } catch (e) { setMsg((e instanceof ApiError ? e.message : T('Falha ao mudar a visibilidade', 'Failed to change visibility', 'Error al cambiar la visibilidad')), 'error'); }
  finally { btn.disabled = false; }
}

// ---- salvar / ações -----------------------------------------------------------------------
// ---- conflito de edição (409 stale_rev) --------------------------------------------------------
function hideConflict() { const b = $('revConflict'); if (b) b.remove(); }
// a caixa fica logo acima da mensagem do Salvar: quem mudou, quando, e as duas saídas
function showConflict(e, retry) {
  hideConflict();
  const d = (e && e.data) || {}, who = d.changed_by || T('outra pessoa', 'someone else', 'otra persona');
  const when = d.changed_at ? new Date(d.changed_at * 1000).toLocaleString(uiLocale()) : '';
  const box = el('div', { id: 'revConflict', class: 'error-box', style: 'margin:.5rem 0' },
    el('b', {}, T('Este problema foi alterado depois que você o abriu.', 'This problem was changed after you opened it.', 'Este problema fue modificado después de que lo abriste.')),
    el('div', { class: 'small', style: 'margin:.25rem 0 .5rem' },
      T(`Quem alterou: ${who}` + (when ? ` · ${when}` : '') + '. Se você salvar agora, as mudanças dessa pessoa se perdem.',
        `Changed by: ${who}` + (when ? ` · ${when}` : '') + '. If you save now, their changes are lost.',
        `Modificado por: ${who}` + (when ? ` · ${when}` : '') + '. Si guardas ahora, se pierden los cambios de esa persona.')),
    el('div', { class: 'row', style: 'gap:.5rem;flex-wrap:wrap' },
      el('button', { class: 'btn', onclick: async () => {
        if (!confirm(T('Recarregar o problema? As SUAS alterações não salvas se perdem.', 'Reload the problem? YOUR unsaved changes are lost.', '¿Recargar el problema? TUS cambios sin guardar se pierden.'))) return;
        try { await loadSource(ID); setMsg(T('Recarregado com a versão atual ✓', 'Reloaded with the current version ✓', 'Recargado con la versión actual ✓'), 'v-ok'); }
        catch (x) { setMsg(x.message || String(x), 'error'); }
      } }, T('Recarregar (perde as suas mudanças)', 'Reload (discard your changes)', 'Recargar (pierde tus cambios)')),
      el('button', { class: 'btn ghost danger', onclick: async () => {
        if (!confirm(T(`Salvar por cima? As mudanças de ${who} se perdem.`, `Save over it? The changes by ${who} are lost.`, `¿Guardar encima? Los cambios de ${who} se pierden.`))) return;
        hideConflict(); await retry();
      } }, T('Salvar por cima', 'Save over it', 'Guardar encima'))));
  const m = $('msg'); m.parentNode.insertBefore(box, m);
}

async function save(opts = {}) {
  REPO = $('repo').value;
  if (!REPO) {
    showTab('enun'); const fld = $('repo'); if (fld) flash(fld.closest('.field') || fld);
    setMsg(REPOS.length ? T('Escolha uma org no topo da aba Enunciado.', 'Choose an org at the top of the Statement tab.', 'Elige una org en la parte superior de la pestaña Enunciado.')
                        : T('Crie uma org primeiro: clique “+ nova org” (topo da aba Enunciado).', 'Create an org first: click “+ new org” (top of the Statement tab).', 'Crea una org primero: haz clic en “+ nueva org” (parte superior de la pestaña Enunciado).'), 'error');
    return;
  }
  let f; try { f = collectFields(); }
  catch (e) { setMsg(T('Erro ao preparar os dados do problema: ', 'Error preparing the problem data: ', 'Error al preparar los datos del problema: ') + (e && e.message || e), 'error'); return; }
  $('save').disabled = true; setMsg(T('Salvando…', 'Saving…', 'Guardando…'));
  const prev = (MODE === 'edit') ? calibSnapshot() : null;   // a versão calibrada ANTES do save (recalibIfOutdated)
  try {
    if (MODE === 'new') {
      const prob = $('prob').value.trim();
      if (!/^[a-z0-9][a-z0-9._-]*$/.test(prob)) { setMsg(T('Nome de problema inválido (use [a-z0-9._-]).', 'Invalid problem name (use [a-z0-9._-]).', 'Nombre de problema inválido (usa [a-z0-9._-]).'), 'error'); $('save').disabled = false; return; }
      const j = await apiPost('/problems/create', { repo: REPO, prob, ...f }, { contest: CONTEST, auth: true });
      ID = j.id; MODE = 'edit'; history.replaceState({}, '', '?id=' + encodeURIComponent(ID));
      $('prob').disabled = true; $('title').textContent = T('Editar: ', 'Edit: ', 'Editar: ') + ID;
      fillRepoSelect();   // criado: a org vira selo fixo (parte do id) e "+ nova org" some
      REV = j.rev || '';
      if (TRUN) TRUN.refresh();   // com id, o test-run fica disponível
    } else {
      const j = await apiPost('/problems/edit', { id: ID, ...f, ...(REV ? { base_rev: REV } : {}), ...(opts.force ? { force: true } : {}) },
        { contest: CONTEST, auth: true });
      REV = j.rev || REV;
    }
    hideConflict();
    HIST_LOADED = false;   // salvar = commit novo; a aba Histórico recarrega na próxima abertura
    SAVED_AT = Math.floor(Date.now() / 1000);   // versão NOVA do pacote: a calibração em voo ficou velha
    updateReady();
    setMsg(T('Salvo ✓', 'Saved ✓', 'Guardado ✓'), 'v-ok');   // SALVAR não mexe em público — publicar é ação explícita (botão na aba Publicação)
    // o painel de validação/calibração RELÊ o servidor: trocar o TLMETHOD vale na hora (o servido, o juízo das
    // soluções e o resumo mudam de método sem recalibrar) — antes o painel seguia com o dado de antes do save até
    // recarregar a página. E uma edição que muda a versão do pacote num problema já calibrado RECALIBRA sozinha.
    if (ID) loadValidation().then((cal) => recalibIfOutdated(prev, cal, T('Salvo ✓', 'Saved ✓', 'Guardado ✓'))).then(ensurePolling, () => {});
  } catch (e) {
    if (e instanceof ApiError && (e.code === 'test_is_dir' || e.code === 'sample_is_dir')) {
      // testes com a entrada em DIRETÓRIO (aviso #testsDirs): o servidor recusa ANTES de gravar — nada foi salvo
      const n = (e.data && e.data.name) || '';
      setMsg(e.code === 'test_is_dir'
        ? T(`Não salvo: o teste "${n}" tem a entrada em diretório no pacote e só muda pelo envio do pacote (moj upload). Use outro nome.`,
            `Not saved: test "${n}" has its input as a directory in the package and only changes by uploading the package (moj upload). Use another name.`,
            `No guardado: la prueba "${n}" tiene la entrada en un directorio del paquete y solo cambia al subir el paquete (moj upload). Usa otro nombre.`)
        : T(`Não salvo: o exemplo "${n}" tem a entrada em diretório no pacote; os exemplos deste problema só mudam pelo envio do pacote (moj upload).`,
            `Not saved: sample "${n}" has its input as a directory in the package; the samples of this problem only change by uploading the package (moj upload).`,
            `No guardado: el ejemplo "${n}" tiene la entrada en un directorio del paquete; los ejemplos de este problema solo cambian al subir el paquete (moj upload).`), 'error');
    } else if (e instanceof ApiError && e.code === 'stale_rev') { setMsg(T('Não salvo: o problema mudou desde que você o abriu.', 'Not saved: the problem changed since you opened it.', 'No guardado: el problema cambió desde que lo abriste.'), 'error'); showConflict(e, () => save({ force: true })); }
    else setMsg((e instanceof ApiError ? e.message : T('Falha ao salvar', 'Failed to save', 'Error al guardar')) + (e.code ? ` (${e.code})` : ''), 'error');
  }
  finally { $('save').disabled = false; }
}
async function act(action, label) {
  if (!ID) { setMsg(T('Salve o problema primeiro.', 'Save the problem first.', 'Guarda el problema primero.'), 'error'); return; }
  setMsg(label + '…');
  try {
    const j = await apiPost('/problems/' + action, action === 'request-calibration' ? reuseBody({ id: ID }) : { id: ID }, { contest: CONTEST, auth: true });
    RUNNING = (action === 'validate') ? 'publish' : 'calibrate';   // 'publish' = nome interno do estado
    // o servidor DEDUPLICA (já havia calibração deste problema na fila) e dizia isso na resposta,
    // que a tela jogava fora: o autor lia "iniciado ✓" 5 vezes seguidas e achava que nenhuma pegou
    const dup = j && j.status === 'already_queued';
    setMsg(dup ? T('Já havia uma calibração na fila para este problema — acompanhe abaixo.',
                   'There was already a calibration queued for this problem — follow it below.',
                   'Ya había una calibración en cola para este problema — sigue el progreso abajo.')
               : label + T(' iniciado ✓ — veja o andamento em “Validação & calibração” (aba Publicação).', ' started ✓ — see progress in “Validation & calibration” (Publication tab).', ' iniciado ✓ — mira el progreso en “Validación y calibración” (pestaña Publicación).'), 'v-ok');
    showTab('pub'); renderVal(); updateReady(); startPolling();
  } catch (e) { setMsg(e.message, 'error'); }
}

// ---- calibração direcionada (escolher os juízes; 1 por processador; todos) -----------------
async function loadJudges() {
  try { JUDGES = (await apiGet('/problems/judges', { contest: CONTEST, auth: true })).judges || []; } catch { JUDGES = []; }
  renderJudges();
}
function renderJudges() {
  const box = $('judgePick'); if (!box) return; box.innerHTML = '';
  if (!JUDGES.length) { box.append(el('span', { class: 'small muted' }, T('nenhum juiz no registro.', 'no judge in the registry.', 'ningún juez en el registro.'))); return; }
  const byCpu = {}; JUDGES.forEach(j => { (byCpu[j.cpu || '?'] = byCpu[j.cpu || '?'] || []).push(j); });
  Object.entries(byCpu).forEach(([cpu, js]) => {
    const grp = el('div', { class: 'cpugrp' }, el('div', { class: 'small muted' }, '🖥 ' + (cpu || T('CPU desconhecida', 'unknown CPU', 'CPU desconocida'))));
    js.forEach(j => {
      const cb = el('input', { type: 'checkbox', value: j.host }); cb.checked = j.online; cb.disabled = !j.online;
      grp.append(el('label', { class: 'jcheck' + (j.online ? '' : ' off'), style: 'margin-left:.6rem' }, cb, ' ' + j.host + (j.online ? '' : ' (offline)')));
    });
    box.append(grp);
  });
}
// CALIBRAÇÃO INCREMENTAL (opt-in): o checkbox #calibReuse, lembrado neste navegador; `reuse:true` só quando marcado
const REUSE_KEY = 'moj_calib_reuse';
const reuseOn = () => !!($('calibReuse') && $('calibReuse').checked);
const reuseBody = (b) => (reuseOn() ? { ...b, reuse: true } : b);
function bindReuse() {
  const c = $('calibReuse'); if (!c) return;
  try { c.checked = localStorage.getItem(REUSE_KEY) === '1'; } catch { /* sem storage: desmarcado */ }
  c.onchange = () => { try { localStorage.setItem(REUSE_KEY, c.checked ? '1' : '0'); } catch { /* ok */ } };
}
const checkedHosts = () => [...$('judgePick').querySelectorAll('input[type=checkbox]:checked')].map(c => c.value);
const onePerCpu = () => Object.values(JUDGES.filter(j => j.online).reduce((a, j) => { a[j.cpu] = a[j.cpu] || j.host; return a; }, {}));
async function calibrateHosts(hosts) {
  if (!ID) { setMsg(T('Salve o problema primeiro.', 'Save the problem first.', 'Guarda el problema primero.'), 'error'); return; }
  hosts = [...new Set((hosts || []).filter(Boolean))];
  if (!hosts.length) { setMsg(T('Escolha ao menos um juiz online.', 'Choose at least one online judge.', 'Elige al menos un juez en línea.'), 'error'); return; }
  setMsg(T('Calibrando em ', 'Calibrating on ', 'Calibrando en ') + hosts.length + T(' juiz(es)…', ' judge(s)…', ' juez(es)…'));
  try {
    const j = await apiPost('/problems/request-calibration', reuseBody({ id: ID, hosts }), { contest: CONTEST, auth: true });
    RUNNING = 'calibrate';
    const novos = ((j && j.hosts) || []).filter(h => h.status !== 'already_queued').length;
    setMsg(novos ? (T('Calibração disparada em ', 'Calibration triggered on ', 'Calibración disparada en ') + novos + T(' juiz(es) — acompanhe abaixo.', ' judge(s) — follow below.', ' juez(es) — sigue el progreso abajo.'))
                 : T('Esses juízes já tinham uma calibração deste problema na fila — acompanhe abaixo.',
                     'Those judges already had a calibration of this problem queued — follow it below.',
                     'Esos jueces ya tenían una calibración de este problema en cola — sigue el progreso abajo.'), 'v-ok');
    showTab('pub'); renderVal(); updateReady(); startPolling();
  } catch (e) { setMsg(e.message, 'error'); }
}
// ---- SALVAR RECALIBRA (26/10/2026, decisão do Ribas: o editor pede a calibração sozinho) ---------------------------
// A calibração do painel é a de uma VERSÃO do pacote (`version` do /problems/calib: conf, testes, scripts e todas as
// soluções; o enunciado e a linha TLMETHOD ficam fora). Um save — ou um envio de pacote — que muda essa versão deixava
// os juízes "desatualizado — recalibre" e nada recalibrava: o servidor só pede calibração ao virar kattis sem a
// metade, e o juiz só recalibra quando chega um job, com o aluno esperando. Foi o "aplicar" da simulação + Salvar
// (olamundo, 26/10/2026): o texto prometia "recalibra" e o problema ficou desatualizado. Agora, se o problema já tinha
// calibração (ou uma em voo) e o save mudou a versão, o editor pede a calibração nos juízes que o tinham calibrado e
// estão online (nenhum deles online = um juiz livre, como o "Calibrar"). Problema nunca calibrado segue manual.
function calibSnapshot() {
  const c = LASTCALIB;
  if (!ID || !c || !c.version) return null;
  const hosts = (c.hosts || []).map(h => h.host).filter(Boolean);
  return (hosts.length || calibRunning()) ? { version: c.version, hosts } : null;
}
// `cal` = o /problems/calib que o loadValidation PÓS-save buscou (não o LASTCALIB global: um poll que saiu antes do
// save pode voltar depois com a versão velha); `done` = a mensagem do que acabou de dar certo (Salvo ✓, Pacote enviado ✓)
async function recalibIfOutdated(prev, cal, done) {
  if (!prev || !cal || !cal.version || cal.version === prev.version) return false;
  const online = new Set(JUDGES.filter(j => j.online).map(j => j.host));
  const hosts = prev.hosts.filter(h => online.has(h));
  try {
    await apiPost('/problems/request-calibration', reuseBody(hosts.length ? { id: ID, hosts } : { id: ID }), { contest: CONTEST, auth: true });
    RUNNING = 'calibrate';
    setMsg(done + T(' — a mudança desatualizou a calibração: recalibrando ', ' — the change made the calibration outdated: recalibrating ', ' — el cambio dejó la calibración desactualizada: recalibrando ')
      + (hosts.length ? T('em ', 'on ', 'en ') + hosts.join(', ') : T('num juiz livre', 'on a free judge', 'en un juez libre'))
      + T('. Acompanhe em “Validação & calibração” (aba Publicação).', '. Follow it in “Validation & calibration” (Publishing tab).', '. Sigue el progreso en “Validación y calibración” (pestaña Publicación).'), 'v-ok');
    renderVal(); updateReady(); startPolling();
    return true;
  } catch (e) {
    setMsg(done + T(', mas o pedido de recalibração falhou (', ', but the recalibration request failed (', ', pero la solicitud de recalibración falló (')
      + ((e && e.message) || e) + T('). Clique “Calibrar”.', '). Click “Calibrate”.', '). Haz clic en “Calibrar”.'), 'error');
    return false;
  }
}
async function newDir() {
  const name = prompt(T('Nome da nova org — minúsculas, sem espaço:', 'New org name — lowercase, no spaces:', 'Nombre de la nueva org — minúsculas, sin espacios:')); if (!name) return;
  try {
    const j = await apiPost('/problems/repo-create', { repo: name.trim() }, { contest: CONTEST, auth: true });
    REPOS.push({ repo: j.repo, owner: j.owner, mine: true, collaborators: [], collections: j.collections || [], public_allowed: j.public_allowed === true });
    REPO = j.repo; fillRepoSelect(); renderPubState(); await loadShare(); setMsg(T('Org criada ✓', 'Org created ✓', 'Org creada ✓'), 'v-ok');
  } catch (e) { setMsg(orgCreateErr(e), 'error'); }
}
// mover um RASCUNHO p/ outra org (muda o id) — alvo entre as MINHAS orgs (REPOS). Público não move.
async function moveProblem() {
  if (MODE !== 'edit' || !ID) { setMsg(T('Salve o problema primeiro para poder mover.', 'Save the problem first to be able to move.', 'Guarda el problema primero para poder moverlo.'), 'error'); return; }
  if (loadedPublic) { setMsg(T('Problema público está em uso — torne privado antes de mover.', 'Public problem is in use — make it private before moving.', 'El problema público está en uso — vuélvelo privado antes de moverlo.'), 'error'); return; }
  const cur = ID.split('#')[0];
  const targets = REPOS.map(r => r.repo).filter(n => n !== cur);
  if (!targets.length) { setMsg(T('Você não tem outra org para onde mover. Crie uma primeiro.', 'You have no other org to move to. Create one first.', 'No tienes otra org a la cual mover. Crea una primero.'), 'error'); return; }
  const to = (prompt(`${T('Mover “', 'Move “', 'Mover “')}${ID}${T('” para qual org?', '” to which org?', '” ¿a qué org?')}\n${T('Suas orgs: ', 'Your orgs: ', 'Tus orgs: ')}${targets.join(', ')}`, targets[0]) || '').trim();
  if (!to || to === cur) return;
  setMsg(T('Movendo…', 'Moving…', 'Moviendo…'));
  try {
    const j = await apiPost('/problems/move', { id: ID, to_org: to }, { contest: CONTEST, auth: true });
    setMsg(T('Movido ✓ — recarregando…', 'Moved ✓ — reloading…', 'Movido ✓ — recargando…'), 'v-ok');
    location.href = 'editar.html?id=' + encodeURIComponent(j.id);
  } catch (e) { setMsg((e instanceof ApiError ? e.message : T('Falha ao mover', 'Failed to move', 'Error al mover')) + (e.code ? ` (${e.code})` : ''), 'error'); }
}

async function delProblem() {
  if (MODE !== 'edit' || !ID) return;
  const typed = prompt(T('Remover é IRREVERSÍVEL (apaga do treino e do repositório do problema). Digite o id para confirmar: ', 'Removing is IRREVERSIBLE (deletes from training and from the problem repository). Type the id to confirm: ', 'Eliminar es IRREVERSIBLE (borra del entrenamiento y del repositorio del problema). Escribe el id para confirmar: ') + ID);
  if (typed === null) return;
  if (typed !== ID) { setMsg(T('Confirmação não bateu — nada foi removido.', 'Confirmation did not match — nothing was removed.', 'La confirmación no coincidió — no se eliminó nada.'), 'error'); return; }
  if ($('delprob')) $('delprob').disabled = true;
  try {
    await apiPost('/problems/delete', { id: ID, confirm: typed }, { contest: CONTEST, auth: true });
    setMsg(T('Problema removido ✓', 'Problem removed ✓', 'Problema eliminado ✓'), 'v-ok');
    setTimeout(() => { location.href = './'; }, 800);
  } catch (e) { setMsg(e.message, 'error'); if ($('delprob')) $('delprob').disabled = false; }
}

async function loadSource(id, j) {
  if (!j) j = await apiGet('/problems/source?id=' + encodeURIComponent(id), { contest: CONTEST, auth: true });
  EDITABLE = j.editable; OWNER = j.owner || ''; REPO = id.split('#')[0]; REV = j.rev || ''; hideConflict();
  $('title').textContent = T('Editar: ', 'Edit: ', 'Editar: ') + id;
  $('prob').value = id.split('#').slice(1).join('#'); $('prob').disabled = true;
  fillRepoSelect(); await renderForm(j);
  if (TRUN) TRUN.refresh();   // execuções lembradas DESTE problema
  if ($('delprob')) $('delprob').style.display = EDITABLE ? '' : 'none';   // remover só p/ quem pode editar
  if (!EDITABLE) {
    showNote('⚠ ' + (j.note || T('Somente leitura.', 'Read only.', 'Solo lectura.')) + T(' Os botões de salvar estão desativados (mas dá p/ baixar o pacote).', ' The save buttons are disabled (but you can download the package).', ' Los botones de guardar están desactivados (pero se puede descargar el paquete).'));
    ['save', 'publish', 'calibrate', 'pubToggle', 'delprob', 'moveorg', 'addex', 'addtest', 'uploadTar', 'scoreEnabled', 'addGroup'].forEach(b => { if ($(b)) $(b).disabled = true; });
    $('shareBox').style.display = 'none';
  }
}

// ---- ligação de eventos (SEMPRE antes do carregamento async; uma falha de load nunca
//      desliga os botões — era a causa do "nenhum botão faz nada") ---------------------------
function bindHandlers() {
  // 🧪 testar no juiz: o painel vive ao lado do #scrPanel (fora do #solsWrap, que o renderSols refaz)
  TRUN = makeTestRun({
    id: () => ID,
    get: (p) => apiGet(p, { contest: CONTEST, auth: true }),
    post: (p, b) => apiPost(p, b, { contest: CONTEST, auth: true }),
    report: async (run) => {
      const r = await fetch('/api/v1/problems/test-run-report?run=' + encodeURIComponent(run), { headers: { Authorization: 'Bearer ' + getToken(CONTEST) } });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      return r.text();
    },
    openHtmlReport, createEditor, cmFor, fileToBase64, textToBase64, hiddenFile: () => hiddenFile(false),
  });
  $('scrPanel').after(TRUN.panel); TRUN.refresh();
  // 🐞 issues: a aba tem o painel do módulo; mexer numa issue muda o "pronto" (relê o status)
  ISSUES = makeIssues({
    id: () => ID,
    apiGet: (p) => apiGet(p, { contest: CONTEST, auth: true }),
    apiPost: (p, b) => apiPost(p, b, { contest: CONTEST, auth: true }),
    onCount: (n) => {
      $('tabIssuesMini').textContent = n ? `(${n})` : '';
      if (!PSTAT || (PSTAT.open_issues || 0) !== n) refreshPstat();
    },
  });
  $('issuesPane').append(ISSUES.panel);
  $('edRemove').onclick = removeEdLang;
  document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') TRUN.onVisible(); });
  $('addex').onclick = () => addExample();
  $('addtest').onclick = addTest;
  $('testpair').addEventListener('change', (e) => loadTestPairs(e.target.files));
  $('save').onclick = () => save();   // (sem o evento como opts)
  if ($('delprob')) $('delprob').onclick = delProblem;
  $('publish').onclick = () => act('validate', T('Validar', 'Validate', 'Validar'));   // rota nova (publish = alias deprecado)
  $('calibrate').onclick = () => act('request-calibration', T('Calibração', 'Calibration', 'Calibración'));
  $('newdir').onclick = newDir;
  if ($('moveorg')) $('moveorg').onclick = moveProblem;
  $('preview').onclick = preview;
  $('edPreview').onclick = edPreview;
  $('transTitle').addEventListener('input', () => { if (TRANS[curStmtLang]) TRANS[curStmtLang].title = $('transTitle').value; });
  $('transRemove').onclick = () => removeTransLang(curStmtLang);
  $('previewClose').onclick = () => { $('previewModal').style.display = 'none'; $('previewBody').innerHTML = ''; };
  $('download').onclick = download;
  $('uploadTar').addEventListener('change', (e) => { uploadTar(e.target.files[0]); e.target.value = ''; });
  $('repo').onchange = async () => { REPO = $('repo').value; updateRepoHint(); renderPubState(); await loadShare(); };
  $('shareAdd').onclick = async () => { const u = $('shareLogin').value.trim(); if (u) { await share([u], []); $('shareLogin').value = ''; } };
  [...CF_TEXT, ...CF_YN, ...CF_FLAG, ...CF_SEL, ['cf_nosample']].forEach(([id]) => $(id).addEventListener('change', () => { syncConfFromFields(); updateReady(); }));
  ['cf_memlimit', 'cf_cpuneeded', 'cf_samenuma', 'cf_tlclock'].forEach((id) => $(id) && $(id).addEventListener('input', limitsWarn));
  $('confRaw').addEventListener('change', () => { confToFields($('confRaw').value); updateReady(); });
  $('newCollBtn').onclick = newColl;
  $('pcolls').addEventListener('change', () => { renderCollChips(); renderCollManage(); });
  $('collFilter').addEventListener('input', () => { collFilter.q = $('collFilter').value; renderCollChips(); });
  const bindTog = (id, key) => $(id).addEventListener('click', () => {
    collFilter[key] = !collFilter[key]; $(id).classList.toggle('on', collFilter[key]); renderCollChips();
  });
  bindTog('collFilterMine', 'mine'); bindTog('collFilterManage', 'manage'); bindTog('collFilterCourse', 'course');
  $('enunMount').addEventListener('input', updateReady);
  $('stmtToggle').onclick = toggleStmtMode;
  $('pubToggle').onclick = togglePublic;
  // pontuação por grupos
  $('scoreEnabled').addEventListener('change', () => { if ($('scoreEnabled').checked && !$('scoreGroups').children.length) addGroupRow(); syncScore(); });
  $('addGroup').onclick = () => { addGroupRow(); syncScore(); };
  // calibração direcionada
  $('calibSel').onclick = () => calibrateHosts(checkedHosts());
  $('calibPerCpu').onclick = () => calibrateHosts(onePerCpu());
  $('calibAll').onclick = () => calibrateHosts(JUDGES.filter(j => j.online).map(j => j.host));
  // correção especial (scripts/)
  $('scrAdd').onclick = () => addScript({ path: '', content_b64: '', exec: true }, true);
  const scrFi = hiddenFile(true);
  scrFi.addEventListener('change', async () => { for (const f of scrFi.files) addScript({ path: f.name, content_b64: await fileToBase64(f), exec: /\.(sh|py|pl)$/.test(f.name) }, false); scrFi.value = ''; });
  $('scrUpload').onclick = () => scrFi.click(); $('scrUpload').after(scrFi);
  $('scrTplSel').addEventListener('focus', loadScriptTemplates, { once: true });
  $('scrTplApply').onclick = applyScriptTemplate;
  $('scrClear').onclick = clearScripts;
}

async function boot() {
  await renderAuthArea($('authArea'), CONTEST, () => location.reload());
  const st = await status(CONTEST);
  if (!st.logged_in) { $('needauth').style.display = ''; return; }
  $('app').style.display = '';

  bindHandlers();           // 1) liga TUDO antes de qualquer await de dados
  bindReuse();
  setupTabs();
  if (location.hash === '#hist') showTab('hist');   // link direto p/ a aba Histórico (painel)
  if (location.hash === '#issues') showTab('issues');   // link direto p/ as issues (chip 🐞 do Painel)
  if (location.hash === '#pub') {                   // link direto p/ Publicação (gestão → "editar linguagens")
    showTab('pub');
    setTimeout(() => { const p = $('plangs'); if (p) p.scrollIntoView({ behavior: 'smooth', block: 'center' }); }, 300);
  }
  updateReady();

  // dispara em PARALELO o que é independente (antes era uma cadeia de awaits — lenta pelo túnel):
  // repos + permissão + a SOURCE do problema vão juntos; depois share + coleções idem.
  const p = qs(), pid = p.get('id');
  const pRepos = apiGet('/problems/repos', { contest: CONTEST, auth: true }).then(r => r.repos || []).catch(() => []);
  const pPerm  = apiGet('/treino/contest-create/permission', { contest: CONTEST, auth: true }).then(r => !!r.can_create).catch(() => false);
  const pSrc   = pid ? apiGet('/problems/source?id=' + encodeURIComponent(pid), { contest: CONTEST, auth: true }) : Promise.resolve(null);
  // Enquanto o source não chega, a tela é IDÊNTICA à de "Novo Problema" (form vazio + h2
  // estático) — o setter jura que o problema virou novo. Marca o carregamento e trava o save.
  if (pid) {
    $('title').textContent = T('Carregando ', 'Loading ', 'Cargando ') + pid + '…';
    ['save', 'publish', 'calibrate'].forEach(b => { if ($(b)) $(b).disabled = true; });
  }
  try {
    const [repos, src] = await Promise.all([pRepos, pSrc]);
    REPOS = repos;
    if (pid) ['save', 'publish', 'calibrate'].forEach(b => { if ($(b)) $(b).disabled = false; });
    if (src) { MODE = 'edit'; ID = pid; await loadSource(ID, src); }
    else {
      MODE = 'new'; REPO = p.get('repo') || ''; fillRepoSelect();
      await renderForm({ enunciado_md: '', author: st.name || st.login || '', tags: [], collections: [],
        examples: [], tests: [], sols: { good: [{ filename: 'sol.py', code: '' }] }, public: false,
        score: { enabled: false, groups: [] },
        conf_text: 'TLMOD[calibrafactor]=1.35\nULIMITS[-u]=10000\nALLOWPARALLELTEST=y\n' });
    }
    await Promise.all([loadShare(), loadColls()]);
  } catch (e) {
    // falha carregando um problema EXISTENTE: não deixar a tela no estado "novo problema"
    // (form vazio + botões ligados = o setter acha que o problema sumiu e salva por cima).
    const msg = (e instanceof ApiError ? e.message : (e && e.message || e));
    setMsg(T('Falha ao carregar o problema: ', 'Failed to load the problem: ', 'Error al cargar el problema: ') + msg, 'error');
    if (pid) {
      MODE = 'error';
      $('title').textContent = '⚠ ' + T('Falha ao carregar ', 'Failed to load ', 'Error al cargar ') + pid;
      ['save', 'publish', 'calibrate'].forEach(b => { if ($(b)) $(b).disabled = true; });
      showNote(T(`⚠ Não foi possível carregar “${pid}”: ${msg}. A edição está BLOQUEADA para não sobrescrever o problema — recarregue a página para tentar de novo.`,
        `⚠ Could not load “${pid}”: ${msg}. Editing is BLOCKED so the problem is not overwritten — reload the page to retry.`,
        `⚠ No se pudo cargar “${pid}”: ${msg}. La edición está BLOQUEADA para no sobrescribir el problema — recarga la página para volver a intentarlo.`));
    }
  }
  CAN_CREATE = await pPerm;

  // criar org/coleção e criar problema novo: só p/ quem pode criar (regra de criar contest)
  if (!CAN_CREATE) ['newdir', 'newCollBtn'].forEach(b => { if ($(b)) $(b).disabled = true; });
  if (MODE === 'new' && !CAN_CREATE) {
    showNote(T('⚠ Você não tem permissão para criar problemas. Peça a um administrador — é a mesma permissão de criar contests.', '⚠ You do not have permission to create problems. Ask an administrator — it is the same permission as creating contests.', '⚠ No tienes permiso para crear problemas. Pídeselo a un administrador — es el mismo permiso para crear competencias.'));
    if ($('save')) $('save').disabled = true;
  } else if (!EDITABLE) { if ($('newCollBtn')) $('newCollBtn').disabled = true; }

  updateReady();
  // se JÁ existe calibração em voo quando a página abre (o autor recarregou no meio, ou pediu pela
  // CLI), a tela mostra e acompanha — antes recarregar deixava o autor sem sinal nenhum
  loadValidation().then(ensurePolling);   // best-effort: painel de validação/calibração + prontidão
  loadJudges();             // lista de juízes p/ a calibração direcionada
}
boot();
