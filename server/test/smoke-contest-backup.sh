#!/bin/bash
# BACKUP do competidor: GRAVAR só durante a prova (decisão do Ribas, 2026-09-15) — antes do início
# 403 contest_not_started, depois do fim 403 contest_ended (fim EFETIVO da sessão: sede prorrogada
# segue gravando), staff nunca (403 role_forbidden), admin/juiz sempre; listar/baixar/apagar seguem
# livres (o time leva o trabalho dele de volta); BACKUP=0 no conf desliga tudo p/ o time.
# OBSERVAÇÃO (16/12/2026): `note` saneada (controle/direção → espaço, aparada, 120 caracteres), só no
# .meta, audit só `note=1`; `q` do admin casa nome OU observação; o ZIP do admin numera pela hora de
# envio e leva o índice 000_observacoes.txt no LOCALE (.meta ilegível entra como "arquivo").
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/.." && pwd)"; ROUTER="$ROOT/api/v1/router.sh"
FIX="$(mktemp -d)"; SESS="$(mktemp -d)"; trap 'rm -rf "$FIX" "$SESS"' EXIT
source "$(dirname "$(readlink -f "$0")")/fixture.sh"
C="$FIX/bk"; mkdir -p "$C/var"
NOW="$EPOCHSECONDS"
conf(){ printf 'CONTEST_ID=bk\nCONTEST_MODULES=sedes,maquinas,baloes,coortes,inscricoes\nCONTEST_TYPE=icpc\nCONTEST_START=%s\nCONTEST_END=%s\n%s\n' "$1" "$2" "${3:-}" > "$C/conf"; }
conf "$((NOW-3600))" "$((NOW+3600))"
fx_user "$C" bk.admin p Admin; fx_user "$C" j.judge p Judge; fx_user "$C" s.staff p Staff; fx_user "$C" time01 p Time
for s in "adm bk.admin" "jdg j.judge" "stf s.staff" "t1 time01"; do set -- $s; printf 'CONTEST=bk\nLOGIN=%s\nLOGINAT=1\n' "$2" > "$SESS/$1"; done
call(){ OUT="$(PATH_INFO="$1" REQUEST_METHOD="$2" QUERY_STRING="contest=bk${5:+&$5}" HTTP_AUTHORIZATION="Bearer ${4:-t1}" \
    CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" <<<"${3:-}" 2>&1)"; BODY="$(printf '%s' "$OUT" | awk 'f{print} /^\r?$/{f=1}')"; }
pass=0; fail=0; ck(){ if eval "$2"; then echo "  ok: $1"; ((pass++)); else echo "  FAIL: $1 :: ${BODY:0:200}"; ((fail++)); fi; }
J(){ jq -r "$1" <<<"$BODY" 2>/dev/null; }
SAVE='{"filename":"sol.cpp","file_b64":"aW50IG1haW4oKXt9"}'

echo "== durante a prova: grava, lista, baixa, apaga =="
call /contest/backup POST "$SAVE" t1;  ck "time grava -> 200"            '[[ "$(J .saved)" == true ]]'; ID="$(J .id)"
call /contest/backup GET '' t1;         ck "lista o próprio"              '[[ "$(J ".backups|length")" == 1 ]]'
call /contest/backup-file GET '' t1 "id=$ID"; ck "baixa o próprio"       '[[ "$OUT" == *"Status: 200"* ]]'

echo "== ANTES do início: time e .mon não gravam; juiz/admin gravam; staff nunca =="
conf "$((NOW+3600))" "$((NOW+7200))"
call /contest/backup POST "$SAVE" t1
ck "time antes do início -> 403 contest_not_started" '[[ "$OUT" == *"Status: 403"* && "$(J .error.code)" == contest_not_started ]]'
call /contest/backup GET '' t1;         ck "…mas LISTA (leitura livre)"   '[[ "$(J ".backups|length")" == 1 ]]'
call /contest/backup-file GET '' t1 "id=$ID"; ck "…e BAIXA"              '[[ "$OUT" == *"Status: 200"* ]]'
call /contest/backup POST "$SAVE" jdg;  ck "juiz grava antes do início"   '[[ "$(J .saved)" == true ]]'
call /contest/backup POST "$SAVE" adm;  ck "admin grava"                  '[[ "$(J .saved)" == true ]]'
call /contest/backup POST "$SAVE" stf
ck "staff nunca -> 403 role_forbidden"  '[[ "$OUT" == *"Status: 403"* && "$(J .error.code)" == role_forbidden ]]'

