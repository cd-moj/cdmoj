# MOJ — Manual do administrador (instalação do zero)

Guia **operacional** para subir o MOJ num **servidor limpo** e deixar a plataforma funcional,
incluindo o passo que nenhuma outra doc cobre: **criar o contest `treino` e a primeira conta
`.admin`**. É complementar ao [`DEPLOY.md`](DEPLOY.md) (referência técnica de nginx/podman) —
aqui a ênfase é a **sequência do zero** e o **bootstrap de dados**.

> Leia antes, se quiser contexto: [`OVERVIEW.md`](OVERVIEW.md) (arquitetura), [`FLOW.md`](FLOW.md)
> (caminho de uma submissão), [`API.md`](API.md) (rotas). Lado do juiz: `judge/README.md`.

## Panorama — o que você vai subir

| Peça | O que é | Onde roda |
|---|---|---|
| **nginx** | serve `web/`/`docs/` estático + `fastcgi_pass` `/api/v1` ao socket | **host** (FORA da imagem) |
| **API** | `fcgiwrap` rodando o `router.sh` (API bash) num socket unix | container `moj-api` (ou `start-fcgiwrap.sh`) |
| **judged** | daemon que consome o spool e **enfileira** p/ o pull; grava veredicto + placar | container `moj-judged` (ou `judged.sh`) |
| **juízes** | máquinas de correção que **puxam** job por heartbeat (modelo pull) | repo `judge/` (uma ou mais máquinas) |
| **bot** (opcional) | bot Telegram, cliente da API (cadastro/alertas do treino) | `mojinho-bot/mojinho-api.sh` |

**Workspace multi-repo** (a `<raiz>` **não** é um repo — junta repos independentes):
o servidor precisa de **`cdmoj/`** (este) + **`mojtools/`** (render/validate/index). `moj-cli/`
é opcional (gera as CLIs servidas). Dados/estado: `contests/`, `moj-problems/`, `run/`.

> **Caminho de instalação.** Escolha qualquer diretório: este manual o chama de `<raiz>` (ex.: `/home/moj/moj`).
> O código descobre a raiz pela posição do próprio checkout (`server/api/v1/lib/workroot.sh`) e usa
> `<raiz>/contests`, `<raiz>/run`, `<raiz>/moj-problems` e `<raiz>/mojtools`. Para pôr dados em outro lugar,
> defina as variáveis (`CONTESTSDIR`, `RUNDIR`, `MOJ_PROBLEMS_DIR`, `MOJTOOLS_DIR`, `NEWSDIR` — ver
> `server/etc/common.conf`) nos `Environment=` dos units / no `ENV`+volumes dos quadlets.

## 1. Pré-requisitos (servidor limpo)

- **SO Linux** com **podman rootless** (caminho recomendado) ou toolchain bare-metal.
- **Kernel com Landlock** (6.2 ou mais novo, ligado: `grep landlock /sys/kernel/security/lsm`). Os programas que abrem
  arquivo de usuário rodam presos por ele (§14) e, sem ele, o servidor não converte nada.
- **Um usuário de serviço** (ex.: `moj`) dono do workspace, dos dados e dos containers. Ele precisa
  de **subuid/subgid** (`/etc/sub{u,g}id` — o `adduser` já cria) e de **linger**
  (`sudo loginctl enable-linger moj`): sem linger não há sessão de usuário e o `systemctl --user`
  simplesmente não sobe nada.
- **Pacotes do host** — no **podman já vão dentro da imagem** (o host só precisa de `podman` +
  `nginx` + `certbot` e, para wildcard, o plugin de DNS: `python3-certbot-dns-digitalocean`). Só no
  bare-metal você instala à mão: núcleo (`bash jq git coreutils util-linux curl`),
  `fcgiwrap` (ou o ELF vendorizado em `server/bin/fcgiwrap`), `pandoc`, `inotify-tools` e a stack de
  mídia (`imagemagick ghostscript poppler-utils qpdf paps`); opcionais LibreOffice/JRE. **Lista
  canônica: `deploy/Containerfile`** (não há *doctor* no lado servidor).
- **Repos** sob a mesma `<raiz>`:
  ```bash
  git clone <cdjudge-cdmoj>    <raiz>/cdmoj
  git clone <cdjudge-mojtools> <raiz>/mojtools
  git clone <cdjudge-moj-cli>  <raiz>/moj-cli    # opcional (CLIs /moj*)
  ```
- **git safe.directory** (o servidor commita nos repos por-problema de dono "estrangeiro"):
  `git config --system --add safe.directory '*'` (a imagem já faz isso).
- **nginx no host** + **TLS** (o cert vive fora deste repo, no diretório do nginx).

## 2. Caminho A — instalação com podman (recomendado)

Tudo como o **usuário de serviço** (`moj`), com o workspace já clonado (`<raiz>/{cdmoj,mojtools}`):

```bash
cd <raiz>/cdmoj
make check            # opcional: bash -n + node --check (só sintaxe)
make image            # localhost/moj-server:<data> + tag :prod (contexto = raiz do workspace)
make install-units    # quadlets -> ~/.config/containers/systemd/ (substitui @WORKROOT@); daemon-reload
```

