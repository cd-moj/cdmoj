# MOJ: Manual do telão (`.animeitor`)

Este é o manual de quem **opera o telão** de uma competição no MOJ: o placar no projetor, as
fotos e músicas que animam a virada, e a cerimônia de revelação.

> **Tutorial web com screenshots** (PT/EN/ES): `/contest/ajuda/animeitor.html` — abre pelo botão
> **📖 Como funciona este papel** na própria tela do telão.
> **Documento técnico**: a integração pela API do Animeitor em [ANIMEITOR.md](ANIMEITOR.md); o pacote
> legado (formato BOCA) em [WEBCAST.md](WEBCAST.md).

## Como o papel funciona

O papel vem do **sufixo do login**: uma conta terminada em `.animeitor` é a mesa do telão. Ela é
criada pelo administrador (painel **Pessoas › Contas**); ninguém vira `.animeitor` por
auto-cadastro.

A conta existe para alimentar o telão com três coisas: o **placar** (o MOJ o envia ao Animeitor pela
API — seção 📡 abaixo), as **fotos** dos times e as **músicas** dos times. Ela fica **fora** do placar, da lista de times,
das estatísticas, dos balões e das etiquetas — não é um competidor.

O **administrador entra na mesma tela com os mesmos poderes**, pelo cartão *🎥 Telão* da Central
do painel ou pelo link em *Evento › Times*. Em contest com usuários compartilhados (`USERS_FROM`),
essa é a **única** porta para subir foto/música.

## Abas que você vê

| Aba | Para que serve |
|---|---|
| **Score** | O placar, **sempre descongelado** — inclusive antes de a prova começar. É o sentido do papel: quem anima a virada precisa ver a classificação real. |
| **Animeitor** | A sua mesa: 📡 o envio ao Animeitor (placares, sedes, alimentador, conferência, reveleitor), fotos e músicas dos times e, dobradas, as chaves de streaming legadas. |
| **Estatísticas** | Números da prova (submissões por problema, linguagens, linha do tempo) — bom material de intervalo. |
| **Revelação** | A cerimônia **experimental do MOJ** (ver o aviso abaixo). Disponível a **qualquer** momento para você, para ensaiar antes da plateia chegar. |
| **Logout** | Encerra a sessão. |

## ⚠ A cerimônia oficial é o Animeitor, não a página do MOJ

A página `/contest/score/reveal.html` (botão **Revelação**) é **EXPERIMENTAL**: serve para
ensaio, para uma sede pequena, ou como plano B se não der para montar o Animeitor. A cerimônia
oficial de um evento é conduzida pelo **Animeitor, de Emílio Wuerges** — o sistema que este papel
inteiro existe para alimentar.

A página do MOJ revela um envio por Espaço e, quando a posição de um time fixa, abre a foto dele em tela cheia tocando
a música dele — as mesmas **fotos e músicas** que você sobe aqui (sem foto, o brasão da instituição; sem música, a
padrão). O passo a passo está no `MANUAL-STAFF.md`, «Revelação por sede».

O fluxo oficial é a seção **📡 Animeitor (telão)** da sua mesa: o MOJ **empurra** o evento, os placares, as
submissões e o relógio ao servidor do Animeitor, e a revelação de cada sede sai de lá. O Animeitor anima a
virada e segura o congelamento até a hora da revelação.

## 📡 Animeitor pela API (o jeito atual)

1. **Conexão.** O MOJ já tem uma **chave própria no Animeitor** (a *chave do MOJ*): a tela diz "Chave do MOJ —
   não há nada a configurar". Ela nunca aparece na tela. Se o seu evento usa outro servidor do Animeitor, ou se
   você recebeu uma chave sua, abra "usar uma chave própria" e grave usuário e token — a sua vence a do MOJ, e
   "apagar e usar a chave do MOJ" volta atrás. A chave do MOJ só vale no servidor padrão.
