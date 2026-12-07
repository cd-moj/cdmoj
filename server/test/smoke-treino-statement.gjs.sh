#!/bin/bash
# smoke-treino-statement.gjs.sh — o enunciado do TREINO num idioma por vez (web/shared/statement-langs.js:
# stmtWanted, treinoStatements, treinoStmtChips; 07/12/2026). Roda o módulo fora do browser com o gjs (DOM falso
# mínimo). Afirma:
#   · servidor NOVO (`statement` de um idioma): começa nele; a troca busca uma vez e guarda (voltar não usa a rede);
#   · servidor ANTIGO (resposta completa, sem `statement`): escolhe e troca sem buscar nada — a página nova funciona
#     nos minutos entre o git pull e a imagem nova, e num rollback; a busca da troca respondida no formato antigo também;
#   · best(): o `?lang=` da URL que o problema não tem cede ao idioma lembrado que ele tem;
#   · cliques rápidos: o mais NOVO vence (a resposta velha que chega depois é descartada);
#   · falha na troca: o texto fica, o chip volta, aparece o aviso, e a escolha NÃO é lembrada.
# Sem gjs: pula (rc 0).
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
W="$ROOT/web"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
command -v gjs >/dev/null 2>&1 || { echo "treino-statement: gjs ausente — pulando"; exit 0; }
strip(){ sed -E '/^import /d; s/^export (async )?(function|const|let|class) /\1\2 /; /^export \{/d' "$1"; }
{ cat <<'JS'
function FakeNode(tag){ this.tagName=tag; this.nodeType=1; this.children=[]; this.attrs={}; this.dataset={}; this._ev={}; this._cls=new Set(); this.hidden=false; this.textContent=''; }
FakeNode.prototype.append=function(){ for (const k of arguments) this.children.push(typeof k==='object'?k:{nodeType:3,text:String(k)}); };
FakeNode.prototype.setAttribute=function(k,v){ if(k==='class'){ this._cls=new Set(String(v).split(/\s+/).filter(Boolean)); } this.attrs[k]=v; };
FakeNode.prototype.addEventListener=function(t,f){ (this._ev[t]=this._ev[t]||[]).push(f); };
FakeNode.prototype.click=function(){ for (const f of (this._ev.click||[])) f({}); };
FakeNode.prototype._all=function(){ const o=[]; for (const c of this.children) if (c.nodeType===1){ o.push(c); o.push(...c._all()); } return o; };
FakeNode.prototype.querySelectorAll=function(sel){ const cls=sel.replace(/^\./,''); return this._all().filter(n=>n._cls.has(cls)); };
Object.defineProperty(FakeNode.prototype,'className',{set(v){this.setAttribute('class',v)},get(){return [...this._cls].join(' ')}});
Object.defineProperty(FakeNode.prototype,'classList',{get(){ const s=this._cls; return { contains:(c)=>s.has(c), toggle:(c,on)=>{ if(on===undefined) on=!s.has(c); on?s.add(c):s.delete(c); return on; }, add:(c)=>s.add(c), remove:(c)=>s.delete(c) }; }});
globalThis.document={ createElement:(t)=>new FakeNode(t), createTextNode:(t)=>({nodeType:3,text:String(t)}) };
globalThis.localStorage={ _m:{}, getItem(k){ return k in this._m ? this._m[k] : null; }, setItem(k,v){ this._m[k]=String(v); } };
globalThis.location={search:''};
globalThis.URLSearchParams=class{ constructor(s){ this.m={}; String(s||'').replace(/^\?/,'').split('&').forEach((kv)=>{ const [k,v]=kv.split('='); if(k) this.m[k]=v||''; }); } get(k){ return k in this.m ? this.m[k] : null; } };
function T(pt,en){ return pt; } function getLang(){ return 'pt'; }
JS
  strip "$W/shared/dom.js"; strip "$W/shared/statement-langs.js"
  cat <<'JS'
let pass=0, fail=0;
const ck=(name, cond, got)=>{ if (cond) pass++; else { fail++; print('  FAIL: '+name+' :: '+JSON.stringify(got)); } };
const flush=async()=>{ for (let i=0;i<20;i++) await null; };
const defer=()=>{ let res, rej; const p=new Promise((a,b)=>{res=a;rej=b;}); return {p,res,rej}; };
const S=(lang,body)=>({lang, title:'T-'+lang, html_b64:body||lang});
const chipOf=(chips,l)=>chips.querySelectorAll('.stmt-chip').find((b)=>b.dataset.lang===l);
const active=(chips)=>chips.querySelectorAll('.stmt-chip').filter((b)=>b.classList.contains('active')).map((b)=>b.dataset.lang).join(',');
const errOf=(chips)=>chips.querySelectorAll('.stmt-err')[0];
async function main(){
  // stmtWanted: URL › lembrado › pt (antes de saber quais idiomas o problema tem)
  location.search=''; localStorage._m={};      ck('wanted sem nada = pt', stmtWanted()==='pt', stmtWanted());
  localStorage._m={moj_stmt_lang:'es'};         ck('wanted = o lembrado', stmtWanted()==='es', stmtWanted());
  location.search='?lang=en';                   ck('wanted = o da URL', stmtWanted()==='en', stmtWanted());
  location.search='?lang=xx';                   ck('wanted ignora URL inválida', stmtWanted()==='es', stmtWanted());
  location.search=''; localStorage._m={};

  // --- servidor NOVO ---
  let calls=[];
  const pNew={ title:'Eco', statement_langs:['pt','en','es'], statement:S('en','EN0') };
  const st=treinoStatements(pNew, (l)=>{ calls.push(l); return Promise.resolve({success:true, statement:S(l,l.toUpperCase()+'1')}); });
  ck('novo: começa no servido', st.first.lang==='en' && st.first.html_b64==='EN0', st.first);
  localStorage._m={moj_stmt_lang:'en'};   // o que fez a página pedir `lang=en`
  const b0=await st.best(); ck('novo: best() = o servido, sem buscar', b0===st.first && calls.length===0, {b0, calls});
  localStorage._m={};
  const es1=await st.get('es'); const es2=await st.get('es');
  ck('novo: troca busca UMA vez e guarda', es1.html_b64==='ES1' && es2===es1 && calls.join()==='es', {calls, es1});
  const en=await st.get('en'); ck('novo: o primeiro já está guardado', en.html_b64==='EN0' && calls.length===1, calls);
  // a busca da troca respondida no formato ANTIGO (servidor velho ignorou o part)
  const stOld=treinoStatements({ statement_langs:['pt','es'], statement:S('pt','PT0') },
    ()=>Promise.resolve({success:true, title:'Eco', statement_html_b64:'PTF', statements:{es:{title:'Eco-es', html_b64:'ESF'}}}));
  const esf=await stOld.get('es'); ck('novo: troca respondida no formato antigo', esf.lang==='es' && esf.html_b64==='ESF' && esf.title==='Eco-es', esf);

  // --- servidor ANTIGO (resposta completa) ---
  localStorage._m={moj_stmt_lang:'en'};
  let fcalls=0;
  const pOld={ title:'Eco', statement_langs:['pt','en'], statement_html_b64:'PTF', statements:{en:{title:'Echo', html_b64:'ENF'}} };
  const so=treinoStatements(pOld, ()=>{ fcalls++; return Promise.reject(new Error('não devia buscar')); });
  ck('antigo: escolhe pelo lembrado (en)', so.first.lang==='en' && so.first.html_b64==='ENF' && so.first.title==='Echo', so.first);
  const spt=await so.get('pt'); ck('antigo: troca sem buscar', spt.html_b64==='PTF' && spt.lang==='pt' && fcalls===0, {spt, fcalls});
  const sxx=await so.get('es'); ck('antigo: idioma que não tem cai no PT', sxx.lang==='pt', sxx);
  localStorage._m={};

  // --- best(): URL pede um idioma que o problema não tem, o lembrado ele tem ---
  location.search='?lang=es'; localStorage._m={moj_stmt_lang:'en'};
  calls=[];
  const sb=treinoStatements({ statement_langs:['pt','en'], statement:S('pt','PT0') }, (l)=>{ calls.push(l); return Promise.resolve({statement:S(l,'B'+l)}); });
  const b=await sb.best(); ck('best: o lembrado existente vence o pt de reserva', b.lang==='en' && calls.join()==='en', {b, calls});
  const sbf=treinoStatements({ statement_langs:['pt','en'], statement:S('pt','PT0') }, ()=>Promise.reject(new Error('rede')));
  const bf=await sbf.best(); ck('best: busca falhou = fica o primeiro', bf.lang==='pt', bf);
  location.search=''; localStorage._m={};

  // --- chips: cliques rápidos, o mais novo vence ---
  const d={ es:defer(), pt:null };
  const seen=[];
  const sc=treinoStatements({ statement_langs:['pt','en','es'], statement:S('en','EN0') },
    (l)=> l==='es' ? d.es.p : Promise.resolve({statement:S(l,'X'+l)}));
  const chips=treinoStmtChips(sc, 'en', (s)=>seen.push(s.lang));
  ck('chips: começa com o servido ativo', active(chips)==='en', active(chips));
  chipOf(chips,'es').click(); ck('chips: acende no clique', active(chips)==='es', active(chips));
  chipOf(chips,'pt').click(); await flush();
  ck('chips: o pt (mais novo) chegou e foi mostrado', seen.join()==='pt' && active(chips)==='pt', {seen, a:active(chips)});
  d.es.res({statement:S('es','LATE')}); await flush();
  ck('chips: o es (velho) chegou depois e foi DESCARTADO', seen.join()==='pt' && active(chips)==='pt', {seen, a:active(chips)});
  ck('chips: lembrou o pt', localStorage.getItem('moj_stmt_lang')==='pt', localStorage._m);
  chipOf(chips,'es').click(); await flush();
  ck('chips: voltar ao es usa o guardado (chegou atrasado mas ficou no cache)', seen.join()==='pt,es', seen);

  // --- falha: o texto fica, o chip volta, aviso, sem lembrar ---
  localStorage._m={};
  const seen2=[];
  const sf=treinoStatements({ statement_langs:['pt','en'], statement:S('pt','PT0') }, ()=>Promise.reject(new Error('rede')));
  const chf=treinoStmtChips(sf, 'pt', (s)=>seen2.push(s.lang));
  ck('falha: aviso escondido no início', errOf(chf) && errOf(chf).hidden===true, errOf(chf) && errOf(chf).hidden);
  chipOf(chf,'en').click(); await flush();
  ck('falha: nada mostrado, chip voltou ao pt', seen2.length===0 && active(chf)==='pt', {seen2, a:active(chf)});
  ck('falha: aviso visível com texto', errOf(chf).hidden===false && /Não foi possível/.test(errOf(chf).textContent), errOf(chf).textContent);
  ck('falha: a escolha NÃO foi lembrada', localStorage.getItem('moj_stmt_lang')===null, localStorage._m);
  ck('um idioma só: sem chips', treinoStmtChips(treinoStatements({statement_langs:['pt'], statement:S('pt')}, null), 'pt', ()=>{}).children.length===0, null);
}
const loop = new imports.gi.GLib.MainLoop(null, false);
main().catch((e)=>{ print('  FAIL: exceção '+e+' '+(e.stack||'')); fail++; }).finally(()=>{ print('RESULT: '+pass+' passed, '+fail+' failed'); loop.quit(); });
loop.run();
JS
} > "$T/t.js"
out="$(gjs "$T/t.js" 2>&1)"; echo "$out" | grep -E "FAIL|RESULT"
grep -q "RESULT: .* 0 failed" <<<"$out"