> Os quadlets são **templates**: o `install-units` troca `@WORKROOT@` pela raiz real (`$(WORKROOT)`,
> default `..`). Instalar por cópia crua deixa o placeholder literal e o container não sobe.

Antes de subir, **crie os segredos** (a imagem cria `run/secrets/`, mas o token é sempre manual —
ver §4):

```bash
mkdir -p <raiz>/run/secrets && chmod 700 <raiz>/run/secrets
TOK="mojw_$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
install -Dm600 <(printf '%s' "$TOK") <raiz>/run/secrets/worker.token
```

Suba os dois containers (mesma imagem, papéis `api` e `judged`, reinício independente):

```bash
sudo loginctl enable-linger moj          # PRIMEIRO: sem linger o systemctl --user não sobe nada
systemctl --user start moj-api moj-judged
```

> **Não use `systemctl --user enable`** nessas units: quem as cria é o **gerador do quadlet** (são
> *generated*, e o `enable` recusa). O `[Install] WantedBy=default.target` do `.container` já as põe
> no `default.target` — com o **linger**, sobem no boot. `start`/`restart`/`status` funcionam normal.

**nginx do host** (fora da imagem) + **TLS** — dois scripts versionados, ambos idempotentes:

```bash
sudo bash server/bin/install-nginx.sh --workroot <raiz> --names "<host>"          # 1) HTTP-only
sudo bash server/bin/cert-setup.sh --email <você@dom> --credentials <dns.ini> \
     --cert-name <host> -d <host> -d '*.<host>'                                    # 2) cert + renovação
sudo bash server/bin/install-nginx.sh --workroot <raiz> --names "<host>" --cert <host>   # 3) + TLS
```

O `install-nginx.sh` também põe o `www-data` no **grupo do dono** — sem isso o nginx não lê o `web/`
nem conecta no socket (**502**). Detalhes (socket 0770, subdomínio de contest, renovação):
**[`DEPLOY.md`](DEPLOY.md)**.

Agora faça o **bootstrap do treino + admin (§5)** e valide com `make smoke` (§8).

> **Atualizar depois:** `make deploy` (build local) ou `make deploy FROM=registry`; `make rollback
> PREV=<tag>`; `make status`; `make logs`; `make restart-judged`. Ver `README.md` + o header do `Makefile`.

## 3. Caminho B — bare-metal (alternativa / dev)

```bash
cd <raiz>/cdmoj
bash server/bin/setup.sh                 # cria run/{sessions(700),spool,results} + NEWSDIR; exec bits; instala CLIs se moj-cli existir
mkdir -p ../run/secrets && chmod 700 ../run/secrets     # setup.sh NÃO cria secrets
TOK="mojw_$(head -c 24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
install -Dm600 <(printf '%s' "$TOK") ../run/secrets/worker.token
bash server/bin/start-fcgiwrap.sh &      # sobe o fcgiwrap em run/fcgiwrap.sock (8 workers)
```

Configure/recarregue o nginx do host (mesmos diretivos da §2) e suba o **daemon** em modo
**produção (pull)**:

```bash
INTAKE_MODE=queue JUDGE_BACKEND=queue bash server/daemons/judged.sh &
```

Em produção prefira os **units systemd de usuário** (`server/etc/systemd/`,
`systemctl --user enable --now moj-fcgiwrap.socket moj-judged.service`) — instruções em
`server/etc/systemd/README.md`. Faça o **bootstrap do treino + admin (§5)** e rode
`bash server/bin/status.sh`.

> **Nota (dev):** `bash server/bin/start-all.sh` encadeia setup+fcgiwrap+nginx+judged, mas com
> `JUDGE_BACKEND=mock` e `INTAKE_MODE=legacy` (julga inline, toda submissão vira `Accepted,100p`)
> — bom p/ testar sem juiz, **não** é produção.

## 4. Segredos (resumo)

Tokens **compartilhados** (600, sob `run/secrets/`), nunca versionados, nunca na imagem:

- **`worker.token`** (`mojw_…`) — autentica os **juízes** (`Authorization: Bearer mojw_…`). Gere no
  host da API (§2) e **espelhe o MESMO valor** em cada juiz (`judge/etc/worker.token`). Sem ele os
  endpoints `/judge/*` respondem `503 worker_noconf`.
- **`bot.token`** (`mojb_…`, **só se usar o bot Telegram**):
  ```bash
  printf 'mojb_%s' "$(head -c24 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c32)" \
    > <raiz>/run/secrets/bot.token && chmod 600 <raiz>/run/secrets/bot.token
  ```
  (O bot ainda precisa do token da API do Telegram em `mojinho-bot/token` e de `mojinho-bot/bot.conf`.)
