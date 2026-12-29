# cdmoj — plataforma MOJ (server bash + web ESM)

Plataforma do MOJ: **API bash** sob nginx+fcgiwrap (`server/`) + **frontend vanilla ESM
sem build** (`web/`) + documentação (`docs/`). Repo git próprio (`cd-moj/cdmoj`), roda no
host web. Os juízes **não** precisam deste repo. Workspace multi-repo: ver `../CLAUDE.md`.

**Leia primeiro `docs/OVERVIEW.md`** (arquitetura, API, frontend, o que existe) e
`docs/FLOW.md` (o caminho de uma submissão). Rotas: `docs/API.md` + `web/api/openapi.json`.
Deploy: `docs/DEPLOY.md`. Docs em HTML: `bash docs/build-html.sh`.

## Backend (`server/api/v1/`)

- `router.sh` — front-controller único: sanitiza segmentos (sem traversal), mapeia
  `/a/b/c → handlers/a/b/c.sh` e faz `source` do handler. `$_DIR` = raiz `api/v1`.
- **CAMINHOS (28/12/2026): nenhum caminho de máquina no código.** `lib/workroot.sh` deduz `MOJ_WORKROOT` (a raiz do
  workspace, o diretório que contém `cdmoj/`) da posição do próprio arquivo, e o padrão de `CONTESTSDIR`, `RUNDIR`,
  `MOJ_PROBLEMS_DIR` e `MOJTOOLS_DIR` sai dela; o ambiente vence (a imagem define todos). Quem usa `$MOJ_WORKROOT` fora
  dos handlers põe antes a guarda `[[ -n "${MOJ_WORKROOT:-}" ]] || source …/workroot.sh`. Num worktree a raiz é o pai do
  worktree: rode os testes com `MOJTOOLS_DIR=<mojtools do dev>`. Teste: `smoke-workroot.sh`.
- **MOLDE (workers bash persistentes, 2026-08-28)**: rotas quentes podem ser servidas por um
  pool de bash PRÉ-CARREGADOS (`molde.sh` sourceia as libs 1× e atende em loop; cada
  requisição roda num subshell `( . router.sh )` — fork sem exec = 0,33 ms vs ~6 ms de
  exec+source). A ponte com o nginx é o **`moj-molde-shim`** (C+libfcgi,
  `server/molde/moj-molde-shim.c`, compilado num build stage; `--selftest` é asserção de
  capacidade do build): corpo em `$WDIR/body` (EOF garantido p/ `read_body`), resposta em
  `$WDIR/resp.out` (CGI completo, streamado após o `done`), stderr em ARQUIVO, deadline de
  310 s (> fastcgi_read_timeout) com killpg+respawn, reciclagem a cada `MOLDE_MAX_REQS`.
  **Migração POR ROTA**: `server/bin/molde-route.sh add|rm <rota>` escreve/remove um snippet
  em `/etc/nginx/moj-molde-routes/` com **`error_page 502 = @moj_fcgiwrap`** — shim morto =
  fallback AUTOMÁTICO p/ o fcgiwrap (que segue servindo todas as rotas não-migradas); 504
  NÃO faz fallback de propósito (repetir requisição lenta dobraria a carga). Regras que o
  molde impõe ao código: (1) a lista de libs do prelúdio é ÚNICA (`lib/sources.sh` — lib
  nova entra LÁ, nunca numa segunda lista); (2) tmp-names usam **`${BASHPID}`**, nunca `$$`
  (todas as requisições de um worker compartilham `$$`); (3) `( . router.sh )` é o que
  contém `fail`/`trap EXIT`/`exec 9>lock`/`set +o noglob` — handler NUNCA assume processo
  novo por requisição; (4) fds de coproc não sobrevivem a subshell — dup p/ fd fixo (ver
  smoke-molde.sh). Teste: `smoke-molde.sh` (protocolo+isolamento). Na migração de rota, a ferramenta
  `server/bin/molde-diff.sh` (diferencial fcgiwrap×molde contra o servidor vivo: `capture` antes e depois, `compare`). `MOLDE_WORKERS` (default 8) e `MOLDE_DISABLE=1`
  no env do container.
- **PORTEIRO (caminho rápido Python das rotas quentes de LEITURA, 2026-08-28)**:
  `server/porteiro/moj-porteiro.py` (stdlib puro, FastCGI próprio, prefork) serve em ~1-3 ms e
  ZERO forks as rotas cujo corpo o bash JÁ materializou: `score`, `basic`, `navbuttons`,
  `rounds`, `balloons`, `problems` — e as COMPUTADAS de leitura pura `updates` (agregados de
  news/clarifications com visibilidade) e `staff/queue` (listagem da fila: tarefas + escopo via
  `.scope-cache` FRESCO + ordenação; o RECONCILE de balões é escrita ⇒ o porteiro espelha o gate
  `dirty>stamp` e DECLINA quando ele está devido, mantendo os gatilhos do bash intactos; cada worker MEMORIZA a linha
  de cada tarefa e só relê o arquivo cuja assinatura (inode, mtime, ctime, tamanho) mudou — a fila lia as tarefas de
  TODAS as sedes a cada consulta: ~4.500 tarefas, 72 → 11 ms; 15/10/2026, ensaio de 800 times).
  **REGRA-MÃE: é um LEITOR PURO** — nunca regenera, nunca
  escreve, nunca fabrica erro; qualquer coisa fora do caso feliz (cache frio/ausente, sessão
  esquisita, POST, `scope=mine`, coorte fora do padrão) ele DECLINA fechando a conexão sem
  resposta ⇒ nginx 502 ⇒ `@moj_fcgiwrap` ⇒ o bash responde E regenera o cache (que o porteiro
  volta a servir). A preguiça de regeneração do bash continua exercitada por construção.
  Também DECLINA (03/10/2026) IP preso pela trava de sede (`RUNDIR/site-lock/<ip>` com alguma linha VALENDO — `until`
  ≥ agora, a conta do `sl_check`; vencida não conta, 29/10/2026: um arquivo esquecido mandava ao bash todo pedido do
  laboratório; o 403 e a isenção de papel são do bash) e sessão de PAPEL cuja conta só existe na fonte `USERS_FROM` (o `_shared_role_ok` é do bash) — e
  (16/10/2026) sessão de TIME fora do subdomínio do contest dela (`CONTEST_HOST` ≠ contest; o `host_required` é do bash).
  ⚠ As VARIANTES espelhadas nele são REGRAS DE SEGURANÇA (papel da nav, coorte, autor da
  lista, congelado×completo, anônimo×nominal) — mudou a regra no handler/lib bash ⇒ mude no porteiro E rode
  `smoke-porteiro.sh` (25 asserções: variantes + declines + computadas, com cliente FCGI
  embutido) e o
  diferencial (`server/bin/molde-diff.sh`). Rota liga/desliga por `server/bin/molde-route.sh add|rm
  <rota> [porteiro|molde]` (default porteiro). `PORTEIRO_WORKERS` (16) e `PORTEIRO_DISABLE=1`
  no env. `--selftest` roda no build da imagem.
- Handler típico: `require_method POST`; `require_auth`; `body="$(read_body)"`; valida com
  `jq -e .`; lê com `jq -r`; responde com `emit_json 200 OK` + objeto `jq`, ou
  `fail <http> "<msg>" "<code>"`. Querystring: `param <nome>`. Helpers em `lib/common.sh`.
  O `fail` DRENA o corpo que o handler não leu (`_drain_body`, até o `CONTENT_LENGTH`, só no processo principal —
  09/11/2026): recusar antes do `read_body` e sair sem ler o stdin faz o fcgiwrap trocar o 401/403 por um 502 opaco
  (o upload de foto do Chile na LATAM). Teste: `smoke-fail-drain.sh`.
- **Envelope**: `{success:true,…}` / `{success:false,error:{message,code}}`, sempre com o
  status HTTP correto. EPOCH para tempo.
- **`jq` + ARG_MAX** (ver `../CLAUDE.md`): JSON grande (mapas com milhares de chaves, ex.: o
  `id→sub_epoch` do history em `score/treino-response-gen.sh`) **não** vai por `--argjson` — estoura
  `Argument list too long`. Use `--slurpfile <arquivo>` ou encadeie etapas com pipe.
  **REGRA DERIVADA (paga 3× — jplag, teams e a LISTA DE CONTAS): agregado de N arquivos NUNCA
  entra por `--argjson`.** Reincidência em 2026-08-24: `/contest/admin/users` montava a lista
  inteira (um objeto por conta) em `--argjson u` e num contest de **2354 contas** ela passa de
  250 KB ⇒ **500 `build_fail`** e `moj contest users ls` quebrado. Fechados no mesmo commit os
  vizinhos da mesma classe: `admin/backups` (`users`) e `admin/registrations` (`photos`/`tgs`),
  que crescem com o nº de contas/times. Ao escrever handler novo, a pergunta é uma só: **este
  valor cresce com o tamanho do evento?** Se sim, `ok_json_slurp`/`--slurpfile`.
  O teto é de **128 KiB POR ARGUMENTO** e todo agregado cresce com o tamanho do evento —
  ⚠ e vale TAMBÉM para dado de UM usuário: a FONTE de submissão passava por `--arg b` no
  /submit e no judged (fonte >~96 KiB = spool/job de 0 bytes, submissão pendente p/ SEMPRE —
  incidente 2026-08-19, 6 presas). Regra: **código de aluno/mojlog nunca anda por argv de
  jq** — `--rawfile`/`--slurpfile` de ponta a ponta. A 4ª instância estava no
  `/judge/heartbeat` (o lote de jobs agregava por `--argjson`): o `q_claim` já tinha movido
  o job p/ `assigned/`, o beat respondia 200 VAZIO e o job quicava assigned→TTL→fila p/
  sempre — fonte grande era aceita mas nunca julgada. Hoje o lote agrega por arquivo e a
  resposta sai por `ok_json_slurp`. A 5ª (19/11/2026): as regras de países e escolas (`teams-meta.json`) levam o BRASÃO
  da escola em data: URI por regra, e a criação, o GET/POST de `/contest/admin/config` e o export (a seção do módulo)
  as passavam por argv — dois contests nasceram com o arquivo VAZIO (o `>` trunca antes de o jq falhar) e todo GET do
  config virou 500 `build_fail` (Evento › Balões). Duas regras a mais: saída de jq redirecionada para o arquivo de
  verdade ⇒ tmp+`mv` ou conferir o rc (jq que falha não pode deixar o vazio no lugar do bom) — e o tmp AO LADO do
  destino: do `/tmp` (o overlay do container, outro sistema de arquivos que o volume) o `mv` é cópia, não rename, e dois
  escritores juntos colidem ("File exists": o 500 do `admin/regions` em 21/11/2026, `rg_build`); arquivo que PODE estar
  vazio ⇒ `[[ -s ]]` + o padrão (o jq num arquivo vazio sai 0 sem imprimir, e o `|| echo padrão` não pega). Teste:
  `smoke-teams-meta-big.sh`.
  **O EMBRULHO DO JQ (`lib/jq-safe.sh`, 20/11/2026; pedido do Ribas: "tratar melhor o jq como um todo")**: a função
  `jq` (carregada pela `common.sh`, `users.sh`, `sched-lib.sh` e pelos avulsos de `score/`) vence o binário em todo
  shell que a carregou. (1) Argumento de `--arg`/`--argjson` acima de 64 KiB (bytes; `JQ_SAFE_MAX`) vira ARQUIVO sem o
  chamador saber (`--rawfile`; `--slurpfile` + `($__jqsN[0]) as $nome |` na frente do programa, inclusive com `-f`) —
  o ARG_MAX deixa de matar o jq. (2) jq que falha (rc 2/3/5/126/127) vira uma linha em `run/jq-errors/AAAA-MM-DD.log`
  (TSV: epoch, rc, classe, rota, quem chamou, NOMES e tamanhos dos argumentos, o programa — nunca os valores), mesmo
  com o `2>/dev/null` do chamador; fica de fora o esperado (calibrado rodando a suíte inteira com o log ligado: 1.259
  linhas, 1.189 do idioma do `fail`, que deixou de rodar o jq sem `FAIL_EXTRA`): arquivo de entrada ausente (o idioma
  `jq … "$f" 2>/dev/null || padrão`), TESTE (stdout em /dev/null: só o rc importa), morte por sinal (o 141 do `| head`)
  e a chamada marcada `JQ_SAFE_EXPECT=1 jq …` (validação de entrada de USUÁRIO que usa a saída: penalidade, seções do
  spec). O que sobra é sinal de verdade — arquivo de estado corrompido ou bug: na 1ª rodada o log achou DOIS bugs
  calados no checklist (`preflight.sh`, problema paralelo × pool de juízes: `$vs[] | .[$vs[]]` indexava a string, e
  `index(.host)` lia a lista — o argumento de função jq avalia contra o INPUT; com pool definido o aviso "sem juiz com
  as CPUs" saía sempre e o pool por problema nunca valia). A conversão também é anotada (`argv-convertido`: o lugar
  que deveria passar por arquivo). Nunca escreve no stdout/stderr; rc intacto; `JQ_SAFE=0` desliga; o judged apaga
  log com mais de 30 dias; o `ops-day.sh` tem a seção JQ e o `jqerr=` no METRICS; e o mojinho AVISA (condição
  `jq_errors` do `lib/alerts.sh`, um EVENTO — por DM SÓ aos SUPERADMINS do treino com Telegram, `alerts_superadmin_chats`,
  desde 04/12/2026 (antes ia a todo `.admin` e ao grupo): no máx. um aviso por `ALERT_JQ_COOLDOWN`=1 h, com o total e as 3 origens
  mais frequentes; o que chega no meio sai somado no seguinte; `argv-convertido` não avisa; teste
  `smoke-alerts-jq.sh`). No mesmo dia: os escapes de HTML do Telegram (`_alert_html`, `ab_html`) usavam `&` cru na
  substituição — no bash 5.2+ ele vira o texto casado e `<` saía `<lt;`; hoje `\&lt;`. NÃO alcança o jq chamado por
  `xargs`/`find -exec`/`timeout` (executam o binário; hoje só com argumentos pequenos) nem dois casos que o jq não
  vê como erro: arquivo VAZIO (rc 0, saída vazia — use `[[ -s ]]` + `${v:-padrão}`) e o `jq … > arquivo-de-verdade`
  que trunca antes de falhar (tmp+`mv` ou conferir o rc). Código novo continua passando agregado por arquivo
  (`ok_json_slurp`/`--slurpfile`): o embrulho é a rede, não o desenho. Teste: `smoke-jq-safe.sh` (rode com o jq 1.7). E o /submit é FAIL-CLOSED: valida o spool
  antes do OK; o judged nunca descarta submit em silêncio (JSON ruim → Judge Error na linha) e
  o **reconciliador** (`reconcile_stale_pending`, `--reconcile` p/ rodar à mão) resolve
  pendência órfã >15 min (re-enfileira com fonte 1×; sem fonte → Judge Error). Whitelist de
  linguagem tem CHÃO: lista vazia = `PLATFORM_LANGS` (as 17 de mojtools/lang), nunca "qualquer
  extensão". E o juiz tem de RODÁ-LA (20/11/2026, `lang_runnable`): linguagem da lista fora da plataforma só passa se o
  PACOTE a traz (`script_langs` do json servível, mojtools gen-problem-json) — senão 400 `lang_unavailable` (a lista
  lfa_regex só tinha `grepe` e quatro problemas não o traziam); teste a mais depois do `lang_allowed`, nunca dentro do
  `effective_problem_langs` (lá `[]` = todas); índice sem o campo = aceita. Teste: `smoke-submit-pipeline.sh`. O
  `not_judgeable:langs` do `/problems/status` usa o MESMO dado (08/12/2026: os só-`mepa` com `scripts/mepa` saíam não
  julgáveis), mas índice sem o campo = a regra só pelos juízes (lá o aviso é o lado barato); `smoke-problem-judgeable.sh`. O
  `/problems/test-run` (autoria) aceita também o que o PACOTE roda, lido do próprio pacote (`pkg_script_langs_json`, cópia
  da regra do gen-problem-json; 08/12/2026: recusava o `.sas` dos compiladores#*-sas); `smoke-testrun.sh` confere a paridade. —
  pares do jplag, times, clarifications, fila de impressão, fila de revisão, backups. Use o
  helper **`ok_json_slurp <filtro> <nome> <json> [args…]`** (`lib/common.sh`; no filtro o
  valor vira `$<nome>[0]`). Sintoma do estouro, antes da blindagem: **200 com corpo vazio** e
  "Resposta inválida do servidor" na tela, sem NADA no log — hoje o `ok_json` monta o corpo
  antes do cabeçalho e uma falha do jq vira `500 build_fail` com o stderr no error.log.
  Teste que fecha a porta: caso *oversized* (>128 KiB) no smoke — ver `smoke-contest-jplag.sh`.
  ⚠ **E conteúdo grande nunca atravessa `while read`**: o `read` do bash lê PIPE byte a byte (um `read(2)` por
  caractere). O `/judge/calib-report` lia cada report (base64) assim: 61 MB levavam 30 s segurando o lock do problema
  — os outros juízes da mesma calibração tomavam 409 `busy` — e passavam do teto do curl do agente. Hoje um jq tira
  nome+conteúdo em TSV e o `gawk` grava cada um num arquivo (1,8 s); o bash só lê os nomes (26/10/2026, quando o
  agente passou a mandar todos os reports, até 10 MB cada). Teste: `smoke-calib-sols.sh` (MUITOS reports).
- **Sessão única por time + índice de sessões (`lib/session-index.sh`, 2026-09-02)**: a sessão
  grava `MKEY` (chave de máquina: `m:<machine_id>/<boot_id>` do UA do mlinux — o boot_id é
  OBRIGATÓRIO porque o machine_id vem CLONADO em sedes inteiras —, senão `ip:<ip>`) e é indexada
  em `run/sessions/.idx/<c>/<login>` (um token por linha; dotdir invisível ao glob dos varredores,
  entrada órfã podada na leitura). Com o gate de UA valendo p/ o login e `single_session` (ua-gate.json,
  default true), o `/auth/login` REVOGA as sessões do mesmo time em OUTRA chave (sob flock por
  (contest,login) com fd dinâmico; recarga na mesma máquina não derruba; papel nunca) e responde
  `revoked:<n>`. O índice só vale SEMEADO (`.seeded`): quem semeia é a varredura completa
  (`sessions.sh`, `anomalies.sh`, o 1º login gateado, `bin/session-index-seed.sh`), só por apêndice.
  `remove_contest_sessions` continua sendo a varredura autoritativa (`_v` ecoa token/login/mkey p/
  o evento). Trilhas: `var/session-events.log` (revoke/logout/mismatch-logout) e
  `var/submit-origin.log` (IP/UA da requisição × da sessão, por submissão) — **log novo por
  contest ENTRA na lista de cópia do arquivamento de rodada** (`contest-rounds.sh`). Motor de
  anomalias: `lib/anomalies.sh` (um jq; `mkey` em jq = a MESMA regra do bash — mexeu numa, mexa na
  outra; o jq vive em VARIÁVEL, fora do `jq-portability.sh`: rode `smoke-contest-anomalies.sh` com
  o jq 1.7). O ÚLTIMO login ANTES do início conta como máquina da prova (`pre`; 07/10/2026 — quem logou às 13:29
  numa prova das 13:30 ficava sem máquina) e o mapa do Gate & trava (`rd_machines`) conta desde a abertura do login,
  sem invadir a rodada anterior. Painel: **Máquinas › Anomalias** (`anomalies-tab.js`, módulo `maquinas`). Quem identifica a
  MÁQUINA é o UA do mlinux (`machines_identified`), não o gate (03/10/2026, TCP 2026: sem gate o painel ficava
  vazio com times em 2–3 máquinas): as anomalias de máquina valem sempre; só o `ua_mismatch` precisa do gate
  (`enforce` ou `observe`). Caso EXPLICADO (`var/anomalies-explained.json`, POST `explain`; id `kind|login|machine`,
  entrada do cache da rota) sai das contagens e fica na lista; sessões ativas + sair em massa + log de acessos ficam em **Pessoas › Sessões**
  (`sessions-tab.js`, todo contest); o comum aos dois em `sessions-common.js`.
- **IP do cliente = `REMOTE_ADDR`** (`client_ip`, `lib/auth.sh`; 03/10/2026): nunca `X-Forwarded-For`/`X-Real-IP` — não há
  proxy na frente do nginx de produção, então eles vêm do cliente (a trava de sede se furava com um cabeçalho forjado).
  Proxy um dia ⇒ `set_real_ip_from` no nginx, não no bash. Teste no `smoke-site-lock.sh`.
- **Trava de sede por IP (`lib/site-lock.sh`, 2026-09-02)**: o isolamento por subdomínio só vale
  p/ quem entra pelo subdomínio — `curl --resolve` da máquina de prova chega ao site base pelo
  mesmo IP. Com `SITE_LOCK=1` no conf, login de competidor reivindica o IP de origem
  (`run/site-lock/<ip>`, TSV uma linha por contest, flock por IP) até `CONTEST_END+grace` (com rodadas, o fim da
  ÚLTIMA rodada não arquivada — a reivindicação do aquecimento cobre a oficial); o
  `router.sh` responde 403 `site_locked` a outro alvo (papel isento; `auth/logout` passa) — custo
  `[[ -f ]]` p/ IP não preso. **Toda reivindicação nova e todo bloqueio vão ao audit** (com teto de
  1 linha/5 min por ip+alvo) e aos painéis Máquinas › Gate & trava (reivindicações/soltar/prender)
  e Máquinas › Anomalias (bloqueios). Rota `/contest/admin/site-lock`. O lock por IP fica no shell de quem grava
  (`_sl_lock` põe o fd em `SL_FD`; NUNCA `$(_sl_lock …)` — o lock morreria com o subshell) e a linha VENCIDA sai pela
  varredura `sl_sweep` depois de `SITE_LOCK_KEEP_EXPIRED_S` (7 dias — até lá o painel Gate & trava a mostra como vencida,
  com os contadores do IP), que o judged roda no shard 0 a cada `SITE_LOCK_SWEEP_EVERY_S` (600 s; `judged.sh
  --site-lock-sweep` roda uma vez). Teste: `smoke-site-lock.sh` (o lock espera de verdade; a varredura).
- **TIME SÓ PELO SUBDOMÍNIO DO PRÓPRIO CONTEST (`lib/team-host.sh`, 16/10/2026, sempre ligado)**: numa máquina travada
  (o firewall do Maratona Linux filtra por NOME) o time chegava pelo IP cru ou pelo site principal (`?c=OUTRO`) e logava
  em outro contest. Conta de TIME (login sem sufixo de papel) de contest ≠ treino só LOGA e só USA o contest com
  `CONTEST_HOST` = o id dele (o nginx o tira do subdomínio; vazio no site principal e no IP): `th_login_check` no
  `auth/login.sh` (depois da senha e do alias — o audit só registra credencial verdadeira) e `th_guard` no
  `router.sh` em TODA rota (menos `auth/login`/`auth/logout`; depois do isolamento e da trava de sede, que mantêm a
  prioridade) → **403 `host_required`** com `error.url` (`contest_public_url`, do `MOJ_PUBLIC_BASE`). Zero processo no
  caminho feliz: `_bearer_token_to` (nameref — o `$(_bearer_token)` era um fork por requisição) e `_sess_peek`
  (`source` numa função com os campos LOCAIS: campo novo de sessão entra lá também). Isentos: papel, treino e id que
  não vira rótulo (`th_subdomainable` = `^[a-z0-9][a-z0-9_-]{0,62}$`, a MESMA regex do `SUBDOMAINABLE` do
  `web/shared/contest-host.js` — a criação passou a recusar `.` no id e, desde 11/12/2026, aceita 2 a 60 caracteres: DNS ≤ 63 e o evento do Animeitor `moj-<id>` ≤ 64; a cópia `CONTEST_ID` do mesmo arquivo é o que o assistente confere no passo 1). `TEAM_HOST_LOCK` (common.conf: 1 | observe |
  0; o `test/fixture.sh` exporta 0 — teste novo de rota de time liga com `CONTEST_HOST`) + override sem restart
  `run/team-host-lock` (0 | observe; só afrouxa). Audit `team-host-block`/`-observe` (teto 5 min por login+via) →
  Anomalias `kind:"team_host"`. Espelho no porteiro (declina). Front: a página de contest aberta no site principal
  pula p/ o subdomínio (`subdomainRedirect` no `contest-guard.js`); o `auth.js` limpa o token no `host_required` e o
  login mostra o endereço; links de contest pelo `contestOrigin`. `moj-comp` fala com o subdomínio sozinho
  (`moj_use_contest`, moj-cli `lib/core.sh`). nginx: `install-nginx.sh --close-unknown` (o `zz-moj-unknown-host.conf`,
  421 p/ Host desconhecido — o IP cru) e o `log_format moj` com `host=/sni=/a=` p/ medir antes. ⚠ Não é fronteira
  dura (`Host` forjado passa): a máquina se prende com a trava de sede. **Página de contest NUNCA chama rota fora do
  contest** (17/10/2026, achado na prova do IFB: no subdomínio cada uma é 403 `contest_isolated`): o chip do cabeçalho
  usa a `photo_url` do `/auth/status` (no contest, a foto do TIME por `/contest/team-photo`; o `avatarEl` só cai no
  perfil do treino sem `src`), e o `contest-guard.js`, depois de redirecionar, PARA a página (`await` que nunca
  termina: segura todo módulo que importa o `api.js` — a home no subdomínio chamava `index/*` antes de ir embora).
  Guarda no `smoke-team-host.js.sh` (grep em `web/contest/`). Testes: `smoke-team-host.sh`,
  `smoke-team-host.js.sh`, casos no `smoke-porteiro.sh`, moj-cli `test/comp-host.sh`.
- **Auth**: `Authorization: Bearer <token>` → sessão em `run/sessions/` (700), gravada com
  `printf %q` (é *sourced*). **A sessão vale enquanto a CONTA existir** (`_session_account_alive`
  no `load_session`): sessão do MOJ não expira por tempo, então a conferência do `account.json` é
  o que mata token de conta renomeada/removida (401 `auth_required`). ⚠ O teste tem de ficar no
  `load_session`, que resolve `USERS_FROM` — participante compartilhado tem dir local SEM
  `account.json` de propósito, e um `user_exists` cru no `submit.sh` barraria submissão legítima.
  Espelho disso: **conta renomeada arrasta TODAS as sessões** (`rename_contest_sessions`), não só
  o token da requisição — foi o furo que fez uma sessão velha submeter com o login antigo e
  RECRIAR o diretório do fantasma (`server/bin/user-merge.sh` conserta o resíduo).
  **CONTEST COMPARTILHADO × PAPÉIS (28/09/2026)**: com `USERS_FROM` a senha pode ser conferida no
  treino e o papel vem só do sufixo — qualquer `.admin/.judge/.staff` do treino entrava com o papel em
  todo contest compartilhado (produção: 9 `.admin` × 14 contests; o admin de um professor administrava
  a prova de outro). Agora `verify_password`: senha LOCAL não-vazia é AUTORITATIVA (sem fallback — é o
  que faz o tombstone `!…` de bloqueio funcionar); pela fonte, papel só com **`_shared_role_ok`** = o
  `SHARED_ADMIN` do conf (gravado pelo `cc_create` quando reusa o admin, que só pode ser o
  `<criador>.admin` — o de outro = 422 `admin_login_foreign`) ou, em contest antigo, `<owner>.admin`, ou
  um SUPERADMIN. `_session_account_alive` aplica o mesmo à sessão aberta (vira 401). Juiz/staff/
  co-organizador de contest compartilhado = conta LOCAL. `USERS_FROM`/`SHARED_ADMIN` lidos por
  `conf_value` (caminho quente). O `SHARED_ADMIN` segue o rename (`owner_rename_fast`); auditoria antes
  do deploy: `server/bin/shared-admin-audit.sh [--apply]`. Teste: `smoke-shared-roles.sh`.
  **SENHAS (28/12/2026, `lib/pwhash.sh`; operação em `docs/ADMIN.md` §13)**. No TREINO, com `PASSWORD_HASH=y` no conf, o
  `.password` guarda `$scrypt$…` (sal + o segredo `run/secrets/password.pepper`; `bin/pw-hash.py`, senha SEMPRE pelo stdin); nos
  contests continua texto (etiquetas), até o que se pareça com um hash. Leitura que só testa vazio ou `!…` não muda.
  **Quem compara senha é só o `pw_match <dona> …`** (nunca `==` no `.password`); **rota que recebe senha usa `check_password[_or_fail]`**
  (lib/auth.sh: o `verify_password` + o limite de tentativas). **Quem grava passa pelo `account_merge`/`user_create`**, que selam o
  arquivo antes do mv (`account_seal`); escritor próprio de account.json chama a `account_seal` (users-bulk; inventário no
  `smoke-senhas-portas.sh`). **O que uma pessoa digita nunca vale como hash pronto**: `pw_policy_or_fail` (ou `pw_reserved`) em toda rota
  que recebe senha, também nas de contest; lote com hash já calculado diz `PW_SEALED="$h"`. Sem o segredo: conferir = 503, gravar = falha (nunca cai para texto). Nenhuma rota devolve ou exibe
  a senha guardada de conta do treino: só a recém-gerada. Senha escolhida no treino: `pw_policy_or_fail` (8; papel 12).
  **Limite** (treino e contests): `lg_enter`/`lg_ok`, `run/login-guard/<dona da senha>/<login>/<ip>`, 10 por navegador e 40 por IP (IPv6: /64) em
  10 min, contada ANTES de conferir, sob flock; senha nova zera; `run/login-guard/off` desliga. De propósito não há teto por IP
  somando logins (fecharia o laboratório inteiro). **Troca obrigatória** do `.admin` do treino: arquivo
  `users/<login>/.must-change-password`, cortado no router pelo `pc_guard`. Conversão: `bin/treino-senhas.sh`. Testes:
  `smoke-senhas.sh`, `smoke-senhas-portas.sh`, `smoke-senhas-regra.sh`, `smoke-login-limite.sh`.
  **CONVERSOR PRESO (28/12/2026, `lib/confine.sh` → mojtools/`confine.py`; operação em `docs/ADMIN.md` §14)**. Programa que abre arquivo de
  usuário (ImageMagick, LibreOffice, ghostscript, paps, qpdf, poppler, pandoc, `file`, tar, unzip, java do jplag) NUNCA é chamado direto: é
  `confine --rw "$pasta" --ro "$arquivo" -- programa …`, e ele só alcança isso (nem outro contest, nem `run/`, nem rede, nem o ambiente da
  requisição). Atalhos: `img_make <entrada> <formato> <saída> <opções>` (confere o formato que saiu), `file_mime`, `mime_is`. A impressão do arquivo do
  time é um script inteiro do lado de dentro (`lib/print-convert.sh`: uma largada só). LibreOffice leva `--office` (o soquete dele tem lugar fixo no
  `/tmp`; sem a opção não converte nada). Extrair pacote leva `--sym`; contest importado, não.
  `MOJ_CONFINE=must`: kernel sem Landlock = o comando FALHA. Fica fora a folha que nós compomos (`_pr_magick`). Teste: `smoke-confine.sh`
  (inventário, sondas com programa falso e o LibreOffice de verdade; rode também na imagem).
  **Agir num participante compartilhado** (dir local sem `account.json`): `shared_overlay_ensure <c> <l>
  [new]` (`lib/users.sh`) cria o overlay local SEM senha — só `fullname` vem da fonte, history intocado;
  sem `new` exige o dir (quem nunca entrou não ganha linha no placar). Com ele, `user-disable` grava `!…`
  (`{undo}` apaga a senha e ele volta pelo treino), `user-disqualify` marca, e `user-remove` deixa um
  TOMBSTONE (`!…` + desclassificado) — senão a pessoa voltava na hora pela conta do treino.
  `admin/users` lista também quem só tem dir (`shared`, `dir_only`); `users-set-password` recusa (409
  `shared_users`). ⚠ **Criar conta nunca zera um `history` que já existe** (`user_create`, `users-bulk`,
  `_cc_stage_user`: `[[ -f history ]] || : > history`) — era como "converter na mão" apagava o histórico.
  **DESFAZER o compartilhamento** = `POST /contest/admin/users-convert` (`lib/users-convert.sh`, invariantes
  I1–I5 no cabeçalho): prévia (`dry_run`, nada gravado, `plan_id`) → execução com o `plan_id` + confirmação
  (id do contest digitado se a prova já começou). População SÓ do contest (dirs, roster, **sessões vivas**,
  `access.log`) — nunca varrer o treino; senha NOVA (da fonte só `fullname`); TIME vira UMA conta (a `!<uuid>`
  do `time-<slug>` vira senha real; membro com history = conta local desabilitada); roster arquivado em
  `var/`; ponto de commit = tirar `USERS_FROM` (retomável: conta com `converted_at` não ganha outra senha).
  Nada de processo por conta (2000 contas ≈ 4 s no smoke). Teste: `smoke-users-convert.sh`.
  Clientes: cartão **🔗 Contas compartilhadas** em Pessoas › Contas (`web/contest/admin/users-convert.js`,
  teste `smoke-users-convert-card.js.sh`), `moj-contest users convert [--apply]`; o wizard só cria
  compartilhado com o ☐ "Entendi" (5 consequências, `steps/usuarios.js`); Central = item `shared_users`;
  Inscrições avisam o roster arquivado (`converted` no GET).
  Rename no treino leva o dir de TODO contest compartilhado (`shared_rename_login`, + as sessões dele;
  submissão pendente lá = 409). `duplicate` não herda `users_from`. Teste: `smoke-shared-accounts.sh`.
  **LEVAR AS CONTAS de outro contest (`users_copy_from` no spec, 28/11/2026; pedido do Daniel Saad: a mesma turma em todo
  contest, "e o mesmo admin também")**: times e contas de papel do contest de origem, cada uma com a SENHA que já tem,
  `.team` e o escopo das de papel (`staff-filters.json`; sem ele o `.cstaff` de uma sede passaria a ver todas) — nada da
  prova. O `<admin>` do contest novo, se existir lá, vem com a senha de lá. Ponto ÚNICO no `cc_create` (create, duplicate
  e import passam por ele): `cc_users_copy_check` (só o DONO da origem ou um SUPERADMIN — duplicar não é levar as contas:
  um `.admin` do treino duplica contest alheio e o admin do novo veria as senhas nas etiquetas; 403/404) e
  `cc_users_copy_stage` (um jq classifica e monta TODAS — o admin vindo de lá inclusive; a senha anda por arquivo/stdout, nunca argv, resposta, audit ou
  spec; fora: desabilitada, desclassificada, sem senha, ilegível, login inválido, e quem `users[]` já lista). O template
  continua SEM contas (é opção da criação: passo 3 do assistente, caixa da cópia fiel, `moj-contest create
  --users-copy-from`/`duplicate --copy-users`). Teste: `smoke-contest-users-copy.sh`.
  **Derrubar as sessões de um login = `remove_contest_sessions[_v] <c> <login…>`** (`lib/auth.sh`): um `grep`
  acha os arquivos com a linha `LOGIN=<login>` e só eles são confirmados por `source`. NUNCA um
  `$( source "$f" )` por arquivo de sessão: a sessão não expira e o diretório só cresce (21.254 em
  19/09/2026) — o "nova senha" das contas geridas levava 38 s e o admin desistia antes de ver a senha
  (relato do Ribas, conta `zan`). A LISTAGEM (`treino/admin/sessions`, 1ª aba do painel) e o deslogar por IP
  seguem o mesmo molde: grep + `source` no mesmo processo + UM jq (a aba levava 69 s). Teste: `smoke-session-remove.sh`.
  Papéis por sufixo no login, num **REGISTRO ÚNICO: `server/etc/roles.tsv`** (09/11/2026, decisão do Ribas: "checks de
  permissão simples de manter e eficazes"). Colunas: sufixo · nome na nav · classe (`org`|`sala`) · escopo (`sim` = chave
  do staff-filters) · capacidades (`role_can`: julgar, chefe, placar_full, placar_recorte, rodadas_privadas, fila,
  fila_leitura, etiquetas, cerimonia, foto, musica, telao, maquinas, monitorar, como_time; `*` = admin). Leitores:
  `lib/roles.sh` (bash, ZERO fork: `role_of`, `role_suffix_to`, `is_reserved_role_login`, `role_class`, `role_scoped`,
  `role_can`, `role_is`, `role_glob_scoped`, `ROLE_RE` = `[.](admin|…)$` p/ grep/awk/jq — `[.]` e não `\.`: o
  `awk -v` faria do `\.` um curinga —, `ROLE_JQ`/`ROLE_JQ_ORG`/`ROLE_JQ_SALA` = `endswith(...)` p/ jq em caminho quente);
  o porteiro (lê o TSV relativo ao próprio arquivo); `web/shared/roles.js` (GERADO: `bash server/bin/roles-gen.sh`) e o
  `ingest-drain.py`. Os `is_*` do auth.sh viraram embrulhos (os ~100 chamadores não mudaram). ⚠ **Lista de sufixos
  escrita à mão é bug**: `smoke-roles-registry.sh` faz o inventário (3+ sufixos numa linha de código fora do registro =
  FAIL) — foram 76 cópias com 7 divergências. Papel novo = 1 linha no TSV + o que ele pode nas rotas + nav. "Fora da
  prova" (`contest-gate.sh _role_off_contest`) = papel sem `julgar` nem `como_time`: sem enunciado, sem submeter (também
  offline), sem pedir impressão. **Os papéis com escopo de 09/11 falham FECHADO** (sem escopo, ninguém): `.foto`/`.musica`
  (telão: foto OU música do escopo), `.sistemas` (nutella + `site-lock` recortado, POST só `release` de IP da sede — IP da sede = preso agora e com a reivindicação auditada MAIS RECENTE de um login do escopo),
  `.diretor` (`score.sh` → `pr_filter_board_subset`: SEM freeze, só o escopo, ★ recalculada no recorte e retida quando o
  placar inteiro a retém OU quando um time do escopo tem run não julgada enviada até o melhor AC do recorte — a
  pendência vem do `metrics.json` das contas do escopo; o porteiro declina). Teste: `smoke-roles-new.sh`.
  **`.cjudge`** = juiz-chefe: `is_judge` vale p/ ele (herda juiz) + `is_chief`/`is_admin_or_chief`
  p/ os extras escopados (editar notícias/respostas já dadas, Situação, Todas Submissões, resolver
  conflitos, config de auto-veredicto) — **não** é admin pleno. **`.cstaff`** = chefe de staff de
  uma sede (`is_cstaff`, **não** herda `is_staff`): VÊ mas não AGE — etiquetas de credenciais com
  senha (o `.staff` perdeu), fila do staff em leitura (ações/PDF 403), placar congelado como
  usuário comum (admin libera o full via `SCORE_FULL_USERS`) e a **cerimônia de revelação POR
  SEDE** (`/contest/score` `&scope=mine`, full só com `site_reveal_open` = `contest_over_for_all` E, com o
  telão do Animeitor em uso, a liberação do `.animeitor` — `lib/contest-gate.sh`); escopo pelo mesmo
  `staff-filters.json`. Ao mexer em papel, lembre das **quatro** listas de sufixo canônicas —
  `lib/auth.sh`, `score/score-common.sh`, `score/stats-gen.sh`, `handlers/auth/login.sh` (+ guard
  `treino/profile/username.sh`) — **e das réplicas** em `handlers/contest/teams.sh`,
  `handlers/contest/admin/teams.sh`, `lib/telegram.sh`, `daemons/judged.sh` (`should_hold`),
  `lib/print.sh` (`pr_reconcile_balloons`) e `handlers/contest/badges.sh` (regex jq) —
  **e ainda** `lib/cohorts.sh` (`ch_view_for_login`), `lib/ua-gate.sh`, `admin/cohorts.sh`,
  `admin/preflight.sh`, `score/report-gen.sh`, `score/relatorio-gen.sh` e as regex `PRIV` do
  `web/contest/admin/*-tab.js`. (Sufixo esquecido numa réplica = conta de papel virando "time"
  no placar/balão/etiqueta — o `smoke-animeitor.sh` cobre placar+teams+badges de uma vez.)
  **`.animeitor`** = a mesa do TELÃO (`is_animeitor`, não herda nada): NÃO submete e não vê
  enunciado; vê o placar **SEMPRE DESCONGELADO** (é quem conduz a revelação), as estatísticas e a
  página `/contest/animeitor/` — fotos (em **webp**, `lib/team-photo.sh`) e **músicas** dos times
  (mp3 como veio, `lib/team-music.sh`: **não há `ffmpeg` na imagem**, então a defesa é validar o
  MIME — `file --mime-type` = `audio/mpeg` — e o corpo vai por `read_body_file`, 15 MB) e as
  CHAVES do **webcast**, o pacote de placar que alimenta o sistema Animeitor pela rota **sem
  sessão** `/contest/webcast?key=…` (formato do BOCA, separador `0x1C`). Ver `docs/WEBCAST.md`.
  O **lote** aceita fotos, MP3 e **pacotes `.zip`** (09/11/2026, pedido do Emílio): o zip é aberto NO NAVEGADOR
  (`web/shared/zip-read.js`: deflate pelo `DecompressionStream`, sem cifrado/ZIP64, tetos de 5000 arquivos e 20 MB
  por arquivo, tamanho declarado conferido depois de descompactar) e cada arquivo segue pela rota de sempre, um POST
  por arquivo — o servidor NUNCA descompacta (zip bomb, `../`). Antes de subir, uma conferência (dry-run) por
  arquivo: time achado pelo nome, novo × troca, sem time / formato / repetido. Teste: `smoke-zip-read.sh`.
  O **admin entra na mesma página com os mesmos poderes** (as rotas gatam `is_animeitor ||
  is_admin`), mas **sem botão na nav**: página avulsa se LINKA do painel (doutrina do
  `admin.js`) — cartão na *Central › Gerar* e link no painel *Pessoas › Times*, que em contest
  com `USERS_FROM` é o único caminho para foto/música (o `admin/team-assets` recusa; o telão não).
  A **SEDE entra RECORTADA** (botão próprio na nav de cada papel): galeria, upload e pacote passam
  pelo `staff-filters.json` via `staff_can_see`/`staff_visible_logins` (`lib/print.sh`). O
  **`.cstaff`** ESCREVE no escopo dele — é o **primeiro caminho de escrita escopada** do papel,
  então cada POST re-autoriza o login **resolvido** (o corpo manda nome de arquivo); o **`.staff`**
  é **só leitura** (galeria + GET do padrão; foto/música/zip → 403, e a página o põe em `NOWRITE`).
  Nenhum dos dois troca o PADRÃO do contest nem vê as chaves do webcast. ⚠ Escopo ausente = vê tudo (convenção da casa), mas escopo que **existe e não
  casa ninguém = vê NADA**: quem manda é o `rc` do `staff_visible_logins`, não o tamanho da saída.
  ⚠ **Listagem de MUITOS usuários é UMA varredura** (`find -printf` + `find|xargs jq`, login pelo
  `input_filename` — molde do `sc_cells`), nunca um `jq`/`stat` por conta: a galeria de fotos
  levava 5,3 s com 1000 times e passou a 0,10 s. A galeria pede **miniatura**
  (`team-photo?thumb=1`, 320 px) e usa `&v=<mtime>` como cache-buster — `Date.now()` na URL
  rebaixa a imagem a cada render **e, desde 2026-08-24, também desliga o memo do
  `shared/media-auth.js`** (em contest secreto a URL crua é a chave do blob).
  **Time sem foto (ou sem música) NÃO dá 404**: a API responde o
  **padrão** do contest (`X-MOJ-Photo: placeholder` / `X-MOJ-Music: placeholder`), escolhido pelo
  `.animeitor` e com default embarcado em `server/etc/team-placeholder.{webp,mp3}` (mesmo idioma
  do `info-sheet` — arquivo do contest sobrescreve, apagar volta ao de fábrica). `has_photo`/
  `has_music` continuam sendo a verdade sobre quem mandou o seu. No pacote `.zip` a FOTO padrão é
  copiada por time (20 KB) e a MÚSICA padrão vai só uma vez na raiz (megabytes × 1000 times não).
  **Login NOVO (criar ou trocar) = `valid_login`** (`lib/common.sh`, 15/10/2026): o `valid_id` (sem `..`) + não começa com
  `.` nem `-`. Com ponto inicial a conta some de todo glob `*` do store (e `.....` nunca mais logava — o login usa o
  `valid_id`); com hífen inicial vira opção nos comandos dos scripts. Vale em `profile/username`, `signup/start`,
  `adduser`, `user-add`, `users-bulk`, `managed-create` e na criação de contest, e o `user_create`/`user_rename` recusam
  (rc 3) como rede de segurança. Buscar/agir em conta EXISTENTE segue no `valid_id` (há logins antigos com `#`/`@`).
  Auto-cadastro **nunca** cria papel por sufixo: use `is_reserved_role_login` (`lib/auth.sh`) —
  já aplicado no signup; o `/admin/adduser` (admin autenticado) **continua** podendo criar
  `.judge`/`.staff`/`.cstaff` de um contest (legítimo).
- **Store por-usuário (`lib/users.sh`)**: cada conta vive em `contests/<c>/users/<login>/`
  (`account.json` autoritativo — inclui perfil `university`/`favorite_editor`/`public`/
  `uname_changes` e time `.team{name,univ_short,univ_full,flag}`; `history` próprio de 6 campos
  `tempo:probid:lang:verdict:sub_epoch:subid`, login implícito; `metrics.json`;
  `submissions/<subid>.<ext>`, `mojlog/<subid>.html.gz` (gzip em repouso desde 2026-09-16; `.html` = legado,
  os dois aceitos por `resolve_submission`), `results/<subid>.json`, `photo.png` — **sem
  login no nome**). **NÃO existe `passwd`**: auth (`verify_password`), placar (`sc_users`),
  perfis e listagens leem os `account.json` direto (agregações SEMPRE por `find|xargs jq` —
  ARG_MAX); `USERS_FROM=<src>` cai p/ o `users/` do contest-fonte (participante compartilhado tem
  dir local sem `account.json`). **Rename de conta = `mv` do diretório** (`user_rename` +
  telegram index). Leitores agregados usam `emit_user_history`/`emit_history_stream` (formato
  global de 7 campos). **O placar NÃO varre history**: `metrics_recompute` grava em
  `metrics.json` tudo que os geradores precisam por problema (`counted` até o 1º AC — quais
  verdicts contam obedece o `PENALTY_VERDICTS` do conf e o peso é o `PENALTY_MINUTES` do
  gerador icpc, defaults = comportamento clássico, ver `docs/SCOREBOARD.md`;
  `first_ac_epoch`; `pending`; `best_score` NNp; `heur`; visão **`frozen`** pré-`FREEZE_TIME`) e
  `score/build.sh` + `sc_cells` (score-common.sh) leem `users/*/metrics.json` numa passada —
  placar em **`var/placar{,-full,-custom}.txt`** (não mais `controle/`). Staleness dos caches
  preguiçosos (`contest/score`/`statistics`/`response-stats`/balões/home) = **`var/.score-dirty`**
  (tocado por `user_history_append/replace` **e por toda mutação user-visível de conta**:
  `user_rename`, perfil e foto — senão a home/placar serviam handle/nome velhos p/ sempre) + `conf`; `var/.metrics-stamp` dispara recompute em
  massa no `build.sh` quando muda o que os metrics usam do `conf` — SÓ `FREEZE_TIME` e `PENALTY_VERDICTS`: o carimbo
  guarda a assinatura dos dois (`metrics_conf_sig`) e outra edição do conf só o anda (15/10/2026; antes qualquer opção
  editada refazia o contest inteiro). Para forçar: `rm var/.metrics-stamp` (é o que settings/rodadas/kick fazem).
  **O recompute em massa é UM jq p/ o contest todo** (`metrics_recompute_all`, lib/users.sh): o mesmo programa
  (`METRICS_JQ`, `def metrics_of`) serve a porta por conta do daemon (`metrics_recompute`) e a em lote, em fatias de
  500 contas (gawk marca o login → jq → python grava atômico). Antes era um jq POR CONTA — 821 contas = 6,5 s, 95% do
  placar a frio, e foi o que estacionou o pool no início do ensaio de 800 times; hoje 0,24 s (2.463 contas/68 mil
  envios: 24 s → 2,0 s). Regras do lote: erro do jq numa conta não derruba o lote (`try`, a conta fica com o metrics
  antigo e o stderr conta); conta que o daemon regravou depois do início do lote (−50 ms, relógio grosso do kernel)
  é pulada; a classificação de cada linha é função SÓ do veredicto, então sai uma vez por veredicto distinto.
  As duas portas têm de gravar o MESMO JSON: `smoke-metrics-batch.sh` compara conta a conta (rode com o jq 1.7). **Migração** de contest
  legado (arquivado em `contests-legado/`): `server/bin/store-migrate.sh <c>` (dry-run por padrão).
  **Do MOJ ANTIGO** (`contests-backup/`) é OUTRO caminho: `treino-map-gen.sh` (mapa auditável
  `<repo>#<slug>`→`<org>#<prob>`; `?` = não auditado e o migrador RECUSA) + `treino-migrate.sh
  {stage|verify|install|audit}`, que **funde** em contest vivo (o store-migrate aborta se o destino
  existe e faz `mv -T`). Regras que valem p/ os outros 1478: **`tempo` := `sub_epoch`** (o campo 1
  do history legado é lixo em 617 linhas); rota de submissão pela chave `sub_epoch:subid` contra o
  **history** (o nome do arquivo mente: 145 têm probid numérico); sem extensão ⇒ grave `<subid>.txt`
  (`resolve_submission` globa `<sid>.*`); e **título igual NÃO prova mesmo problema** — confira o
  enunciado (a agulha tem de sair da ESTÓRIA: "Entrada/Saída" é clichê e casa problema alheio).
  Handlers de usuário do admin (`user-add`/`user-disable`/`user-remove`/`users-set-password`)
  escrevem no account.json; remover = `mv` p/ `.removed-users/`. **Desclassificar quem não logou em LOTE**
  (`/contest/admin/absent-disqualify`, `lib/absent-dq.sh`, cartão 🚫 de Pessoas › Contas, 12/11/2026): sem login na janela
  (1 h antes da abertura do login até o fim, ou agora) E sem submissão; fica quem está num estágio publicado da
  classificação. Prévia com `plan_id` → aplicar → lote em `var/absent-dq.json` com DESFAZER; a marca é a do
  `user-disqualify` + `.dq_batch` (o `user-disqualify` individual a apaga: a decisão individual vence o lote). Levantamento
  numa varredura (2.000 contas: 0,17 s). CLI `moj-contest users absent [--apply] [--undo LOTE]`. Teste: `smoke-absent-dq.sh`
  (CLI: moj-cli `test/users-absent.sh`). **`.team` agora tem WRITERS
  na API** (antes só o store-migrate): `users-bulk`/`user-add`/`contest-create users[]` aceitam
  `univ_short/univ_full/country/region` (helper `team_fields_json` + `account_team_merge` em
  lib/users.sh — saneiam `:`/tab/newline) e `/contest/admin/teams` (painel **Pessoas › Times**) faz set
  por-usuário de `fullname` + esses campos (`""` apaga os de `.team`) + **materialize**
  (regex→campos vazios). **O NOME é campo ÚNICO: `fullname` = nome do time** (usuário de
  contest É o time); `.team.name` existe só como LEGADO da migração — os leitores fazem
  `.team.name // .fullname` e a API nunca o escreve.
  **`:` NO NOME (04/10/2026, TCP 2026):** o placar e o relatório são TXT separados por `:`, então TODO caminho que
  grava NOME de exibição (user-add, users-bulk, admin/teams, contest-create, inscrição team-create/rename; escola
  idem) passa por `name_clean` (lib/common.sh; `NAME_CLEAN_JQ` p/ quem está num jq): `:` vira `∶` (U+2236, igual na
  tela) e a resposta devolve `adjusted[{login,field,from,to}]` p/ a tela avisar. Senha/email seguem SEM `:` (422
  `colon`). Sede/bandeira (chaves) viram espaço. O sc_users/report-gen fazem o mesmo `∶` p/ o dado antigo. Caminho
  NOVO que grava nome ⇒ `name_clean`, nunca recusa nem engole o `:` em silêncio. O lote (`users-bulk`) diz o motivo
  de cada pulado (`login_invalid|colon|exists|privileged|duplicate|write_failed`).
  `.team.region` = SEDE GRAVADA (texto; casa com o `name` de regions.json e vence a regex — regra única
  de sedes, `lib/regions.sh`); o `staff_can_see` aceita entradas **`region:<nome>`** no staff-filters
  (= o aluno ESTÁ nesse nó: a sede, um ancestral dela ou um recorte). Assets por-time: `users/<login>/{photo,logo}.png`
  (upload admin `/contest/admin/team-assets`, servidos por `/contest/team-{photo,logo}` com o
  gate do placar; `/contest/teams` = diretório que o placar mescla ANTES do teams-meta).
- **Telegram (overlay só do treino) + alertas**: `lib/telegram.sh` (índice `var/telegram/{by-tgid,by-login}`,
  nonce em `run/telegram/`), cadastro web-first (`handlers/treino/signup/*` + página `web/treino/cadastro/`),
  recuperação por vínculo (o `/trocarsenha` do bot devolve login + senha nova; **"esqueci a senha" na web = a página
  ESTÁTICA `web/treino/recuperar/`** (07/12/2026), que ensina o comando e não consulta conta nenhuma — link "Esqueceu?"
  do `renderAuthArea` só no treino, e o convite dentro do erro só no `bad_creds`; decisão do Ribas: conta SEM Telegram
  vinculado não se recupera, cria outra — nada de atendimento por e-mail; o bot, sem vínculo, manda conferir o Telegram
  do cadastro e aponta a página; teste `smoke-treino-recuperar.sh` + `mojinho-bot/test/recover.sh`), `link-start`/`unlink` (a UI é a seção **📨 Telegram** do perfil —
  `web/treino/perfil/`; o `GET /treino/profile` expõe `telegram:{linked,username,linked_at,
  changes_*}`). **Desvincular tem COTA anti conta-descartável**: usuário comum =
  `TELEGRAM_CHANGE_LIMIT` (1)/ano (histórico `telegram_changes` no account.json, 403
  `telegram_limit`); `.admin` livre — o vínculo é a identidade/prova de posse da conta. **Os dois limites de troca
  (`TELEGRAM_CHANGE_LIMIT`, `UNAME_CHANGE_LIMIT`) moram no CONF DO TREINO** (`profile_limits`, lib/profile.sh, lido a
  cada requisição; depois env, depois o padrão 1 e 2), e **0 = DESATIVADO** (403 `telegram_unlink_disabled` /
  `uname_disabled`; o perfil some com o botão). Produção desde 15/10/2026: Telegram 0, handle 1.
  **Troca de handle preserva o sufixo de papel** (`profile/username.sh`: sufixo(novo)==sufixo(atual);
  `.admin` troca p/ `outro.admin`, nunca derruba nem assume papel) **e as ORGs seguem o rename**
  (`orgs_rename_login` em lib/orgs.sh — sem isso a conta renomeada ficava órfã de TODAS as orgs;
  o nome da org e o `owner` histórico dos problemas não mudam: acesso vem da membership)
  **e as SESSÕES também** (`rename_contest_sessions`, resposta `sessions_updated`) **e as
  INSCRIÇÕES** (`reg_rename_login`) **e os snapshots de participação virtual** (`vr_rename_login`) **e a POSSE** (`lib/owner-rename.sh`,
  2026-09-18: dono de problema — `.moj-meta.json` + índice + overlay —, de contest (`contests/<c>/owner`), de
  coleção e as permissões de criar contest, e — 28/09 — o `SHARED_ADMIN` dos contests compartilhados
  (senão o dono perde a administração da prova ao trocar de handle); o barato é síncrono, os metas — 1 commit por pacote — vão
  destacados e são retomáveis. ⚠ `owner` CONCEDE acesso (`owners_visible`, `problems_denied_for`): dono
  apontando p/ login que não existe mais é posse SOLTA, e os problemas somem de "Meus" — foi o relato do
  Daniel Saad, 201 problemas + 87 contests no login antigo. Passado se conserta com
  `server/bin/owner-rename.sh <antigo> <novo> [--apply]`, dry-run por padrão, que RECUSA se o antigo ainda
  existe — aquilo é rename, não transferência entre contas. Teste: `smoke-owner-rename.sh`). **A cascata mora em
  `lib/rename-cascade.sh` (`treino_rename_cascade`, 04/10/2026)** — fonte única da troca pelo usuário (`username.sh`)
  e da PROMOÇÃO pelo admin da plataforma (`server/bin/user-promote.sh <login> <login.papel> [--apply]
  [--message-file <html>]`: ganha o sufixo que o usuário não pode se dar, mesma cascata, não gasta o limite anual,
  `.promoted` na conta, audit `user-promote`, e manda a DM pelo mojinho ao Telegram vinculado; dry-run por padrão;
  teste `smoke-user-promote.sh`). Item novo na cascata de rename ⇒ entra na lib, no `smoke-profile.sh` e no
  `smoke-user-promote.sh`.
- **Inscrição em contest (`lib/registration.sh`)**: `contests/<c>/registrations.json` — **existir =
  ligado** (doutrina do `cohorts.json`: ausente = comportamento de sempre, custo zero). Vale só p/
  contest com `USERS_FROM` (quem se inscreve é a conta da FONTE, pela página `/contests/inscricao/`
  do site principal — o token é por ORIGEM e o subdomínio do contest não vê a sessão do treino).
  **Contest SUPER SECRETO (`SECRET=1`, 27/10/2026)**: a rota do competidor só abre com a chave do **LINK PRIVADO**
  (`k` na query ou no corpo; `reg_link_ok`, chave em `contests/<c>/secrets/registration-link.key`, 32 hex, 600) —
  sem ela, o 404 de contest inexistente BYTE A BYTE (a mensagem antiga, "Contest não encontrado", denunciava o
  secreto) e ANTES de todo 409/403 da rota. O admin gera/troca/revoga em `admin/registrations` (`link-rotate`/
  `link-revoke`; `private_link` no GET, `url` só p/ o admin — o `.cjudge` vê só se existe); a chave nunca vai ao
  audit; o convite (`inv_link`) leva a chave; a Central (`reg_private_link`) avisa secreto sem link;
  `moj-contest inscricoes link`. Teste: seção "LINK PRIVADO" do `smoke-registration.sh`.
  Janela no conf (`REG_OPEN`/`REG_CLOSE`/`REG_LATE_MINUTES`/`REG_TEAM_MAX`/`REG_TEAMS`); atrasado
  cai em coorte `unranked`. **A âncora é a PROVA OFICIAL** (`reg_official_window`: 1ª rodada
  não-arquivada `kind=official` do `rounds.json`), nunca a rodada corrente — o AQUECIMENTO pode
  ficar dias no ar e por DEFAULT só inscrito entra
  em QUALQUER rodada (aquecimento incluso — decisão 2026-08-04); `REG_WARMUP_OPEN=y` no conf é o
  opt-in da porta aberta no warmup, e aí a PROMOÇÃO varre quem não se inscreveu
  (`reg_sweep_unregistered`: sessão + dir vazio, porque sessão não expira sozinha). **Modo de
  participação é DEFINITIVO** p/ o competidor (403 `mode_locked` em cancel/leave/dissolve/troca) —
  o admin muda pelo painel (a lib segue permissiva). Time declara `univ` (SÓ `.team.univ_short` — o RENDERER do placar
  monta o "[SIGLA] Nome"; prefixar o fullname também DUPLICAVA a sigla), `ai` (🤖 no placar via /contest/teams — cuidado: `.ai // null` COME false, use
  `has("ai")`), `flag` e foto (`team-photo`, reprocessada; 📷 já existia). **O INDIVIDUAL declara o
  mesmo** (menos foto): `register {univ?,ai?,flag?}`/`individual-meta` gravam na ENTRY do roster e
  `reg_materialize_login` leva ao `.team` do overlay (a fonte é SEMPRE o roster — o overlay é
  reescrito a cada materialize); admin: ação `individual-meta {login,…}`. **O convite AVISA** (`lib/invite-notify.sh`, 2026-08-06): DM do mojinho na
  hora do `team-invite` + **um** último aviso quando falta ≤`REG_REMIND_LEAD`(24h) p/ fechar
  (varredura `inv_sweep_all` no poll do bot, stamp próprio; `REG_REMIND=n` desliga) + botão 🔔 do
  painel (`invite-remind`/`invite-remind-all`). Contabilidade em `var/invites.json` (**não** no
  roster: `reg_get` normaliza e DESCARTA chave desconhecida) com `dm` (qualquer aviso, dá o
  intervalo mínimo) × `warn` (o automático já disparado, garante "uma vez") — cutucar à mão não
  pode cancelar o aviso da véspera. Texto em HTML ⇒ **escapar `&<>`** de nome de time/contest.
  Idioma: contest `LOCALE=en` (ou `es`) manda **EN + PT (ou ES + PT) no mesmo texto** (DM não tem
  seletor como a web, e contest `en`/`es` é o que mistura gente de fora com brasileiros; data com o
  mês por TABELA, nunca `%b`); contest pt manda só PT.
  **A porta é a API** (`auth/login.sh`): `LOGIN_ENABLED`/`LOGIN_START_TIME`
  — que eram só desenho de tela — e o roster valem lá; papel nunca é barrado. **TIME = conta local**
  (`users/time-<slug>/`, senha `!<uuid>`) e o membro entra com a credencial DELE: o login faz o
  **alias** (`SESSION_LOGIN` = time, `SESSION_ACTOR` = a pessoa), então placar/balões/impressão não
  mudam. Toda mudança MATERIALIZA o store (overlay `account.json` **sem senha** — `verify_password`
  cai p/ a fonte) e semeia `individual`/`times`; coorte pública com **`ranking:true`** ganha placar
  próprio (`ch_views`/`build.sh`, seletor no `/contest/score/`). O **bot** (`mojinho-bot/mojinho-api.sh`) é transporte fino:
  autentica com **bot-token** `mojb_…` (`lib/bot-auth.sh` `require_bot`, `run/secrets/bot.token`) — não
  loga como `.admin`, sem GODS. Em produção roda **ENJAULADO** (`mojinho-bot/run-caged.sh`: bwrap
  sem /home/workspace/contests/run; segredos só no dir vivo `~/mojinho-live`, nunca no repo). ⚠ **A jaula COPIA o código do bot na largada** (tmpfs `/bot`): mudou
  `mojinho-bot/*.sh` ⇒ `systemctl --user restart moj-bot` no servidor, senão o processo segue com o código
  antigo (16/09: o bot de 26/08 não mandava `chat_type` e o `/relatorio aqui` respondia `not_group`). O
  Bearer `mojb_…` do bot NUNCA recebe a dica de "CLI antiga" (`cli-version.sh`). **Alertas**: `lib/alerts.sh` + `GET /ops/alerts` (a API avalia com
  histerese/cooldown e enfileira no outbox `run/alerts/`; o bot drena e entrega a `.admin` vinculados
  + grupo). Condições: sem juiz + fila, fila grande, daemon caído, bot fora do ar e **job PARADO**
  (`queue_stuck`, 30/09/2026: job na fila há `ALERT_STUCK_AFTER`=15 min com juiz online — a mensagem diz
  quantos, contest · problema do mais antigo, há quanto tempo e o MOTIVO provável cruzando o `.cmeta` com os
  juízes vivos: memória, pool offline, largura, linguagem; lembrete no máx. a cada `ALERT_STUCK_COOLDOWN`=1 h.
  A idade vem do `enq` do `.cmeta`, nunca do nome do arquivo, que a promoção de famintos renomeia. Teste
  `smoke-alerts-stuck.sh`). Antes, 10 submissões ficaram >24 h presas e nenhuma condição as via. O outbox tem **TRÊS formatos**: `*.txt` = incidente (destino resolvido no claim = os
  `.admin`), `*-dm-*.json` = **DM dirigida** (`alert_dm`: o produtor resolve o chat; `group:false` p/ não
  copiar no grupo, `loud:true` p/ notificar) e `*-grp-*.json` = **só grupo** (`alert_group`:
  `chats:[]` + `group:true`; o claim SÓ aceita chats vazio quando `group` — DM sem destino segue
  descartada). **Entrega com ACK (2026-09-14)**: item `.json` vai p/ `run/alerts/inflight/` no claim e o
  bot confirma com `POST /ops/alerts {ack}`; sem ack em 10 min volta ao outbox. O relatório de
  quartil marca `sent` SÓ no ack (`rel_ack`); destino = `chat_id` registrado por `/relatorio aqui`
  (senão o `ALERT_GROUP_CHAT` do bot). O bug de 12/09 ("preso enviando p/ o grupo errado"): o
  `rel_mark_sent` falhava mudo — `${BASHPID}` no alvo de redirect de um `jq` expande no FILHO, o
  `mv` não achava o tmp — e o sweep reenfileirava a cada hora; hoje o tmp é resolvido em variável
  ANTES do comando externo (regra p/ todo `> "$x.tmp.${BASHPID}"` de comando não-builtin) e o
  sweep escreve em `run/alerts/relatorio.log`. O inflight sem ack volta ao outbox com `touch`
  (o `mv` preserva o mtime e o item ficava "vencido" a cada poll = reentrega infinita) e um
  contador `attempts`: depois de `ALERT_MAX_ATTEMPTS` (5) o item é descartado com registro no
  `relatorio.log` (revisão de 15/09). O claim entrega no máx. `ALERT_CLAIM_MAX`(30) por poll
  (teto do Telegram) — o resto sai no seguinte. No bot, ler `group` com **`.group == false`**: o `//`
  do jq trata `false` como vazio e o grupo receberia a DM de todo mundo.
  Senha nova **só por DM** (nunca na web).
  **Relatório de quartil** (`/relatorio` no bot → `POST /ops/relatorio`; `lib/relatorio.sh` +
  `score/relatorio-gen.sh`): painel de submissões p/ o grupo dos professores; gate = conta
  `.admin` do treino com Telegram vinculado (pelo `telegram_id` — o bot NÃO sabe quem é admin);
  semestre em `contests/treino/var/relatorio.json` (JSON, atômico, nunca *sourced*), cache do
  gerador em `var/relatorio-cache.json`; o envio automático mora no sweep do `GET /ops/alerts`
  (stamp `.relatorio-stamp`, throttle 1 h; quartis já vencidos na config entram pré-marcados).
- **IMAGENS DO ENUNCIADO NO TAMANHO EM QUE APARECEM (06/12/2026; IX CFP UnB: PNG de 1280 px exibido com 202 px, 3,1 MB
  por enunciado, até 12 s para abrir no laboratório)**: quem reduz é o renderizador único (mojtools
  `statement-images.py`, chamado pelo `render-statement.sh`; 2× a largura exibida, teto 1600 px, fail-open), então
  treino, contest, caderno, relatório e preview recebem o mesmo HTML. As CÓPIAS de enunciado que moram nos contests
  (`contests/<c>/enunciados/*.html`, tiradas na criação) não passam pelo reindex: `server/bin/statement-images-optimize.sh
  [--apply] [--only <regex>]` aplica a mesma redução nos contests que AINDA NÃO TERMINARAM (prévia por padrão; tmp+mv;
  trilha `statement-images`; encerrado e treino intocados). Depois do deploy: reindex do acervo + esse script (com OK).
  Teste: `smoke-statement-images-optimize.sh` (+ mojtools `make test-images`).
- **Relatório offline (`server/score/report-gen.sh`)**: é o pacote do evento e usa a
  identidade do site — `web/shared/ui.css` INLINADO, topbar/logo e bandeiras (mesmo SVG do
  placar) como `data:` URI. Roda STANDALONE, então resolve `MOJ_HOME`/`MOJ_WEB`/
  `MOJ_PROBLEMS_DIR` sozinho. Invariantes: **zero `<script src=`, `import `, `fetch(`** e a
  palavra `password` (smoke), e nada de caminho relativo p/ asset — o visualizador de rodadas
  abre as páginas em `iframe srcdoc`. As estatísticas NÃO são reescritas em jq: o relatório
  inlina `web/lib/stats-view.js` + `web/lib/charts.js` + `web/shared/dom.js` (as linhas
  `import`/`export` saem no `sed`) — **o mesmo módulo que a página do admin usa**, senão as
  duas telas divergem. ⚠ Ao criar classe CSS no relatório, cuidado com colisão com o `ui.css`
  (um `.bar{height:14px}` local achatou a topbar inteira: `.bar` é o contêiner dela).
  **JSON embutido num `<script>` passa por `rep_js_json`** (todo `<` vira `\u003c`; U+2028/9
  escapados): o parser de HTML fecha o script no PRIMEIRO `</script>` que vê, mesmo dentro de
  uma string — um time chamado `<script>alert(1)</script>` (LATAM 2026) quebrou `statistics.html`
  inteiro ("literal not terminated before end of script"). Vale p/ `STATS`, `NBDATA`, `RTREE`,
  `CNAMES` e qualquer literal novo; o smoke confere que cada `</script>` fecha uma tag real.
  **A nav é decidida UMA vez, pelos DADOS** (`NAV_FROZEN/NAV_QUAL/NAV_DOCS/NAV_ML`, antes de
  qualquer página): `rep_head` testava "o arquivo já existe?" e as páginas escritas antes de
  `mlinux.html` saíam sem a aba Máquinas (relato de 03/09). Toda aba tem emoji; o smoke compara
  a nav de TODAS as páginas. **Publicação (histórico)**: `score/report-publish.sh` gera em
  `contests/<c>/relatorio.tmp/`, troca atômica p/ `contests/<c>/relatorio/`, carimba
  `var/report-published.json` e grava `REPORT_PUBLISHED=<epoch>` no conf (mtime = invalida o
  cache do `/index/contests`, que devolve `report_url`); o nginx serve `/relatorio/<c>/` por alias
  (bloco em `server/etc/nginx/moj-app.conf.in` — o worker está no grupo do dono, os arquivos
  nascem 660/770). Rota `admin/report-publish` (job destacado; `MOJ_JOBS_SYNC=1` nos testes).
  **Rodadas arquivadas** publicam por SYMLINK (`relatorio-rodadas/<slug>` → `rounds/<slug>/relatorio`,
  o site gerado na promoção — auditoria, não se regenera), servido em `/relatorio/<c>/rodada/<slug>/`
  (regex do nginx ANTES da genérica); a index principal só linka rodadas quando gerada com
  `REPORT_PUBLISH=1` (no tar.gz offline o link não teria destino).
  **Os ENUNCIADOS saem no idioma da PROVA** (03/10/2026, TCP 2026: `LOCALE=es` e o relatório copiava o PT): o
  padrão da sanfona (`cs_norm` + a regra do `cs_default`, `lib/contest-statement.sh`) — arquivo do idioma no contest ›
  tradução do banco › PT; `STATEMENT_LANGS=pt` = PT. Teste na seção ES do `smoke-contest-report.sh`.
  **É trilíngue como qualquer tela**: `rep_t <chave>` (molde do `_doc_t`) resolve pelo `LOCALE`
  do contest (`pt|en|es`; chave sem `es` cai no `en`) — string nova entra na tabela nos TRÊS, e bloco awk/jq recebe o rótulo já traduzido por
  `-v`/`--arg` (nunca literal no meio do programa).
  **Placar do relatório = UM placar por VISÃO de coorte** (`rep_score_boards`, uma `<section
  class="board-view">` por `placar-view-*.txt` que o `build.sh` já gerou; o seletor troca qual
  aparece). NÃO filtre o TXT pronto p/ fabricar placar de coorte: a estrela de first-to-solve é
  mínimo global (`lib/cohorts.sh`). Em placar de coorte a coluna `#` leva a posição na coorte E a
  do geral (`.plg`). Bandeira/universidade/sede/busca são recorte de linhas (`data-*` na `<tr>`,
  script inline **depois** das seções — no parse o `querySelectorAll` ainda estaria vazio) e
  **RENUMERAM o recorte** (2026-08-30, como o placar ao vivo): nº grande = posição no recorte
  (`data-place`/`data-tie`), `.plg` = a original, ★ do recorte por `data-sec` (classe `rfts`;
  a global `gfts` some via classe `flt`) — tudo idempotente, restaurado ao limpar. **Fotos
  dos times entram** (R5): miniaturas em `fotos/<login>.webp` (arquivo relativo, nunca
  data:URI) e o 📷 só no placar ABERTO (`score-frozen.html` sai sem); a página de
  estatísticas ganha selects de Sede×País (recortes `by_region`/`by_country` do cache).
  A **bandeira entra UMA vez** (classe CSS `.f-<código>` com o `data:` URI;
  um `<img>` por linha levava o index.html a 21 MB — 458 KB de brasão × N linhas × N placares).
  Detalhes em `docs/SCOREBOARD.md`.
- **COR DE BALÃO NUNCA APARECE SEM CONTORNO, e "resolvido" NUNCA depende só da cor.** A paleta
  ICPC dá `A = FFFFFF` e a API a devolve SEMPRE (o `balloons.json` só sobrepõe chaves): branco
  sobre o fundo branco do placar é **o mesmo pixel** — quem resolvia o A parecia não ter
  resolvido (queixa de um estudante, 2026-08-20). Não era exceção: 5 das 15 cores padrão ficam
  abaixo de 3:1, e o amarelo dá 1,05 contra a célula de ERRO. Hoje o admin escolhe
  (`SCORE_BALLOON_STYLE`/`balloon_style`, default **`icon`** = fundo neutro + `.bdot` com a cor;
  `fill` = cor no fundo + contorno), e vale nas TRÊS telas de placar (ao vivo, cerimônia,
  relatório). O contorno (`balloonEdge`) escurece a cor **até cruzar 3:1** — fator fixo não
  serve (o limão parava em 2,29:1). **Fonte única: `web/contest/score/score-colors.js`**
  (`balloonEdge`/`balloonTint`/`balloonDot`/`paintSolvedCell`) — o `contest.js` tinha uma CÓPIA
  literal dessas funções, que é como a correção nasce divergente; o gêmeo inevitável é o awk de
  `score/report-gen.sh` (`bl_edge`/`bsvg`). No celular quem diz "resolvido" é o **✓** (símbolo,
  não cor) e ele é **só do ICPC** (`table.score.m-icpc`): no OBI a célula é a NOTA, e a regra
  global escondia a nota mostrando ✓ p/ qualquer pontuação. Teste: `smoke-score-balloon.sh`.
- **PLACAR CONGELADO SE ANUNCIA NA TELA** (2026-08-20): quem decide é o SERVIDOR — o
  `/contest/score` responde **`X-MOJ-Frozen: 0|1`**, porque só ele sabe qual dos dois arquivos
  (congelado × completo) acabou de escolher para ESTE login; juiz, telão e `SCORE_FULL_USERS`
  recebem 0 e não veem aviso nenhum. Sem isso o competidor lê um placar parado nos últimos 60
  minutos achando que é o placar de verdade, no momento mais tenso da prova. O aviso é o
  `#freezeNotice` do `web/contest/score/index.html` (bilíngue, como toda tela) e quem o liga é o
  `pollScore` via `apiGetTextMeta` (o `apiGetText` passou a delegar nele — uma implementação só).
  **A CÉLULA também se anuncia** (03/10/2026): com o freeze em vigor, a visão congelada escreve
  `tentativas/-?` na célula não resolvida que tem resultado escondido (`updatescore-icpc.sh`; o `pend` da
  visão congelada = em julgamento ∨ `hidden`). É o que a cerimônia de revelação revela — sem a marca o WA
  pós-freeze saía IGUAL nas duas visões e só os ACs ganhavam "?" (TCP 2026: a plateia sabia quem NÃO tinha
  acertado). Leitores do TXT casam o PREFIXO `tentativas/-` (report-gen, `cellWait`, `cellTitle`,
  `sc_board_rows`); o `c-frz` faz o celular mostrar "?" em vez de ✗. Teste: `smoke-score-reveal.sh`.
- **O POLL DO PLACAR E DA FILA DO JUIZ SOBREVIVE A ERRO** (05/11/2026, véspera da LATAM): um 429 (quebra-circuito do
  contest), 502 ou falha de rede trocava a tabela por "Falha ao carregar" e o poll PARAVA — a aba ficava sem placar até o
  F5, e o F5 em massa é a própria rajada. Hoje o `score.js` mantém o placar anterior, mostra o aviso `#scoreStale` e tenta
  de novo com espera crescente (10–20, 20–40, teto 30–60 s); o 1º sucesso volta ao ritmo normal; `pollGen` mata a cadeia
  velha (início da prova × troca de coorte rodavam duas); o disparo do INÍCIO sai com dispersão de até 1,5 s; e a peça do
  boot que falhou (`teams`, `regions`, `balloons`…) é pedida de novo no próximo poll bem-sucedido (`BOOT_RETRY`) — menos a
  que voltou 401/403 (`bootRetryable`, 15/11/2026: abas da LATAM com a sessão derrubada pediam o `navbuttons` ~1.800×/dia cada). Contest
  secreto com 401/403 = convite ao login, sem reagendar. O `judge.js` (`review/list`) idem, parando só em 401/403. Poll
  NOVO segue a mesma regra: erro reagenda, nunca para. Testes: `smoke-score-poll.js.sh`, `smoke-judge-poll.js.sh`.
- **PLACAR ANÔNIMO É CORTADO NA API** (`SCORE_ANON=1`, 03/10/2026, decisão do Ribas; era só a TELA — o TXT com nomes ia
  a todos): fora da ORGANIZAÇÃO (o conjunto da estatística: admin, chefe, juiz, `.mon`, `.animeitor`) o `/contest/score`
  responde o agregado `var/placar-anon.json` (`X-MOJ-Anon: 1`; `gen_anon` no `build.sh`, do placar PÚBLICO; antes do
  início `placar-prestart-anon.json`, só `n`) — `SCORE_FULL_USERS`, coorte e `scope=mine` não furam; porteiro espelha.
  As outras portas do placar fecham: relatório/rodada publicados (409 `score_anon`), site da rodada (404), classificação
  pública (vazia), virtual (portão `score_anon`). `aggregateOf` (score.js) é o gêmeo do `gen_anon` p/ o "Anônimo" local
  da organização — mexeu num, mexa no outro (`smoke-score-anon.js.sh` compara). Teste: `smoke-score-anon.sh`.
- **O PLACAR É SERVIDO PRÉ-COMPRIMIDO**: o `build.sh` grava um `.gz` ao lado de cada
  `placar*.txt` (mesma receita do `/contest/problems`) e o handler o serve direto — 175 KB por
  requisição, no corpo mais servido do dia, é 7% da vazão da rota em recompressão do MESMO
  conteúdo. O `.gz` só é usado quando **não é mais velho** que o `.txt` (build que falhou no meio
  não pode servir placar de outro instante) e **nunca** no recorte por sede (`scope=mine` filtra
  linhas). Teste: `smoke-contest-score-serve.sh`.
- **PLACAR AO VIVO SE MOVE UMA MUDANÇA POR VEZ** (15/12/2026): o poll vira quadros (`score-steps.js` `planSteps`, PURO:
  sem acerto novo primeiro, depois um acerto por quadro na ordem do instante; o ÚLTIMO quadro é o placar do servidor
  intocado — a ordem do meio é só encenação) desenhados por FLIP (`score-motion.js`: linha desliza por `data-u`, célula
  muda por `data-sn`/`data-v`, balão sobe no acerto, líder dourado `lead-row`). Só o poll anima; filtro/busca/caixa
  desenham direto. Classe nova do movimento = prefixo `mo-` (o `ui.css` vai inlinado no relatório). Placar grande = menos
  quadros (> 800 linhas: um). Teste: `smoke-score-steps.js.sh`. Doc: `docs/SCOREBOARD.md` "Movimento do placar ao vivo".
- **CERIMÔNIA DE REVELAÇÃO = UM ENVIO POR ESPAÇO + TELA DA FOTO** (15/12/2026, `reveal.html`/`reveal.js`, visual de telão):
  a LÓGICA é pura em `reveal-model.js` (ordem `sortICPC`+`numberICPC`, as do placar ao vivo; a foto anuncia a posição
  FINAL do completo; no fim cada time encaixa nos números do completo) e a página só desenha e marca o tempo. A
  sequência vem de `/contest/reveal-runs` (`pre`/`post` por célula; mesma decisão do `score.sh` — rota nova que mostra
  dado pós-freeze herda ESSE gate, papel a papel, testado contra o `X-MOJ-Frozen` no `smoke-reveal-runs.sh`) e só vale
  onde fecha com o par congelado × completo; senão a célula abre num passo. A contagem "a revelar" é a do CONGELADO
  (`F − pre`): encolher antes da hora entrega o acerto. Nos passos a tabela NÃO é refeita (célula, linha, coluna #;
  600 times). Testes: `smoke-reveal-model.js.sh`, `smoke-reveal-runs.sh`. Doc: `docs/SCOREBOARD.md` "Cerimônia de
  revelação".
  **MEDALHAS** (mesmo dia): números = a ÚLTIMA colocação de cada medalha; Geral = o placar `view:public` da mesa do
  telão lido CRU (`md_geral`, nunca o `an_cfg`, que inventa 1/2/3); por sede = `site-medals.json` (a mesa define, o
  `.cstaff` ajusta a DELE — sede pela SESSÃO, só escopo de UMA sede); rota `/contest/medals` (rota própria: `basic` e
  `score` são espelhados no porteiro); quem leva = `medalOf` (`reveal-model.js`), única para a cerimônia e o placar ao
  vivo, que só mostra no FINAL (`final` do servidor; o pedido roda DEPOIS do desenho, nunca segura o poll, e a medalha
  nunca entra num quadro do meio da sequência). A cerimônia relê os números a cada 15 s até o 1º passo (a mesa muda
  depois que a página abriu; a caixa do chefe não pisa no que ele digita). O `.diretor` nunca tem medalha (revela o
  RECORTE). Testes: `smoke-medals.sh`, `smoke-score-medals.js.sh`.
- **Placar NUNCA rola para o lado** (contest, revelação e relatório usam o MESMO CSS em
  `ui.css`): `table-layout:fixed` + `<colgroup>` com frações (`score-cols.js` carimba
  `--nprob`; o CSS divide), número da célula em `.pv` com fonte menor, e no celular (≤640px)
  a célula de PROBLEMA vira ✓/✗ com os números no `title` — total e penalidade (também
  `td.cell`) ficam de fora da regra e mantêm o número. Embrulho é `.board-wrap` (sem overflow).
  ⚠ `min()`/`max()` em largura de `<col>` é IGNORADO pelo Firefox — só `calc()` simples.
  **A BARRA DE FILTROS também é a mesma nos dois** (coorte, bandeira, universidade, sede, busca,
  contador, limpar): CSS `.fbar` + `.plg` no `ui.css`, mesmos `id` (`fView`/`fFlag`/`fUniv`/
  `fRegion`/`fQ`/`fCount`), e só a COORTE fala com o servidor (`?view=`, aceito também na URL da
  página) — o resto recorta linhas e **RENUMERA o recorte** (2026-08-30, revoga o "nunca
  renumera"): nº grande = posição no recorte, `.plg` = a do placar completo, e no ICPC a ★ vira
  a do recorte (menor SEGUNDO de AC entre os visíveis — o TXT carrega segundos desde a flag
  `icpc s` da linha 1; exibição segue em minutos). Detalhes em `docs/SCOREBOARD.md`.
- **Coluna NUMÉRICA em tabela = `class="n"` no `<td>` E no `<th>`** (`ui.css`: alinha à direita,
  `tabular-nums`, largura do conteúdo). Marcar só o `td` foi bug real: com `width:100%` o
  cabeçalho ficava à esquerda e o número a meia tela dele, parecendo pertencer à coluna
  vizinha. Tabela de POUCAS colunas ganha `narrow` (relatório) p/ não esticar — e nela o
  `.n` volta a `width:auto`, senão a porcentagem de célula infla a tabela toda.
- **RELATÓRIO HTML ABRE POR `blob:`, NUNCA EM `<iframe srcdoc>`** (2026-08-24). Um srcdoc tem URL
  `about:srcdoc` e herda o **base URL do PAI**: `href="#test-3-in"` resolve para
  `<a-página-de-onde-você-veio>#test-3-in` e vira **navegação**, não rolagem. Era o que fazia os
  quadradinhos do `report.html` "voltarem para a página de submissão" (relato de juiz) — em
  QUATRO telas, porque a rotina foi copiada. O `report.html` do mojtools sempre esteve certo
  (`id=`/`href=` pelo mesmo `slugify`, sem `<base>`, sem JS). Fonte única:
  **`openHtmlReport(html, w?)`** em `web/shared/submission-links.js` (blob numa janela aberta NO CLIQUE —
  `openReportAuthed`/`openTextAuthed`; o erro da API aparece nela; o blob vive até a aba fechar, 09/11/2026); isolar
  não é motivo para srcdoc — o report traz `default-src 'none'` no próprio `<head>`.
  Embed INLINE (a prévia do mojlog na fila do treino, o site da rodada arquivada) pode seguir com
  srcdoc, e é a allowlist do inventário executável em `smoke-handlers.sh`.
- **PÁGINA DA SUBMISSÃO DO JUIZ (09/11/2026; Roberto e Paulo):** `/contest/run/?c=&id=` (`web/contest/run/`), dados de
  `/submission/info` (só juiz; id completo ou PREFIXO de 8+ hex, 409 `ambiguous`; identidade SÓ p/ admin/chefe — a
  regra do allsubmissions, aplicada no servidor; pendente pelo history; rodada arquivada). Os links de log e código
  (`logLink`/`srcLink`) têm `href` REAL para ela: o clique do meio e "abrir em nova aba" funcionam; só o clique esquerdo
  simples é interceptado (log → aba do report; código → o POP-UP `shared/code-viewer.js`, CodeMirror `readOnly`). No
  TREINO o href segue `#` (lá não há página). `runLink` = o id curto como link. Teste: `smoke-submission-info.sh`.
- **`el()` mora em `web/shared/dom.js`** (sem dependência de rede) e o `ui.js` re-exporta —
  é o que permite reusar renderizadores no relatório offline. Importar de `/shared/ui.js`
  segue valendo p/ os ~79 arquivos que já faziam isso.
- **MÍDIA DE TIME É PÚBLICA, inclusive em contest SECRETO** (2026-08-24). As quatro rotas
  (`team-photo`/`team-music`/`team-logo`/`placeholder`) **saíram** do `require_not_secret_or_auth`.
  A razão é simples: a foto e a música existem para ir ao **TELÃO**, e o telão é um sistema
  **EXTERNO** (o Animeitor) que busca **sem sessão** — com o gate ele não tinha saída nenhuma.
  ⚠ **O afrouxamento PARA aí**: `score`, `teams`, `teams-meta`, `balloons` e `regions` seguem sob
  o mesmo gate — é o placar e o visual dele, e é isso que o `SECRET` existe para esconder. O teste
  fixa os dois lados (`smoke-contest-secret.sh`: mídia 200 sem token, as cinco 401).
  **A história, porque explica o nome do arquivo que sobrou**: entre a manhã e a tarde do mesmo
  dia existiu o `shared/media-auth.js` buscando essas rotas com Bearer e devolvendo `blob:` —
  `<img>`/`<audio>` **não mandam `Authorization`** (o MOJ não tem cookie; o token mora no
  localStorage), então em contest secreto TODA foto/miniatura/música voltava **401 para todo
  papel, admin inclusive**: no `mdp-teste-2026` a galeria do telão montava (a LISTAGEM vai por
  `apiGet` com Bearer e responde 200) e vinha cheia de imagem quebrada, e "trocar a foto" não
  mudava nada na tela. Com as rotas abertas esse caminho ficou **inalcançável** e saiu junto com
  a fila de 6-em-voo, o LRU de 300 `blob:` e o observer que reimplementava o `lazy`. O módulo
  continua existindo por três helpers que valem por si — `setMediaSrc` (o `lazy` NATIVO, que no
  placar não é enfeite: cada GET dessas rotas é um fork de bash sob fcgiwrap), `mediaLink` (um
  `<a href>` de verdade) e `setAudioSrc` (uma faixa viva por vez na galeria). Consequência boa:
  o `<img>` cru de `web/contests/inscricao/`, que era a exceção documentada, passou a funcionar.
  **O 📷 do placar VOLTOU** (2026-08-30, revoga a retirada de 2026-08-24): `has_photo` do
  `/contest/teams` vira `t.photoUrl` e o link só renderiza com o placar **ABERTO**
  (`opts.showPhotos = !frozenView`, pelo cabeçalho `X-MOJ-Frozen`) — no freeze a foto
  denunciaria presença. Galeria do telão e o painel **Pessoas › Times** seguem como antes.
  **BRASÃO, FOTO, MÚSICA E O PADRÃO SAEM DO DISCO PELO NGINX** (05/11/2026; relato do Ribas: no placar de 500+ times o
  `max-age=60` sem validador e o re-render de cada poll rebaixavam ~500 brasões por minuto por aba, um bash cada no balde
  do contest — o do `/submit`; 121 × 429 só de brasão num dia; foto, música e o padrão vieram no mesmo dia, a pedido
  dele): `location = /api/v1/contest/{team-logo,team-photo,team-music,placeholder}` do `moj-app.conf.in` (seção "MÍDIA DE TIME") fazem `try_files … @moj_media`. O
  `map` `$moj_media_c` (bloco "MÍDIA DE TIME" IGUAL nos dois `moj-prod*.conf.in`) só aceita o contest em `[A-Za-z0-9._-]`
  sem ponto/hífen no começo e sem `..` (`$arg_*` chega CRU; o `valid_id`) e com host vazio ou IGUAL a ele (o
  `contest_mismatch`, por retro-referência na chave `contest|host`); o `$moj_team_dir` junta o user com a mesma lista; o
  resto cai no bash, que segue sendo a
  AUTORIDADE — a doutrina do porteiro: o nginx serve só o caso feliz. FOTO: `photo.webp` › `photo.png` (a ordem do
  `tp_file`); `thumb` não vazio (a regra do bash) = só a `photo.thumb.webp`; sem foto = bash (a PADRÃO, `X-MOJ-Photo`).
  MÚSICA: o `music.mp3` (gravação atômica, sem derivado), com `Range`/206 que o bash nunca teve. O PADRÃO (a rota
  `/contest/placeholder` e o time sem foto/música, que é o que o telão externo pede na revelação) sai do `@moj_padrao`:
  o do contest › o de fábrica do CHECKOUT (`cdmoj/server/etc/team-placeholder.*` — o bash lê o da imagem; mesmo commit),
  na ordem do `tp_placeholder`/`tm_placeholder`, com `X-MOJ-Photo`/`X-MOJ-Music: placeholder` e `public, max-age=60` (com
  `v` também: o padrão troca). Só com o contest EXISTENTE (`-f conf`, a regra do `require_contest`); `kind` com `%` ou
  `|` = bash (o nginx não decodifica); e miniatura pedida de quem TEM foto (`photo.webp`/`.png` no disco) = bash, que a
  gera — nunca o padrão no lugar da foto do time. Entrar no `@moj_padrao` é por `try_files` (um `error_page` ali faria o
  418 dele virar error_page recursivo, que o nginx não segue).
  ⚠ **INVARIANTE da miniatura: existe ⇒ é da foto ATUAL** — o nginx não faz o `-nt` do `tp_thumb`. Quem grava a garante:
  `tp_store` apaga a velha e troca a foto sob o flock dela (`.thumb.lock`; se a nova não sai, falta miniatura e o bash a
  gera), `tp_remove` apaga a miniatura primeiro, `photos-to-webp.sh` idem. Escritor NOVO de `photo.*` passa pelo
  `tp_store`/`tp_remove` (teste: `smoke-animeitor.sh`, com `convert` que falha só no 320x320). Cache: URL com `v` =
  `immutable` (o **`logo_v`** do `/contest/teams` = mtime do `logo.png` em ms, que o placar e o painel Times põem na
  URL; a galeria do telão manda o mtime da foto e da música); sem `v` = o cache de sempre (brasão 10 min, miniatura
  1 dia, foto e música 1 min — o telão externo busca as duas sem `v`) + ETag; os handlers bash respondem o mesmo
  cabeçalho. ⚠ A TRAVA DE SEDE
  não se repete no nginx (`run/site-lock` é 700 de propósito): um IP preso baixa brasão/foto de outro contest pelo site
  principal — é mídia pública; o resto segue barrado. O que cai no bash vai à
  **`@moj_media`**: zona PRÓPRIA `moj_media` de 16 em voo (com site 16 + contest 32 = o pool de 64), sem o breaker do
  contest, com o microcache e o freio do treino. **CORS (08/11/2026, revelação da LATAM):** os 4 blocos e o `@moj_media` mandam `Access-Control-Allow-Origin: *` (`always`) e o padrão/bash expõem `X-MOJ-Photo`/`X-MOJ-Music` — o Animeitor lê a mídia no NAVEGADOR com `crossOrigin`/fetch (a `<img>` comum não precisa; a mídia nunca levou o cabeçalho e a revelação quebrou com "erro de CORS"); a API comum segue sem CORS. Mudou um desses templates ⇒ reinstalar o nginx no deploy (e rodar os
  smokes de nginx NO SERVIDOR: lá os `include /etc/nginx/moj-*` casam arquivos reais). Testes:
  `smoke-team-media-nginx.sh` (nginx de teste com o snippet e o bloco REAIS; `fastcgi_pass` vira um eco da rota),
  `smoke-contest-teams.sh` (`logo_v`), `smoke-score-flag-title.js.sh` (a URL), `smoke-animeitor.sh` (a miniatura).
  **O `/contest/teams` É CACHEADO POR ASSINATURA** (05/11/2026, véspera da LATAM: 168 ms com 625 contas, 363 ms com
  2.331, e toda carga do placar o pede): o `find` de sempre (login, arquivo, mtime e TAMANHO de cada
  `account.json`/foto/brasão) + o `CH_JSON` + o `CH_WANT` viram um md5; igual ao `var/teams-cache/v<visão>.sig` = serve o
  `.json` guardado. NÃO serve o `.score-dirty` (muda a cada veredicto) nem o mtime do dir da conta (o `metrics.json` é
  gravado por tmp+mv). Regras do resp_cache: a VISÃO vai no nome e na assinatura; o próprio handler e a `lib/cohorts.sh`
  entram por `-nt` (deploy invalida). Montagem sob `{ flock; } 9>lock` (NUNCA `exec {fd}>` — falha de redirect num
  `exec` mata o shell, e o `2>/dev/null` dele vale p/ o resto da requisição). Medido: 168 → 107 ms (625), 363 → 179 ms
  (2.331); o que sobra é o custo fixo da rota + os 4 jq da `lib/cohorts.sh` (~33 ms, antes de qualquer cache). Teste:
  seção "cache por assinatura" do `smoke-contest-teams.sh` (envenena o JSON guardado p/ provar que serve do cache).
- **Calibração/TL — 3 mecanismos de autoria (2026-08-19)**: (1) o `/problems/calib` devolve
  **`sols`** estruturado por host (`[{file,lang,category,verdict,tests:[{name,code,time,tl}]}]`,
  do `.calib-sols.json` do calibreitor via `/judge/calib-report` — que PRESERVA sols/reports
  quando o POST vem sem eles com o MESMO checksum: re-envio de boot/agente velho não apagam;
  o editor web o renderiza no cartão de cada juiz — `solsBlock` em `web/problemas/editar.js`,
  linha por solução com o `expect` do servidor (✓/≈/✗ + "esperado · obtido") + tabela de testes expansível; host sem sols
  cai no fluxo antigo de log/reports);
  (2) **`TLOVERRIDE[<lang>|default]`** no conf do PACOTE = o autor manda no TL — julgamento
  (build-and-test) e TODA exibição usam o efetivo (`tl_store_served` aplica; servidor lê por
  **grep**, `tl_conf_overrides`/`tl_override_apply` em lib/tl-store.sh — conf de autor NUNCA é
  sourced no servidor). **O `TLMOD[<lang>.sum|.mult]` também entra (26/10/2026)**: o juiz soma/multiplica
  por cima da tabela ANTES do override, e o servidor exibia a tabela crua (404 pacotes têm `TLMOD[spim.sum]=1`).
  Regra ÚNICA em jq, `_TL_EFF_DEF` (`tl_eff($cal; $ov; $m)`), usada por `tl_override_apply`/`tl_by_method_json`/
  `tl_store_served`, pelo `calib.sh` (`effof`) e pelo `status.sh` (o `tl_mods` vem carimbado no índice de donos);
  `tl_conf_mods` lê o conf (sem source; só linguagem canônica, sem `default` — o juiz procura
  `TLMOD[$LANGUAGE.sum]`). Cópia LITERAL no mojtools `gen-problem-json.sh`; `smoke-tl-mods.sh` confere a regra
  contra o PRÓPRIO trecho do build-and-test e as duas cópias. Rotas que exibem TL mandam `tl_mods` ao lado do
  `tl_override`. **JUÍZES IDÊNTICOS, MESMO TL (26/10/2026)**: o `register` deriva `hwclass` dos specs
  (`<arch>|<cpu>|<ncpu>|<GiB em blocos de 4>`), o `tl-report` carimba `hosts[h].class` no store, o heartbeat exporta
  `QC_HWCLASS` e o claim (`q_claim`/`q_claim_id`, `_TLCLASS_DEF` no sched-lib, `--slurpfile` do store no MESMO jq
  que carimba o job) manda `tl_class` = o máx da classe; o agente julga pelo maior entre ela e a própria tabela
  (`tl.job` + `MOJ_TLFILE`). O `_SCHED_TLMAX_DEF` do sched-lib é cópia LITERAL do `_TL_MAX_DEF` (o heartbeat não
  carrega o tl-store); `smoke-sched-tlclass.sh` confere. `/problems/calib` mostra `hosts[].class` e `classes[]`;
  `bin/tl-class-backfill.sh` carimba store antigo. **RAIAS DA CALIBRAÇÃO (26/10/2026)**: `upd_claim`/`cmd_claim` dão
  G = min(`CALIB_PAR_MAX`=4, livres ÷ k_slots, maior fase) grupos (`_calib_lanes_v`; 1 com job na fila; soluções
  contadas com `find` — a API não tem glob) e carimbam `par_max`/`par_cap`/`slots = G × k_slots`; o calibreitor
  roda uma solução por grupo (mojtools); `smoke-calib-lanes.sh`. **SIMULAÇÃO E SUGESTÃO DO TL (26/10/2026)**:
  `lib/tl-sim.sh` (`TLSIM_JQ`, composto DEPOIS de `CALX_JQ` e `_TL_EFF_DEF` no MESMO jq do `/problems/calib`;
  `tl_conf_cf` lê o fator, inclusive `"A+B"` = off+cf, a conta do bc do calibreitor — e entre aspas com ESPAÇO,
  `".05 + 1"`: até 08/12/2026 a regex parava no espaço e lia cf 0,05; o `smoke-tl-sim.sh` usa o bc como oráculo) dá `tl_sim` (W servido, linhas
  por cf do MOJ e por r do Kattis com o TL EFETIVO e as soluções que sairiam erradas/não medidas, o intervalo de cf)
  e `tl_suggest` (códigos); com calibração em voo não calcula (`tl_sim_state: calibrating`; ~160 ms no fixture de
  10 juízes × 30 soluções × 100 testes). A web (`renderTlSim`, aba Limites, "aplicar" só preenche os campos) e o
  `moj calib` só mostram. **SALVAR RECALIBRA** (26/10/2026, decisão do Ribas): o save do editor — e o envio de pacote —
  que muda a `version` (pkg_judge_version) de um problema JÁ calibrado (ou com calibração em voo) faz o editor pedir a
  calibração sozinho nos juízes que o tinham calibrado e estão online (nenhum = um juiz livre): `recalibIfOutdated`, que
  compara com o `calib` que o próprio `loadValidation` pós-save buscou (um poll atrasado sobrescreve o LASTCALIB). O
  servidor e a CLI não mudaram (o `problem_commit` segue pedindo só ao virar kattis sem a metade); enunciado e
  `TLMETHOD` não mudam a versão. Teste: `smoke-save-recalib.js.sh`. Testes: `smoke-tl-sim.sh`, `smoke-tl-sim.js.sh`; (3) **test-run** (`/problems/test-run`, `moj testrun`) roda solução
  avulsa no juiz com o contest **sentinela `_testrun`** (id de contest criável começa com
  `[a-z0-9]` — sentinela inatingível), desviado p/ `run/testrun/` no `ingest_result` — nunca
  history. Gate de tudo: `require_problem_edit`. Testes: `smoke-{tl-override,calib-sols,testrun}.sh`.
- **OS DOIS MÉTODOS DE TL (26/10/2026; pedido do Ribas: o do Kattis first class ao lado do MOJ)** — formato em
  `docs/PACOTE.md` §10 "Métodos de TL", motor em `mojtools/tl-methods.sh`. A calibração mede SEMPRE os dois (o mesmo
  dado: o pior tempo AC das good por linguagem) e o conf escolhe (`TLMETHOD=moj|kattis` + `KATTIS_AC_TO_TIME_LIMIT`/
  `KATTIS_TIME_LIMIT_TO_TLE`/`KATTIS_TIME_RESOLUTION`); Kattis POR LINGUAGEM, default = o menor; `TLOVERRIDE` vence os
  dois. **Trocar o método não recalibra**: a linha `TLMETHOD` fica fora dos DOIS carimbos do tl-checksum, então (1) o
  claim põe `tl_method` no job (`sched-lib.sh` `_pkg_tlmethod_v`, um `read` do conf — fora do `.cmeta` de propósito)
  e o agente o repassa ao build-and-test; (2) o store guarda as duas metades por host (`hosts[h].tl`/`tl_kattis`, o
  `/judge/tl-report` saneia os dois) e o método em `.method` (carimbado no tl-report e no `problem_commit`, p/ o
  sumário do Painel); (3) TODO leitor do TL pergunta o método: `tl_store_served` (4º arg, senão o conf, no mesmo
  arquivo do TLOVERRIDE, sem processo: `tl_conf_method_to`), `tl_store_served_for/_hosts` (campo), `calib.sh`,
  `status.sh` (do sumário), `get.sh`/`tl.sh`/`ops/problemtl.sh`, o preflight (store `.method`) e o
  `gen-problem-json.sh` (mojtools). Kattis sem a metade calibrada = `{}`, NUNCA o MOJ no lugar; virar kattis sem
  nenhum juiz com a metade pede UMA calibração completa (`problem_commit` → `cal_request`). O juízo das soluções
  (`lib/calib-expect.sh` `calx(…; $m; $kp)`) escolhe `code` × `code_alt` pela `method` da linha (o juiz julga
  pass/slow/wrong pelos dois na calibração) e aplica as margens do Kattis (`tl_no_margin`, `tle_no_margin`,
  `tle_unmeasured`); linha sem o juízo = `unmeasured` (fora do sumário). O `problem_commit` só marca o sumário velho
  se a VERSÃO do pacote mudou — senão RECALCULA (`calx_summary_write`). O `/judge/calib-report` JUNTA por
  categoria/arquivo na mesma versão. Testes: `smoke-tl-method.sh`, `smoke-calib-expect.sh` (1b), `smoke-sched-width.sh`,
  `smoke-limits-tab.js.sh`, `smoke-sols-expect.js.sh`; mojtools `make test-calib test-kattis`.
- **RELÓGIO DO TL (05/11/2026; pedido do Roberto/Ribas: TL de CPU p/ problema ICPC, a parede como teto maior)** — formato
  em `docs/PACOTE.md` §10 "Relógio do TL", motor no mojtools (`build-and-test.sh`, `test-tl-clock.sh`). `TLCLOCK=wall|cpu`
  (padrão `wall`: nada muda) e `WALLTL=<s>` (mínimo do teto de parede) no conf. É o CONTRÁRIO do `TLMETHOD`: as duas
  linhas ficam DENTRO do `tl_checksum` (o W medido muda de natureza ⇒ trocar recalibra), então NADA vai no job — o juiz
  lê o conf do próprio cache — e o servidor só EXIBE: `tl_conf_clock_to <var> <var-walltl> <pkg>` (`lib/tl-store.sh`,
  nameref, sem source, última linha vence; `WALLTL` só em forma de número JSON — vai por `--argjson`) em
  `problems/{get,tl,calib}` e `ops/problemtl`; `tl_clock` do índice de donos (`gen-problem-owners.sh`) no
  `problems/status`; `tl_clock`/`wall_tl` do json servível (`gen-problem-json.sh`) no `/treino/problem` e no
  `/contest/problems` (no MESMO jq do `has_samples` — rota de contest não abre pacote). Aluno: selo "tempo de CPU" com a
  explicação do teto (`web/shared/tl-clock.js`, fonte única do treino e do contest; a frase é a mesma do `tl_cpu` do
  `_doc_t`); folha de TL da prova: † no problema + nota (`_doc_tl_matrix` lê o `tl_clock` do json do banco). Editor:
  `cf_tlclock`/`cf_walltl` na aba Limites (`CF_SEL` agora leva `[id, chave, default, valores, topo?]` — só o TLMETHOD
  vai ao topo) e aviso de `cpu` + `CPUNEEDED>1` (o `validate-problem.sh` reprova, `conf_tlclock_sane`). Painel: pílula
  "CPU"; Central: item informativo `tl_clock` (ok, nunca aviso — é escolha do autor). **Morte pela PAREDE** (o `wall: true`
  que o calibreitor põe no teste do `sols`): o tempo é o CPU, que pode ficar abaixo do TL — a simulação (`tl-sim.sh`,
  `wk` = o menor `tl` com que um teste morreu pela parede) o conta como TLE certo em todo TL ≤ wk e "não medido" acima, e
  o juízo do Kattis (`calx`, `$wallk`) como lento de verdade; o editor (`testsTable`) e o `moj calib` marcam "parede".
  Sem isso a `slow` que dorme dava "nenhum fator serve" (achado no E2E de 05/11/2026). Testes: `smoke-tl-clock.sh`,
  `smoke-limits-tab.js.sh`, `smoke-preflight.sh`, `smoke-statement-langs.sh` (o `/contest/problems`).
- **TL ÚNICO (05/11/2026; pedido do Roberto p/ a LATAM)** — formato em `docs/PACOTE.md` §10 "TL único", motor no mojtools
  (`tl_unify_table`). `TLUNIFIED=y` no conf = o mesmo TL em toda linguagem = o MÁX da tabela do método (as fórmulas
  crescem com o W; a tabela dos juízes segue por linguagem). No servidor é UM ponto: `tl_conf_mods` leva `unified: true`
  e o `tl_eff` (`_TL_EFF_DEF`, def `tl_unify`) unifica o calibrado ANTES do TLMOD/override — todo leitor (served, rotas,
  `effof`, `tls_eff`, folha de TL) herda; os consumidores do `tl_mods` só leem `.sum`/`.mult`. O índice de donos leva
  `tl_unified` (e o `unified` no `tl_mods`, p/ o `status.sh`); o json servível leva `tl_unified` (o `/contest/problems`
  lê no MESMO jq do `tl_clock`). Simulação: com `$m.unified` o W de cada solução é o máx W (`tls_cfint`). Aluno: UM chip
  "todas as linguagens" só quando todos os valores são iguais (ajuste por linguagem desfaz a igualdade e volta aos chips
  de sempre). Editor `cf_tlunified` (`CF_YN`, padrão n); Painel pílula "TL único". DENTRO do tl-checksum (ligar
  recalibra). Testes: `smoke-tl-unified.sh`, `smoke-tl-sim.sh`, `smoke-tl-mods.sh` (a cópia literal),
  `smoke-limits-tab.js.sh`, `smoke-statement-langs.sh`.
- **CALIBRAÇÃO INCREMENTAL (10/11/2026; pedido do Ribas: "aproveitar resultados que já tinham calculado", OPT-IN,
  desligado por padrão, sempre dá p/ rodar tudo)**: `/problems/request-calibration {reuse:true}` → o update/comando leva
  `reuse` (`cal_request` 4º arg, `cmd_request` 5º = objeto extra; o extra nunca sobrescreve os campos próprios) → o
  agente roda o calibreitor com `MOJ_CALIB_REUSE=1` e o memo por solução do juiz (`<cache>/<id>/calib-memo`, mojtools)
  só roda o que mudou. Dedup: "rodar tudo" vence (`_req_drop_reuse`); no pedido DIRIGIDO a busca, a troca e a criação rodam sob a trava do host, a do `cmd_claim` (`cmd_calibrate_request`, sched-lib): fora dela o juiz podia levar a ♻ entre a busca e a troca. Web: ☐ ♻ em "Validação & calibração" (vale p/
  os botões, o "Calibrar" e o recalibrar do Salvar; lembrado no localStorage), selo "♻ reaproveitado" na solução
  (`sols[].reused_at`, que o `/judge/calib-report` agora passa — junto com o `tests[].wall`, que a projeção fechada
  DESCARTAVA desde o TLCLOCK=cpu: a simulação só via a morte pela parede no teste, que grava o arquivo do host direto).
  CLI `moj calibrate --reuse`. Testes: `smoke-calib-queue.sh`, `smoke-calib-expect.sh`, `smoke-save-recalib.js.sh`;
  mojtools `test-calib-memo.sh`, judge `test/agent.sh`, moj-cli `test/calibrate-reuse.sh`.
- **LOCKS do store de TL e da calibração (26/10/2026)**: todo ler-e-regravar de `run/tl/<id>.json` passa por
  `_tl_locked <id>` (`lib/tl-store.sh`: `run/tl/<id>.lock`, `flock -w 10`, rc 75 ⇒ o tl-report responde 500) — dois
  juízes reportando juntos perdiam a entrada de um (o último `mv` vencia); o sumário das soluções por `_calx_locked`
  (`run/calib-sum/<id>.lock`) e o `/judge/calib-report` segura `run/calib/<id>/.lock` a requisição inteira (409
  `busy`). Ordem: dir da calibração → calib-sum → sumário agregado; e o id do TL → sumário. O carimbo fresco
  (`_tl_fresh_edit`) não grava sem o lock. Teste: `smoke-tl-store-lock.sh` (20 juízes concorrentes).
- **ESTADO DE RUNTIME DO PROBLEMA SEGUE O ID (26/10/2026)**: delete e move passam pelas funções únicas —
  `tl_state_drop/move` (`lib/tl-store.sh`: store de TL + memos `.cks/.pkv`, validação, chaves dos sumários via
  `_summary_drop`, carimbo fresco; o move REESCREVE o `.id` de dentro — o rebuild a frio chaveia por ele),
  `calib_state_drop/move` (`lib/calib-expect.sh`: `run/calib/<id>/` sob o lock dele; o move refaz o sumário das
  soluções no id novo) e `sched_calib_drop <id> [inprogress]` (sched-lib: a fila de calibração; o `/ops/calib-cancel`
  é a mesma função). Report de juiz de problema que não existe mais = **404 `problem_gone`** antes de qualquer
  escrita (`tl-report`/`calib-report`, e de novo sob o lock: `tl_store_record` rc 3). Estado órfão de antes:
  `server/bin/problem-state-sweep.sh [--apply]`. ⚠ API roda `noglob`: o `rm "$rdir"/*.html` do calib-report nunca
  apagou nada — `find -delete`. Estado novo por id ⇒ entra nessas funções. Testes: `smoke-problem-state.sh`,
  `smoke-judge-gone.sh`.
- **O `conf` e o `tl` do PACOTE nunca são `source`ados no servidor** (incidente de 26/10/2026): o `kattis/sidecar.sh`
  (create/edit/upload) e o fallback do `gen-problem-json.sh` faziam — um `X=$(…)` no conf do autor executava código
  na API. Hoje é tudo regex (mojtools `kt_conf_json`, `tl_conf_*` aqui); teste: mojtools `make test-no-source`.
- **"PRONTO" = pacote × calibração × soluções × entradas × issues** (relato do Arthur Botelho,
  22/09/2026: "validado" seguia verde com solução de veredicto errado). "Validado" era só a conferência
  ESTÁTICA do `validate-problem.sh` — virou **Pacote** nas telas e na CLI. O juízo "cada solução fez o que
  a categoria pede?" é do SERVIDOR: **`lib/calib-expect.sh`** (`CALX_JQ`: `calx` por solução pelos
  códigos de CADA teste contra o TL **efetivo**, `calx_sum` por problema, `calx_val` do validador de
  entrada). O `/problems/calib` serve `expect` + `summary` + `hosts[].validator`; o `/judge/calib-report`
  grava `run/calib-sum/<id>.json` + o mapa `run/calib-summary.json` (upsert por evento, rebuild a frio
  sem abrir pacote); o **`problem_commit` marca o sumário velho** (`calx_mark_stale`) quando o commit
  toca `sols/ tests/ scripts/ conf` (`git status --porcelain`, só p/ quem tem sumário); delete/move
  chamam `calx_drop`. O `/problems/status` devolve `sols`, `inputs`, `pending` (códigos) e `ready`, e
  aceita `?id=`. Web: `web/problemas/readiness.js` só TRADUZ os códigos (o `solOk` do editor saiu — ele
  lia a string do veredicto); publicar com pendência pede confirmação (editor, Painel e `moj public on`),
  nada bloqueia (decisão do Ribas). ⚠ O jq mora em variável: rode `smoke-calib-expect.sh` também com o
  jq 1.7. Testes: `smoke-calib-expect.sh`, `smoke-sols-expect.js.sh`.
  **Tolerância (drift)**: o `over_tl` compara com TL efetivo + tolerância do conf (`calx_drift`, grep de
  `TLMOD[<lang>.drift]` › `TLMOD[default.drift]`) — a MESMA conta do `mojtools/build-and-test.sh`; mexeu
  numa, mexa na outra. Na tabela de testes do editor (`testsTable`) e no `report.html`, teste aceito acima
  do TL = amarelo (relato do Daniel Saad, 24/09: saía vermelho, a cor do WA).
  **FOLGA DO TL (10/11/2026; bancada de 06–07/11: vizinhos pesados em memória inflam o tempo em até ~1,6×)**: o
  sumário leva `margin` = `calx_margin` (por linguagem, TL efetivo ÷ o pior tempo AC das good ACEITAS, máx entre os
  juízes da versão atual; o PIOR caso `{min, lang, w, tl}` ou null). A Central (`preflight` item `tl_margin`) lê
  `run/calib-sum/<id>.json` dos problemas da prova (sem abrir pacote; `stale` não conta) e avisa abaixo de
  `TL_MARGIN_MIN` (1,6; env). A outra metade é o rerun do TLE perto do TL (mojtools `TLERERUN_BAND`). Sumário antigo
  ganha a margem na próxima calibração ou com `bin/calib-summary-rebuild.sh --apply` (deploy). Testes:
  `smoke-calib-expect.sh` (1c), `smoke-preflight.sh`.
  **Issues por problema** (`lib/problem-issues.sh` + `/problems/issues`, aba 🐞 do editor =
  `web/problemas/issues.js`, `moj issues`): loja FORA do pacote em `contests/treino/var/problem-issues/
  <org>/<prob>.json` (dentro do repo a issue mudaria o `pkg_rev` e daria 409 à toa, sumiria no upload e
  iria ao juiz); sumário `problem-issues-summary.json` p/ o Painel; gate `require_problem_edit` (404 igual
  ao de inexistente); move/delete chamam `pi_move`/`pi_drop`. O `by` é texto histórico e NÃO entra na
  cascata de rename (não concede acesso — como o autor de um commit). Texto do usuário só por arquivo no
  jq; na tela, `textContent`. Testes: `smoke-problem-issues.sh`, `smoke-issues-panel.js.sh`.
  **Validador de ENTRADA** (`scripts/validator.cpp`, testlib): quem roda é o juiz, na calibração completa
  (`mojtools/testlib/validator-run.sh`); a linha `category:"validator"` chega no `sols` do calib-report (o
  agente não mudou) e o `calib-expect.sh` a separa (`hosts[].validator`, `summary.validator`, `inputs` do
  status). No editor, `slotOfPath('validator.cpp')` = `validator` (compõe com todos os slots; sem isso
  caía em `run` e dava falso conflito com submissão de função). `.validator-cache/` fica fora do git do
  pacote (`problem_commit`) e do `moj upload`.
- **ESCALONADOR POR LARGURA (`CPUNEEDED`/`SAMENUMA`/testes em paralelo, 24/09/2026)** —
  `server/judge-gw/sched-lib.sh` + `handlers/judge/{heartbeat,register,decline}.sh`; doc
  completa em `judge-gw/PULL.md` ("Largura k"). Os juízes oficiais são slots de 1 CPU; um job de
  `CPUNEEDED=k` ocupa `k_slots = ceil(k/slot_cpus)` do MESMO juiz. O `conf` do pacote é lido por
  REGEX (`sched_pkg_par`; nunca sourced) e memoizado no sidecar `.cmeta` **v2** (12 campos; v1 é
  reescrito; e REFEITO quando o `conf` do pacote é mais novo que ele — `_cmeta_load`, a leitura única dos
  três leitores: sem isso corrigir o pacote não destravava o job já na fila). `q_claim` é por largura:
  `k_slots ≤ livres`, `SAMENUMA` ⇒ `≤ max_free_group`; não cabe ⇒ pula (backfill). **MEMÓRIA É
  LARGURA** (`_eff_width`, 30/09/2026): o job cujo `max(600, MEMLIMITMB+64)` não cabe na fatia de
  `k_slots` slots (`(mem−4 GB)×k_slots/total_slots`) leva os slots que o comportam e o `test_cpus` sobe
  junto (é por ele que o agente reserva — o judge não mudou); nem a máquina INTEIRA ⇒ pula, e o
  `infeasible_sweep` fecha com Judge Error em `INFEASIBLE_AFTER` dizendo o MEMLIMITMB e o teto do maior
  juiz. O job reivindicado leva também `cpu_needed` (o CPUNEEDED; só p/ as TELAS). O painel Máquinas e o
  `moj judges show` escrevem a largura por extenso — `N slots = P testes por vez × K slots por teste (C
  CPUs…)` (JQ_JOB_WIDTH no moj-cli) — e o `show` diz a POLÍTICA GERAL de testes em paralelo: "[4 slots, 4
  cpu/teste]" parecia 4 testes em paralelo e era 1 teste com 4 CPUs juntas, com a política `"*"` OFF
  (relato de 30/09/2026). Antes o job de memória impossível ficava na fila PARA SEMPRE (10 submissões de uma lista, 15
  problemas com `MEMLIMITMB=262144` digitado em KB, incidente de 30/09/2026). Env `QC_*` do heartbeat (slot_cpus, max_free_group,
  total/mem, política) — juiz LEGADO (beat sem `slot_cpus`) só k=1 e sem campos novos. `par_max`
  (testes em paralelo) SÓ com política `"*".parallel=auto` (judges-config; fora do `cfg_hash`),
  fila vazia e nada pulado por porta de tempo/largura: sobra além do colchão, rodízio, teto
  `min(MAXPARALLELTESTS, parallel_max)` e `share_max×total`. **HOLD** (`run/hold/<host>.json`)
  segura um juiz p/ o largo faminto (1 por juiz; 1 global com `020-prova` não vazia; TTL 600 s);
  **decline** (`/judge/decline`) devolve o que o agente não alocou (epoch novo, backoff 60 s, 3ª =
  Judge Error); job largo sem juiz capaz há 120 s = Judge Error pelo spool (`sched_spool_judge_error`,
  host `scheduler`). `upd_claim`/`cmd_claim` também são por largura (calibração = k_slots, P=1).
  ⚠ A ordem dos campos do cmeta é `…m\x01memmb\x01enq\x01decl` — os TRÊS leitores (`q_claim`,
  `_wide_jobs`, `q_claim_id`) fazem o mesmo `read`; o smoke pegou um `enq`/`memmb` trocado que
  fazia toda regra de memória comparar com o epoch. Testes: `smoke-sched-width.sh` (68),
  `smoke-judge-config.sh` (rode também com o jq 1.7).
- **Contrato do resultado do juiz**: além do `verdict` de display (com o score embutido, ex.
  `Accepted,100p` — gerado por `mojtools/build-and-test.sh`; com grupos,
  `Time Limit Exceeded,30p. Pontos | 30 | 0 | quantitativos …`: o prefixo é o veredicto do PIOR teste,
  nunca mais o `Wrong,<n>p` fixo de antes de 24/09/2026, e pacote quebrado é `Judge Error,0p. …` — o
  aluno lê esse prefixo pelo `canon_team`, então prefixo e `verdict_canon` andam juntos; contrato preso
  em `smoke-verdict-scored.sh`), o JSON traz **`verdict_canon`**
  (canônico, **sem** score) + `score/score_max/score_kind/correct/total_tests` +
  **`groups`** (subtarefas: `[{earned,max},…]` na ordem do `tests/score`, quando o problema
  pontua por grupos; ausente = sem grupos). Fonte única = `report.env` do mojtools (os dois
  backends, juiz real e `judge-gw` dev, o repassam). O daemon **casa o auto-veredicto pelo
  `verdict_canon`** (não pela string com score) e persiste os campos em `results/<id>.json`,
  servidos por `/submission/summary`. **Política de exibição (fonte única `lib/verdict.sh`)**:
  o competidor recebe **SEMPRE o veredicto canônico** nos endpoints de history (todos os
  modos; pendentes/strings desconhecidas intactos, ` (Ignored)` preservado) e o **detalhe**
  sai só pelo summary, **redigido por modo** (`verdict_detail_level`): treino/lista = tudo
  (resumo de testes); obi/heurístico/outro = score/grupos/heur sem correct/total; icpc/
  ausente = só o canônico (nem o dono vê score). Juiz/admin seguem vendo a string crua
  (allsubmissions/review). **SHOWLOG efetivo (`showlog_effective`, mesma lib)**: o `report.html`
  expõe input+diff de TODOS os testes, então o gate do log/summary usa o valor EFETIVO —
  `SHOWLOG` explícito no conf manda; **ausente = OCULTO em modo icpc** (anti-vazamento de prova)
  e visível nos demais modos. Religar em icpc = o settings POST grava `SHOWLOG=1` explícito.
- **Regra do veredicto** (`VERDICT_RULE=first` no conf do contest, 09/11/2026; Central › Regras, campo `verdict_rule`
  do `/contest/admin/settings`, `moj-contest settings set verdict_rule=`): `first` = o do 1º teste que falhou (exemplos
  primeiro, depois o nome natural) · ausente/`worst` = o do teste mais grave (o de sempre; treino nunca muda). Contest
  NOVO do modo icpc nasce `first` (`cc_settings_conf_lines`: só `verdict_rule:"worst"` explícito não grava; nos outros modos só `"first"` explícito grava — com STOPWHEN a ordem muda a nota); o export leva sempre a
  regra (duplicate de antigo continua `worst`). Vai no JOB ao enfileirar (`intake_enqueue` e o gêmeo `spool-drain.py`;
  rejulgamento passa pelo mesmo intake) → agente (`MOJ_VERDICT_RULE`) → mojtools `build-and-test.sh`. A info sheet diz a
  regra (`{{VERDICT_RULE}}`), e o preflight `stop_first` muda o porquê. Teste: `smoke-verdict-rule.sh` (+ deprio, preflight).
- **Veredicto manual** (`MANUAL_VERDICT`, opt-in): o **daemon** (`daemons/judged.sh`) SEGURA o
  veredicto computado (grava `contests/<c>/review/<id>.json`, history fica provisório) SÓ p/ o que
  `auto-verdicts.json` manda p/ revisão — regra **OPT-OUT** desde 25/09/2026 (`lib/review-rules.sh`, fonte
  única de daemon+API; **espelhada em Python no `ingest-drain.py`** — mexeu numa, mexa na outra, o
  `smoke-review-rules.sh` compara caso a caso): grade problema × classe + exceções por linguagem, casada
  pelo **canônico**; sem arquivo = tudo automático; ilegível = tudo em revisão; o v1 (opt-in) vale até
  ser salvo de novo; tela "🔎 O que vai para revisão" com "liberar" os retidos que a regra nova solta; **erros
  de juiz também são segurados** (o competidor só vê `Not Answered Yet`); **N `.judge` decidem** —
  N = `REVIEW_JUDGES` do conf (1..5, default 2; settings `review_judges`; `rv_quorum` em
  `lib/review.sh` — N votos unânimes liberam, divergência = conflito p/ o chief)
  (`handlers/contest/review/*` + `lib/review.sh`, flock + TTL), e o veredicto vai ao aluno pelo
  **escritor único** via o consumidor `setverdict` do daemon. **Opções com 3 campos (2026-09-14)**:
  `final-verdicts.json` = `[{label, verdict, team}]` — `verdict` é a CLASSE (uma das 6 de
  `VERDICT_CLASSES`, `verdict_class_ok`), `team` o texto que o time vê; `rv_canon_verdict` devolve
  `classe¦team` e é isso que vai ao history. Regra de leitura em `lib/verdict.sh`: `canon`/`vcanon`
  tiram o `¦…` ANTES de classificar (placar, metrics, stats, webcast, panorama, matriz auto);
  `canon_team`/`vteam` devolvem o texto (history do time, summary, runs do relatório). Consumidor
  novo de veredicto = decide em qual dos dois lados está. ⚠ O awk de `canon_team` corta com
  `substr(v, t + length("¦"))` — a imagem roda em locale C (gawk em BYTES, `¦` tem 2 bytes) e o
  `t+1` deixava um `\xA6` solto na frente do texto do time; o `smoke-contest-review.sh` só pega
  isso rodado com `LC_ALL=C` (revisão de 15/09). O balão (`pr_reconcile_balloons`) decide pela
  CLASSE (`Accepted*` depois de cortar o `¦…`), nunca por `*Accepted*` na string crua.
  ⚠ **A FILA SE LÊ NUMA PASSADA** (`rv_scan` em `lib/review.sh`, 25/09/2026): rota que percorre `review/*.json`
  usa o `rv_scan <dir> <filtro> [args]` — um jq só, com fallback arquivo a arquivo se um arquivo estiver
  corrompido (e aí AVISA no error.log: `rv_scan: ilegível: <arquivo>` — a fila fica no caminho lento até
  alguém consertar). NUNCA um jq (ou `$(…)`) por arquivo dentro de laço: na XIV Maratona UnB o `review/list`
  levava 1,13 s por chamada com 81 arquivos (~63% de um núcleo só nele, crescendo a prova inteira) e o
  `review/conflicts` (o alerta do chefe, a cada 8–12 s por aba) 0,8 s; com o rv_scan, 0,06 s e 0,04 s (81) e
  0,11 s e 0,05 s (500), saída idêntica. Guarda no `smoke-contest-review.sh` (nº de jq por chamada).
  `set-verdict` legado só aceita label/classe
  da lista, e aponta UMA submissão pelo `id` (16/11/2026: a página Avaliar mandava só usuário+problema, o handler
  inventava um id e respondia `queued`, e o daemon descartava o pedido — "submissão não achada" — desde o corte do
  store de 04/07; hoje a rota confere a submissão antes de responder: 404/422/409 `submission_pending`; teste de ponta a
  ponta, com o daemon, em `smoke-set-verdict.sh`). Teste: `smoke-contest-review.sh`. O **voto é permanente e libera o juiz**
  (pega outra na hora); o **alerta é global** (ver "Alerta da organização" abaixo); o painel **Operação › Situação** traz estatística por juiz
  (`review/stats`, derivada do `admin-audit.log`). **Watch do spool = `inotifywait -m`
  PERSISTENTE (coproc) + `read -t`** (03/09/2026): nunca volte ao `inotifywait` de um evento por
  giro — o `.in.*` do escritor atômico acordava o laço e o `mv` caía no buraco do rearme (~15 %
  das submissões/results esperavam o re-drain de 30 s: piso de 30 s no veredicto). Não feche fd de
  coproc com `exec {var}>&-` (redirect que falha num `exec` encerra o shell em silêncio) e trate
  `INW_PID` como `${INW_PID:-}` (o bash o apaga ao colher o coproc). Smoke: `smoke-judged-watch.sh`
  (inotifywait falso no PATH). **Mexeu no `judged.sh` → reinicie o
  daemon** (mantendo `INTAKE_MODE`/`JUDGE_BACKEND`); handlers/score são frescos por requisição.
- **SHARDS do escritor (`JUDGED_SHARDS=K`, default 1)**: o judged particiona em K workers por
  `hash(login) % K` (`lib/spool-shard.sh` — a MESMA lib nos handlers e no daemon), porque o
  escritor único é POR USUÁRIO, não por instância (teto serial ~820 veredictos/min ⇒ ~K×820,
  medido na bancada: K=8 dá 10.894/min no ingest isolado). Shard 0 = raiz do spool (K=1 =
  comportamento de sempre, zero subdir); k>0 = `spool/submissions/s<k>/`. Produtor que SABE o
  login grava no shard do dono (`spool_shard_dir`); o resto cai na raiz e o worker 0 roteia.
  ⚠ **API e daemon precisam do MESMO `JUDGED_SHARDS` no env dos DOIS containers** (mismatch não
  perde nada: roteador + sweep de órfãos cobrem, mas mede/roda pior). Leitor novo de spool varre
  raiz **e** `s*/` (a lista dos atuais está no cabeçalho da lib). Teste: `smoke-judged-shard.sh`.
- **Liveness do daemon = `daemon_judged_alive()` (`lib/common.sh`), NUNCA `pgrep` direto.** Em
  produção a API (`moj-api`) e o daemon (`moj-judged`) são containers **separados**: o `pgrep` da API
  jamais vê o processo. O daemon bate um heartbeat em `run/judged.alive` (volume compartilhado) e o
  helper aceita processo local **ou** heartbeat fresco (TTL 120s). Voltar ao `pgrep` = painel dizendo
  "daemon caído" com ele vivo + alertas de `lib/alerts.sh` disparando p/ sempre.
- **Log de ATIVIDADE do treino** (`activity_log` em lib/common.sh): eventos de LEITURA
  (`problem-view`/`log-view`/`source-download`) em `var/activity-YYYY-MM.log` (TSV com ip;
  rotação MENSAL pelo nome; separado do admin-audit, que é dominado por tl-report). O feed
  `GET /treino/admin/activity-log` (aba 📜 Atividade) unifica 6 fontes + `format=csv`.
  **Evento novo de leitura ⇒ instrumente com `activity_log`** (login/submit/verdict já são
  deriváveis de access.log/history/results — não duplique). Leituras da AUTORIA (28/10/2026): `pkg-source`, `pkg-test`,
  `pkg-diff`, `calib-report-view`, `testrun-report-view` (download/export já iam ao admin-audit); evento novo ganha
  rótulo pt/en/es no `RACT` de `web/treino/admin/admin.js`. `audit_log`/`activity_log` de sessão de OUTRO contest
  terminam em ` sess=<contest>` (4/5 colunas de sempre): o login sozinho não separa o `<criador>.admin` de cada
  contest. Trilhas e retenção: `docs/ADMIN.md` §12.
- **Escrita do competidor fora da submissão (backup, clarification) segue a JANELA do `/submit`**
  (`competitor_write_guard` em `lib/contest-gate.sh`, 2026-09-15): time/`.mon` só durante a prova
  (403 `contest_not_started`/`contest_ended`, fim efetivo da sessão), `.staff`/`.cstaff`/`.animeitor`
  nunca (403 `role_forbidden`), admin/juiz/chefe sempre. Rota nova de escrita do competidor chama
  a guarda. Leitura (listar/baixar backup, ler clarifications) segue livre. Testes:
  `smoke-contest-backup.sh`, seção "janela" do `smoke-contest-clar.sh`.
- **OBSERVAÇÃO NO BACKUP (16/12/2026; pedido de competidores)**: o POST do `/contest/backup` aceita `note`, UMA linha
  como a mensagem de um commit. O servidor troca controle e marcas de direção (`\u202e`…) por espaço, apara e CORTA em
  120 caracteres (nunca recusa — o arquivo é o que importa); vai só no `.meta` (ausente quando vazia) e o audit leva
  `note=1`, nunca o texto. O NOME do arquivo também tem teto (120, mantém a extensão: o ZIP o usa como nome de
  arquivo, NAME_MAX 255) e a LISTA do competidor sai por `ok_json_slurp` (com a observação, 400 envios passam de
  128 KiB; o teste roda com `JQ_SAFE=0`). Telas (texto SEMPRE como text node): o competidor vê a observação como título da linha e o
  arquivo embaixo (`backup.js`); o admin, numa coluna, e o `q` do `admin/backups` casa nome OU observação. O ZIP do
  admin numera pela HORA de envio (antes, pela ordem do id, aleatória) e leva `000_observacoes.txt` no `LOCALE`
  (`notes`/`observaciones`). Não é editável depois (como um commit). Testes: `smoke-contest-backup.sh` (seções
  observação/admin/ZIP), `smoke-backup-note.js.sh` (a página). Empate no MESMO segundo no ZIP = a hora de gravação
  do `.meta` (um `find -printf`), depois o id. CLI: `moj-comp backup ls|put -m|get|rm` (moj-cli `test/comp-backup.sh`).
- **ALERTA DA ORGANIZAÇÃO em qualquer página** (`web/shared/staff-alert.js` + `GET /contest/staff-alerts`, 03/10/2026;
  pedido do juiz-chefe do TCP 2026): faixa no topo + som + `(N)` no título p/ clarification sem resposta
  (juiz/chefe/admin/`.mon`), voto pendente do PRÓPRIO login (juiz/chefe/admin, só com `MANUAL_VERDICT=1`) e conflito
  (chefe/admin). Ligado pelo `auth.status` (como o antigo alerta de conflito — `chief-alert.js` é só um apelido);
  `status(c, {alerts:false})`/`initContestShell(c, {alerts:false})` p/ página PROJETADA (revelação, Animeitor, janela
  de editor); treino nunca. **Custo**: UMA aba por navegador consulta (líder por Web Locks; as outras recebem por
  BroadcastChannel; sem os dois, cada aba pola sozinha), 8–12 s com alguma aba visível e 30–40 s com todas ocultas;
  401/403 PARA o poll. A rota só devolve contagens (nenhum login: o anonimato do review/list vale) e tem espelho no
  porteiro (`r_staff_alerts`, zero fork; declina papel de conta só da fonte — o `_shared_role_ok` é do bash) —
  mexeu numa, mexa na outra: `smoke-staff-alerts.sh` compara as duas papel a papel. Som: o navegador só toca depois
  de um gesto na página (o banner mostra "🔇 ativar som"); mudo por contest no localStorage; lembrete a cada 2 min
  enquanto houver pendência; notificação do sistema opt-in, só quando nenhuma aba está visível; toca UMA vez por
  navegador (a aba visível, ou a líder). Ação que muda a pendência (responder/reservar/votar) chama
  `pokeStaffAlert()`. Teste da tela: `smoke-staff-alert.js.sh` (inclui duas abas). Ligar no nginx:
  `molde-route.sh add contest/staff-alerts`.
- Clarifications: o **asker é anônimo** p/ `.judge`/`.mon` (handler corta `.login`); o
  **juiz-chefe/admin veem `login` + `asker_name`** (mapa login→fullname em UMA varredura, por
  `--slurpfile`; 2026-09-14) e o relatório público segue anônimo. Responder exige **reserva**
  (`clarification-claim`): ninguém reserva por cima (409, chefe incluso); `release` de reserva
  alheia só com `force:true` + chefe/admin (audit `forced_from`) — o "pegar sem querer" do chefe
  era o release silencioso. Aviso oficial = `answer` obrigatório + `question` (assunto) opcional.
  A página (`web/contest/clarification/`) separa abertas × respondidas, atualiza EM LUGAR a cada
  30 s (cartão por id, adia se há resposta sendo digitada) e usa `white-space:pre-wrap` — o
  relatório (`report-gen.sh`) já preservava a quebra de linha. Sempre auditar (`audit_log_to`)
  toda ação de juiz/chefe. **Respostas prontas** (09/11/2026, Roberto): `/contest/clarification-canned` (lista em
  `clarification-canned.json`; sem ela, as 4 do ICPC no `LOCALE`; edita admin/chefe) e botões no editor de resposta
  que respondem em PRIVADO pelo `clarification-answer` de sempre. Teste: `smoke-contest-clar.sh`.
- **FIRST-TO-SOLVE SÓ COM CERTEZA** (2026-08-25), no placar E no balão. O `*` do ICPC era o mínimo
  puro dos `first_ac_epoch` e ignorava run pendente: nascia no time errado e MIGRAVA quando o AC
  mais antigo era julgado. Hoje o `updatescore-icpc.sh` retira a estrela do problema enquanto
  existir run **não julgada** mais antiga que o melhor AC (`PENDMIN <= FTSMIN`) — ela aparece uma
  vez, no dono certo. O dado é o **`pending_min_epoch`** do `metrics.json` (10ª coluna do
  `sc_cells`), com TRÊS estados: `N>0` epoch · `0` nulo (na visão congelada é legítimo: pendente
  pós-freeze não segura estrela pré-freeze) · `-1` ausente ⇒ desconhecido, e o consumidor é
  conservador. O `build.sh` recomputa metrics em massa quando a `lib/users.sh` é mais nova que o
  `.metrics-stamp`, senão um deploy apagaria a estrela de todo mundo até o próximo veredicto.
  O **balão** faz a mesma pergunta POR SEDE e, por ser FÍSICO, **espera** em vez de se corrigir
  (ver abaixo). Testes: `smoke-score-fts.sh`, `smoke-balloon-first.sh`; doc: `docs/SCOREBOARD.md`.
- **Balão** (`.staff`): tarefa **automática** na 1ª solução (`Accepted`) de cada (time, problema),
  na MESMA fila do `.staff` (campo `kind:"balloon"` no `print-requests/<id>.json`, sem `.src`). Gerada
  **preguiçosamente** por `pr_reconcile_balloons` (em `lib/print.sh`) ao carregar `staff/queue` — lê o
  veredicto **final** do history do **store por-usuário** (`emit_history_stream` sobre
  `users/<login>/history`; vale auto+manual), dedup por id determinístico, gateado pelo mtime de
  **`var/.score-dirty`**, **sem mudar o daemon**. Folha via `pr_build_balloon` (cor por `balloons.json`/default ICPC + tabela
  hex→nome). Escopo por `staff_can_see`; auditar `balloon-*`. Balão **não** vai p/ a lista do aluno.
  **A FILA SÓ DISPARA O RECONCILE** (`pr_reconcile_balloons_bg`, 15/10/2026, ensaio de 800 times): ele rodava DENTRO
  da consulta do staff que caísse na hora (p95 da fila 0,5 → 1,5 s com 746 tarefas); agora vai destacado (setsid,
  um disparo por janela de 5 s no `.balloon-kick`, módulo desligado anda o carimbo na própria consulta, stderr do filho
  em `run/balloon-reconcile.err` — destacado, erro de reconcile não chega mais ao error.log do nginx) e o balão
  novo aparece na consulta seguinte — no modo impressão automática, até um ciclo (8–12 s) depois (decisão do Ribas).
  Relatório, publicação e rodadas seguem chamando o `pr_reconcile_balloons` síncrono. E ele é em LOTE: ids num
  python (o id — `bln` + 20 hex do md5 de `<c><login><problema>` — NUNCA muda: id novo duplicaria balão já criado),
  as contas das tarefas num jq (a precedência é a do `pr_resolve_team`/`pr_resolve_univ`/`user_fullname`, que o
  pedido de impressão segue usando — mexeu numa, mexa na outra), um bloco de `seq` (`pr_next_seq_block`), e o mapa
  "primeiro da sede" só das SEDES dos candidatos. 60 balões novos: 2,65 → 0,43 s. Testes que esperam o balão na
  mesma consulta exportam `MOJ_JOBS_SYNC=1`; o caminho destacado e as precedências: `smoke-balloon-batch.sh`.
  **O PAPEL segue o `LOCALE` do contest** (folha de rosto da impressão e folha de balão, pt/en/es —
  `_pr_t`/`pr_lang`/`pr_color_name <hex> <lang>`): o meta carimba `sheet_lang` e o idioma entra na
  validade do cache (trocou o LOCALE, a folha se refaz); o nome da cor é gravado na criação no idioma
  do contest (`color_name` + `color_lang`). Ver `docs/I18N.md`.
  **`first_site`**: a tarefa avisa se é o PRIMEIRO balão daquela cor **na SEDE** do time (★ +
  "first to solve" na fila e numa faixa da folha A4). A sede sai do `.team.region`; o mapa
  `(sede × problema)` é **uma varredura** (`pr_site_first_map`: `find|xargs jq` sobre account+metrics)
  e só roda quando há candidato. ⚠ A decisão é DIFERIDA: se existe run mais antiga da mesma sede,
  no mesmo problema, ainda não julgada (julgando ou na REVISÃO manual), **TODOS os balões do par
  (sede × problema) esperam** (`print-requests/.balloon-hold`, JSONL no molde da lápide do freeze — a
  varredura do history é incremental, então sem o arquivo o segurado sumiria; o registro leva `short`,
  `region` e `pend` = sub_epoch da run que segura). **Sem teto por padrão (09/11/2026, LATAM: 2 de 159
  pares saíram sem a faixa porque a run antiga estava na revisão).** A VÁLVULA é humana:
  `/contest/admin/balloon-release` (admin/juiz-chefe) grava o par em `.balloon-release` e os retidos saem
  **sem** estrela no próximo reconcile (o AC antigo, se vier, ganha a dele — é verdade). `BALLOON_FIRST_WAIT_S=N`
  no conf volta a pôr teto de N s (`0` = não espera). A espera aparece: `staff/queue` traz `held` (escopo do
  staff; o admin recebe `problem`/`pend`) — aviso na página do staff, lista com "Liberar sem faixa" em
  Operação › Staff (alerta > 10 min) — e o `review/list` marca `blocks_balloon` na run que segura (o
  chefe libera dali). O porteiro espelha o `held`. Nunca se anuncia um primeiro lugar não apurado. Por que não "promover depois": no **modo automático** o `autoTick` imprime a
  folha segundos depois de a tarefa nascer e o `pr_build_balloon` **cacheia o PDF para sempre** —
  a estrela tardia mudaria a tela e nunca o papel. ⚠ Na folha a estrela é **desenhada** (polígono,
  como o balão), nunca o caractere `★`: fonte sem o glifo o imprime como NADA.
  **PRÉ-GERAÇÃO DA FOLHA (09/11/2026, `pr_pregen_bg`):** a tarefa nasce e a folha (PDF combinado do pedido, folha do
  balão) já é renderizada por um processo DESTACADO por lote (o molde do `pr_reconcile_balloons_bg`; `9>&-` porque o
  reconcile chama segurando o `.balloon.lock`), no MESMO cache/flock por tarefa do clique — nunca renderiza duas vezes.
  Pontos: `/contest/print` (pedido), o lote de balões novos do reconcile e o `pr_test_create`. `PRINT_PREGEN=n` no conf
  desliga; `MOJ_JOBS_SYNC=1` não pré-gera (salvo `PR_PREGEN_SYNC=1`). ⚠ O render regrava o meta no fim: quem APAGA uma
  tarefa (o `pr_test_remove`) toma o `<id>.lock` antes, e os builders re-conferem o meta depois do lock — sem isso a
  tarefa apagada voltava. A claim/impressão (`print-action`) já serializa no mesmo lock. Teste: `smoke-print-pregen.sh`.
  **FOLHA EM HTML (09/11/2026, PROTÓTIPO, `PRINT_FORMAT=html` no conf — Operação › Staff › 🧾 formato da folha,
  campo `print_format` do settings e do `/contest/basic`):** `pr_html` monta a folha como HTML A4 (capa + código numerado,
  ou a folha do balão; o MESMO layout e as MESMAS strings `_pr_t`; estrela em SVG) e `/contest/staff/print-html` a serve
  com o gate do `print-pdf`; 409 `html_unsupported` (não é texto, ou > 2 MB) = a estação cai no PDF. Custo no servidor
  ~0,05 s × 1,4–2 s do PDF; a vazão da estação quase não muda (o gap de 3 s do `print()` domina — 8 tarefas em 18 s ×
  21 s, Chrome, 2 estações). ⚠ A página é aberta de um `blob:` na ORIGEM da página do staff (a do token): tudo do aluno
  passa por `@html`, a página leva CSP `default-src 'none'` (meta + cabeçalho) e o iframe é `sandbox` sem allow-scripts.
  No modo html a pré-geração só faz o PDF do pedido que não é texto. Testes: `smoke-print-html.sh`.
  **TAREFAS DE TESTE (09/11/2026, pedido do Fernando; `lib/print.sh` `pr_test_*`, rota `/contest/staff/test-tasks`,
  caixa `web/contest/staff/test-box.js` na página do staff e no painel Operação › Staff):** lote falso (impressão de N
  páginas e/ou balão) pela MESMA cadeia das reais, para medir as impressoras. Id `tst…`, `test:true`, `seq` = `"T<n>"`
  TEXTO (contador `.test-seq` — o seq real não pula; todo uso de `seq` é textual, menos o `sort_by(-.seq)` do
  `contest/print.sh`, que só vê tarefa de time), `test_scope` = as sedes do criador (`staff_regions`; [] = todas). Uma
  regra só de visibilidade, `pr_task_can_see`, na fila, no claim/processed/delivered, no PDF e no arquivo cru.
  PROIBIDO durante a prova (`pr_test_blocked`: START definido e passado, fim de todas as sedes não; START=0 não
  bloqueia): o create dá 409 `test_blocked` e a fila APAGA as sobras na 1ª consulta depois do início. O PORTEIRO não
  serve fila com teste (Decline → bash; o campo `test` está no PICK dos dois). Faixa "TESTE — NÃO ENTREGAR" nas
  duas folhas (`_pr_test_band`); fora do relatório (`report-gen` staff-tasks); a Central avisa (`print_tests`).
  Decisões do Ribas: o .staff só a própria sede, o admin qualquer; bloqueado na prova; numeração T. Teste:
  `smoke-staff-test-tasks.sh`.
  ⚠ **BALÃO × FREEZE (2026-08-20)**: AC com **`sub_epoch >= FREEZE_TIME`** NÃO vira tarefa — o balão
  atravessando a sala conta o que o placar congelado esconde (o vazamento é **físico**, não de rota:
  o competidor nunca recebe balão por API, então não adianta gate de handler). Três invariantes ao
  mexer aqui: (1) a chave é o **`sub_epoch` da SUBMISSÃO**, nunca o instante do veredicto — em
  `MANUAL_VERDICT` o balão nasce quando o juiz decide, e um AC pré-freeze julgado depois seria retido
  por engano (mesma semântica do `frozen` do metrics); (2) a supressão vira **lápide** em
  `print-requests/.balloon-frozen` e é **PERMANENTE** — sem ela o `finish.sh` zera o `FREEZE_TIME`,
  o gate desliga e todos os suprimidos nascem de uma vez, na geração do relatório final; (3) o
  `sub_epoch` é o campo **NF-1** e o veredicto **pode conter `:` e TAB** — por isso o laço é
  alimentado por `emit_history_sorted` + awk, e não por `read` posicional. Opt-in do clássico ICPC:
  `BALLOONS_DURING_FREEZE=1` (toggle `balloons_during_freeze`), e **ligar libera os retidos**
  (apaga lápides + stamp). **Impressão é ortogonal** e continua livre no freeze. Teste:
  `smoke-balloon-freeze.sh`.
- **Etiquetas de credenciais** (`/contest/badges` + página `web/contest/badges/`, gabaritos Pimaco
  A4): é o **único** endpoint que devolve `.password` numa releitura — gate **admin/`.cstaff`**
  (o `.staff` recebe **403 `cstaff_required`**), GET-only (o antigo toggle `{staff_password}` foi
  extinto; `print-requests/badges.json` é arquivo morto).
  ⚠ **REGRA DE OURO (incidente 2026-08-18)**: a lista sai **só do store LOCAL** do contest e a
  senha só sai **quando é do contest**. A varredura da fonte `USERS_FROM` devolvia a senha em
  claro de TODO o treino (1145 contas puxadas por um admin de outro contest, medido no
  `badges-view`), enquanto o inscrito — overlay local **sem** `.password` — saía em branco. Hoje:
  fonte NUNCA é roster (mesmo critério do `sc_users`/`list_users`), conta compartilhada vem com
  `password:""` + `shared_credential:true`, o envelope traz `shared:"<fonte>"` e a etiqueta
  imprime "use sua senha do treino". **Conta DESABILITADA também sai sem senha** (mesmo com
  `include_disabled=1`): o `!` não guarda a senha antiga — o `user-disable` a substitui por uma
  aleatória e a de TIME é um `!<uuid>` interno, então era segredo que não abre porta; a etiqueta
  diz "conta desabilitada". Contest de contas próprias não mudou. Guardado pelo
  `server/test/smoke-badges.sh` (roda contra o handler antigo e FALHA).
  A mesma regra vale para **`staff_visible_logins`** (`lib/print.sh`): a população do escopo de
  sede é quem tem **diretório NESTE contest** — a fonte entra só como tabela de região. Antes, um
  escopo com regex ampla (`.`, `^tg`) puxava contas de fora do contest para a lista (inerte nos
  consumidores de hoje, fechado por profundidade). **Auditoria da classe** (2026-08-18): os
  demais consumidores de `USERS_FROM` já iteram o store local e usam a fonte só como tabela de
  identidade por login — `sc_users`, `report-gen`, `stats-gen`, `jplag-run`, `contest/teams`,
  `admin/users`, `allsubmissions` (mapa de nomes, não devolvido). Escopo do
  `.cstaff` via `staff-filters.json` (+ as `.staff` do MESMO escopo — o chefe imprime as
  credenciais do staff da sede); admin vê tudo ou o arquivo de uma sede via
  `staff=<login .cstaff>`. **Só o `.staff` ganha etiqueta**: `.cstaff` (inclusive a conta de quem
  está olhando), `.admin/.judge/.cjudge/.mon` nunca entram — a credencial do chefe é a que ABRE
  esta tela; ela não circula em adesivo. Sempre auditado
  (`badges-view`).
- **Gate de navegador POR SEDE** (`lib/ua-gate.sh` + `handlers/contest/admin/ua-gate.sh`, UI na
  seção 🔒 do `web/contest/admin/machines-tab.js` — fica lá, e não em Configurações, porque é ali
  que se vê o **esperado × visto** de cada time; o `armUaGate` antigo, que gravava só
  `login_ua_substring` via `settings`, deixou de existir): a
  imagem de cada sede manda um UA com um pedaço do login do time (`teambrspso001` → `brspso`).
  `ug_expected` resolve na ordem isentos › papel › `by_regex` › `by_region` › `from_login`
  (captura `\1`) › `fallback`/`LOGIN_UA_SUBSTRING` legado; `ug_ok` é o match (substring,
  case-insensitive) e `login.sh`/`logout-mismatch.sh` usam os dois. **Três modos** (03/10/2026): `enforce`
  barra, **`observe`** resolve o esperado (painel, Central, `ua_mismatch`) mas o login NÃO barra e a sessão única
  não vale, `off`. Quem decide barrar no `login.sh` é `mode == enforce` E esperado não vazio — o `mode` sozinho
  nunca (sem `ua-gate.json` ele vem `enforce` p/ o legado valer). Ligar SEM regra (`ug_has_rule`) = 422
  `gate_no_rule`; o GET diz `configured`/`has_rule` e o painel mostra o modo real (o "ativo" sem regra do TCP
  2026); a Central avisa `maquinas` ligado sem `ua-gate.json` (Desligado gravado = ok). **O esperado é UM programa jq**
  (`UG_JQ`/`ug_expect`): o `ug_expected` (login) e o `ug_expected_map` (lote do painel **Máquinas › Gate & trava**, que
  não pode forkar por login) o chamam — até 03/10/2026 o do login era uma cópia em que o `by_region` vencia o `by_regex`
  e o painel prometia um esperado e o login cobrava outro. **Membro de time inscrito é cobrado pelo esperado do TIME**
  (o `login.sh` resolve o alias ANTES do gate). O ✓ da tabela = TODOS os navegadores vistos casam (`ua_match`; `ua_any`
  = algum). Armadilhas jq que isto pisou: `first()` de
  stream vazio e **`match()` SEM casamento** devolvem VAZIO, e `vazio as $v | …` anula a
  expressão inteira (use `// null`); `sub()` **não entende `\1`** — as capturas vêm do `match`.
- **Coortes de placar** (`lib/cohorts.sh` + `handlers/contest/admin/cohorts.sh`, UI no painel
  **Evento › Coortes** = `web/contest/admin/cohorts-tab.js`, módulo `coortes`): times oficiais ×
  **convidados** (extra-oficiais/"CCL"). Coorte privada não aparece no placar público nem no
  `/contest/teams`; os convidados veem todos; `results_released` libera. O corte **sobe até
  `sc_users`** (`score/score-common.sh`, env `MOJ_COHORTS`) porque a ESTRELA de first-to-solve é
  um mínimo global sobre a lista de times — filtrar o TXT pronto daria estrela errada. `build.sh`
  gera um par de placares por VISÃO; `var/placar[-full].txt` continua sendo a pública. Convidado
  entra intercalado **sem consumir posição** (coluna `guest`, última do TXT, lida por NOME de
  cabeçalho). Privilegiado (statistics/allsubmissions/staff/relatório) **continua vendo tudo** —
  de propósito, documentado. Ver `docs/SCOREBOARD.md`.
  ⚠️ `sc_users` separa campos por **\x01, não TAB**: `IFS=$'\t' read` colapsa runs de tab e
  campo vazio no meio DESLOCA os seguintes (era bug silencioso com bandeira sem `univ_full`).
- **Placar PRÉ-INÍCIO = VITRINE (regra: nunca revelar a quantidade de problemas antes de a
  competição começar).** Antes do `CONTEST_START`, `/contest/score` serve
  `var/placar-prestart.txt` (`build.sh <c> --prestart`; `MOJ_PRESTART=1` zera as tuplas no
  `sc_load` — vale p/ todos os modos): os times da visão pública SEM coluna de problema;
  `is_judge` segue no completo. `/index/contests` emite `problems_count:0` p/ quem ainda não começou (vale o INÍCIO, não a coluna) pela
  mesma regra. **O cache dele (`run/index-contests.2.tsv`; mudou o que a varredura decide ⇒ número novo) leva a hora em que a varredura COMEÇOU** (28/12/2026): com a do fim, o conf que mudava
  durante a varredura (até um `SECRET=1`) parecia mais velho que o cache e nunca era visto. Molde para todo cache por mtime montado de várias fontes:
  carimbo criado antes de ler a 1ª, `touch -r` antes do `mv`. **O placar COMPLETO é montado ANTES da largada** (`score_build_bg`, lib/common.sh, 15/10/2026): o ramo
  pré-início do `/contest/score` e a varredura pré-início do judged (`prestart_warm_sweep`, todo contest na janela) o
  montam destacado quando `var/placar.txt` não existe — sem cache, o 1º build no segundo do início fazia todos esperarem
  no `regen_locked` (-w 20) e o pool do fcgiwrap parava junto (ensaio de 800 times: ~11 s). Teste:
  `smoke-score-prestart.sh` (+ `smoke-warm-auto.sh`). Ver `docs/SCOREBOARD.md`.
- **jplag** (`handlers/contest/admin/jplag-{run,results,match}.sh` + `server/score/jplag-run.sh`
  + `web/contest/jplag/`): run = `is_admin_or_chief`; results/match = `is_judge` (juiz comum
  recebe os pares SEM `*_name/*_univ` — o handler poda; chefe/admin `full:true`, `can_run:true`).
  O runner segura `jplag/.lock` (flock -n) porque apaga os `r-*.json` na largada; o handler
  devolve 429 `busy` com lock preso. A página tem barra de filtro (problema · linguagem ·
  limiar, `localStorage` por contest) e atualiza EM LUGAR (nunca `app.innerHTML=''` no poll).
  Link no nav de admin, chefe e juiz (`navbuttons.sh`). Teste: `smoke-contest-jplag.sh` (sem
  java/jar roda os handlers sobre fixture sintética).
- **Rodapé** (`web/shared/site-footer.js`, issue #20) — ⚠ **o rodapé e o alerta do juiz-chefe NUNCA
  vão ao papel** (`@media print` no `ui.css`; relato do Daniel Saad, 24/09/2026: nas etiquetas o rodapé
  entrava entre o `<main>` e as folhas e empurrava a grade Pimaco, cortando etiquetas — página que
  imprime tem de esconder o cromo e pôr o `<footer id="siteFooter">` onde ele deve ficar; teste
  `smoke-print-chrome.sh`): versão de `/version.json` (gravado por
  `make deploy` → alvo `version-json`, gitignored; `MOJ_CONTACT` vira o link contato), repositório,
  issues e atribuição das bandeiras; páginas do site carregam o módulo, as de contest chamam
  `mountSiteFooter()` via `contest-shell`/`contest-chrome`/`contest.js`/`score.js`.
  **Minhas submissões** (issue #26): a tabela do competidor é o módulo `web/contest/submissions-table.js`
  (`makeSubmissionsTable`) usado pela página principal E por `/contest/submissions/` — nunca duplique.
  **Convidados numerados** (issue #25): `GUEST_NUMBERING=1` (settings `guest_numbering`) ⇒ 1ª
  linha do TXT `icpc s g` só na visão com coluna guest; `parseICPC(lines, balloons, secs, guestNum)`
  dá `gplace` (sequência própria, mesma regra de empate); placar/revelação/relatório (awk `GNUM`)
  mostram em itálico (`.gplace`). A revelação agora respeita convidado (antes numerava como oficial).
- **A TELA DE LOGIN DO CONTEST É `/contest/?c=<id>` — `/contest/login/` NUNCA EXISTIU** (2026-09-20).
  Cinco páginas (`admin`, `jplag`, `clarification`, `docs`, `rounds`) mandavam o não-logado para essa
  rota e o nginx respondia **404**: quem criou um contest e clicou em "Admin do contest" batia num
  beco (relato do Arthur Botelho). Fonte única: **`contestLoginHref(contest, next)`** +
  `hereAsNext()` em `web/shared/contest-guard.js` — página nova de contest que precise de login usa
  o helper, nunca monta a URL à mão (o teste `smoke-contest-login-link.js.sh` proíbe a string
  `/contest/login/` em todo o `web/`). O `?next=` é honrado depois do login por **`safeNext`**
  (`contest.js`, função PURA e testada): só caminho começando em `/contest/`, sem `//host`, sem
  esquema, sem `..` — em caso de dúvida, `location.reload()` como antes. Duas armadilhas que vêm
  junto: o formulário fica escondido antes de `login_start_time ?? start_time` (o link "Organização?
  Entrar" o revela — a API já isenta conta de papel), e **quem administra um contest é
  `<criador>.admin`**, conta LOCAL criada pelo wizard com senha mostrada UMA vez; `is_admin` é só o
  sufixo do login, o `owner` do contest não dá poder nenhum na tela.
- **Nav do contest SEM emoji** (issue #28, 2026-09-15): `navbuttons.sh` e `web/shared/nav-i18n.js`
  só texto ("Administração", "Avaliar", "Rodadas"…); emoji fica nos títulos de painel/seção e nas
  abas internas (chief, admin). Tutoriais/manuais citam os botões sem emoji. **Chip "Nome · login"**
  (`mountContestUserChip`, issue #29) em TODA página de contest: `contest-chrome.js` e
  `contest-shell.js` já montam; página principal e placar chamam explicitamente.
- **Estático SEM cache velho** (issue #22, 2026-09-15): `moj-app.conf.in` `location /` manda
  `Cache-Control: no-cache, must-revalidate` — módulo ESM revalida por ETag a cada uso. Sem isso
  um deploy que muda o CONTRATO (TXT em segundos `icpc s`, 30/08) deixa JS velho no navegador do
  time lendo dado novo. Mudou o `.conf.in` ⇒ reinstalar/recarregar o nginx no deploy.
- **BALDE DA AUTORIA no nginx** (10/11/2026; LATAM: uma ferramenta em laço sobre `/problems/{tl,calib,status,validation}`,
  70/min a 1,47 s, ocupava ~3 workers do pool sem teto): `location /api/v1/problems/` segue FORA do `moj_site` (autor
  terminando problema da prova não leva o 429 do treino), mas com `limit_conn moj_problems_key 6` (por sessão = o
  `Authorization`; sem ele, o IP), `limit_conn moj_problems_ip 8` (por IP: a chave da sessão é o cabeçalho do cliente; o
  teto por IP reparte o total entre as origens) e `limit_conn moj_problems 12` (total), com `client_body_timeout 15s`. Zonas no bloco "AUTORIA", IGUAL nos dois
  `moj-prod*.conf.in`. O editor abre com ≤5 pedidos em paralelo; a CLI (`_api_retry_429`, moj-cli `lib/core.sh`) repete o
  429 do NGINX (corpo não-JSON) em 1, 2, 4, 8 s — o 429 da API (JSON) nunca — e a WEB também, só na autoria
  (`timedFetch` do `web/shared/api.js`: `/api/v1/problems/*`, 0,5/1/2/4 s; duas abas do editor abrindo juntas passam de 6;
  fora da autoria o 429 é o quebra-circuito do contest e quem pola já espera sozinho; teste `smoke-api-retry.js.sh`). Teste: `smoke-problems-limit.sh` (nginx de
  teste com upstream lento); os outros smokes de nginx incluem o bloco.
- **`/robots.txt` POR HOST** (30/10/2026; robôs eram ~11% dos pedidos, 84% deles nos subdomínios de contest): o `web/`
  é o mesmo em todo host, então a `location = /robots.txt` do `moj-app.conf.in` entrega `web/robots-contest.txt`
  ("Disallow: /") quando `$moj_contest_host` não é vazio e `web/robots.txt` (só `/api/` fora) no site principal.
  Robô que ignora o arquivo (o Bytespider costuma) só sai por regra de User-Agent no nginx. Teste: `smoke-robots.sh`
  (sobe um nginx de teste quando há `nginx` no PATH).
- **Nome de bandeira = `flagName()` de `web/shared/flags.js`** (issue #21): nunca remonte o mapa
  do `index.json` à mão (UF só com prefixo `br-`; `sc` solto É Seychelles) e `flagEl` sem `title`
  já mostra o nome. No placar a regra por regex do `teams-meta` (`country`) é **FALLBACK**: a bandeira do
  próprio time vence (a regra da sede "CA" = Central America pôs "Canada" no tooltip de times CR/GT na LATAM 2026;
  teste `smoke-score-flag-title.js.sh`). **★ do placar** é `position:absolute` na célula (issue #24) — não volte a
  pô-la inline. **Seletor de arquivo do envio** é input escondido + botão + nome + `accept` das
  linguagens do problema (issue #23) — o padrão das outras telas.
- **Dificuldade e dirt de problema — FONTE ÚNICA** (issue #30, 2026-09-15): `lib/difficulty.sh`
  (`DIFF_JQ`: `diff_rate`/`diff_label`/`dirt_of`/`diff_bucket`) e o gêmeo `web/shared/difficulty.js`.
  Dificuldade = taxa POR USUÁRIO (resolveram ÷ tentaram) ≥.9 veasy ≥.7 easy ≥.5 med hard, `new`
  sem tentantes; dirt = métrica do resolver ICPC (subs de quem resolveu até o 1º AC − ACs) ÷ essas
  subs, do campo `tries_to_ac` do `metrics.json` (v3; v2 cai em `counted+1`). Quem CALCULA:
  `treino-list-gen.sh` (→ `var/problems.json` `user_rate/difficulty/dirt`), `problem-stats.sh`,
  `cc_problem_metrics_file`/`cc_bank_filter` (sorteio: bucket pela taxa por usuário, era por
  submissão .5/.2), `stats-gen.sh` (`problems[].difficulty`). Quem MOSTRA só lê a chave
  (`treino.js`, `stat.js`, `problema/stats`, `bank-panel`, `lib/stats-view` — este embutido no
  relatório, então `difficulty.js` entra na lista do `report-gen.sh` ANTES dele). Nunca reescreva
  faixa ou fórmula inline: era isso que dava "fácil" na busca e "difícil" na estatística
  (`acceptance_rate` por submissão fica só como número). Pós-deploy: `rm contests/treino/var/.metrics-stamp`
  força o recompute em massa dos metrics (ganha `tries_to_ac`; tocar o conf não basta desde 15/10/2026).
- **VIRTUAL COM CARA DE CONTEST (10/11/2026; relato: "não achei os tempos-limite"; desenho aprovado)**: abas na
  `/treino/virtual/` (Prova · Placar · Clarifications & avisos · Minhas submissões · Ajuda); TL por linguagem pelo
  `web/shared/tl-chips.js` (FONTE ÚNICA dos chips do contest, treino e virtual — mexeu na regra, é lá); editor embutido.
  Rotas novas, todas com `vr_gate` + `vr_clock` (o relógio da run, lib/virtual.sh): `clarifications` (públicas + avisos +
  notícias no tempo RELATIVO, cortado no SERVIDOR; depois do fim só com a run terminada), `news-file`, `docs`/`doc` (o
  publicado com PDF desde a largada; editorial só no fim). O feed leva `freeze_rel` (do `var/freeze-final.json`) e o
  motor congela os outros até a run terminar. Rota nova do virtual ⇒ entra na matriz do `smoke-virtual-leak.sh`. Testes:
  `smoke-virtual-contest.sh`, `smoke-virtual-board.js.sh`. Doc: `docs/VIRTUAL.md` §5½.
- **Sorteio com PRIVADOS = opt-in (PR #35, 2026-09-29)**: `include_private=1` nas 5 rotas do banco
  (`/contest/admin/draw`, `/contest/admin/bank?meta=1`, `/treino/contest-create/{draw,tags,collections}`);
  **padrão = só públicos**, porque sortear por tag/coleção pode puxar a prova em elaboração de um colega
  da org (membro vê todos os privados dela). Sujeito: no admin do contest, o **dono** (arquivo `owner`,
  nunca o login local `boss.admin` — homonímia com o treino); no wizard, a sessão. Contest sem `owner`
  = só públicos. A regra é `owners_visible_for <login>` (o `owners_visible` virou atalho dela; login
  vazio = só públicos) — **não copie o predicado no jq**. `cc_bank_private_json` lê do
  `jsons-private/<id>.json` só as tags, um por vez (`xargs`, sem `-s`: o arquivo traz o enunciado em
  base64); título/coleções vêm do índice. Arquivo CORROMPIDO: o jq do lote para no 1º erro de parse e
  as tags de todos os seguintes sumiam (com o 1º quebrado, `#priv` dava 0 candidatos) — hoje refaz um a
  um e avisa no error.log (`cc_bank_private_json: ilegível:`). Índice quebrado + opt-in = 503. Cada
  sorteado leva `private`/`access` (selo 🔒) e `has_statement` (json servível existe e é legível;
  privado sem ele sai MARCADO, não some — sem o campo o wizard dizia "enunciado em geração" p/ todo
  privado sorteado). O `cc_bank_filter` RECONSTRÓI o objeto: campo novo do banco entra lá também. O
  painel confirma o "+ adicionar todos" com privado no meio e avisa quando a meta dos privados falha.
  Limitação conhecida (anterior, fora do PR): despublicado recém segue "público" p/ os outros até o
  cache público (`var/problems.json`, TTL) se refazer. Testes:
  `smoke-draw-private.sh`, `smoke-bank-panel-private.js.sh`. Futuro possível: flag por org
  (`drawable`, no molde do `public_allowed`) p/ separar banco de aula de prova em elaboração.
- **ENUNCIADO EM VÁRIOS IDIOMAS (2026-09-15)** — é OUTRO eixo que o `i18n.js` (interface pt|en|es):
  o eixo dos DOCUMENTOS (pt/en/es). Fonte única da descoberta de arquivo: `mojtools/statement-langs.sh`
  (`stmt_file`/`stmt_langs_of`/`stmt_note_file`/`stmt_samples_html` — o ÚNICO gerador do HTML dos
  exemplos, usado pelo `gen-problem-json` E pelo `problems/preview`); pacote em `docs/PACOTE.md`
  "Idiomas". Servidor: `lib/problems.sh` lê/grava `translations{<lang>:{title,enunciado_md,
  editorial_md,notes}}` + `titles` (write_meta poda idioma sem arquivo; salvar as notas PT NUNCA
  apaga as traduzidas — `_notes_rm_lang`, com `find`, porque a API roda `noglob`); o índice serve
  `statement_langs` + `statements{<lang>}`. Contest: `lib/contest-statement.sh` (`cs_langs` = conf
  `STATEMENT_LANGS`; **ausente = AUTOMÁTICO** — todo idioma que cada problema tem, e o envelope do `/contest/problems` lista a união do que existe; lista fixa `pt\ en`, `pt` sozinho = só PT; `cs_mode` auto|list; `cs_default` = LOCALE se oferecido senão o 1º; `cs_file` = arquivo
  do idioma › PT; `cs_bank_write` materializa PT e traduções do banco — o tmp é resolvido em variável
  ANTES do jq, o `${BASHPID}` no alvo do redirect expandia no FILHO e a materialização preguiçosa do
  `/contest/problems` falhava MUDA), handler `admin/statement-langs.sh` (**`is_admin_or_chief`**: o
  `.cjudge` também define), `/contest/statement?lang=` (400 fora da allowlist, **404** se a prova não
  oferece, PT se oferece sem arquivo; `X-MOJ-Statement-Lang`), `/contest/problems` com
  `statement_langs` por problema + `default_statement_lang`. Web: `shared/statement-langs.js`
  (chips, `pickStmtLang` = `?lang=` › `moj_stmt_lang` › default do servidor › interface), treino
  (`problema.js`), sanfona (`contest.js`, troca EM LUGAR em toda sanfona aberta), painel
  `admin/statement-langs-panel.js` (Prova › Problemas e aba 🌐 do chefe), editor (chips PT·EN·ES,
  título/editor/notas por idioma, **✂ Separar em seções por idioma** — `SEC_HEAD` escreve `## Input/Output/Notes`,
  `## Entrada/Salida/Observaciones`; `statementOf(l)` é a fonte única do texto —, Pré-visualizar por idioma e do
  editorial `kind:"editorial"`).
  **TREINO: UM IDIOMA POR VEZ (07/12/2026)**: a página do problema e a virtual baixavam o enunciado em TODOS os idiomas
  para mostrar um (1,1 GB dos 2,2 GB de enunciado servidos em novembro eram traduções não abertas). O `/treino/problem`
  ganhou `lang=` (metadados + `titles` + `statement{lang,title,html_b64}` de um idioma, o pedido ou o PT),
  `part=statement` (a troca de idioma; não registra `problem-view`) e `part=meta` (sem enunciado: `moj-comp samples`),
  com ETag/304 (`private, no-cache`; portão e log ANTES do 304; atrás do microcache quem responde o 304 é o NGINX — o
  `If-None-Match` não chega à API, que roda inteira quando o cache venceu). ⚠ **Sem os parâmetros, a resposta COMPLETA fica para
  sempre, byte a byte**: o `moj-comp` instalado nas máquinas dos alunos e as abas antigas a leem. Web: `treinoStatements`
  + `treinoStmtChips` (`shared/statement-langs.js`, fonte única das duas páginas; entendem a resposta completa do servidor
  antigo; o clique mais novo vence; falha mantém o texto e avisa). Testes: `smoke-treino-problem-lang.sh`,
  `smoke-treino-statement.js.sh`, moj-cli `test/comp-statement.sh`.
  Teste: `smoke-statement-langs.sh` (69) + `smoke-statement-chips.js.sh` (os chips VOLTAM ao idioma de partida — o clique lê o ativo do DOM, nunca do parâmetro inicial). Regra: **idioma sem tradução cai no PT** em toda ponta;
  a CLI nunca adivinha idioma — só pede o que `statement_langs` listou.
- **Rodadas do contest** (`lib/contest-rounds.sh` + `handlers/contest/{admin/rounds,rounds,round,
  admin/round-archive}.sh`): **aquecimento → prova oficial NO MESMO contest** (mesma URL, mesmo
  login, config preservada). `rounds.json` é o plano; **a rodada ativa É o `conf`** — não torne
  placar/gate/daemon "conscientes de rodada", a troca é **arquivar + zerar + reapontar** em
  `contests/<c>/rounds/<slug>/` (com o site estático do `report-gen`, servido por
  `/contest/round`). A promoção **recusa** com job em voo/veredicto pendente/review aberto (o
  daemon lê o conf no CONSUMO do spool e o `ingest_result` recria a linha do history), e
  **preserva** `print-requests/staff-filters.json` e os templates de `docs/` enquanto zera
  `.seq`, balões, `time-overrides.json` e `resources.json`. Ao mexer, mantenha a fronteira
  CONFIG × DADO DE RODADA documentada no topo da lib. **Desfazer a ÚLTIMA promoção** (`rd_undo_info`/`rd_undo`, ação `undo`
  `{confirm:<id>}`, cartão em Evento › Rodadas, `moj-contest rounds undo`; TCP 2026, 03/10/2026: promoveram uma rodada
  extra depois da prova e o placar zerou) = o INVERSO do `rd_promote`, só com a rodada no ar SEM atividade; a desfeita
  volta a `pending` e a sobra do arquivo vai p/ `rounds/.desfeitas/` (com `rounds/<slug>` no lugar a próxima promoção
  seria recusada). Promover a partir da prova OFICIAL encerrada é o bloqueador `official_over` (aviso; o `force` passa). `CC_KEEP_STATEMENTS=1` (em
  `cc_build_probs`) existe para a troca não re-baixar o enunciado do banco por cima do que o
  admin subiu à mão. ⚠ A **abertura do login (`LOGIN_START_TIME`) NÃO é dado de rodada**: a troca não a mexe, e
  a API barra time antes dela — no TCP 2026 (03/10) ela ficou nas 10:50 da oficial com o warmup das 10:15–10:40
  no ar. A Central avisa (`login_open`: warn depois do início, fail depois do fim da rodada ativa). **Problema na rodada** (2026-09-14): a guarda é `problems_denied_for
  <login> <ids>` (`lib/problems.sh`) com o **dono do contest** como sujeito — público, dono,
  colaborador ou membro da org — a MESMA função de `admin/problems.sh` (404) e do wizard
  (`SESSION_LOGIN`); nunca reescreva o predicado inline (a cópia das rodadas esquecia
  colaborador/org). A recusa é **404 `problem_denied` SEM listar ids** em todas as portas
  (rounds/create/duplicate — o 403 com a lista revelava a existência do privado alheio). O
  spec unificado leva rodadas com `problems`: o `create`/`duplicate` checam `.problems` E
  `.modules.rodadas.rounds[].problems`, e `rd_promote_blockers` repete a checagem como
  bloqueador DURO `problem_denied` — a promoção era a porta que materializava o enunciado do
  `jsons-private` sem ninguém conferir (revisão de 15/09). **Cores por rodada**: campo `colors` no objeto (formato do `balloons.json`);
  `rd_apply_obj` grava via `cc_balloons_write` (escritor ÚNICO de `balloons.json`, também usado
  por `admin/config.sh`; `cc_balloons_clear` apaga) só quando a rodada tem cores — ausente =
  herda; `rd_sync_active` espelha o arquivo na ativa; a promoção arquiva `rounds/<slug>/balloons.json`.
  **LETRA DE PROBLEMA ÚNICA** (PR #36, 2026-09-29): a letra é a chave de rename/remove/reorder, das
  clarifications e da cor de balão — nunca repetida, SEM diferenciar caixa. A automática é a 1ª LIVRE
  (`cc_letters_used`/`cc_letter_next` em `lib/contest-create.sh`, usados pelos DOIS laços, `cc_create` e
  `cc_build_probs`; era a da POSIÇÃO e duplicava com lacuna na sequência); toda porta recusa repetida
  (`add`/`rename` 422 `letter_taken`, `reorder`/`rounds problems`/spec 422 `letter_dup`) e a promoção tem
  o bloqueador DURO `letter_dup` — NUNCA recuse dentro do `cc_build_probs` (o `rd_apply_obj` já gravou a
  janela no conf). O `rename` muda só a 1ª entrada com a letra: é o conserto de contest antigo com duplicata.
  Teste: `smoke-contest-rounds.sh` (+ letras em `smoke-contest-admin.sh`/`smoke-contest-create.sh`).
- **Descongelar o placar só a partir do fim geral + 1 min** (`lib/contest-gate.sh`:
  `freeze_release_at` = `contest_end_all` + `FREEZE_RELEASE_GRACE` (60 s), `freeze_release_ok`,
  `freeze_release_guard` → 409 `freeze_locked`; pedido do Ribas, 2026-09-14). Vale p/ TODO
  caminho que leva `FREEZE_TIME` de >0 a 0: `admin/settings.sh` (`freeze:0` — cerimônia e
  Central), `admin/config.sh` (`basic.freeze:0`), `admin/finish.sh` (além de
  `contest_over_for_all`; `can_finish` já considera), `admin/rounds.sh` `set` na rodada ATIVA
  (5º caminho, achado na revisão de 15/09) e `rd_promote_blockers` (`freeze_locked` é
  bloqueador DURO junto de `no_next_round`, `problem_denied` e `letter_dup` — `force` não passa). Quem EDITA
  o freeze usa **`freeze_change_guard <c> <novo>`** (contest-gate.sh): compara NUMERICAMENTE
  (`"00"` é zero) e barra também **empurrar um freeze já em vigor para depois de agora** — é
  descongelar com outro nome; mover o freeze antes de ele valer segue livre. `settings`/`finish` GET expõem `freeze_release_at` p/ a UI
  (reveal, Central, rodadas) explicar a hora. Teste: seção "guarda do freeze" do
  `smoke-contest-rounds.sh`.
- **Documentos da prova** (`lib/contest-docs.sh` + `handlers/contest/{admin/docs,doc}.sh`, painel
  **Evento › Documentos** do admin (módulo `documentos`) e aba 📄 do `.cjudge`): info sheet, caderno (capa + enunciados), folha de
  time limits e **EDITORIAL** (o `docs/solucao.md` do PACOTE de cada problema, via `pkg_path` —
  o campo que nunca vai ao aluno), em **PDF+HTML × pt/en/es** (`DOC_LANGS`; a INTERFACE também é pt/en/es,
  mas é OUTRO eixo), tudo derivado do que o contest já tem (conf, `PROBS`, `enunciados/`,
  `run/tl`, `run/registry`) — nada de dado novo. **Toda string do documento sai do `_doc_t`**:
  ternário `[[ $l == pt ]] && … || …` solto é o que travava um 3º idioma.
  **PDF PRONTO enviado** (`action:upload` → `docs/<tipo>.<lang>.uploaded.pdf`) **vence o gerado**
  em tudo que é servido (`doc_pdf_served`), deixa publicar sem nunca ter gerado, e `remove_upload`
  volta ao gerado — que nunca é apagado. É como entra prova traduzida por fora. ⚠ `doc_index`
  tem de listar o enviado MESMO SEM `index.json` (2026-09-14: o early-return escondia o PDF
  num contest que nunca gerou nada e a UI não oferecia "publicar"); a promoção de rodada
  restaura `*.uploaded.pdf` (config feita à mão). **Info sheet = "Ambiente de julgamento e
  submissão"** (`env_title`; era "Testing environment"), templates `server/etc/info-sheet.*.md`
  no padrão da folha da SBC com blocos condicionais `{{#LANG c cpp}}…{{/LANG}}`
  (`_doc_lang_blocks`, filtrados pela whitelist) e marcadores `{{OS}}` (campo `os` do registry,
  reportado pelo agente), `{{TOOLCHAIN}}`, `{{SOURCE_MAX}}`/`{{OUTPUT_MAX}}`/`{{COMPILE_TL}}`,
  `{{MEMLIMIT_MB}}`/`{{STACK_KB}}` (os `-Xmx/-Xss` do juiz), `{{VERDICTS}}`, `{{PENALTY}}`/
  `{{PENALTY_EXCEPTIONS}}` — as linhas de compilação/execução dos templates ESPELHAM
  `mojtools/lang/*/{compile,run}.sh`: mudou flag lá, mude aqui. **Editorial = capa + UM
  problema por página**: `<h1 style="page-break-before:always">` inline (o importador do Writer
  ignora a regra em `div`), Heading 1 do reference.odt quebra na rota ODT, e os títulos do
  `solucao.md` são rebaixados (`_doc_demote_headings`) — senão `# Ideia` abria página. **Folha de
  TL**: `_doc_tl_matrix` + tabela com uma coluna por linguagem só quando o TL difere.
  `render-docs.sh` roda no dev (tem pandoc/soffice) e afirma tudo isso.
  ⚠ **Tipografia**: `server/etc/contest-doc.css` (rota HTML→soffice) e `server/etc/caderno-reference.odt`
  (rota pandoc→ODT, que IGNORA CSS) descrevem o MESMO documento por caminhos diferentes — mexeu num,
  confira o outro. Ambos em **A4 + Computer Modern (CMU)**. Antes divergiam: capa A4 + miolo US Letter no
  mesmo caderno, `Heading 1` menor que o `Heading 2` e itálico SINTÉTICO (o DejaVu da imagem não tem itálico).
  **MOLDE DOS CADERNOS DA SBC (28/09/2026, "pouca cara de LaTeX" na XIV Maratona UnB)**:
  - Corpo em **CMU Serif** 11pt com entrelinha proporcional 89% = os 13,6pt do LaTeX 11pt. O Latin Modern tem métrica vertical de 1,417 em e a "simples" do LibreOffice dava 15,6pt. Não há opção que tire o lineGap no Linux: `AddExternalLeading` e `UnxForceZeroExtLeading` foram testadas.
  - Parágrafo sem recuo e com respiro entre parágrafos; **hifenização** no idioma do documento (`-M lang=` do pandoc + `hyphen-*` na imagem; antes era en-US para tudo).
  - Título do problema "Problema A – Nome" em CMU Sans centralizado.
  - Exemplos em **TABELA** "Exemplo de entrada N | Exemplo de saída N", pelo `lib/odt-samples.lua` — **OPT-IN** (`samples_table` no `docs/config.json`, checkbox no painel, `moj-contest docs set samples_table=true`; decisão do Ribas: exemplo com linha longa quebra na meia página e ficava pior). Padrão = as caixas empilhadas de sempre. A transformação é a jusante: o HTML do site segue empilhado e o `stmt_samples_html` do mojtools não muda. A tabela sai crua e os estilos de célula entram pelo passo Python, porque o LO só aplica estilo AUTOMÁTICO em célula.
  - `lib/odt-caderno.py` faz o resto:
    - rodapé "evento – Problema X – título · página", via `text:chapter`;
    - **logo** opcional no cabeçalho (`docs/header-logo.png`, ação `logo` do `admin/docs`, `moj-contest docs logo`);
    - 1ª página certa no caminho por-problema;
    - entrelinha 100% no parágrafo com imagem (a 89% ela subia sobre o texto).
  - Emoji pela `fonts-noto-color-emoji` (CBDT vira Type 3 no PDF; o COLRv1 do Fedora sai em branco) — provado no LibreOffice 25.2 da imagem (build de teste de 28/09, asserção exige Type 3).
  - Símbolo de matemática que a CMU não tem, digitado no TEXTO (⊕ ⋅ ≤ ≠ ∑ ∈ ′…, fora de `$…$`), é marcado pelo `odt-caderno.py` com um span na **Latin Modern Math** (já vem no `fonts-lmodern`); sobrescrito/subscrito Unicode (`10⁹`, `x₁`), que nenhuma das duas tem, vira o dígito da CMU em posição de índice. Sem isso o LibreOffice escolhia o substituto sozinho: DejaVu Serif no 25.2 da imagem, DejaVu Sans no 26.2 do dev. ⚠ **Regra de fontconfig NÃO resolve**: o 25.2 nem consulta o fontconfig para esse glifo (provado com `FC_DEBUG` no build de teste de 28/09). A cobertura das fontes vem do `fc-match -f %{charset}`. Dentro de FÓRMULA os símbolos são da OpenSymbol (limite do LibreOffice Math); a fórmula que é SÓ um símbolo (`$\oplus$` em "onde $\oplus$ é o XOR") o pandoc emite como `<mi>` e caía no DejaVu — o `odt-math-bars.py` (`fix_lone_symbol`) a vira operador com operandos vazios. O ℝ (`\mathbb{R}`) segue no DejaVu Sans: nenhuma grafia do MathML o tira de lá no 25.2 (limite conhecido, como o primo). Testes: `smoke-odt-samples.sh`, `smoke-odt-math-bars.sh` e `render-docs.sh`.
  - A capa não é numerada: "páginas de 1 a N" conta o miolo.

  Regenerar o ODT: receita no cabeçalho do `_doc_html2pdf_odt` — **mimetype primeiro, `zip -0`**, senão o LO
  recusa calado. Renderização real (pandoc+soffice) só é exercida por `server/test/render-docs.sh` (dev ou
  DENTRO da imagem): A4, CMU embarcada, entrelinha ≈13,6pt, exemplos lado a lado, rodapé, capa × última
  página, emoji, logo. A metade sem soffice (filtro + passo de página) está em `smoke-odt-samples.sh`. **Gates de FASE no `/contest/doc`** (e no `/contest/resources`)
  — organização = SÓ admin/chefe/juiz; `.staff`/`.cstaff`/`.mon` esperam a fase como o time
  (decisão do Ribas, 2026-09-15: a sede não recebe o caderno antes da prova — é a mesma regra do
  `can_see_problems`): `contest`/`times` publicados só a partir do INÍCIO (`contest_phase`),
  `editorial` só com `contest_over_for_all` — que também trava o **publish** do editorial; `news:true`
  de caderno/times antes do início = 409 (a notícia anexa o PDF por fora do gate). Teste:
  `smoke-contest-docs.sh`. **PDF só por `soffice --headless
  --convert-to pdf`** (não há LaTeX/wkhtmltopdf/chromium na imagem; `pdfunite`/`pdfinfo` juntam e
  contam). **MATEMÁTICA**: o enunciado vem com MathML (`pandoc --mathml`) e o import HTML do
  Writer NÃO o entende (achatava as fórmulas + duplicava o TeX do `<annotation>`) — por isso o
  enunciado do caderno vai por **`pandoc -f html -t odt` → soffice** (fórmula ODF de verdade;
  a imagem tem `libreoffice-math`), com fallback soffice-HTML + strip de `<annotation>`
  (`_doc_for_soffice`, aplicado também em `_doc_html2pdf` p/ capa/errata; tira também toda referência a coisa de fora, e o HTML → ODT passa
  pelo `html-safe.lua` no modo `only`: quem converte é o servidor, então só entra figura embutida). ⚠ **BARRA `|` NA
  FÓRMULA** (relato do Arthur Botelho, 24/09/2026: "sai com um ¿ em volta, tem que escapar?" — NÃO):
  o pandoc marca TODO `|` do MathML como `form="prefix"`, inclusive o que fecha, e o LibreOffice Math
  desenha o erro de sintaxe (¿ vermelho); não há grafia do lado do autor que escape (`\lvert`,
  `\left|`, `\vert`, `\|` quebram igual). Entre o pandoc e o soffice, **`_doc_odt_fix_math`** roda o
  `lib/odt-math-bars.py` no ODT: barra que abre/fecha vira `fence="true"` prefix/postfix EM PAR, a do
  meio vira `∣` (o `\mid`), a sem par vira `<mtext>` — papel pela vizinhança numa linha achatada (a
  base de `msup` entra: `|x|^2`). Armadilhas do texmath que o teste prende: `-` depois de barra sai
  `<mi>−</mi>`, e `\bigr|` sai `form="prefix"` (só o postfix esticável é confiável). ⚠ **A IMAGEM NÃO
  TEM O PANDOC NEM O LIBREOFFICE DO DEV** (pandoc 3.1.11 × 3.7, LibreOffice 25.2 × 26.2): o 1º deploy
  deste conserto passou no dev e deixou `¿` na produção — lá o `\|` vem como `<mo>∥</mo>` nu, o
  `vmatrix` como `<mi>∣</mi>…<mo>∣</mo>`, e `x | |x|` agrupado num `mrow` que põe a barra do meio na
  borda (vira solta). Por isso TODA barra é candidata e os dois testes rodam DENTRO do container
  depois do deploy (receita: copiar o `server/` para um temporário do container, sobrepor os arquivos
  novos e rodar com `MOJ_SERVER_ROOT` — valida ANTES de subir). O mesmo passo conserta o **NOME DE
  FUNÇÃO** (`fix_names`): no pandoc 3.1 `\log`/`\sin`/`\max` vêm como `<mo>log</mo>` e o LibreOffice
  25.2 desenhava só a 1ª letra (`O(n \log n)` → "O(n l n)" no caderno); sai `<mi>log</mi>`. E a
  **TIPOGRAFIA da fórmula** (`fix_settings`, 24/09/2026 — "o texto entre $ sai com outro tamanho"):
  cada fórmula é um objeto do LibreOffice Math que NÃO herda nada do parágrafo nem do reference-doc;
  o `settings.xml` do pandoc só diz `IsTextMode`, e o Math desenhava em 12pt Liberation Serif —
  ausente na imagem, caía no **DejaVu Serif**. O script grava em cada `Formula-N/settings.xml` o
  tamanho do corpo (lido da default-style do `styles.xml`, isto é, do `caderno-reference.odt`), a
  família **CMU Serif** (`fonts-cmu`, asserção de build: o Latin Modern não tem grego e o `\alpha`
  caía no DejaVu Serif; sem o CMU, a do corpo) e índices/limites a 70%; ⚠ `FontVariablesIsItalic`
  DEPOIS do `FontNameVariables` (o nome zera o itálico). **Chave para depurar**: o LibreOffice NÃO
  desenha o MathML — traduz para StarMath e lê esse texto; `soffice --convert-to odt` e o
  `<annotation encoding="StarMath 5.0">` de cada fórmula mostram o que ele entendeu. Daí os
  **DELIMITADORES** (`fix_brackets`): `stretchy="true"` vira `left ( … right )`, que estica, e o
  pandoc 3.1 marca assim até o `(` comum — só estica em volta de conteúdo alto (fração, `\binom`,
  matriz, ∑), barras idem; par trocado (`[l, r)`, era ¿) vira literal; o `cases` ganha o fecho vazio
  (era a chave espelhada). E a **SINTAXE** (`fix_syntax`): `\#` (¿), `\&` (virava ∧), `\_` viram
  texto; e o **OPERANDO** (`fix_operands`): relação na ponta do grupo (`$\le 10^9$`, `$= 0$`, a
  coluna `&= …` do `aligned`, eram ¿) ganha o grupo vazio `{}` — na RAIZ, embrulhado num grupo só
  (lá cada filho vira uma linha do StarMath). E o **ÍNDICE SOZINHO** (`fix_scripts`): operador que
  ocupa sozinho um índice/expoente (`\mathbb{R}^+`, `\Sigma^*`, `x^-`) era ¿ — vira texto; só em
  msub/msup (munder/mover são limites e acentos). E as **IMAGENS** (`fix_images` + `--html-widths`,
  24/09/2026 — "não podem ficar gigantes nem sair da página"): ODT ignora o `img{max-width:100%}` da
  web, o pandoc punha PNG sem DPI a 1 px = 1 pt e o LibreOffice CORTAVA o que passava da página (13 das
  72 imagens de pacote da produção passavam do A4). Hoje o tamanho natural é o MENOR entre o do pandoc
  (DPI do arquivo) e o da web (px × 0,75 pt) — nunca maior do que já saía — com teto na área útil da
  página mestra do reference-doc (largura; altura a 90% do corpo); o `{width=50%}` do autor (que chega
  como `style=`, ignorado pelo leitor de HTML do pandoc) vira atributo ANTES do pandoc e sai como
  `rel-width`. Edita só a tag de abertura do `draw:frame` com `draw:image` (regex; fórmula é
  `draw:object`). A rota `_doc_html2pdf` (soffice direto no HTML) ainda corta imagem grande — hoje sem
  imagem nos documentos que a usam. Fail-open
  (erro = PDF como antes); o `build-ensaio-pdf.sh` faz o mesmo passo. Testes: `smoke-odt-math-bars.sh`
  (papéis, tipografia, `--fix`, imagens) e `render-docs.sh` (nenhum `¿` e nenhuma imagem além da área
  útil, no papel). Sem conserto pelo MathML:
  **acentos** (`\bar`, `\hat`, `\vec`, `\overline`…) — o importador do 25.2 escreve o acento SEM NOME
  no StarMath e ele some (hoje sai como sinal solto acima, `csup`); o **primo** (`f'`) vem do DejaVu
  Sans (nenhuma fonte Computer Modern da imagem tem o `′`). O **`::: center`** do enunciado (`<div class="center">`; no site é o `.center` do ui.css) o
  pandoc DESCARTA no ODT — tudo saía à esquerda: o `lib/odt-center.lua` (`--lua-filter` do
  `_doc_html2pdf_odt` e do `build-ensaio-pdf.sh`) dá ao bloco o `custom-style` `Center` (parágrafo
  do reference-doc: centralizado, sem recuo) e desmonta a figura de dentro em imagem + legenda em
  itálico (o estilo de figura não aceita `custom-style`). O ESTILO da rota
  ODT vem do **`etc/caderno-reference.odt`** (`--reference-doc`; ODT ignora CSS): corpo
  JUSTIFICADO + Preformatted Text com fundo/borda (a caixa dos exemplos) — receita de
  regeneração comentada no `contest-docs.sh`. O caderno prefere o **PDF próprio** do problema; a **capa** tem 2 modos (PDF enviado ›
  markdown com marcadores `{{…}}`) — desde 25/09/2026 a capa PADRÃO também é template (`etc/cover.<lang>.md`,
  reproduz a de antes pixel a pixel; blocos com `{{N_PAGES}}`/`{{SITES}}`/`{{NOTE}}` vazio somem) — e é
  **regerada no fim** com o total real de páginas. **Todo PDF gerado tem o gêmeo `.odt`** (`fmt=odt`,
  só admin/chefe): a rota HTML virou HTML→ODT→PDF (o `.odt` É o intermediário; medido: PDF idêntico ao
  direto) e a rota pandoc guarda o ODT dela (`_doc_html2odt` = a metade pandoc, a MESMA do miolo); o do
  caderno traz a capa editável (Title/Subtitle/Center) + os enunciados. Templates (capa, info sheet) no
  editor do MOJ com aba por idioma; salvar o texto IGUAL ao padrão (ou só espaço) apaga a cópia do
  contest. Testes: `render-docs.sh` (real), `smoke-contest-docs.sh`, `smoke-docs-tab.js.sh`. **O corpo TAMBÉM segue o idioma do documento** (2026-09-15, revoga o "PT/EN é só o
  chrome"): `_doc_probs_l`/`_doc_stmt_file` pegam `enunciados/<skey>.<lang>.html|pdf` › tradução do
  banco › PT, o editorial lê `docs/solucao.<lang>.md` › `solucao.md`, o título vem de
  `titles[<lang>]` — idioma sem tradução CAI NO PT, nunca sai só a capa localizada.
  `publish` escreve `resources.json` (seção "Prova") e opcionalmente a notícia com anexo; o gate
  de download é do handler (`/contest/doc`: não publicado ⇒ **404** p/ quem não é admin/chefe).
- **Checklist pré-prova** (`handlers/contest/admin/preflight.sh`): a lista que a **🏁 Central**
  do painel renderiza — `{id, level:ok|warn|fail, label, detail}` + `summary`. Feature de contest
  nova que possa dar errado no dia da prova **ganha uma checagem aqui**, com o `id` no mapa
  `TARGET` do `central-tab.js` (é o botão "resolver →") e uma asserção em
  `server/test/smoke-preflight.sh`. `fail` significa CRÍTICO (a prova não deveria começar assim) — mas o checklist é CONSULTIVO: nada no
  login/submit o consulta, e a tela diz "crítico", não "bloqueia" (2026-09-18: um professor leu
  "BLOQUEIAM a prova" e achou que o sistema travaria). Use `warn` p/ escolha
  legítima (isento de gate declarado, coorte privada) e nunca transforme configuração
  deliberada em aviso eterno. Libs pesadas (rodadas) só são `source`adas dentro do `if` que
  precisa delas: o handler roda a cada abertura da Central. **Checagem de MÓDULO só roda com o
  módulo ligado** (`mod_on`: `ua_gate site_lock session_single mlinux site_short`=maquinas,
  `next_round reg_warmup`=rodadas, `docs`=documentos, `balloons balloons_freeze`=baloes,
  `cohorts reg_cohorts`=coortes, `registration reg_*`=inscricoes, `tov`=sedes, `telao`=telao — chave do Animeitor e última conferência) e a checagem
  `modules` avisa módulo DESLIGADO com dados (`mod_detect`). Checagem nova de módulo entra
  dentro do `if mod_on`, e o fixture do `smoke-preflight.sh` liga todos. **Checagem nova nasce
  TRILÍNGUE**: `add3 <id> <level> <label> <detail> <label_en> <detail_en> <label_es> <detail_es> [action]`
  (a Central escolhe pelo idioma da interface; o `add`/`add2` antigos SAÍRAM — o `finish.sh` usa o mesmo
  `add3` e os bloqueadores de rodada, `_add <code> <pt> <en> <es>`; parte de texto que vem de `$(…)` é
  calculada UMA vez em variável e montada por idioma; `i18n-coverage.sh` barra a volta do helper só-PT).
  `action` põe um BOTÃO no item —
  (`stop_first`, 03/10/2026: prova ICPC com problema que segue julgando depois do 1º erro — lê `stop_when`/`tests` do
  json servível, sem abrir pacote; json antigo sem o campo = desconhecido até o `reindex-all.sh`.) `apply_titles` (item `prob_names`,
  03/10/2026: nome = título do banco em outro idioma que o da prova → `POST /contest/admin/problems {action:"apply_titles"}`) e `warm_judges` (`judges_warm`: juiz frio × problema, `lib/judge-warm.sh`, e o
  `POST /contest/admin/warm-judges`; núcleo `jw_warm`, o mesmo do `bin/warm-judges.sh` que roda SOZINHO (só contest de PROVA,
  `CONTEST_PRIORITY` prova/super — lista fica com o botão) na
  promoção de rodada (destacado) e ~15 min antes do início (judged `prestart_warm_sweep`, um `grep` p/ todos os
  confs, carimbo `var/.warm-prestart`; `AUTO_WARM_JUDGES=0` desliga e o `test/fixture.sh` o exporta — o processo
  destacado usaria o run/ real; teste `smoke-warm-auto.sh`); botão fixo também na Situação; teste `smoke-judge-warm.sh` + caso `central` do
  `admin-inplace.js.sh`).
- **MÓDULOS DO CONTEST (`lib/modules.sh`, 2026-09-05)** — grupos de recursos que o admin LIGA por
  contest (`CONTEST_MODULES=a,b` no conf, `%q` escapa a vírgula ⇒ `mod_raw` tira as barras; ausente
  = nenhum). Catálogo ÚNICO `MODULES=(sedes maquinas rodadas documentos baloes coortes inscricoes
  telao classificacao virtual esqueletos)`, espelhado em `web/contest/admin/modules.js` (paridade testada em
  `smoke-admin-nav.sh`); `mod_on/mod_any/mod_list_json/mod_set/mod_detect/mod_requires_ok`. **PRÉ-REQUISITO
  (07/10/2026)**: módulo que não funciona sem outra configuração NÃO LIGA sem ela por NENHUM caminho (painel Módulos, ação
  que grava o artefato e religa o módulo, criação/duplicar/template, CLI) — `mod_requires_ok` é a fonte única (catálogo
  GET `requires`, 422 com o código, Central `modules_requires`): `inscricoes` exige `USERS_FROM` (contas do treino;
  `requires_shared_users` — sem elas `reg_gate_active` também não vale), `esqueletos` exige o editor
  (`editor_required`) e `virtual` exige um contest que PODE virar virtual (`virtual_not_eligible` + `reason`: o portão
  `vr_load` menos módulo desligado/prova rodando/placar congelado — era um laço à parte no `admin/modules.sh`); a
  conversão p/ contas próprias desliga `inscricoes` junto. A CRIAÇÃO decide `inscricoes`/`esqueletos` pelo spec (422)
  mas o `virtual` só com o contest no disco: depois do `mv`, se não puder, o módulo nasce DESLIGADO e a resposta traz
  `modules_skipped` (web e CLI mostram). **Mostrar o botão = a regra que DEIXA fazer**, nunca o conf/arquivo sozinho
  (07/10/2026: o `blablabla` mostrava o Virtual com problema privado; o `ta_fac_profs_202602` o "Inscreva-se" com o
  módulo desligado): `virtual_url` do `/index/contests` = `vr_load` num cache por evento (`run/index-virtual.tsv`,
  conf + carimbo `.treino-list-dirty`), o placar pergunta ao `GET /contest/virtual`, e a inscrição usa `reg_in_force`
  (roster ∧ módulo ∧ `USERS_FROM`; base do `reg_gate_active`) na home e na rota do competidor. Textos pt/en/es dos
  pré-requisitos: `web/shared/module-requires.js`. Dependência nova entra lá. O módulo decide
  nav/painéis/checagens/cartões **E, desde 03/10/2026 (decisão do Ribas), se a REGRA vale**: desligado, o artefato no
  disco não vale — `maquinas` (gate de UA inclusive o `LOGIN_UA_SUBSTRING` legado, sessão única, trava de sede; o
  `admin/modules` solta os IPs presos ao desligar), `sedes` (prorrogação), `inscricoes` (o roster "só inscrito entra"; o
  alias do time segue), `coortes` (corte do placar), `baloes` (tarefas do staff; o carimbo do reconcile anda mesmo assim
  — senão o porteiro declinaria a fila p/ sempre — e religar faz a varredura completa). O corte mora no LEITOR de cada
  artefato (`ug_expected`/`ug_expected_map`, `sl_enabled`, `time_override_end`/`contest_end_all`, `reg_gate_active`,
  `ch_get`/`ch_ctx`/`sc_users`/`stats-gen`/`build.sh`, `pr_reconcile_balloons`) e nos espelhos do porteiro (`mod_on`,
  `ch_ctx`, `override_end`/`end_all`). `mod_on` é ZERO fork (`conf_value_to`, nameref). **Desligar nunca apaga
  dado** (o painel avisa; `detected` mostra que há arquivo). Teste: `smoke-modules-off-rules.sh`. ⚠ Deploy: contest com
  artefato e módulo DESLIGADO perde a regra — `server/bin/contest-modules-detect.sh` (dry-run) antes, `--apply` nos vivos. **Gravar o artefato de um módulo LIGA o
  módulo** (`mod_enable <c> <id>`, união idempotente, auditado `modules-auto`) — cada handler chama
  no ponto de escrita (rounds/cohorts/ua-gate≠off/site-lock/nutella/docs/registrations/classify/
  config/time-overrides/webcast/team-assets); GET nunca liga; desligar é sempre manual. Handler novo
  de módulo ⇒ `mod_enable` ao gravar + asserção no `smoke-contest-modules.sh` (seção mod_enable). Rota `admin/modules` GET/POST; `basic` e
  `settings` expõem `modules[]`. **Spec UNIFICADO** (`cc_apply_modules_spec`/`cc_modules_spec` em
  `lib/contest-create.sh`): `spec.modules = {id: true | {on?, …seção…}}` — seção com `on:false` não liga o módulo
  NEM grava os dados/variáveis dela (`_sec` e o `msec` do conf; o `on` se testa com `!=`/`==`, nunca com `//`, porque
  `false // ""` dá "") — cada seção grava pelo
  MESMO arquivo/conf que o painel edita (formato no cabeçalho da função); export devolve só módulos
  ligados, dados reeditáveis, NUNCA segredo (chave nutellaboot, chaves de webcast → o create gera
  chaves NOVAS a partir de `views`); template tira `rounds/active/time_overrides`; duplicate desloca
  o plano de rodadas pelo delta das datas. Compat: `colors/regions/teams_meta` no topo seguem
  aceitos. Contests antigos: `server/bin/contest-modules-detect.sh [--apply]` (uma vez).
  **Classificação por catálogo** (`docs/CLASSIFICACAO.md`): vários ESTÁGIOS por contest (`final-br`, `pda`,
  `mundial`), cada um com o seu motor; `admin/classify.sh` só executa script da allowlist `CL_ENGINES`
  (`lib/classify.sh`) e o catálogo `score/classify-catalog.json` dá estágio padrão, chip, rótulos pt/en/es e
  semente (paridade testada no `smoke-contest-modules.sh`). Motor novo = script + 1 linha + entrada no catálogo +
  smoke; contrato de rc 0/1/2 config/3 recusa, `--check`. **Override manual** (`exclude`/`withdraw`/`add`/
  `override_undo`, motivo obrigatório e interno) fica SEPARADO do `result` do motor e sobrevive ao re-apply; a
  composição (motor − retirados + manuais) é UMA regra jq, `CL_JQ`. Placar e relatório leem o ESTÁGIO (um chip
  por estágio; `ext:` = time de fora do placar, só no `classificados.html`), nunca o motor. Motores: `sbc-fase1`
  (`classify-br.sh`) e `latam-pda` (`classify-pda.sh`: região/país das capturas do LOGIN — fora do padrão = recusa
  rc 3; geográfica do PDF em INTEIROS; lista de espera + `promote_next`; teste `smoke-classify-pda.sh`) e
  `latam-mundial` (`classify-mundial.sh`, no contest do Campeonato; prêmios informativos; `smoke-classify-mundial.sh`) e
  `manual` (`classify-manual.sh`, seletiva: o painel mostra o placar e cada promoção é um `add` com motivo opcional, até
  `slots` — 409 `slots_full`; o `add` aceita também as vias do catálogo (menos `comite`) e as da `config.labels` do estágio,
  e `relabel {id, via}` troca só a via de um `add` — a regra é o `_via_ok` do handler, espelhado no `viaOptions` do painel;
  `config.via_order` opcional ordena as seções; o formulário do painel só mexe em `slots` e preserva o resto da config;
  `smoke-classify-manual.sh`).
  Testes: `smoke-contest-modules.sh` (57), `smoke-preflight.sh`, `smoke-contest-create.sh`.
- **MÓDULO `esqueletos` (esqueleto de código no editor do time, issue #40 do Alex Orozco, 30/09/2026)**:
  no contest o editor abre VAZIO (o time escreve o código DELE por completo — o PR #34 foi recusado por isso);
  o módulo é o opt-in. `lib/esqueletos.sh` (no prelúdio): `esq_effective` = `mod_on esqueletos` E `SHOWEDITOR != 0`,
  por `conf_value` (zero processos) e conferido na LEITURA; `contests/<c>/esqueletos.json` guarda só o que o admin
  TROCOU (`{langs:{<lang>:{mode:"custom",code}|{mode:"off"}}}`) — o PADRÃO mora só em `web/shared/languages.js`.
  O módulo EXIGE o editor nas DUAS direções, em toda porta: `admin/modules` (422 `editor_required`),
  `admin/settings` `show_editor:false` (409 `module_needs_editor`, ANTES de gravar qualquer campo), `cc_create`
  (criar/duplicar/template, 422) e o próprio `admin/esqueletos` (gravar liga o módulo). Rotas:
  `/contest/admin/esqueletos` (set/off/reset, 64 KB por linguagem, linguagem = `PLATFORM_LANGS` + o que o contest
  declara) e `/contest/esqueletos` (o time; 404 `module_off` fora do efetivo); o `/contest/userinfo` diz
  `code_templates`. Web: painel **Prova › Esqueletos** (`esqueletos-tab.js`; módulo num grupo COMUM — o
  `panelVisible` não olha o grupo), `contest.js` usa `web/shared/editor-skeleton.js` (a regra: personalizado ›
  padrão; `off` e `function_langs` = vazio; troca de linguagem só com o texto intacto; **trava do esqueleto intacto
  só na TELA** — o `/submit` não a aplica). Fora do preset "Maratona"; a Central (`esqueletos`) dá fail sem editor,
  warn em ICPC e com Java `public class` (o editor envia `solution.java`). ⚠ ARG_MAX: esqueletos somam centenas de
  KB — o export (`cc_modules_spec`/`cc_export_spec`) e o GET de template passaram a levar módulos/templates por
  ARQUIVO (`--slurpfile`/`ok_json_slurp`); seção nova grande em spec segue o mesmo caminho. Testes:
  `smoke-esqueletos.sh` (36), `smoke-esqueletos.js.sh`. Doc: `MANUAL-ADMIN` §1½ (pt/en/es).
- **FUSO (2026-08-06)**: a imagem é debian-slim **sem TZ** ⇒ o servidor rodava em UTC e TUDO que
  ele escrevia p/ humano saía 3 h adiantado (DM do convite, preflight, caderno, relatório). Hoje
  `lib/common.sh` faz `export TZ="$MOJ_TZ"` (default `America/Sao_Paulo`, em `etc/common.conf`) e
  o que fala DE um contest usa **`fmt_epoch <epoch> <fmt> <contest>`** + **`contest_tz`**
  (`CONTEST_TZ` no conf, validado contra o zoneinfo — nome inválido faria o `date` cair mudo em
  UTC). Epoch nunca muda: o fuso é só renderização. Script standalone (`score/report-gen.sh`) não
  herda o common ⇒ exporta o TZ ele mesmo. **Quem GRAVA `CONTEST_TZ` passa por `tz_canon`** (03/10/2026:
  Regras e criação — que antes descartava calada o fuso do assistente; export/duplicate/template o levam): a
  imagem é Debian trixie SEM `tzdata-legacy`, e o Chrome sugere nomes antigos (`America/Buenos_Aires`,
  `Asia/Calcutta`), até p/ o fuso do próprio navegador — o `tz_canon` os troca pelo atual pelas linhas `L` do
  `tzdata.zi`. `MOJ_ZONEINFO` (default `/usr/share/zoneinfo`) é a árvore que valida (o teste usa uma falsa).
  Na tela, as sugestões são `tzSuggestions()` (`settings-editor.js`): todos os fusos do navegador, o dele em
  1º — a lista fixa de 11 fusos do Brasil fez o organizador do Chile (TCP 2026) usar `America/Belem`. Testes:
  `smoke-contest-tz.sh`, `smoke-settings-groups.js.sh`.
- `contests/<c>/conf` é *sourced* → criação/edição escreve com `printf %q`.
- **Contest de DEMONSTRAÇÃO (`DEMO=1`) e o `/contest/admin/seed`** (2026-08-24): quem desenvolve
  cliente de placar (o **Animeitor**) precisava de uma prova acontecendo p/ ter dado — o juiz mock
  só devolve `Accepted,100p`, o `/contest/set-verdict` sobrescreve mas não CRIA submissão, e o
  fixture de 2000 times do `test/load/` foi ad-hoc e apagado. A rota povoa times e submissões
  SINTÉTICAS pelos **mesmos escritores do veredicto real** (`user_history_append` +
  `metrics_recompute` + `score/build.sh`), então o resultado é indistinguível p/ placar,
  estatística, webcast e balões. **A trava é `DEMO=1` no conf** — gravada só na CRIAÇÃO
  (`demo:true` no spec; não há toggle) e sem ela a rota é **403 `demo_required`**: submissão
  sintética em prova de verdade é dado envenenado. Duas coisas que o gerador tem de acertar e
  falham EM SILÊNCIO: o **probid canônico** (`PROBS[i+4]` = `SC_CANON`; outra grafia deixa a
  célula em branco no placar enquanto estatística e webcast seguem mostrando) e a **janela
  determinística** (a parte "decorrida" depende do relógio — é arredondada a minuto cheio e
  `window_minutes` a fixa, senão o mesmo `seed` dá placares diferentes e ninguém reproduz bug de
  telão). Receita fim a fim em `docs/WEBCAST.md`; teste: `smoke-contest-seed.sh`.
- **Telão: API do ANIMEITOR (2026-09-21)** — doc completa em `docs/ANIMEITOR.md`. ⚠ **24/09/2026: o serviço mudou o
  contrato** — os templates de mídia (`photo_url_format`/`sound_url_format`) passaram do contest para o **EVENTO** e o
  contest ficou estrito (`unknown field` = 400 `invalid_json`, a publicação parou): `an_event_json` os manda, `an_resolved`
  não. O mock ESTRITO é a cópia do contrato — a cada versão do serviço confira o `/internal/openapi.json` contra ele. O Animeitor 2.1.0 (Emilio) tem API
  própria e o sentido INVERTEU: o MOJ EMPURRA evento/placares/sedes/runs/relógio (`lib/animeitor.sh`, rota
  `/contest/animeitor/api`, gate `is_animeitor || is_admin`); o zip do BOCA (`docs/WEBCAST.md`) ficou LEGADO, dobrado
  na tela. Regras que doem se quebrarem: (1) **nunca `PUT`** — é substituição total e zera o `salt` ⇒ troca os links
  de revelação já entregues; é `POST` e, no 409, `PATCH`; (2) o servidor deles **não avança o relógio** ⇒
  `daemons/animeitor-feed.sh` (relógio 1 s, runs 2 s só se algum `history` mudou, roster a cada 60 s por
  assinatura), processo À PARTE — o `judged` nunca espera a rede do telão; (3) run tem **id inteiro estável**
  (`var/animeitor-ids.tsv`, só apêndice; `score/telao-runs.sh` é a FONTE ÚNICA das runs/flags p/ a API e p/ o pacote
  BOCA — duas cópias da regra Y/N/X/? seriam dois placares no telão); (4) `codes` = o regex existente SÓ se ele
  reproduz o recorte do MOJ no roster, senão lista exata (coorte/sede por campo da conta não é regex); (5) evento
  que já existe lá e não é nosso só com `adopt`, e `reset` só do que o `managed` diz que criamos — o servidor é
  compartilhado; (6) credencial em `secrets/animeitor.cred` via `-K <(printf)` — a última linha do `an_curl` é `HTTP <código>
  <rc do curl> <erro do curl>` (-1/-2/-3 = o pedido nem saiu) e o `an_neterr` a traduz em código + frase (`tls_expired`,
  `connect`, `timeout`…: publicação, runs, teste, reveal e `last_error` dizem o MOTIVO; a tela traduz pelo código, `netText`
  de `web/contest/animeitor/api-section.js` — 23/11/2026, o certificado do servidor do Animeitor vencera e era "HTTP 000"
  mudo); links de revelação buscados ao vivo
  e nunca gravados; (7) **reveleitor nas sedes**: um interruptor do `.animeitor` (`reveal-release`) e aí
  `GET /contest/animeitor/reveal` dá a cada `.cstaff`/`.staff` SÓ os links da sede dele (`staff_regions`, agora na
  `lib/print.sh` — fonte única com os comandos do mlinux), em todos os placares; **fail-closed** sem sede (link é
  credencial — diverge de propósito do "sem filtro = vê tudo" das telas de leitura); botão `Reveleitor` na barra
  via marcador sem fork; o MESMO interruptor tranca a revelação EMBUTIDA da sede (`site_reveal_open`: com evento
  publicado, full `scope=mine` + botão Revelação do `.cstaff` só depois dele — TCP 2026, 03/10/2026, a sede abriu a
  cerimônia do MOJ antes do Reveleitor); o placar Geral SEMPRE leva a sede de TODOS os times (`whole`, "Geral") e o link dela
  NUNCA vai ao staff (só admin/`.animeitor`); a organização vê os links ANTES de liberar, com quem receberá cada um
  (`?links=1` → `links.sites[].recipients`, `an_link_recipients`; leitura auditada); a Central confere placares × sedes
  publicados (`telao_sites`, sem rede — TCP 2026, 03/10/2026: esqueceram a sede Geral) e o `save` recusa regex vazia; (8) **prorrogação por sede é MASCARADA p/ o telão**: o relógio enviado tem teto no
  `contest_end_all` (fim da ÚLTIMA sede), só p/ o Animeitor — o resto do MOJ não muda (memo de 5 s devolvido por
  VARIÁVEL: por `$(…)` o memo morre no subshell e vira um jq por segundo). **Custo medido** (2.000 times): 4 % de um
  núcleo por contest ocioso, 22 % em rajada de 10 veredictos/s, ZERO efeito na latência das rotas (processo à parte);
  serial entre contests ⇒ ~4 simultâneos antes de o relógio pular segundos (aí: paralelizar por contest). 404 no
  relógio = evento apagado lá ⇒ zera managed/sent e republica. (9) **CHAVE DO MOJ** (25/09/2026):
  `$ANIMEITOR_CRED_FILE` (`run/secrets/animeitor.cred`) vale p/ todo contest SEM chave própria e SÓ no servidor padrão
  (`$ANIMEITOR_URL`; `an_cred_source` decide pela URL que a requisição de fato usa) — nunca volta p/ a tela, nem o
  usuário; a própria do contest vence. Credencial COMPARTILHADA ⇒ o serviço não separa mais os contests: o registro
  `run/animeitor/events.json` (`an_reg_set`, flock) é o dono de verdade — nome de evento de outro contest = 409
  `event_taken` ANTES de qualquer request, e a chave do MOJ não faz `adopt` de evento de fora (`adopt_forbidden`).
  **Prefixo `moj-`** (04/10/2026, regra do Emilio): com a chave do MOJ o evento NOVO nasce `moj-<nome>` — aplicado
  SÓ no `an_cfg` (o `event` é o efetivo; `event_set` = o digitado); evento que o `managed` diz ser deste contest
  (`x` ou `moj-x`) segue com o nome, mesmo trocando de chave; o `config` confere o nome efetivo antes de gravar e o
  `an_publish` barra o resto (`event_prefix_required`).
  Caminho novo que toca evento lá ⇒ passa pelo registro. (10) **CONFERÊNCIA** (`an_verify`): rota PÚBLICA
  `runs_secret` com Bearer = a chave da sede (o `secret` do `revelation_urls`, ao vivo, nunca gravado); compara as runs
  vivas + as removidas (X) sede a sede (regex da sede por `grep -P` sobre os logins; mesmo regex = 1 consulta), marca
  p/ reenvio sob o lock do push (`_an_sent_fix`) e grava `var/animeitor-verify.json` SEM chave nem resposta; `final` =
  ok + prova encerrada p/ todas as sedes + nada pendente (o "validado" do reveleitor). O alimentador a roda DESTACADA
  (um GET por sede não pode segurar o relógio dos outros contests). ⚠ Campo com regex/nome indo de jq p/ bash: **nunca
  `@tsv`** (ele escapa a barra invertida e o `\-` do login escapado virava `\\-` — a sede não casava ninguém e a
  conferência dizia "ok, 0 conferidas"): `@base64` por campo. Testes: `smoke-animeitor-verify.sh`,
  `smoke-animeitor-key-verify.js.sh`. ⚠ URL de botão da nav NÃO leva `#hash` (o `navHref` cola `?c=` depois) — use query. Armadilhas pagas aqui: `for b in "$W"/b.*` não expande (os handlers rodam com `noglob` ⇒ `find`);
  `awk 'NR==FNR{…}' vazio arquivo` casa o 2º arquivo inteiro (1º arquivo por `getline`); `> "$f.tmp.$BASHPID"` num
  pipeline expande no FILHO (resolver o nome ANTES). Mock ESTRITO `animeitor-mock.py`; servidor real só em evento
  de teste próprio, apagado no fim.
- **Integração NUTELLABOOT (máquinas mlinux, 2026-08-30)** — doc completa em
  `docs/NUTELLABOOT.md`. ⚠ **O serviço virou NutellaBoot 3 e o MOJ estava QUEBRADO contra ele
  (21/09/2026)**: comando por máquina ia a `POST …/machines/{mac}/commands`, que NÃO existe (405); o
  de frota ia sem `targets` a uma rota que ainda exige console (400/401); e só se aceitava chave
  `nb3a_` (administração), quando a integração documentada usa `nb3s_` (**serviço**, com escopos e
  glob de imagens — e que leva 401 em `/whoami` e na listagem `/site-images`). Hoje: comando SEMPRE
  pela rota da sede (`{command, target:"all"|[mac]}`), "todas" = uma ordem por sede DO CONTEST (nunca
  a frota do serviço, que tem sedes de outros eventos), `nb_key_kind`/`nb_images`
  (`NUTELLABOOT_IMAGES` no conf) em `lib/nutella.sh`, preflight que não depende do `/whoami`.
  **Lição: o mock aceitava qualquer POST/PUT e escondeu os dois comandos por semanas — o
  `nutella-mock.py` agora é ESTRITO como o serviço (conferido na 26tete); mock permissivo de serviço
  externo é dívida.** O essencial: chave por contest em
  `contests/<c>/secrets/nutellaboot.key` (600; **nunca** no conf nem em argv — o curl da
  `lib/nutella.sh` recebe o header por `-K <(printf …)`, molde do mojinho-api); coletor
  `score/nutella-gen.sh` agrega POR SEDE + rollups pela árvore de regions.json (idioma do
  stats-gen) em `var/nutella.cache.json`; rota `/contest/nutella` (GET escopado p/
  `.cstaff`/`.staff`; POST config/collect/push-roster/command — **comando é fail-closed**:
  staff sem escopo explícito = 403); view única `web/lib/mlinux-view.js` p/ painel
  (Máquinas › mlinux, módulo `maquinas`), página avulsa `/contest/mlinux/` e o `mlinux.html` do relatório
  (SEM MAC/teams/_rows). **Relatório 2.0 (01/09)**: o coletor deriva POR MÁQUINA só dos
  pontos DENTRO da prova (samples com `since/until`; bruto em `var/nutella-raw/` +
  `--reaggregate`), casa máquina↔time pelo `machine_id` do UA do login (`var/access.log`)
  e guarda por sede só somas/contagens (`pop`, `ram_bands`, `ed_adopt`, `profiles`,
  `pressure`, `rank_ed`); `sc_place_map` (score-common) é a posição no placar dos dois
  consumidores (relatório e coletor). **NutellaBoot 3 (21/09)**: séries em LOTE (1 request por sede, NDJSON,
  `limit=5000` ⇒ sem reamostragem; fallback por máquina no 404; o leitor junta os DOIS leiautes de bruto e
  o `--reaggregate` do bruto antigo tem de dar o MESMO cache), cadência pelo `interval_s`, e a telemetria
  do agente novo (`health{…}` com `agent_new` de DENOMINADOR, `psi_*`, `model_tm`, `alert_kinds`) — tudo
  SOMA+N e tudo OPCIONAL do coletor à tela (frota mista é o caso real; `smoke-mlinux-view.js.sh` prende
  cache novo × antigo). Sedes da coleta = times do roster ∪ logins com o UA da imagem ∪ imagens listadas à
  mão (o roster do serviço pode estar VAZIO — estava, em todas, em 21/09). ⚠ Lição: **filtro que descarta
  o vazio esconde a falha** — "nenhuma sede casa" mascarava serviço mudo/URL errada; hoje sede sem resposta
  vai p/ `skipped` (o painel avisa) e, sem nenhuma, a coleta FALHA e o cache anterior fica. **Elo pelo MAC +
  binding no login**: o UA do agente novo termina no MAC (`…/<boot_id>/<mac>`, `machine_id = md5(MAC)`); o
  coletor liga máquina↔time por MAC › mid/boot › mid único › `binding` do serviço (só se o time é da sede), e
  o LOGIN publica o `binding` (`lib/nutella-bind.sh`: fila em `var/nutella-bind.queue` + drenador DESTACADO,
  no máx. 1 a cada 10 s — o login nunca espera o serviço; dedup em `var/nutella-macs.tsv`; trilha em
  `var/nutella-bind.log`; `NUTELLA_BIND=0` desliga; imagem do UA tem de ser sede DO contest; `push-bindings`
  = replay do access.log — `nb_bind_replay_lines`, que o `config` também roda sozinho ao gravar a chave/religar o
  vínculo com logins já feitos). ⚠ **A chave de máquina GRAVADA não mudou** (`m:<mid>/<boot>` em sessão/
  submit-origin): trocar formato no meio de uma prova faz sessão antiga × requisição nova divergirem — a
  identidade estável (`m:<mid>` quando o mid foi visto com MAC) é só na APURAÇÃO (`lib/anomalies.sh`);
  bash (`sess_machine_key`) e jq (`mkey`) continuam gêmeos. Teste de processo destacado: pergunte ao LOCK
  (`flock -n`), não ao `pgrep -f` (ele casa com o shell que roda o teste). **Webhooks de alerta**: `POST
  /hooks/nutella?contest=<c>` (`handlers/hooks/nutella.sh`) é a ÚNICA rota sem Bearer que ESCREVE — autentica
  por HMAC do corpo cru (python3 stdlib, segredo e corpo lidos de ARQUIVO; nunca `openssl -hmac <segredo>` em
  argv), responde **401 opaco** p/ tudo que não autentica (rota pública não é oráculo de existência) e só
  depois valida imagem/MAC; `at` do corpo assinado dá o frescor, (evento,id,mac) dá a idempotência. Alertas →
  `var/nutella-events.log` → `events[]` do `/contest/admin/anomalies` (`machine_alert`, chave `m:md5(MAC)`) +
  DM ao dono SÓ durante a prova e com teto. `webhooks-install` exige chave admin e recusa atropelar webhook
  alheio (o PUT do serviço substitui a lista). **Protocolo fase 1 (em produção desde 21/09 à noite)**: `/whoami`
  e `/site-images` respondem à chave de serviço (o que ela lista É a lista do evento — `NUTELLABOOT_IMAGES`
  opcional); erros com `code` (`nb_code`; 404 só é noroster com `user_not_in_roster`); 429 + `Retry-After`;
  webhooks POR ENTRADA (POST/DELETE por id, `var/nutella-webhooks.json`; sem chave admin, sem `force`); `delivery`
  no corpo = chave de dedup; `webhook.test` → 200 sem registro; `machine.rebooted/offline/online` na trilha
  (`machine_event`); `NUTELLA_BIND_ROSTER=1` = `create_roster_entry` opt-in; `push-bindings` em LOTE
  (`PUT …/bindings`); `command-status`; `agent_version`; gzip no lote. Mock: sem o arquivo `legacy` é o protocolo
  novo. ⚠ Duas vezes a mesma armadilha: função chamada por `$(…)` roda em SUBSHELL — variável global
  "de retorno" (NB_BIND_CODE) morre lá: devolva por stdout; e `for f in "$W"/*.tsv` sob `noglob` = literal
  (`find`). O jq do coletor mora em VARIÁVEIS — o
  `jq-portability.sh` não o compila: rode os smokes com o jq 1.7 antes de deployar. Teste
  com mock: `smoke-contest-nutella.sh`. Comando novo se valida na imagem de TESTE `26tete`,
  nunca numa sede real. **Trava de tela (06/11/2026)**: mora no SERVIDOR do nutellaboot; só
  `POST …/lock|unlock` (ações `lock`/`unlock` do `/contest/nutella`, botões 🔒/🔓 do painel) a mudam —
  `cantouch`/`donottouch` por `…/commands` voltam na mesma volta do long-poll e saíram da lista do painel.
  `precontest` ("Iniciar prova") e `cleanhomenow` APAGAM as homes: o painel pede o id da sede digitado.
- **PAINEL DO TREINO: admin × super-admin e AÇÃO DE VÁRIOS ALVOS (16/10/2026)** — um `.admin` comum deslogou 1.310
  contas de uma vez (ele mesmo e o super-admin no meio), e as `/ops` aceitavam o `.admin` LOCAL de qualquer contest.
  Portões em `lib/auth.sh`: **`require_treino_admin`** (sessão DO TREINO + `.admin`) e **`require_treino_superadmin`**
  (+ `SUPERADMINS`). Rota de PLATAFORMA nunca usa o `require_admin` cru (ele é das `/contest/admin/*`, cujo contest é
  o da sessão): `/ops` de escrita (judge-config POST, judge-cache, judge-reset, calib-cancel, updateproblemset) e o POST
  da Fila = super; `/ops` de leitura = admin do treino. **Ação de vários alvos = `lib/admin-bulk.sh`** (deslogar,
  travar, por IP):
  - quem chama, conta de papel e super-admin NUNCA entram (`skipped` com motivo);
  - deslogar 1 alvo direto; 2..20 com prévia; 21+ só o super; teto 5000;
  - travar e IP só o super, sempre com prévia;
  - a prévia devolve `plan_id`, a assinatura da ENTRADA (nunca o estado vivo das sessões — com aula rolando ele mudaria
    sempre), e executar exige `plan_id` + `confirm:<need>`; a folga é zero até 20 contas e ±5 % acima;
  - a varredura é UMA passada (`grep -f` com os padrões em arquivo);
  - o detalhe vai p/ `var/admin-actions/`, o audit leva uma linha curta e há aviso aos super-admins (DM/grupo).
  Ação nova de vários alvos usa a lib. O `contest-remove` é do dono ou do super, com `confirm` = o id. Teste:
  `smoke-treino-admin-guard.sh`. Doc: `docs/ADMIN.md` §11.
- **AUTORIA É ATIVIDADE DO TREINO (28/10/2026)** — as rotas de autoria (`/problems/*`, `/orgs/*`) e a gestão do acervo
  seguem estas regras. Os gates de autoria identificam pelo LOGIN (`require_problem_edit`/`_view`,
  `owners_visible_for`), e o mesmo nome em outro contest é outra conta: todo criador tem um `<criador>.admin` LOCAL,
  isento do host-lock.
  (1) O **`router.sh`** corta os segmentos **`problems` e `orgs`** com **403 `author_treino_only`** p/ sessão com
  `SESSION_CONTEST != treino` (choke único; todo handler desses segmentos exige auth; 403 uniforme; recusa auditada
  com teto de 5 min por login+rota, molde do team-host-block; vale também com a trava de host afrouxada —
  `run/team-host-lock` observe|0).
  (2) A GESTÃO (`org_can_manage`/`coll_can_manage`) é do dono OU do **`is_platform_superadmin`** (SUPERADMIN numa
  sessão DO TREINO — o `superadmin_login` só confere o nome), e a flag `can_manage` de `orgs/list`/
  `problems/collections` usa o MESMO predicado (a tela não oferece o que a API recusa). **`is_platform_admin`**
  (treino + `.admin`) é só VISIBILIDADE (nome/roster de org em `orgs/get`/`orgs/members` GET e `/judge/list`) — nunca
  concede gestão. **Org IMPLÍCITA nunca aceita "gestão" por `/orgs/create`**, nem do SUPERADMIN (a regra do
  `/orgs/members`).
  `/admin/synctreino` e `/judge/list` (ações de plataforma) usam `require_treino_superadmin`/`require_treino_admin`. O
  `moj`/editor web logam no treino; o `moj` ignora o `MOJ_CONTEST` (é do `moj-contest`/`moj-comp`) e dá dica no 403
  `author_treino_only` (moj-cli `test/author-treino.sh`). Testes: `smoke-cross-contest-identity.sh` (sessão de outro
  contest, mesmo login com a trava afrouxada, gestão no treino, a flag da UI × o portão, a trava de lib, controles com
  SUPERADMIN e com `.admin` comum, a org implícita, o teto do audit) + a asserção de escopo do `synctreino` em
  `smoke-handlers.sh`.
  **Regras irmãs (28/10/2026):**
  - `contest-create/{create,duplicate,import}` usam a guarda única **`cc_spec_guard`** (lib/contest-create.sh): itera
    como o `cc_create` (topo + TODAS as rodadas de `modules.rodadas`), confere `problem_id` E `bank_id` e falha FECHADA.
  - No treino, criar/remover/trocar a SENHA de conta de PAPEL só pelo super (`treino_role_write_ok` em lib/auth.sh,
    cumprida no `user_create` e no `account_merge` que grava `.password` — rc 77 — e checada antes nas rotas:
    `/admin/passwd|adduser`, `/contest/admin/user-add|users-bulk|user-remove?contest=treino`); no treino o
    `users-bulk` `on_existing:update` é 400 `treino_forbidden`. O `/admin/passwd` reabilita e derruba as sessões (como
    o user-add) e, em contest compartilhado, recusa conta sem senha local própria (`shared_overlay`, vazia, conta de
    TIME).
  - `history-full` e `solvetry`: sessão do treino, privado só p/ o dono, perfil privado e dir órfão; índice ilegível =
    503 p/ quem não é o dono. "É privado?" tem fonte ÚNICA `private_problem_ids` (lib/problems.sh: índice ∪ json só em
    jsons-private) e "pode ver" o `OWNERS_VIS_DEF` (o predicado do owners_visible_for — nunca copiado).
  - O feed da Atividade e o `/treino/admin/audit-log` passam pela MESMA regra, `lib/admin-feed.sh` (`feed_hidden_file`
    + `FEED_VISIBLE_DEF`): some a linha com `org#prob` que o admin não vê em QUALQUER lugar (id=, from=/to=,
    submissão, veredicto), org-*/repo-* de org alheia e o `delete` de problema; índice ilegível = some toda linha que
    cita problema ou org, o resto segue (super vê tudo). `audit_log_to` também carimba `sess=` quando a sessão é de
    outro contest.
  - export/duplicate/templates resolvem o dono por `cc_contest_owner`, e o `templates` `from_contest` usa o
    `cc_contest_visible_to` do export. O GET de `repo-collaborators` é só p/ membro (o MESMO 404 da inexistente). Org
    nova com nome de LOGIN = 409 `name_is_login` (é a org pessoal dele); `org_register` nunca liga `public_allowed` em
    org implícita. O 413 do `hooks/nutella` vem antes de olhar o contest; a home anônima deixa de fora dir órfão (sem
    `account.json`).
  Testes nos smokes de cada rota (contest-create, handlers, orgs, store-v2, contest-templates, nutella-hook,
  open-training, cross-contest-identity).
  **Trilhas (28/10/2026):** contas do treino — `username-change`, `password-change` (com IP; as outras sessões DO
  TREINO caem, a da requisição fica: `RCS_KEEP_TOKEN` no `remove_contest_sessions`), `password-recover` (caem TODAS:
  `remove_account_sessions` — treino, contests com `USERS_FROM=treino` e time em que ela é o ator) e `signup`;
  plataforma — `synctreino`; contest — `set-verdict` (quem pediu), `contest-extend`, `rejudge` pelo `/admin/rejudge` e
  `jplag-view`; leitura de teste do pacote = `pkg-test`. **Login NOVO igual ao nome de uma org do treino que não é dele =
  "em uso"** em toda porta (`login_blocked_by_org <login> [<quem>]`, lib/users.sh): signup e `tg_unique_login` (sem
  `<quem>`: o cadastro nunca herda o nome), troca de handle, promoção e `user_rename` (`<quem>` = o login atual),
  `user_create`, `adduser`/`user-add`/`users-bulk` e `managed-create` com login dado (`<quem>` = o próprio: a org
  pessoal de uma conta removida não impede recriá-la) e o login derivado do `managed-create` (sem `<quem>`). Sufixo de
  papel (`is_reserved_role_login`) é só de LOGIN: `/orgs/create` e `/problems/repo-create` o recusam em org nova (a
  implícita de uma conta de papel segue nascendo pelo `ensure_implicit_org`). O `org-delete` sai dos feeds p/ quem não é
  super. O webhook do nutella consome o excesso do corpo (até 4 MiB) antes do 413.
  **Trilhas (29/10/2026):** a TENTATIVA DE LOGIN RECUSADA vai a `var/login-refused.log` do contest (`login_refused_log`,
  lib/auth.sh, chamada pelo gancho `_fail_hook` que o `auth/login.sh` define — o `fail` o roda uma vez; login só se a
  conta existe, senão `?`; ao passar de `LOGIN_REFUSED_MAX` gira p/ `.1`) e aparece no `/contest/admin/access-log` (`refused`, Pessoas ›
  Sessões) e no feed do treino (`login-refused`); o arquivo entra na cópia do arquivamento de rodada. `settings` audita
  `CHAVE=antes→depois`; `contest-create` (criar/duplicar/importar) leva `cc_audit_summary` (contas, problemas,
  rodadas, módulos); ação AUTOMÁTICA entra com autor `auto-…` (`auto-fim` no desligamento do alimentador do telão) e a
  1ª geração do par de chaves offline vira `offline-key`.
- **Painel do treino › Contests (2026-09-15)**: `SUPERADMINS` no conf do TREINO (logins; sem UI de
  propósito) ⇒ `superadmin_login`/`is_superadmin` (`lib/auth.sh`). **`cc_contest_visible_to <viewer>
  <owner>`** (`lib/contest-create.sh`) é a FONTE ÚNICA de "quem vê o contest de quem" — super-admin
  tudo; `.admin` comum os seus + os de criadores sem papel de admin; nunca o de outro `.admin` — usada
  em `admin/contests`, `admin/contest-remove` (404), `contest-create/{duplicate,export}`.
  `cc_list_created <viewer> [mine]` é a leitura única da lista (admin e `mine`). Id **`icpc*`** só
  super-admin cria (`cc_create` 403 `id_prefix_reserved`; `permission` expõe `is_superadmin` +
  `reserved_id_prefixes`). `contest-perms.json` ganhou `allow_meta`/`deny_meta` `{login:{by,at,note}}`
  (a trilha); `allow`/`deny` seguem listas de login p/ todo leitor. Teste: `smoke-treino-admin-contests.sh`.
- **Espaço em disco (2026-09-16, 185 GB usados)**: `done/` guarda o result SEM `report_html_b64`
  (`judged.sh` ramo result + `ingest-drain.py`) e o GC apaga com > 7 d (`SPOOL_DONE_KEEP_DAYS`); mojlog
  é `.html.gz` (escrita `write_report_gz`, leitura em `submission/log.sh` com `Content-Encoding` e em
  `treino/admin/queue.sh`); `gen-report.sh` corta cada bloco em `REPORT_MAX_BYTES` (64 KB); sample de
  enunciado > 256 KB é truncado no HTML e > 4 MB vira `too_big` no json; json público é HARDLINK do
  privado. Ferramentas dry-run: `bin/mojlog-compress.sh` (`--jobs N`; rodar no HOST), `bin/cache-purge.sh`,
  `bin/mojlog-prune.sh`. **Política automática**: `etc/systemd/moj-housekeeping.{service,timer}`
  (`install-housekeeping.sh`, root) roda diário prune `--ended-days 180` + cache-purge — reports de
  contest encerrado há > 6 meses SOMEM (decisão do Ribas, 16/09). Testes: `smoke-report-caps.sh`, `smoke-judged-watch.sh`, `smoke-handlers.sh`
  (gzip), `smoke-statement-langs.sh` (tetos). Doc: `docs/ADMIN.md` §9.
- **PARTICIPAÇÃO VIRTUAL (`lib/virtual.sh`, módulo `virtual`, 2026-09-18)** — conta do treino refaz um
  contest ENCERRADO contra o placar oficial, no próprio tempo; doc em `docs/VIRTUAL.md`. Invariantes:
  (1) **a submissão virtual É submissão do TREINO etiquetada** (`/submit … virtual:<cid>` anexa o
  subid em `treino/users/<l>/virtual/<cid>.subs`); o resultado é DERIVADO do history — spool, judged,
  metrics e placar não sabem do virtual, e **nada é escrito em `contests/<c>/users/`** (doutrina das
  rodadas: não tornar o caminho quente ciente de janela); (2) **portão ÚNICO `vr_load`, fail-closed,
  a CADA requisição e ANTES de qualquer cache**: módulo ∧ não-SECRET ∧ icpc ∧ `contest_over_for_all`
  ∧ `FREEZE_TIME=0` ∧ **todo problema PÚBLICO no treino** — falhou = **404 `virtual_unavailable`
  byte-idêntico a contest inexistente** e os caches do virtual são APAGADOS; nada lê `jsons-private/`
  nem o pacote, e o enunciado vem da rota pública `/treino/problem` (o virtual não cria caminho novo
  até conteúdo de problema); `VR_IGNORE` existe SÓ p/ o painel do dono ("dá p/ ligar?") — nunca use
  em rota que serve dado; (3) regra de desistência (≤15 min OU 0 AC; máx. 2; 3ª largada definitiva;
  0 AC no fim = descarte) mora em `vr_can_discard`/`vr_refresh`; (4) **duas implementações da regra
  ICPC** — `VR_FLAG_JQ` espelha o `counts` de `metrics_recompute` e `web/shared/virtual-board.js`
  espelha `updatescore-icpc.sh`: mexeu numa, rode o **diferencial** `smoke-virtual-board.js.sh`
  (motor em t=∞ == `placar.txt`); (5) times do feed = as LINHAS do `placar.txt` público final (truque
  do webcast-gen: coorte/desclassificado/papel já filtrados); (6) rename de conta leva o snapshot
  (`vr_rename_login`, com `find` — a API roda `noglob`); (7) **os filtros do placar virtual SÃO os do
  placar oficial**: a lógica (enriquecer times, casar bandeira/sede/escola, opções de sede) mora em
  `web/contest/score/score-filters.js`, sem estado, e tanto `score.js` quanto `treino/virtual/virtual.js`
  a importam — mudou regra de filtro, mude LÁ (o gêmeo inevitável segue sendo o script inline do
  relatório); COORTE recorta no MOTOR (`teamOk`: posição e ★ = as do placar próprio da visão; diferencial
  contra `placar-view-<id>.txt`), bandeira/universidade/sede/busca recortam LINHA no renderizador, a
  virtual acompanha via `sliceVirtualPlaces` e NUNCA leva ★ (nem a do recorte — `sliceFts` a pula); linha
  virtual obedece a bandeira/universidade/busca mas IGNORA o filtro de SEDE (não fez em sede nenhuma —
  é p/ se comparar com a sede; `keepFn` em `virtual.js`);
  o feed (v2) só traz coorte PÚBLICA com time no placar público; **"meus escolhidos"** = lista POR CONTA
  (`/treino/virtual/friends`, `virtual/_friends.json` — o `_` impede colisão com cid e faz o rename pulá-lo)
  de virtuais que ficam na tela em qualquer filtro de linha (`pickVirtuals` marca `pinned`; 📌 pelo gancho
  `teamExtra` do `renderICPC`, que o placar oficial não usa); a rota NÃO confere existência da conta
  (oráculo) e o rename reescreve as listas que citam o login antigo; (8) `reset` no painel do dono devolve
  a tentativa (estado posto de lado, não apagado). Rota nova do virtual ⇒ `vr_gate` na 1ª linha
  **e** uma linha na matriz `smoke-virtual-leak.sh`. Testes: `smoke-virtual{,-leak}.sh`,
  `smoke-virtual-board.js.sh`. Fora do v1: times, OBI, rodadas arquivadas, `moj-comp --virtual`.
- **FONTE, REPORT e RESUMO de uma submissão = DONO ou JUIZ/ADMIN, sempre** (`submission/{source,log,summary}.sh`).
  A opção `SHOWCODE`/`show_code` ("mostrar o código das submissões a todos") foi **REMOVIDA em 2026-09-18**:
  abria, só pela API, fonte+report+resumo de TODO MUNDO a qualquer login do contest; ninguém soube dizer
  quando isso era desejável, e quem a ligava (relato do Daniel Saad) achava que ela liberava o PRÓPRIO
  código — que sempre foi visível. Linha `SHOWCODE` em conf antigo é morta (o settings POST a apaga e
  aceita-e-ignora a chave; spec de criação com `showcode` idem). Não reintroduza um "abrir soluções" sem
  um pedido explícito. ⚠ A tela **Regras** agrupa os campos do `settings-editor.js` por ÍNDICE: tirar um
  campo do MEIO desloca −1 todos os seguintes no `GROUPS` de `settings-tab.js` (guarda:
  `smoke-settings-groups.js.sh` monta o editor e confere seção por seção). Teste:
  `smoke-submission-access.sh` (parte do conf LEGADO com `SHOWCODE=1`).
  **O ASSISTENTE DE CRIAÇÃO LEVA TODO CAMPO DO PASSO 5** (16/11/2026; relato de um professor, lista `ta-fac-t4-202602`): o
  passo Opções é o MESMO `settings-editor.js`, mas o `buildSpec` (`web/treino/criar/criar.js`) escolhe campo a campo o
  que vai no pedido — linguagens, fuso, regra do veredicto, estilo do balão e juízes da revisão nunca iam (a lista
  nascia aceitando qualquer linguagem); balões no congelamento vão na seção do módulo `baloes` (desligado = não vão).
  O `applyExport`/`applyTemplate` trazem os mesmos campos de volta (inclusive `secret`), e a criação passou a aceitar
  `balloon_style`/`review_judges` (o export/template os levam; o template também passou a guardar o `judges`). Campo
  novo no editor ⇒ entra em CINCO lugares: `buildSpec` e `applyExport`/`applyTemplate` (web) e, em
  `lib/contest-create.sh`, a validação do `cc_create`, o `cc_settings_conf_lines`, as variáveis + o jq do export
  (`cc_export`) e o `pick` do `cc_tpl_relativize`. O `smoke-wizard-spec.js.sh` monta o editor de verdade e FALHA com
  chave do `getValue()` sem caso; o lado do servidor está no `smoke-contest-create.sh`/`smoke-contest-templates.sh`.
- **`ALLOWLATEUSER`/`allow_late` ("Permitir auto-cadastro de novos usuários (late users)") REMOVIDA em
  2026-09-28**, mesmo molde: era o `adduser` do bot do MOJ antigo (`mojinho.sh`, gitignorado — só o ramo
  morto dele ainda cita a var) e nada a lia desde o store por-usuário — a caixa não fazia nada. Settings POST e criação
  aceitam e ignoram a chave; a linha do conf sai no primeiro save. Quem entra num contest compartilhado
  é decidido pela INSCRIÇÃO (módulo `inscricoes`), não por ela.
- **SEDE (time → sede) = UMA regra** (28/09/2026): `server/api/v1/lib/regions.sh` (jq + gawk) e o gêmeo
  `web/shared/regions-match.js` — mudou um, muda o outro no MESMO commit; `smoke-regions-match.js.sh`
  compara os dois (rode com `MOJ_REGIONS_EXTRA=<dir>` apontando árvores reais de produção, que NÃO vão
  para o repo). Gravada vence (órfã vira sede sintética), senão a regex mais FUNDA (pai perdia para a
  folha: o gate de UA dava "Brasil" p/ teamsp01), pai = soma dos filhos (exceto recorte→nó comum), nó
  comum com o nome da sede também a contém (ramos paralelos sem `view`, mdp-teste), recorte nunca é sede.
  Regex no subconjunto seguro (`rg_norm`); casamento no **gawk** (chame `gawk`, não `awk` — a imagem pode
  ter mawk; laço nó × logins p/ compilar cada regex uma vez; `@tsv` dobra a barra invertida da regex —
  use `join("\t")`). Cache `var/regions-{nodes.json,map.tsv}`. Detalhes: `docs/SCOREBOARD.md` (Sedes).
  API: `/contest/admin/regions` (árvore + sede por login; inscrito grava no ROSTER — `region` em
  `teams[t]`/`entries[l]`, levada ao `.team.region` pelo materialize; `dry_run`; `expect_sig`) e a CLI
  `moj-contest regions`. `cc_regions_ok` (config.sh/criação) recusa regex fora do subconjunto (`error.nodes`).
  F3a (28/09) migrou escopo do staff (`region:<nó>` = PERTENÇA, pai cobre as sedes filhas), `staff_regions`,
  etiquetas, gate de UA (o LOTE agora usa a mesma sede derivada do login e lê de ARQUIVO — `--argjson` com o
  mapa de ~2.300 contas beirava o ARG_MAX), materialize de times e balão 1º da sede. F3b: estatística
  (`teams_idx.rs`), Nutella, classificação, Animeitor e capa do caderno. F3c: relatório (`RTREE` com `i` + `RMEM`,
  sem regex no HTML). F4: placar ao vivo/virtual (`score-filters.js` › `regionOptions` com `_mem` + memo),
  prévia de escopo das Tarefas, listas de sede de Times/Máquinas/semear (a árvore inteira, não só o topo).
  F5: painel de sedes em 3 MODOS (`sites-tab.js` + modelo puro `sites-model.js`; node `smoke-sites-model`/
  `smoke-sites-tab`): a árvore é a verdade, modo = vista; `rule` no nó é SÓ p/ a interface (descartado se não
  gera mais a regex exata); prévia = rgAssign sobre `?map=1` + pendências; renomear leva os times GRAVADOS
  (delta visível antes de salvar) e, pelo `renames` do POST, as REFERÊNCIAS pelo nome (`region:` do staff-filters,
  `by_region` do ua-gate, `source` region do animeitor.json — `rg_ref_rename`); o que sobrar apontando p/ sede que não
  existe volta em `orphan_refs` (`rg_orphan_refs`) e a tela avisa (03/10/2026). Central: item `regions` (regex recusada/órfã/parou no pai/sem sede).
  A órfã (gravada fora da árvore) PENDURA no nó que a regex daria. Cache válido por IDENTIDADE (inode:
  tamanho:mtime) do regions.json/registrations.json — `mv`/restauração com mtime antigo refaz. `server/bin/regions-audit.sh <c>` (só lê) diz o que muda
  em cada consumidor antigo — rodar na produção antes de migrar (em 28/09: zero diferenças nos 3 reais).
- **ACESSO É RESPONSABILIDADE DA API, NUNCA SÓ DA INTERFACE.** Todo endpoint que devolve
  conteúdo/metadados/**existência** de um recurso CORTA na própria API (`fail 403/404`) quando o
  login não tem permissão. Assuma que clientes (`moj-cli`, `curl`, scripts) vão tentar burlar — a
  trava na UI é só conveniência; a garantia de verdade é sempre o handler. Prefira **404** a 403
  quando revelar a existência já é vazamento.

## Problemas (gestão MOJ-nativa por ORG, keyless — sem Gitea)

**Storage MOJ-nativo (sem Gitea):** cada problema é um **repo git LOCAL** em
`MOJ_PROBLEMS_DIR/<org>/<prob>` — o servidor commita direto (`problem_commit`, flock por-problema) e
indexa inline; sem mirror/push/token/LFS/webhook. O `<org>` do id `<org>#<prob>` é uma **ORG**
(`lib/orgs.sh`, `contests/treino/var/orgs.json`): **membros** escrevem em qualquer problema dela;
**admins** gerem membros + a trava **`public_allowed`** (privada por PADRÃO ⇒ problemas nunca ficam
públicos: anti-vazamento de prova; rebaixar a org despublica em cascata) + **removem a org VAZIA**
(`/orgs/delete`: só admin, org **implícita** e org com problema ⇒ **409**; vazio conferido em disco).
Cada usuário tem a org implícita `<login>` (sempre privada). **Quem ENTRA numa org
(membro/admin, pelos 3 escritores: orgs/create, orgs/members, problems/repo-collaborators)
precisa EXISTIR no treino e PODER CRIAR PROBLEMAS** — `org_require_valid_logins` (lib/orgs.sh,
reusa `cc_can_create`; 422/404/403, recusa ATÔMICA; remoção nunca valida — lixo pré-existente
precisa poder sair). Teste: `smoke-orgs.sh`. Migração/cut-over:
`server/bin/migrate-to-orgs.sh`. **Mover** um problema de rascunho entre orgs: `/problems/move`
(muda o id; recusa público/em uso; membro das DUAS orgs) — na web (editor + lista) e no `moj mv`.

**ORG ≠ COLEÇÃO** (ortogonais): a **ORG** é acesso (1 por problema, o prefixo do id). A **COLEÇÃO** é
um **rótulo de agrupamento** (`.moj-meta.json collections[]`, **VÁRIAS por problema**, cross-org) — só
navegação/curadoria, sem acesso. Registro CURADO em `collections.json` (`lib/problems.sh` `coll_*`:
`{name:{owner,created_by,at}}`, nome é TEXTO LIVRE, pode ter espaços); marcar exige que a coleção
exista (`set-collections`/`edit` validam). `/problems/collection*` = coleção-tag; `/orgs/*` = acesso.
O aluno navega por coleção no treino (`web/treino` `?searchcol=`). Semear: `server/bin/seed-collections.sh`.
**SEM coleção (`[]`/ausente/lixo) = a coleção homônima da ORG, em TODO leitor** — o índice de donos
(`mojtools/gen-problem-owners.sh`, a gestão) e o json servível (`mojtools/gen-problem-json.sh`, o treino e o
sorteio do wizard) aplicam a MESMA regra, e o `/problems/create` grava a da org quando a lista chega vazia.
Divergiram até 25/09/2026 (o json copiava o `[]`): a gestão dizia "grub" e o treino não listava a coleção
(21 públicos em 5 orgs). O `smoke-colecao-org.sh` compara os dois geradores caso a caso — mexeu numa regra,
mexa na outra. O índice separa as coleções por `\u001f` (nome é texto livre: a vírgula de antes partia
"A, B" em duas).

- **Acesso a problema (helpers centrais em `lib/problems.sh`):** ver **source/pacote/soluções/
  calibração** = só **membro da ORG** (`require_problem_edit` → `org_is_member`,
  **sem atalho de `.admin`**); ver **detalhe/statement** (`get`/`validation`) = membro da org
  **ou** público (`require_problem_view`); **listagens** pré-filtram em `owners_emit` — **membro da
  org VÊ TODOS os problemas dela, inclusive privados** (2026-07-16); problema **privado some** p/
  quem não é membro da org nem colaborador, **inclusive `.admin`**. Não-autorizado: **404**.
  Motivo: provas em elaboração não podem vazar. Testado como não-dono via `moj-cli` (não burlável).

- **A FRONTEIRA DO REPOSITÓRIO DE PROBLEMAS** (2026-08-20). `MOJ_PROBLEMS_DIR` — **23 GB, 1402
  pacotes** que autores commitam (sob `flock` por problema) enquanto a prova acontece — é tocado
  **só** por: (1) **gestão de problemas** (`handlers/problems/**`, `handlers/orgs/**`), (2)
  **comunicação com os juízes** (`handlers/judge/**`, `judge-gw/`), (3) **ops de admin**
  (`handlers/ops/**`) e (4) `server/bin/**`. **Rota de contest e de treino responde do que o
  servidor JÁ CONHECE** — o índice de donos, o json servível, o `run/tl`, os enunciados do próprio
  contest. Ela não abre pacote: é latência (I/O de GB no caminho mais polado do dia), é contenção
  com quem está editando, e é acoplamento ao formato interno do pacote, que é da gestão.
  **Por que virou regra:** a fronteira sempre foi doutrina da gestão de problemas ("sem hash de
  pacote por request" — ver o Painel, abaixo), mas não estava escrita nem testada, e o
  `/contest/problems` a atravessou sem ninguém notar: `tl_store_served` → `pkg_tl_checksum` →
  `tl-checksum.sh`, que LÊ o conteúdo de `tests/` — **112,8 MB hasheados por regeração** só p/
  mostrar tempo-limite na tela, e 2,0 s na carga a frio. Foi achado por acaso, num cronômetro.
  **Onde está cada dado, quando você precisar de um:** dono/orgs/colaboradores/título/público/
  coleções/`public_at`/`tl_checksum`/`good_langs` → `contests/treino/var/problem-owners.json`
  (+ overlay `authored.json`, latência zero); **autor completo**, enunciado renderizado, tags,
  `languages` e `time_limits` **com o `TLOVERRIDE` já aplicado** → `var/jsons/<id>.json` (público)
  / `var/jsons-private/<id>.json`; TL por host → `run/tl/<id>.json`; validação → `run/validation*`;
  calibração → `run/calib/`. ⚠ **Autor: use o JSON SERVÍVEL, não o índice de donos** — o índice
  guarda só a **1ª linha** do arquivo `author` (é campo de busca) e o json servível junta **todas**
  com `", "`; trocar a fonte errada perde coautor **em silêncio**.
  **SÓ existem dentro do pacote:** conteúdo dos testes, código das soluções, `scripts/` de correção
  especial, o `conf` (incl. `TLOVERRIDE`), o **editorial** (`docs/solucao.md`) e as fontes do
  enunciado — exatamente o conjunto que `require_problem_edit` protege.
  **O inventário é um teste:** `server/test/sem-pacote.sh` (dois modos — diferencial em três
  árvores de pacote, e alcançabilidade estática com fecho transitivo). Hoje ele **relata e não
  reprova**: sobram 6 pontos que abrem pacote (`contest/problems.sh`, `lib/contest-docs.sh`
  ×2, `score/report-gen.sh`, `index_problem_bg` ×2) e 5 que podem disparar a varredura da base
  inteira (`ensure_owners_index` no ramo síncrono, via `owners_merged`). Quando a lista esvaziar,
  ele vira portão em `make check` — está escrito no cabeçalho dele como fazer.
  ⚠ Ao mexer nesse teste: **diretório de pacote VAZIO é contraste ruim** (os dois caminhos
  degradam p/ a mesma resposta de "ausente" e ele passa em falso) — a 2ª árvore é **envenenada**;
  e há **rota não determinística** (o `beacon` carimba hora e nonce), por isso existe a corrida de
  controle antes da comparação.
- **O ENUNCIADO NÃO VIAJA NA LISTA** (2026-08-20): o `/contest/problems` diz só que ele existe
  (`has_statement_html`/`has_statement_pdf`) e o corpo sai por **`/contest/statement?contest=…&
  problem=<letra|id>&format=html|pdf`**, quando a pessoa abre a sanfona ou clica em HTML/PDF —
  mesma doutrina do `/contest/doc`. Vinha em base64 dentro da lista, e num contest de **PDF** isso
  é **3,8 MB por time** (base64 de PDF não comprime: o PDF já é comprimido, e o gzip do nginx não
  tira nada) — 2000 times abrindo a prova no mesmo segundo eram **~5 GB de uma vez**, para
  entregar 12 enunciados que cada um lê de um em um. Três invariantes ao mexer aqui:
  (1) **o gate é o MESMO da lista** (`can_see_problems`) e a recusa é **404**, não 403 — pedir o
  enunciado direto não pode confirmar que o problema existe antes de a prova abrir;
  (2) **a chave do arquivo sai do `PROBS` do conf, nunca do parâmetro** (`problem=../x` = 404);
  (3) **ETag** (mtime+tamanho) + `If-None-Match` ⇒ **304**: recarregar a página não repuxa MB, e
  enunciado corrigido no meio da prova invalida sozinho. Clientes que acompanharam no mesmo
  commit: `web/contest/contest.js` (busca ao abrir a sanfona/clicar; abre a aba ANTES da rede,
  senão o navegador bloqueia como pop-up) e o **`moj-comp`** (`_stmt_get`, um GET por enunciado —
  o `fetch` continua baixando o kit completo). Teste: `smoke-contest-statement.sh`.
  **Exemplos como DADO (2026-09-16)**: `/contest/samples?contest&problem` devolve `samples:[{name,input,
  output}]` lendo SÓ o json servível do banco (`cs_bank_json` → `.samples`, que o `gen-problem-json.sh`
  gera com a MESMA seleção do HTML — `stmt_sample_names`; teste oculto nunca entra), gate do enunciado
  (404), chave do `PROBS`. Alimenta o link **Exemplos** da sanfona (zip store-only feito à mão em
  `web/shared/statement-samples.js`, que também põe o botão **Copiar** em cada `h3+pre` dos
  `.moj-exemplo` — decorador idempotente chamado após cada `innerHTML` do enunciado) e o
  `moj-comp samples`/`fetch`. Testes: `smoke-statement-langs.sh` (campo + rota + hidden),
  `smoke-contest-statement.sh` (gates), `smoke-statement-samples.js.sh` (decorador + zip validado pelo python).
- **`/contest/problems` tem CACHE POR VARIANTE** (2026-08-20): a rota monta o mesmo payload p/ todo
  time (~79 processos com 12 problemas) e 2000 deles a pedem no segundo em que a prova abre. O
  cache é `var/problems-cache.<author|noauthor>.json`, e a **variante é regra de segurança**: o
  AUTOR só aparece com a prova encerrada ou p/ organização (`contest_over_for_all ||
  is_admin_or_chief || is_judge`) — ignorar a variante faria um GET do juiz encher o cache com o
  autor e o competidor recebê-lo (pista de prova). Frescor NÃO depende de alguém lembrar de
  invalidar: compara o cache com as ENTRADAS por `-nt` (builtin, zero processos) — `conf`,
  `problem-langs.json`, `problem-judges.json`, `enunciados/` e o carimbo `var/.problems-dirty`
  (tocado pelo `admin/problems.sh` e pela promoção de rodada) — mais um **teto de idade**
  (`PROBLEMS_CACHE_TTL`) como rede p/ o que sobra. Cache quente = **2 processos**. Teste:
  `smoke-contest-problems-cache.sh` (o caso que importa é o de envenenamento entre variantes).
  ⚠ **A REGERAÇÃO É CARA E TEM DE SER RARA E SOLITÁRIA** (medido no esquenta, 20/08/2026: a rota
  a frio levava **2,0 s**). Três coisas, e as três importam:
  (1) **O TL NÃO REABRE O PACOTE.** Quem conhece o problema é a **gestão de problemas**, e ela já
  carimba o `tl_checksum` no índice — a rota lê de lá (`tl_index_checksums`, um jq p/ a prova
  inteira) e passa o valor a `tl_store_served <id> <pool> <checksum>`. É a MESMA doutrina do
  `/problems/status` ("comparação de dois checksums já materializados", nunca hash por request) e
  a mesma origem do `time_limits` que o treino serve pronto do `var/jsons/<id>.json`. Antes a
  rota chamava `pkg_tl_checksum`, que roda o `tl-checksum.sh` — o qual **LÊ o conteúdo** de
  `tests/*`: **112,8 MB hasheados por regeração**, 1,3 s dos 2,0 s. Problema fora do índice cai no
  caminho lento (hashear), que é correto e raro; e o `pkg_tl_checksum` **memoiza** (`run/tl/<id>.cks`,
  chaveado por assinatura de METADATA) p/ as rotas de AUTORIA, que precisam do checksum real;
  (2) **`run/tl` virou ENTRADA** (o juiz reportando TL faz um `mv` lá dentro ⇒ mtime do
  diretório muda) e por isso o teto de idade pôde ir de **60 s p/ 900 s** — antes forçava uma
  regeração por minuto durante a prova inteira, por relógio, sem nada ter mudado;
  (3) **ninguém espera a regeração, e regenera UM SÓ.** Distinção que importa: se uma ENTRADA
  mudou (admin renomeou/removeu problema, conf novo) regenera NA HORA — correção na prova não
  pode esperar; se só venceu o teto de idade, serve o cache que tem e refaz **destacado**
  (`setsid`, o padrão do `/treino/problems`; o filho repete a MESMA requisição com
  `MOJ_PROB_REGEN=1`). E o `flock -n` garante um regerador só: sem ele, no segundo em que o
  cache vence, todas as requisições em voo regeneram juntas. ⚠ O filho precisa herdar
  `SESSIONDIR`/`MOJ_PROBLEMS_DIR`/`MOJTOOLS_DIR` — eles vêm do `common.conf` por `:=`, que só
  respeita variável JÁ setada, então passar VAZIO apagaria o valor do config e o filho não
  autenticaria.
- **CACHE DE RESPOSTA — a receita da casa** (`resp_cache_fresh`/`resp_cache_store` em
  `lib/common.sh`), hoje no LOTE DE BOOT inteiro (`problems`, `rounds`, `basic`, `navbuttons`,
  `balloons`): toda página de contest pede esse lote, e o aluno aperta **F5 na contagem
  regressiva** em vez de esperar — é o tráfego mais repetido do dia. Três regras:
  1. **A VARIANTE é regra de segurança, não otimização.** Se o corpo muda conforme QUEM pede, a
     dimensão que o muda entra no NOME DO ARQUIVO — senão o primeiro GET privilegiado enche o
     cache e o competidor recebe aquilo. Hoje: `problems` por `author|noauthor`, `rounds` por
     `priv|pub`, `navbuttons` por **papel** (8), `basic` por **(fim efetivo, coorte, visão)**.
     `balloons` é o único sem variante — o mapa de cores é igual p/ todo mundo. O teste que
     importa em cada um é o de **envenenamento entre variantes, nas DUAS ordens**
     (`smoke-boot-cache.sh`, `smoke-contest-{problems,rounds}-cache.sh`).
  2. **Variante vira NOME DE ARQUIVO ⇒ sanear por remoção é pior que não cachear.** `a/b` e `ab`
     colapsariam no mesmo arquivo e um veria o placar do outro. Id fora do padrão: **não cacheia**.
  3. **Frescor não depende de ninguém lembrar de invalidar**: compara com as ENTRADAS por `-nt`
     (builtin, zero processos) + **teto de idade** p/ o que não é arquivo (fase da prova pelo
     relógio). `ttl 0` = sem teto, e aí o próprio handler entra como entrada (`${BASH_SOURCE[0]}`)
     p/ um deploy invalidar — é o caso do `balloons`, que assim chega a **1 processo**.
  ⚠ Cachear é fácil ligar e caro errar: o gzip do nginx nesse mesmo lote **derrubou** o
  `/contest/problems` de 452 p/ 30 req/s (recomprimia 2,1 MB por time) — por isso a versão `.gz`
  vai gravada junto do corpo. Medir antes e depois faz parte da receita.
- **`ch_ctx` (lib/cohorts.sh) responde ligado/coorte/visão num ÚNICO jq.** O trio
  `ch_enabled`+`ch_of`+`ch_view_for_login` se chama em cascata e refazia a normalização do
  `ch_get` em cada nível: **28 processos** por `/contest/basic` num contest com coortes — e a
  prova grande tem coortes. Memoizar **não** resolve: os chamadores usam `$(…)` e a atribuição
  feita no subshell não volta p/ o pai. A saída é a mesma do `ug_expected_map` do gate de UA — um
  programa jq que devolve tudo de uma vez. Custo: `basic` foi a **3 processos**. O preço é ter
  DUAS implementações da mesma regra (as duas no mesmo arquivo, de propósito), e o que impede a
  divergência é o teste **diferencial** `smoke-cohort-ctx.sh` — mexeu numa, mexa na outra.
  ⚠ O separador é **`\x01`, não TAB**: o id de coorte pode ser vazio e TAB é whitespace do IFS —
  `IFS=$'\t' read` colapsa a sequência e a visão sai no lugar do id (mesma armadilha do `sc_users`).
- **`conf_value <contest> <CHAVE>` (lib/common.sh) lê uma chave do conf SEM PROCESSO NENHUM.** O
  `contest_is_secret`, que roda em TODA rota pública de contest, gastava um `grep | cut` (2
  processos) p/ ler `SECRET=`. `$(<arquivo)`/`read` são builtins. Não confundir com
  `load_contest_conf`: no caminho de auth o conf **não pode** ser *sourced*. **Fiel ao `source`** (03/10/2026):
  a ÚLTIMA linha da chave vence e o escape do `printf %q` sai (`alice\ bob` → `alice bob`) — sem isso
  `SCORE_FULL_USERS` com 2 logins só valia p/ o último e o gate legado com espaço barrava todos. Os espelhos
  Python fazem o MESMO (`q_unescape` no porteiro e no `spool-drain.py`): leitor novo de conf, use-os.
- **NOME DO PROBLEMA NO CONTEST = o do spec, senão o TÍTULO DO BANCO NO IDIOMA DA PROVA — nunca o id** (2026-09-18,
  relato do Daniel Saad: contest criado pela API com um JSON sem `name` mostrava "saad-problems#knight-moves" na
  sanfona; 03/10/2026, TCP 2026: `LOCALE=es` com os nomes em PT sobre o enunciado em ES). `cc_prob_title <id>
  <fallback> <lang>` (`lib/contest-create.sh`) serve as DUAS cópias do laço de problemas (`cc_create` e
  `cc_build_probs` — mexeu numa, mexa na outra; rodada e inclusão passam pelo `cc_build_probs`); o idioma é o
  `cc_prob_lang` = o da sanfona (`cs_default` sobre `STATEMENT_LANGS`/`LOCALE`; na criação, o `locale` do spec),
  e sem título nesse idioma vale o PT (`cs_bank_title_or_pt`). O spec aceita `name` ou `title`. Para os contests
  que JÁ nasceram com o id como nome, o `/contest/problems` troca o nome-que-é-só-o-id pelo título do banco no
  idioma da sanfona na regeração do cache (nome de verdade nunca é trocado). **UM nome por problema** (decisão
  do Ribas: o nome que troca com o idioma do LEITOR fica p/ depois). As OPÇÕES: busca/sorteio do banco
  (`/contest/admin/{bank,draw}`, `/treino/contest-create/{problems,draw}`) e o GET de `admin/problems`/
  `admin/rounds` trazem **`titles` {pt,en,es} só quando há mais de um título distinto** (`cc_attach_titles`/
  `cc_bank_titles`: lê os json servíveis SÓ dos ids da página — o índice e o sidecar do treino guardam só o PT);
  a tela mostra os chips PT·EN·ES (`web/shared/problem-titles.js`, com `autoTitle` = gêmeo da regra do
  servidor p/ a Revisão do assistente mostrar o nome automático). Web/CLI mandam o nome VAZIO p/ o automático.
  Contest existente: item **`prob_names`** da Central + `apply_titles` (`cc_title_fixes`: só nome IGUAL a um
  título do banco em outro idioma, havendo o do idioma da prova; o nome salvo pelo `rename` vai p/
  `var/problem-names-chosen.json` e não volta a ser acusado). CLI: `problems titles`/`apply-titles`. Testes:
  `smoke-problem-title-lang.sh`, `smoke-problem-titles.js.sh`, `smoke-contest-problem-title.sh` e a seção
  "sem name" do `smoke-contest-create.sh`.
- **CARIMBO DO CHECKSUM FRESCO (`tl_fresh_*`, `lib/tl-store.sh`, 2026-09-18)** — o `tl_checksum` do índice de
  donos só se refaz em background (30 min + a varredura); entre "editei + recalibrei" e o índice alcançar,
  o checksum de `run/tl` (novo) ≠ o do índice (velho) e o `/contest/problems` servia **`time_limits:{}`** —
  o TL SUMIA da prova (relato do Daniel Saad: `saad-problems#metro`; achou que era por ser rascunho, não
  era); o Painel não acusa essa janela porque a guarda de data dele (ver o Painel, abaixo) a cobre. O
  `/judge/tl-report` JÁ confere o checksum real do pacote,
  então é ele quem carimba `treino/var/tl-checksum-fresh.json` (`{id:cks}`), ANTES do `tl_store_record` (o
  `mv` em `run/tl` invalida o cache do contest — o carimbo tem de já estar lá). O carimbo VENCE o índice em
  `tl_index_checksums` (contest) e em `owners_merged` (Painel). Morre no `problem_commit` **só se o checksum
  mudou** (edição de enunciado o mantém — senão o TL sumiria a cada Salvar), em delete/move, e é podado
  quando o índice alcança (`tl_fresh_prune`, junto do `authored_prune`). O arquivo VAZIO fica como `{}`, nunca é
  apagado (04/12/2026): os leitores conferem o arquivo e o leem logo depois por `--slurpfile`, e ele sumindo no meio
  dava rc 2 no jq e 503 no `/problems/status` de quem calibrava; criado e trocado só por `mv`, não falta a quem já o
  viu. Regra que vale para todo arquivo lido assim: troca atômica sim, apagar não. A fronteira segue de pé: escreve
  rota de juiz/gestão; o contest só lê um json minúsculo (`sem-pacote.sh` inalterado). Teste:
  `smoke-tl-fresh.sh`. Irmão: o `moj-entrypoint` tira o lock órfão do gerador no arranque da API (restart
  matava o `gen-problem-owners.sh` no meio e o lock segurava a regeneração por 20 min — num dia de 12
  deploys o índice ficou 80 min velho).
- **DUAS CHAVES DE PACOTE: `tl_checksum` (estreito) × `pkg_version` (largo)** (2026-09-20, relato do
  Arthur Botelho). O carimbo estreito (`mojtools/tl-checksum.sh`: conf+tests/{input,output,score}+
  sols/good+scripts) responde *"o TL medido ainda vale?"* — é o `checksum` de `run/tl`, do índice de
  donos e do `/contest/problems`, e por isso **não pode** mudar quando o autor salva uma solução
  `wrong` (o TL sumiria da prova — o furo que o `tl_fresh_*` acima consertou). O largo
  (`tl-checksum.sh --all-sols`, + `sols/{pass,slow,wrong,upcoming}`; `pkg_judge_version` em
  `lib/tl-store.sh`, memoizado em `run/tl/<id>.pkv` no molde do `pkg_tl_checksum`) responde *"o juiz
  ainda tem o pacote certo?"* — é o `checksum` de `/judge/package-meta` e o `X-Moj-Checksum` do
  `/judge/package`, **e o agente o trata como opaco**, então a troca valeu sem tocar no repo `judge/`.
  Com uma chave só, mexer em `sols/{pass,slow,wrong}` não invalidava o cache do juiz e **o "Calibrar"
  explícito rodava o `sols/` do pacote velho** (`moj-agent.sh`: "em full reaproveita o pacote do
  cache") — julgando solução apagada, ignorando a nova, cada host com um conjunto diferente sob o
  MESMO checksum. Consequências: `tl-report` VALIDA a versão reportada mas grava o TL sob o carimbo
  estreito **calculado no servidor** (`tl_store_record` leva a `pkg_version` na entrada do host);
  `/problems/calib` devolve `version` + `hosts[].{version,stale}` e **não serve `sols`/`reports` de
  host stale** (o editor mostra "desatualizado — recalibre"). ⚠ Deploy que muda a FUNÇÃO de hash faz
  o juiz re-baixar o pacote no 1º uso — **fora de horário de prova**. (Na estreia foi barato: pacote
  SÓ com `sols/good` tem os dois carimbos IGUAIS, então só os que têm `pass|slow|wrong|upcoming`
  re-baixam — 26 de 456 no checkout de dev.) Testes: `smoke-pkg-version.sh`, `smoke-calib-sols.sh`.
- **Caches de problemas invalidam POR EVENTO, não por TTL** (2026-07-17): a lista do treino
  (`/treino/problems` → `var/problems.json`) é invalidada pelo stamp **`var/.treino-list-dirty`**
  — TODO ponto que cria/remove json servível TOCA o stamp (`index_problem_bg` pós-gen;
  `unindex_problem` em set-public/delete/move/rebaixamento de org; helpers em `lib/tl-store.sh`)
  — e regenera agregando os **sidecars `var/jsons-meta/<id>.json`** (metadados minúsculos,
  derivados do json servível no indexador; nunca slurpar `statement_html_b64` p/ listar). O
  Painel usa os **sumários `run/{tl,validation}-summary.json`** mantidos por upsert nos
  escritores (`tl_store_record`→`tl_summary_upsert`; a validação estática do
  `index_problem_now validate=1`→`val_summary_upsert`; `judge/update-report.sh`); rebuild só a
  frio (`tl_summary_ensure`/`val_summary_ensure`) **e só quando o arquivo NÃO existe** (não há
  TTL — se um escritor esquecer o upsert, o Painel CONGELA até apagarem o sumário; foi o bug dos
  mini-gpt 2026-07-23: validado na CLI, "não validado" na web). Escritor novo de json
  servível/TL/validação ⇒ OBRIGATÓRIO tocar stamp/upsert.
  **Contagens da lista vêm do STORE NOVO** (`server/score/treino-list-gen.sh` agrega
  `users/*/metrics.json` `.solved`/`.attempted`, sobrepondo a base legada `var/json-count/`),
  com refresh LAZY em background via `.score-dirty` + piso 10 min. Mesmo padrão por-evento em
  `/treino/problem-stats` (`.score-dirty`, piso 2 min) e `/index/open_training` (`.score-dirty`
  OU `.treino-list-dirty` — despublicado some da home; piso 5 min). `solvetry` fica por-request
  (lê 1 history; 0,09s).
- **Painel de status (`GET /problems/status`, aba "Painel" da gestão):** agrega, dos problemas de que
  o login é **dono, colaborador ou membro da org**, validação/calibração/time-limits + estados **"calibrando"**
  (varredura única de `run/updates`+`run/commands` por `kind/action==calibrate` — `calibrating_set`, e
  **`calibrating_for <id>`** com o detalhe `{host,since,state}` que a tela do AUTOR mostra: `/problems/calib`
  devolve `being_calibrated`+`calibrating[]` e é com ISSO que o editor espera a calibração terminar,
  nunca com o relógio — ele desistia em 80 s e uma calibração leva 3 a 7 min, então o aviso sumia, o
  polling parava p/ sempre e o autor clicava de novo achando que não pegou (relatos do José Leite e do
  Arthur Botelho, 21/09/2026; `smoke-calib-poll.js.sh` tranca as invariantes da tela: sem âncora de
  relógio, erro de rede não apaga os cartões, poll serializado, re-arme no `visibilitychange`). A
  calibração DIRIGIDA aparece pelo **marcador** que a entrega do comando deixa em
  `run/updates/inprogress/<host>/cmd-*.json` — o comando some do diretório ao ser entregue e sem ele o
  Painel/`calib_targeted`/`moj judges show` diziam "nada" enquanto o juiz calibrava por minutos, relato
  do Ribas 20/09/2026; o marcador é DISPLAY-ONLY — não dedupa, não serializa, não volta p/ a fila e não
  é re-carimbado pelo heartbeat, e quem o apaga é o report do juiz. Teste: `smoke-calib-queue.sh`) e
  **"🚫 não julgável"** (`judgeable`/pendência `not_judgeable:<memory|cpus|numa|langs>,<pedido>,<teto>`: a MESMA
  regra do escalonador — `sched_judgeable`/`_eff_width` — contra os juízes vistos em 7 dias, e as linguagens
  declaradas contra as dos juízes; o topo traz `judge_capacity` p/ o aviso AO VIVO da aba Limites do editor;
  teste `smoke-problem-judgeable.sh`) e
  **"precisa recalibrar"** (checksum calibrado em `run/tl/<id>.json` ≠ `tl_checksum` **carimbado no
  índice** por `mojtools/gen-problem-owners.sh` — SALVO calibração MAIS NOVA que o índice, pelo
  `generated_at` do `problem-owners.json`: o índice se refaz em background e o checksum de lá é
  sabidamente velho. ⚠ O `owners_merged` monta um objeto NOVO e tem de repassar o `generated_at`: sem ele
  a data vale 0, toda calibração parece mais nova e o card fica zerado, com o botão "Recalibrar todos"
  sumido — foi assim de 28/07 a 30/09/2026, com 341 pacotes editados em produção e o card em 0 (PR #41).
  Testes: `smoke-owners-index.sh` (a lib) e `smoke-status-recalibrar.sh` (a rota)). A FRONTEIRA de acesso é **`owners_visible`** (extraído
  de `owners_emit` — UMA definição do filtro público∪dono∪colaborador∪membro-da-org; o handler
  ainda estreita a dono/colaborador/membro-da-org). **Sem hash de pacote por request**: staleness é a comparação de dois checksums já
  materializados (o do índice regenera em background, ≤30 min de atraso — o gerador tem cache
  assinado por commit do repo + metadata dos arquivos (statsig; só o commit não pega mudança fora
  do git, ex.: normalize de modes) p/ não re-hashear pacote sem mudança; `/problems/tl` dá o valor exato ao vivo p/ 1
  problema — e, quando precisa recalibrar, o **PORQUÊ**: `reason` + `changes`/`changed_files` = os
  commits desde a calibração que tocaram os caminhos do tl-checksum, via git log do repo do problema).
  **Recalibrar em LOTE**: `POST /problems/recalibrate-stale` (mesma fronteira do status; cada item
  via `cal_request`, idempotente + serializado por-problema no claim — lote é seguro); na web é o
  botão "⚙ Recalibrar todos (N)" do Painel, na CLI `moj calibrate --all-stale`. Os **cards
  quantitativos do Painel são clicáveis** (filtram a lista à categoria; de novo = limpa) e o detalhe
  mostra a seção do motivo com link p/ a aba 🕘 Histórico do editor. No `.admin`: **fila de calibração** explícita (`/treino/admin/queue`:
  `calib_pending`/`calib_inflight`/`calib_targeted`, `kind=calibrate` separado de `index`, contadores
  em `sched-lib.sh`) e **contagem de problemas** total/públicos/privados na aba Estatística
  (`/treino/admin/stats`, **só números** — privados contados, nunca listados).

- **Análise dos meus problemas (`GET /problems/my-stats`, aba "Análise"):** panorama de submissões
  dos problemas do login (dono/colaborador/membro da org) agregado em **TODA a plataforma** (treino + as ~174
  turmas): tentativas/acertos/erros/linguagens/usuários/nº de contests/mais popular. Cálculo pesado
  em `server/score/problem-panorama-gen.sh` → cache `contests/treino/var/problem-panorama.json`
  (regen em BACKGROUND quando velho, padrão do índice). **Reconciliação de namespace** (o ponto
  delicado): o history usa `problemas-apc#`/`moj-problems#`/OFFSET legado; o índice usa
  `apc#`/`obi-problems#`/`monitores#` — a ponte é o campo `collections` (aliases derivados por REPO,
  não por problema); legado resolve o offset pela conf (`sc_load`/`{off,raw,dot,hash}`). O handler
  filtra o cache ao dono (`owners_visible`) — **só agregados, sem logins, sem nomes de contests** (só
  `contests_count`; não vaza prova privada). **`public_at`**: `write_meta` carimba a 1ª publicação no
  `.moj-meta.json`; `gen-problem-owners.sh` o leva ao índice (+ seed `public-at-seed.json` do
  `server/bin/backfill-public-at.sh` p/ o histórico) → mapa de calor de entrada de públicos. **Nota:**
  `owners_merged` MESCLA o overlay `authored` sobre a entrada do índice (não substitui) p/ não apagar
  os campos que SÓ o índice calcula: `tl_checksum`/`public_at` (o overlay não os escreve) e **`html`
  (deletado do overlay na mescla)** — o upsert antigo gravava `html:false` fixo e problemas públicos
  ficavam com "sem HTML" eterno no painel. O overlay é **PODADO** (`authored_prune`, chamado pelo
  `ensure_owners_index` com throttle por mtime): entrada já refletida no índice sem divergência nos
  campos de setter sai; divergente/não-indexada fica até o índice alcançar.
  ⚠ **O MESMO FURO MORDEU O `title`** (21/09/2026): o `authored_upsert` gravava o **slug** quando o
  título vinha vazio — e vazio é o caso NORMAL de todo chamador que lê `.display_title // ""` de um
  pacote migrado sem o campo (set-public, set-collections, move, upload, import, `coll_bulk_retag`).
  Overlay vence + divergente nunca poda = o Painel mostrando `obi2023f2pj_pizza` no lugar de "Pizza
  da OBI", **para sempre**, em 21 problemas. Hoje: o upsert **não inventa título** (sem título, a
  chave não entra), a mescla **descarta título de overlay vazio ou igual ao `prob`** quando o índice
  tem um de verdade (cura o que já está no disco, sem migração), e a poda só compara título quando o
  overlay **tem** um. Regra geral: **o overlay só escreve o que o setter realmente informou** — campo
  inventado aqui vence o índice e não poda nunca. O título de verdade vem do índice, que o tira do
  json servível (derivado do enunciado por `gen-problem-json.sh`); `read_problem_source` deriva igual,
  p/ o editor nunca abrir com o campo em branco — era esse branco que o autor salvava. Problema sem
  título em lugar nenhum sai com **`untitled:true`** no `/problems/status` e ganha o selo "sem título"
  no Painel. Teste: `smoke-owners-index.sh`.

- **TRAVA DE EDIÇÃO CONCORRENTE (`rev`, 2026-09-22; pedido do Daniel Saad + decisão do Ribas: "a trava
  também na web").** `pkg_rev <pkg>` (`lib/problems.sh`) = hash de `git ls-tree HEAD` SEM a linha do
  `.moj-meta.json` + `jq -cS` dos campos de autoria do meta (`display_title`/`titles`/`languages`/
  `collections`). NÃO é o sha do HEAD de propósito: `set-public`, `move` e `owner-rename` commitam só
  metadado e travariam todo mundo à toa; coleção ENTRA porque o push manda a lista inteira (sem isso o
  push velho a apagaria calado). `source`/`get`/`create` devolvem `rev` (source também `rev_by`/`rev_at`
  via `pkg_rev_who`, que pula os commits de sistema); `edit`/`upload` aceitam `base_rev`+`force` e
  `pkg_rev_guard` responde **409 `stale_rev`** com `current_rev/changed_by/changed_at` DENTRO do
  `error` (`FAIL_EXTRA` = objeto JSON que o `fail()` mescla no `error`). Conferência + escrita + commit
  sob o MESMO flock por problema (`problem_lockfile`), e o `problem_commit` não trava de novo com
  `_PC_LOCK_HELD=1` (nunca aninhe o flock — lição do owner-rename). Sem `base_rev` = comportamento
  antigo (CLI velha, scripts). Clientes no MESMO trabalho: editor web (`REV` do `loadSource`, caixa
  `#revConflict` com Recarregar / Salvar por cima → `force:true`; `ApiError.data` traz o `error`
  inteiro) e `moj-cli` (`push`/`upload` + `--overwrite`, `moj pull`). Testes: `smoke-problem-rev.sh`
  (inclui a corrida de dois edits com o mesmo `base_rev`: um 200, um 409) e
  `smoke-editor-conflict.js.sh`; ponta a ponta: `moj-cli/test/pull-push.sh`.
- **Histórico git por problema** (`/problems/history` lista/diff, `/problems/download?sha=` versão
  antiga via `git archive`, `/problems/restore` = **commit NOVO por cima** — história nunca é
  reescrita e o `.moj-meta.json` é PRESERVADO no restore, senão um meta antigo republicaria prova
  privada). Gate de SOURCE (membro da org). Web: aba 🕘 Histórico do editor; CLI: `moj log`/`moj
  restore`/`moj download --sha`.
- `lib/problems.sh` (`apply_problem_fields` / `read_problem_source` / `write_meta` / `problem_commit`
  = commit git LOCAL por problema, sem Gitea) + `lib/orgs.sh` (acesso por org). Handlers em
  `handlers/problems/` (+ `handlers/orgs/`).
- **PROBLEMA SEM EXEMPLO = `SAMPLE=no` no `conf` do pacote** (2026-09-23, pergunta recorrente — Daniel
  Saad, problemas de função). Exemplo é SÓ `tests/input/sample*`; teste oculto NUNCA vira exemplo (o
  fallback de legado que mostrava os 2 primeiros testes e o arquivo `samples` saíram do mojtools). Com a
  flag: enunciado sem a caixa, `samples:[]` no json servível (treino sem botão, `/contest/samples` vazio,
  `/contest/problems` `has_samples:false` ⇒ `contest.js` esconde o link), validação passa sem `sample*`.
  Editor: aba **Limites**, "este problema não tem exemplos" (`cf_nosample`/`sampleOff`, preview sem
  exemplos, prontidão "Sem exemplos"). A linha NÃO entra no tl-checksum (não recalibra). Pacotes antigos:
  `server/bin/sample-flag-migrate.sh [--apply]` (dry-run; põe a linha no COMEÇO do conf, tira o `samples`,
  commita como `moj` e reindexa). Teste: `smoke-sample-flag.sh` + seção SAMPLE=no do `smoke-statement-langs.sh`.
- **OS BYTES DOS TESTES NO EDIT** (16/12/2026; achado da sessão do artigo: o `xor` perdeu num push a saída VAZIA do
  teste N=0 — todo envio deu Judge Error — e o `base32-riscv` ganhou `\n` em 20 entradas): o `apply_problem_fields`
  tirava o teste velho do lugar ANTES de perguntar se a saída existia. Hoje exemplos e ocultos passam pelo staging
  (`$_t/oldsin|oldsout`, `$_t/oldin|oldout`) e pelo `_put_test`: o MESMO texto do pacote (a menos dos `\n` do fim,
  `_same_nl`) = `mv` do arquivo velho, bytes intactos (decisão do Ribas: push de clone intocado não muda teste); novo ou
  alterado = normalizado (`nl1`); saída vazia de teste que existia fica, e a de teste novo é gravada quando o pacote tem
  saída esperada (`_PT_HAS_OUT`, medido ANTES do staging; interativo sem nenhuma = não). O renome por grupo lê o
  staging pelo nome de ANTES (`onm`). Do lado do juiz, saída ausente = vazia (mojtools `build-and-test.sh`). Teste:
  `smoke-problem-edit-bytes.sh`.
- **TESTE COM ENTRADA EM DIRETÓRIO** (`tests/input/<nome>/` + `tests/output/<nome>`, lido pelo `run.sh` do pacote;
  08/12/2026, PDDL/SAS de compiladores#*; formato no `docs/PACOTE.md`): o juiz sempre julgou; o EDIT apagava. O
  `apply_problem_fields` movia todo `tests/input/*` p/ o staging e só restaurava ARQUIVO — um Salvar do editor (que
  manda `tests` sempre) apagava os testes do problema. Hoje: só arquivo é substituído (o diretório e a saída dele
  atravessam `tests`/`examples`, inclusive `tests:[]` e `keep:true`), conteúdo com o nome de um = 409 `test_is_dir`
  e `examples` com exemplo em diretório = 409 `sample_is_dir`, os dois pelo `pkg_dir_clash` ANTES de escrever; o
  source os diz em `tests_dirs` (fora de `tests`), e o editor avisa (`#testsDirs`) e os conta no checklist.
  O `moj push` os pula e avisa (moj-cli `_pairs`; o `--rawfile` num diretório matava o push), e o 409 chega ao editor
  com `error.name` (frase nos três idiomas). O `moj clone` não os traz (e avisa quais); o ENVIO do pacote
  (`/problems/upload`) que não os traz como diretório = 409 `dir_tests_dropped` (`error.dropped`/`count`;
  `pkg_dir_tests_gone`), depois da trava de revisão e antes de gravar — o `force` dela NÃO passa; só
  `drop_dir_tests:true` (`moj upload --force`, o "enviar mesmo assim" do editor, `sendUpload`). Mojtools:
  `validate-problem.sh` pareia com `-e`, `gen-problem-json.sh` conta o diretório. Testes: `smoke-problem-dir-tests.sh`,
  mojtools `make test-dir-tests`.
- **SUBMISSÃO DE FUNÇÃO DECLARADA = `FUNCTION_LANGS=c,py` no `conf` do pacote** (2026-09-30, decisão do Ribas: chave
  explícita, nada inferido). Ter `scripts/<lang>/compile.sh` NÃO é o sinal — o slot COMPILE também é ban e OpenMP/MPI,
  em que o aluno escreve o programa inteiro. O `mojtools/gen-problem-json.sh` a serve como `function_langs` (ids
  canônicos) e o editor do aluno abre VAZIO nessas linguagens: treino (`problema.js`) e o contest com o módulo
  `esqueletos`, pelas funções puras de `web/shared/editor-skeleton.js` (fonte única da regra; teste
  `smoke-esqueletos.js.sh`). O `/contest/problems` a repassa do json servível, como o `has_samples` (a rota não abre o
  pacote). Quem grava: `moj fn`/`install-fn.sh`, o template "Submissão de função" do editor web (`function:true` no
  `template.json`, repassado pelo `/problems/script-templates`) e o campo da aba Limites (`cf_fnlangs`). O validador
  reprova linguagem sem driver (`conf_function_sane`); a heurística `mojtools/fn/driver-langs.sh` só avisa e alimenta a
  migração `server/bin/function-langs-migrate.sh` (dry-run; 54 pacotes no dev). O tl-checksum ignora a linha. ⚠ Ordem
  de deploy: mojtools (filtro do tl-checksum) no servidor E nos juízes ANTES da migração. Testes:
  `smoke-function-langs.sh`, `mojtools/fn/test-function-langs.sh`.
- **Pacote canônico**: o formato é descrito, por inteiro e num lugar só, em **`docs/PACOTE.md`**
  (arquivos do pacote, `.moj-meta.json`, `.moj-id`, ORG, COLEÇÃO, ciclo validar→calibrar→publicar).
  **Mudou o pacote? Atualize o `docs/PACOTE.md` no MESMO commit** — é a fonte única, e os outros
  repos (`mojtools`, `moj-cli`) apontam p/ ele. Abaixo só o que é consequência NO CÓDIGO do cdmoj:
  **`languages`** = ids de linguagem de submissão permitidos
  (`[]`/ausente = todas as PADRÃO); o `gen-problem-json.sh` o serve no índice do treino, o dropdown
  do treino filtra por ele, e ele é o último elo da cadeia de fallback de linguagem do contest
  (override-no-contest → whitelist do contest → default do pacote → todas). A cadeia tem FONTE
  ÚNICA em **`lib/langs.sh`** (`effective_problem_langs`/`lang_allowed`) e é **FORÇADA no
  `/submit` e no `/contest/offline-submit`** (`400 lang_not_allowed`, extensão canonicalizada
  py3→py/cc→cpp) — a listagem `contest/problems.sh` usa a mesma função; o dropdown é só
  conveniência. **A PORTA grava a linguagem CANÔNICA** (`lang_canon_ext`, 2026-09-14): `/submit`,
  `offline-submit` e `test-run` mandam `lang:"CPP"` p/ `.cpp/.cc/.cxx/.c++` (e `.hpp`), `C` p/
  `.h`, `PY` p/ `.py3` — spool, history, archive, TL, auto-verdicts e roteamento por linguagem
  veem só o canônico (antes `lang:"CC"` não casava juiz nenhum e morria em "Language 'cc' not
  availale"). O `filename` do aluno fica intacto; quem renomeia a cópia de trabalho é o
  `mojtools/build-and-test.sh` (gêmeo `mojtools/lang-canon.sh`). Normalizadores de chave de TL
  (`tl-store.sh`, `calib.sh`, `preflight.sh`) usam a mesma função. Teste: seção "C++" do
  `smoke-submit-pipeline.sh`. Era assim (2026-07-22): o dropdown é só
  conveniência (2026-07-22; antes era decorativa e trocar a extensão burlava o ban de função). **Linguagens EXÓTICAS/custom** (`pddl`, `grepe` do curso de compiladores,
  `sas`/`l`/`lpp`/`downward`, …) são **opt-in** em `web/shared/languages.js` (flag `optIn`): NÃO
  aparecem no dropdown por padrão — só quando o problema as **declara** em `languages`. Um id
  exótico não-registrado aparece com o próprio id como label (fallback do `langById`). Habilita,
  p.ex., um problema "só-PDDL" ou "só-grepe".
  **Correção especial** opcional em `scripts/` (checker `compare.sh`, `scripts/<lang>/compile.sh`, …;
  ver `mojtools/docs/correcao-especial.md`): round-trip completo via **`scripts_files`**
  (`[{path,content_b64,exec}|{path,symlink}]` — binário e symlink suportados) + **`score_text`**
  (`tests/score` cru) — `read_problem_source` emite, `apply_problem_fields` grava (scripts_files
  presente = SUBSTITUI `scripts/` inteiro; paths validados, confinados; +x preservado). O **editor
  web gere `scripts/`** na sub-aba **"⚙ correção"** da aba **Soluções & Correção** (lista editável
  + seletor de **templates** via `GET /problems/script-templates`, que lê
  `mojtools/script-templates/` — criar template = criar uma pasta lá) e envia `scripts_files` no
  save; a CLI (`moj push/clone`) faz o mesmo round-trip.
  Mexer em `scripts/` muda o tl-checksum ⇒ recalibração.
  **Driver canônico no pacote = STUB, nunca cópia** (ver `mojtools/CLAUDE.md`): o que roda no
  **host** (`compare.sh`, `<lang>/prep.sh`, `summary.sh`) vai como um stub de ~10 linhas que chama o
  do mojtools; só o que entra na **jaula** (`<lang>/{run,compile}.sh`) é cópia. Cada pacote com a sua
  cópia da bridge do checker fez um bug de `bwrap` nascer replicado em 198 pacotes (e **UE em todo
  teste** de quem a usasse). No `script-templates.sh`, o `exec` sai do bit **+x do ALVO** do symlink —
  stub sem +x = todo problema criado pelo editor nasce quebrado.
  O **título de exibição** é o `.moj-meta.json` `display_title` (o `% Título` do enunciado é legado,
  removido no render — o `<h1 class="moj-title">` vem do campo). **`write_meta` sempre popula
  `display_title`**: se o setter não mandar título e o meta ainda não tiver um, deriva do enunciado
  (`%`/`#+title`/`\section`) ou, em último caso, do slug — o editor nunca vem em branco e treino/gestão
  não caem no slug. (Problemas migrados sem esse campo mostravam o id/vazio.)
- **Gravação idempotente**: ao escrever arquivos do pacote use `_putfile` (exatamente 1 `\n` final).
  `jq -r` sempre encerra com `\n`; sem normalizar, cada "Salvar" inchava os arquivos.
- **Renderizar enunciado**: chame `mojtools/render-statement.sh` (via `$MOJTOOLS_DIR`) — é o
  **mesmo** renderer do "Pré-visualizar" e do HTML servido. Não recriar pandoc à parte.

## Frontend (`web/`)

- Vanilla **ES modules, sem build**, servido estático. `shared/` = cliente de API (`api.js`),
  auth/token (`auth.js`), `ui.js` (`el()`, helpers de DOM), editor CodeMirror 6 (`editor.js`, com
  fallback textarea; opção `tab`: `'indent'` nos editores de CÓDIGO, `'literal'` (\t) nos scripts em shell,
  `false` = padrão, Tab move o foco — regra em `shared/editor-tab.js`, por `EditorView.domEventHandlers`, NUNCA
  listener no `view.dom`: pegaria o Tab do painel de busca e o dos campos de snippet), gráficos SVG, bandeiras/assets offline.
- Editar e recarregar vale na hora (sem bundler). Validar: `node --check web/**/<arquivo>.js`.
- Editor de problema: `web/problemas/editar.{html,js}` (abas; chama `/problems/*`).
  **🧪 testar no juiz** (2026-09-24): sub-aba de Soluções & Correção = o `moj testrun` na web — módulo
  `web/problemas/testrun.js` (`makeTestRun(ctx)`; API injetada por `ctx`, testável no node:
  `smoke-testrun-panel.js.sh`), painel `#trunPanel` fora do `#solsWrap` como o `#scrPanel`; arquivo
  escolhido e não editado vai com os BYTES (`fileToBase64`), colado vai como texto; lista de runs por
  problema no `localStorage` (`moj_testruns_<id>`), cartões EM LUGAR, poll serializado; o 🧪 de cada
  solução testa a versão do editor sem salvar. `testsTable` (tabela `soltests`) é a fonte única da tabela
  de testes — o `solsBlock` da calibração usa a mesma. **Editorial por idioma**: a barra da aba Resolução
  tem os chips "+ EN/+ ES" (`renderEdLangBar` → `addTransLang`) sem exigir enunciado traduzido — o
  servidor grava só `docs/solucao.<l>.md`; "✕ remover o editorial em X" zera só o editorial
  (`smoke-editorial-langs.js.sh`).
- **Aba Limites do editor = TRI-ESTADO (24/09/2026)**: `CF_YN = [[id, chave, default]]` — chave AUSENTE
  no conf = o default do juiz (`ALLOWPARALLELTEST`/`TLERERUN` ausentes = ligados; `STOPWHEN_*`/`SAMENUMA`
  ausentes = desligados); o checkbox mostra o EFETIVO e salvar só escreve a chave quando difere do default
  ou já existia. Antes um `ALLOWPARALLELTEST` ausente aparecia desmarcado e qualquer clique gravava todos
  os checkboxes como `=y/=n`. Linha com o MESMO valor (aspas à parte) fica byte a byte (`confUpsert`, 08/12/2026:
  `.05+1` virava `".05+1"` — outro tl-checksum, recalibração a cada Salvar sem ter mexido). Card **🧩 Problemas paralelos** (`CPUNEEDED`, `SAMENUMA`). Teste:
  `smoke-limits-tab.js.sh`. **Máquinas** (treino/admin): linha da política global de testes em paralelo
  (`host:"*"`), `P≤` = `parallel_max` por juiz, largura/SMT/nó/hold na célula de slots.
- **i18n pt/en/es (mecanismo ÚNICO, `shared/i18n.js`; doc + GLOSSÁRIO do espanhol em
  `docs/I18N.md`)**: `T('texto pt','text en','texto es')` é o jeito canônico de escrever QUALQUER
  string de exibição no JS (es ausente cai no en, en ausente no pt; datas por `uiLocale()`); o HTML
  estático leva os atributos **`data-en`/`data-es`** (+ `-ph`/`-title`/`-html`/`<html
  data-en-doctitle data-es-doctitle>`), traduzidos por
  `shared/i18n-dom.js` (inclua o `<script>` na página). Um só `LANG` de módulo governa tudo, com
  **precedência**: **LOCALE do contest** (`pt|en|es`, explícito, via `setLang(loc)` sem persist nas páginas de
  contest — `basic.locale` de `/contest/basic`) **> `?lang=` na URL > seletor PT · EN · ES do usuário**
  (header do site, `setLang(l,{persist:true})`, localStorage `moj_lang`) **> idioma do browser**
  (`es-*` ⇒ es, outro não-pt ⇒ en). Os botões PT · EN · ES são **`shared/lang-toggle.js`** (fonte única): no
  `site-header.js` recarregam a página; nos **tutoriais de papel** (`contest/ajuda/_tutorial.js`) trocam EM
  LUGAR (o `i18n-dom.js` é reversível) — e o `?lang=` da URL acompanha o clique, senão um reload com
  `?lang=en` na barra desfaria o PT escolhido (teste `smoke-lang-toggle.js.sh`). Dentro do contest o
  `LOCALE` fixa o idioma e não há seletor. O **`?lang=`** (2026-08-24) é para o link que alguém
  MANDA — e-mail de convocação p/ sede de fora, tutorial passado adiante: sem ele quem escreve o
  e-mail não tem como garantir a versão que o destinatário vai abrir. Ele **grava** (senão o
  idioma se perderia no primeiro clique) e **perde para o LOCALE do contest**, igual ao seletor.
  Tag `es*` abre em espanhol; outra que não comece por `pt` cai em `en` (mesma regra do
  navegador). **NÃO** traduzir: **veredictos** (string vem do servidor — só o rótulo à
  volta), enunciados, **títulos de problema/nomes de contest/time**, corpo de notícias, tags.
- **ENVIO DE SOLUÇÃO = `web/shared/submit-ux.js`, SEM pop-up** (decisão do Ribas, 01/10/2026). Fonte ÚNICA do
  botão de envio no contest (linha, editor, tela cheia, janela ⧉) e no treino: `makeSubmitFlow` = máquina POR
  PROBLEMA (os botões do mesmo problema compartilham; `sending` começa NO CLIQUE, antes do `fileToBase64` — era a
  janela do clique duplo; `sent` verde 1,5 s ignorando cliques; `confirm` âmbar 5 s quando o código — hash
  linguagem+conteúdo no `localStorage`, gravado só após sucesso — é igual ao último enviado: o 2º clique NO MESMO
  botão envia) e `attachSubmitButton` (o DOM: `aria-disabled`/`aria-busy`, nunca `disabled`, p/ o verde não sair
  cinza; linha `role=status` com a hora do SERVIDOR). No contest o botão da linha manda SÓ o arquivo e o limpa; o
  do editor manda SÓ o editor. A resposta do `/submit` (`epoch/lang`) vira linha OTIMISTA em
  `makeSubmissionsTable().addPending` + `load({fresh:true})` (parâmetro anti-microcache); a janela ⧉ avisa a
  principal por `BroadcastChannel` (`submitChannel`). Tabela/histórico com pendente re-armam o poll quando o GET
  falha (morria calado). Testes: `smoke-submit-ux.js.sh`, `smoke-contest-submit.js.sh` (fatia o
  `renderSubmitInline` REAL do contest.js — mudou a assinatura dele, ajuste o teste).
- **AUTO-REFRESH É EM LUGAR — a página NUNCA pode parecer que recarregou** (regra do Ribas,
  2026-09-02; já tinha acontecido antes e voltou no painel Sessões & anomalias, que fechava os
  `<details>` a cada 30 s). Painel com timer constrói o ESQUELETO uma vez e, no tick, só troca o
  conteúdo dos contêineres dinâmicos; `<details>`, inputs de filtro, foco, caret e scroll ficam
  nos MESMOS nós; e se o dado não mudou (compare uma assinatura do que aparece — sem
  `computed_at`/relógio), **não toque no DOM**. `panel.innerHTML = ''` só no primeiro carregamento
  e no erro inicial. Helpers em `shared/admin-ui.js`: `swap(box,node)`, `swapIf(box, sig, build)`
  (assinatura em `box.dataset.sig`), `sigOf(...)`, `everyVisible(panel, ms, fn)`. Moldes:
  `status-tab.js` (esqueleto + `swapIf` por seção), `anomalies-tab.js` (`sig()` sem `computed_at`),
  `tasks.js` (ADIA o re-render enquanto um textarea está sujo/focado), `mlinux-tab.js` (na coleta só
  a caixa da coleta troca), `central-tab.js` (só "Ao vivo" se refaz). O `review-board.js` (12 s)
  ainda refaz o DOM — pendente. **Teste**: `server/test/admin-inplace.js.sh` (FakeNode + dom.js +
  admin-ui.js + o painel sem imports; `load()` 2× com o mesmo dado mantém a identidade dos nós,
  `<details>` aberto e o texto digitado) — painel novo com timer ganha um caso lá.
- **CONTAGEM DE PROVA CONTA PELO RELÓGIO DO SERVIDOR** (`web/shared/server-clock.js`, 18/10/2026; relato do Daniel Saad na
  Maratona Padawan do IFB: duas máquinas de juízes mostravam tempos diferentes para o fim — cada contagem usava o relógio
  do computador). Toda resposta da API passa pelo `timedFetch` do `api.js`, que lê o cabeçalho `Date` e alimenta a
  estimativa servidor − navegador (mediana das últimas 15; sem requisição a mais). Comparar com horário que veio da API
  (início, fim, freeze, idade de tarefa/voto) = **`serverNow()`/`serverNowMs()`**, NUNCA `Date.now()` — que fica só p/
  intervalo local e cache-buster. Guarda: `smoke-server-clock.js.sh` (3 máquinas com relógios diferentes mostram o mesmo
  tempo; grep em `web/contest/`). A participação virtual tem o seu (`m.now`) e o `moj-comp` mede o desvio no login.
- **Toda tela/string nova NASCE nos TRÊS idiomas** (`T('pt','en','es')` no JS, `data-en` + `data-es` no
  HTML; espanhol latino-americano neutro, glossário em `docs/I18N.md`) — deixar só em PT é **bug**, igual
  doc atrasada; nunca renderize texto de exibição sem passar pelo `T`/`data-en`/`data-es`.
- ⚠️ **Campo de data/hora: SEMPRE o par `toLocalDT`/`dtToEpoch`** (`shared/contest-config/util.js`),
  NUNCA `toISOString()`. `<input type="datetime-local">` é lido por `Date.parse` em hora **LOCAL**;
  preencher com `toISOString()` (**UTC**) não fecha o ida-e-volta e **cada Salvar empurra o valor
  pelo offset do fuso** (o painel de Inscrições empurrava +3 h por clique, e a janela nascia +3 h
  na tela). O mesmo vale p/ `type="date"`: componentes locais dos dois lados. `toISOString` só em
  coluna de CSV/nome de arquivo, onde UTC é o combinado.
- ⚠️ **`T()` no TOPO do módulo congela o idioma**: o valor é calculado no import, ANTES de
  `initContestShell` aplicar o `LOCALE` do contest (o rótulo sai no idioma do browser). Rótulo de
  aba/estado/tipo tem de ser **fábrica preguiçosa** — `const TABS = () => [...]`, chamada no render
  (padrão em `bank-panel.js:14`, `contest/admin/admin.js`, `audit-tab.js`).
- **Rótulos da NAV do contest são bilíngues no FRONT** (`shared/nav-i18n.js`): o servidor
  (`navbuttons.sh`) manda label PT fixo e a **URL é o identificador estável** — `navLabel(url,label)`
  resolve o par pt/en na renderização (os 4 renderizadores de nav — `contest-shell.js`,
  `lib/contest-chrome.js`, `contest.js`, `score/score.js` — re-pintam no evento `moj:lang`).
  **Botão novo no `navbuttons.sh` ⇒ linha nova no mapa do `nav-i18n.js`** (sem a linha ele cai no
  label PT do servidor — não some, mas vira string só-PT, que é bug). Datas: `toLocaleString(uiLocale())` (e
  `toLocaleDateString`/`TimeString` idem) — NUNCA sem argumento: sem locale o formato é o do NAVEGADOR,
  não o da interface (o `lang` do documento não governa o `Intl`), e um contest em espanhol aberto
  num navegador em inglês mostrava data americana.
- **Painel de admin do contest = SHELL + nav por MÓDULOS + painéis.** `web/contest/admin/admin.js`
  só renderiza; a navegação vive em **`nav.js`** (puro, testável em node): `GROUPS()` (4 grupos
  comuns `central|prova|pessoas|operacao` + os de EVENTO `evento|maquinas`, que só aparecem com
  módulo ligado, depois de `span.groupbar-sep`), `PANEL_MODULE` (painel → módulo que o liga; ids de
  painel são ÚNICOS no painel inteiro), `ALIAS` com TODOS os hashes antigos — 1ª geração (13 abas)
  e 2ª (4 grupos de agosto: `pessoas/maquinas`→`maquinas/gate`, `prova/rodadas`→`evento/rodadas`…) —
  e `resolveHash(hash, mods)`, que resolve pelo ID em qualquer grupo visível e manda painel de
  módulo desligado p/ **Central › Módulos** com aviso (`inst.notice(texto)`). Renomeou/moveu painel?
  ATUALIZE o ALIAS e o `TARGET` da Central. Os módulos vêm de `basic.modules`; o painel Módulos
  dispara `moj:modules` e o shell re-renderiza. Cada painel é um `<nome>-tab.js` exportando
  `make<Nome>Tab(CONTEST, opts)` → **`{panel, load}`** (construído uma vez e escondido: mantém
  filtros/timers; `load()` roda de novo a cada volta) e recebe **`opts.has(mod)`** p/ gatear as
  próprias seções (Staff: balões; Situação: cards de balão; Sessões: dica de rodada; Relatório:
  rodadas; Regras: campo legado do gate). Helpers compartilhados (CSV, `downloadAuthed`,
  `fmtS/fmtDate/fmtEpoch`, `PRIV_RE`, `field/chk/mkBool`, `swap/swapIf/sigOf/everyVisible`) em
  **`shared/admin-ui.js`** — não recrie a 4ª cópia. A **Central** (`central-tab.js`) renderiza o
  `preflight` como lista acionável: o mapa `TARGET` (id da checagem → `[grupo, painel]`) mora no
  FRONT (checagem nova aparece sozinha e só ganha botão quando entrar no mapa — e só se
  `opts.visible(painel)`); cartões "Gerar" de módulo (documentos/rodadas/telão) só com o módulo.
  `settings-tab.js` REALOCA os nós vivos do `makeSettingsEditor` em 5 `<details>` por ÍNDICE —
  mudou a ordem dos campos no editor? Ajuste o `GROUPS` de lá (campo que precisa ser achado por
  nome leva `data-k`, como o `login_ua_substring`). Raiz do painel: uma caixa = raiz `.section`;
  várias caixas/esqueleto = raiz `div` + caixas `.section`. Botão destrutivo: com texto `btn
  danger`; ícone em linha `btn ghost danger` (+ `small` só de tamanho).

## Testar / rodar

- **Interface fora do navegador = `server/test/*.js.sh`** (58): recortam o código REAL do `web/`, põem DOM/API falsos na frente
  e rodam no node pelo `server/test/js-run` (script clássico, `print(...)`; `process.exit(1)` na falha; quem imprime `ok:`/`FAIL:`
  tem de fechar com `RESULT: …`, senão reprova: promessa pendurada sai calada). Sem node eles PULAM com rc 0: olhe a saída.
- `bash -n server/**/<arquivo>.sh`; `node --check web/**/<arquivo>.js`.
- Round-trip de pacote: `source server/api/v1/lib/problems.sh` e exercite
  `apply_problem_fields`/`read_problem_source` num diretório de scratch (defina `RUNDIR`,
  `TREINO_JSONS`, `MOJ_TL_STORE` para não tocar no real).
- Em dev sem sandbox real (`fbwrap`, no-op do firejail), `validate-problem.sh` **defere** a
  execução das soluções para a calibração no juiz — não é bug.
- **Smoke nunca escreve nos dados do checkout** (`run/`, `contests/`, `moj-problems/`): o `etc/common.conf` aponta o
  `RUNDIR` para o `run/` de verdade. O `test/fixture.sh` dá a cada processo um `RUNDIR` temporário quando o ambiente não
  traz um (08/12/2026: o smoke-admin punha um alerta "TRAVOU" no outbox do dev a cada execução, e outros gravavam
  `run/team-host/`, `run/tl/col#p*.cks` e o log de atividade do treino real); smoke que não sourceia a fixture exporta
  o seu (`RUNDIR="$FIX/run"`). Conferir: rode a suíte e `find run contests moj-problems -newermt @<início>` — vazio.
  Não há `inotifywait` nesta máquina.

## Convenções

- **PRODUÇÃO SÓ RECEBE CÓDIGO VIA GIT**: no servidor e nos juízes, `cdmoj`/`mojtools`/`judge`/
  `moj-cli` mudam SÓ por `git pull` (deploy = pull + `make deploy` + restart). Nunca editar
  código direto na máquina — mod local bloqueia o próximo pull e não tem histórico. Estado
  local legítimo = APENAS config/segredo de runtime (`bot.conf`, `agent.env`, `run/secrets/`,
  `~moj/mojinho-live/`). Vale p/ humanos e agentes.

- Commits em PT, presente, prefixados pelo componente (ex.: `problemas: …`, `score/stats: …`). O rodapé
  leva **só** `Co-Authored-By:` — **nunca** uma linha `Claude-Session:` (ruído no histórico).
- **PULL REQUESTS: `docs/PULL-REQUESTS.md` é o padrão** (fonte única, vale p/ os 4 repos; no workspace a
  skill `revisar-prs` aponta p/ ele):
  - revisão ADVERSÁRIA, com as recomendações validadas;
  - o Ribas decide PR a PR, com recomendação e racional;
  - worktree (este checkout é o dev), com os nossos commits no branch do PR (nunca rebase nem force-push no
    fork) e testes que falham sem eles;
  - integração nos dois jq e no navegador;
  - publicar (merge commit, comentários, fechamento) SÓ com o OK dele; deploy à parte.
- **DOCS DE USUÁRIO EM pt · en · es** (`docs/i18n.sh` `DOCS_I18N`, espelho em `web/shared/i18n.js`):
  mudou um doc da lista ⇒ no MESMO commit `bash docs/i18n.sh diff <DOC>` (o que mudou no PT desde o
  carimbo), aplicar em `docs/en/` e `docs/es/` (inglês em STE; comando/código byte a byte iguais, só
  comentário se traduz; rótulo de tela como a UI o mostra) e `bash docs/i18n.sh stamp <DOC>`. Porta:
  `server/test/smoke-docs-i18n.sh` (também no `make check`). Link da UI p/ doc traduzido: `docHref()` no
  JS, `data-en-href`/`data-es-href` no HTML (o `i18n-coverage.sh` cobra). Regras: `docs/I18N.md`,
  "Documentação".
- **Documentação junto com o código** (doc atrasada = bug): rota/campo novo → `docs/API.md` **e**
  `web/api/openapi.json` (manter os dois em sincronia); arquitetura/fluxo → `docs/OVERVIEW.md`/`docs/FLOW.md`.
  `bash docs/build-html.sh` p/ refazer o HTML.
- **Aviso de CLI desatualizada é do SERVIDOR** (`lib/cli-version.sh`, 2026-09-03): toda resposta a
  uma CLI leva `X-Moj-Cli-Status`/`X-Moj-Cli-Latest` (referência `web/moj.build`, regenerado pelo
  `make cli-dist` — os cinco `web/moj*` são artefatos POR CHECKOUT, fora do git desde 07/12/2026: nada de commit de
  artefatos; deploy estático com moj-cli nova = `make -s cli-dist`); CLI ANTIGA (UA `curl/*` + Bearer, sem marcador) ganha a dica "rode moj update"
  ANEXADA à `error.message` — é o único canal que alcança quem nunca atualizou (caso Edson
  02/09: create 400 mascarado como 404 por CLI de antes de agosto). Teste: `smoke-cli-version.sh`.
- **API mudou ⇒ ressincronizar `web/` E `moj-cli/` no MESMO commit** (não só a doc). Os dois são
  clientes do contrato da API. Antes de fechar, VERIFIQUE de fato: a home carrega, o login funciona,
  `moj login`/`moj whoami` funcionam contra a base real. Regressão de API costuma se manifestar como
  "web não carrega / não loga / 502" — investigue o servidor, não só o cliente.
- **Armadilha `//` do jq com BOOLEANO (vazou prova em elaboração p/ a internet):** o `//` trata
  **`false` como vazio**, igual a `null` — `false // "x"` devolve `"x"`. Então
  `jq -r '.public // "unset"'` **nunca** devolve `"false"`, e a checagem que dependia disso virou
  código morto: **todo problema privado ia parar na lista pública anônima do treino** (com
  enunciado). Para testar bool use **`jq -e '.campo == true'`** (ou `== false`). `// false` como
  *default* é seguro (o fallback é o próprio valor falsy) — o veneno é `//` com um sentinela.
  O portão da lista pública tem teste: `server/test/smoke-public-index.sh`; a rede de segurança é
  `server/bin/audit-public-index.sh`.
- **`/submit` do TREINO confere a VISIBILIDADE do problema** (2026-09-18): público = um teste de
  arquivo em `var/jsons/` (caminho quente intacto); não-público só passa p/ dono/colaborador/membro
  da org (`problems_denied_for` + o id tem de CONSTAR do índice de donos — o "desconhecido não nega"
  daquela função seria fail-open aqui). Privado alheio e inexistente = o MESMO `404
  problem_notfound`, nada vai ao spool nem ao history. Antes, um id privado conhecido era julgado e
  devolvia veredicto + report a qualquer conta. Teste: `server/test/smoke-submit-visibility.sh`.
  Fixture de teste que submete no treino precisa do `var/jsons/<id>.json` público.
- **ENVIOS NA FILA: teto no treino/listas, menos prioridade na prova** (01/10/2026; relatos de alunos: 10 cliques
  = 10 julgamentos). A PRIORIDADE decide. Treino (inclusive a virtual) e contest de LISTA (`CONTEST_PRIORITY`
  `lista-publica`/`lista-privada`, AUSENTE = `lista-publica`): no máx. `SUBMIT_MAX_INFLIGHT` (3; conf ou env; 0
  desliga) envios esperando o juiz por conta ⇒ **429 `submit_busy`** (`submit.sh`, sob `flock` em fd DINÂMICO
  — o fd 8 é do `vr_lock`). Prova/super: sem teto; com mais de `SUBMIT_DEPRIO_PENDING` (5) esperando, o job
  entra na MESMA banda com o nome adiantado `SUBMIT_DEPRIO_DELAY` (120) s — `deprio_delay` no `judged.sh` E no
  gêmeo `daemons/spool-drain.py` (mexeu num, mexa no outro). A contagem é UMA função, `user_queue_pending`
  (`lib/users.sh`, gêmeo `queue_pending()` no Python): pendentes do history menos os segurados em `review/`, e
  com `<id>` só ATÉ a linha daquele envio (spool represado: o time que mandou 8 antes de o daemon ler o 1º não
  pode ter os 5 primeiros adiantados). O servidor NUNCA barra conteúdo — há quem reenvie o mesmo código de
  propósito (heurística aleatória); o "mesmo código" é só da TELA. As carências do `q_claim` contam a idade
  real (`enq` do `.cmeta`); só a ordem e a promoção de famintos leem o nome do job. A Central avisa
  (`submit_cap`, warn) contest icpc/obi SEM prioridade escolhida. Testes: `smoke-submit-inflight.sh`,
  `smoke-submit-deprio.sh` (+ mutantes), `smoke-preflight.sh`.
- **PRIORIDADE EDITÁVEL E AUDITADA; SUPER SÓ DO SUPER-ADMIN** (01/10/2026, pedido do Ribas). Escritor ÚNICO
  `cc_set_priority` (`lib/contest-create.sh`; `cc_priority_ok` = a allowlist): grava `CONTEST_PRIORITY` e audita no
  contest (`priority de=… para=… via=…`) E na trilha central do treino (`contest-priority contest=…`, o feed 📜
  Atividade); mesma prioridade = nada gravado. Duas portas: Central › Regras (`/contest/admin/settings`, admin do
  contest: lista-publica/lista-privada/prova; Super = 403 `priority_forbidden`; contest em Super = 403
  `priority_locked`) e Painel do treino › Contests (`/treino/admin/contest-priority`, só `is_superadmin` — inclui
  Super). ⚠ Super NUNCA se decide numa sessão de contest: lá a conta `.admin` é LOCAL e o NOME não prova que é o
  super-admin do treino (qualquer admin cria uma conta local com o nome que quiser) — só sessão do TREINO. Criação:
  o ASSISTENTE não tem padrão ("— escolha —" e não cria sem escolher; TCP 2026: a oficial nasceu `lista-publica`
  sem ninguém escolher) — a API/CLI sem o campo seguem `lista-publica`; Super só com `superadmin_login "$creator"`; `duplicate` de contest Super por outra conta nasce `prova`; o
  nascimento entra na trilha (`via=criação`). A banda muda só p/ os envios seguintes. Clientes: bloco no FIM do
  `settings-editor.js` (índices 35–37 no GROUPS; vai no `getValue()` só quando MUDA), coluna no painel do treino,
  `moj-contest settings set priority=…` e `moj-contest priority <cid> <p>`. Testes: `smoke-contest-priority.sh`,
  `smoke-settings-groups.js.sh`, `moj-cli/test/contest-priority.sh`.
- **NOME DE ARQUIVO DO ALUNO É ENTRADA HOSTIL, e ele viaja até um `/bin/sh`.** O `filename` do
  `/submit` vai no job, o agente do juiz materializa a fonte **preservando o nome**, o
  `build-and-test.sh` a copia p/ dentro da jaula e o `mojtools/lang/*/compile.sh` monta um
  Makefile cujo recipe o make entrega ao `/bin/sh` **cru**. Resultado: o MESMO código dava
  **AC como `l.cpp` e Compilation Error como `l(1).cpp`** — e o `(1)` é a marca que o NAVEGADOR
  gruda em download repetido, que o time nem escolheu (relato, 2026-08-24). Quem garante o nome
  sadio é **a porta**: `safe_src_filename` (`lib/common.sh`), aplicado em `/submit`,
  `/contest/offline-submit` e `/problems/test-run` (o rejulgamento já monta `solution.<ext>`).
  Duas coisas não-óbvias: (1) **espaço é IRREPARÁVEL dentro do make** (whitespace É o separador
  de lista de prerequisito/target) — por isso ele é REMOVIDO aqui, e não só citado lá; (2) a
  limpeza é **lista NEGRA de ASCII**, nunca `[^[:alnum:]…]` — sob fcgiwrap o locale é `C`, onde
  `[:alnum:]` é ASCII puro, e a lista branca comeria o `ç` de `Solução.java` **em produção
  passando no dev** (em Java o arquivo TEM de casar a classe pública). O juiz também foi
  blindado (aspas no recipe, `printf %q` no `binfile.sh` — `mojtools/check-quoting.sh`), mas
  defesa em profundidade não substitui a porta. Teste: `smoke-submit-pipeline.sh`.
- **BINÁRIO PRESENTE ≠ CAPACIDADE PRESENTE — prove a ferramenta externa NA IMAGEM.** O
  `_pr_render` chamava `paps --format=pdf`; a opção só existe no **paps ≥ 0.7** e a imagem tem
  **0.6.8**. Resultado: durante meses **toda** impressão de código-fonte saiu só com a folha de
  rosto (`docok=0` ⇒ capa sozinha no cache + "não foi possível converter" impresso nela), e o
  `2>/dev/null` apagou a mensagem. **No dev o comando funciona** — paps 0.8 —, então a revisão
  passou; quem descobriu foi a sala, no ensaio da Maratona. É a irmã da armadilha do `jq 1.7 ×
  1.8` logo abaixo: *o dev aceita, a imagem recusa*. Regra: ferramenta externa nova em
  `server/**` se prova **dentro do container** (`podman exec`) e ganha asserção de CAPACIDADE no
  `deploy/Containerfile` — rodar a cadeia de verdade e exigir a saída, nunca só `command -v`.
  E o caminho quente da impressão tem teste próprio (`server/test/smoke-print-render.sh`), que
  cobre ASCII, UTF-8 e **ISO-8859-1** (o `.cpp` do Dev-C++ com `// solução` fazia o paps abortar:
  ele só lê UTF-8 ⇒ hoje passa por `iconv -c`).
- **CUSTO DA FOLHA = o `caption:` do ImageMagick, e ele é CACHEADO** (03/10/2026, TCP 2026: ~3,6 s por
  folha no servidor e os picos de load da prova acompanhando as rajadas de impressão). O corpo
  automático do `caption:` renderiza o texto várias vezes para achar o tamanho, e os RÓTULOS FIXOS
  ("TAREA N.º…", a linha de páginas, "Firma…") eram ~1,6 s dos 2,3 s de magick. Hoje cada letreiro
  da capa e do balão vira um PNG em `run/print-cap/<md5>.png` (`_pr_cap_tile`/`_pr_addcap`, `lib/print.sh`)
  e a folha só compõe: 2,5 s → 0,46 s (0,74 s na 1ª folha de um time). O magick desta lib roda com
  `MAGICK_THREAD_LIMIT=1` (`_pr_magick`; −20% de CPU, mesmo tempo). ⚠ No IM7 os settings vazam
  entre letreiros (parênteses NÃO isolam): o `-weight` do letreiro anterior e o `-strokewidth` das
  linhas da folha mudam o corpo calculado, e o tile tem de reproduzir esse estado — letreiro novo
  ou traço novo na folha ⇒ rode o `smoke-print-captions.sh`, que compara PIXEL A PIXEL com a via
  inline (`PR_CAP_CACHE=0`). Deploy que mexe no `print.sh` refaz os PDFs em cache (`_pr_cache_ok`
  usa a lib como entrada): não faça no meio de uma rajada de impressão.
- **Armadilha `jq 1.7` (imagem) × `jq 1.8` (dev) — causou outage silencioso da listagem inteira:**
  no **jq 1.7** (Debian, o da imagem de produção) o **valor de um campo de objeto NÃO aceita operador
  binário solto** — `{a: X + Y}`, `{a: .x // 0}`, `{a: .x == 1}`, `{a: .x and .y}` são **erro de
  sintaxe**. O **jq 1.8** (dev) aceita. Escreva SEMPRE com parênteses: `{a: (X + Y)}`. O sintoma em
  produção é cruel: o `2>/dev/null` engole o erro, o jq seguinte recebe stdin vazio, **sai 0 sem
  imprimir nada**, o `|| fallback` não dispara e o cliente recebe **200 com CORPO VAZIO**
  ("Resposta inválida do servidor" na web; `moj ls` mudo). Guard: **`make check-jq`**
  (`server/test/jq-portability.sh` compila os ~900 programas jq com o jq da imagem).
  Corolário: função que alimenta um `| jq` **nunca** pode devolver vazio (ver `owners_merged`).
- **Armadilha `jq -R`/`jq -s` com ENTRADA VAZIA — o board e o Painel ficavam MUDOS (200 + lista
  vazia):** um `jq` que lê do stdin e **não recebe entrada nenhuma** não roda o programa: **não
  imprime nada e SAI 0**. Então `… | jq -Rc '[inputs|…]' || echo '[]'` **não** cai no `|| ` (não houve
  erro!) e devolve **string vazia**. Era o `calibrating_set`: com as filas vazias — o estado NORMAL —
  ele voltava `""`, o `/problems/status` fazia `--argjson CAL ""` (*"invalid JSON text passed to
  --argjson"*), o jq grande morria e o handler caía num fallback `{total:0, problems:[]}`. Conserto:
  **`jq -n`** (roda o programa uma vez mesmo sem entrada) **e** guarda de vazio no chamador
  (`[[ -n "$x" ]] || x='[]'`) antes de todo `--argjson`. Mesma família do `grep -c` abaixo.
- **MONTE O CORPO ANTES DO CABEÇALHO.** Quem faz `emit_json 200 OK` e só depois roda o `jq` que gera
  o corpo **não tem mais como dizer 4xx/5xx** — o único destino de uma falha vira "200 com lista
  vazia", que o cliente lê como *"você não tem nada"*. Calcule em variável/arquivo, cheque o rc, e
  **só então** emita (ver `handlers/problems/status.sh` e `owners_emit`).
- **Armadilha `jq -s A B` com A AUSENTE — DESLOCA as entradas:** se `A` não existe (ou tem 0 byte), o
  jq só reclama no stderr (engolido pelo `2>/dev/null`), **não aborta**, e `.[0]` passa a ser **B**. O
  programa devolve um `{"problems":[]}` **válido** e a guarda `[[ -n "$out" ]]` não dispara. Use
  **`--slurpfile`** (erra se o arquivo não abre) e valide o arquivo antes. Guard:
  `server/test/smoke-owners-index.sh`.
- **Modo de arquivo do PACOTE é canônico (644/755), NUNCA o umask do processo.** O fcgiwrap roda com
  `umask 007` (p/ o socket unix nascer 0770), então tudo que a API gravava saía **660** enquanto o
  mesmo pacote vindo de `moj upload` (tar+rsync) saía **644** — e como o `tl-checksum` inclui o
  **modo** de `scripts/*`, o MESMO conteúdo dava checksum diferente conforme o caminho (⇒ recalibração
  espúria). Toda escrita de pacote passa por **`_pkg_canon_modes`** (`lib/problems.sh`); pacote antigo
  se conserta com `server/bin/normalize-pkg-modes.sh --apply`.
- **`${var#pat*}`/`${var%*pat}` sobre string de MB é O(n²) — e prendeu um autor de verdade.**
  O `${tarb64#data:*;base64,}` do import de contest varria os 5,2 MB inteiros quando o prefixo
  NÃO estava lá (o caso normal!): **~4,2 s/MB²** no locale C = 119 s ociosa, ~10 min sob carga,
  com o nginx desistindo aos 300 s e o bash seguindo preso em R (28/08/2026, véspera da
  Maratona). Em locale UTF-8 é ~5× PIOR — **nunca introduza `LANG` UTF-8 na imagem** sem
  auditar esses call sites. Regra: strip de data-url usa **`b64_strip_data_prefix`**
  (lib/common.sh — guarda barata: só tenta quando o começo É `data:`); corpo grande vai por
  `read_body_file` + `sed`/`jq` no **stream**, nunca por expansão de parâmetro. Teste:
  `smoke-b64-strip.sh` (semântica + custo + inventário do idioma cru).
- **Corpo GRANDE (pacote de problema) vai em ARQUIVO, nunca em variável:** use **`read_body_file`** e
  `jq … < "$f"`. Cada `jq … <<<"$body"` é um here-string: o bash **regrava o corpo inteiro** num temp
  e o jq **re-parseia tudo**. O `/problems/edit` fazia isso **36 vezes** (~50 s de CPU e 3,6 GB de
  I/O num pacote de 84 MB) e lia os testes de um **pipe** — e o `read` do bash sobre pipe faz **1
  syscall por byte** (1,74 MB/s medido). Resultado: 504 do nginx aos 120 s **com o pacote pela
  metade**. Padrão certo: 1 passada de jq p/ um manifesto (`@sh` + `eval`), streams **NUL**
  (`--raw-output0`) gravados em ARQUIVO e `while IFS= read -r -d ''` lendo **do arquivo** (fd seekable
  ⇒ o bash lê em bloco). Medido: 244 s ⇒ 9,7 s num pacote de 140 MB.
- **Armadilha `grep -c` (causou outage 502):** `grep -c` IMPRIME a contagem (`0`) **e SAI com código
  1** quando não há match. NUNCA escreva `grep -c … || echo 0` (retorna `"0\n0"` → estoura `(( … ))`
  e **inunda o stderr**; sob fcgiwrap o pipe de stderr enche, a escrita bloqueia e o **worker trava** →
  502 em toda a API). Capture direto (`n="$(grep -c … 2>/dev/null)"`, o exit 1 é inofensivo em `$()`) e
  saneie a dígitos (`n="${n//[^0-9]/}"; n="${n:-0}"`) antes de qualquer aritmética.
- **Formato do pacote de problema = doc obrigatória, e a FONTE ÚNICA é `docs/PACOTE.md`.** QUALQUER
  mudança no pacote (arquivos, campos, `.moj-meta.json`, `conf`, layout de `tests/`/`sols/`, de onde
  vem o **título**, seções obrigatórias do enunciado) atualiza o **`docs/PACOTE.md` no MESMO commit**.
  Se a mudança for de **rota/contrato**, `docs/API.md` + `web/api/openapi.json` também (as rotas ficam
  lá; o formato, não). Os demais repos (`mojtools/README.md`, `moj-cli/README.md`, os `CLAUDE.md`)
  **apontam** p/ o `PACOTE.md` e não redescrevem o formato — não recrie a divergência de 4 cópias que
  gerou o bug do título vazio.
- **Não commitar**: `server/var/news/nova-interface.json` (mod local pré-existente).
