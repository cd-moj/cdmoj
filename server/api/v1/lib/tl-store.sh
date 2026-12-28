# lib/tl-store.sh — store dos TIME LIMITS reportados pelos juízes (modelo cache).
#
# Cada juiz baixa o pacote do problema p/ um cache local, CALIBRA (roda as soluções
# good) e reporta {id, checksum, tl:{lang:seg}} via /judge/tl-report. Guardamos por id:
# o checksum calibrado + o TL POR HOST. O TL SERVÍVEL (treino/contest) = MÁXIMO entre os
# hosts (conservador: ninguém é pego por um limite menor que o exibido) p/ o checksum
# ATUAL do pacote. Se o problema muda (checksum novo), os TLs antigos são DESCARTADOS —
# voltam a {} até algum juiz recalibrar. Tudo arquivo+jq, atômico (tmp+mv).
[[ -n "${MOJ_WORKROOT:-}" ]] || source "${BASH_SOURCE[0]%/*}/workroot.sh"
: "${RUNDIR:=$MOJ_WORKROOT/run}"
: "${TL_STORE_DIR:=$RUNDIR/tl}"
: "${MOJTOOLS_DIR:=$MOJ_WORKROOT/mojtools}"
: "${MOJ_PROBLEMS_DIR:=$MOJ_WORKROOT/moj-problems}"
: "${CONTESTSDIR:=$MOJ_WORKROOT/contests}"

tl_store_file(){ printf '%s/%s.json' "$TL_STORE_DIR" "$1"; }   # id tem '#', não tem '/': seguro
# _tl_locked <id> <comando…> — roda o comando sob o flock POR PROBLEMA do store de TL (run/tl/<id>.lock). Todo
# ler-e-regravar de run/tl/<id>.json passa por aqui: dois juízes reportando ao mesmo tempo perdiam a entrada de
# um deles (o último `mv` vencia). Ordem dos locks: este e, dentro dele, o do sumário. Timeout de 10 s ⇒ rc 75.
_tl_locked(){
  local id="$1"; shift
  mkdir -p "$TL_STORE_DIR" 2>/dev/null
  ( flock -w 10 9 || exit 75; "$@" ) 9>>"$TL_STORE_DIR/$id.lock"
}

