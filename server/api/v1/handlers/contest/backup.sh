# /contest/backup?contest=<id>   (Bearer)
#   GET                          -> lista os backups do PRÓPRIO usuário
#   POST {filename, file_b64, note?} -> guarda um backup (versão de solução; não perde trabalho)
#                                   SÓ durante a prova (competitor_write_guard: 403 antes/depois)
#   POST {action:"delete", id}   -> remove um backup próprio
# Armazenamento: contests/<c>/backups/<login>/<id> (conteúdo) + <id>.meta ({name,size,time[,note]}).
# OBSERVAÇÃO (`note`, 16/12/2026): uma linha, como a mensagem de um commit — opcional, até
# BACKUP_NOTE_MAX (120) caracteres; o servidor troca caractere de controle (\n, \t…) e os de
# direção do texto por espaço, apara e CORTA o excesso (nunca recusa: o envio é o que importa).
# Vai só no .meta (as duas listas a levam de graça); o audit registra só note=1.
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"

# backup desabilitado pelo admin (conf BACKUP=0) -> rejeita QUALQUER operação do usuário
[[ "$(. "$CONTESTSDIR/$contest/conf" 2>/dev/null; printf '%s' "${BACKUP:-}")" == 0 ]] \
  && fail 403 "Backup desabilitado pelo administrador do contest" "backup_disabled"

login="$SESSION_LOGIN"
valid_id "$login" || fail 400 "login inválido" "login_invalid"

# saneia a observação: só string; controle (C0/DEL/C1) e marcas de direção/separadores de linha
# do Unicode viram espaço (a nota é UMA linha e é exibida ao lado do nome do arquivo); apara;
# corta em $max CARACTERES (o slice do jq conta code points) e apara de novo.
BACKUP_NOTE_JQ='(.note // "") | if type == "string" then . else "" end
  | gsub("[[:cntrl:]\u0080-\u009f\u200e\u200f\u2028\u2029\u202a-\u202e\u2066-\u2069]"; " ")
  | gsub("^\\s+|\\s+$"; "") | .[0:$max] | gsub("\\s+$"; "")'
bdir="$CONTESTSDIR/$contest/backups/$login"
BACKUP_NAME_MAX=120

if [[ "${REQUEST_METHOD:-GET}" == GET ]]; then
  set +o noglob; shopt -s nullglob
  items=()
  for m in "$bdir"/*.meta; do
    [[ -f "$m" ]] || continue
    bid="$(basename "$m" .meta)"
    items+=("$(jq -c --arg id "$bid" '. + {id:$id}' "$m" 2>/dev/null)")
  done
  shopt -u nullglob
  out="$( ((${#items[@]})) && printf '%s\n' "${items[@]}" | jq -cs 'sort_by(-.time)' || echo '[]')"
  # a lista cresce com os envios (e cada observação pode ter 120 caracteres): por ARQUIVO, nunca
  # --argjson (teto de 128 KiB por argumento) — ver ok_json_slurp em lib/common.sh
  ok_json_slurp '{backups:$b[0]}' b "$out"
  exit 0
fi

require_method POST
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
action="$(jq -r '.action // "upload"' <<<"$body")"

case "$action" in
  delete)
    id="$(jq -r '.id // empty' <<<"$body")"
    [[ "$id" =~ ^[A-Za-z0-9_]+$ ]] || fail 400 "id inválido" "id_invalid"
    dname="$(jq -r '.name // ""' "$bdir/$id.meta" 2>/dev/null)"   # nome ANTES de remover (auditoria)
    rm -f "$bdir/$id" "$bdir/$id.meta"
    audit_log_to "$contest" backup-delete "login=$login id=$id name=$dname"
    ok_json '{deleted:true, id:$id}' --arg id "$id"
    ;;
  *)
    # GRAVAR só durante a janela da prova (a mesma do /submit; decisão do Ribas, 2026-09-15):
    # antes do início e depois do fim o time não guarda arquivo — listar/baixar/apagar seguem
    # livres (é o trabalho dele, ele leva de volta). Admin/juiz/chefe gravam sempre.
    source "$_LIBDIR/contest-gate.sh"
    competitor_write_guard "$contest" "gravar backup"
    fn="$(jq -r '.filename // empty' <<<"$body")"
    fb="$(jq -r '.file_b64 // empty' <<<"$body")"
    [[ -n "$fn" && -n "$fb" ]] || fail 422 "Informe filename e file_b64" "missing"
    note="$(jq -r --argjson max "${BACKUP_NOTE_MAX:-120}" "$BACKUP_NOTE_JQ" <<<"$body")"
    safe="$(basename "$fn" | tr -cd 'A-Za-z0-9._ -')"; safe="${safe## }"; [[ -n "$safe" ]] || safe="arquivo"
    # nome com teto (o ZIP do admin o usa como nome de arquivo: NAME_MAX 255); corta pelo começo e
    # mantém a extensão, que é o que diz o que o arquivo é
    if (( ${#safe} > BACKUP_NAME_MAX )); then
      ext="${safe##*.}"; [[ "$safe" == *.* && ${#ext} -le 10 ]] && ext=".$ext" || ext=""
      safe="${safe:0:$((BACKUP_NAME_MAX - ${#ext}))}$ext"
    fi
    mkdir -p "$bdir"
    id="$(printf '%s%s%s' "$EPOCHSECONDS" "$RANDOM" "$login" | md5sum | cut -c1-20)"
    if ! printf '%s' "$fb" | base64 -d > "$bdir/$id" 2>/dev/null; then rm -f "$bdir/$id"; fail 422 "Arquivo inválido (base64)" "file_b64"; fi
    sz="$(stat -c%s "$bdir/$id" 2>/dev/null || echo 0)"
    if (( ${sz:-0} > 10485760 )); then rm -f "$bdir/$id"; fail 413 "Arquivo muito grande (máx 10MB)" "too_large"; fi
    jq -cn --arg n "$safe" --argjson s "${sz:-0}" --argjson t "$EPOCHSECONDS" --arg note "$note" \
      '{name:$n, size:$s, time:$t} + (if $note != "" then {note:$note} else {} end)' > "$bdir/$id.meta"
    audit_log_to "$contest" backup-upload "login=$login id=$id name=$safe size=${sz:-0}${note:+ note=1}"
    ok_json '{saved:true, id:$id, name:$n, size:$s, time:$t, note:$note}' --arg id "$id" --arg n "$safe" --argjson s "${sz:-0}" --argjson t "$EPOCHSECONDS" --arg note "$note"
    ;;
esac
