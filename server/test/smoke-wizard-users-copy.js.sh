#!/bin/bash
# smoke-wizard-users-copy.js.sh — as telas de "levar as contas de um contest" (28/11/2026, users_copy_from) RODANDO, com
# a API simulada: o passo 3 (web/treino/criar/steps/usuarios.js), a cópia fiel do passo 0 (steps/inicio.js) e a tela de
# conclusão (showResult do criar.js). Afirma:
#   • o seletor do passo 3 só oferece contest com contas e NÃO compartilhado (o servidor recusaria), e escolher grava no
#     rascunho; um valor já no rascunho que não está na lista continua escolhido;
#   • no cartão de duplicar (05/12/2026, relato do Daniel Saad) as contas se escolhem ANTES dos botões e valem para os
#     DOIS: "nenhuma" é o padrão; origem compartilhada ou sem contas desliga o "levar"; "Revisar passo a passo" já leva
#     a escolha ao rascunho (passo 3) e o "Entendi" do compartilhar; a cópia fiel manda users_copy_from = o contest;
#   • o passo 4 com o admin VINDO DA CÓPIA (adminFromCopy): só o resumo e o "usar outro admin"; regra nos casos-limite;
#   • a conclusão diz quantas vieram, de onde, quem ficou de fora e por quê, e que o admin ficou com a senha de lá — e
#     não mostra senha nenhuma.
set -u
JSRUN="$(dirname "$(readlink -f "$0")")/js-run"
command -v node >/dev/null 2>&1 || { echo "wizard-users-copy: node ausente — pulando"; exit 0; }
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
  strip "$WEB/shared/dom.js"; strip "$WEB/treino/criar/steps/usuarios.js"; strip "$WEB/treino/criar/steps/inicio.js"; strip "$WEB/treino/criar/steps/admin.js"
  sed -n '/^function showResult(/,/^}/p' "$CJ"
  cat <<'EOF'
