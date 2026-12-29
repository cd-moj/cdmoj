# POST /admin/adduser   (Bearer, admin)
# body: {contest, login, fullname, email?, password?}
# Cria a conta no store por-usuário (users/<login>/account.json via user_create).
# Gera senha aleatória se não informada. Retorna a senha (em claro) p/ entrega.
# No TREINO, conta de PAPEL (sufixo .admin/.judge/…, o SUPERADMIN incluso) só pelo super-admin numa sessão
# do treino. Nos contests segue como sempre (o admin cria .judge/.staff/.cstaff do PRÓPRIO contest). Auditado.
require_method POST
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "Invalid JSON body" "bad_json"
contest="$(jq -r '.contest // empty' <<<"$body")"
login="$(jq -r '.login // empty' <<<"$body")"
fullname="$(jq -r '.fullname // empty' <<<"$body")"
email="$(jq -r '.email // empty' <<<"$body")"
password="$(jq -r '.password // empty' <<<"$body")"

[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"
is_admin || fail 403 "Admin only" "admin_required"

[[ -n "$login" && -n "$fullname" ]] || fail 400 "Missing login or fullname" "incomplete"
valid_login "$login" || fail 400 "Invalid login" "login_invalid"
# ':' e nova linha seguem proibidos: fullname/senha circulam em TSV/TXT (sc_users, placar)
[[ "$fullname" == *:* || "$fullname" == *$'\n'* ]] && fail 400 "Invalid fullname" "fullname_invalid"
[[ "$email" == *:* || "$email" == *$'\n'* ]] && fail 400 "Invalid email" "email_invalid"

treino_role_write_ok "$contest" "$login" \
  || fail 403 "Conta de papel no treino: só o super-admin da plataforma" "superadmin_required"
{ user_exists "$contest" "$login" || { [[ "$contest" == treino ]] && login_blocked_by_org "$login" "$login"; }; } \
  && fail 409 "User already exists" "user_exists"

if [[ -n "$password" ]]; then pw_policy_or_fail "$contest" "$login" "$password"   # só o treino tem regra (lib/pwhash.sh)
else password="$(tr -dc 'a-z0-9' </dev/urandom 2>/dev/null | head -c 14)"; fi
[[ "$password" == *:* || "$password" == *$'\n'* ]] && fail 400 "Invalid password" "password_invalid"

user_create "$contest" "$login" "$fullname" "$password" "$email" \
  || fail 500 "Could not create user" "user_create_failed"
audit_log_to "$contest" "adduser" "login=$login"

ok_json '{action:"adduser", contest:$c, login:$l, password:$p}' \
  --arg c "$contest" --arg l "$login" --arg p "$password"