2. **URL pública do MOJ.** É de onde o telão busca a foto e a música de cada time; confira.
3. **Placares e sedes.** O MOJ propõe o geral, um por coorte e um por país, com as sedes; ajuste nomes e
   medalhas e salve. O placar geral sempre traz a sede **"Geral"**, com todos os times: é ela que dá o link do
   **resultado geral** (sem sede não há link de revelação). Se ela sumiu de uma configuração salva, use
   **+ sede Geral (todos os times)** no placar. O link dela é só seu e do admin: nenhum chefe de sede o recebe.
   As medalhas do placar geral valem também no MOJ: na revelação da organização e no placar final (ver
   «🏅 Medalhas na revelação do MOJ»).
   A Central do admin avisa quando o placar geral está sem ela ou quando uma sede ficou sem times.
   Como configurar cada campo, e o que fazer se as sedes não foram cadastradas: seção seguinte.
4. **📡 publicar no telão** e **▶ ligar o alimentador** (relógio a cada segundo e submissões a cada 2 s). O nome
   do evento é o id do contest; um nome que já é de outro contest do MOJ é recusado. Com a chave do MOJ,
   o evento novo começa com `moj-` (`moj-<contest>`): é uma regra do Animeitor para a chave compartilhada, e o
   MOJ põe o prefixo sozinho — inclusive no nome que você digitar. Com uma chave sua, o nome é livre. Um evento
   já criado segue com o nome dele (os links de revelação continuam valendo).
5. **Conferência.** O MOJ pergunta ao Animeitor, sede a sede, se ele tem **todas** as submissões, com a resposta
   certa — sozinho, a cada 5 minutos durante a prova e, depois do fim, até a **conferência final**. O que faltar
   ou divergir é reenviado sozinho. A linha "Conferência" do estado diz o último resultado; **🔎 conferir agora**
   confere na hora. "✓ VALIDADO" = a prova acabou para todas as sedes, nada está em julgamento e o Animeitor
   tem tudo. Runs de times fora de qualquer sede não entram na conferência (a tela diz quantas).
6. **🎬 Liberar os links de revelação para as sedes.** Antes de liberar, a mesa confere e mostra o resultado na
   pergunta. Cada chefe de sede (e cada staff) passa a ver o link da sede dele, **com o selo da conferência**
   ("✓ Validado", "Conferido" ou "⚠"). O link mostra as respostas depois do congelamento: trate como senha.
   **Antes de liberar**, "mostrar os links do telão" já lista todos os links para você, com **abrir**, **copiar**
   e a coluna **Recebe quando liberar** (qual chefe de sede ou staff vai receber cada um). Use para conferir os
   placares e as sedes sem entregar nada às sedes. Quem vê os links fica registrado.
   O mesmo botão libera também a **Revelação** embutida do MOJ (`/contest/score/reveal.html`) para os chefes de
   sede: com o evento publicado no Animeitor, ela só abre para eles depois desta liberação (e do fim da prova
   para todas as sedes). **recolher os links das sedes** fecha as duas de novo.

## 🏟️ Placares e sedes: como configurar

O Animeitor organiza tudo em três níveis:

| Nível | O que é | O que aparece |
|---|---|---|
| **Evento** | o contest do MOJ inteiro: todas as submissões | — |
| **Placar** (no Animeitor, *contest*) | uma parte dos times (o geral, oficiais × convidados, um país) | um **link de placar** próprio, com a **sua** classificação |
| **Sede** | uma subdivisão de **um** placar | as sedes aparecem **juntas** no link do placar, na mesma classificação; e cada sede tem o **seu link de revelação** |

O chefe de cada sede recebe o link de revelação dela para a cerimônia local. A revelação é sempre por sede:
placar sem sede não tem link de revelação.

**Como escolher.** Quer os grupos de times **juntos** no telão, numa classificação só, mas com revelação separada
por grupo? **Sedes no mesmo placar** (a receita "Uma sala só, com categorias", abaixo). Quer
classificações **independentes**, cada uma no seu link e sem aparecer junto das outras? **Placares
separados**: em geral uma coorte, ou **+ placar manual** com a regex de login dos times; cada placar precisa de
pelo menos uma sede (+ sede) para ter link de revelação. Na dúvida, use sedes: é o caso comum e o MOJ monta
sozinho.

### Os dois regex: os dois são sobre o LOGIN dos times

Na tabela "Placares e sedes" há um campo de regex no **placar** (coluna "Times (regex de login)") e um em
**cada sede** (dentro de "N sedes"). Não existe regex "do nome da sede": **os dois casam o login do time**.

