# GET /treino/problem?id=<problem-id>[&lang=pt|en|es][&part=statement|meta]
# Retorna o JSON do problema. TRÊS formas (07/12/2026; antes a página baixava o enunciado em TODOS os idiomas para
# mostrar um — 1,1 GB dos 2,2 GB de enunciado servidos em novembro eram traduções que ninguém abriu):
#   · sem `lang` nem `part` = o json INTEIRO, como sempre (`statement_html_b64` = PT + `statements{<lang>}`). Fica para
#     sempre: o `moj-comp` instalado nas máquinas dos alunos e as abas abertas antes do deploy leem esta forma.
#   · `lang=<l>` = os metadados (sem `statement_html_b64` nem `statements`) + `titles{<lang>}` + `statement:{lang,
#     title,html_b64}` de UM idioma: o pedido se o problema o tem, senão o PT (o `lang` de dentro diz qual saiu).
#   · `part=statement` = só `{id,statement_langs,titles,statement}` (a troca de idioma na página; `lang` ausente = pt);
#     `part=meta` = os metadados + `titles`, sem enunciado nenhum (o `moj-comp samples`).
# ETag (arquivo do problema + este handler + forma) e `private, no-cache`: quem reabre recebe 304. O portão de
# público e o log de atividade rodam ANTES do 304 — despublicado é 404 mesmo com cache. ⚠ Atrás do microcache do
# nginx (`moj-cache-api.conf`) o `If-None-Match` do cliente NÃO chega aqui (o nginx o troca ao consultar com cache):
# o 304 sai do PRÓPRIO nginx, comparando com o ETag desta resposta (forte ou o `W/` do gzip) — o navegador economiza
# os bytes, mas esta rota roda inteira quando o cache venceu. O 304 daqui vale com o microcache desligado.
id="$(param id)"
[[ -n "$id" ]] || fail 400 "Missing problem id" "id_missing"
valid_id "$id" || fail 400 "Invalid problem id" "id_invalid"
lang="$(param lang)"; part="$(param part)"
[[ -z "$lang" || "$lang" =~ ^(pt|en|es)$ ]] || fail 400 "Invalid statement language" "lang_invalid"
[[ -z "$part" || "$part" =~ ^(statement|meta)$ ]] || fail 400 "Invalid part" "part_invalid"
[[ "$part" == statement && -z "$lang" ]] && lang=pt
f="$CONTESTSDIR/treino/var/jsons/$id.json"
[[ -f "$f" ]] || fail 404 "Problem not found" "problem_notfound"
# 3ª camada anti-vazamento: esta rota é ANÔNIMA e serve o ENUNCIADO INTEIRO. Estar em var/jsons/ já
# deveria significar "público" (é o gerador quem decide), mas um bug do gerador já vazou prova em
# elaboração p/ a internet — então quem serve também confere. `!= false` (e não `== true`) de
# propósito: json legado sem o campo passa; só o explicitamente privado é barrado.
jq -e '.public != false' "$f" >/dev/null 2>&1 || fail 404 "Problem not found" "problem_notfound"
# atividade: quem abriu qual problema (a rota segue ANÔNIMA — load_session é soft: com
# Bearer válido loga o login, sem ele loga "anon"; o front manda o token quando existe). A troca de
# idioma (part=statement) não é uma visita nova.
if [[ "$part" != statement ]]; then
  load_session 2>/dev/null || true
  activity_log problem-view "id=$id${lang:+ lang=$lang}"
fi

# ETag: data e tamanho do json + data deste handler (deploy que muda a forma invalida) + a forma pedida
# (comparação por CONTER: o gzip do nginx devolve o ETag como fraco, W/"…", e o navegador o repete assim; a lista
# "a", "b" também casa)
et="$(stat -c '%Y-%s' "$f" "${BASH_SOURCE[0]}" 2>/dev/null)"; et="${et//$'\n'/-}"
et="\"${et:-0}-${lang:-all}-${part:-full}\""
if [[ -n "${HTTP_IF_NONE_MATCH:-}" && "${HTTP_IF_NONE_MATCH}" == *"$et"* ]]; then
  printf 'Status: 304 Not Modified\r\nETag: %s\r\nCache-Control: private, no-cache\r\n\r\n' "$et"
  exit 0
fi
_tp_head(){
  printf 'Status: 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nETag: %s\r\nCache-Control: private, no-cache\r\n' "$et"
  type cli_headers &>/dev/null && cli_headers   # X-Moj-Cli-* só p/ requisição de CLI (lib/cli-version.sh)
  printf '\r\n'
}

if [[ -z "$lang" && -z "$part" ]]; then
  _tp_head
  jq -c '{success:true} + .' "$f"
  exit 0
fi

# as formas novas: o corpo é montado ANTES do cabeçalho (json corrompido = 500, não 200 vazio)
body="$(jq -c --arg lang "$lang" --arg part "$part" '
  (.title // "") as $pt
  | ((.statements // {}) | with_entries(select((.value.html_b64 // "") | length > 0))) as $tr
  | ({pt: $pt} + ($tr | with_entries(.value = ((.value.title // "") | if . == "" then $pt else . end))) ) as $titles
  | (if $lang != "pt" and ($tr | has($lang)) then
       {lang: $lang, title: $titles[$lang], html_b64: $tr[$lang].html_b64}
     else {lang: "pt", title: $pt, html_b64: (.statement_html_b64 // "")} end) as $stmt
  | if $part == "statement" then
      {success: true, id, statement_langs: (.statement_langs // ["pt"]), titles: $titles, statement: $stmt}
    elif $part == "meta" then
      {success: true} + del(.statements, .statement_html_b64) + {titles: $titles}
    else
      {success: true} + del(.statements, .statement_html_b64) + {titles: $titles, statement: $stmt}
    end' "$f" 2>/dev/null)" && [[ -n "$body" ]] || fail 500 "Problem data unreadable" "build_fail"
_tp_head
printf '%s\n' "$body"
