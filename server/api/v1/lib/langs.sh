# lib/langs.sh — whitelist de LINGUAGENS de um problema: resolução da cadeia + canonicalização.
# FONTE ÚNICA: a listagem (/contest/problems) e o ENFORCEMENT (/submit, /contest/offline-submit)
# usam as MESMAS funções — se divergirem, a UI oferece o que a API recusa (ou vice-versa).
# A whitelist é FORÇADA pela API (regra da casa: acesso é da API, nunca só da interface);
# o filtro do dropdown na web é só conveniência.

# _lang_canon <token> -> id canônico minúsculo (mesma tabela do acervo: problem-stats,
# write_meta; gêmea de mojtools/lang-canon.sh): variantes de C++ (cc, cxx, c++, hpp) fundem em
# cpp, H em c, PY3/PY2 legado em py. `lang_canon_ext` é o nome público: a PORTA (/submit,
# offline-submit, test-run) grava no spool/history a linguagem CANÔNICA, não a extensão crua —
# antes `sol.cc` entrava como lang "CC", nenhum juiz anunciava `cc` (90 s de LANG_GRACE) e o
# julgador morria em "Language 'cc' not availale" (pedido do Ribas, 2026-09-14).
_lang_canon(){ local t; t="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
  case "$t" in
    c++|cc|cxx|hpp) printf 'cpp';;
    h)              printf 'c';;
    py3|py2)        printf 'py';;
    *)              printf '%s' "$t";;
  esac; }
lang_canon_ext(){ _lang_canon "$1"; }

# PLATFORM_LANGS — as linguagens que a PLATAFORMA roda (espelho de mojtools/lang/, menos o
# alias py3). É o CHÃO da whitelist: lista efetiva vazia significa "estas", nunca "qualquer
# extensão" — foi assim que um `.exe` (binário!) entrou na fila e ficou pendente para sempre
# (incidente 2026-08-19). Linguagem exótica continua possível: o problema/contest declara
# `languages` EXPLÍCITO (com o toolchain no pacote), e lista explícita é soberana.
: "${PLATFORM_LANGS:=apl c cpp cs go hs java js kt ml pas pl py riscv rs sh spim}"
platform_langs_json(){ printf '%s\n' $PLATFORM_LANGS | jq -R . | jq -cs .; }

# effective_problem_langs <contest> <problem_id> -> array JSON ([] = PLATFORM_LANGS p/ o
# enforcement; a listagem também trata [] como "as da plataforma").
# Cadeia mais-específico-vence (a MESMA da listagem do contest):
#   1. override por-problema no contest (problem-langs.json)
#   2. whitelist do contest (LANGUAGES do conf)
#   3. default do PACOTE (var/jsons{,-private}/<id>.json .languages)
#   4. [] = as linguagens da plataforma (PLATFORM_LANGS)
# O conf é sourced em SUBSHELL (não vaza globais p/ o handler chamador).
# memória POR REQUISIÇÃO: o override do contest e a whitelist do conf são os MESMOS para todos
# os problemas, mas a função era chamada dentro do laço do /contest/problems — relia o arquivo e
# re-sourceava o conf 12 vezes (3 processos por problema). O cache vive só neste processo, então
# não há invalidação a fazer: a próxima requisição relê.
declare -gA _EPL=()
# contest_problem_ok <contest> <problem_id> — o problema É DESTA PROVA (consta do PROBS do conf: o id canônico
# `org#prob` — a forma que o /contest/problems devolve — ou as duas formas cruas do PROBS). O /submit e o
# /contest/offline-submit de CONTEST não conferiam nada: qualquer id do banco ia ao juiz, inclusive o PRIVADO de
# outro dono e o problema removido da prova (auditoria 03/10/2026; o treino tem a guarda própria). Memo por
# requisição (o offline-submit valida um lote).
declare -gA _CPO=()
contest_problem_ok(){
  local c="$1" p="$2"
  [[ -n "$p" ]] || return 1
  if [[ -z "${_CPO[$c]+x}" ]]; then
    _CPO[$c]="$( ( PROBS=(); load_contest_conf "$c" >/dev/null 2>&1; local i k
      for ((i=0; i+4<${#PROBS[@]}; i+=5)); do
        k="${PROBS[i+4]}"; [[ "$k" == *"#"* ]] || k="${PROBS[i+1]//\//#}"
        printf ' %s %s %s' "$k" "${PROBS[i+1]}" "${PROBS[i+4]}"
      done; printf ' ' ) 2>/dev/null)"
  fi
  [[ "${_CPO[$c]}" == *" $p "* ]]
}
effective_problem_langs(){
  local contest="$1" pid="$2" plangs="" clangs="" pjf
  if [[ -z "${_EPL[pj:$contest]+x}" ]]; then
    # o arquivo é opcional (a maioria dos contests não tem): só lê se existe — o `2>/dev/null` de uma atribuição não
    # cobre o `$(<…)` (a expansão vem antes do redirect) e cada envio de contest sem ele deixava uma linha
    # "No such file" no log de erros (2.512 numa semana, 11/2026)
    pjf="$CONTESTSDIR/$contest/problem-langs.json"; _EPL[pj:$contest]='{}'
    if [[ -s "$pjf" ]]; then { _EPL[pj:$contest]="$(<"$pjf")"; } 2>/dev/null; fi
    [[ -n "${_EPL[pj:$contest]}" ]] || _EPL[pj:$contest]='{}'
    _EPL[cl:$contest]="$( ( LANGUAGES=""
               load_contest_conf "$contest" >/dev/null 2>&1
               [[ -n "$LANGUAGES" ]] && printf '%s\n' $LANGUAGES | grep -v '^$' | jq -R . | jq -cs . ) 2>/dev/null)"
  fi
  plangs="$(jq -c --arg id "$pid" '.[$id] // empty' <<<"${_EPL[pj:$contest]}" 2>/dev/null)"
  if [[ -n "$plangs" && "$plangs" != null ]]; then printf '%s' "$plangs"; return 0; fi
  clangs="${_EPL[cl:$contest]}"
  if [[ -n "$clangs" && "$clangs" != '[]' ]]; then printf '%s' "$clangs"; return 0; fi
  pjf="$CONTESTSDIR/treino/var/jsons/$pid.json"
  [[ -f "$pjf" ]] || pjf="$CONTESTSDIR/treino/var/jsons-private/$pid.json"
  plangs="$(jq -c '.languages // []' "$pjf" 2>/dev/null)"
  [[ -n "$plangs" && "$plangs" != null ]] || plangs='[]'
  printf '%s' "$plangs"
}