- **`animeitor.cred`** (`usuario:token`, **a chave do MOJ no Animeitor**) — quem cria a credencial é o
  dono do Animeitor (Emilio Wuerges; do lado dele é uma entrada `[[tokens]]` com `name = "moj"`). Com o
  arquivo presente, **todo contest** fala com o telão (`$ANIMEITOR_URL`, padrão
  `https://animeitor.naquadah.com.br`) sem configurar nada, e a chave **nunca aparece** na tela; o
  `.animeitor`/admin pode gravar uma chave própria, que vence. A chave do MOJ **só** vai ao servidor
  padrão. Instalar (no host, no `run/` que os containers montam — a API e o alimentador leem o mesmo
  arquivo; `ANIMEITOR_CRED_FILE` muda o caminho):
  ```bash
  install -Dm600 <(printf 'moj:%s\n' "<token>") <raiz>/run/secrets/animeitor.cred
  chown <dono do run> <raiz>/run/secrets/animeitor.cred
  ```
  O token vem por canal privado e **nunca** entra em repo, doc, commit ou mensagem de grupo. Trocar =
  sobrescrever o arquivo (vale na próxima requisição e na próxima volta do alimentador). Ver
  `docs/ANIMEITOR.md` › Chave do MOJ.
- **Chave do webcast** (`mojwc_…`) — NÃO se gera à mão: sai da página `/contest/animeitor/`
  (guardada em `contests/<c>/webcast.json`, modo 600), que é da conta `.animeitor` **e também do
  admin do contest** — a porta do admin é o cartão *🎥 Telão (Animeitor)* na Central › Gerar (ou o
  link no painel Pessoas › Times). É o que o sistema **Animeitor** usa para buscar o placar; a
  mesma tela gere as fotos e as músicas dos times. A **sede** também abre essa tela, recortada
  pelo `staff-filters.json` (Pessoas › Sedes & escolas) e sem as chaves: o `.cstaff` sobe/troca as
  fotos e músicas da sede dele, o `.staff` só olha e ouve.
  Ver `docs/WEBCAST.md`.

- **`password.pepper`** — o segredo das senhas do Treino Livre (ver "Senhas do Treino Livre", §13). Quem o cria é o
  `server/bin/treino-senhas.sh`. **Guarde uma cópia fora da máquina**: sem ele nenhuma senha do treino confere.

## 5. ★ Bootstrap do `treino` e da primeira conta `.admin`

**Por que é manual (ovo-e-galinha):** criar um contest pela API exige uma **sessão `.admin` no
treino** (`cc_can_create`), mas numa instalação vazia essa conta ainda não existe. Logo o próprio
`treino` e o **primeiro admin** nascem **à mão no filesystem** — só dois artefatos; todo o resto o
sistema cria sozinho, sob demanda.

### 5.1. Criar o contest `treino`

`treino` é a **hub singleton** (é onde vivem problemas/orgs/coleções/permissões; o id é reservado,
não dá p/ criá-lo pela API). O único artefato é o `conf` (5 linhas):

```bash
mkdir -p <raiz>/contests/treino
cat > <raiz>/contests/treino/conf <<'EOF'
CONTEST_ID=treino
CONTEST_NAME="Treino Livre"
CONTEST_TYPE=lista-publica
CONTEST_END="$(date --date="next year" +%s)"
EOF
```

- `CONTEST_TYPE=lista-publica` → placar em modo **treino** (mostra detalhe cheio dos veredictos).
- `CONTEST_END="$(date …)"` → fim no futuro (o heredoc é `'EOF'` **entre aspas** de propósito: a
  string é gravada **literal** e o `date` roda a cada leitura do `conf`, mantendo o contest sempre "ativo").

Não crie nada em `var/`: `orgs.json`, `collections.json`, `jsons/`, `placar*.txt` etc. são **todos
criados sob demanda** (ausentes ⇒ vazios). Com zero problemas, a lista do treino simplesmente vem vazia.

### 5.2. Criar a primeira conta `.admin`

No MOJ **não existe flag de admin**: o papel é o **sufixo do login**
(`is_admin(){ [[ "$SESSION_LOGIN" == *.admin ]]; }`). O helper `user_create` **não** valida o
sufixo e grava a **senha em texto puro** — é exatamente o gancho de bootstrap. Rode como o
**usuário do servidor**:

```bash
export CONTESTSDIR=<raiz>/contests
source <raiz>/cdmoj/server/api/v1/lib/users.sh
user_create treino ribas.admin "Bruno Ribas" "TROQUE-esta-senha"
```

> **No caminho podman, rode isso DENTRO do container** — o host pode nem ter `jq`, e o container já
> tem o ambiente certo (`CONTESTSDIR=/data/contests`). O dono dos arquivos sai correto: rootless
> mapeia container-root → o usuário do host.
>
> ```bash
> podman exec systemd-moj-api bash -c '
>   source /opt/moj/cdmoj/server/api/v1/lib/users.sh
>   user_create treino ribas.admin "Bruno Ribas" "TROQUE-esta-senha"'
> ```

- O login **tem** que terminar em `.admin` (ex.: `ribas.admin`). A senha **não** pode ser vazia
  nem conter `:` (dois-pontos quebram os TSVs derivados).
- Cria `contests/treino/users/ribas.admin/account.json` (`login`, `password`, `fullname`, …).
  Confira: `jq '{login,status}' <raiz>/contests/treino/users/ribas.admin/account.json`.
- Idempotente: se já existir, retorna 2 e **não** sobrescreve. Trocar a senha depois:
  `user_set_password treino ribas.admin "nova"` (mesma lib).

### 5.3. Logar

