#!/bin/bash
# smoke-limits-tab.js.sh — a aba LIMITES do editor: os campos do conf são TRI-ESTADO (24/09/2026).
# Chave AUSENTE = o default do juiz (ALLOWPARALLELTEST/TLERERUN ausentes = ligados; STOPWHEN/SAMENUMA
# ausentes = desligados). Antes, um ALLOWPARALLELTEST ausente aparecia DESMARCADO (embora signifique
# ligado) e qualquer clique na aba gravava TODOS os checkboxes como =y/=n explícitos no conf. Cobre
# também o card "Problemas paralelos" (CPUNEEDED/SAMENUMA) — extrai o bloco de conf do editar.js e roda
# num DOM falso (node), como o smoke-sols-expect.js.sh.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
WEB="$ROOT/web"; W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "limits-tab: node ausente — pulando"; exit 0; }
{ cat <<'JS'
const FIELDS = {};
function $(id) { return FIELDS[id] || (FIELDS[id] = { value: '', checked: false, hidden: false }); }
function T(pt) { return pt; }
function el(tag, attrs, text) { return { tag, cls: (attrs || {}).class || '', text: String(text || '') }; }
// as caixas do aviso de memória/CPU (limitsWarn) guardam o que foi posto nelas
['cf_mem_warn', 'cf_cpu_warn'].forEach((id) => { FIELDS[id] = { kids: [], set textContent(v) { this.kids = []; }, append(x) { this.kids.push(x); } }; });
JS
  # o bloco de conf: de `const confVal` até antes de `const hiddenFile`
  awk 'index($0,"const confVal = ")==1{f=1} f&&index($0,"const hiddenFile = ")==1{exit} f' "$WEB/problemas/editar.js"
  cat <<'JS'
let PASS=0, FAIL=0; const ck=(n,c)=>{ if (c) PASS++; else { FAIL++; print('FALHOU: '+n); } };
const load = (t) => { $('confRaw').value = t; confToFields(t); };
const save = () => { syncConfFromFields(); return $('confRaw').value; };
const has = (t, k) => confVal(t, k) !== null;

// ---- chave ausente = default do juiz, e salvar sem mexer NÃO grava nada
load('TLMOD[calibrafactor]=1.35\nULIMITS[-u]=10000');
ck('ALLOWPARALLELTEST ausente aparece LIGADO', $('cf_allowparallel').checked === true);
ck('TLERERUN ausente aparece LIGADO', $('cf_tlererun').checked === true);
ck('STOPWHEN_WA ausente aparece desligado', $('cf_stopwa').checked === false);
ck('SAMENUMA ausente aparece desligado', $('cf_samenuma').checked === false);
ck('CPUNEEDED ausente = campo vazio', $('cf_cpuneeded').value === '');
let out = save();
ck('salvar sem mexer não espalha =y/=n (era o bug)', out === 'TLMOD[calibrafactor]=1.35\nULIMITS[-u]=10000');
// fator "A + B" (08/12/2026): salvar sem mexer devolve o conf BYTE A BYTE — aspas trocadas mudavam o tl-checksum
for (const f of ['TLMOD[calibrafactor]=.05+1', "TLMOD[calibrafactor]='2 + 0.1'", 'TLMOD[calibrafactor]=".05 + 1"']) {
  load(f + '\nCALIBRATIONTL=5'); out = save();
  ck('fator sem mexer fica igual: ' + f, out === f + '\nCALIBRATIONTL=5');
}
load('TLMOD[calibrafactor]=.05+1'); $('cf_calibrafactor').value = '2 + 0.5'; out = save();
ck('fator MUDADO com espaço sai entre aspas', out === 'TLMOD[calibrafactor]="2 + 0.5"');

// ---- desmarcar o que é ligado por default GRAVA =n; marcar o que é desligado GRAVA =y
$('cf_allowparallel').checked = false; out = save();
ck('desmarcar testes em paralelo grava ALLOWPARALLELTEST=n', confVal(out, 'ALLOWPARALLELTEST') === 'n');
$('cf_allowparallel').checked = true; out = save();
ck('marcar de novo mantém a chave explícita (=y), já que ela existia', confVal(out, 'ALLOWPARALLELTEST') === 'y');
$('cf_stopwa').checked = true; out = save();
ck('parar no WA grava STOPWHEN_WA=y', confVal(out, 'STOPWHEN_WA') === 'y');
$('cf_stopwa').checked = false; out = save();
ck('…e desmarcar grava =n (a chave já existia)', confVal(out, 'STOPWHEN_WA') === 'n');

// ---- conf com valores explícitos é respeitado
load('ALLOWPARALLELTEST=n\nTLERERUN=n\nSTOPWHEN_TLE=y');
ck('=n explícito aparece desmarcado', $('cf_allowparallel').checked === false && $('cf_tlererun').checked === false);
ck('STOPWHEN_TLE=y aparece marcado', $('cf_stoptle').checked === true);
out = save();
ck('salvar preserva os três como estavam', confVal(out,'ALLOWPARALLELTEST')==='n' && confVal(out,'TLERERUN')==='n' && confVal(out,'STOPWHEN_TLE')==='y');

// ---- problemas paralelos: CPUNEEDED / SAMENUMA
load('CPUNEEDED=4\nSAMENUMA=y');
ck('CPUNEEDED=4 e SAMENUMA=y lidos', $('cf_cpuneeded').value === '4' && $('cf_samenuma').checked === true);
$('cf_samenuma').checked = false; out = save();
ck('desmarcar SAMENUMA existente grava =n', confVal(out, 'SAMENUMA') === 'n' && confVal(out, 'CPUNEEDED') === '4');
load('');
$('cf_cpuneeded').value = '8'; $('cf_samenuma').checked = true; out = save();
ck('novo problema paralelo: CPUNEEDED=8 e SAMENUMA=y', confVal(out, 'CPUNEEDED') === '8' && confVal(out, 'SAMENUMA') === 'y');
ck('…sem espalhar as outras chaves', !has(out,'ALLOWPARALLELTEST') && !has(out,'TLERERUN') && !has(out,'STOPWHEN_WA'));
$('cf_cpuneeded').value = ''; out = save();
ck('limpar CPUNEEDED remove a linha', !has(out, 'CPUNEEDED'));
$('cf_maxparallel').value = '2'; out = save();
ck('MAXPARALLELTESTS=2 gravado', confVal(out, 'MAXPARALLELTESTS') === '2');
// ---- submissão de função: FUNCTION_LANGS (o editor do aluno abre vazio nessas linguagens)
load('CALIBRATIONTL=5\nFUNCTION_LANGS=c,py');
ck('FUNCTION_LANGS=c,py lido no campo', $('cf_fnlangs').value === 'c,py');
out = save();
ck('salvar sem mexer mantém a linha igual', confVal(out, 'FUNCTION_LANGS') === 'c,py');
$('cf_fnlangs').value = ''; out = save();
ck('limpar o campo remove a linha', !has(out, 'FUNCTION_LANGS'));

// ---- MÉTODO DO TL (26/10/2026, docs/PACOTE.md "Métodos de TL"): TLMETHOD moj (padrão) | kattis + parâmetros
load('CALIBRATIONTL=5');
ck('sem TLMETHOD: o seletor mostra moj e a caixa do Kattis fica escondida', $('cf_tlmethod').value === 'moj' && $('cf_kattis_box').hidden === true);
out = save();
ck('salvar sem mexer não grava TLMETHOD', !has(out, 'TLMETHOD'));
$('cf_tlmethod').value = 'kattis'; out = save();
ck('kattis entra no TOPO do conf (regra do tl-checksum) e o resto fica igual', out === 'TLMETHOD=kattis\nCALIBRATIONTL=5');
ck('…e a caixa dos parâmetros aparece', $('cf_kattis_box').hidden === false);
$('cf_kattis_r').value = '0.5'; $('cf_kattis_b').value = '2'; out = save();
ck('parâmetros gravados', confVal(out, 'KATTIS_TIME_RESOLUTION') === '0.5' && confVal(out, 'KATTIS_TIME_LIMIT_TO_TLE') === '2');
load('KATTIS_AC_TO_TIME_LIMIT=3\nTLMETHOD="Kattis"');
ck('lê kattis com aspas e maiúscula, e os parâmetros', $('cf_tlmethod').value === 'kattis' && $('cf_kattis_a').value === '3');
$('cf_tlmethod').value = 'moj'; out = save();
ck('voltar a moj com a linha presente grava moj explícito, no lugar dela', confVal(out, 'TLMETHOD') === 'moj' && out.split('\n')[1] === 'TLMETHOD=moj');
load('TLMETHOD=boca');
ck('valor desconhecido aparece como moj (o juiz faz o mesmo)', $('cf_tlmethod').value === 'moj');

// ---- RELÓGIO DO TL (05/11/2026, docs/PACOTE.md "Relógio do TL"): TLCLOCK wall (padrão) | cpu + WALLTL; DENTRO do
// tl-checksum, então entra no FIM do conf (só o TLMETHOD vai ao topo)
load('CALIBRATIONTL=5');
ck('sem TLCLOCK: parede, e o teto mínimo escondido', $('cf_tlclock').value === 'wall' && $('cf_walltl_box').hidden === true);
out = save();
ck('salvar sem mexer não grava TLCLOCK nem WALLTL', !has(out, 'TLCLOCK') && !has(out, 'WALLTL'));
$('cf_tlclock').value = 'cpu'; out = save();
ck('cpu entra no FIM do conf', out === 'CALIBRATIONTL=5\nTLCLOCK=cpu');
ck('…e o teto mínimo de parede aparece', $('cf_walltl_box').hidden === false);
$('cf_walltl').value = '8'; out = save();
ck('WALLTL gravado', confVal(out, 'WALLTL') === '8');
load('TLCLOCK="CPU"\nWALLTL=10');
ck('lê cpu com aspas e maiúscula, e o WALLTL', $('cf_tlclock').value === 'cpu' && $('cf_walltl').value === '10');
load('TLCLOCK=parede');
ck('valor desconhecido aparece como parede (o juiz faz o mesmo)', $('cf_tlclock').value === 'wall');
load('TLCLOCK=cpu\nCPUNEEDED=4');
ck('cpu com CPUNEEDED=4: aviso vermelho mesmo sem judge_capacity', $('cf_cpu_warn').kids.length === 1 && $('cf_cpu_warn').kids[0].cls === 'pill no' && $('cf_cpu_warn').kids[0].text.includes('soma as threads'));
load('TLCLOCK=wall\nCPUNEEDED=4');
ck('parede com CPUNEEDED=4: sem aviso', $('cf_cpu_warn').kids.length === 0);
load('CALIBRATIONTL=5'); $('cf_tlmethod').value = 'kattis'; $('cf_tlclock').value = 'cpu'; out = save();
ck('os dois juntos: TLMETHOD no topo, TLCLOCK no fim', out.split('\n')[0] === 'TLMETHOD=kattis' && out.split('\n').pop() === 'TLCLOCK=cpu');

// ---- TL ÚNICO (05/11/2026, docs/PACOTE.md "TL único"): TLUNIFIED tri-estado, ausente = por linguagem
load('CALIBRATIONTL=5');
ck('sem TLUNIFIED: desmarcado; salvar não grava', $('cf_tlunified').checked === false && !has(save(), 'TLUNIFIED'));
$('cf_tlunified').checked = true; out = save();
ck('marcar grava TLUNIFIED=y no fim do conf (dentro do tl-checksum: recalibra)', out === 'CALIBRATIONTL=5\nTLUNIFIED=y');
load('TLUNIFIED=y'); ck('lê y como marcado', $('cf_tlunified').checked === true);
$('cf_tlunified').checked = false; out = save();
ck('desmarcar com a linha presente grava n explícito', confVal(out, 'TLUNIFIED') === 'n');

// ---- AVISO da aba Limites contra os juízes de hoje (judge_capacity; incidente de 30/09/2026: MEMLIMITMB=262144)
const kids = (id) => $(id).kids.map((k) => k.cls + '|' + k.text);
load('MEMLIMITMB=262144');
ck('sem judge_capacity (antes de o status chegar) não avisa nada', kids('cf_mem_warn').length === 0);
JCAP = { judges: 1, max_mem_mb: 253768, slot_mem_mb: 9337, max_cpus: 27, max_node_cpus: 14 };
load('MEMLIMITMB=262144');
ck('MEMLIMITMB=262144: vermelho, nenhum juiz comporta, a unidade é MB', kids('cf_mem_warn').length === 1 && kids('cf_mem_warn')[0].startsWith('pill no|') && kids('cf_mem_warn')[0].includes('~253768 MB') && kids('cf_mem_warn')[0].includes('não 262144'));
load('MEMLIMITMB=20000');
ck('MEMLIMITMB=20000: amarelo, ~3 slots por teste', kids('cf_mem_warn').length === 1 && kids('cf_mem_warn')[0].startsWith('pill warn|') && kids('cf_mem_warn')[0].includes('~3 slots'));
load('MEMLIMITMB=1024');
ck('MEMLIMITMB=1024: nada', kids('cf_mem_warn').length === 0);
load('CPUNEEDED=40');
ck('CPUNEEDED=40 num juiz de 27: vermelho', kids('cf_cpu_warn').length === 1 && kids('cf_cpu_warn')[0].includes('o maior tem 27'));
load('CPUNEEDED=20\nSAMENUMA=y');
ck('CPUNEEDED=20 + SAMENUMA com nó de 14: vermelho', kids('cf_cpu_warn').length === 1 && kids('cf_cpu_warn')[0].includes('14 CPUs'));
JCAP = null;
print(`RESULT: ${PASS} passed, ${FAIL} failed`);
JS
} > "$W/t.js"
out="$("$JSRUN" "$W/t.js" 2>&1)"; printf '%s\n' "$out"
# SALVAR relê o painel de validação/calibração: trocar o TLMETHOD vale na hora, e sem a releitura o painel seguia
# no método de antes até recarregar a página (achado na verificação ao vivo dos métodos de TL, 26/10/2026)
sv="$(awk 'index($0,"async function save(")==1{f=1} f&&index($0,"async function act(")==1{exit} f' "$WEB/problemas/editar.js")"
svok=0; grep -qE 'loadValidation\(\)\.then\(.*\.then\(ensurePolling' <<<"$sv" && svok=1   # (o meio é o recalibIfOutdated)
if (( svok )); then echo "  ok: salvar relê o painel de calibração"; else echo "FALHOU: salvar não relê o painel de calibração (loadValidation)"; fi
grep -q 'RESULT: [0-9]* passed, 0 failed' <<<"$out" && (( svok ))
