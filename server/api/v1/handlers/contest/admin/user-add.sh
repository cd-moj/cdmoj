# POST /contest/admin/user-add?contest=<id>  (admin DO contest)
#   {login,password?,fullname?,email?, univ_short?,univ_full?,country?,region?}
# Adiciona OU atualiza (reset de senha) um usuário do contest. Devolve a credencial.
# `fullname` é o nome do time (campo ÚNICO de nome); os campos de TIME (opcionais)
# mesclam no `.team` do account.json (team_fields_json).
contest="$(param contest)"
[[ -n "$contest" ]] || fail 400 "Missing contest" "contest_missing"
require_contest "$contest"
require_auth_contest "$contest"
is_admin || fail 403 "Apenas o admin do contest" "admin_required"
source "$_LIBDIR/contest-create.sh"
body="$(read_body)"
jq -e . >/dev/null 2>&1 <<<"$body" || fail 400 "JSON inválido" "bad_json"
login="$(jq -r '.login // empty' <<<"$body")"
pass="$(jq -r '.password // empty' <<<"$body")"
full="$(jq -r '.fullname // empty' <<<"$body")"
email="$(jq -r '.email // empty' <<<"$body")"
[[ -n "$login" ]] || fail 400 "Informe o login" "missing"
valid_login "$login" || fail 422 "login inválido" "login_invalid"
# conta de PAPEL do treino (o super incluso) só pelo super-admin — a regra do /admin/passwd (treino_role_write_ok)
treino_role_write_ok "$contest" "$login" \
  || fail 403 "Conta de papel do treino: só o super-admin da plataforma" "superadmin_required"
if [[ -n "$pass" ]]; then pw_policy_or_fail "$contest" "$login" "$pass"   # só o treino tem regra (lib/pwhash.sh)
elif [[ "$contest" == treino ]]; then pass="$(user_genpass)"; else pass="$(cc_genpass)"; fi
[[ -z "$full" ]] && full="$login"
# nome: ':' vira '∶' (o placar TXT separa por ':' — name_clean); senha/email seguem sem ':'
full_in="$full"; name_clean full "$full"; adj=$NAME_CLEAN_COLON; [[ -n "$full" ]] || full="$login"
case "$pass$email" in *:*) fail 422 "senha/email não podem conter ':'" "colon";; esac

# account.json é a fonte (auth/placar leem direto dele)
teamj="$(team_fields_json "$body")"
RESET=0
# no treino, nome de org de outra conta conta como login em uso (a regra do user_create)
[[ "$contest" == treino ]] && ! user_exists "$contest" "$login" && login_blocked_by_org "$login" "$login" \
  && fail 409 "Login já em uso" "user_exists"
if user_exists "$contest" "$login"; then
  # reset de senha = reabilitar (tira a marca `disabled`) E derrubar as sessões abertas: o token antigo de uma conta
  # com senha vazada seguia valendo (auditoria do painel, 03/10/2026)
  account_merge "$contest" "$login" '.password=$p|.fullname=$f|.email=$e|.updated_at=$t|del(.disabled)' \
    --arg p "$pass" --arg f "$full" --arg e "$email" --argjson t "$EPOCHSECONDS" \
    || fail 500 "Falha ao gravar" "write_fail"
  RESET=1
else
  user_create "$contest" "$login" "$full" "$pass" "$email" || fail 500 "Falha ao criar" "write_fail"
fi
account_team_merge "$contest" "$login" "$teamj" || fail 500 "Falha ao gravar time" "write_fail"
(( RESET )) && [[ "$login" != "$SESSION_LOGIN" ]] && remove_contest_sessions "$contest" "$login" >/dev/null 2>&1
audit_log_to "$contest" user-add "login=$login$( (( RESET )) && echo ' reset=1')"
ok_json '{saved:true, user:{login:$l, password:$p, fullname:$f, email:$e}}
         + (if $adj == 1 then {adjusted:[{login:$l, field:"fullname", from:$fi, to:$f}]} else {} end)' \
    --argjson adj "$adj" --arg fi "$full_in" \
  --arg l "$login" --arg p "$pass" --arg f "$full" --arg e "$email"