O login persiste a sessão em `run/sessions/` (precisa ser **700** e gravável). Três portas
equivalentes — todas batem em `POST /api/v1/auth/login?contest=treino` com `{username,password}`
(o contest é **query**; o campo é **`username`**):

```bash
# via API (teste local com header Host; troque pelo seu host/porta):
H="Host: moj.charge.naquadah.com.br"; B=http://127.0.0.1:8080
curl -s -H "$H" -X POST -H 'Content-Type: application/json' \
  --data '{"username":"ribas.admin","password":"TROQUE-esta-senha"}' \
  "$B/api/v1/auth/login?contest=treino" | jq -r .token         # -> um UUID (o token da sessão)
```

- **Web:** `https://<host>/treino/` (formulário de login).
- **CLI:** `MOJ_URL=https://<host> moj login` (contest default `treino`; a CLI vem servida em `/moj`).

> **Gotchas:** `LOGIN_ENABLED=n` **hoje barra na própria API** (403 `login_disabled`) — o que era só
> desenho de tela virou porta de verdade em `auth/login.sh`. O bootstrap continua funcionando porque
> **conta de PAPEL nunca é barrada** (`is_reserved_role_login`: `.admin`, `.judge`, `.cjudge`,
> `.staff`, `.cstaff`, `.mon`, `.animeitor`) — o organizador precisa entrar antes de todo mundo. O
> mesmo vale p/ `LOGIN_START_TIME` e p/ a exigência de inscrição. Se o `conf` tiver
> `LOGIN_UA_SUBSTRING`, contas de papel também são **isentas** do gate. `SECRET=1` exigiria sessão
> até p/ endpoints públicos — não use no treino.

### 5.4. Loop fechado — daí em diante é tudo pela sessão `.admin`

Com o `.admin` logado, a API destrava:

- **Criar provas/treinos:** wizard web `/treino/criar/` ou `moj-contest create …` (cada contest já
  nasce com a **sua própria** conta `.admin`).
- **Mais admins/juízes:** `moj-contest users add fulano.admin --pass …` ou
  `POST /api/v1/admin/adduser {contest:"treino",login:"fulano.admin",…}` — ou o **mesmo**
  `user_create` do §5.2. (Sufixos `.judge`/`.cjudge`/`.staff`/`.cstaff`/`.mon` seguem a mesma regra.)
- **Publicar notícias, gerir problemas/orgs/coleções,** etc. — tudo pela UI/CLI autenticada.

## 6. Juízes (máquinas de correção) — resumo

Cada juiz clona **só** `judge/` + `mojtools/` (não o `cdmoj`), instala e sobe o agente pull:

```bash
cd judge
make doctor                                   # confere deps + bwrap real + rootfs (não escreve nada)
make install CAP=pos MOJ_API=https://<host>/api/v1 \
     INSTALL_FLAGS="--token /caminho/worker.token"
```

O `--token` recebe o **mesmo** `worker.token` gerado no §2/§4. O rootfs da jaula é o **padrão**
(`--sysroot pull|tar|build|host`). Detalhes completos (capacidades, multi-slot, C3SL sem podman/root):
**`judge/README.md`** e `server/judge-gw/PULL.md`.

## 7. Operar / atualizar

- **Atualizar:** `make deploy` (build local) · `make deploy FROM=registry` · `make rollback PREV=<tag>`.
- **Estado:** `make status` (compara a revisão da imagem `:prod` com o `HEAD`) · `make logs` ·
  `bash server/bin/status.sh` (bare-metal).
- **Reiniciar só o julgamento:** `make restart-judged`. **Regra:** ao editar `server/daemons/judged.sh`
  reinicie o daemon **preservando** `INTAKE_MODE=queue JUDGE_BACKEND=queue`.
- **Backups:** `server/bin/contest-backup.sh` (e o timer `moj-contest-backup@.timer`).
- **Certificado:** renova **sozinho** (`certbot.timer`, 2×/dia) e o hook de deploy recarrega o nginx.
  Conferir: `certbot certificates` · `certbot renew --dry-run`. Para **acrescentar nomes** (ex.: o
  domínio novo, no cutover), rode o `cert-setup.sh` de novo com os `-d` novos (ele usa `--expand`) e
  depois o `install-nginx.sh` com o `--names` novo.

## 8. Checklist de verificação

```bash
H="Host: <seu-host>"; B=http://127.0.0.1        # (dev user-space: :8080)
curl -s -H "$H" $B/api/v1/            # {"success":true,"name":"MOJ API","version":"v1"}
```

- [ ] `/api/v1/` responde o envelope acima; a **home** (`/`) carrega no navegador.
- [ ] **Login `.admin`** funciona (o `curl` do §5.3 devolve um `token`) e a web `/treino/` loga.
- [ ] **HTTPS**: `openssl s_client -connect <host>:443 -servername <host> </dev/null | openssl x509
      -noout -ext subjectAltName` lista os nomes esperados (incl. o wildcard) e `certbot renew
      --dry-run` passa.
- [ ] **Sobrevive a reboot**: `loginctl show-user <svc> -p Linger` = `yes` e as units aparecem em
      `systemctl --user list-dependencies default.target | grep moj` (o `is-enabled` diz
      `generated` — é o esperado num quadlet, não é erro).