echo "== DEPOIS do fim: não grava; sede prorrogada ainda grava; apagar segue livre =="
conf "$((NOW-7200))" "$((NOW-3600))"
call /contest/backup POST "$SAVE" t1
ck "time depois do fim -> 403 contest_ended" '[[ "$OUT" == *"Status: 403"* && "$(J .error.code)" == contest_ended ]]'
printf '[{"regex":"^time01$","end":%s,"reason":"prorrogada"}]' "$((NOW+1800))" > "$C/time-overrides.json"
call /contest/backup POST "$SAVE" t1;   ck "sede prorrogada grava"        '[[ "$(J .saved)" == true ]]'; ID2="$(J .id)"
rm -f "$C/time-overrides.json"
call /contest/backup POST "{\"action\":\"delete\",\"id\":\"$ID2\"}" t1
ck "apagar depois do fim segue livre"   '[[ "$(J .deleted)" == true ]]'
call /contest/backup GET '' t1;         ck "lista depois do fim"          '[[ "$(J ".backups|length")" == 1 ]]'

echo "== OBSERVAÇÃO (note): uma linha, saneada, cortada em 120, só no .meta; audit só note=1 =="
conf "$((NOW-3600))" "$((NOW+3600))"
rm -rf "$C/backups/time01"
NB="$(jq -cn '{filename:"A.cpp", file_b64:"aW50IG1haW4oKXt9",
  note:("  Versão com BIT\n— passou\tnos <b>exemplos</b> & ‮ok  " + ("x" * 200))}')"
call /contest/backup POST "$NB" t1;     ck "grava com observação"         '[[ "$(J .saved)" == true ]]'; NID="$(J .id)"
ck "resposta devolve a observação saneada" '[[ "$(J .note)" == "Versão com BIT — passou nos <b>exemplos</b> &  ok  x"* ]]'
call /contest/backup GET '' t1
NOTE="$(J ".backups[]|select(.id==\"$NID\")|.note")"
ck "GET lista a observação"              '[[ "$NOTE" == "Versão com BIT — passou nos <b>exemplos</b> & "* ]]'
ck "sem quebra de linha/TAB/controle de direção" '[[ "$NOTE" != *$'"'"'\n'"'"'* && "$NOTE" != *$'"'"'\t'"'"'* && "$NOTE" != *$'"'"'‮'"'"'* ]]'
ck "cortada em 120 caracteres"           '[[ "$(jq -rn --arg n "$NOTE" "\$n|length")" == 120 ]]'
ck "aparada (sem espaço na ponta)"       '[[ "$NOTE" != " "* && "$NOTE" != *" " ]]'
ck "audit: note=1, nunca o texto"        'grep -q "backup-upload.*id=$NID.*note=1" "$C/var/admin-audit.log" && ! grep -q "Versão com BIT" "$C/var/admin-audit.log"'
call /contest/backup POST '{"filename":"B.py","file_b64":"cHJpbnQoMSk=","note":123}' t1; BID="$(J .id)"
ck "note que não é texto = sem observação" '[[ "$(jq -r "has(\"note\")" "$C/backups/time01/$BID.meta")" == false ]]'
call /contest/backup POST "$SAVE" t1;   SID="$(J .id)"
ck "sem note: .meta como antes"          '[[ "$(jq -c "keys" "$C/backups/time01/$SID.meta")" == "[\"name\",\"size\",\"time\"]" ]]'
ck "sem note: audit sem note="           '! grep -q "id=$SID.*note=" "$C/var/admin-audit.log"'
call /contest/backup POST '{"filename":"C.c","file_b64":"aW50IG1haW4oKXt9","note":"   \n\t  "}' t1; WID="$(J .id)"
ck "só espaço/controle = sem observação" '[[ "$(jq -r "has(\"note\")" "$C/backups/time01/$WID.meta")" == false ]]'