# lang_runnable <problem_id> <ext-ou-FILETYPE> -> 0 se o JUIZ consegue rodar a linguagem neste problema (16/11 → 20/11/2026,
# lista lfa_regex: a whitelist do contest só tinha `grepe` e quatro problemas não a traziam — todo envio voltava "Language
# 'grepe' not availale" do juiz, contando como tentativa). Roda = é da PLATAFORMA (PLATFORM_LANGS) ou o PACOTE a traz
# (`scripts/<lang>/compile.sh` = o `script_langs` do json servível, que o mojtools gen-problem-json.sh grava — o envio não
# abre o pacote). É um teste A MAIS, depois do lang_allowed, nunca dentro do effective_problem_langs (lá [] = "todas":
# uma interseção vazia abriria tudo). Json sem o campo (índice anterior ao 20/11) ou sem json = desconhecido = aceita.
lang_runnable(){
  local pid="$1" c pjf sl
  c="$(_lang_canon "$2")"
  [[ " $PLATFORM_LANGS " == *" $c "* ]] && return 0
  pjf="$CONTESTSDIR/treino/var/jsons/$pid.json"
  [[ -f "$pjf" ]] || pjf="$CONTESTSDIR/treino/var/jsons-private/$pid.json"
  [[ -f "$pjf" ]] || return 0
  sl="$(jq -c 'if (.script_langs | type) == "array" then .script_langs else "?" end' "$pjf" 2>/dev/null)"
  [[ -z "$sl" || "$sl" == '"?"' ]] && return 0
  jq -e --arg c "$c" 'index($c) != null' >/dev/null 2>&1 <<<"$sl"
}
# pkg_script_langs_json <pkgdir> — as linguagens que o PACOTE roda: `scripts/<lang>/` com `compile.sh` (py3/py2 → py).
# É a regra do build-and-test ("Language not availale") e a MESMA do `script_langs` do mojtools gen-problem-json — mexeu
# numa, mexa na outra. Lê o PACOTE: é para a autoria (o /problems/test-run), onde o autor testa antes de reindexar; o
# /submit lê o índice (lang_runnable) — contest e treino nunca abrem o pacote. `-L`: o glob do gen-problem-json segue
# diretório que é symlink. Saída: array JSON compacto ([] sem nenhuma).
pkg_script_langs_json(){
  find -L "$1/scripts" -mindepth 2 -maxdepth 2 -name compile.sh -type f -printf '%h\n' 2>/dev/null \
    | sed 's#.*/##; s/^py[23]$/py/' | LC_ALL=C sort -u | jq -Rcs 'split("\n") | map(select(length > 0))'
}
# lang_unrunnable_fail <ext> — a recusa de quem não passou no lang_runnable (o /submit; a web traduz pelo código)
lang_unrunnable_fail(){
  FAIL_EXTRA="$(jq -cn --arg l "${1,,}" '{lang:$l}')" \
    fail 400 "A linguagem .${1,,} não está disponível neste problema: o pacote dele não traz suporte a ela. Avise a organização." "lang_unavailable"
}

# lang_allowed <langs-json-array> <ext-ou-FILETYPE> -> 0 se permitido ([]/vazio = todas).
# Compara CANÔNICO dos dois lados: x.py3 passa em ["py"]; ids exóticos comparam literal.
lang_allowed(){
  local langs="$1" ext="$2" c
  # lista vazia = o CHÃO da plataforma (nunca "qualquer extensão" — ver PLATFORM_LANGS acima)
  [[ -z "$langs" || "$langs" == '[]' || "$langs" == null ]] && langs="$(platform_langs_json)"
  c="$(_lang_canon "$ext")"
  jq -e --arg c "$c" 'map( ascii_downcase
      | (if .=="c++" or .=="cc" or .=="cxx" or .=="hpp" then "cpp"
         elif .=="h" then "c"
         elif .=="py3" or .=="py2" then "py" else . end) )
    | (index($c) != null)' >/dev/null 2>&1 <<<"$langs"
}