- [ ] **Socket 0770**: `ls -l <raiz>/run/fcgiwrap.sock` → `srwxrwx---` e o usuário do nginx está no
      grupo do dono (`id -nG www-data`). Se estiver `srwxr-xr-x`, o 502 volta.
- [ ] Fluxo ponta a ponta: **crie** o contest descartável `zzdemo` (login `demo`/`demo`) com a
      receita do [`DEPLOY.md`](DEPLOY.md) (§ *Sandbox* — 6 linhas: `conf` + `fx_user`) e siga:
      submeter → `judged` → `history` = `Accepted,100p`. (`make smoke` NÃO faz esse fluxo: ele só
      confere que a API responde e o `/index/status` está são.)
- [ ] **Conversores presos** funcionam (§14): dentro do container da API,
      `MOJ_CONFINE=must python3 -I $MOJTOOLS_DIR/confine.py -- true && echo ok` escreve `ok`.
- [ ] Um **juiz** aparece online (`/api/v1/judge/list` ou o painel `/treino/admin/`).

## 9. Retenção e espaço em disco

O que cresce em produção (medição de 16/09/2026: 185 GB usados de 290):

| O que | Onde | Quem controla |
|---|---|---|
| Resultados processados | `run/spool/submissions-done/` | o `judged` guarda o result **sem** o report (`report_html_b64` sai na hora de mover) e apaga o que tem mais de **7 dias** (`SPOOL_DONE_KEEP_DAYS`, default 7; `0` desliga). |
| Reports de julgamento | `contests/<c>/users/<login>/mojlog/<id>.html.gz` | gravados **comprimidos** (gzip) desde 16/09/2026; o servidor entrega com `Content-Encoding: gzip`. Cada bloco do report tem teto de **64 KB** (`REPORT_MAX_BYTES`, no juiz). |
| Índice de problemas | `contests/treino/var/jsons{,-private}/<id>.json` | a cópia pública é **hardlink** da privada; exemplo do enunciado acima de 256 KB entra truncado no HTML (`STMT_SAMPLE_MAX_BYTES`) e acima de 4 MB não vai como dado (`STMT_SAMPLE_JSON_MAX_BYTES`). |
| PDFs da impressão, lixeira | `print-requests/*.combined.pdf`, `contests/.trash/` | caches regeneráveis: `cache-purge.sh`. |

Ferramentas (todas **dry-run por padrão**; `--apply` executa):

- `server/bin/mojlog-compress.sh --all --apply` — comprime reports antigos que ainda estão em `.html`
  (lossless; pode rodar a qualquer hora, com `nice`). Em produção rode dentro do container da API.
- `server/bin/cache-purge.sh --apply` — apaga PDFs da impressão de contests encerrados há mais de 7 dias
  (`--pdf-days`), entradas da lixeira com mais de 60 dias (`--trash-days`) e tmp órfãos. O PDF volta
  sozinho na próxima impressão.
- `server/bin/problem-state-sweep.sh [--apply]` — recolhe o estado de runtime ÓRFÃO de problema apagado
  (`run/tl/<id>.*`, `run/calib/<id>/`, as chaves nos sumários de TL/validação/calibração, o carimbo fresco e as
  calibrações na fila) e reescreve o `.id` de dentro dos jsons que um move antigo deixou com o id velho. Órfão =
  o pacote não existe mais. Desde 26/10/2026 o delete e o move não deixam mais nada; rode uma vez depois do
  deploy (dry-run primeiro).
- `server/bin/tl-class-backfill.sh [--apply]` — carimba a classe de hardware dos juízes (`hosts[h].class`, do
  `hwclass` do registro) nos stores de TL de antes dela. É o que faz juízes idênticos julgarem com o mesmo TL (o
  claim manda o máx da classe no job). O re-report do boot de cada agente já carimba o cache dele; isto carimba
  sem reiniciar juiz (dry-run primeiro).
- `server/bin/mojlog-prune.sh --ended-days N [--contest <c>] --apply` — **apaga** os reports de contests
  encerrados há mais de N dias. Veredicto, `results/<id>.json` e o código-fonte ficam; a web passa a
  dizer "report removido pela política de retenção". Nunca toca no treino (ele não tem `CONTEST_END`
  numérico) nem na lixeira.

**Política automática (decisão de 16/09/2026):** o timer `moj-housekeeping.timer` roda todo dia às
03:30 `mojlog-prune.sh --ended-days 180 --apply` (reports de contests encerrados há mais de **6
meses**) e `cache-purge.sh --apply`. Instale no host, como root: `bash server/bin/install-housekeeping.sh`
(idempotente; `journalctl -u moj-housekeeping` mostra cada rodada; cada contest atingido ganha uma
linha em `var/admin-audit.log`). Para preservar os reports de um contest específico além do prazo,
mantenha uma cópia (`contest-backup`) antes da data.

## Ponteiros

Arquitetura: [`OVERVIEW.md`](OVERVIEW.md) · Fluxo de submissão: [`FLOW.md`](FLOW.md) · Rotas:
[`API.md`](API.md) · Deploy técnico + nginx/subdomínios: [`DEPLOY.md`](DEPLOY.md) · Units bare-metal:
`server/etc/systemd/README.md` · Juízes: `judge/README.md` · Pull/segredos: `server/judge-gw/PULL.md`.