echo "== admin/backups: q casa o nome OU a observação =="
call /contest/admin/backups GET '' adm "q=BIT"
ck "q acha pela observação"              '[[ "$(J "[.backups[].id]|join(\",\")")" == "$NID" ]]'
ck "a lista do admin leva a observação"  '[[ "$(J ".backups[]|select(.id==\"$NID\")|.note")" == "Versão com BIT — passou nos <b>exemplos</b> & "* ]]'
call /contest/admin/backups GET '' adm "q=sol.cp"
ck "q segue achando pelo nome"           '[[ "$(J "[.backups[]|select(.login==\"time01\")|.id]|join(\",\")")" == "$SID" ]]'
call /contest/admin/backups GET '' adm "q=bit"
ck "q sem diferenciar caixa (ASCII)"     '[[ "$(J ".backups|length")" == 1 ]]'

if command -v zip >/dev/null && command -v unzip >/dev/null && command -v python3 >/dev/null; then
echo "== ZIP do admin: ordem de envio + índice com as observações no LOCALE =="
D="$C/backups/time01"
# horas fora da ordem dos ids: o ZIP tem de seguir a HORA (antes seguia o id, aleatório)
for pair in "$NID:$((NOW-50))" "$BID:$((NOW-300))" "$SID:$((NOW-10))" "$WID:$((NOW-100))"; do
  id="${pair%%:*}"; t="${pair#*:}"; jq --argjson t "$t" '.time=$t' "$D/$id.meta" > "$D/$id.meta.t" && mv "$D/$id.meta.t" "$D/$id.meta"; done
zipcall(){ PATH_INFO=/contest/admin/backup-zip REQUEST_METHOD=GET QUERY_STRING="contest=bk&login=time01" HTTP_AUTHORIZATION="Bearer adm" \
    CONTESTSDIR="$FIX" SESSIONDIR="$SESS" bash "$ROUTER" </dev/null > "$FIX/z.raw" 2>/dev/null   # stdout em ARQUIVO de propósito (o handler não pode depender de pipe)
  python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); open(sys.argv[2],"wb").write(d[d.index(b"\r\n\r\n")+4:])' "$FIX/z.raw" "$FIX/z.zip"; }
zipcall; ZL="$(unzip -Z1 "$FIX/z.zip" | LC_ALL=C sort)"; BODY="$ZL"
ck "índice 000_observacoes.txt (LOCALE pt)" '[[ "$ZL" == *"000_observacoes.txt"* ]]'
ck "numerado pela hora de envio"         '[[ "$(sed -n 2,5p <<<"$ZL" | sed -E "s/^[0-9]{3}_[0-9-]+_//" | paste -sd,)" == "B.py,C.c,A.cpp,sol.cpp" ]]'
IX="$(unzip -p "$FIX/z.zip" 000_observacoes.txt)"; BODY="$IX"
ck "índice: cabeçalho com time e contagem" '[[ "$(sed -n 1p <<<"$IX")" == "Backups de time01 — bk" && "$(sed -n 2p <<<"$IX")" == "4 arquivos, em ordem de envio." ]]'
ck "índice: observação embaixo do arquivo" '[[ "$(grep -A1 "_A.cpp$" <<<"$IX" | sed -n 2p)" == "    Versão com BIT — passou nos <b>exemplos</b> & "* ]]'
ck "índice: arquivo sem observação sem linha extra" '[[ "$(grep -A1 "_B.py$" <<<"$IX" | sed -n 2p)" == *"_C.c" ]]'
printf 'CONTEST_NAME=%q\nLOCALE=en\n' 'Copa Teste' >> "$C/conf"
zipcall; ZL="$(unzip -Z1 "$FIX/z.zip")"; BODY="$ZL"
ck "LOCALE=en: 000_notes.txt com cabeçalho em inglês" '[[ "$ZL" == *"000_notes.txt"* && "$(unzip -p "$FIX/z.zip" 000_notes.txt | sed -n 1,2p | paste -sd"|")" == "Backups of time01 — Copa Teste|4 files, in upload order." ]]'
# MESMO segundo: desempata pela gravação do .meta, nunca pelo id (aleatório) — grava primeiro o de MAIOR id
if [[ "$BID" > "$WID" ]]; then P1="$BID"; P2="$WID"; else P1="$WID"; P2="$BID"; fi
for id in "$P1" "$P2"; do jq --argjson t "$((NOW-300))" '.time=$t' "$D/$id.meta" > "$D/$id.meta.t" && mv "$D/$id.meta.t" "$D/$id.meta"; sleep 0.05; done
zipcall; ZL="$(unzip -Z1 "$FIX/z.zip" | LC_ALL=C sort)"; BODY="$ZL"
ck "mesmo segundo: a ordem de gravação, não a do id" '[[ "$(sed -n 2,3p <<<"$ZL" | sed -E "s/^[0-9]{3}_[0-9-]+_//" | paste -sd,)" == "$(jq -r .name "$D/$P1.meta"),$(jq -r .name "$D/$P2.meta")" ]]'
printf '{quebrado' > "$D/$SID.meta"
zipcall; ZL="$(unzip -Z1 "$FIX/z.zip")"; BODY="$ZL"
ck ".meta ilegível não derruba o ZIP (entra como arquivo)" '[[ "$(grep -c "^00[1-9]_" <<<"$ZL")" == 4 && "$ZL" == *"_arquivo"* && "$ZL" == *"_A.cpp"* ]]'
else echo "== ZIP do admin: pulado (falta zip, unzip ou python3)"; fi

