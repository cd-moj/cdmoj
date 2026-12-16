# GET /contest/admin/backup-zip?contest=<c>&login=<login>   (admin DO contest)
# Baixa um ZIP com TODOS os backups de um usuário, com os nomes originais (prefixados por
# índice+data p/ distinguir versões do mesmo arquivo). O índice segue a ORDEM DE ENVIO (time,
# depois id; antes saía na ordem do id, aleatória) e o ZIP leva `000_observacoes.txt` (nome e
# texto no LOCALE do contest: notes.txt / observaciones.txt) com cada arquivo e a observação
# que o competidor escreveu (16/12/2026).
require_method GET
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"
is_admin || fail 403 "Apenas o admin do contest" "admin_required"

who="$(param login)"
valid_id "$who" || fail 400 "login inválido" "login_invalid"
bdir="$CONTESTSDIR/$contest/backups/$who"
[[ -d "$bdir" ]] || fail 404 "Sem backups deste usuário" "notfound"

stg="$(mktemp -d 2>/dev/null)" || fail 500 "tmp" "tmp"
trap 'rm -rf "$stg"' EXIT
set +o noglob; shopt -s nullglob
metas=("$bdir"/*.meta)
shopt -u nullglob
# UM jq p/ todos os .meta: uma linha "id TAB time TAB nome TAB observação" por arquivo, na ordem
# de envio. Controle vira espaço AQUI também (um .meta mexido à mão não quebra a linha) e o nome
# vazio vira "arquivo" (o read colapsa TABs seguidos); só entra quem tem o conteúdo ao lado.
# .meta ilegível derruba o lote ⇒ refaz arquivo a arquivo; o ilegível ou VAZIO (o jq não emite
# nada) entra como "arquivo", hora 0 — como no laço de antes.
BZ_ROW='def one: tostring | gsub("[[:cntrl:]]"; " ");
  def tnum: (.time // 0) | tonumber? // 0 | floor;
  def row($id): [$id, (tnum | tostring), (.name // "" | one | if . == "" then "arquivo" else . end),
                 (.note // "" | one)] | join("\t");'
list=""
if (( ${#metas[@]} )); then
  list="$(jq -nr "$BZ_ROW"' [inputs | {id: (input_filename | split("/") | last | sub("\\.meta$"; "")), o: .}]
      | sort_by((.o | tnum), .id) | .[] | .id as $id | .o | row($id)' "${metas[@]}" 2>/dev/null)" \
  || list="$(for m in "${metas[@]}"; do b="${m##*/}"; b="${b%.meta}"
               jq -r --arg id "$b" "$BZ_ROW"' row($id)' "$m" 2>/dev/null
             done)"
  for m in "${metas[@]}"; do b="${m##*/}"; b="${b%.meta}"
    [[ $'\n'"$list"$'\n' == *$'\n'"$b"$'\t'* ]] || list+=$'\n'"$b"$'\t0\tarquivo\t'
  done
  # desempate no MESMO segundo pela hora em que o .meta foi gravado (ns; um `find` só), depois o id: um script que
  # guarda vários arquivos seguidos manda vários no mesmo segundo, e o id é aleatório
  declare -A bz_mt=()
  while IFS=$'\t' read -r f mt; do bz_mt["${f%.meta}"]="$mt"; done \
    < <(find "$bdir" -maxdepth 1 -name '*.meta' -printf '%f\t%T@\n' 2>/dev/null)
  list="$(while IFS=$'\t' read -r b t n o; do
            if [[ -n "$b" ]]; then printf '%s\t%s\t%s\t%s\t%s\n' "$b" "$t" "${bz_mt[$b]:-0}" "$n" "$o"; fi
          done <<<"$list" | LC_ALL=C sort -t $'\t' -k2,2n -k3,3n -k1,1)"
fi
lang="$( ( LOCALE=""; source "$CONTESTSDIR/$contest/conf" 2>/dev/null; printf '%s' "${LOCALE:-}" ) )"
cname="$( ( CONTEST_NAME=""; source "$CONTESTSDIR/$contest/conf" 2>/dev/null; printf '%s' "${CONTEST_NAME:-}" ) )"
case "${lang,,}" in
  en*) ixname="000_notes.txt";         ixhead="Backups of $who — ${cname:-$contest}";   ixsub="%d files, in upload order." ;;
  es*) ixname="000_observaciones.txt"; ixhead="Respaldos de $who — ${cname:-$contest}"; ixsub="%d archivos, en orden de envío." ;;
  *)   ixname="000_observacoes.txt";   ixhead="Backups de $who — ${cname:-$contest}";   ixsub="%d arquivos, em ordem de envio." ;;
esac
i=0; ix=""
while IFS=$'\t' read -r bid t _mt name note; do
  [[ "$bid" =~ ^[A-Za-z0-9_]+$ && -f "$bdir/$bid" ]] || continue
  ts="$(date -d "@$t" +%Y%m%d-%H%M%S 2>/dev/null || echo "$t")"
  safe="$(basename "$name" | tr -cd 'A-Za-z0-9._ -')"; [[ -n "$safe" ]] || safe="arquivo"
  safe="${safe:0:120}"   # .meta antigo sem o teto do upload: o nome no ZIP não passa do NAME_MAX
  zn="$(printf '%03d' "$((i+1))")_${ts}_${safe}"
  cp -f "$bdir/$bid" "$stg/$zn" 2>/dev/null || continue   # só entra no índice o que entrou no ZIP
  i=$((i+1))
  ix+="$zn"$'\n'; [[ -n "$note" ]] && ix+="    $note"$'\n'
done <<<"$list"
(( i > 0 )) || fail 404 "Sem arquivos" "empty"
{ printf '%s\n' "$ixhead"; printf "$ixsub"'\n\n' "$i"; printf '%s' "$ix"; } > "$stg/$ixname"

audit_log_to "$contest" backup-zip "owner=$who count=$i"   # auditoria: admin baixou o zip do usuário

fn="backups-$(printf '%s' "$who" | tr -cd 'A-Za-z0-9._-').zip"
printf 'Status: 200 OK\r\n'
printf 'Content-Type: application/zip\r\n'
printf 'Content-Disposition: attachment; filename="%s"\r\n' "$fn"
printf '\r\n'
# `| cat`: com stdout em ARQUIVO (resp.out do molde, teste) o `zip -` faz seek e o ZIP sai com os
# deslocamentos errados (os cabeçalhos CGI já estão lá); por um pipe ele sempre sai em fluxo.
( cd "$stg" && zip -q -r - . ) | cat