## 10. Posse que ficou num login antigo (troca de username)

Desde 2026-09-18 a troca de username leva a **posse** junto: dono de problema, de contest, de coleção e as
permissões de criar contest. Quem trocou de username **antes** disso ficou com a posse no login antigo: os
problemas não aparecem em "Meus" e o dono dos contests é um login que não existe mais.

Para consertar uma conta:

1. Rode em **dry-run** e leia o que aponta para o login antigo:
   `podman exec systemd-moj-api bash /opt/moj/cdmoj/server/bin/owner-rename.sh <login-antigo> <login-novo>`
2. Rode de novo com `--apply`.
3. Confira a última linha: tudo em zero.

### Promover uma conta a um papel (`.admin`, `.judge`…)

O papel vem do **sufixo** do login, e o usuário não pode se dar um sufixo pelo perfil (é escalação). Quem promove é
o admin da plataforma, com `server/bin/user-promote.sh` — a MESMA cascata da troca de username (conta, Telegram,
orgs, inscrições, contests compartilhados, virtuais, posse e as sessões abertas, que seguem logadas já com o papel).
A senha não muda e a troca não gasta o limite anual do usuário.

1. Escreva a mensagem (HTML do Telegram: `<b>`, `<i>`, `<code>`, `<a href>`; escape `<`, `>` e `&`) num arquivo.
2. Rode em **dry-run** (mostra a conta, o Telegram vinculado e a posse):
   `podman exec systemd-moj-api bash /opt/moj/cdmoj/server/bin/user-promote.sh <login> <login>.admin`
3. Repita com `--apply --message-file <arquivo>`: promove e põe a mensagem na fila do mojinho p/ o Telegram
   vinculado (sem vínculo, avisa e não manda). Fica no audit do treino (`user-promote`, `user-promote-dm`).


A ferramenta **recusa** quando o login novo não existe, e quando o login antigo **ainda existe**. No segundo
caso não houve troca de username: são duas contas, e a posse entre contas diferentes não se transfere por
aqui. Rodar duas vezes é inofensivo. Cada problema ganha um commit `dono: <antigo> -> <novo>`.


## 11. Painel do treino: admin × super-admin

O painel `/treino/admin/` tem dois papéis. A regra vale na API, não só na tela.

- **Admin do treino:** toda conta `.admin` com sessão do treino. Vê tudo (estatísticas, fila, máquinas, logs), cuida
  das contas geridas, das notícias, das conquistas e de quem pode criar contest, e desloga alunos: 1 por vez, ou até
  20 de uma vez com prévia e confirmação.
- **Super-admin:** a conta `.admin` listada em `SUPERADMINS` no `contests/treino/conf` (logins separados por espaço).
  Não há tela para essa lista, de propósito. Só o super-admin:
  - grava a config dos juízes, limpa cache, mata ou reinicia slot, cancela calibração e roda o `updateproblemset`
    (as `/ops` de escrita);
  - age na Fila (reenfileirar, resolver como Judge Error), que vale para qualquer contest;
  - trava contas, desloga por IP e desloga mais de 20 contas de uma vez;
  - muda a prioridade de contest e remove contest de outro dono;
  - gere org e coleção de OUTRO autor (membros, trava de público, apagar, renomear). O admin comum gere só as dele;
  - cria, remove ou troca a senha de uma conta de papel do treino, por qualquer rota (`/admin/passwd`,
    `/admin/adduser` e `/contest/admin/user-add`, `users-bulk` e `user-remove` com `contest=treino`). A regra fica
    no caminho de escrita (`treino_role_write_ok`). O admin comum segue trocando a senha de conta comum e a própria.

O `.admin` LOCAL de um contest (o que o assistente cria para quem monta o contest) não entra em nenhuma rota do
painel nem das `/ops`, nem de leitura: até 16/10/2026 ele conseguia configurar e desligar juízes. Ele também não
alcança o acervo de problemas: as rotas `/problems/*` e `/orgs/*` só respondem a uma sessão do treino (403
`author_treino_only`, desde 28/10/2026).

**Ação de vários alvos (deslogar, travar, por IP).** A tela pede ao servidor uma prévia: quantas contas, quantas
sessões, os primeiros nomes e os pulados com o motivo. Para executar, digite o número de contas. A própria conta, as
contas de papel (`.admin`, `.judge`…) e o super-admin nunca entram. Depois de executar:
- o detalhe (afetados e pulados) fica em `contests/treino/var/admin-actions/<epoch>-<ação>-<pid>.json`;
- o audit do treino leva uma linha curta, com o caminho do detalhe;
- os super-admins recebem uma DM do mojinho (sem Telegram vinculado, o grupo dos admins).

Para dar o papel de super-admin a mais alguém, acrescente o login em `SUPERADMINS` no conf do treino.

## 12. Trilhas: quem fez e quem leu o quê

Tudo fica em `contests/treino/var/` (o contest de prova tem o próprio `var/admin-audit.log`). Nada disto é apagado
pelo `moj-housekeeping`: as trilhas ficam enquanto o diretório existir, e o backup do `contests/` as leva.

