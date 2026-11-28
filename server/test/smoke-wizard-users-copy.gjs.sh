#!/bin/bash
# smoke-wizard-users-copy.gjs.sh — as telas de "levar as contas de um contest" (28/11/2026, users_copy_from) RODANDO, com
# a API simulada: o passo 3 (web/treino/criar/steps/usuarios.js), a cópia fiel do passo 0 (steps/inicio.js) e a tela de
# conclusão (showResult do criar.js). Afirma:
#   • o seletor do passo 3 só oferece contest com contas e NÃO compartilhado (o servidor recusaria), e escolher grava no
#     rascunho; um valor já no rascunho que não está na lista continua escolhido;
#   • na cópia fiel, "levar as contas" e "usar as contas do Treino Livre" se excluem, e o pedido leva users_copy_from = o
#     contest copiado (sem users_from);
#   • a conclusão diz quantas vieram, de onde, quem ficou de fora e por quê, e que o admin ficou com a senha de lá — e
#     não mostra senha nenhuma.
set -u
command -v gjs >/dev/null 2>&1 || { echo "wizard-users-copy: gjs ausente — pulando"; exit 0; }
WEB="$(cd "$(dirname "$(readlink -f "$0")")/../../web" && pwd)"; CJ="$WEB/treino/criar/criar.js"
strip(){ sed -E '/^import /d; s/^export (async )?(function|const|let|class) /\1\2 /; /^export \{/d' "$1"; }
JS="$(mktemp --suffix=.js)"; trap 'rm -f "$JS"' EXIT
{ cat <<'EOF'
function N(tag){ this.tagName=tag; this.nodeType=1; this.children=[]; this.attrs={}; this.style={}; this._ev={}; this.parentNode=null; this._text=''; }
N.prototype.append=function(){ for (const k of arguments) { if (Array.isArray(k)) { this.append(...k); continue; } if (k && typeof k==='object') { k.parentNode=this; this.children.push(k); } else if (k!=null) this.children.push({nodeType:3,text:String(k)}); } };
N.prototype.setAttribute=function(k,v){ this.attrs[k]=String(v); };
N.prototype.removeAttribute=function(k){ delete this.attrs[k]; };
N.prototype.addEventListener=function(t,f){ (this._ev[t]=this._ev[t]||[]).push(f); };
N.prototype.fire=function(t){ return Promise.all((this._ev[t]||[]).map(f=>f({target:this, preventDefault(){}}))); };
N.prototype.all=function(){ const o=[]; for (const c of this.children) if (c.nodeType===1) { o.push(c); o.push(...c.all()); } return o; };
Object.defineProperty(N.prototype,'className',{set(v){this.attrs['class']=v},get(){return this.attrs['class']||''}});
Object.defineProperty(N.prototype,'innerHTML',{set(v){this.children=[]},get(){return ''}});
Object.defineProperty(N.prototype,'textContent',{set(v){this._text=String(v);this.children=[]},
  get(){ let t=this._text; for (const c of this.children) t+= c.nodeType===3 ? c.text : c.textContent; return t; }});
Object.defineProperty(N.prototype,'value',{set(v){this._v=String(v)},get(){ return this._v!==undefined ? this._v : (this.attrs.value||''); }});
Object.defineProperty(N.prototype,'options',{get(){ return this.children.filter(c=>c.tagName==='option'); }});
globalThis.document={ createElement:(t)=>new N(t), createTextNode:(t)=>({nodeType:3,text:String(t),textContent:String(t)}) };
globalThis.confirm=()=>true;
function T(pt){ return pt; }
function parseUsers(){ return []; } function downloadCsv(){}
function contestLoginHref(c){ return '/contest/?c='+c; } function requiresText(){ return ''; }
const app = new N('div');
EOF
  strip "$WEB/shared/dom.js"; strip "$WEB/treino/criar/steps/usuarios.js"; strip "$WEB/treino/criar/steps/inicio.js"
  sed -n '/^function showResult(/,/^}/p' "$CJ"
  cat <<'EOF'
let pass=0, fail=0; const ck=(m,ok,d)=>{ if (ok) { print('  ok: '+m); pass++; } else { print('  FAIL: '+m+' :: '+(d||'')); fail++; } };
const J=(x)=>JSON.stringify(x);
const tick=async()=>{ for (let i=0;i<10;i++) await Promise.resolve(); };
const MINE={contests:[
  {id:'compart', name:'Compartilhado', users_from:'treino', accounts:12},
  {id:'vazio', name:'Sem contas', users_from:null, accounts:0},
  {id:'turma1', name:'Turma 1', users_from:null, accounts:29}]};
let POSTS=[];
const api={ get: async (p)=> p.includes('/mine') ? MINE : (p.includes('/templates') ? {templates:[]} : {}),
            post: async (p,b)=>{ POSTS.push({p,b}); return {success:true, contest_id:'novo'}; } };
(async () => {
  // --- passo 3 ---
  const d={ userMode:'own', users:[], usersFrom:'treino', sharedAck:false, usersCopyFrom:'' };
  const st=makeStepUsuarios({ draft:d, api, genPasswords: async()=>[] }); await tick();
  const sel=st.el.all().filter(n=>n.tagName==='select')[0];
  ck('passo 3: o seletor só oferece contest com contas e não compartilhado', sel && J(sel.options.map(o=>o.attrs.value))==='["","turma1"]', sel && J(sel.options.map(o=>o.attrs.value)));
  sel.value='turma1'; await sel.fire('change');
  ck('…escolher grava no rascunho', d.usersCopyFrom==='turma1');
  const d2={ userMode:'own', users:[], usersFrom:'treino', sharedAck:false, usersCopyFrom:'antigo' };
  const st2=makeStepUsuarios({ draft:d2, api, genPasswords: async()=>[] }); await tick();
  const sel2=st2.el.all().filter(n=>n.tagName==='select')[0];
  ck('…valor do rascunho fora da lista continua escolhido', sel2.value==='antigo' && sel2.options.some(o=>o.attrs.value==='antigo'));
  // --- cópia fiel (passo 0) ---
  let RES=null;
  const ini=makeStepInicio({ api, perm:{ reserved_id_prefixes:['icpc'], is_superadmin:false }, goto(){}, applyExport(){}, applyTemplate(){}, showResult(r){ RES=r; } });
  await tick();
  const card=ini.el.all().filter(n=>n.className==='start-card' && n.textContent.includes('Duplicar um contest meu'))[0];
  const boxes=card.all().filter(n=>n.tagName==='input' && n.attrs.type==='checkbox');
  const shared=boxes[0], copy=boxes[boxes.length-1];
  const copyLabel=copy.parentNode.textContent;
  ck('cópia fiel: a caixa "levar as contas deste contest"', copyLabel.includes('levar as contas deste contest') && copyLabel.includes('mesmas senhas'), copyLabel);
  shared.checked=true; await shared.fire('change');
  copy.checked=true; await copy.fire('change');
  ck('…marcar "levar as contas" desmarca o compartilhar', copy.checked===true && shared.checked===false);
  shared.checked=true; await shared.fire('change');
  ck('…e marcar o compartilhar desmarca o "levar"', shared.checked===true && copy.checked===false);
  shared.checked=false; await shared.fire('change'); copy.checked=true; await copy.fire('change');
  const dsel=card.all().filter(n=>n.tagName==='select')[0]; dsel.value='turma1';
  const go=card.all().filter(n=>n.tagName==='button' && n.textContent.includes('Cópia fiel agora'))[0];
  await go.fire('click'); await tick();
  const dup=POSTS.filter(x=>x.p.includes('/duplicate'))[0];
  ck('…o pedido leva users_copy_from = o contest copiado, sem users_from', dup && dup.b.from==='turma1' && dup.b.users_copy_from==='turma1' && !('users_from' in dup.b), dup && J(dup.b));
  // --- conclusão ---
  showResult({ contest_id:'novo', problems:3, admin_login:'prof.admin', admin_copied:true, admin_reused:false, admin_password:null,
    users_copy:{ from:'turma1', copied:29, roles:1, kept_passwords:true, skipped:[{login:'dis1',reason:'disabled'},{login:'dq1',reason:'disqualified'}] },
    users:[], users_count:0, modules_skipped:[], url:'/contest/?c=novo', scoreboard_url:'/contest/score/?c=novo' });
  const txt=app.textContent;
  ck('conclusão: quantas vieram e de onde', txt.includes('29 conta(s) levada(s) de "turma1" com as mesmas senhas (1 de papel)'), txt);
  ck('…quem ficou de fora e por quê', txt.includes('Ficaram de fora: dis1 (desabilitada), dq1 (desclassificada)'));
  ck('…o admin com a senha de lá, sem mostrar senha', txt.includes('a mesma senha que já tinha no contest "turma1"') && !txt.includes(' · senha: ') && !txt.includes('null'));
  print(''); print('RESULT: '+pass+' passed, '+fail+' failed');
  imports.system.exit(fail>0?1:0);
})().catch(e=>{ print('ERRO: '+e+'\n'+e.stack); imports.system.exit(2); });
EOF
} > "$JS"
gjs "$JS"
