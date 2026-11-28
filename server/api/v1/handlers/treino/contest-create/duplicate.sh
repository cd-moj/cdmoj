# POST /treino/contest-create/duplicate  (auth treino, pode criar)
# {from, id?, name?, start?, end?, admin?, users?|users_from?|users_copy_from?} -> cria um contest NOVO a partir
# de um existente: conf+problemas+visual copiados; submissões NUNCA; USUÁRIOS só se pedidos no body: users[],
# users_from (compartilhar o treino) ou users_copy_from (levar as contas de um contest — em geral o próprio `from` —
# com as mesmas senhas; só o DONO dele ou um superadmin: cc_users_copy_check). Senão só a conta admin.
# Datas: start=agora, end=start+duração original.
# Enunciados custom copiados POR ARQUIVO (statement_file + 4º arg do cc_create — sem b64).
# GATE do origem: mesmo do export — created-by + (dono OU admin), senão 404.
require_method POST
require_auth_contest treino
source "$_LIBDIR/contest-create.sh"
cc_can_create "$SESSION_LOGIN" || fail 403 "Sem permissão para criar contest" "create_forbidden"
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
from="$(jq -r '.from // empty' <<<"$body")"
{ [[ -n "$from" ]] && valid_id "$from"; } || fail 400 "Informe from" "from_missing"
cdir="$CONTESTSDIR/$from"
cowner="$(cc_contest_owner "$from")"   # owner › created-by (contest legado só tem o created-by)
{ [[ -f "$cdir/created-by" && -f "$cdir/conf" ]] && cc_contest_visible_to "$SESSION_LOGIN" "$cowner"; } \
  || fail 404 "Contest não encontrado" "notfound"

base="$(cc_export_spec "$from" none)"
[[ -n "$base" ]] || fail 500 "Falha ao ler o contest" "export_fail"

# enunciados custom do origem entram por statement_file/statement_pdf_file (cópia por arquivo)
srcdir="$cdir/enunciados"
tmpd="$(mktemp -d)" || fail 500 "tmp" "tmp"
: > "$tmpd/probs.jsonl"
while IFS= read -r pj; do
  [[ -n "$pj" ]] || continue
  skey="$(jq -r '.problem_id // ""' <<<"$pj")"; skey="${skey//\//#}"
  hf=""; pf=""
  [[ -n "$skey" && -f "$srcdir/$skey.html" ]] && hf="$skey.html"
  [[ -n "$skey" && -f "$srcdir/$skey.pdf"  ]] && pf="$skey.pdf"
  jq -c --arg hf "$hf" --arg pf "$pf" '.
    + (if $hf != "" then {statement_file:$hf} else {} end)
    + (if $pf != "" then {statement_pdf_file:$pf} else {} end)' <<<"$pj" >> "$tmpd/probs.jsonl"
done < <(jq -c '(.problems // [])[]' <<<"$base")
probs="$(jq -cs '.' "$tmpd/probs.jsonl")"; rm -rf "$tmpd"
[[ -n "$probs" ]] || probs='[]'

spec="$(jq -c --argjson probs "$probs" --argjson o "$body" --argjson now "$EPOCHSECONDS" '
  ((.end // 0) - (.start // 0)) as $dur
  | (.start // 0) as $oldst
  | ((.login_start // 0) as $ls | (.start // 0) as $st | if $ls > 0 and $st > $ls then $st - $ls else 0 end) as $lead
  | ((.freeze // 0) as $fz | (.end // 0) as $en | if $fz > 0 and $en > $fz then $en - $fz else 0 end) as $fb
  | del(.id, .start, .end, .login_start, .freeze)
  | .problems = $probs
  | .name = ($o.name // ("Cópia de " + (.name // "")))
  | .start = ($o.start // $now)
  | .end   = ($o.end // (.start + (if $dur > 0 then $dur else 10800 end)))
  | (if $lead > 0 then .login_start = (.start - $lead) else . end)
  | (if $fb > 0 then .freeze = (.end - $fb) else . end)
  # módulos: o PLANO de rodadas anda junto com as datas (mesmo delta); prorrogações por sede
  # eram do fim antigo e não viajam
  | (if (.modules.rodadas.rounds|type) == "array" and $oldst > 0 then (.start - $oldst) as $dl
       | .modules.rodadas.rounds |= map(. + (if (.start|type)=="number" then {start:(.start + $dl)} else {} end)
                                          + (if (.end|type)=="number" then {end:(.end + $dl)} else {} end)
                                          + (if ((.freeze // 0)|type)=="number" and (.freeze // 0) > 0 then {freeze:(.freeze + $dl)} else {} end))
     else . end)
  | (if (.modules.sedes|type) == "object" then del(.modules.sedes.time_overrides) else . end)
  | (if $o.id then .id = $o.id else . end)
  | (if $o.admin then .admin = $o.admin else . end)
  # usuários: NUNCA herdados do origem (o cabeçalho sempre disse isso, mas o export traz `users_from` e ele
  # passava calado — duplicar um contest compartilhado criava outro compartilhado sem aviso; 28/09/2026).
  # Compartilhar de novo = pedir explicitamente (`users_from` no body — o assistente passa pela confirmação).
  | del(.users, .users_from)
  | (if $o.users then .users = $o.users else . end)
  | (if $o.users_from then .users_from = $o.users_from else . end)
  | (if $o.users_copy_from then .users_copy_from = $o.users_copy_from else . end)
  | (if ((.problems // [])|length) == 0 then .allow_empty = true else . end)' <<<"$base")"
[[ -n "$spec" ]] || fail 500 "Falha ao montar o spec" "spec_fail"
# prioridade SUPER é do super-admin do treino (cc_create recusa p/ os outros): a cópia feita por outra conta nasce
# Prova — duplicar a Maratona p/ treinar não pode virar 403 nem herdar a frente de toda fila
if [[ "$(jq -r '.priority // ""' <<<"$spec")" == super ]] && ! superadmin_login "$SESSION_LOGIN"; then
  spec="$(jq -c '.priority = "prova"' <<<"$spec")"
fi

# quem duplica precisa poder VER cada problema (topo E rodadas planejadas): um .admin do treino
# copiando um contest alheio herdaria os privados do dono — mesma guarda do create
cc_spec_guard "$spec" "$SESSION_LOGIN"

cc_create "$spec" "$SESSION_LOGIN" "$SESSION_NAME" "$srcdir"
_cid="$(jq -r '.contest_id' <<<"$CC_RESULT")"
audit_log contest-create "duplicate from=$from id=$_cid $(cc_audit_summary "$_cid")"
ok_json '$r' --argjson r "$CC_RESULT"
