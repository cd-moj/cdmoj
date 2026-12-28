# GET /index/contests?page=N[&all=1]
# Varre contests/*/conf e classifica por CONTEST_START/END vs agora:
#   open (start<=now<end), upcoming (start>now), closed (end<=now; paginado 20/pág;
#   all=1 devolve TODOS — usado pela página de arquivo /contests/).
# -> {success:true, open:[...], upcoming:[...], closed:{items,page,per_page,total}}
#
# ARQUITETURA (não regredir — este handler JÁ quebrou dos dois jeitos clássicos):
#  - NADA de JSON grande por --argjson: com 781 contests o array dos encerrados cruzou o
#    MAX_ARG_STRLEN (128 KiB POR argumento) e o jq morria "Argument list too long". O scan
#    emite 1 linha TSV (separador \x1f — título é texto de usuário) num TEMP FILE e o
#    envelope sai de UM jq lendo o arquivo; por argv só escalares (page/per_page/all).
#  - CORPO ANTES DO HEADER: o emit_json 200 no topo transformava a falha do jq em 200 com
#    corpo VAZIO ("Não foi possível carregar os contests." na UI). Agora falha = 500 honesto.
#  - Sem jq POR contest (eram 781 forks ≈ 4s de resposta) — só o subshell do source (barato
#    e load-bearing: isola as variáveis do conf de cada contest).
#  - ...mas 1482 subshells não são baratos: **1.455 ms**, medidos, contra 52 ms p/ ler os mesmos
#    confs sem subshell. Era o custo INTEIRO da rota (2,2 s) — na PÁGINA INICIAL, anônima, a cada
#    visita. Por isso o resultado do laço (o TSV) é CACHEADO, e o cache é invalidado por EVENTO,
#    não por relógio: `find -newer` acha em UM processo qualquer `conf` mais novo que o cache, e o
#    mtime de `contests/` pega contest criado/removido. Para isso o TSV teve de ficar
#    INDEPENDENTE DO RELÓGIO — a classificação aberto/por vir/encerrado, o `problems_count` que
#    o pré-início esconde e a inscrição sem prazo do aquecimento passaram todos p/ o jq, que já
#    roda a cada requisição. Sem isso, cache e relógio brigam e um dos dois perde calado.
set +o noglob
# reg_official_window: a data que ancora a inscrição é a da PROVA, não a da rodada corrente
source "$_DIR/lib/registration.sh"

PAGE="$(param page)"; [[ "$PAGE" =~ ^[0-9]+$ ]] || PAGE=1
(( PAGE < 1 )) && PAGE=1
PERPAGE=20
ALL="$(param all)"; ALLMODE=0
case "$ALL" in 1|true|all) ALLMODE=1;; esac
NOW="$EPOCHSECONDS"
US=$'\x1f'

# ---- CACHE DO TSV -------------------------------------------------------------------------
# Frescor por EVENTO: (a) `contests/` mais novo que o cache = contest criado ou removido (teste
# builtin); (b) algum `conf` mais novo = contest editado — UM `find` com `-print -quit`, que sai
# no primeiro achado. Nada de teto de idade: o TSV não depende mais da hora.
# O cache leva a hora em que a varredura COMEÇOU, não a em que terminou (28/12/2026): o conf que muda durante a varredura, depois de
# lido, continua mais novo que o cache, e a próxima visita refaz. `-cnewer` pega também o conf trocado por `mv` (a data é a do temporário).
TSVC="$RUNDIR/index-contests.2.tsv"   # mudou o que a varredura decide? troque o número: o cache mora num volume e sobrevive ao deploy
_tsv_fresco(){
  [[ -s "$TSVC" ]] || return 1
  [[ "$CONTESTSDIR" -nt "$TSVC" ]] && return 1
  # o CÓDIGO que monta o TSV também é entrada: um deploy que muda a regra (07/10/2026: o "Inscreva-se" passou a exigir
  # a inscrição em vigor) refaz o cache no 1º acesso, em vez de servir a regra velha até algum conf mudar
  [[ "${BASH_SOURCE[0]}" -nt "$TSVC" || "$_LIBDIR/registration.sh" -nt "$TSVC" ]] && return 1
  [[ -z "$(find "$CONTESTSDIR" -maxdepth 2 -name conf \( -newer "$TSVC" -o -cnewer "$TSVC" \) -print -quit 2>/dev/null)" ]]
}
if _tsv_fresco; then
  TSV="$TSVC"
