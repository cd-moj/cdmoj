# MOJ — Deploy & teste (nginx + fcgiwrap + daemons)

São **duas formas**, e elas diferem **só no nginx** (o resto — imagem, quadlets, socket, dados — é igual):

| | **Produção** (máquina dedicada) | **Dev** (máquina de quem programa) |
|---|---|---|
| nginx | do **sistema** (root), **80/443**, TLS — `server/bin/install-nginx.sh` | **user-space**, como o próprio usuário, **8080/8443** — um diretório `nginx-proxy/`, por padrão ao lado da raiz do workspace |

O rodapé de todas as páginas mostra a versão em produção, o link do repositório e das issues e
um contato opcional. `make deploy` grava `web/version.json` (gitignored) com `git describe`; defina
`MOJ_CONTACT=<e-mail ou URL>` no ambiente do deploy para o link "contato" aparecer. Sem o
arquivo, o rodapé mostra `dev`.

Atenção: o `moj-app.conf.in` serve o estático com `Cache-Control: no-cache, must-revalidate` (issue #22: módulo ESM velho em cache depois de um deploy). Quando o `.conf.in` muda, reinstale ou recarregue o nginx no deploy seguinte.
| API + judged | containers rootless (quadlets) da imagem podman | idem, ou os scripts à mão |
| dono dos dados | um usuário de serviço (ex.: `moj`) | o seu usuário (`ribas`) |

**Instalação do zero, passo a passo (inclui o bootstrap do `treino` + 1º `.admin`): [`ADMIN.md`](ADMIN.md).**

## Componentes

| Componente | O que é | Como sobe |
|---|---|---|
| **nginx** | serve `web/` estático + proxy `/api/v1` → fcgiwrap | dev: `nginx-proxy/proxy.sh reload`; produção: `systemctl reload nginx` |
| **fcgiwrap** | roda o `router.sh` (API bash) num socket unix | `server/bin/start-fcgiwrap.sh` |
| **judged** (daemon) | consome o spool e **enfileira** p/ o pull (dev: julga inline mock/local), grava veredicto + placar | `server/daemons/judged.sh` |
| **juiz (agente pull)** | máquinas de julgamento: registram capacidade + puxam jobs | repo **judge** separado — ver `judge/README.md` (bring-up por máquina) e `server/judge-gw/PULL.md` |
| **mojinho-bot** | bot Telegram (cliente da API) | **produção: `mojinho-bot/run-caged.sh`** — jaula bwrap sem acesso a workspace/contests/run/moj-problems (segredos no dir vivo `~/mojinho-live`); unit user `server/etc/systemd/moj-bot.service` — instale com **`systemctl --user enable --now moj-bot`** (`start` sozinho NÃO volta no reboot; foi o incidente de 2026-08-04). Saúde: linha "🤖 bot" em `/status/` (`run/alerts/bot.alive`). Debug: `mojinho-bot/mojinho-api.sh` direto. Ver `mojinho-bot/README.md` |

> **Storage de problemas (MOJ-nativo):** cada problema é um repo git LOCAL em
> `MOJ_PROBLEMS_DIR/<org>/<prob>` — o servidor commita direto e indexa inline; acesso por ORG
> (`contests/treino/var/orgs.json`). Não há serviço externo/LFS/webhook. Cut-over histórico:
> `server/bin/migrate-to-orgs.sh`.

## Deploy com imagem podman (produção)

A plataforma empacota numa imagem OCI (`deploy/Containerfile`, base `debian:trixie-slim`) com
**todas** as dependências dentro. O **nginx do host segue FORA da imagem** (serve `web/`/`docs/`
e faz `fastcgi_pass` ao socket); a imagem é a **API** (fcgiwrap + `router.sh`) + o **daemon**.
Dois containers da mesma imagem (papéis `api` e `judged`) sobem por **quadlets** rootless.

**Base e pacotes atualizados a cada build:** o `make image` passa `--pull=always` (o `--pull=newer` não puxou a base nova no
podman do servidor). Base nova faz as camadas de `apt-get`
refazerem com os pacotes atuais. Sem isso, o cache de camadas reaproveitava o `apt-get install` de meses atrás (20/11/2026:
base de 23/06 e 52 atualizações de segurança pendentes na imagem). Para conferir uma imagem: `podman run --rm --user root
--entrypoint bash localhost/moj-server:prod -c 'apt-get update -qq; apt list --upgradable'`. O nginx e o kernel são do HOST
(`apt` do servidor; o `unattended-upgrades` aplica as de segurança uma vez por dia).

O papel `api` também sobe dois caminhos rápidos opcionais (ver o CLAUDE.md, seção Backend):
o **PORTEIRO** (`moj-porteiro.py`, Python puro — leitor dos caches das rotas quentes de
leitura, socket `$RUNDIR/moj-porteiro.sock`, `PORTEIRO_WORKERS` 16, `PORTEIRO_DISABLE=1`
desliga) e o **pool do MOLDE** (workers bash persistentes atrás do `moj-molde-shim`,
compilado num build stage; socket `$RUNDIR/moj-molde.sock`, `MOLDE_WORKERS` 8,
`MOLDE_DISABLE=1`). O nginx só os usa nas rotas ligadas por `server/bin/molde-route.sh add
<rota> [porteiro|molde]` (snippet em `/etc/nginx/moj-molde-routes/`, com
`error_page 502 = @moj_fcgiwrap` — fallback automático p/ o fcgiwrap). Rollback por rota:
`molde-route.sh rm <rota>`; total: `rm /etc/nginx/moj-molde-routes/*.conf && systemctl
reload nginx`.

```bash
cd <raiz-do-workspace>/cdmoj
make image            # localhost/moj-server:<data> + tag :prod  (WITH_OFFICE/WITH_JPLAG=1)
make install-units    # quadlets -> ~/.config/containers/systemd/ (substitui @WORKROOT@); daemon-reload
sudo loginctl enable-linger "$USER"          # SEM isto os serviços --user não sobem nem sobrevivem
systemctl --user start moj-api moj-judged    # (NÃO é `enable`: unit de quadlet é gerada)
sudo bash server/bin/install-nginx.sh --workroot <raiz> --names "<host>"   # nginx do host (abaixo)
make smoke
```

- **Volumes (`:z`, SHARED):** `run/`, `contests/`, `moj-problems/`, `server/var/news` → `/data/…`.
  Estado e segredos NUNCA entram na imagem (ver `deploy/.containerignore`). Rootless: container-root
  ↔ o usuário do host (não defina `USER` nem `--userns=keep-id`).
- **nginx do HOST — ajuste obrigatório p/ evento grande** (>1000 times): o default do Debian é
  `worker_connections 768` **e** `LimitNOFILESoft=1024` no worker; como cada requisição proxiada
  gasta 2 descritores, dá ~512 requisições simultâneas por worker. Numa rajada de F5 coletivo isso
  vira **500** com `768 worker_connections are not enough` no `error.log`. Em `/etc/nginx/nginx.conf`
  (não dá p/ pôr em `conf.d`: `worker_connections` fica no bloco `events`, fora do `http`):
  `worker_rlimit_nofile 65535;` no topo e `worker_connections 8192;` no `events`, depois
  `nginx -t && systemctl reload nginx`. Medições em `server/test/load/README.md`.
- **Mudou o `.container`?** `make install-units` de novo (ele faz o `daemon-reload`) e reinicie a
  unit — `podman auto-update` só troca a IMAGEM, não relê o quadlet. Vale em especial p/ o
  `Sysctl=net.core.somaxconn` do `moj-api`: sem reinstalar+reiniciar, o backlog do socket continua
  clampado no valor antigo **sem erro nenhum** (o entrypoint avisa no log; ver `server/test/load/README.md`).
- **Raiz do workspace:** os quadlets são **templates** (`@WORKROOT@`) e o `make install-units`
  substitui pelo caminho absoluto de `$(WORKROOT)` (default `..`). Copiar o arquivo cru p/
  `~/.config/containers/systemd/` deixa o placeholder literal e o container não sobe.
- **`loginctl enable-linger`:** sem ele não há sessão/bus do usuário — `systemctl --user` falha e
  nada sobe no boot. É o passo que mais trava instalação nova.
- **`systemctl --user enable moj-api` NÃO funciona** (`Unit … is transient or generated`): quem cria
  a unit é o **gerador do quadlet**, e o `[Install] WantedBy=default.target` do `.container` já a
  coloca no `default.target` — com o linger ligado, ela sobe no boot. Use só `start`/`restart`/`status`.
- **O `SCRIPT_FILENAME` do nginx é o caminho DENTRO da imagem**
  (`/opt/moj/cdmoj/server/api/v1/router.sh`): quem executa o script é o fcgiwrap, que roda no
  container. Apontar p/ o caminho do host = "script não encontrado" (o `install-nginx.sh` já usa o
  certo; bare-metal usa `--bare-metal`).
- **Socket:** `run/fcgiwrap.sock` nasce **0770 do dono** (umask 007 no `moj-entrypoint`) — quem for
  falar com ele (o nginx) precisa estar no **grupo do dono**.
- **Atualizar:** `make deploy` (build local) ou `make deploy FROM=registry` (pull de
  `ghcr.io/cd-moj/moj-server`); ambos re-tagueiam `:prod` e reiniciam. Rollback: `make rollback PREV=<tag>`.
- **Reiniciar SEM PERDER FILA:** a fila inteira é arquivo no volume `run/` compartilhado —
  `systemctl --user restart moj-api moj-judged` em qualquer ordem não perde nada; juízes
  reiniciam por `moj judges restart <host>` (sem SSH) ou `make restart` no juiz, e o trabalho
  em voo re-enfileira na hora (register `boot:true`). Receita completa e TTLs:
  `server/judge-gw/PULL.md` §"Reiniciar SEM PERDER FILA".
- **SELinux:** se o host prod estiver *enforcing*, os `:z` bastam; opcionalmente fixe o rótulo com
  `semanage fcontext -a -t container_file_t '<raiz>/(run|contests|moj-problems)(/.*)?' && restorecon -R`.
  (Ubuntu usa AppArmor: os `:z` viram no-op, sem problema.)

## nginx do sistema (produção: root, 80/443)

Na máquina dedicada o nginx é o **do sistema**: serve `web/` estático e passa `/api/v1` ao socket do
fcgiwrap. Um script versionado monta tudo (idempotente):

```bash
# 1ª passada: HTTP-only — sobe e valida a API antes de existir certificado
sudo bash server/bin/install-nginx.sh --workroot /home/moj/moj --names "moj.naquadah.com.br"
# depois de emitir o cert (abaixo): mesma linha + --cert  => 80→443 + TLS
sudo bash server/bin/install-nginx.sh --workroot /home/moj/moj --names "moj.naquadah.com.br" \
     --cert moj.naquadah.com.br
```

Ele gera `/etc/nginx/snippets/moj-app.conf` + `/etc/nginx/conf.d/moj.conf` a partir dos templates
`server/etc/nginx/moj-app.conf.in` e `moj-prod{,-http}.conf.in`, e resolve as **duas armadilhas** que
o dev não tem (lá o nginx roda como o **mesmo** usuário do MOJ):

1. **Permissão.** Os workers (`www-data`) precisam (a) **atravessar** a raiz do workspace e ler
   `cdmoj/web/`, e (b) **conectar** no socket unix. O socket nasce **0770 do dono**, então o script
   põe o `www-data` no **grupo do dono** (`usermod -aG moj www-data`; o nginx chama `initgroups()`,
   e por isso é preciso **restart**, não só reload). Sem isso: 403 no estático e **EACCES no socket
   → 502 em toda a API**.
2. **`default_server` da distro.** O `sites-enabled/default` captura o `:80`; o script o desabilita.

**Subdomínio de contest sem duplicar server block:** um `map $host $moj_contest_host` extrai o `<id>`
de `<id>.<host>` e o injeta em `CONTEST_HOST`; no site principal ele vem **vazio**, e o `router.sh`
trata vazio como ausente — então **um** server block serve os dois. O isolamento continua sendo da
API (o nginx só transporta o id).

**Mídia de time no nginx (05/11/2026).** O brasão (`/api/v1/contest/team-logo`), a foto (`/api/v1/contest/team-photo`,
com a miniatura), a música (`/api/v1/contest/team-music`) e o padrão (`/api/v1/contest/placeholder`, e o de quem não
mandou foto ou música) saem do DISCO pelo próprio nginx (`contests/<c>/users/<l>/{logo.png,photo.webp,photo.png,
photo.thumb.webp,music.mp3}`, `contests/<c>/placeholder.*` e o de fábrica em `cdmoj/server/etc/team-placeholder.*`), com
ETag; o asset do time é imutável quando a URL leva `v`. O nginx serve só o caso feliz, conferido por um `map` no
`conf.d/moj.conf`: os argumentos passam na lista de caracteres e o host é o site principal ou o subdomínio do mesmo
contest; o padrão exige também o `conf` do contest. Todo o resto cai no bash, numa zona de limite própria (`moj_media`,
16 em voo), fora do balde do contest: a miniatura que falta, contest inexistente, argumento estranho. Por isso o `www-data` precisa ler
`contests/` (o grupo do dono já dá isso: diretórios 770, arquivos 660). Mudou o `moj-app.conf.in` ou o
`moj-prod*.conf.in`? Reinstale o nginx (a mesma linha do `install-nginx.sh`; rode antes com `--dry-run`).
Conferir: `curl -sI 'https://moj.<host>/api/v1/contest/team-logo?contest=<c>&user=<l>&v=1'` → `200`, `image/png`,
`immutable`, com `urt=-` no access log (sem upstream = sem bash); a foto idem com `team-photo` (`image/webp`) e a música
com `team-music` (`audio/mpeg`, 206 com `Range`). Rode
`server/test/smoke-team-media-nginx.sh` e `smoke-robots.sh` NO SERVIDOR antes do `install-nginx.sh`: lá os
`include /etc/nginx/moj-*` casam arquivos reais.

**Balde da autoria (10/11/2026).** O `/api/v1/problems/` (editor, Painel de problemas, CLI `moj`) fica fora do
anteparo do treino (`moj_site`), para o autor que termina um problema da prova não levar 429, mas tem zonas próprias
(bloco "AUTORIA" do `conf.d/moj.conf`): **6 pedidos em voo por sessão** (o token; sem token, o IP), **8 por IP** e
**12 no total**, com `client_body_timeout 15s`. A chave por sessão é o cabeçalho que o cliente manda; o teto por IP é
o que reparte o total entre as origens. Numa sala com NAT (todos os autores pelo mesmo IP) o teto é 8 pedidos em voo
para a sala inteira.
Um script em laço sobre `/problems/{tl,calib,status,validation}` ocupava workers do pool de 64 sem teto nenhum (LATAM,
07/11). O excedente leva 429; a CLI o repete sozinha (1, 2, 4, 8 s). Mudou o template ⇒ reinstale o nginx e rode
`server/test/smoke-problems-limit.sh` (sobe um nginx de teste com upstream lento e conta os 429).

**DNS curinga + certificado `*.<host>` são REQUISITO** (16/10/2026): o time só entra pelo subdomínio do contest
(`lib/team-host.sh`, `TEAM_HOST_LOCK=1` no `etc/common.conf`). Instalação sem subdomínio (localhost, um fork) liga
com `TEAM_HOST_LOCK=0` no ambiente do container. Botão de emergência sem restart: `echo 0 > run/team-host-lock`
(ou `observe`, que só registra); `rm` volta ao normal.

**Fechar o IP cru (Host desconhecido).** Sem isto, o IP do servidor (`https://<IP>/`) serve o site inteiro, o que
fura o filtro POR NOME das máquinas de prova. Em duas etapas:

1. **Medir.** O `log_format moj` termina em `host=$host sni=$ssl_server_name a=<0|1>` (`a` = se havia token; nunca
   o token). Reinstale o nginx (a mesma linha de sempre) e leia uns dias de log:
   ```bash
   zcat -f /var/log/nginx/moj.access.log* | grep -o ' host=[^ ]*' | sort | uniq -c | sort -rn
   ```
   Procure o IP, nomes alternativos (`moj.mdp…`), monitores e serviços externos (Animeitor, NutellaBoot). Nome que
   precisa continuar valendo entra no `--names`.
2. **Fechar.** A mesma linha + `--close-unknown`: grava `/etc/nginx/conf.d/zz-moj-unknown-host.conf` (o
   `default_server`, com o mesmo certificado) e o Host desconhecido passa a receber **421** com o endereço certo (JSON
   `host_unknown` na `/api/`). O prefixo `zz-` é obrigatório (o `log_format moj` vem do `moj.conf`). O instalador
   recusa se já houver outro `default_server`, e sem a flag NUNCA apaga o arquivo. O log segue em
   `/var/log/nginx/moj.unknown.log`. Conferir: `curl -sk https://<IP>/` → 421; `curl -s https://moj.<host>/` → 200;
   um subdomínio → 200; juízes online (`moj judges ls`) e o bot. Rollback: `rm` do arquivo + `systemctl reload nginx`.

⚠ Não é fronteira dura: `curl -k -H 'Host: moj.<host>' https://<IP>/` passa (o nginx escolhe o server pelo Host). Quem
prende a máquina de prova ao contest é a trava de sede por IP.

## TLS e renovação (Let's Encrypt)

```bash
sudo bash server/bin/cert-setup.sh --email <você@dominio> --credentials ~/digitalocean.ini \
     --cert-name moj.naquadah.com.br -d moj.naquadah.com.br -d '*.moj.naquadah.com.br'
```

- **DNS-01 por padrão** (plugin `dns-digitalocean`): é o único desafio que emite **wildcard**, e
  wildcard é o que os subdomínios de contest exigem. Ele também **não precisa** que o DNS já aponte
  p/ a máquina (só cria um TXT `_acme-challenge` temporário) — dá p/ emitir o certificado do domínio
  final **antes do cutover**. `--webroot` troca p/ http-01 (aí **sem** wildcard).
- **A renovação é automática e NÃO é deste script:** quem renova é o `certbot.timer` do systemd
  (2×/dia, já habilitado pelo pacote). O script garante o que falta p/ ela funcionar sozinha: a
  credencial de DNS em `/etc/letsencrypt/` (600) e o **hook de deploy**
  `/etc/letsencrypt/renewal-hooks/deploy/10-reload-nginx.sh` (o nginx só passa a servir o cert novo
  depois de um `reload`). Confira com `certbot renew --dry-run` e `certbot certificates`.

## Bring-up (dev/local)

```bash
cd <raiz>/cdmoj                          # <raiz> = o diretório que contém cdmoj/, mojtools/, contests/ e run/
bash server/bin/setup.sh                 # cria run/, vendora fcgiwrap, copia notícias
bash server/bin/start-fcgiwrap.sh &       # sobe o fcgiwrap em run/fcgiwrap.sock
# moj.conf e moj-subdomains.conf ficam em <nginx-proxy>/conf.d/ (abaixo):
<nginx-proxy>/proxy.sh test && <nginx-proxy>/proxy.sh reload
# daemon de julgamento (mock = não precisa de juiz nem de bubblewrap):
JUDGE_BACKEND=mock bash server/daemons/judged.sh &     # ou --once para processar 1 e sair
```

Em **produção** o caminho é a imagem podman + quadlets (acima). Os units de `server/etc/systemd/` são
a alternativa **bare-metal** — atenção: o `moj-fcgiwrap.socket` abre o socket em `%t`
(`/run/user/<uid>/`), então o `fastcgi_pass` do nginx tem de apontar p/ **esse** caminho (ou use o
`start-fcgiwrap.sh`, que abre em `run/fcgiwrap.sock`, o que os vhosts assumem).

## nginx user-space (dev) — `<nginx-proxy>/conf.d/moj.conf`

> `<nginx-proxy>` é o diretório do nginx do desenvolvedor (config, certificado, logs e o `proxy.sh`), fora deste
> repo. O `start-all.sh` e o `status.sh` o procuram ao lado da raiz do workspace; em outro lugar, defina
> `MOJ_NGINX_PROXY`.

> Este é o modelo **de dev** (nginx como o próprio usuário, em 8080/8443, porque usuário sem
> privilégio não abre porta <1024). Em **produção** use o nginx do sistema (seção acima).

Server block para `moj.charge.naquadah.com.br` (coberto pelo cert wildcard `*.charge.naquadah.com.br`):
- `root <raiz>/cdmoj/web` + `index index.html` → frontend estático.
- `location /api/v1/` → `fastcgi_pass unix:<raiz>/run/fcgiwrap.sock`, com `SCRIPT_FILENAME=server/api/v1/router.sh` e `PATH_INFO` via `fastcgi_split_path_info`.
- `location /docs/` → serve esta documentação.

> **Nota:** o `fcgiwrap` vendorizado (`server/bin/fcgiwrap`) é o binário padrão (aceita `SCRIPT_FILENAME`). Na imagem podman usa-se o pacote `fcgiwrap` da distro.

### Subdomínio de contest — `<nginx-proxy>/conf.d/moj-subdomains.conf`

Cada contest é acessado por `<id>.moj.<base>` (ex.: `<id>.moj.charge.naquadah.com.br`). Um
server block com `server_name` **regex** captura o id e o injeta no backend:

```nginx
server_name  ~^(?<contestid>[a-z0-9][a-z0-9._-]*)\.moj\.charge\.naquadah\.com\.br$;
# ... mesmo root web/ + location /api/v1 do moj.conf, mais:
fastcgi_param  CONTEST_HOST  $contestid;   # o router.sh impõe o isolamento
```

O `server_name` exato `moj.charge…` (em `moj.conf`) tem precedência para o site principal;
o regex pega só `<algo>.moj.charge…`. O modelo versionado é o
`server/etc/nginx/moj-subdomains.conf.in`. Troque os dois caminhos e compare com o instalado antes de
gravar (ele pode ter outros domínios no `server_name`):

```bash
W=<raiz>; P=<nginx-proxy>
sed -e "s|@WORKROOT@|$W|g" -e "s|@NGINX_PROXY@|$P|g" "$W/cdmoj/server/etc/nginx/moj-subdomains.conf.in" \
  | diff "$P/conf.d/moj-subdomains.conf" -
"$P/proxy.sh" test && "$P/proxy.sh" reload      # depois de ajustar
```

> **Cert (HTTPS):** um wildcard cobre **um nível** só — `*.charge.naquadah.com.br` serve
> `moj.charge…` mas **não** `<id>.moj.charge…` (dois níveis). Para HTTPS nos subdomínios de contest o
> cert precisa incluir `*.<host-do-site>` (ex.: `*.moj.naquadah.com.br`) — é o que o
> `server/bin/cert-setup.sh` emite (DNS-01). Em HTTP e via header `Host:` nos testes já funciona sem cert.

## Documentação servida (`/docs/`)

O `/docs/` serve o **HTML renderizado** de `docs/html/` (artefato por-checkout, gitignorado —
`bash docs/build-html.sh`, precisa de pandoc no host). O `make image`/`deploy` regenera via o
alvo `docs-html` (sem pandoc: avisa e segue; o autoindex do nginx é o fallback). `/docs` sem
barra redireciona.

## CLIs servidas (`/moj`, `/moj-contest`, `/moj-judges` e `/moj-comp`)

`web/moj*` são **artefatos de distribuição** (1 arquivo, com a lib comum embutida) gerados
de `moj-cli/` — **nunca** copie o script do repo direto (ele sourceia `lib/core.sh` e
quebraria fora do repo). **Não são versionados** (`.gitignore`, os cinco): cada checkout os gera.
**A sincronização é AUTOMÁTICA no deploy**: `make image`/`make
deploy` roda o alvo `cli-dist`, que regenera via `../moj-cli/mkdist.sh` e copia p/ `web/`
o que divergir (sem `../moj-cli` no checkout, avisa e segue). **Deploy estático** (só `git pull`, sem imagem) com
mudança na moj-cli: `git -C ../moj-cli pull --ff-only` e `make -s cli-dist` — sem mudança, o `cli-dist` não copia nada.
Até 07/12/2026 o `moj-comp` e o `moj.build` eram versionados: cada mudança da moj-cli pedia um commit "artefatos" no
cdmoj, e o esquecido deixava a produção com modificação local (versão "-dirty" no rodapé e o `git pull` seguinte
recusado). Para regenerar na mão (dev), `make cli-dist`, ou:

```bash
cd <raiz>
bash moj-cli/mkdist.sh
install -m755 moj-cli/dist/{moj,moj-contest,moj-judges,moj-comp} cdmoj/web/
install -m644 moj-cli/dist/moj.build cdmoj/web/
```

O `mkdist.sh` **carimba o build** (`MOJ_CLI_BUILD=<git-short>-<data>`) dentro de cada artefato e
gera `dist/moj.build` (1 linha com o mesmo carimbo), servido como **`/moj.build`** — é com ele
que `moj version`/`moj doctor` detectam CLI desatualizada e `moj update` se atualiza. O
`cli-dist` copia os **5** arquivos (as quatro CLIs + o `moj.build`). **`moj-comp`** é a CLI do
competidor (com o modo offline assinado) — é a que vai para as máquinas da prova, então esquecê-la
numa sincronização à mão deixa a sede com uma versão velha.

## Como acessar / testar

O proxy escuta em **8080 (HTTP)** e **8443 (HTTPS)**. Se o DNS de `moj.charge.naquadah.com.br` apontar para a máquina, acesse `https://moj.charge.naquadah.com.br:8443/`. Para testar local sem DNS, use o header Host:

```bash
H="Host: moj.charge.naquadah.com.br"; B=http://127.0.0.1:8080
curl -s -H "$H" $B/api/v1/                         # {"success":true,"name":"MOJ API","version":"v1"}
curl -s -H "$H" $B/api/v1/treino/problems | jq length   # 1137 (o nº de problemas públicos)
```

No navegador (com DNS ou um entry em /etc/hosts apontando o domínio p/ a máquina):
- `/` — página inicial (notícias, contests, treino, top10).
- `/treino/` — busca de problemas (fuzzy, tags, dificuldade).
- `/treino/problema/?id=<id>` — enunciado + **editor CodeMirror** + upload + histórico.
- `/contest/?c=<contestId>` — login/prova do contest; `/contest/score/?c=<contestId>` — placar.

### Sandbox de teste do fluxo completo (sem poluir dados reais)

O `zzdemo` é um contest **descartável que você cria na hora** (ele não vem no checkout nem é criado
pelo `setup.sh` — é fixture de teste, some quando você apagar o diretório):

```bash
C=<raiz>/contests/zzdemo; mkdir -p "$C/users"
cat > "$C/conf" <<'EOF'
CONTESTNAME='Sandbox de teste'
CONTEST_START=0
CONTEST_END=4102444800
SCORETYPE=lista
PROBS='moj-problems#soma 0 Soma A soma'
EOF
source cdmoj/server/test/fixture.sh && fx_user "$C" demo demo 'Time de teste'
```

(`fx_user` é o helper dos smokes: escreve `users/demo/account.json` + o `history` vazio, que é o
store por-usuário inteiro de uma conta.) Com ele no lugar, o fluxo assíncrono ponta a ponta:

```bash
H="Host: moj.charge.naquadah.com.br"; B=http://127.0.0.1:8080
TOK=$(curl -s -H "$H" -X POST -H 'Content-Type: application/json' \
   --data '{"username":"demo","password":"demo"}' "$B/api/v1/auth/login?contest=zzdemo" | jq -r .token)
curl -s -H "$H" -H "Authorization: Bearer $TOK" -X POST -H 'Content-Type: application/json' \
   --data '{"problem_id":"0","filename":"sol.c","code_b64":"aW50IG1haW4oKXtyZXR1cm4gMDt9"}' \
   "$B/api/v1/submit?contest=zzdemo"                       # -> {submission_id, status:"queued"}
JUDGE_BACKEND=mock bash server/daemons/judged.sh --once    # mock-julga
curl -s -H "$H" -H "Authorization: Bearer $TOK" "$B/api/v1/contest/history?contest=zzdemo"  # -> Accepted,100p
```

> Para ver o veredicto aparecer no navegador (treino ou contest), deixe `judged.sh` rodando. Com `JUDGE_BACKEND=mock` toda submissão vira `Accepted,100p` (bom p/ demo, mas grava no histórico do contest submetido — prefira `zzdemo`). `JUDGE_BACKEND=local` usa `mojtools` (bubblewrap) com pacotes de problema locais. Em produção o daemon roda `INTAKE_MODE=queue JUDGE_BACKEND=queue` (pull): enfileira e os juízes (`judge/`) puxam o job.

## Limpeza diária (timer no host)

`sudo bash server/bin/install-housekeeping.sh` instala o `moj-housekeeping.timer` (03:30): apaga reports de
julgamento de contests encerrados há mais de 6 meses e purga caches regeneráveis. Ver `ADMIN.md` §9.