echo "== tamanho: lista > 128 KiB sai por arquivo; nome do arquivo com teto =="
fx_user "$C" time02 p Time2; printf 'CONTEST=bk\nLOGIN=time02\nLOGINAT=1\n' > "$SESS/t2"
D2="$C/backups/time02"; mkdir -p "$D2"
# 400 envios com nome e observação no teto (a observação em 2 bytes por caractere): ~190 KB de lista
LN="$(printf 'n%.0s' {1..116}).cpp"; LO="$(printf 'é%.0s' {1..120})"
for k in $(seq -w 1 400); do : > "$D2/big$k"
  jq -cn --arg n "$LN" --arg o "$LO" --argjson t "$((NOW-1000+10#$k))" '{name:$n, size:0, time:$t, note:$o}' > "$D2/big$k.meta"; done
# JQ_SAFE=0: sem a rede do embrulho do jq — o handler é que tem de mandar a lista por arquivo
JQ_SAFE=0 call /contest/backup GET '' t2
ck "lista de 400 (> 128 KiB) sai inteira, sem jq_safe" '[[ "$(J ".backups|length")" == 400 && "$(printf %s "$BODY" | wc -c)" -gt 131072 ]]'
rm -rf "$D2"
LONGFN="$(printf 'a%.0s' {1..300}).cpp"
call /contest/backup POST "$(jq -cn --arg f "$LONGFN" '{filename:$f, file_b64:"aW50IG1haW4oKXt9"}')" t2
ck "nome de 304 caracteres: cortado em 120, mantém a extensão" '[[ "$(J .name)" == aaaa*.cpp && "$(J ".name|length")" == 120 ]]'
call /contest/backup GET '' t2
ck "o nome cortado é o que a lista mostra" '[[ "$(J ".backups[0].name|length")" == 120 ]]'

echo "== BACKUP=0: tudo desabilitado p/ o time =="
conf "$((NOW-3600))" "$((NOW+3600))" 'BACKUP=0'
call /contest/backup POST "$SAVE" t1;   ck "BACKUP=0 -> 403 backup_disabled" '[[ "$OUT" == *"Status: 403"* && "$(J .error.code)" == backup_disabled ]]'
call /contest/backup GET '' t1;         ck "listar também 403"            '[[ "$OUT" == *"Status: 403"* ]]'

echo ""; echo "RESULT: $pass passed, $fail failed"; exit $(( fail>0?1:0 ))