else

TSV="$(mktemp)" || fail 500 "Falha ao criar temporário" "tmp_failed"
mkdir -p "${TSVC%/*}" 2>/dev/null
INI="$TSVC.ini.${BASHPID}"; { : > "$INI"; } 2>/dev/null   # o relógio da varredura: criado antes de ler o primeiro conf
trap 'rm -f "$TSV" "$INI"' EXIT

# 1 linha por contest, SEM NADA QUE DEPENDA DA HORA (ver o cabeçalho):
#   start \x1f id \x1f título \x1f end \x1f nprobs \x1f reg \x1f ro \x1f rc \x1f rl \x1f warmup \x1f início-oficial \x1f relatório-publicado
for d in "$CONTESTSDIR"/*/; do
  c="${d%/}"; id="${c##*/}"
  [[ "$id" == treino ]] && continue
  [[ -f "$c/conf" ]] || continue
  (
    CONTEST_START=""; CONTEST_END=""; CONTEST_NAME=""; SECRET=""; PROBS=()
    REG_OPEN=""; REG_CLOSE=""; REG_LATE_MINUTES=""; ROUND_KIND=""; REPORT_PUBLISHED=""
    CONTEST_MODULES=""; CONTEST_TYPE=""; FREEZE_TIME=""
    # conf que não se lê até o fim (erro de sintaxe) fica FORA da lista: o que vem depois do erro, inclusive o SECRET, não valeu.
    # O `bash -n` só roda quando o source falha, e separa o erro de sintaxe da última linha que devolve falso
    source "$c/conf" 2>/dev/null || bash -n "$c/conf" 2>/dev/null || exit 0
    [[ "$SECRET" == 1 ]] && exit 0   # SUPER SECRETO: fora de abertos/por vir/encerrados
    [[ "$CONTEST_START" =~ ^[0-9]+$ && "$CONTEST_END" =~ ^[0-9]+$ ]] || exit 0
    t="${CONTEST_NAME//$'\x1f'/ }"; t="${t//$'\n'/ }"; t="${t//$'\t'/ }"
    # INSCRIÇÃO (roster existe = ligada): manda as DATAS, não o estado — quem decide "aberta
    # / atrasada / fechada" é o relógio do cliente, sem duplicar a regra do lib/registration.sh
    reg=0; ro=0; rc=0; rl=0; warm=0; osec=0
    # o botão "Inscreva-se" só com a inscrição EM VIGOR (lib/registration.sh reg_in_force: roster ∧ módulo ligado ∧
    # contas do treino) — o roster guardado de um contest com o módulo desligado não convida ninguém (07/10/2026)
    # (o teste do ARQUIVO vem antes: o reg_in_force faz um `$(…)` e, chamado nos ~1.500 contests, dobrou a reconstrução
    # deste cache — 2,2 → 4,4 s, regressão de 08/10/2026; só 2 contests têm roster)
    if [[ -s "$c/registrations.json" ]] && reg_in_force "$id"; then
      reg=1
      # a âncora é o início da PROVA OFICIAL, não o da rodada corrente: o aquecimento pode ficar
      # dias no ar (lib/registration.sh `reg_official_window` — mesma regra do resto do sistema).
      # O fork extra só acontece p/ contest COM inscrição (raro), nunca no caminho comum.
      IFS=$'\x09' read -r _os _oe _or < <(reg_official_window "$id")
      [[ "$_os" =~ ^[0-9]+$ ]] || _os="$CONTEST_START"
      osec="$_os"; [[ "${ROUND_KIND:-}" == warmup ]] && warm=1
      [[ "$REG_OPEN" =~ ^[0-9]+$ ]] && ro="$REG_OPEN"
      if [[ "$REG_CLOSE" =~ ^[0-9]+$ ]]; then rc="$REG_CLOSE"; else rc="$_os"; fi
      if [[ "$REG_LATE_MINUTES" =~ ^[0-9]+$ ]] && (( REG_LATE_MINUTES > 0 )); then
        rl=$(( _os + REG_LATE_MINUTES * 60 )); (( rl < rc )) && rl=$rc
      fi
      # (a inscrição sem prazo do aquecimento no ar depende da HORA — resolvida no jq)
    fi
    np=$(( ${#PROBS[@]} / 5 ))
    # relatório estático PUBLICADO (admin/report-publish grava REPORT_PUBLISHED no conf — e o
    # mtime do conf é o que invalida este cache): vira `report_url` no card (histórico)
    rep=0; [[ -n "$REPORT_PUBLISHED" && -s "$c/relatorio/index.html" ]] && rep=1
    # PARTICIPAÇÃO VIRTUAL: aqui só o CANDIDATO (o que o conf diz: módulo ligado, ICPC, sem freeze) — este cache é
    # invalidado pelo conf, e "todo problema é público" não mora nele. O veredito do PORTÃO vem do cache ao lado
    # (index-virtual.tsv, abaixo), que também acompanha a publicação dos problemas.
    virt=0
    if [[ ",${CONTEST_MODULES//\\/}," == *",virtual,"* && "${CONTEST_TYPE:-icpc}" == icpc ]] \
       && { [[ -z "${FREEZE_TIME//[!0-9]/}" ]] || (( ${FREEZE_TIME//[!0-9]/} == 0 )); }; then virt=1; fi
    printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' \
      "$CONTEST_START" "$id" "$t" "$CONTEST_END" "$np" \
      "$reg" "$ro" "$rc" "$rl" "$warm" "$osec" "$rep" "$virt"
  )
done | sort -t"$US" -k1,1rn > "$TSV"
# 10 ms a menos: o relógio dos arquivos anda em passos, e o conf gravado no mesmo passo da largada tem de contar como mais novo
cp -f "$TSV" "$TSVC.tmp.${BASHPID}" 2>/dev/null && touch -r "$INI" -d '-0.01 seconds' "$TSVC.tmp.${BASHPID}" 2>/dev/null \
  && mv -f "$TSVC.tmp.${BASHPID}" "$TSVC" 2>/dev/null \
  || rm -f "$TSVC.tmp.${BASHPID}" 2>/dev/null
fi

# ---- PARTICIPAÇÃO VIRTUAL: o botão só quando o PORTÃO deixa (07/10/2026) ---------------------------------
# Antes bastava o conf, e o card do `blablabla` (problema privado no treino) mostrava um botão que levava a
# "indisponível". O veredito é o do vr_load (lib/virtual.sh) menos a prova rodando — o jq abaixo já só mostra o
# botão de contest encerrado. Cache por EVENTO, só dos candidatos (poucos): refeito quando o TSV muda (conf) ou quando
# algum problema é publicado/despublicado (treino/var/.treino-list-dirty, tocado por quem cria/remove json servível).
VOKC="$RUNDIR/index-virtual.tsv"; VSTAMP="$CONTESTSDIR/treino/var/.treino-list-dirty"
if [[ -f "$VOKC" && ! "$TSV" -nt "$VOKC" ]] && { [[ ! -e "$VSTAMP" ]] || [[ ! "$VSTAMP" -nt "$VOKC" ]]; }; then :; else
  declare -F vr_load >/dev/null || source "$_LIBDIR/virtual.sh"
  mkdir -p "${VOKC%/*}" 2>/dev/null
  _vt="$VOKC.tmp.${BASHPID}"; { : > "$_vt.ini"; } 2>/dev/null   # o mesmo carimbo de largada: problema despublicado durante a conta não se perde
  while IFS="$US" read -r _s _id _t _e _np _r _ro _rc _rl _w _os _rep _virt; do
    [[ "$_virt" == 1 ]] || continue
    if ( VR_IGNORE="running" vr_load "$_id" ) >/dev/null 2>&1; then printf '%s\t1\n' "$_id"; else printf '%s\t0\n' "$_id"; fi
  done < "$TSV" > "$_vt" 2>/dev/null && touch -r "$_vt.ini" -d '-0.01 seconds' "$_vt" 2>/dev/null && mv -f "$_vt" "$VOKC" 2>/dev/null || rm -f "$_vt" 2>/dev/null
  rm -f "$_vt.ini" 2>/dev/null
fi
[[ -f "$VOKC" ]] || : > "$VOKC" 2>/dev/null
VOKF="$VOKC"; [[ -r "$VOKF" ]] || VOKF=/dev/null

# O jq faz TUDO que depende da hora (ver o cabeçalho): a classificação, o problems_count que o
# pré-início esconde e a inscrição sem prazo do aquecimento. Assim o TSV cacheado nunca envelhece.
body="$(jq -R -s -c \
  --argjson page "$PAGE" --argjson pp "$PERPAGE" --argjson all "$ALLMODE" --argjson now "$NOW" --rawfile vok "$VOKF" '
  ($vok | split("\n") | map(select(length > 0) | split("\t") | {key:.[0], value:.[1]}) | from_entries) as $vm
  | split("\n")
  | map(select(length>0) | split("\u001f") | select(length>=11)
      | (.[0]|tonumber? // 0) as $start | (.[3]|tonumber? // 0) as $end
      | (if   $end   <= $now then "e"
         elif $start >  $now then "u"
         else "r" end) as $st
      | ((.[9] // "0") == "1" and ((.[10] // "0")|tonumber? // 0) > 0
         and ((.[10] // "0")|tonumber? // 0) <= $now) as $warm_aberto
      | { st:$st,
          # jq 1.7 (o da imagem) EXIGE parênteses em volta do valor quando ele é uma
          # expressão composta ({…} + (…)): sem eles é "syntax error, unexpected else"
          obj: ({ id:(.[1]), title:(.[2]),
                start_time:$start, end_time:$end,
                # contest AINDA NÃO COMEÇADO não revela a quantidade de problemas (mesma regra
                # do placar pré-início): o card da home mostra 0 e o front oculta o trecho. Vale o INÍCIO, não a
                # coluna: com o fim gravado antes do início, o que ainda não começou cai em encerrados.
                problems_count:(if $start > $now then 0 else (.[4]|tonumber? // 0) end),
                url:("/contest/?c=" + .[1]), scoreboard_url:("/contest/score/?c=" + .[1]) }
             + (if (.[5] // "0") == "1"
                then { registration: { opens_at:((.[6] // "0")|tonumber? // 0),
                                       # aquecimento no ar sem prova planejada: sem prazo
                                       closes_at:(if $warm_aberto then 0 else ((.[7] // "0")|tonumber? // 0) end),
                                       late_until:(if $warm_aberto then 0 else ((.[8] // "0")|tonumber? // 0) end),
                                       url:("/contests/inscricao/?c=" + .[1]) } }
                else {} end)
             + (if (.[11] // "0") == "1" then { report_url:("/relatorio/" + .[1] + "/") } else {} end)
             + (if ((.[12] // "0") == "1") and ($st == "e") and ($vm[.[1]] == "1") then { virtual_url:("/treino/virtual/?c=" + .[1]) } else {} end)) })
  | (map(select(.st=="r") | .obj)) as $open
  | (map(select(.st=="u") | .obj)) as $up
  | (map(select(.st=="e") | .obj)) as $closed
  | ($closed|length) as $total
  | (if $all==1 then $closed
     else $closed[(($page-1)*$pp) : (($page-1)*$pp + $pp)] end) as $items
  | {success:true, open:$open, upcoming:$up,
     closed:{ items:$items,
              page:(if $all==1 then 1 else $page end),
              per_page:(if $all==1 then $total else $pp end),
              total:$total }}' < "$TSV" 2>/dev/null)"

[[ -n "$body" ]] || fail 500 "Falha ao montar a lista de contests" "contests_render_failed"
emit_json 200 OK
printf '%s\n' "$body"