| Arquivo | O que registra |
|---|---|
| `admin-audit.log` | ações de admin e de autoria (TSV `epoch login ação detalhes`). As mudanças de org dizem o delta: quem entrou e quem saiu (`org-members`, `repo-collaborators`); `org-create` numa org que já existia leva `existing=1`. Troca de senha e conta criada por admin entram (`passwd`, `adduser`), e também as da própria conta: troca de handle (`username-change`), de senha (`password-change`, com o IP), recuperação pelo Telegram (`password-recover`) e cadastro (`signup`). O re-sync do acervo (`synctreino`) também. |
| `activity-AAAA-MM.log` | LEITURAS, um arquivo por mês (TSV `epoch login evento detalhes ip`): problema aberto, log visto, código baixado e, da autoria, o pacote aberto no editor (`pkg-source`), um teste do pacote (`pkg-test`), o diff de um commit (`pkg-diff`), o report de calibração (`calib-report-view`) e o de test-run (`testrun-report-view`). |
| `access.log` | logins (`epoch login ip ua`). |
| `login-refused.log` (treino e cada contest) | as tentativas de login RECUSADAS (`epoch login ip ua código http`): senha errada, conta expirada, gate de navegador, login fechado ou ainda não aberto, inscrição, endereço errado. O login só entra se a conta existe (senão `?`: o que se digita no campo de login às vezes é a senha); ao passar de 5 MiB (`LOGIN_REFUSED_MAX`) o arquivo gira para `login-refused.log.1` (uma geração guardada) e a gravação segue no novo. No contest aparecem em Pessoas › Sessões › Log de acessos; no treino, na aba 📜 Atividade (`login-refused`). |
| `contests/<c>/var/admin-audit.log` | o audit de cada contest: além das ações do painel, o veredicto pedido à mão (`set-verdict`), a extensão do fim (`contest-extend`), o rejulgamento (`rejudge`, também pelo `/admin/rejudge`) e quem abriu o lado a lado do jplag (`jplag-view`). As configurações dizem o valor anterior (`settings CHAVE=antes→depois`). As ações AUTOMÁTICAS também entram, com o autor `auto-…`: o aquecimento antes do início (`auto-inicio`), o alimentador do telão que se desliga 24 h depois do fim (`auto-fim`) e a 1ª geração do par de chaves da submissão offline (`offline-key`, com o login que a disparou). |

Duas marcas ajudam a separar a conta certa:

- linha feita numa sessão de outro contest, que não o do arquivo, termina em `sess=<contest>`. O login sozinho não
  basta: o `<criador>.admin` de cada contest é uma conta LOCAL dele;
- a recusa de uma sessão de outro contest nas rotas de autoria vira `author-treino-block` (uma linha a cada 5 min
  por login e rota).

A aba 📜 Atividade do painel junta as três fontes e baixa o período em CSV. O admin comum não vê nela, nem no
`admin-audit.log` que o painel mostra, estas linhas:
- as que citam um problema privado que ele não pode abrir (a leitura, o upload, a submissão de um membro da org…);
- as de org de que ele não é membro;
- a remoção de um problema ou de uma org.

A criação de contest (`contest-create`, também ao duplicar e importar) diz o que nasceu: `contas=N problemas=M
rodadas=R modulos=…`.

O super-admin vê tudo. Se o índice de problemas não estiver legível, as linhas que citam problema ou org somem para o
admin comum, e o resto do feed continua.

**Erros do jq (`run/jq-errors/AAAA-MM-DD.log`, 20/11/2026).** Fora das trilhas: é o log do embrulho do jq do servidor
(`server/api/v1/lib/jq-safe.sh`). Uma linha por jq que falhou, mesmo silenciado, e por argumento grande que ele
converteu em arquivo (TSV `epoch rc classe rota quem-chamou argumentos programa`; os argumentos aparecem só como nome e
tamanho, nunca o valor). Linha nova aqui é arquivo de estado corrompido ou bug de código. O processo de julgamento apaga
os arquivos com mais de 30 dias. O levantamento diário de operação o resume na seção JQ.

## 13. Senhas do Treino Livre

A senha de uma conta do treino é **pessoal** e vale em todo o MOJ. Com o hash ligado, o `account.json` guarda só um
hash (scrypt, com sal) calculado junto com um **segredo do servidor** que mora fora da pasta das contas
(`run/secrets/password.pepper`): a cópia das contas, sozinha, não serve para testar senha nenhuma. As senhas dos
**contests** continuam legíveis, porque as etiquetas são impressas a partir delas.

O que muda para quem administra: **ninguém consulta mais a senha de uma conta do treino**, nem no servidor. A tela mostra
a senha gerada uma única vez; quem a perde recebe outra (`/trocarsenha` no mojinho; 🔑 na aba das contas geridas;
`POST /admin/passwd`, só do super-admin para conta de papel).

**Ligar (uma vez por servidor).** Dentro do container da API, com o usuário dela:

```bash
bash server/bin/treino-senhas.sh                     # situação: quantas em texto, em hash, fracas (só leitura)
bash server/bin/treino-senhas.sh converter           # a prévia (só leitura)
bash server/bin/treino-senhas.sh converter --apply   # cria o segredo, liga PASSWORD_HASH=y no conf do treino, converte
```

