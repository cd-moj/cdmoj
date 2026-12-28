#!/bin/bash
# smoke-backup-note.js.sh — a página de backup do competidor (web/contest/backup/backup.js) num DOM
# falso, com a API FALSA. Prende a OBSERVAÇÃO (16/12/2026):
#   · linha COM observação: a observação é o título e o nome do arquivo vai na linha de baixo;
#   · linha SEM observação: o nome do arquivo é o título (como antes);
#   · observação HOSTIL sai como TEXTO (o DOM falso proíbe innerHTML com conteúdo e o atributo html);
#   · o campo corta em 120 caracteres (code points) e o contador avisa perto do teto;
#   · guardar manda {filename, file_b64, note} com a observação aparada; sem observação, sem a chave;
#   · depois de guardar, o campo e o contador zeram; Enter no campo guarda.
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
W="$ROOT/web"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "backup-note: node ausente — pulando"; exit 0; }
strip(){ sed -E '/^import /d; s/^export (async )?(function|const|let|class) /\1\2 /; /^export \{/d' "$1"; }
{ cat <<'JS'
function FakeNode(tag){ this.tagName=String(tag).toUpperCase(); this.nodeType=1; this.children=[]; this.attrs={}; this._ev={}; this._cls=new Set(); this.style={}; this.value=''; this.disabled=false; this.files=null;
  const self=this; this.classList={ toggle(c,on){ if (on) self._cls.add(c); else self._cls.delete(c); }, contains(c){ return self._cls.has(c); } }; }
FakeNode.prototype.append=function(){ for (const k of arguments) this.children.push(typeof k==='object'?k:{nodeType:3,text:String(k)}); };
FakeNode.prototype.setAttribute=function(k,v){ if(k==='class') this._cls=new Set(String(v).split(/\s+/).filter(Boolean)); if (k==='html') throw new Error('html proibido'); this.attrs[k]=v; if (k==='id') this.id=v; };
FakeNode.prototype.addEventListener=function(t,f){ (this._ev[t]=this._ev[t]||[]).push(f); };
FakeNode.prototype.fire=async function(t,ev){ for (const f of (this._ev[t]||[])) await f(ev||{ preventDefault(){} }); };
FakeNode.prototype.click=async function(){ await this.fire('click'); };
FakeNode.prototype._all=function(){ const o=[]; for (const c of this.children) if (c.nodeType===1){ o.push(c); o.push(...c._all()); } return o; };
FakeNode.prototype.q=function(cls){ return this._all().filter(n=>n._cls.has(cls)); };
Object.defineProperty(FakeNode.prototype,'className',{set(v){this.setAttribute('class',v)},get(){return [...this._cls].join(' ')}});
Object.defineProperty(FakeNode.prototype,'innerHTML',{set(v){ if (v) throw new Error('innerHTML com conteúdo: '+v); this.children=[]; }, get(){ return ''; }});
Object.defineProperty(FakeNode.prototype,'textContent',{set(v){ this.children=[{nodeType:3,text:String(v)}]; }, get(){ return this.children.map(c=>c.nodeType===3?c.text:c.textContent).join(''); }});
const APP=new FakeNode('div');
globalThis.document={ createElement:(t)=>new FakeNode(t), createTextNode:(t)=>({nodeType:3,text:String(t)}), getElementById:(id)=>id==='app'?APP:null, body:new FakeNode('body') };
globalThis.location={ search:'?c=bk' }; globalThis.window={};
globalThis.URLSearchParams=class{ constructor(s){ this.m={}; String(s||'').replace(/^\?/,'').split('&').filter(Boolean).forEach(p=>{ const [k,v]=p.split('='); this.m[k]=v; }); } get(k){ return k in this.m ? this.m[k] : null; } };
function T(pt){ return pt; } function uiLocale(){ return 'pt-BR'; }
const now=Math.floor(Date.now()/1000);
let LIST=[ { id:'a1', name:'A.cpp', size:5120, time:now-60, note:'<img src=x onerror=alert(1)> & BIT' },
           { id:'b2', name:'B.py', size:10, time:now-120 } ];
let POSTS=[], GETS=0;
async function apiGet(p){ GETS++; return { backups: LIST }; }
async function apiPost(p, body){ POSTS.push(body); return { saved:true }; }
function getToken(){ return 'tok'; }
async function fileToBase64(f){ return 'Zm9v'; }
async function initContestShell(){ return { st:{ logged_in:true } }; }
function confirm(){ return false; } function alert(){}
JS
  strip "$W/shared/dom.js"; strip "$W/contest/backup/backup.js"
  cat <<'JS'
let PASS=0, FAIL=0; const ck=(n,c)=>{ if (c) PASS++; else { FAIL++; print('FALHOU: '+n); } };
const tick=()=>Promise.resolve();
(async () => {
  for (let i=0;i<20;i++) await tick();
  const rows=APP.q('bk-row');
  ck('duas linhas', rows.length===2);
  const lead0=rows[0].q('bk-lead')[0], meta0=rows[0].q('bk-meta')[0];
  ck('com observação: ela é o título (texto cru)', lead0 && lead0.textContent==='<img src=x onerror=alert(1)> & BIT' && !lead0._cls.has('bk-name'));
  ck('com observação: o nome do arquivo vai embaixo', meta0 && meta0.q('bk-file')[0] && meta0.q('bk-file')[0].textContent==='A.cpp' && /5 KB · /.test(meta0.textContent));
  const lead1=rows[1].q('bk-lead')[0], meta1=rows[1].q('bk-meta')[0];
  ck('sem observação: o nome é o título', lead1 && lead1.textContent==='B.py' && lead1._cls.has('bk-name'));
  ck('sem observação: sem chip de arquivo', meta1 && meta1.q('bk-file').length===0);
  const all=APP._all();
  const note=all.find(n=>n.id==='bkNote'), counter=APP.q('bk-count')[0];
  const file=all.find(n=>n.tagName==='INPUT' && n.attrs.type==='file');
  const btn=all.find(n=>n.tagName==='BUTTON' && n.textContent==='Guardar arquivo');
  ck('campo, contador, arquivo e botão existem', note && counter && file && btn);
  ck('rótulo aponta p/ o campo', all.some(n=>n.tagName==='LABEL' && n.attrs.for==='bkNote'));
  note.value='é'.repeat(130); await note.fire('input');
  ck('corta em 120 code points', [...note.value].length===120);
  ck('contador 120/120 avisando', counter.textContent==='120/120' && counter._cls.has('near'));
  note.value='😀'.repeat(50); await note.fire('input');
  ck('emoji conta como 1', counter.textContent==='50/120' && !counter._cls.has('near'));
  file.files=[{ name:'A.cpp' }]; note.value='  versão 2 com BIT  '; await note.fire('input');
  await btn.click(); for (let i=0;i<20;i++) await tick();
  const p=POSTS[POSTS.length-1];
  ck('POST leva a observação aparada', p && p.filename==='A.cpp' && p.file_b64==='Zm9v' && p.note==='versão 2 com BIT');
  ck('depois de guardar o campo zera', note.value==='' && counter.textContent==='0/120');
  file.files=[{ name:'B.py' }]; note.value='   ';
  await btn.click(); for (let i=0;i<20;i++) await tick();
  ck('sem observação o POST não leva a chave', POSTS.length===2 && !('note' in POSTS[1]));
  file.files=[{ name:'C.c' }]; note.value='via Enter';
  let prevented=false;
  await note.fire('keydown', { key:'Enter', isComposing:false, preventDefault(){ prevented=true; } }); for (let i=0;i<20;i++) await tick();
  ck('Enter no campo guarda', prevented && POSTS.length===3 && POSTS[2].note==='via Enter');
  print('RESULT: '+PASS+' passed, '+FAIL+' failed');
})().catch(e=>{ print('ERRO: '+e+'\n'+e.stack); print('RESULT: 0 passed, 1 failed'); });
JS
} > "$T/t.js"
out="$(timeout 60 "$JSRUN" "$T/t.js" 2>&1)"; printf '%s\n' "$out"
grep -q 'RESULT: [0-9]* passed, 0 failed' <<<"$out"
