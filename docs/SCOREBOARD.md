# MOJ — Placares multi-modo

Princípio: **adicionar um modo = 1 gerador (`server/score/updatescore-<modo>.sh`) + 1 renderizador
(`web/contest/score/score-<modo>.js`)**, ligados pela mesma string de modo.

## Fluxo

1. O `conf` do contest define `CONTEST_TYPE` (`icpc` | `obi` | `treino` | `heuristic` | `outro`;
   `lista-publica`/`lista-privada` → `treino`; ausente → `icpc`).
2. **A fonte de dados dos geradores é `users/<login>/metrics.json`** (mantido incremental
   pelo daemon a cada veredicto via `metrics_recompute`): cada metrics carrega, por problema,
   `counted` (tentativas até o 1º AC — quais verdicts contam obedece o `PENALTY_VERDICTS`
   do conf; ver modo `icpc` abaixo), `first_ac_epoch`, `pending`, `best_score` (NNp),
   `heur` (Score/Score Ajustado) e a visão **`frozen`** (pré-`FREEZE_TIME`). Os geradores
   leem tudo numa passada só (`sc_cells` em `score-common.sh`: `find users -name
   metrics.json | xargs jq`) — rebuild O(usuários), sem varrer history.
3. `server/score/build.sh <contest>` recomputa os metrics em massa se o que eles usam do
   `conf` mudou desde o último build — só `FREEZE_TIME` e `PENALTY_VERDICTS`: o
   `var/.metrics-stamp` guarda a assinatura dos dois (`metrics_conf_sig`), e editar outra opção
   só anda o carimbo; cobre também o 1º build de um contest importado. O recompute em massa é
   UM jq para o contest inteiro (`metrics_recompute_all`, mesmo programa da porta por conta do
   daemon; 821 contas em 0,24 s). Depois despacha para `updatescore-<modo>.sh` e grava
   `contests/<contest>/var/placar.txt` (atômico; `var/placar-full.txt` = sem freeze, p/
   privilegiados). É chamado pelo daemon após cada veredicto.
   Grava também um **`.gz` ao lado de cada placar**: 175 KB por requisição no corpo mais servido
   do dia, e sem isso o nginx recomprime o MESMO conteúdo a cada uma (7% da vazão da rota). O
   `.gz` é escrito DEPOIS do `.txt`; a rota só o usa quando ele **não é mais velho** que o `.txt`
   (build que falhou no meio não pode servir placar de outro instante) e nunca no recorte por
   sede, que filtra linhas.
4. A rota `GET /api/v1/contest/score?contest=<c>` serve esse TXT cru e diz, no cabeçalho
   **`X-MOJ-Frozen: 0|1`**, se o placar entregue está congelado. Quem decide é o SERVIDOR: só ele
   sabe qual dos dois arquivos escolheu para ESTE login — juiz, `.animeitor` e `SCORE_FULL_USERS`
   recebem 0. A página do placar liga o aviso `#freezeNotice` por esse cabeçalho; sem ele o
   competidor lê um placar parado nos últimos 60 minutos achando que é o placar de verdade.
   Cache preguiçoso:
   se o `placar.txt` está velho (`var/.score-dirty` — tocado a cada escrita de history — ou
   `conf` mais novos) ou nunca foi gerado, a rota chama `build.sh` na hora (sob `flock`, sem
   estampida) e então serve. Assim contests importados deixam de ficar com placar vazio.
5. O front (`web/contest/score/`) lê a **1ª linha = modo** e despacha para o renderizador.

### Pré-início: a VITRINE (`var/placar-prestart.txt`)

**REGRA: o placar nunca revela a quantidade de problemas antes de a competição começar.**
Antes do `CONTEST_START`, quem não é `is_judge` (`.admin`/`.judge`/`.cjudge`) recebe a
**vitrine**: o mesmo TXT, mas com **zero colunas de problema** — só os times (bandeira, sigla,
nome, totais 0), na visão **pública** das coortes (convidado oculto continua oculto). Gerada
por `build.sh <c> --prestart` (`MOJ_PRESTART=1` zera as tuplas de problema no `sc_load`, então
vale p/ todos os modos), servida pelo mesmo cache preguiçoso do handler. O front mostra o aviso
"ainda não começou" + contagem regressiva e, no start, busca o placar de verdade. O corte é da
**API** (o cabeçalho com os short names nunca sai do servidor antes da hora); pela mesma regra,
`/index/contests` emite `problems_count:0` p/ contest `upcoming`.

**O placar COMPLETO é montado antes da largada** (`score_build_bg`, 15/10/2026): a visita
pré-início que regenera a vitrine e a varredura pré-início do judged (~15 min antes) montam o
`var/placar.txt` destacado quando ele não existe. Sem isso o 1º build acontecia no segundo do
início, com todos pedindo o placar — e sem cache não há o que servir: todos esperavam o build e o
pool do fcgiwrap parava junto (ensaio de 800 times: ~11 s). Montá-lo cedo não revela nada: antes do
início só a organização recebe o completo.

## Formato do TXT

```
icpc                                                  ← linha 1: o modo (bare)
desc:asc:flag:username:univ short:team name:univ full:A:B:C:D:Total:Penalty:LastAC   ← cabeçalho
BR:br-df-alfa:UNB:ALFA:Universidade de Brasília:1/30:2/40:1/55::3/68::4:213:68
```

- Campos separados por `:`. **O placar já vem ordenado** — o front só renderiza na ordem.
- **A linha 1 (modo) pode trazer FLAGS** depois do nome do modo. Hoje só existe a **`s`** do
  ICPC (`icpc s`, 2026-08-30): a célula resolvida carrega o tempo em **SEGUNDOS** desde o
  início, e o cliente **exibe** `floor(seg/60)` — o placar renderizado é o mesmo de sempre; o
  segundo exato serve p/ recalcular a estrela de first-to-solve DENTRO de um recorte de filtro
  sem empate artificial de minuto. TXT **sem** a flag (placares arquivados de rodadas antigas)
  continua sendo lido como minutos — todo parser trata os dois.