- O do **placar** diz quais times aparecem naquele placar.
- O da **sede** diz quais times do placar pertencem àquela sede.
- **Uma regex por linha.** O time entra se o login casa com **qualquer** linha.
- Sem âncora, a regex casa em qualquer parte do login. Use `^` para "começa com": `^teamdf` pega
  `teamdf01`, `teamdf02`…, mas não `teambrdf01`.
- O Animeitor **diferencia maiúsculas**. Os logins do MOJ costumam ser minúsculos; escreva a regex assim.

| Quero | Regex (uma por linha) |
|---|---|
| todos os times | `.*` |
| logins que começam com `teamdf` | `^teamdf` |
| duas faixas de login na mesma sede | `^teamdf` e, na linha de baixo, `^teamgo` |
| times escolhidos um a um | `^(time-azul\|time-verde\|time-rosa)$` |

### "Automático": o MOJ preenche

Com **automático** marcado (o padrão), o campo fica escondido e o MOJ o preenche a cada publicação: a regex que
já existe naquele recorte, ou a lista exata dos logins. Time novo entra sozinho na próxima publicação. Desmarque
só para escrever à mão; ao desmarcar, a caixa já vem com o que o MOJ usaria.

As sedes propostas vêm de **Evento › Sedes & escolas** (o módulo `sedes`, configurado pelo admin):

- cada **sede** cadastrada lá vira uma sede do placar **Geral**;
- cada **grupo/país** com sedes abaixo vira um placar próprio, com as sedes dele;
- sem nenhuma sede cadastrada (prova de uma sede só), o Geral leva apenas a sede **"Geral"**, com todos os times.

A sede que veio de lá é a mesma sede do resto do MOJ: o filtro do placar, as etiquetas e o **escopo do staff**
(`region:<nome>`). Por isso o link de revelação dela chega sozinho ao chefe daquela sede.

### Uma sala só, com categorias (turmas, divisões)

No MOJ, **sede é um grupo de times**, não precisa ser um lugar. Para separar as categorias no telão, cadastre
**cada categoria como uma sede**. Tudo o mais sai sozinho:

1. Em **Evento › Sedes & escolas**, modo **Simples**: uma sede por placar que você quer. Ex.: "Iniciante", com
   "logins que começam com" `ini`, e "Avançado", com `avc`. Se os logins não seguem um padrão, cole a lista de
   logins e escolha a sede deles.
2. Em **Operação › Staff › Escopo das contas de papel**, quem vai conduzir a cerimônia ganha **uma linha por
   sede**: `region:Iniciante` e, na linha de baixo, `region:Avançado`. Escopo vazio ou de grupo não entrega link
   nenhum: tem de ser uma linha por sede.
3. Na sua mesa, em "Placares e sedes": a proposta já traz o placar Geral com as sedes "Iniciante" e "Avançado"
   (e a "Geral", com todos). Se você já tinha salvo os placares antes, clique **voltar à proposta**. Depois,
   **salvar placares** e **📡 publicar no telão**.
4. No link do placar, as categorias aparecem **juntas**, numa classificação só. Na cerimônia, **cada categoria é
   revelada à parte**, pelo link de revelação da sede dela. Ao **liberar os links**, o chefe recebe os dois.
   Confira antes na coluna **Recebe quando liberar**. Se a ideia é cada categoria ter a sua classificação, sem
   aparecer junto da outra, o caminho é o de placares separados (acima, em "Como escolher").

O que vem junto, porque é a mesma sede em todo o MOJ: o placar ao vivo filtra por categoria, a fila do staff e as
etiquetas separam por categoria, a estrela de "primeiro da sede" no balão passa a ser o primeiro da categoria, e a
estatística mostra cada uma. As **coortes** também dão um placar por coorte, mas são para separar oficiais de
convidados; no telão o placar de coorte não traz sede e, sem sede, não tem link de revelação. Para categorias, use
sedes.

### Esqueceram de cadastrar as sedes? Dois caminhos

**Caminho 1 (recomendado): cadastrar no MOJ.** Peça ao admin (ou faça, se for o admin) em **Evento › Sedes &
escolas**. O modo **Simples** basta: o nome de cada sede e "logins que começam com" (vírgula separa). A prévia
mostra quantos times cada sede pegou e quem ficou sem sede. Depois, na sua mesa:

