# POST /contest/admin/users-set-password?contest=<id>  (admin) {password, include_disabled?}
# Troca a senha de TODOS os usuários não-privilegiados para uma senha única (uso clássico
# em prova: após todos logarem, troca-se a senha de todos por uma secreta). Pula contas
# privilegiadas (lista de is_reserved_role_login, replicada na regex do awk — inclui .cjudge).
# Por padrão pula desabilitados (senha '!...'); include_disabled inclui.
require_method POST
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
# guarda: no TREINO isto resetaria ~todas as contas da plataforma de uma vez — nunca faz sentido
[[ "$contest" == treino ]] && fail 400 "Troca de senha geral não se aplica ao treino" "treino_forbidden"
require_contest "$contest"
require_auth_contest "$contest"
is_admin || fail 403 "Apenas o admin do contest" "admin_required"
# contest COMPARTILHADO: os participantes entram com a senha do TREINO; gravar uma senha local nos overlays
# (inscrição/bloqueio) era uma conversão PARCIAL por acidente (a senha local é autoritativa e passava a sair
# nas etiquetas). Converter p/ contas próprias é outra ação, com prévia: /contest/admin/users-convert.
[[ "$(_users_source "$contest")" != "$contest" ]] \
  && fail 409 "Contest com usuários do Treino Livre: a senha é a do treino. Para contas próprias, converta (Pessoas › Contas)." "shared_users"
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
password="$(jq -r '.password // empty' <<<"$body")"
inc="$(jq -r 'if .include_disabled==true then "1" else "0" end' <<<"$body")"
[[ -n "$password" ]] || fail 422 "Informe a senha" "password_missing"
pw_policy_or_fail "$contest" "" "$password"
(( ${#password} <= 128 )) || fail 422 "Senha muito longa" "password_long"
case "$password" in *:*) fail 422 "Senha não pode conter ':'" "colon";; esac

# troca no account.json de cada não-privilegiado (auth lê direto do account.json)
count=0
while IFS= read -r u; do
  [[ -n "$u" ]] || continue
  is_reserved_role_login "$u" && continue
  cur="$(user_password "$contest" "$u")"
  [[ "$inc" != 1 && "${cur:0:1}" == "!" ]] && continue
  account_merge "$contest" "$u" '.password=$p|.updated_at=$t' \
    --arg p "$password" --argjson t "$EPOCHSECONDS" && count=$((count+1))
done < <(list_users "$contest")
audit_log_to "$contest" users-set-password "count=$count include_disabled=$inc"
ok_json '{updated:true, count:$n}' --argjson n "${count:-0}"
