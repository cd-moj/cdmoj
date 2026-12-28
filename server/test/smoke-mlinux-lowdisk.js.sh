#!/bin/bash
# smoke-mlinux-lowdisk.js.sh — o aviso de DISCO BAIXO da aba Máquinas (lowDiskBox, web/contest/admin/mlinux-tab.js;
# NutellaBoot 9d831b6, 03/12/2026): o destravar da sede e o comando para todas PULAM a máquina com pouco espaço e o
# serviço devolve `skipped`/`unverified`. Afirma, com a resposta do POST /contest/nutella:
#   • sem as listas: nenhum aviso (null);
#   • puladas: quantas, quais (mac, sede, espaço em GB) e como forçar; sem confirmação: à parte;
#   • várias sedes somam; item sem espaço vira "?"; resposta 2xx que o MOJ não leu = aviso de "ilegível", nunca silêncio.
set -u
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "mlinux-lowdisk: node ausente — pulando"; exit 0; }
WEB="$(cd "$(dirname "$(readlink -f "$0")")/../../web" && pwd)"
JS="$(mktemp --suffix=.js)"; trap 'rm -f "$JS"' EXIT
{ cat <<'EOF'
function N(tag){ this.tagName=tag; this.nodeType=1; this.children=[]; this.attrs={}; this.style={}; this._ev={}; this._text=''; }
N.prototype.append=function(){ for (const k of arguments) { if (Array.isArray(k)) { this.append(...k); continue; } if (k && typeof k==='object') this.children.push(k); else if (k!=null) this.children.push({nodeType:3,text:String(k)}); } };
N.prototype.setAttribute=function(k,v){ this.attrs[k]=String(v); };
N.prototype.addEventListener=function(){};
Object.defineProperty(N.prototype,'className',{set(v){this.attrs['class']=v},get(){return this.attrs['class']||''}});
Object.defineProperty(N.prototype,'textContent',{set(v){this._text=String(v);this.children=[]},
  get(){ let t=this._text; for (const c of this.children) t+= c.nodeType===3 ? c.text : c.textContent; return t; }});
globalThis.document={ createElement:(t)=>new N(t), createTextNode:(t)=>({nodeType:3,text:String(t),textContent:String(t)}) };
function T(pt){ return pt; }
EOF
  sed -E '/^import /d; s/^export (function|const|let|class) /\1 /; /^export \{/d' "$WEB/shared/dom.js"
  sed -n '/^const gbTxt = /p; /^export function lowDiskBox(/,/^}/p' "$WEB/contest/admin/mlinux-tab.js" | sed -E 's/^export function/function/'
  cat <<'EOF'
let pass=0, fail=0; const ck=(m,ok,d)=>{ if (ok) { print('  ok: '+m); pass++; } else { print('  FAIL: '+m+' :: '+(d||'')); fail++; } };
ck('lowDiskBox extraída do mlinux-tab.js', typeof lowDiskBox==='function');
ck('sem as listas: nenhum aviso', lowDiskBox({ sedes: { '26tsca': { status: 200, machines: 2 } } })===null && lowDiskBox({})===null);
const b=lowDiskBox({ sedes: {
  '26tsca': { status: 200, machines: 1, skipped: [{ mac: 'aa-bb-02', home_free_mb: 3072 }], unverified: [{ mac: 'aa-bb-01', home_free_mb: 9728 }] },
  '26tscb': { status: 200, machines: 0, skipped: [{ mac: 'cc-dd-01', home_free_mb: null }] } } });
const t=b ? b.textContent : '';
ck('puladas: quantas, quais, sede e espaço em GB', t.includes('⚠ 2 máquina(s) PULADA(S)') && t.includes('aa-bb-02 (26tsca, 3,0 GB)') && t.includes('cc-dd-01 (26tscb, ?)'), t);
ck('…e como forçar', t.includes('escolha a máquina acima e repita'));
ck('sem confirmação de disco: à parte', t.includes('1 máquina(s) sem confirmação de disco') && t.includes('aa-bb-01 (26tsca, 9,5 GB)'));
ck('caixa de aviso', b && b.className.includes('warn-box'));
const u=lowDiskBox({ sedes: { '26tsca': { status: 200, unreadable: true }, '26tscb': { status: 502, unreadable: true } } });
ck('resposta 2xx ilegível: avisa a sede (a recusada já aparece como recusa)', u && u.textContent.includes('Resposta ilegível do nutellaboot em: 26tsca') && !u.textContent.includes('26tscb'), u && u.textContent);
print(''); print('RESULT: '+pass+' passed, '+fail+' failed');
process.exit(fail>0?1:0);
EOF
} > "$JS"
"$JSRUN" "$JS"