- O cabeçalho pode começar com colunas-marcador `desc`/`asc` (campos de ordenação já aplicados):
  **o renderizador deve descartar TODAS as colunas iniciais cujo valor seja `desc` ou `asc`.**
- Colunas: `flag` (ISO), `username`, `univ short`, `team name`, `univ full` (as de univ são opcionais),
  uma coluna por problema (na ordem dos short names), `Total`; no modo `icpc` também
  **`Penalty`** (soma das penalidades, coluna VISÍVEL) e **`LastAC`** (minuto de prova do
  último problema resolvido — coluna de SISTEMA: a UI usa p/ detectar empate exato, não exibe).

### Células por modo
| Modo | Célula de problema | Ordenação | Cor |
|---|---|---|---|
| `icpc` | vazio=não tentou · `tentativas/tempo`=resolveu (tempo em SEGUNDOS com a flag `s` na linha 1, exibido em minutos; em minutos no legado) · `tentativas/tempo*`=**first to solve** (★ + contorno; menor `first_ac_epoch` do problema entre os times do placar, na mesma visão frozen/full) · `tentativas/-`=tentou · `tentativas/-?`=tentou e há tentativa de resultado ESCONDIDO (só na visão **congelada**, com o freeze em vigor: submetida depois do `FREEZE_TIME` ou ainda em julgamento — o `?` do placar congelado do ICPC; é o que a cerimônia de revelação revela, e o AC pós-freeze sai com essa mesma cara; a visão completa nunca leva o `?`; leitores casam o prefixo `tentativas/-`) | **1º** acertos↓ · **2º** penalidade↑ (penalidade=(tent−1)·`PENALTY_MINUTES`+minuto; default 20 — SEMPRE em minutos ICPC, mesmo com célula em segundos) · **3º** minuto do ÚLTIMO problema resolvido↑ (`LastAC`) | ver **Balão × visibilidade** abaixo |
| `obi` | pontos (0–100) | Total↓ | — |
| `treino` | resolvidos / tentativas | resolvidos↓ | — |
| `heuristic` | melhor Score | Score↓ (Score Ajustado como desempate) | — |
| `outro` | colunas 100% personalizadas (cabeçalho traz os nomes reais) | já ordenado | se houver coluna `flag`, mostra bandeira |

**Penalidade configurável (modo `icpc`)** — duas vars de conf, editáveis pelo
`/contest/admin/settings` (mudar em prova recomputa o placar no próximo GET):
- `PENALTY_MINUTES` (default 20): minutos somados por tentativa que conta antes do AC.
- `PENALTY_VERDICTS` (códigos `wa tle mle rte ce`; default `wa tle mle rte`): quais verdicts
  entram no `counted` do metrics. **Judge Error/No_Servers e provisórios nunca contam**;
  strings legadas fora do vocabulário canônico continuam contando (comportamento histórico).
  Lista vazia (`PENALTY_VERDICTS=''`) = nenhum verdict penaliza (só o minuto do AC).

## Coortes: times oficiais × CONVIDADOS (extra-oficiais / "CCL")

Maratona convida times que competem na mesma prova sem entrar na disputa oficial. Eles **não
podem aparecer no placar público** e os times regulares não podem nem saber que existem; os
próprios convidados **veem todos**. Depois que a organização **libera os resultados**, todos
aparecem juntos. Isso é uma **coorte com política**, não um caso especial no código.