- A senha de cada pessoa **continua a mesma**; ninguém é deslogado.
- O `--apply` marca as contas `.admin` de senha fraca para **troca obrigatória** e grava em
  `run/secrets/senhas-fracas.tsv` os logins das outras (só login e motivo), para o aviso. Depois da conversão não dá mais
  para saber quem tem senha fraca: a lista só existe se for feita agora.
- As contas marcadas perdem as sessões abertas em **contests** que usam as contas do treino; a do treino fica, e só alcança a troca.
- Varre de novo até não sobrar senha em texto e confere **todas** as convertidas. No fim, `ainda em texto` e `sem conferir` têm de
  ser **0**; se não forem, rode de novo.
- Pode ser repetido: conta já convertida fica como está.
- ⚠ Copie `run/secrets/password.pepper` para um lugar seguro **no mesmo dia**.
- ⚠ Depois de ligar, não volte para uma imagem **anterior** a esta: ela não sabe ler o hash e ninguém do treino entraria.
- Backups feitos antes da conversão ainda têm as senhas em texto.

**Regra da senha escolhida** (só treino): 8 caracteres ou mais, 12 para conta de papel; não vale o próprio login, só
algarismos, um pedaço repetido nem palavra óbvia. No treino e nos contests, a senha não pode começar com `!` nem com `$scrypt$` (o
servidor usa esses começos). Senha gerada, sorteada de uma lista de 2048 palavras
(`mojinho-bot/palavras-para-senha`): quatro palavras no cadastro, no `/trocarsenha` e na conta criada por admin
(`abacate-cogumelo-moldura-trombeta`, 44 bits); duas palavras + 4 dígitos na conta gerida, que a criança digita de um papel; uma
palavra + 4 dígitos nos contests.

**Troca obrigatória** (`users/<login>/.must-change-password`): a conta `.admin` marcada entra no treino, mas a API só responde
ao perfil até a senha ser trocada (403 `password_change_required`); a senha também não abre os contests que usam as contas do
treino. Marcar à mão = criar o arquivo; desmarcar = apagar.

**Limite de tentativas** (treino e contests): 10 senhas erradas em 10 minutos, para o mesmo login, do mesmo navegador e IP
(40 somando os navegadores daquele IP) ⇒ 429 `too_many_attempts` até a janela andar. Conta por credencial, então o contest que
usa as contas do treino soma na mesma conta. No IPv6 vale a rede (/64). Outro login do mesmo laboratório não é afetado.

⚠ Quem está na **mesma rede** consegue, errando de propósito, deixar o login de outra pessoa esperando até 10 minutos. Quem já entrou não
cai, e uma senha nova dada pelo admin libera na hora.

| Para | Como |
|---|---|
| liberar uma pessoa já | dar senha nova (zera a conta dela) ou apagar `run/login-guard/<contest>/<login>/` |
| desligar tudo, sem reiniciar | `touch run/login-guard/off` (apague o arquivo para religar) |
| mudar os números | `LOGIN_FAIL_MAX`, `LOGIN_FAIL_IP_MAX`, `LOGIN_FAIL_WINDOW` (ambiente) |
| ver quem foi barrado | Pessoas › Sessões › Log de acessos (código `too_many_attempts`) |

**Erro 503 `auth_unavailable` no login do treino** = o servidor não conseguiu fazer a conta: o segredo está ausente ou sem permissão, ou
falta memória. A tentativa não conta. Sem o segredo, nenhuma senha nova é gravada: a API recusa em vez de gravar em texto.

## 14. Conversores presos

Fotos, brasões, PDFs, impressões, enunciados e pacotes são arquivos que **outra pessoa escreveu**, e o servidor os abre com programas
grandes (ImageMagick, LibreOffice, ghostscript, pandoc, tar…). Cada um deles roda preso à pasta de trabalho daquela conversão: não lê os
contests, os problemas, as contas nem `run/secrets`, não usa a rede (a exceção é a figura que o enunciado aponta por link: só portas 80 e
443, e a resolução de nomes) e não recebe a credencial de quem fez o pedido. Um defeito num desses programas deixa de dar acesso ao resto do servidor.

Quem impõe é o kernel (Landlock e seccomp), e vale também dentro do container, sem privilégio nenhum. Não há o que configurar.

| Sinal | O que é |
|---|---|
| foto, impressão, caderno e enunciado param **todos** de converter; no log, `confine: nao deu para confinar` | o kernel do host está sem Landlock, ou é anterior ao 6.2 (6.7 para a figura por link). Confira `uname -r` e `grep landlock /sys/kernel/security/lsm`; se faltar, acrescente `landlock` ao `lsm=` do boot |
| `confine: <programa>: Permission denied` | o programa está instalado fora de `/usr`, ou precisa ler uma pasta que não é dele: acrescente-a em `MOJ_CONFINE_RO` (separado por `:`) |
| emergência no meio de uma prova | `MOJ_CONFINE=off` no ambiente do container e reinício. Converte sem a proteção: volte assim que resolver |

Como funciona e o que alcança: `mojtools/README.md`, "`confine.py` e `confine.sh`".