let pass=0, fail=0; const ck=(m,ok,d)=>{ if (ok) { print('  ok: '+m); pass++; } else { print('  FAIL: '+m+' :: '+(d||'')); fail++; } };
const J=(x)=>JSON.stringify(x);
const tick=async()=>{ for (let i=0;i<10;i++) await Promise.resolve(); };
const MINE={contests:[
  {id:'compart', name:'Compartilhado', users_from:'treino', accounts:12},
  {id:'vazio', name:'Sem contas', users_from:null, accounts:0},
  {id:'turma1', name:'Turma 1', users_from:null, accounts:29, admin_logins:['danielsaad.admin']}]};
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
  // --- cartão de duplicar (passo 0) ---
  let RES=null, WENT=null; const D0={ userMode:'own', users:[], usersFrom:'treino', sharedAck:false, usersCopyFrom:'', adminOverride:true, admin:{login:'danielsaad.admin', password:''} };
  const ictx={ api, draft:D0, perm:{ reserved_id_prefixes:['icpc'], is_superadmin:false }, goto(i){ WENT=i; }, applyExport(){}, applyTemplate(){}, showResult(r){ RES=r; } };
  const ini=makeStepInicio(ictx);
  await tick();
  const card=ini.el.all().filter(n=>n.className==='start-card' && n.textContent.includes('Duplicar um contest meu'))[0];
  const radios=card.all().filter(n=>n.tagName==='input' && n.attrs.type==='radio');
  const [copy, shared, none]=radios;
  const ack=card.all().filter(n=>n.tagName==='input' && n.attrs.type==='checkbox')[0];
  const pick=async (r)=>{ radios.forEach(x=>{ x.checked=(x===r); }); await r.fire('change'); };
  const dsel=card.all().filter(n=>n.tagName==='select')[0];
  const btnOf=(t)=>card.all().filter(n=>n.tagName==='button' && n.textContent.includes(t))[0];
  ck('as contas vêm ANTES dos botões, em rádio, com "nenhuma" marcada por padrão', radios.length===3 && none.checked===true && card.textContent.indexOf('Contas do contest novo')<card.textContent.indexOf('Revisar passo a passo'));
  dsel.value='compart'; await dsel.fire('change');
  ck('origem compartilhada: "levar as contas" desligado, com o motivo', copy.disabled===true && card.textContent.includes('usa as contas do Treino Livre'));
  dsel.value='turma1'; await dsel.fire('change');
  ck('origem com contas: "levar" ligado, com quantas', copy.disabled===false && card.textContent.includes('29 conta(s)'));
  await pick(copy); await btnOf('Revisar passo a passo').fire('click'); await tick();
  ck('"Revisar passo a passo" leva a escolha ao rascunho (o passo 3 chega pronto)', WENT===1 && D0.usersCopyFrom==='turma1' && D0.userMode==='own' && D0.adminOverride===false, J(D0));
  await pick(shared); WENT=null; await btnOf('Revisar passo a passo').fire('click'); await tick();
  ck('compartilhar sem o "Entendi": não segue', WENT===null);
  ack.checked=true; await btnOf('Revisar passo a passo').fire('click'); await tick();
  ck('…com o "Entendi": o rascunho vai compartilhado, com o aceite', WENT===1 && D0.userMode==='shared' && D0.sharedAck===true && D0.usersCopyFrom==='');
  await pick(none); await btnOf('Revisar passo a passo').fire('click'); await tick();
  ck('"nenhuma": contas próprias, nada a levar', D0.userMode==='own' && D0.usersCopyFrom==='');
  await pick(copy); await btnOf('Criar cópia fiel agora').fire('click'); await tick();
  const dup=POSTS.filter(x=>x.p.includes('/duplicate'))[0];
  ck('a cópia fiel respeita a MESMA escolha: users_copy_from = o contest, sem users_from', dup && dup.b.from==='turma1' && dup.b.users_copy_from==='turma1' && !('users_from' in dup.b), dup && J(dup.b));
  // --- passo 4: o admin que vem da cópia ---
  const A=(o)=>Object.assign({ userMode:'own', usersCopyFrom:'turma1', adminOverride:false, admin:{login:'danielsaad.admin', password:''} }, o);
  ck('adminFromCopy: o admin existe lá e a senha está vazia', J(adminFromCopy(A({}), MINE.contests))==='{"login":"danielsaad.admin","from":"turma1"}');
  ck('…login sem o sufixo também conta', adminFromCopy(A({admin:{login:'danielsaad', password:''}}), MINE.contests)!==null);
  ck('…senha digitada, outro admin, sem "levar", compartilhado ou "usar outro": null',
    [A({admin:{login:'danielsaad.admin', password:'x'}}), A({admin:{login:'outro.admin', password:''}}), A({usersCopyFrom:''}), A({userMode:'shared'}), A({adminOverride:true})].every(d=>adminFromCopy(d, MINE.contests)===null));
  let G4=null; const sctx={ draft:A({}), mine:MINE.contests, goto(i){ G4=i; }, stepIndex(id){ return id==='admin'?4:-1; }, genPasswords: async()=>[] };
  const s4=makeStepAdmin(sctx);
  ck('passo 4 com o admin da cópia: só o resumo, sem formulário', s4.el.textContent.includes('danielsaad.admin') && s4.el.textContent.includes('vem do contest "turma1" com a mesma senha') && s4.el.all().filter(n=>n.tagName==='input').length===0, s4.el.textContent);
  await s4.el.all().filter(n=>n.tagName==='button' && n.textContent.includes('usar outro admin'))[0].fire('click');
  ck('…"usar outro admin ou outra senha" reabre o formulário', sctx.draft.adminOverride===true && G4===4 && makeStepAdmin(sctx).el.all().filter(n=>n.tagName==='input').length>=3);
  // --- conclusão ---
  showResult({ contest_id:'novo', problems:3, admin_login:'prof.admin', admin_copied:true, admin_reused:false, admin_password:null,
    users_copy:{ from:'turma1', copied:29, roles:1, kept_passwords:true, skipped:[{login:'dis1',reason:'disabled'},{login:'dq1',reason:'disqualified'}] },
    users:[], users_count:0, modules_skipped:[], url:'/contest/?c=novo', scoreboard_url:'/contest/score/?c=novo' });
  const txt=app.textContent;
  ck('conclusão: quantas vieram e de onde', txt.includes('29 conta(s) levada(s) de "turma1" com as mesmas senhas (1 de papel)'), txt);
  ck('…quem ficou de fora e por quê', txt.includes('Ficaram de fora: dis1 (desabilitada), dq1 (desclassificada)'));
  ck('…o admin com a senha de lá, sem mostrar senha', txt.includes('a mesma senha que já tinha no contest "turma1"') && !txt.includes(' · senha: ') && !txt.includes('null'));
  print(''); print('RESULT: '+pass+' passed, '+fail+' failed');
  process.exit(fail>0?1:0);
})().catch(e=>{ print('ERRO: '+e+'\n'+e.stack); process.exit(2); });
EOF
} > "$JS"
"$JSRUN" "$JS"