# ============ SUMÁRIOS AGREGADOS (mantidos POR EVENTO, não por TTL) ==================
# O Painel (/problems/status) precisava de run/tl/<id>.json + run/validation/<id>.json de
# TODOS os ids visíveis — eram ~2·N forks de `cat` POR REQUEST (4s p/ um admin com ~900).
# Agora cada ESCRITOR (tl_store_record; judge/update-report) mantém um mapa agregado
# id→entrada em run/{tl,validation}-summary.json (upsert de 1 chave sob flock; rebuild só
# a frio). Chave órfã (problema deletado) é inócua: os leitores só consultam ids do índice
# visível. Os sumários são arquivos INTERNOS de run/ (nunca servidos crus).
TL_SUMMARY="$RUNDIR/tl-summary.json"
VAL_SUMMARY="$RUNDIR/validation-summary.json"
VAL_STORE_DIR="$RUNDIR/validation"
# MÁXIMO entre hosts de uma metade da tabela (tl = método MOJ; tl_kattis = método Kattis — mojtools
# tl-methods.sh): chaves de linguagem legadas normalizadas (py3/py2 → py, cc/cxx/c++/hpp → cpp, h → c).
_TL_MAX_DEF='def _tlkey: if .=="py3" or .=="py2" then "py" elif .=="cc" or .=="cxx" or .=="c++" or .=="hpp" then "cpp" elif .=="h" then "c" else . end;
def tlmax(maps): reduce (maps | to_entries[]) as $e ({}; ($e.key|_tlkey) as $k
    | .[$k]=([(.[$k]//0),($e.value|tonumber? // 0)]|max)) | with_entries(.value|=tostring);'
# projeções (as MESMAS do antigo tlmap/valmap do status.sh — a resposta não muda; o método do TL e a metade
# Kattis entraram em 26/10/2026)
_TL_SUM_PROG="$_TL_MAX_DEF"'{
   calibrated:(((.hosts // {})|length)>0),
   at:(.updated_at // null), checksum:(.checksum // ""),
   method:(if .method == "kattis" then "kattis" else "moj" end),
   tl:tlmax((.hosts // {})[] | .tl // {}),
   tl_kattis:tlmax((.hosts // {})[] | .tl_kattis // {}) }'
_VAL_SUM_PROG='{ok:.ok, checks:(.checks // []), at:(.at // null),
   render_warnings:(.render_warnings // "")}'

_summary_rebuild(){  # <dir> <prog> <out> — chamar SOB o flock do chamador; tmp+mv atômico
  local dir="$1" prog="$2" out="$3" tmp="$3.tmp.${BASHPID}"
  find "$dir" -maxdepth 1 -name '*.json' -exec cat {} + 2>/dev/null \
    | jq -sc "map(select(.id != null) | {key:.id, value:($prog)}) | from_entries" > "$tmp" 2>/dev/null
  [[ -s "$tmp" ]] || echo '{}' > "$tmp"
  jq -e . "$tmp" >/dev/null 2>&1 && mv -f "$tmp" "$out" || rm -f "$tmp"
}
_summary_upsert(){   # <id> <src-file> <prog> <out> — funde 1 chave (entrada pequena; mapa via arquivo)
  local id="$1" src="$2" prog="$3" out="$4"
  ( flock 9
    if [[ ! -s "$out" ]]; then _summary_rebuild "$(dirname "$src")" "$prog" "$out"; exit 0; fi
    local entry tmp="$out.tmp.${BASHPID}"
    entry="$(jq -c "$prog" "$src" 2>/dev/null)"; [[ -n "$entry" ]] || entry='null'
    jq -c --arg id "$id" --argjson e "$entry" '.[$id] = $e' "$out" > "$tmp" 2>/dev/null \
      && [[ -s "$tmp" ]] && mv -f "$tmp" "$out" || rm -f "$tmp"
  ) 9>>"$out.lock"
}
_summary_ensure(){   # <dir> <prog> <out> — leitor: rebuild a frio (1×), depois só stat
  [[ -s "$3" ]] && return 0
  ( flock 9; [[ -s "$3" ]] || _summary_rebuild "$1" "$2" "$3" ) 9>>"$3.lock"
}
# _summary_drop <out> <id> — tira a chave do id do sumário agregado, sob o MESMO lock do upsert (delete/move)
_summary_drop(){
  local out="$1" id="$2"
  [[ -n "$id" && -s "$out" ]] || return 0
  ( flock 9; t="$out.tmp.${BASHPID}"
    jq -c --arg id "$id" 'del(.[$id])' "$out" > "$t" 2>/dev/null && [[ -s "$t" ]] && mv -f "$t" "$out" || rm -f "$t"
  ) 9>>"$out.lock"
  return 0
}
tl_summary_upsert(){  _summary_upsert "$1" "$(tl_store_file "$1")" "$_TL_SUM_PROG" "$TL_SUMMARY"; }
tl_summary_ensure(){  _summary_ensure "$TL_STORE_DIR" "$_TL_SUM_PROG" "$TL_SUMMARY"; }
val_summary_upsert(){ _summary_upsert "$1" "$VAL_STORE_DIR/$1.json" "$_VAL_SUM_PROG" "$VAL_SUMMARY"; }
val_summary_ensure(){ _summary_ensure "$VAL_STORE_DIR" "$_VAL_SUM_PROG" "$VAL_SUMMARY"; }

# ===== invalidação POR EVENTO da lista do treino (/treino/problems) ==================
# TODO ponto que cria/remove um json servível de var/jsons TOCA o stamp — o cache
# var/problems.json passa a invalidar ao EVENTO (problema entra/sai), não por relógio.
treino_list_dirty(){ mkdir -p "$CONTESTSDIR/treino/var" 2>/dev/null
  touch "$CONTESTSDIR/treino/var/.treino-list-dirty" 2>/dev/null; }
# unindex_problem <id> — tira da lista servível do treino (json + sidecar de metadados) e invalida
unindex_problem(){
  rm -f "$CONTESTSDIR/treino/var/jsons/$1.json" \
        "$CONTESTSDIR/treino/var/jsons-meta/$1.json" 2>/dev/null
  treino_list_dirty
}

# pkg_path <id> -> diretório do pacote no store do servidor (ou vazio).
pkg_path(){
  local id="$1" p="$MOJ_PROBLEMS_DIR/${1%%#*}/${1##*#}"
  [[ -d "$p" ]] || p="$MOJ_PROBLEMS_DIR/${id//#//}"
  [[ -d "$p" ]] && printf '%s' "$p"
}
# pkg_tl_checksum <pkgdir> [<id>] -> checksum dos arquivos que afetam o TL (ou vazio).
#
# ⚠ O `tl-checksum.sh` LÊ O CONTEÚDO de tests/{input,output,score} + sols/good + scripts: num
# contest de 14 problemas isso deu **112,8 MB hasheados e 1,3 s** — pagos a CADA regeração do
# cache do /contest/problems, só p/ mostrar tempo-limite na tela (medido em produção, no
# esquenta, 20/08/2026: a rota a frio levava 2,0 s).
#
# Com o `id`, o resultado é memoizado num sidecar `run/tl/<id>.cks` chaveado por uma ASSINATURA
# DE METADATA — o mesmo remédio que o `gen-problem-owners.sh` já usava. A assinatura é
# `find -printf '%P\t%m\t%s\t%T@'` (caminho/modo/tamanho/mtime, SEM ler conteúdo) sobre
# exatamente os caminhos que o tl-checksum.sh cobre, mais a VERSÃO do próprio tl-checksum.sh:
#   - conteúdo, modo, tamanho ou mtime mudou  => assinatura muda  => re-hasheia;
#   - a FUNÇÃO de hash mudou (nova cobertura) => assinatura muda  => re-hasheia tudo uma vez.
# Custo medido: 5,3 ms/problema contra 94,7 ms — 18×. A lista de caminhos TEM de acompanhar o
# tl-checksum.sh: fora dela, mudança no arquivo não invalida e o checksum velho vale p/ sempre.
# Os CAMINHOS que entram na assinatura — a lista TEM de acompanhar o tl-checksum.sh.
_TLCKS_PATHS=(conf tests/input tests/output tests/score sols/good scripts)

_tlcks_sig(){
  local s starts=()
  for s in "${_TLCKS_PATHS[@]}"; do starts+=("$1/$s"); done
  find "${starts[@]}" -type f -printf '%p\t%m\t%s\t%T@\n' 2>/dev/null \
    | LC_ALL=C sort | cksum | { read -r s _; printf '%s' "$s"; }
}
_tlcks_ver(){ [[ -n "${_TLCKS_VER:-}" ]] || _TLCKS_VER="$(cksum "$MOJTOOLS_DIR/tl-checksum.sh" 2>/dev/null | awk '{print $1}')"
  printf '%s' "${_TLCKS_VER:-0}"; }
pkg_tl_checksum(){
  [[ -d "$1" ]] || return 0
  local id="${2:-}" sig f cur cks
  if [[ -z "$id" ]]; then bash "$MOJTOOLS_DIR/tl-checksum.sh" "$1" 2>/dev/null; return; fi
  sig="$(_tlcks_sig "$1").$(_tlcks_ver)"
  f="$(tl_store_file "$id")"; f="${f%.json}.cks"
  if [[ -n "$sig" && -s "$f" ]]; then
    cur="$(<"$f")"
    [[ "${cur%%$'\t'*}" == "$sig" ]] && { printf '%s' "${cur#*$'\t'}"; return 0; }
  fi
  cks="$(bash "$MOJTOOLS_DIR/tl-checksum.sh" "$1" 2>/dev/null)"; cks="${cks//[^0-9a-f]/}"
  [[ -n "$sig" && -n "$cks" ]] && { mkdir -p "${f%/*}" 2>/dev/null
    printf '%s\t%s' "$sig" "$cks" > "$f.tmp.${BASHPID}" 2>/dev/null && mv -f "$f.tmp.${BASHPID}" "$f" 2>/dev/null \
      || rm -f "$f.tmp.${BASHPID}" 2>/dev/null; }
  printf '%s' "$cks"
}

# ===== VERSÃO DO PACOTE (pkg_version) — a chave do CACHE DO JUIZ ================================
# O `tl_checksum` acima é ESTREITO de propósito: só muda quando o TL/veredicto pode mudar, senão o
# contest esconderia o tempo-limite a cada Salvar (ver o carimbo tl_fresh_*). Mas o JUIZ precisa de
# uma chave LARGA: ele cacheia o pacote e só re-baixa quando ela muda — e com a estreita, mexer em
# `sols/{pass,slow,wrong}` não chegava nele. Resultado (relato do Arthur Botelho, 2026-09-20): o
# "Calibrar" rodava o `sols/` do cache velho — julgando solução apagada, ignorando a nova, e cada
# juiz com um conjunto diferente sob o MESMO checksum. pkg_version = tl-checksum --all-sols.
_PKGV_PATHS=("${_TLCKS_PATHS[@]}" sols/pass sols/slow sols/wrong sols/upcoming)
_pkgv_sig(){
  local s starts=()
  for s in "${_PKGV_PATHS[@]}"; do starts+=("$1/$s"); done
  find "${starts[@]}" -type f -printf '%p\t%m\t%s\t%T@\n' 2>/dev/null \
    | LC_ALL=C sort | cksum | { read -r s _; printf '%s' "$s"; }
}
# pkg_judge_version <pkgdir> [id] — memo em run/tl/<id>.pkv (molde do pkg_tl_checksum; a assinatura
# leva a versão do tl-checksum.sh, então mudar a função de hash re-hasheia uma vez e só).
# ⚠ CHÃO DE COMPATIBILIDADE: `mojtools` é OUTRO repo e pode estar um pull atrás. Um tl-checksum.sh
# sem `--all-sols` trata a flag como caminho de pacote e sai 1 (valor VAZIO) — e valor vazio aqui
# derrubaria o juiz ("sem checksum p/ <id>": nenhum job julgado). Então, sem resposta, caímos no
# carimbo ESTREITO: a chave volta a ser a de antes (não invalida nada), nada quebra.
_pkgv_run(){
  local v; v="$(bash "$MOJTOOLS_DIR/tl-checksum.sh" --all-sols "$1" 2>/dev/null)"; v="${v//[^0-9a-f]/}"
  [[ -n "$v" ]] || v="$(pkg_tl_checksum "$1" "${2:-}")"
  printf '%s' "$v"
}
pkg_judge_version(){
  [[ -d "$1" ]] || return 0
  local id="${2:-}" sig f cur v
  if [[ -z "$id" ]]; then _pkgv_run "$1"; return; fi
  sig="$(_pkgv_sig "$1").$(_tlcks_ver)"
  f="$(tl_store_file "$id")"; f="${f%.json}.pkv"
  if [[ -n "$sig" && -s "$f" ]]; then
    cur="$(<"$f")"
    [[ "${cur%%$'\t'*}" == "$sig" ]] && { printf '%s' "${cur#*$'\t'}"; return 0; }
  fi
  v="$(_pkgv_run "$1" "$id")"
  local t="$f.tmp.$BASHPID"
  [[ -n "$sig" && -n "$v" ]] && { mkdir -p "${f%/*}" 2>/dev/null
    printf '%s\t%s' "$sig" "$v" > "$t" 2>/dev/null && mv -f "$t" "$f" 2>/dev/null || rm -f "$t" 2>/dev/null; }
  printf '%s' "$v"
}

# tl_index_checksums <id>... -> "<id>\t<checksum>" p/ cada problema ACHADO no índice, num jq só.
# O TL de exibição não precisa (nem deve) reabrir o pacote: quem conhece o problema é a gestão de
# problemas, e ela já carimba o `tl_checksum` no índice — é exatamente o que o treino usa p/ servir
# `time_limits` sem trabalho por requisição. Id fora do índice não sai daqui, e o chamador cai no
# caminho lento (hashear), que é correto, só raro.
# ===== CARIMBO DO CHECKSUM FRESCO — treino/var/tl-checksum-fresh.json  { "<id>": "<cks>" } =====
# O `tl_checksum` do índice de donos só se refaz em BACKGROUND (TTL 30 min + a varredura; num dia de
# muitos deploys, 80 min). Entre "editei + recalibrei" e o índice alcançar, o checksum de run/tl (novo)
# não batia com o do índice (velho) e o contest servia `time_limits:{}` — o TL SUMIA da prova bem na
# hora em que o professor a preparava (relato do Daniel Saad, 2026-09-18), e o Painel seguia dizendo
# "precisa recalibrar". Mas o servidor JÁ SABE o valor novo nesse instante: o /judge/tl-report calcula
# o checksum real do pacote e só grava o TL se ele bate. Então ELE carimba aqui, e o carimbo VENCE o
# índice (tl_index_checksums, owners_merged). Ciclo de vida: nasce no tl-report · morre no
# problem_commit (o pacote mudou: deixou de ser verdade) e em delete/move · é podado quando o índice
# alcança o mesmo valor. A fronteira segue de pé: quem ESCREVE é rota de juiz/gestão (que já tocam o
# pacote); a rota de contest só LÊ um json minúsculo. Arquivo por stdin/slurpfile, nunca argv.
tl_fresh_file(){ printf '%s/treino/var/tl-checksum-fresh.json' "$CONTESTSDIR"; }
_tl_fresh_edit(){   # <programa-jq> [args-jq…] — reescreve o arquivo sob flock; lixo = recomeça de {}
  local f t prog="$1"; shift; f="$(tl_fresh_file)"; t="$f.tmp.$BASHPID"   # BASHPID resolvido ANTES do redirect
  mkdir -p "${f%/*}" 2>/dev/null
  ( flock -w 5 9 2>/dev/null || exit 0     # sem o lock, não grava (antes seguia sem lock e perdia escrita)
    local cur; cur="$(cat "$f" 2>/dev/null)"; jq -e 'type=="object"' >/dev/null 2>&1 <<<"$cur" || cur='{}'
    printf '%s' "$cur" | jq -c "$@" "$prog" > "$t" 2>/dev/null && [[ -s "$t" ]] && mv -f "$t" "$f" || rm -f "$t"
    # VAZIO FICA como `{}`, nunca é apagado (04/12/2026): os leitores conferem o arquivo e o leem logo depois
    # (`--slurpfile`), e o arquivo sumindo no meio fazia o jq sair com rc 2 — o `owners_merged` respondia 503 no
    # /problems/status de quem calibrava. Criado e trocado só por `mv` (atômico), o arquivo nunca falta a quem já o viu
  ) 9>"$f.lock"
}
tl_fresh_set(){  [[ -n "$1" && "$2" =~ ^[a-f0-9]{6,64}$ ]] || return 0; _tl_fresh_edit '. + {($id): $c}' --arg id "$1" --arg c "$2"; }
_tl_fresh_empty(){ local f; f="$(tl_fresh_file)"; [[ ! -s "$f" ]] || [[ "$(<"$f")" == '{}' ]] 2>/dev/null; }
tl_fresh_drop(){ [[ -n "$1" ]] || return 0; _tl_fresh_empty && return 0; _tl_fresh_edit 'del(.[$id])' --arg id "$1"; }
# tl_fresh_prune — tira o carimbo que o índice JÁ alcançou (chamado junto do authored_prune)
tl_fresh_prune(){
  : "${OWNERS_INDEX:=$CONTESTSDIR/treino/var/problem-owners.json}"
  [[ -s "$OWNERS_INDEX" ]] || return 0; _tl_fresh_empty && return 0
  _tl_fresh_edit '(($idx[0].problems // []) | map({key:.id, value:(.tl_checksum // "")}) | from_entries) as $by
                  | with_entries(select(.value != ($by[.key] // "")))' --slurpfile idx "$OWNERS_INDEX"
}

tl_index_checksums(){
  (( $# )) || return 0
  # o caminho do índice mora no lib/problems.sh, que nem todo chamador sourceia — sem este
  # default a função voltaria VAZIA e o chamador cairia calado no caminho lento (hashear)
  : "${OWNERS_INDEX:=$CONTESTSDIR/treino/var/problem-owners.json}"
  [[ -s "$OWNERS_INDEX" ]] || return 0
  # o CARIMBO fresco (tl_fresh_*, acima) vence o índice; arquivo ausente/corrompido = sem carimbo
  local fr; fr="$(tl_fresh_file)"; jq -e 'type=="object"' "$fr" >/dev/null 2>&1 || fr=/dev/null
  printf '%s\n' "$@" | jq -Rrn --slurpfile idx "$OWNERS_INDEX" --slurpfile fr "$fr" '
    [inputs] as $want
    | (($fr[0]) // {}) as $fresh
    | ($idx[0].problems // [])[]
    | select(.id as $i | $want | index($i))
    | "\(.id)\t\($fresh[.id] // .tl_checksum // "")"' 2>/dev/null
  return 0
}

# tl_store_record <host> <id> <checksum> <tl-json> : funde o TL do host (atômico).
# Se o checksum difere do guardado, ZERA os hosts (versão nova do problema).
# Chaves py3/py2 são LEGADAS (python unificado em 'py'): normaliza na gravação —
# cobre agente com mojtools antigo ainda reportando py3.
# tl_store_record <host> <id> <tl_checksum> <tl-json> [pkg_version] — o 5º arg é a VERSÃO do pacote
# que aquele host calibrou (lib/tl-store.sh `pkg_judge_version`): o TL continua chaveado pelo
# checksum ESTREITO, mas a entrada do host guarda de QUE versão veio, p/ a tela do autor saber que
# a calibração daquele juiz é de antes da última mexida nas soluções.
# 6º/7º args (26/10/2026, os métodos de TL): o mapa da metade KATTIS da tabela do juiz (vazio = juiz/mojtools
# anterior, sem a metade — o Kattis desse host fica "não calibrado") e o MÉTODO do conf agora (`.method` do
# store: o sumário do Painel o lê sem abrir pacote; o problem_commit o reescreve quando o conf muda).
# 8º arg (26/10/2026): a CLASSE DE HARDWARE do juiz (`hwclass` do registro) em hosts[h].class — o claim põe no job o
# TL da classe (judge-gw/sched-lib.sh `_TLCLASS_DEF`); vazio = juiz sem classe (registro antigo).
tl_store_record(){
  [[ -n "${1:-}" && -n "${2:-}" && -n "${3:-}" ]] || return 1
  _tl_locked "$2" _tl_store_record_locked "$@"
}
_tl_store_record_locked(){
  local host="$1" id="$2" cks="$3" tl="$4" pkv="${5:-}" tlk="${6:-}" meth="${7:-}" cls="${8:-}" f cur tmp
  # o pacote ainda existe? (sob o lock: o delete apaga o store sob o MESMO lock — um report que passou do 404 do
  # handler antes do delete não recria o store do problema apagado). rc 3 = o handler responde 404 problem_gone.
  [[ -n "$(pkg_path "$id")" ]] || return 3
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$tl" || tl='{}'
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$tlk" || tlk='{}'
  [[ "$meth" == kattis || "$meth" == moj ]] || meth=""
  mkdir -p "$TL_STORE_DIR" 2>/dev/null; f="$(tl_store_file "$id")"; tmp="$f.tmp.${BASHPID}"
  cur="$(cat "$f" 2>/dev/null)"; [[ -n "$cur" ]] || cur='{}'
  ( umask 077; jq -n --argjson cur "$cur" --arg id "$id" --arg h "$host" \
      --arg cks "$cks" --argjson tl "$tl" --argjson tlk "$tlk" --arg pkv "$pkv" --arg meth "$meth" --arg cls "$cls" \
      --argjson now "$EPOCHSECONDS" "$_TL_MAX_DEF"'
      def norm: reduce to_entries[] as $e ({}; ($e.key | _tlkey) as $k
         | .[$k] = (if has($k) and ((.[$k]|tonumber? // 0) >= ($e.value|tonumber? // 0))
                    then .[$k] else $e.value end));
      ($tl | norm) as $ntl | ($tlk | norm) as $ntlk
      | ($cur.checksum // "") as $old
      | (if $old==$cks then ($cur.hosts // {}) else {} end) as $hosts
      | {id:$id, checksum:$cks, updated_at:$now,
         hosts: ($hosts + {($h): ({tl:$ntl, at:$now}
                                  + (if ($ntlk|length) > 0 then {tl_kattis:$ntlk} else {} end)
                                  + (if $pkv=="" then {} else {pkg_version:$pkv} end)
                                  + (if $cls=="" then {} else {class:$cls} end))})}
      + (if $meth != "" then {method:$meth} elif ($cur.method // "") != "" then {method:$cur.method} else {} end)
    ' ) > "$tmp" 2>/dev/null && mv -f "$tmp" "$f" || return 1
  tl_summary_upsert "$id"   # sumário do Painel segue o evento (nunca TTL)
}
# tl_store_set_method <id> <moj|kattis> — o conf mudou de método (problem_commit): carimba o store e o sumário
# do Painel NA HORA. Os TLs dos dois métodos já estão medidos (o TLMETHOD fica fora do tl-checksum): nada a
# recalibrar. Store ausente (nunca calibrado) = nada a carimbar.
# tl_state_drop <id> — o problema deixou de existir com esse id (delete): o store de TL (json, .cks, .pkv), as chaves
# do id nos sumários de TL e de validação, o relatório de validação e o carimbo fresco. Antes o delete deixava o
# run/tl/<id>.* órfão: contava como "calibrado" no painel dos juízes e o tl-report dos agentes batia nele. O
# .lock fica (apagá-lo com alguém esperando nele abriria um 2º lock no mesmo id); o sweep o recolhe.
tl_state_drop(){
  local id="$1"
  [[ -n "$id" ]] || return 0
  _tl_locked "$id" rm -f "$(tl_store_file "$id")" "$TL_STORE_DIR/$id.cks" "$TL_STORE_DIR/$id.pkv"
  _summary_drop "$TL_SUMMARY" "$id"
  rm -f "$VAL_STORE_DIR/$id.json" 2>/dev/null
  _summary_drop "$VAL_SUMMARY" "$id"
  tl_fresh_drop "$id"
  return 0
}
# tl_state_move <old> <new> — o problema mudou de id (move entre orgs): o store de TL e o de validação vão junto,
# com o `.id` de DENTRO reescrito (o rebuild a frio dos sumários chaveia pelo `.id` — sem isto o problema movido
# voltava ao sumário com o id antigo), e os sumários trocam a chave. Os memos .cks/.pkv saem (a assinatura deles
# inclui o caminho do pacote: o próximo leitor refaz).
tl_state_move(){
  local old="$1" new="$2" fo fn vo vn t
  [[ -n "$old" && -n "$new" && "$old" != "$new" ]] || return 0
  fo="$(tl_store_file "$old")"; fn="$(tl_store_file "$new")"
  if [[ -f "$fo" ]]; then
    _tl_locked "$old" _tl_move_json "$fo" "$fn" "$new"
    rm -f "$TL_STORE_DIR/$old.cks" "$TL_STORE_DIR/$old.pkv" 2>/dev/null
    [[ -f "$fn" ]] && tl_summary_upsert "$new"
  fi
  _summary_drop "$TL_SUMMARY" "$old"
  vo="$VAL_STORE_DIR/$old.json"; vn="$VAL_STORE_DIR/$new.json"
  if [[ -f "$vo" ]]; then
    _tl_move_json "$vo" "$vn" "$new"
    [[ -f "$vn" ]] && val_summary_upsert "$new"
  fi
  _summary_drop "$VAL_SUMMARY" "$old"
  tl_fresh_drop "$old"
  return 0
}
# _tl_move_json <de> <para> <novo-id> — copia reescrevendo o `.id` (atômico) e apaga a origem
_tl_move_json(){
  local from="$1" to="$2" nid="$3" t
  t="$to.tmp.${BASHPID}"
  ( umask 077; jq -c --arg id "$nid" '.id = $id' "$from" ) > "$t" 2>/dev/null && [[ -s "$t" ]] \
    && mv -f "$t" "$to" && rm -f "$from" || { rm -f "$t"; return 1; }
}
tl_store_set_method(){
  [[ "${2:-}" == kattis || "${2:-}" == moj ]] || return 0
  [[ -s "$(tl_store_file "$1")" ]] || return 0
  _tl_locked "$1" _tl_store_set_method_locked "$@"
}
_tl_store_set_method_locked(){
  local id="$1" m="$2" f t
  f="$(tl_store_file "$id")"; [[ -s "$f" ]] || return 0
  [[ "$(jq -r '.method // "moj"' "$f" 2>/dev/null)" == "$m" ]] && return 0
  t="$f.tmp.${BASHPID}"
  ( umask 077; jq -c --arg m "$m" '.method = $m' "$f" ) > "$t" 2>/dev/null && [[ -s "$t" ]] && mv -f "$t" "$f" \
    || { rm -f "$t"; return 0; }
  tl_summary_upsert "$id"
}

# tl_store_served_for <id> <checksum> [tl|tl_kattis] -> time_limits (MÁX entre hosts) p/ ESSE checksum, da
# metade pedida da tabela (tl = método MOJ, o padrão; tl_kattis = Kattis); {} se não houver TL p/ a versão
# (descartado por mudança ou ainda não calibrado — ou, no Kattis, só calibrado por juiz anterior à metade).
# Chaves py3/py2 legadas (stores calibrados antes da unificação) fundem em 'py' por MAX.
tl_store_served_for(){
  local id="$1" cks="$2" fld="${3:-tl}" f; f="$(tl_store_file "$id")"
  [[ "$fld" == tl_kattis ]] || fld=tl
  [[ -f "$f" && -n "$cks" ]] || { echo '{}'; return; }
  jq -c --arg cks "$cks" --arg fld "$fld" "$_TL_MAX_DEF"'
    if (.checksum // "") != $cks or ((.hosts // {})|length)==0 then {}
    else tlmax(.hosts[] | .[$fld] // {}) end' "$f" 2>/dev/null || echo '{}'
}
# tl_store_served_hosts <id> <checksum> "<h1 h2 …>" [tl|tl_kattis] -> como tl_store_served_for, mas o MÁX
# é só entre os HOSTS LISTADOS (pool de juízes do contest/problema). Host do pool sem
# calibração é ignorado; nenhum calibrado -> {}. hosts vazio = todos (delega).
tl_store_served_hosts(){
  local id="$1" cks="$2" hosts="$3" fld="${4:-tl}" f; f="$(tl_store_file "$id")"
  [[ "$fld" == tl_kattis ]] || fld=tl
  [[ -n "$hosts" ]] || { tl_store_served_for "$id" "$cks" "$fld"; return; }
  [[ -f "$f" && -n "$cks" ]] || { echo '{}'; return; }
  jq -c --arg cks "$cks" --arg hs "$hosts" --arg fld "$fld" "$_TL_MAX_DEF"'
    ($hs|split(" ")|map(select(length>0))) as $want
    | if (.checksum // "") != $cks then {}
      else tlmax((.hosts // {}) | to_entries[] | select(.key as $h | $want|index($h)) | .value[$fld] // {}) end' \
    "$f" 2>/dev/null || echo '{}'
}
# ===== TLOVERRIDE — o autor decide o TL "na marra" pelo conf do PACOTE ==============
# Chave associativa no conf: TLOVERRIDE[default]=1.0, TLOVERRIDE[java]=2.5. A calibração
# continua rodando (e o histórico dela fica visível), mas o valor EXIBIDO (treino, contest,
# docs da prova) e o JULGADO (build-and-test source-a o conf no juiz) são o override.
# ⚠ O conf é CÓDIGO do autor: o servidor NUNCA o source-a — parse por sed/grep.
# tl_conf_overrides <pkgdir> -> {lang:"seg"} das linhas TLOVERRIDE válidas, ou {}.
tl_conf_overrides(){
  local conf="$1/conf"
  [[ -n "$1" && -f "$conf" ]] || { echo '{}'; return; }
  # atalho sem processo nenhum: quase todo pacote NÃO tem TLOVERRIDE, e o sed+jq rodava assim
  # mesmo — por problema, dentro do laço do /contest/problems. `$(<arquivo)` não forka.
  local _c; _c="$(<"$conf")" 2>/dev/null || _c=""
  [[ "$_c" == *TLOVERRIDE* ]] || { echo '{}'; return; }
  sed -nE 's/^[[:space:]]*TLOVERRIDE\[([A-Za-z0-9]{1,16})\]=([0-9]+\.?[0-9]*|\.[0-9]+)[[:space:]]*(#.*)?$/\1\t\2/p' \
      "$conf" 2>/dev/null \
    | jq -Rnc '[inputs | split("\t") | select(length==2)
                | {((.[0] | if .=="py3" or .=="py2" then "py" elif .=="cc" or .=="cxx" or .=="c++" or .=="hpp" then "cpp" elif .=="h" then "c" else . end)): .[1]}]
               | add // {}'
}
# ===== MÉTODO DO TL (26/10/2026; mojtools tl-methods.sh, cdmoj/docs/PACOTE.md "Métodos de TL") =========
# TLMETHOD=moj (o padrão) | kattis no conf escolhe a metade da tabela que vale; os juízes medem as duas sempre.
# Lidos do conf SEM source (o conf é texto do autor) e, o método, sem processo nenhum (nameref).
# tl_conf_method_to <var> <pkgdir> — o TLMETHOD do conf (a última linha vence, como no source do juiz)
tl_conf_method_to(){
  local -n _tlm_out="$1"; local conf="$2/conf" _tlm_c="" _tlm_l
  _tlm_out=moj
  [[ -n "$2" && -f "$conf" ]] || return 0
  _tlm_c="$(<"$conf")" 2>/dev/null || return 0
  [[ "$_tlm_c" == *TLMETHOD* ]] || return 0
  while IFS= read -r _tlm_l; do
    [[ "$_tlm_l" =~ ^[[:space:]]*TLMETHOD=[\"\']?([A-Za-z]*) ]] && _tlm_out="${BASH_REMATCH[1]}"
  done <<<"$_tlm_c"
  [[ "$_tlm_out" == kattis ]] || _tlm_out=moj
  return 0
}
# ===== RELÓGIO DO TL (05/11/2026; mojtools build-and-test, cdmoj/docs/PACOTE.md "Relógio do TL") ===============
# TLCLOCK=wall (o padrão) | cpu no conf: no cpu o TL é cobrado pelo tempo de CPU (user+sys) e a parede é só um teto
# maior, max(3 × TL, ⌈TL + 2,2 s⌉ + 1, WALLTL). Diferente do TLMETHOD, a chave está no tl_checksum (trocar recalibra), então
# nada vai no job — o servidor só EXIBE. Sem source e sem processo (nameref), a última linha vence.
# tl_conf_clock_to <var-relógio> <var-walltl> <pkgdir> — "wall"|"cpu" e o WALLTL (número ou "")
tl_conf_clock_to(){
  local -n _tlc_out="$1" _tlw_out="$2"; local conf="$3/conf" _tlc_c="" _tlc_l
  _tlc_out=wall; _tlw_out=""
  [[ -n "$3" && -f "$conf" ]] || return 0
  _tlc_c="$(<"$conf")" 2>/dev/null || return 0
  [[ "$_tlc_c" == *TLCLOCK* || "$_tlc_c" == *WALLTL* ]] || return 0
  while IFS= read -r _tlc_l; do
    [[ "$_tlc_l" =~ ^[[:space:]]*TLCLOCK=[\"\']?([A-Za-z]*) ]] && _tlc_out="${BASH_REMATCH[1]}"
    [[ "$_tlc_l" =~ ^[[:space:]]*WALLTL=[\"\']?([0-9]+(\.[0-9]+)?)([\"\'[:space:]#]|$) ]] && _tlw_out="${BASH_REMATCH[1]}"
  done <<<"$_tlc_c"
  [[ "$_tlc_out" == cpu ]] || _tlc_out=wall
  # forma de número JSON (vai por --argjson): sem zero à esquerda
  [[ "$_tlw_out" =~ ^(0|[1-9][0-9]*)(\.[0-9]+)?$ ]] || _tlw_out=""
  return 0
}
# tl_conf_kattis <pkgdir> -> {"a":2,"b":1.5,"r":1}: os parâmetros do Kattis do conf (KATTIS_AC_TO_TIME_LIMIT,
# KATTIS_TIME_LIMIT_TO_TLE, KATTIS_TIME_RESOLUTION), com a MESMA faixa e os mesmos padrões do tl-methods.sh
tl_conf_kattis(){
  local conf="$1/conf" _c="" _l a=2.0 b=1.5 r=1.0
  [[ -n "$1" && -f "$conf" ]] && _c="$(<"$conf")" 2>/dev/null
  if [[ "$_c" == *KATTIS_* ]]; then
    while IFS= read -r _l; do
      [[ "$_l" =~ ^[[:space:]]*KATTIS_AC_TO_TIME_LIMIT=[\"\']?([0-9.]+) ]] && a="${BASH_REMATCH[1]}"
      [[ "$_l" =~ ^[[:space:]]*KATTIS_TIME_LIMIT_TO_TLE=[\"\']?([0-9.]+) ]] && b="${BASH_REMATCH[1]}"
      [[ "$_l" =~ ^[[:space:]]*KATTIS_TIME_RESOLUTION=[\"\']?([0-9.]+) ]] && r="${BASH_REMATCH[1]}"
    done <<<"$_c"
  fi
  jq -cn --arg a "$a" --arg b "$b" --arg r "$r" '
    def num($d; $lo; $hi; $x): (if test("^([0-9]+\\.?[0-9]*|\\.[0-9]+)$")
        then ((if startswith(".") then "0" + . else . end) | (if endswith(".") then . + "0" else . end) | tonumber)
        else null end) as $v
      | if $v == null or $v > $hi or (if $x then $v <= $lo else $v < $lo end) then $d else $v end;
    {a: ($a | num(2; 1; 100; false)), b: ($b | num(1.5; 1; 100; false)), r: ($r | num(1; 0; 10; true))}'
}

# ===== TLMOD sum/mult — o ajuste do conf que o JUIZ aplica por cima da tabela (26/10/2026) ==========
# O build-and-test faz, p/ a linguagem L do envio: TL = (tabela[L] // tabela[default]) + TLMOD[L.sum], depois
# × TLMOD[L.mult] (bc -l), e só então o TLOVERRIDE (final). O servidor exibia a tabela crua: 404 pacotes têm
# TLMOD[spim.sum]=1, e a página da prova mostrava 1 s a menos do que o juiz cobra. Só a chave de linguagem
# CANÔNICA vale (o juiz procura TLMOD[$LANGUAGE.sum] com o LANGUAGE já normalizado: py3/cc/… nunca casam), e
# `default` não entra (o juiz não lê TLMOD[default.sum]). A regra mora em _TL_EFF_DEF.
# tl_conf_mods <pkgdir> -> {"sum":{lang:n},"mult":{lang:n}} (números; a última linha vence), ou {} sem nenhum.
tl_conf_mods(){
  local conf="$1/conf" _c _u=false _l
  [[ -n "$1" && -f "$conf" ]] || { echo '{}'; return; }
  _c="$(<"$conf")" 2>/dev/null || _c=""
  # TL ÚNICO (TLUNIFIED=y, 05/11/2026): vai no MESMO objeto, como `unified: true` — todo leitor de TL já passa o tl_mods
  # pelo tl_eff, que unifica o calibrado antes do resto. A última linha vence (como o source do juiz); sem processo.
  if [[ "$_c" == *TLUNIFIED* ]]; then
    while IFS= read -r _l; do
      [[ "$_l" =~ ^[[:space:]]*TLUNIFIED=[\"\']?([A-Za-z]*) ]] && { [[ "${BASH_REMATCH[1]}" == y ]] && _u=true || _u=false; }
    done <<<"$_c"
  fi
  if [[ "$_c" != *'.sum]'* && "$_c" != *'.mult]'* ]]; then   # quase todo conf: sem processo
    [[ "$_u" == true ]] && echo '{"unified":true}' || echo '{}'; return
  fi
  { sed -nE 's/^[[:space:]]*TLMOD\[([A-Za-z0-9]{1,16})\.(sum|mult)\]=(-?([0-9]+\.?[0-9]*|\.[0-9]+))[[:space:]]*(#.*)?$/\1\t\2\t\3/p' \
      "$conf" 2>/dev/null \
    | jq -Rnc '[inputs | split("\t") | select(length == 3 and ((.[2] | tonumber?) != null))
                | select(.[0] as $l | ["default", "py2", "py3", "cc", "cxx", "hpp", "h"] | index($l) | not)]
               | if length == 0 then {}
                 else reduce .[] as $e ({sum: {}, mult: {}}; .[$e[1]][$e[0]] = ($e[2] | tonumber)) end'; } \
    | if [[ "$_u" == true ]]; then jq -c '. + {unified: true}'; else cat; fi
}
# _TL_EFF_DEF — o TL EFETIVO numa definição jq só (todo lugar que EXIBE TL usa esta; ⚠ cópia LITERAL no
# mojtools gen-problem-json.sh — o smoke-tl-mods.sh confere que as duas são iguais):
#   tl_eff($cal; $ov; $m) p/ cada linguagem L (união das chaves do calibrado, do override e dos mods):
#   $ov[L] // $ov.default // (($cal[L] // $cal.default) + sum[L]) × mult[L], arredondado a 1e-6 (o bc do juiz
#   não arredonda; isto só limpa o ruído do ponto flutuante). default = $ov.default // $cal.default. Valores
#   string (convenção do store); linguagem sem base nem override some. TL ÚNICO ($m.unified, o TLUNIFIED=y do conf):
#   ANTES de tudo, o calibrado vira tl_unify = o máx das linguagens (≠ default) em TODA chave e no default — o TL do
#   pior W entre todas as good, a conta do juiz (mojtools tl_unify_table); o TLMOD e o override seguem por cima.
_TL_EFF_DEF='
def tl_unify: ([ to_entries[] | select(.key != "default") | (.value | tonumber?) ] | max) as $u
  | if $u == null then .
    else ([ to_entries[] | select(.key != "default" and ((.value | tonumber?) == $u)) | .value ] | first) as $us
         | map_values($us) + {default: $us} end;
def tl_eff($cal; $ov; $m):
  (if ($m.unified // false) == true then ($cal | tl_unify) else $cal end) as $cal
  | ($m.sum // {}) as $s | ($m.mult // {}) as $x
  | ((($cal | keys) + ($ov | keys) + ($s | keys) + ($x | keys)) | unique) as $ks
  | reduce $ks[] as $k ({};
      .[$k] = (if $k == "default" then ($ov["default"] // $cal["default"])
               else ($ov[$k] // $ov["default"]
                     // (($cal[$k] // $cal["default"]) as $b
                         | if $b == null or ((($s | has($k)) or ($x | has($k))) | not) then $b
                           else (((((($b | tonumber) + ($s[$k] // 0)) * ($x[$k] // 1)) * 1000000) | round) / 1000000)
                           end))
               end))
  | with_entries(select(.value != null) | .value |= tostring);
'

# tl_override_apply <tl-json> <ov-json> [mods-json] -> TL efetivo (tl_eff): p/ cada linguagem,
# TLOVERRIDE[lang] // TLOVERRIDE[default] // (calibrado[lang] // calibrado[default]) com o TLMOD sum/mult.
# Valores string (convenção do store).
tl_override_apply(){
  local tl="$1" ov="$2" m="${3:-}"
  jq -e . >/dev/null 2>&1 <<<"$tl" || tl='{}'
  [[ -n "$ov" && "$ov" != "null" ]] || ov='{}'
  [[ -n "$m" && "$m" != "null" ]] || m='{}'
  # era um jq só p/ perguntar "o objeto tem chave?" — o bash responde sem forkar
  [[ "$ov" != "{}" || "$m" != "{}" ]] || { printf '%s' "$tl"; return; }
  jq -cn --argjson tl "$tl" --argjson ov "$ov" --argjson m "$m" "$_TL_EFF_DEF"'tl_eff($tl; $ov; $m)'
}

# tl_by_method_json <id> <checksum> <ov-json> [mods-json] -> {moj:{calibrated, effective}, kattis:{calibrated,
# effective}}: as DUAS metades lado a lado (as rotas de GESTÃO mostram ao autor o que a troca de método daria); o
# override e o TLMOD valem nas duas.
tl_by_method_json(){
  local m k
  m="$(tl_store_served_for "$1" "$2" tl)"; k="$(tl_store_served_for "$1" "$2" tl_kattis)"
  jq -cn --argjson m "$m" --argjson k "$k" --argjson me "$(tl_override_apply "$m" "$3" "${4:-}")" \
     --argjson ke "$(tl_override_apply "$k" "$3" "${4:-}")" \
     '{moj:{calibrated:$m, effective:$me}, kattis:{calibrated:$k, effective:$ke}}'
}

# tl_store_served <id> [hosts] -> time_limits p/ a versão ATUAL do pacote no store do
# servidor, JÁ com o TLOVERRIDE do conf aplicado (é a função dos leitores de exibição:
# contest/problems, docs da prova); 2º arg opcional restringe ao pool ("h1 h2 …").
# O valor CRU (só calibrado) continua em tl_store_served_for/tl_store_served_hosts.
# tl_store_served <id> [<pool>] [<checksum-do-pacote>]
# ⚠ O 3º argumento é a diferença entre custar 0 e custar CARO: sem ele, descobrir "o pacote é o
# mesmo que foi calibrado?" exige rodar o tl-checksum.sh, que LÊ o conteúdo de tests/* — 112,8 MB
# num contest de 14 problemas. Quem já tem o checksum MATERIALIZADO (o índice de problemas o
# carimba; é a mesma comparação-de-dois-checksums que o /problems/status faz) deve passá-lo.
# 4º arg (26/10/2026): o MÉTODO (moj|kattis); ausente = o TLMETHOD do conf (lido sem processo, no mesmo arquivo
# do TLOVERRIDE). O override é final nos dois métodos; o TLMOD sum/mult do conf entra antes dele (tl_eff).
tl_store_served(){
  local pkg tl ov cks="${3:-}" meth="${4:-}" fld=tl
  pkg="$(pkg_path "$1")"
  [[ -n "$cks" ]] || cks="$(pkg_tl_checksum "$pkg" "$1")"
  [[ "$meth" == moj || "$meth" == kattis ]] || tl_conf_method_to meth "$pkg"
  [[ "$meth" == kattis ]] && fld=tl_kattis
  tl="$(tl_store_served_hosts "$1" "$cks" "${2:-}" "$fld")"
  ov="$(tl_conf_overrides "$pkg")"
  tl_override_apply "$tl" "$ov" "$(tl_conf_mods "$pkg")"
}
# tl_store_get <id> -> store bruto (ou {})
tl_store_get(){ cat "$(tl_store_file "$1")" 2>/dev/null || echo '{}'; }

# _index_force_priv <id> <pkg> -> ecoa 0|1.
# TRAVA DA ORG NO INDEXADOR (2ª camada anti-vazamento de prova). O `public` do .moj-meta.json só é
# escrito pelo /problems/set-public, que checa `org_public_allowed`. Mas QUALQUER reindexação
# (tl-report de calibração, /problems/validate, set-collections…) chega aqui, e antes ela publicava
# sem consultar a trava: bastava um meta errado (import legado, org rebaixada, bug) p/ a prova ir
# parar na lista pública. Org que NEGA público => o gerador nunca gera índice público.
#
# CUIDADO — a trava é fail-closed, mas só p/ org REGISTRADA. Org desconhecida (problema legado, de
# antes das orgs) NÃO força privado: senão um orgs.json ausente/incompleto (perda, migração pela
# metade) DESPUBLICARIA a base inteira, em silêncio, um problema por tl-report. Nesse caso quem
# decide é a camada 1 (o `public:true` do meta, que só o set-public escreve).
_index_force_priv(){
  local id="$1" pkg="$2" org="${1%%#*}" orgs="$CONTESTSDIR/treino/var/orgs.json"
  if [[ -f "$orgs" ]] && jq -e --arg n "$org" 'has($n) and (.[$n].public_allowed != true)' \
        "$orgs" >/dev/null 2>&1; then
    # Anomalia: pacote se diz PÚBLICO numa org que não permite (meta de fora / org rebaixada
    # sem cascata). Vai ao audit quando disponível (no bg standalone, silencioso).
    if jq -e '.public == true' "$pkg/.moj-meta.json" >/dev/null 2>&1 \
       && declare -F audit_log >/dev/null 2>&1; then
      audit_log "index-org-lock" "id=$id: meta diz public:true mas a org '$org' não permite — índice mantido PRIVADO"
    fi
    echo 1
  else echo 0; fi
}

# index_problem_now <id> [validate=0|1] — (re)gera o var/jsons SÍNCRONO no servidor +
# SIDECAR de metadados (a lista /treino/problems agrega só isto — nunca o statement) +
# stamp de invalidação por evento. validate=1 roda o portão estático antes (indexa só se
# passar). Use direto em BULK SEQUENCIAL (ex.: coll_bulk_retag: N setsids paralelos de
# gen-problem-json eram uma tempestade de pandoc); p/ 1 problema num request, index_problem_bg.
index_problem_now(){
  local id="$1" validate="${2:-0}" pkg fp
  pkg="$(pkg_path "$id")"; [[ -n "$pkg" ]] || return 1
  fp="$(_index_force_priv "$id" "$pkg")"
  if [[ "$validate" == 1 ]]; then
    MOJ_TL_STORE="$TL_STORE_DIR" MOJ_FORCE_PRIVATE="$fp" RUNDIR="$RUNDIR" \
    CONTESTSDIR="$CONTESTSDIR" MOJ_PROBLEMS_DIR="$MOJ_PROBLEMS_DIR" \
      bash "$MOJTOOLS_DIR/validate-problem.sh" "$pkg" "$id" >/dev/null 2>&1
    # validate-problem.sh escreve run/validation/<id>.json, mas NÃO conhece o sumário do Painel.
    # Sem este upsert, o /problems/status (lê run/validation-summary.json) fica em "não validado"
    # p/ SEMPRE — o moj check (lê o json por-problema) diz validado e a web não. É o análogo do
    # tl_store_record→tl_summary_upsert; sem ele a validação era o único evento que não propagava.
    [[ -f "$RUNDIR/validation/$id.json" ]] && val_summary_upsert "$id" 2>/dev/null || true
  else
    MOJ_TL_STORE="$TL_STORE_DIR" MOJ_FORCE_PRIVATE="$fp" RUNDIR="$RUNDIR" \
    CONTESTSDIR="$CONTESTSDIR" MOJ_PROBLEMS_DIR="$MOJ_PROBLEMS_DIR" \
      bash "$MOJTOOLS_DIR/gen-problem-json.sh" "$pkg" "$id" >/dev/null 2>&1
  fi
  local jd="$CONTESTSDIR/treino/var/jsons/$id.json"
  local md="$CONTESTSDIR/treino/var/jsons-meta/$id.json"
  if [[ -f "$jd" ]]; then
    mkdir -p "${md%/*}" 2>/dev/null
    jq -c '{id, title, public, tags:(.tags // []), collections:(.collections // []),
            statement_langs:(.statement_langs // ["pt"])}' \
      "$jd" > "$md.tmp" 2>/dev/null && mv -f "$md.tmp" "$md" || rm -f "$md.tmp"
  else
    rm -f "$md" 2>/dev/null   # o gerador decidiu privado/inválido: sai da lista junto
  fi
  treino_list_dirty
}

# index_problem_bg <id> [validate=0|1] — index_problem_now DESTACADO em background (setsid;
# o filho re-source-a esta lib — os defaults `: "${VAR:=…}"` aceitam o env injetado).
index_problem_bg(){
  local id="$1" validate="${2:-0}" lib
  lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  ( setsid env RUNDIR="$RUNDIR" TL_STORE_DIR="$TL_STORE_DIR" CONTESTSDIR="$CONTESTSDIR" \
       MOJ_PROBLEMS_DIR="$MOJ_PROBLEMS_DIR" MOJTOOLS_DIR="$MOJTOOLS_DIR" \
       bash -c 'source "$1/tl-store.sh" && index_problem_now "$2" "$3"' \
       _ "$lib" "$id" "$validate" >/dev/null 2>&1 & ) 2>/dev/null
}