1. Em "Placares e sedes", clique **voltar à proposta**. A tabela é refeita com as sedes novas. Atenção: isso
   descarta os ajustes que você salvou (nomes, medalhas); refaça-os.
2. **salvar placares** e **📡 publicar no telão**.
3. Confira os chefes de sede: em **Operação › Staff › Escopo das contas de papel**, cada chefe tem de ter
   `region:<nome da sede>`, uma linha por sede (escopo vazio ou de grupo não entrega link). Em "mostrar os links
   do telão", a coluna **Recebe quando liberar** mostra quem vai receber cada link.

Se não quiser perder os ajustes salvos, não use "voltar à proposta": acrescente as sedes à mão pelo caminho 2,
com **exatamente o nome cadastrado** em Evento › Sedes e a mesma regra de login. A diferença é que a sede feita
à mão não acompanha a de lá: se a regra mudar depois, mude também aqui.

**Caminho 2: só no telão (sem mexer nas sedes do MOJ).** Para quando não dá para cadastrar as sedes a tempo:

1. Em "Placares e sedes", abra **N sedes** do placar (normalmente o "Geral").
2. Clique **+ sede**. Dê o **nome** da sede.
3. Na caixa da sede, escreva a regex de login dos times dela, uma por linha. Ex.: `^teamdf`.
4. Repita para cada sede. Mantenha a sede **"Geral"** (todos os times): ela dá o resultado geral.
5. **salvar placares** e **📡 publicar no telão**.
6. Para o chefe receber o link: o escopo dele, em **Operação › Staff › Escopo das contas de papel**, tem de ser
   `region:<o mesmo nome que você deu à sede>`, letra por letra (maiúsculas não importam). Sem isso, o link
   da sede fica só com você e o admin, e é preciso entregá-lo à mão. Confira na coluna **Recebe quando liberar**.

Limite do caminho 2: a sede existe **só no telão**. O placar do MOJ, as etiquetas, a estatística e o escopo por
regex do staff não a conhecem. A sede manual também não acompanha time novo: se entrar um time depois, ele só
aparece nela se a regex já o pegar.

### Conferir antes da prova

- **"mostrar os links do telão"** lista cada link, com **abrir** e a coluna **Recebe quando liberar**. Abra o de
  cada sede e confira se estão os times certos.
- A **Central** do admin avisa quando uma sede ficou sem times (regex que não casa ninguém) ou quando o placar
  geral está sem a sede "Geral".
- Time que nenhuma regex de sede pega continua no resultado geral (a sede "Geral" tem todos), mas não aparece
  na revelação de sede nenhuma. Por isso confira sede a sede.

## 🏅 Medalhas na revelação do MOJ

A página de revelação do MOJ entrega medalhas: quando a posição de um time fixa, a medalha cai na tela da foto e fica
na linha dele. Cada número é a **última colocação** que recebe a medalha (ouro até o 1º, prata até o 2º, bronze até o
4º…); empate divide, e time que não resolveu nada não leva.

- **Placar geral** (a revelação da organização e o placar ao vivo depois do fim): os números de ouro, prata e bronze
  do placar geral em «Placares e sedes». Sem placares salvos, não há medalhas.
- **Por sede**: o cartão **🏅 Medalhas da revelação por sede** lista as sedes, os times e os chefes de cada uma. Defina
  os números de cada sede e salve; **limpar** deixa a sede sem medalhas. A posição é a de dentro da sede. O chefe da
  sede pode ajustar os números dela na página da revelação, antes de começar; a coluna **Alterado por** mostra quem
  mexeu por último, e tudo fica no registro de auditoria.
- Chefe cujo escopo não é **uma** sede (regex, várias sedes) aparece num aviso embaixo da tabela: a revelação dele
  sai sem medalhas.

No placar ao vivo as medalhas só aparecem no placar **final**: depois que a prova acabou para todas as sedes e o
placar foi descongelado.

## 🎥 Chaves de streaming (legado)

O pacote no formato do BOCA, que o Animeitor antigo buscava por chave, continua na mesa, dobrado.