**Numeração dos convidados** (issue #25, 2026-09-15): por padrão o convidado sai com `–` no
lugar da posição. Com `GUEST_NUMBERING=1` no `conf` (Pessoas › Coortes › "Numerar os
convidados numa sequência própria") a 1ª linha do TXT da visão com convidados vira `icpc s g`, e
o placar, a revelação e o relatório numeram os convidados na sequência DELES (mesma regra de
empate), em itálico e com o tooltip "posição entre os convidados". A numeração oficial não
muda. A cerimônia numerava convidado como oficial (bug): agora segue a mesma regra.

`contests/<c>/cohorts.json` (ausente = comportamento clássico, custo zero):

```json
{ "version": 1, "results_released": false,
  "cohorts": [
    {"id":"oficial","name":"Oficiais","default":true,"public":true},
    {"id":"ccl","name":"Café com Leite","regex":"ccl","public":false,
     "unranked":true,"sees":["oficial","ccl"]} ] }
```

| campo | efeito |
|---|---|
| `regex` | casa o **login** (case-insensitive). `.team.cohort` no `account.json` **vence** o regex; sem os dois, o time cai na coorte `default` |
| `public` | `false` = não entra no placar que todo mundo vê |
| `unranked` | aparece **intercalado** pelo desempenho mas **não consome posição oficial** (convenção ICPC para time extra-oficial) |
| `sees` | as coortes que um membro desta enxerga (default: as públicas + ela mesma) |
| `ranking` | `true` numa coorte **pública** dá a ela um **placar PRÓPRIO** (`var/placar-view-<id>.txt`), que vira uma opção do seletor — é assim que *times* × *individual* da inscrição aparecem separados. `?view=<id>` dessa coorte é aceito de qualquer um (`ch_is_ranking_view`) e mostra **só ela** |
| `results_released` | o "liberamos tudo": todos passam a ver todos e o placar público vira o combinado |

**VISÕES são derivadas, não configuradas**: a pública (as `public:true`), uma por coorte privada
(o `sees` dela) e a completa (`all`, para privilegiado e pós-liberação). `build.sh` gera **um par
de placares por visão** — `var/placar[-full].txt` continua sendo a pública e cada visão extra vira
`var/placar-view-<id>[-full].txt`. `/contest/score` escolhe pelo login (`?view=oficial` força a
pública; `?view=geral` só vale para quem já pode ver tudo).

**Por que o corte sobe até `sc_users` e não fica no TXT pronto:** no TXT a **posição é a ordem das
linhas**, então filtrar linhas daria posição correta de graça — mas a **estrela de first-to-solve**
é um mínimo global sobre a saída de `sc_users`. Cortando só no TXT, o placar público exibiria a
estrela de um problema que, para ele, ninguém resolveu primeiro. `MOJ_COHORTS="<id> …"` é o
filtro (vazio = todas) e `MOJ_UNRANKED="<id> …"` liga a coluna `guest`.

## A estrela de first-to-solve só pinta com CERTEZA

O `*` da célula (ICPC) marca quem resolveu o problema primeiro. Até 25/08/2026 ele era o **mínimo
puro** dos `first_ac_epoch` conhecidos, e não olhava run pendente — então **nascia errado e
migrava**: o time A submete no minuto 10 e a run fica na fila; o B submete no 12, é julgado antes,
e a estrela aparecia nele; quando o AC do A chegava, ela pulava para o A. O placar se autocorrige
(é repintado a cada build), mas para quem está olhando é confusão pura.

Hoje `updatescore-icpc.sh` calcula, no MESMO laço, `PENDMIN[prob]` = a run **não julgada** mais
antiga do problema entre os times da visão, e **retira a estrela do problema inteiro** enquanto
`PENDMIN <= FTSMIN`. Ela passa a aparecer **uma vez, no time certo**. O dado vem do
`pending_min_epoch` do `metrics.json` (10ª coluna do `sc_cells`), que tem TRÊS estados: `N>0`
epoch real · `0` campo presente e nulo (na visão **congelada** isso é comum e legítimo: pendente
pós-freeze não pode roubar estrela pré-freeze) · `-1` campo ausente (metrics anterior ao campo)
⇒ desconhecido, e aí o placar é conservador. Para não haver janela sem estrela depois de um
deploy, o `build.sh` recomputa o metrics em massa quando a `lib/users.sh` é mais nova que o
`var/.metrics-stamp` — a mesma receita do cache de impressão, que usa o `${BASH_SOURCE[0]}`.

O **balão** faz a mesma pergunta, mas por SEDE e com uma diferença que manda no desenho: ele é
FÍSICO. Ver `first_site` em `docs/API.md` (`/contest/staff/queue`). Teste: `smoke-score-fts.sh`.

**A coluna `guest`** (só existe quando a visão tem coorte `unranked`) é a última do TXT, com `1`
para convidado. Os renderizadores acham coluna por NOME no cabeçalho, então quem não a conhece
simplesmente a ignora; o front usa para pular a numeração e marcar a linha.

**A BARRA DE FILTROS é a mesma no placar ao vivo e no relatório** (coorte · bandeira ·
universidade · sede · busca · contador · limpar): mesmos rótulos, mesmos `id`
(`fView`/`fFlag`/`fUniv`/`fRegion`/`fQ`/`fCount`) e o mesmo CSS (`.fbar` em `web/shared/ui.css`,
que o relatório inlina). Ao vivo ela é montada por `renderFilters()` (`web/contest/score/score.js`)
com as opções dos times PRESENTES no placar exibido; a sede vem da árvore do `regions.json` mais
as sedes que aparecem no placar. Trocar de coorte é o único controle que fala com o servidor
(`?view=`); os outros recortam linhas no cliente e **RENUMERAM o recorte** (R1, 2026-08-30 —
revoga o "nunca renumera" que valeu até a Maratona): com QUALQUER filtro ativo
(bandeira/universidade/sede/busca) o número grande da coluna `#` vira a **posição no recorte**
e o `.plg` mostra a posição no placar completo; a dupla coorte×geral (`genPlace`) só aparece
SEM filtro — nunca três números. No ICPC a **★ vira a do recorte** (menor tempo de AC entre os
times visíveis, em SEGUNDOS pela flag `s` — exata; no TXT legado a precisão é o minuto e um
empate pode dar mais de uma ★, deliberado) e o contador avisa ("· ★ = 1º do recorte"). Quem diz
que há filtro ativo é o contador ("Mostrando N de M times").
`/contest/score/?c=<c>&view=<coorte>` abre direto num placar paralelo (link compartilhável). ⚠ O casamento é **estrito**: quem não tem o dado não
casa — o `t._country !== undefined` de antes fazia time sem bandeira aparecer em QUALQUER filtro
de bandeira. **A bandeira é HIERÁRQUICA** (2026-08-30): o seletor lista o PAÍS e, indentados, os
estados usados; selecionar o país casa por prefixo (`br` pega `br` E `br-*` — na Maratona 2026 só
14 de 1500+ times tinham `br` cru, o resto declarou estado) e o estado segue exato. Mesma regra
no relatório (`data-country`/`data-cname` na `<tr>`) e no `by_country` das estatísticas (prefixo).

**No relatório offline as visões viram um seletor**: `report-gen.sh` publica **um placar por
visão** (`rep_score_boards`, uma `<section class="board-view" data-view="…">` por TXT, a primeira
visível) e o `<select>` só troca qual aparece — pelo mesmo motivo do parágrafo acima, o script
NÃO filtra linhas do placar geral para fabricar um placar de coorte. Decisão do produto: entram
**todas** as visões (inclusive `all` e coorte privada, sem esperar `results_released`), porque o
relatório é privilegiado e só o admin o baixa; placares de conteúdo idêntico são deduplicados
(quando toda coorte é pública, `public` == `all`) e a ordem do seletor é pública › placares
paralelos › todos › visão de coorte privada. Em placar de coorte a coluna `#` leva **duas**
posições — a da coorte (grande) e a do **placar geral** (menor, cinza, `.plg`) —, e ela só
aparece quando informa algo (na visão cuja classificação é a do geral, não). **O placar ao vivo faz
o mesmo**: ao entrar num placar paralelo ele busca TAMBÉM o placar geral (`fetchGenPlace`, um GET
a mais só nesse caso) e mostra as duas posições; se as classificações coincidem, o segundo número
não aparece.

**No relatório o filtro renumera como ao vivo** (R1/R6, 2026-08-30): cada `<tr>` leva
`data-place` (posição original; vazio = convidado) e `data-tie` (chave de empate), cada célula
resolvida leva `data-sec` (segundos exatos, da flag `s` do TXT) — o script inline renumera os
visíveis, esconde a ★ global (classe `gfts`, via `flt` na section) e pinta a ★ do recorte
(`rfts`), tudo restaurado ao limpar. **Fotos**: miniaturas em `fotos/<login>.webp` (arquivos
relativos — nunca data:URI por linha, incidente dos 21MB) e o 📷 só no placar ABERTO
(`score-frozen.html` sai sem). **Estatísticas** ganham selects Sede×País sobre os recortes
`by_region`/`by_country` que o `stats-gen.sh` já embute no cache — o de Sede com a MESMA
árvore do placar (`regions.json`, ordem e indentação; nós de cima agregados por regex no
gerador), no relatório via `RTREE` embutido.
**A barra do placar ao vivo não é reconstruída à toa** (2026-08-30): o poll de 30-60s
remontava a barra a cada ciclo e fechava o dropdown aberto — hoje a barra nova é montada
num contêiner avulso e comparada (innerHTML) com a da tela; igual ⇒ só re-sincroniza os
values, mudou com o usuário interagindo ⇒ adia p/ o próximo ciclo (`renderFilters`,
`filtersSig` em `score.js`).
**O poll sobrevive a erro** (05/11/2026): um 429/502/falha de rede mantém o placar anterior na tela, mostra o aviso
`#scoreStale` e tenta de novo com espera crescente (10–20, 20–40, teto 30–60 s); antes o placar virava "Falha ao
carregar" e o poll parava até o F5. O disparo do início da prova sai com dispersão de até 1,5 s, e a peça do boot que
falhou (`/contest/teams`, regiões, balões…) é pedida de novo no próximo poll bem-sucedido. Teste:
`smoke-score-poll.gjs.sh`.

### Balão × visibilidade (a célula "resolveu")

**Regra: a cor do balão é adorno; "resolvido" nunca pode depender dela.** A paleta ICPC dá
`A = FFFFFF` e a API a devolve **sempre** (o `balloons.json` só sobrepõe chaves) — branco sobre o
fundo branco do placar é **o mesmo pixel** (1,00:1), então quem resolvia o A parecia não ter
resolvido. Não era exceção: **5 das 15 cores padrão** ficam abaixo de 3:1 (branco 1,00 · amarelo
1,07 · azul-claro 1,25 · limão 1,37 · prata 1,82), e o amarelo dá **1,05 contra a célula de erro** —
quem RESOLVIA parecia ter feito menos que quem ERROU.

O admin escolhe como a célula se pinta (`SCORE_BALLOON_STYLE` no conf; `balloon_style` no
settings e no `/contest/basic`), e vale para o **placar ao vivo, a cerimônia e o relatório**:

| Modo | Célula resolvida |
|---|---|
| **`icon`** (padrão) | fundo neutro igual p/ todos + **ponto da cor** (`.bdot`) ao lado do número. "Resolvido" deixa de depender de enxergar cor |
| `fill` | o clássico: fundo com a cor do balão + **contorno** derivado (`balloonEdge`) — cor clara deixa de sumir |

O **contorno** é a própria cor escurecida até cruzar **3:1** contra o branco (WCAG 1.4.11) —
`FFFFFF→8A8A8A`; cor já escura não muda (`000000→000000`). Fator fixo não serve: o limão parava
em 2,29:1. Fonte única em `web/contest/score/score-colors.js` (`balloonEdge`/`balloonTint`/
`paintSolvedCell`/`balloonDot`); o gêmeo inevitável é o awk de `score/report-gen.sh` (`bl_edge`).
O anel do **first-to-solve** vence nos dois modos. No **celular** (≤640px) o ponto e o contorno
somem: ali quem diz "resolvido" é o **✓** — um símbolo, o canal que não depende de cor — e a cor
segue no balão do cabeçalho. Esse ✓ é **só do ICPC** (`table.score.m-icpc`): no OBI a célula é a
NOTA. Na **página do contest** a linha resolvida usa tom claro da cor + barra lateral com a cor
real (contornada) + selo "✔ resolvido" — pintá-la com a cor crua deixava o título ilegível nas
5 cores escuras.

**O balão obedece ao freeze** (desde 2026-08-20): acerto com `sub_epoch >= FREEZE_TIME` **não vira
tarefa de entrega** e não é entregue depois — um balão atravessando a sala conta à plateia
exatamente o que o placar congelado esconde. A supressão é permanente (lápide em
`print-requests/.balloon-frozen`), sobrevive ao "Encerrar evento" e só o admin a desfaz, ligando
`balloons_during_freeze` (o clássico do ICPC), o que também **libera os retidos**. Pedido de
impressão não é afetado. Ver `OVERVIEW.md` (§ Balões) e `MANUAL-STAFF.md`.

**A conta `.animeitor`** (mesa do telão) recebe o placar **sempre descongelado** e é dela que sai
o **webcast**: um pacote por VISÃO, no formato do BOCA, que o sistema Animeitor busca em loop —
inclusive com os runs pós-freeze, porque quem anima a virada é ele. Ver `docs/WEBCAST.md`.

**O que NÃO é recortado** (e está assim de propósito, porque é papel privilegiado):
`/contest/statistics` (admin/juiz/monitor — inclusive `first_solver` nominal),
`/contest/allsubmissions`, a fila do staff (o balão do convidado precisa ser entregue) e o
relatório final do admin. E há canais laterais **numéricos** que continuam existindo:
`/index/status` conta as submissões pendentes de todos os times do contest, e o contador de
tarefas de impressão é único. São contagens, não identidade — mas saiba que existem.
`updatescore-outro.sh` (placar custom) não participa de coortes.

## Como adicionar um modo novo (ex.: `xyz`)

1. `server/score/updatescore-xyz.sh <contest>` — emite o TXT (1ª linha `xyz` + cabeçalho + linhas
   ordenadas). Reaproveite `server/score/score-common.sh`.
2. Registre no dispatcher `server/score/build.sh` (case `xyz) updatescore-xyz.sh ;;`).
3. `web/contest/score/score-xyz.js` — recebe o TXT já parseado e renderiza.
4. Registre no dispatcher do front `web/contest/score/score.js`.

Geradores existentes (testados contra dados reais, batem com os placares legados):
`updatescore-icpc.sh`, `updatescore-obi.sh`, `updatescore-treino.sh`, `updatescore-heuristic.sh`,
`updatescore-outro.sh`.

## Módulos da web e o TXT: sem cache velho depois do deploy

O TXT do placar mudou de formato em 30/08 (células em segundos, 1ª linha `icpc s`). O JS que
lê o TXT mudou junto — mas o navegador de quem já estava no placar guardou o `score-icpc.js`
antigo e mostrou os segundos como minutos ("1/17029", issue #22). Regra: o nginx serve TODO o
estático de `web/` com `Cache-Control: no-cache, must-revalidate` (`server/etc/nginx/
moj-app.conf.in`, `location /`): o navegador revalida a cada uso (304 quando nada mudou) e um
deploy nunca deixa módulo velho falando com TXT novo. Depois de mudar o `.conf.in`, reinstale
o nginx (`server/bin/install-nginx.sh` ou `~/nginx-proxy/proxy.sh reload`).

## Layout: o placar NUNCA rola para o lado

Regra de produto: todas as colunas têm de ser visíveis em qualquer tela — pode quebrar linha,
não pode rolar. Como isso é garantido (vale para o placar do contest, a **cerimônia de
revelação** e o placar do **relatório offline**, que inlina o mesmo CSS):

> ⚠ A página de revelação (`/contest/score/reveal.html`) é **EXPERIMENTAL** — serve para
> ensaio, sede pequena ou plano B. A cerimônia **oficial** de um evento é conduzida pelo
> **Animeitor, de Emílio Wuerges**, alimentado pelo pacote de webcast (ver `WEBCAST.md` e
> `MANUAL-ANIMEITOR.md`).


- `table.score { table-layout:fixed }` + **`<colgroup>`**: a coluna vale o que o `<col>` diz e
  o conteúdo quebra dentro dela. Antes era layout automático + `white-space:nowrap`: o nome
  comprido do time esticava a tabela e, com 14 problemas, em 1024px só três apareciam.
- As larguras são **fração**, não pixel: o renderizador só carimba o cenário
  (`--nprob`, e zera `--w-flag`/`--w-pen` quando a coluna não existe) e o `ui.css` divide —
  colunas fixas (`#`, bandeira, Total, Penal.), os problemas ficam com `--w-prob-share` do que
  sobra e o time com o resto. Helper: `web/contest/score/score-cols.js` (`scoreCols`).
  ⚠ **Não use `min()`/`max()` na largura de `<col>`**: o Firefox ignora função de comparação
  ali e a tabela cai para colunas uniformes (testado). Só `calc()` com `+ - * /`.
- O número da célula vive em **`<span class="pv">`** e tem fonte menor que o cabeçalho — a
  referência da coluna (letra + balão) é o que precisa ser legível. Cada faixa de tela
  (`≤1100`, `≤820`, `≤640`) só ajusta constantes.
- **Celular (≤640px)**: na célula de **problema** o número sai de cena e vira **marca** (`✓`
  resolvido, `✗` tentou; o fundo do balão continua sendo a informação principal). Tentativas e
  minuto ficam no `title` (`A: 1 tentativa, 28 min`, via `cellTitle`). **Total e penalidade
  continuam com o número** — os dois também são `td.cell` (`.tot`/`.pen`), então a regra que
  esconde o `.pv` os EXCLUI explicitamente; sem isso a coluna "Penal." aparecia com cabeçalho e
  células vazias, gastando largura sem informar a 1ª desempatadora.
- O embrulho do placar é **`.board-wrap`** (sem `overflow-x`), nunca `.chart-wrap`/`.tblwrap` —
  esses rolam e são para as outras tabelas.

### A estrela ★ não ocupa largura

A ★ de first-to-solve é `position:absolute` no canto da célula (`ui.css`, `td.cell .fts`).
Antes era um `span` inline antes do ponto do balão e do número: em coluna fixa de ~3,6% os três
não cabiam e o número vazava para a coluna vizinha (issue #24). O número (`.pv`) continua
inteiro e sem quebra; no celular a ★ some e a informação fica no `title`.

## Sedes: a regra ÚNICA (`lib/regions.sh` ⇄ `web/shared/regions-match.js`)

Até 28/09/2026 uns 30 consumidores do `regions.json` casavam time→sede cada um do seu jeito (4 famílias
de regra, 3 dialetos de regex, maiúsculas às vezes). A regra agora é uma só, com dois corpos — bash
(jq + gawk) e JS — que o `smoke-regions-match.gjs.sh` compara sobre as mesmas árvores (as reais da
Maratona inclusive, com `MOJ_REGIONS_EXTRA`) exigindo saída idêntica:

- **Árvore** achatada em pré-ordem; nó identificado pelo **índice** (nomes se repetem). Nó com
  `view:true` (ou filho de um) é **recorte**: nunca é a sede de ninguém.
- **Sede** (uma por login): a **gravada** (`.team.region`) vence — casa o nome do 1º nó não-recorte
  (minúsculas ASCII, sem espaço nas pontas); nome fora da árvore vira sede **órfã** sintética. Senão, o
  nó não-recorte **mais fundo** cuja regex casa o login, sem diferenciar maiúsculas (empate: o 1º em
  pré-ordem); se ele não é folha, o login "parou no pai" (flag `p`).
- **Pertença**: a sede; o nó comum com o **mesmo nome** da sede (árvores que repetem as sedes em ramos
  paralelos sem `view`, como a do mdp-teste-2026); o recorte com regex pela regex, e sem regex pelo nome
  da sede; e **pai = soma dos filhos**, exceto de recorte para nó comum. A regex de nó comum decide só a
  SEDE: não puxa de volta quem foi gravado em outro ramo.
- **Regex** = subconjunto seguro que casa igual em JS, jq, gawk e PCRE (`\d`/`\w`/`\s` viram classes,
  `(?:` vira `(`; `\b`, lookaround, classes POSIX, preguiçosos, hífen ambíguo em `[...]` e não-ASCII são
  recusados). Nó com regex recusada fica sem regex e com `err` no `nodes.json`.
- **Cache**: `var/regions-nodes.json` + `var/regions-map.tsv` (`login \t sede \t nós \t flag`),
  refeitos quando muda o `regions.json`, o `registrations.json`, a lista de contas ou um `account.json`
  — submissão não refaz. 2000 contas × 68 nós ≈ 0,1 s (regex compilada uma vez por nó).

**Fases:** F3a (28/09) migrou os consumidores de escopo e credencial — escopo do staff (`region:<nó>` =
pertença), `staff_regions`, etiquetas, gate de UA (login E lote de Máquinas/anomalias/preflight, agora com
a MESMA sede), materialize de times e balão "1º da sede" (`smoke-regions-consumers.sh`). F3b (28/09) migrou
os geradores: estatística (as fatias `r:` = pertença; `teams_idx.r` = a sede, `teams_idx.rs` = os nós, e o
`statistics.js` filtra por eles, sem regex), Nutella (sede da imagem + nós da imagem), classificação (região =
pertença ao nó; sede = a canônica — a gravada passa a valer; "parou no pai" = sem sede; auditoria ›
CLASSIFICAÇÃO: zero diferença na LATAM), Animeitor (times de cada nó; o Geral sem folhas de recorte) e a capa
do caderno. F3c: o relatório offline embute a árvore com o índice de cada nó (`RTREE`, sem regex) e
`RMEM` (login → nós, calculado no servidor); placar, runs, staff e a análise da estatística filtram por eles.
F4 (28/09): o placar ao vivo, a participação virtual, a prévia de escopo das Tarefas e as listas de
sede (Times, Máquinas, semear escopo) usam a mesma regra (`smoke-score-regions.gjs.sh`). F5 (28/09): o painel
**Evento › Sedes & escolas** em três modos — Simples (lista + "começa com" + atribuir colando), Intermediário
(grupos › sedes, regras começa/contém/termina/lista) e Avançado (a árvore) —, vistas da MESMA árvore
(`web/contest/admin/sites-model.js`, modo que não cabe fica desabilitado com o motivo; a regex é a verdade e o
campo `rule` do nó só serve p/ a interface voltar do jeito que foi escrita), prévia no navegador com o gêmeo
e salvar pelo `POST /contest/admin/regions`; a Central ganhou o item `regions`.
`server/bin/regions-audit.sh <c>` mostra o que muda (sede no gate/materialize e nas etiquetas, membros
de cada nó no placar e na estatística, e quem cada `.staff`/`.cstaff` com `region:<nome>` passa a ver).
Em 28/09/2026, sobre os dados de produção (LATAM, mdp-teste e esquenta): **zero** diferenças.

## Recursos do placar (web/contest/score/)

- **Bandeiras locais (offline):** a coluna `flag` (código de país ISO-2 ou estado `BR-SP`)
  vira um SVG servido pelo próprio MOJ em `/shared/flags/` (271 países + 27 estados) — nada de
  CDN externo. Ver `web/shared/flags.js`.
- **`/contest/teams` (por-usuário, PRECEDE o teams-meta)**: diretório dos times a partir do
  `.team{univ_short,univ_full,flag,region}` do account.json (aba 👥 Times do admin) +
  `has_logo`/`has_photo`. O **nome do time é o `fullname`** (campo único; a coluna `team name`
  do TXT sai de `.team.name // .fullname` — `.team.name` é só legado da migração). O placar mescla **explícito primeiro**: bandeira/univ que faltarem no
  TXT, a **sede** (`t._region`, filtro por nome), o **brasão** (`/contest/team-logo&v=<logo_v>`, vence o
  logo por regra; o `logo_v` é o mtime do brasão e o nginx serve a URL IMUTÁVEL direto do disco — o re-render de
  cada poll não rebaixa mais nada, 05/11/2026) e o **📷** (R4, 2026-08-30 — revoga o "não mostra quem tem foto" de
  2026-08-24): `has_photo` vira `t.photoUrl` (`/contest/team-photo`, rota pública) e o link só
  RENDERIZA com o placar **aberto** (`opts.showPhotos = !frozenView`, decidido pelo cabeçalho
  `X-MOJ-Frozen` do servidor) — durante o freeze a foto denunciaria presença/atividade. A
  galeria do telão e o painel Pessoas › Times continuam usando `has_photo` como antes.
- **`teams-meta`** (`contests/<id>/teams-meta.json`, lido por `GET /contest/teams-meta`):
  regras **regex no login → {country, school, school_full, logo?}**. **Fallback**: o placar
  preenche bandeira/universidade/logo só no que o por-usuário e a coluna não trouxeram, e
  habilita **filtro por país/escola**. O logo é um data-URL embutido (offline). Editável na
  criação e no admin do contest.
- **Relatório estático (31/08)**: o placar, o runs e o staff do relatório filtram por
  sede com a MESMA árvore do placar ao vivo (`RTREE` + `RMEM`: a pertença pela regra única de sedes, calculada no servidor);
  os documentos levados são os PUBLICADOS com o PDF ENVIADO vencendo o gerado e aparecem
  também no topo do index; a aba infra saiu. O FREEZE sobrevive ao encerramento: o
  `finish` grava `var/freeze-final.json` + copia os `placar*.txt` congelados p/
  `var/frozen-final/`, e o relatório cai nesses fallbacks quando o conf já foi zerado.
- **Chip 🎓 (classificação p/ as próximas fases)**: time em estágio **published** do
  `classification.json` ganha um chip por estágio ao lado do nome (o texto é o `chip` do estágio, "Final BR",
  "PDA"…; tooltip: etapa · via · sede) no placar ao vivo E no relatório (que também gera `classificados.html`, uma
  seção por estágio). Rascunho só o admin vê. Ver `docs/CLASSIFICACAO.md`.
- **Empate compartilha a posição e CONSOME (ranking de competição, 2026-08-31)**: N times
  empatados (icpc e cerimônia: total+penalty+lastac; obi: mesmo total)
  mostram a MESMA posição e o próximo classificado vem N abaixo (1-2-2-4, nunca 1-2-2-3 —
  era a numeração DENSA que o Carlos flagrou na LATAM: grupo em 1106 e o seguinte em 1107).
  Vale na numeração geral, no `.plg`, no recorte renumerado (slicePlaces + o JS inline do
  relatório) e no `data-place` do relatório offline; convidado segue SEM consumir posição.
  Modo genérico (colunas livres, sem tupla de desempate estruturada) fica sequencial.
  Teste: `smoke-score-ties.sh`.
- **Desclassificação (`.disqualified=true` no account.json, via `/contest/admin/user-disqualify`)**:
  o time some do placar (`sc_users` não o emite — fora do rank, da ★ de first-to-solve e das
  coortes por construção) E da estatística (o stats-gen pula o login por inteiro) — as duas
  telas sempre contam a MESMA população. Desabilitar (`user-disable`) só bloqueia o login e
  NÃO tira do placar.
- **Nó de RECORTE no `regions.json`** (`"view": true`): supersedes e recortes transversais
  (ex.: times femininos) repetem times que já estão nas sedes — a flag marca a fatia na
  estatística (`by_region[...].view:true`) e a UI avisa que somar recortes com sedes conta
  em dobro. Sem a flag o nó se comporta como sempre (a LATAM 2026 tinha 307 times em ≥2
  fatias e a soma "sede a sede" dava 1.272 onde havia 965).
- **Filtro por região** (`regions.json`, `GET /contest/regions`): árvore hierárquica; o time
  está no nó pela **regra única de sedes** (seção Sedes acima; `score-filters.js` roda o gêmeo JS
  com a sede gravada de cada time, do `/contest/teams`): a sede gravada vence, senão a regex mais
  funda; o pai soma os filhos; recorte pela regex. Sede guardada no navegador ({nome, regex}) é
  resolvida p/ o nó; sem nó correspondente, vale o casamento antigo (nome OU regex).
- **Movimento do placar ao vivo (15/12/2026; pedido do Ribas, no estilo da apresentação animada do MOJ)**: cada poll
  que traz mudança vira uma SEQUÊNCIA de quadros, **uma mudança por vez** (`score-steps.js`, `planSteps`, função pura):
  o que não traz acerto novo (tentativa, congelado) sai junto no 1º quadro, sem mover linha; os acertos saem na ordem
  do instante do acerto (`probSecs`, o mais antigo dos novos daquele time). Os quadros do meio são reordenados e
  renumerados NO NAVEGADOR com a regra do gerador (icpc: total ↓, penalidade ↑, último AC ↑; obi: total ↓; empate =
  a ordem que está na tela) por `numberICPC`/`numberOBI` — as MESMAS funções do parse, então empate e convidado
  numeram igual —, e o ÚLTIMO quadro é o placar do servidor intocado: a classificação que fica é a dele. Placar
  grande ganha menos quadros (cada um redesenha a tabela: ~125 ms com 600 times, ~380 ms com 2.000): até 300 linhas,
  até 10; até 800, 3; acima, um só. Intervalo entre quadros: 12 s ÷ (quadros − 1), entre 0,9 e 1,6 s.
  O desenho de cada quadro (`score-motion.js`) é FLIP: a posição de cada linha (`data-u` = login) antes e depois do
  render, a diferença vira `translateY` com transição (só perto da tela; quem vem de longe entra pela borda). Quem
  sobe fica por cima, com sombra (`mo-mv mo-up`), e deixa um rastro verde (`mo-trail`); a célula muda por
  `data-sn`/`data-v`: acerto novo = brilho + o ponto infla (`mo-ac`) e, fora do OBI, um BALÃO desenhado da cor do
  problema SOBE da célula (`.mo-sky` dentro do `.board-wrap`; até 8 por quadro; a posição é calculada ANTES do FLIP,
  senão a linha ainda está no lugar antigo); tentativa nova = tremida vermelha (`mo-wa`); o resto, um pulo (`mo-pop`);
  ★ nova gira. O ponto da cor fica na célula; o balão grande existe só no instante do acerto. O 1º colocado (na
  numeração mostrada, inclusive no recorte) tem fundo dourado (`lead-row`) — também sem animação. Só o POLL anima:
  filtro, busca, ordenação, anônimo e a caixa redesenham direto e matam a sequência em curso; não anima no 1º render,
  com a aba oculta, com `prefers-reduced-motion`, nem quando muda a coorte/modo/problemas. "Desabilitar animação"
  (`moj_score_noanim_<contest>` no localStorage) vale em TODOS os modos. CSS no `ui.css` (bloco "MOVIMENTO DO
  PLACAR", tudo `mo-*`: o ui.css vai inlinado no relatório, que não tem as classes). Testes: `smoke-score-steps.gjs.sh`
  (o planejador) e os do placar (`smoke-score-poll.gjs.sh` etc.); o movimento em si foi conferido no Chrome e no Firefox.
- **Cerimônia de revelação (`reveal.html`, 15/12/2026; mesmo protótipo aprovado)**: visual de TELÃO (escuro, fontes do
  sistema) e o MESMO movimento do placar ao vivo (`score-motion.js`, agora com a opção `view`: a caixa com rolagem da
  cerimônia no lugar da janela). Revela de baixo para cima, **um envio por Espaço**: o 1º Espaço destaca a célula
  pendente mais à esquerda; cada Espaço seguinte abre UM envio pós-freeze — o errado conta (a célula mostra
  `<erros já conhecidos> ✗ / <a revelar> ?`), o aceito resolve: o balão sobe e, ~0,85 s depois, o time sobe (a câmera vai
  junto e volta ao cursor). A contagem "a revelar" é a do CONGELADO (`F − pre`, com as tentativas depois do acerto):
  encolher antes da hora deixaria a plateia deduzir o acerto; quando o aceito abre, a sobra some. Time sem mais nada a
  revelar = posição FIXADA: a **tela da foto** (foto do time; sem foto, o brasão da instituição; sem os dois, o nome),
  com a posição FINAL do servidor, problemas, penalidade e a linha do time embaixo, tocando a música do time
  (`/contest/team-music`, que já devolve a padrão do contest); Espaço fecha e o cursor sobe; no Auto a foto espera a
  música, até 15 s; o 1º colocado (não convidado) ganha a faixa de campeão e os balões. A sequência vem da rota
  **`/contest/reveal-runs`** (`{freeze, runs:{login:{letra:{pre, post:"NNY"}}}}`, só para quem recebe o completo — a
  MESMA decisão do `score.sh`; `scope=mine` recorta à sede do `.cstaff`): `pre` = tentativas que contam antes do freeze
  (−1 = há envio pré-freeze ainda sem veredicto), `post` = os veredictos pós-freeze que contam, na ordem, até o 1º
  aceito (`Y` aceito, `N` errado que conta; CE e o que o `PENALTY_VERDICTS` não conta ficam de fora). A VERDADE continua
  sendo o par congelado × completo: a lógica é PURA em `reveal-model.js` (ordem por `sortICPC` + `numberICPC`, as do
  placar ao vivo — empate em total/penalidade/último AC divide a posição; no fim, cada time ENCAIXA nos números do
  completo), e a célula cuja sequência não fecha com as duas visões (ou com `?`, ou sem a rota) abre num passo só, como
  antes. Nos passos a tabela não é refeita: muda a célula, a linha que sobe e a coluna # (cerimônia inteira com 600
  times no Chrome: as tarefas longas, acima de 50 ms, caíram de 1.454, mediana 152 ms, para 8). Célula resolvida nas
  duas visões que difere só pela ★ (a estrela depende da visão) não é passo: vale o completo desde o início. Testes: `smoke-reveal-model.gjs.sh` (ordem e posições finais = completo, uma foto por time, convidado sem
  posição, contagem pelo congelado, passo único, ★), `smoke-reveal-runs.sh` (a rota: mesma decisão do placar papel a
  papel, regras da sequência, recortes, > 128 KiB, e PONTA A PONTA: os placares do `build.sh` + a rota pelo modelo, sem
  nenhuma célula cair no passo único, também com `PENALTY_VERDICTS` próprio); a tela foi conferida no Chrome e no Firefox (14 e 600 times).
- **Medalhas (15/12/2026; números da mesa do telão)**: ouro, prata e bronze são a ÚLTIMA colocação que recebe cada
  medalha (empate divide: dois em 2º com prata até o 2º levam os dois). Quem não resolveu nada e convidado não levam.
  Os números vêm de dois lugares (`lib/medals.sh`, rota **`/contest/medals`**): o placar **Geral** da mesa do telão
  (`animeitor.json`, o placar de origem `{kind:"view", id:"public"}`, lido CRU — sem placares salvos na mesa = sem
  medalhas, nunca o 1/2/3 da proposta) e, por SEDE, `contests/<c>/site-medals.json` (`{"<sede em minúsculas>":
  {name, ouro, prata, bronze, by, at}}`): a mesa define todas (cartão 🏅 na página do telão, `medals-section.js`) e o
  chefe de sede (`.cstaff`) ajusta a DELE numa caixa da página da revelação, antes do 1º passo — inclusive antes de a
  revelação ser liberada. A sede do chefe vem da sessão (o escopo `region:<nome>` do `staff-filters.json`); escopo que
  não é UMA sede (regex, várias) = revelação sem medalha e nenhuma escrita. Sede sem números = sem medalhas. Toda
  mudança vai ao audit (`site-medals`). É config: a troca de rodada não mexe. **Onde aparece:** (1) na cerimônia, a
  medalha CAI na tela da foto, ao lado da posição, e fica na linha do time (pastilha na coluna #, no lugar do 🏆);
  admin/juiz/telão usam os números do Geral, o chefe os da sede pela posição DENTRO dela, e o `.diretor` (que revela o
  recorte dele) fica sem; a página relê os números a cada 15 s até o 1º passo (a mesa pode mudá-los depois que ela
  abriu; o que o chefe está digitando não é trocado) e a partir dele valem os daquele instante (`setMedals` só
  antes); (2) no placar ao vivo, só no placar FINAL — o servidor diz quando (`final` = acabou para todas as sedes e
  sem congelamento em vigor; a página pergunta depois do fim, no máx. 1×/min, até ser final, sem segurar o poll: a
  resposta chega depois do desenho; o descongelamento vem com uma sequência de quadros e a medalha só entra no ÚLTIMO,
  o placar do servidor) —, no modo ICPC, na classificação oficial (padrão, `geral`, `oficial`; placar paralelo de coorte não),
  nunca para o `.diretor`; com filtro, a medalha segue a posição oficial (o title diz qual). A regra de quem leva é UMA
  função, `medalOf` (`reveal-model.js`), usada pelas duas telas. Fora: o relatório offline. Testes: `smoke-medals.sh`
  (a rota: Geral cru, `final`, sede do chefe, escrita, validação, audit), `smoke-reveal-model.gjs.sh` (empate, convidado,
  a medalha fica, números do início), `smoke-score-medals.gjs.sh` (quando o placar ao vivo mostra); as telas foram
  conferidas no Chrome (14 e 600 times).
- **Modo anônimo** (`SCORE_ANON=1` no conf, ou toggle local): esconde o desempenho individual e
  mostra agregado — participantes, **quartis** por nº de problemas resolvidos, distribuição e
  resolvedores por problema. **Com `SCORE_ANON=1` o corte é da API** (03/10/2026): quem não é da organização
  (o conjunto da estatística: admin, chefe, juiz, `.mon`, `.animeitor`) recebe do `/contest/score` SÓ o agregado
  (`var/placar-anon.json`, `X-MOJ-Anon: 1`; antes do início `var/placar-prestart-anon.json`, só `n`) — nunca o TXT
  com logins e nomes; `SCORE_FULL_USERS`, coorte e `scope=mine` não furam. O `build.sh` gera o agregado do placar
  PÚBLICO (`gen_anon`, mesmo parser do `sc_board_rows`); o `aggregateOf` do `score.js` é o gêmeo p/ o "Anônimo" local
  da organização (`smoke-score-anon.gjs.sh` compara os dois). Fecham junto: relatório publicado e rodada (409
  `score_anon`), site da rodada arquivada (404 fora da organização), classificação pública (vazia) e participação
  virtual (portão `score_anon`). O porteiro espelha (`smoke-porteiro.sh`). Teste: `smoke-score-anon.sh`.
- **Cores dos balões** (`balloons.json`, `GET /contest/balloons`): mapa letra→cor (default ICPC
  A–O). Campo `enableSonic` ativa o **modo secreto do Sonic** (GIFs locais em `/shared/assets/sonic/`).
- **Estatísticas** ricas em `/contest/statistics/` (admin/judge/mon) e similaridade em
  `/contest/jplag/`.