Cada chave vira uma **URL** que o sistema Animeitor (ou outro exibidor compatível) busca em laço e
recebe o pacote do placar. Cada chave declara **qual** placar serve: o geral, ou o de uma coorte
específica quando a prova tem times convidados.

1. Escolha o placar, dê um apelido à chave (`telão principal`, `transmissão YouTube`) e crie.
2. **copiar** põe a URL na área de transferência; **testar** abre para conferir que o pacote vem.
3. A tabela mostra **quantas buscas** a chave recebeu e o **último acesso com IP** — é assim que
   você sabe que o projetor está mesmo conectado.

> ⚠ **A chave abre o placar DESCONGELADO, sem login.** Quem tem a URL vê a classificação real
> durante a prova. Trate como senha: uma chave por tela e **revogue todas depois do evento**.
> Revogar é imediato (a chave passa a responder 404, e a tentativa fica registrada).

## 📷 Fotos e ♪ músicas dos times

Cada time pode ter uma **foto** (aparece quando ele resolve) e um **mp3** (toca nessa hora). A
galeria abre no filtro **⚠ Pendências** — exatamente quem ainda está sem foto ou sem música.

- **Enviar em lote** é o caminho rápido: arraste dezenas de arquivos; o **nome do arquivo é o
  login** do time (`time-alfa.jpg`, `time-alfa.mp3`). Fotos e músicas podem ir juntas.
- O lote aceita também **pacotes `.zip`** com as fotos e as músicas, em qualquer pasta dentro do zip.
  O navegador abre o pacote, e nada sobe sem a sua confirmação. Antes de enviar, a tela mostra uma
  **conferência**: cada arquivo, o time que ele achou pelo nome, se é novo ou se troca o atual, e o que
  fica de fora (nome sem time, arquivo que não é foto nem MP3, o mesmo time repetido — vale o último).
  Confira e clique em **Enviar**. O zip não pode ter senha, e cada arquivo vai até 20 MB.
- A **foto** é convertida e redimensionada pelo servidor (webp + miniatura). A **música** vai como
  veio e precisa ser **mp3 de verdade** (até 15 MB) — o servidor confere o arquivo, não a extensão.
- **Baixar pacote (.zip)**: tudo num arquivo (fotos, músicas e um CSV dos times) — é o que se passa
  para quem opera o exibidor.
- Os **chefes de sede** (`.cstaff`) sobem as fotos **da sede deles**. Numa prova com várias sedes,
  deixe-os recolher localmente e você só confere a lista de pendências.
- A sede de cada chefe de sede é o filtro dele em **Operação › Staff**. Sem filtro definido, o chefe
  de sede não troca a foto nem a música de nenhum time.

### A foto/música PADRÃO

Time sem foto não quebra o espetáculo: o MOJ responde com o **padrão do contest** (e o mesmo para a
música). O cartão no topo da galeria troca esse padrão — uma imagem com a identidade do evento, uma
vinheta — ou volta ao padrão de fábrica do MOJ. **Só você e o administrador** trocam o padrão.

No pacote `.zip`, a foto padrão é copiada por time (é pequena) e a música padrão vai **uma vez** na
raiz (megabytes × mil times, não).

### Em contest 🕵️ SUPER SECRETO

A galeria funciona igual: fotos e músicas continuam visíveis para quem está logado no contest
(telão, sede, administrador) — o MOJ as busca com a **sua sessão**, e quem não está logado não vê
nem ouve nada, que é o ponto do modo secreto. A única diferença que se nota é no ♪: a faixa é
baixada inteira antes de tocar (o botão mostra **⏳**), então uma música grande demora alguns
segundos para começar. Se você opera o telão nesse modo, aperte ♪ uma vez em cada faixa antes da
prova — a segunda vez toca na hora.

> Se as fotos aparecerem em branco num contest secreto, o servidor está atualizado mas o
> navegador está com a versão antiga da página em cache: recarregue com Ctrl+Shift+R.

## Ensaio geral: a véspera e o aquecimento

Muita prova roda um **aquecimento** antes da prova oficial — mesma sala, mesmas contas, mesmo
endereço. É o ensaio geral da sala e, portanto, do telão: o placar se enche de submissões de
verdade, então é a hora de apontar o projetor, rodar a chave de webcast no Animeitor **para
valer** e ver as fotos e as músicas subirem na parede. Telão testado só com placar vazio é telão
não testado.

> Nada do que você montar se perde na promoção para a prova oficial: **chaves, fotos, músicas e
> os padrões** são configuração do contest, não dado da rodada. O que é arquivado é a rodada — o
> placar e as submissões dela, que continuam acessíveis como rodada encerrada.

A lista da véspera, em ordem:

1. Confira a **conexão** (chave do MOJ ou a sua), **publique** e ligue o **alimentador**; abra o link público de
   cada placar na máquina que vai projetar.
2. Abra a galeria em **⚠ Pendências** e persiga as fotos que faltam (peça aos chefes de sede).
3. Defina a **foto e a música padrão** com a identidade do evento.
4. Baixe o **.zip** e guarde na máquina do espetáculo como plano B.
5. **Ensaie** a página de revelação e teste o som no áudio da sala.
6. Durante o **aquecimento**: ponha a tela de verdade na parede e veja-a encher — fotos, música, placar e a linha
   **Conferência** batendo.
7. Na hora da cerimônia: espere o **✓ VALIDADO** e **libere os links de revelação** para as sedes.
8. Se usou chaves de streaming legadas: **revogue todas** depois do evento.

## O que o `.animeitor` NÃO faz

| Tentativa | Resposta |
|---|---|
| Enviar solução / ver enunciado | Recusado (a conta não compete) |
| Fila de impressão, balões, arquivo do competidor | Recusado (é da `.staff`) |
| Etiquetas de credenciais (senhas) | Recusado (é da `.cstaff`) |
| Responder clarification / publicar notícia | Recusado |
| Foto ou música de conta de PAPEL (staff, juiz…) | Recusado — papéis não são times |
| Qualquer tela de administração | Recusado |

> ⚠ **Duas assimetrias que surpreendem**: diferente da equipe de sala, o `.animeitor` **não** vê
> documento da prova antes do início e **não** vê rodada arquivada que não foi publicada. Se
> precisar do caderno para preparar a tela, peça ao administrador para publicar.

## Tabela-resumo: telão × sede

| Ação | `.animeitor` | `.cstaff` (sede) | `.staff` (sala) |
|---|:---:|:---:|:---:|
| Ver a galeria de fotos/músicas | Todos os times | Só a sede | Só a sede |
| Enviar/trocar/remover foto e música | Sim | Sim (só a sede) | **Não** |
| Baixar o pacote `.zip` | Completo | Recortado na sede | **Não** |
| Trocar a foto/música **padrão** do contest | **Sim** | Não | Não |
| Publicar no Animeitor, alimentador, **conferência** | **Sim** | Não | Não |
| Liberar os links de revelação | **Sim** | Recebe o da sede, com o selo da conferência | Idem |
| Medalhas da revelação do MOJ | **Sim** (todas as sedes) | Ajusta a da sede, na página da revelação | Não |
| Ver/criar/revogar **chaves de webcast** (legado) | **Sim** | Não | Não |
| Placar | Sempre descongelado | Congelado | Congelado |
| Estatísticas | Sim | Não | Não |

**`.foto` e `.musica`** (papéis com escopo, 09/11/2026): entram nesta mesma página e veem a galeria **só do seu
escopo** (Operação › Staff). O `.foto` só envia, troca ou remove **fotos**; o `.musica`, só **músicas** — o botão do
outro tipo nem aparece, e o lote recusa o que a conta não envia. Sem escopo definido, eles não veem nenhum time.
Não trocam o padrão do contest, não publicam no Animeitor e não veem as chaves do webcast.

## Ponteiros

- **[ANIMEITOR.md](ANIMEITOR.md)**: a integração pela API (chave do MOJ, placares/sedes, alimentador,
  conferência, reveleitor) e as decisões técnicas.
- **[WEBCAST.md](WEBCAST.md)**: o protocolo do pacote legado (formato do BOCA).
- **[MANUAL-STAFF.md](MANUAL-STAFF.md)**: a equipe de sala e o chefe de sede — quem divide a tela
  do telão com você.
- **[MANUAL-ADMIN.md](MANUAL-ADMIN.md)**: o organizador — quem cria a sua conta e publica os
  documentos.
