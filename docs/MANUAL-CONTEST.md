# MOJ: Manual do competidor (contest)

> **Você ORGANIZA a prova?** O guia do organizador (criar e gerenciar contests, web e CLI) é
> outro: [/treino/criar/tutorial.html](/treino/criar/tutorial.html). Este manual aqui é o que
> você distribui aos competidores.

Este manual é para você que vai participar de uma maratona ou prova no MOJ (o juiz online). Aqui você aprende a entrar no contest, enviar suas soluções, ler o placar, tirar dúvidas (clarifications), pedir impressão e usar o backup.

> **Prefere ver as telas?** O **tutorial web com screenshots** (PT/EN/ES) é
> [/contest/ajuda/competidor.html](/contest/ajuda/competidor.html) — a versão curta e ilustrada
> deste manual: a sanfona do problema, o envio, a cor quando você acerta, a notificação de
> clarification e como se lê o placar. Abre pelo botão **📖 Como funciona a prova**, no seu
> cartão no alto da página da prova. Os outros papéis (equipe de sala, telão, juiz) têm o deles
> em [/contest/ajuda/](/contest/ajuda/).

> **Prefere o terminal?** (Em prova com gate de navegador por sede, a CLI só entra **na máquina de
> prova**: ela lê o User-Agent da imagem em `/etc/moj/user-agent` e o manda junto do seu — web e CLI
> na mesma máquina são a mesma sessão-máquina.) Existe a CLI do competidor, **`moj-comp`** — envia soluções, acompanha
> veredictos e placar, e tem o modo emergencial de **queda de Internet** (a submissão fica
> guardada cifrada com o horário e conta certo quando a rede volta). Guia completo:
> [/contest/cli.html](/contest/cli.html).
> **Ela nem sempre está liberada**: se vale ou não naquela prova é decisão da organização do
> evento, e é dela que essa informação vem — não presuma que está ligada.

Se você só quer saber como enviar em cada linguagem e como funciona a entrada e a saída dos programas, veja a página **Ajuda** (`/treino/ajuda/`). Ela abre **de dentro da prova**, pelo link **"📖 Como enviar"** que fica ao lado do seletor de linguagem, na hora do envio.

## 1. Antes de tudo: a inscrição

Boa parte das competições do MOJ usa as **contas do Treino Livre** — você compete com o mesmo
login e a mesma senha que usa para treinar. Nesses contests, **entrar exige inscrição prévia**:
tentar logar sem estar inscrito devolve um recado (*você não está inscrito*, *as inscrições ainda
não abriram* ou *já fecharam*). Quando ainda dá para se inscrever, o recado traz o link da página de inscrição.

A inscrição fica no **site principal**, não no endereço da prova: `/contests/inscricao/?c=<id>`
(o subdomínio do contest não enxerga a sua sessão do treino — é por isso que são endereços
diferentes).

**Individual ou em time.** Você escolhe o modo na inscrição, e essa escolha é **definitiva** para
você: trocar depois é com a organização. Em time:

- alguém **cria** o time e convida os outros pelo login do treino (cada convidado recebe um aviso
  do bot no Telegram, se tiver vinculado);
- o time tem um limite de integrantes (normalmente 3);
- **cada pessoa entra com a própria senha do treino** — a prova é do time, mas o MOJ registra quem
  estava no teclado em cada submissão.

**O que o time (ou você, sozinho) declara**: a universidade (a sigla que aparece no placar), a
bandeira, se vai usar **IA** durante a prova (vira o 🤖 no placar) e, no caso de time, a **foto**
que aparece no telão quando vocês resolvem um problema.

> **Aquecimento também exige inscrição.** Por padrão a inscrição vale para *todas* as rodadas do
> contest, o aquecimento incluso — a janela de inscrição é ancorada na **prova oficial**, então
> ela pode fechar antes de o aquecimento acabar. Não deixe para o último dia.

## 2. Entrar no contest

Você acessa o contest pelo endereço dele: `https://<id>.moj.naquadah.com.br`. Troque `<id>` pelo identificador do seu contest. O link antigo `/contest/?c=<id>` do site principal leva você até esse endereço.

O time só entra pelo endereço do contest. Por outro endereço (o IP do MOJ ou o site principal), o login é recusado e a tela mostra o endereço certo.

Antes de fazer login, você já vê:

- O nome do contest.
- Os horários de **Início** e **Término**.

O que aparece depois disso depende do momento:

| Situação | O que você vê |
|---|---|
| O login ainda não abriu | Uma **contagem regressiva** com "Abertura em HH:MM:SS" (de 24 h para cima, com os dias: "2d 07:04:14"). A página se atualiza sozinha, então, se a organização adiar ou adiantar a abertura, a mudança aparece na hora. |
| O login abriu | Um cartão de login com os campos **Usuário** e **Senha** e o botão **Entrar**. |

O idioma da tela é definido pelo contest e pode estar em português, inglês ou espanhol.

Quando a organização abre o login **antes** do início da prova, você entra e vê a tela "A
competição ainda não começou", com uma contagem regressiva. Não é preciso ficar recarregando:
os problemas aparecem sozinhos quando a prova começar.

> **Numa prova no molde da Maratona SBC / ICPC, você não entra antes do início.** A abertura do
> login é marcada para o minuto do começo: até lá a tela tem contagem regressiva e **nenhum
> formulário**, e isso não é defeito. Também não adianta tentar pelo seu notebook — a prova roda
> na máquina que a organização preparou, e a checagem de navegador recusa as outras. O lugar de
> experimentar tudo é o **aquecimento** (seção 3).

## 3. Página principal (depois de logar)

No topo há uma barra com:

- O nome do contest.
- Uma contagem regressiva: "Termina em: HH:MM:SS" e, quando o tempo acaba, "Competição encerrada". Numa prova de mais de 24 h, ela mostra os dias: "Termina em: 60d 07:04:14".
  O **horário de término vem do servidor**, mas quem faz a contagem é o relógio da sua máquina:
  num computador com a hora errada, a contagem sai errada junto. Quem decide é o servidor —
  submissão que chega depois do fim não conta, diga o que disser a sua tela.
- O botão **Logout**.

Logo abaixo há um menu de navegação com **Contest**, **Score** (placar), **Clarification** e, às vezes, **Backup** e **Impressão**.

Um **aviso** no topo mostra quando há "novas notícias" e "clarifications respondidas". Ele pisca quando existe uma dúvida sua que foi respondida e você ainda não leu.

Se a prova tiver um **aquecimento** (rodada de ensaio antes da prova oficial), uma faixa fixa
avisa no topo: *"🔁 AQUECIMENTO — esta rodada serve para testar o ambiente e a sua conta: o placar
dela NÃO é o da prova"*. Como você **não entra antes de a prova começar**, o aquecimento é a sua
única chance de ver estas telas com calma — e vale usá-lo inteiro:

1. **entre** com a credencial que recebeu (etiqueta que não loga é problema para resolver ali,
   não no minuto 3 da prova);
2. **abra um problema** e veja qual tela você tem: enunciado + editor, enunciado sozinho, ou só
   o tempo-limite (prova que distribui apenas o caderno em PDF);
3. **envie uma solução de propósito** — inclusive uma errada — e acompanhe o veredicto até o fim;
4. **peça uma clarification**, **peça uma impressão** e **guarde um arquivo no backup**;
5. **olhe o placar** e ache a sua linha.

Qualquer coisa estranha, é ali que você avisa o staff.

Quando o aquecimento acaba, a organização coloca a prova
oficial no ar **no mesmo endereço, com o mesmo login**: o placar volta a zero e os problemas
mudam. O placar e as suas submissões do aquecimento continuam disponíveis (link **Rodadas
encerradas** em *Arquivos & Recursos*), quando a organização os publica.

Quando existirem, aparecem também as seções **Informações & Notícias** e **Arquivos & Recursos**.
Em **Arquivos & Recursos** é onde a organização publica os documentos da prova quando quer que
você os tenha em mãos. São até quatro: o **📋 Ambiente de julgamento** (sistema, versões de
compilador, limites, linhas de compilação e execução, veredictos e penalidade), o **📘 Caderno de
problemas**, os **⏱️ Limites de tempo** e o
**📝 Editorial** (as soluções — esse só aparece depois que a prova acaba para *todas* as sedes).

Cada documento é uma linha com o nome à esquerda e os **idiomas como botões**: `PT`, `EN`, `ES`.
O nome não é clicável — clique no idioma que você quer. O caderno e os limites de tempo só abrem
**a partir do início da prova**, mesmo que já apareçam na lista; se a organização não publicou
nada, a seção nem aparece.

### A lista de problemas

A lista de problemas é um acordeão. Cada linha tem:

- Um **triângulo** para abrir e fechar o problema.
- Um **balão** que fica colorido quando você resolve aquele problema.
- O nome curto e o nome completo do problema.
- À direita, os links do enunciado (**Enunciado**, **HTML**, **PDF**), o link **Exemplos** (baixa a
  entrada e a saída de cada exemplo como arquivos, num zip) e um **envio rápido** por arquivo.

Cada bloco de exemplo do enunciado tem um botão **Copiar** no título. Um clique copia o bloco
inteiro, com a quebra de linha final. Na CLI, `moj-comp fetch` grava os exemplos de todos os
problemas na pasta `samples/` do kit.

Ao abrir um problema, a primeira linha é o **tempo-limite**, um chip por linguagem (as mais
lentas ganham mais tempo, medido na máquina do juiz). Depois vem o enunciado e, se a organização
habilitou o editor, ele ao lado — com as opções **Lado a lado**, **Só enunciado** e **Só editor**.

> **Enunciado em mais de um idioma.** Quando a organização oferece o enunciado em outros
> idiomas, aparecem os chips **PT · EN · ES** acima do enunciado. Clique para trocar. A troca
> vale para todos os problemas da prova, e o MOJ lembra a sua escolha. Os links **HTML** e
> **PDF** abrem no idioma escolhido. Um problema sem tradução mostra o português.
O MOJ lembra a sua escolha no próximo problema que você abrir. Abrir um problema não fecha os
outros: dá para deixar dois abertos ao mesmo tempo.

> **Prova só com PDF.** Muita competição entrega apenas o caderno em PDF, sem versão HTML. Ali a
> linha tem só o link **PDF** e a sanfona abre com o **tempo-limite** (e o editor, se houver) e
> mais nada. Não é tela quebrada: o enunciado está no PDF.

> **O editor do navegador nem sempre existe.** Ele é conveniência, não regra, e a organização pode
> desligá-lo — **na Maratona SBC ele fica desligado**. Nesse caso você escreve num editor da
> própria máquina, compila no terminal e envia o arquivo pelo seletor da linha do problema. A
> imagem da prova vem preparada: no **Maratona Linux** há Vim, Emacs, VS Code, CLion e PyCharm,
> com compiladores e depurador prontos. Descubra qual das duas telas você tem **no aquecimento**.

Há dois botões de envio, um para cada caminho:

- **Enviar**, na linha do problema, manda o **arquivo** escolhido ao lado dele.
- **Enviar solução**, embaixo do editor, manda **só o texto do editor**. Um arquivo escolhido na linha não entra.

Para enviar pelo editor:

1. Abra o problema (▼) e escolha a **linguagem**.
2. Digite o código.
3. Clique em **Enviar solução**.

Para enviar um arquivo:

1. Clique em **Escolher arquivo**, na linha do problema.
2. Clique em **Enviar**, ao lado do nome do arquivo.

**O que você vê depois do clique.** Não há janela pop-up. O próprio botão mostra o andamento:

- uma roda com **Enviando…** enquanto o envio vai ao servidor. O botão não aceita outro clique;
- **✓ Enviado**, em verde, por um instante: a submissão chegou;
- ao lado do botão fica a confirmação **✓ Enviado às 14:03:12 — A · C++**, com o link para **Minhas submissões**;
- a submissão aparece na hora na tabela **Minhas submissões**, como pendente. O veredicto chega sozinho.

O envio feito na janela **⧉ Nova janela** do editor também aparece na hora na página do contest.

Depois de enviar um arquivo, o seletor fica vazio. Para mandar de novo, escolha o arquivo outra vez: o MOJ lê
a versão que está no disco agora.

**Mesmo código de novo.** Se o código é igual ao último que você enviou naquele problema, na mesma linguagem,
o primeiro clique não envia. O botão fica laranja e diz **Mesmo código do envio das 14:03 — enviar de novo?**.
Clique de novo em até 5 segundos para enviar assim mesmo — reenviar o mesmo código é permitido. Trocar a
linguagem conta como código novo.

**Envios na fila.** Num contest de **lista**, cada conta tem no máximo **3 envios esperando veredicto**. O 4º
é recusado com o aviso "Você já tem 3 envios esperando o veredicto". Espere sair um resultado e envie de novo.
Num contest com a prioridade **Prova** não há esse limite; a partir do 6º envio esperando veredicto, os seguintes do mesmo time entram
mais atrás na fila de julgamento.

> **O que o MOJ aceita.** A extensão do arquivo tem de ser de uma linguagem que a plataforma
> roda — e, se o problema restringe as linguagens, de uma das permitidas ali. Mandar um binário
> compilado (`.exe`), um PDF ou um `.zip` é recusado **na hora**, com a lista do que aquele
> problema aceita: nenhum juiz do mundo roda um `.exe`, e antes essa submissão entrava na fila e
> ficava pendente para sempre. O tamanho do código é limitado a **1 MB**.
>
> Se a resposta for um erro em vez de "✓ Enviado", **leia a mensagem**: ela diz exatamente o que
> houve. Uma submissão só é aceita quando o servidor confirma — não existe "sumiu no caminho".

## 4. Minhas submissões

A tabela fica no fim da página do contest e também tem uma **página própria**: o botão
**Minhas submissões** na barra abre `/contest/submissions/`, só com a tabela, o filtro por
problema e a ordenação por coluna. A lista se atualiza sozinha enquanto há veredicto pendente.

Logo abaixo da lista de problemas há um filtro por problema e uma tabela com as suas submissões. As colunas são:

| Coluna | O que mostra |
|---|---|
| Tempo | Minutos desde o início do contest. |
| Problema | Qual problema você enviou. |
| Arquivo | O nome do arquivo; o link **cód** baixa o seu fonte. |
| Resultado | O veredicto do julgamento. |
| Data | Quando a submissão foi feita. |
| Log | Aparece quando ver o log está liberado; abre o relatório do julgamento. |

Você vê **sempre o veredicto canônico** (sem o placar embutido), com uma linha de resumo conforme o modo do contest. Enquanto houver alguma submissão pendente, a lista se atualiza sozinha.

Quando a submissão erra em mais de um teste, a organização escolhe qual erro vale. Na maioria dos contests vale o
**1º teste que falhou**: os exemplos do enunciado são julgados primeiro, depois os outros testes. Se o seu programa
erra o exemplo, você recebe o erro do exemplo. Em contests antigos pode valer o **erro mais grave** entre todos os
testes. O caderno de informações da prova diz a regra.

A coluna (ou link) **Log** abre o relatório do julgamento. Em provas no modo **ICPC** o log costuma vir oculto por padrão, para evitar vazamento dos testes, e a organização pode ligar ou desligar essa opção.

## 5. Placar (`/contest/score/?c=<id>`)

> **Antes de a prova começar** o placar é uma **vitrine**: mostra os times inscritos e mais nada —
> sem nenhuma coluna de problema. É de propósito: quantos problemas a prova tem também é surpresa.

O placar se atualiza sozinho e mostra as mudanças **uma por vez**, na ordem em que aconteceram: a
linha de quem subiu desliza até o novo lugar, a célula do acerto brilha e um balão da cor do
problema sobe dela; a tentativa errada pisca em vermelho. O 1º colocado fica com o fundo dourado.
Depois que a prova termina e o placar é descongelado, os medalhistas (pelos números que a organização
definiu) ganham uma medalha de ouro, prata ou bronze na coluna da posição.
Ele tem:

- Uma barra de **filtros**: qual placar (quando a prova tem coortes — *oficial* × *convidados*,
  ou *times* × *individual*), bandeira, universidade, sede e uma **busca** por time, universidade
  ou login. Bandeira, universidade, sede e busca **renumeram o recorte**: o número grande é a posição
  dentro do filtro e o pequeno ao lado, a do placar inteiro; a ★ de primeiro a resolver passa a ser a
  do recorte; e um contador mostra quantas linhas sobraram. Já a escolha do placar traz o placar daquela
  coorte, com a numeração dele.
- Caixas para **desligar a animação** e para o modo **Anônimo** (a prova pode deixá-lo ligado à
  força — aí você não desmarca).

No modo **ICPC**, as colunas são: posição, bandeira, equipe, uma coluna por problema, **Total** e **Penal.** (a soma das penalidades, que é o primeiro desempate). Na célula da equipe pode aparecer 🤖 (o time declarou uso de IA na inscrição). Em cada célula de problema:

| Célula | Significado |
|---|---|
| Em branco | Você não tentou aquele problema. |
| `1/12` na **cor do balão** do problema | Resolvido na 1ª tentativa, no minuto 12 de prova. |
| `2/45` na cor do balão | Resolvido na 2ª tentativa, no minuto 45 — a primeira estava errada. |
| Com **★** e um anel em volta | Você foi o primeiro a resolver aquele problema (o menor minuto entre os times daquele placar). |
| `2/-` em célula laranja | Você tentou e ainda não resolveu. Tentativa nunca ganha a cor do balão. |

A cor de cada coluna é a do balão daquele problema, e a maioria das provas usa a **paleta
oficial do ICPC** na ordem das letras — A branco, B preto, C vermelho, D bordô, E amarelo, F
verde, G azul, H azul-marinho. Uma passada de olho na sua linha já diz quais balões você tem.
Algumas provas preferem mostrar a célula num verde neutro com um pontinho colorido em vez de
pintá-la: é a mesma informação, escolha da organização. Nos dois estilos o A branco e o B preto
ganham um contorno fino — sem ele, célula branca em tabela branca não pareceria nada. No
celular a célula vira ✓/✗ com os números no `title`, pela mesma razão.

No modo **OBI**, cada problema mostra os **pontos** obtidos.

Durante o **congelamento (freeze)**, você vê o placar congelado, igual a todo mundo, e uma faixa
no topo diz **desde quando**. Todos veem a classificação como ela estava naquele minuto, e
ninguém sabe a ordem real até a cerimônia. As suas submissões continuam sendo julgadas
normalmente: o que congela é a **exibição**, não a prova — o AC que você tirar depois do freeze
está na sua lista de submissões e não está na coluna do placar. Continue resolvendo.

No modo **anônimo**, o placar vira uma visão agregada, sem nomes.

Algumas provas têm **times convidados** (extra-oficiais). Se você for um deles, uma faixa avisa no
topo do placar: você aparece nele, mas fora da classificação oficial — a sua linha vem marcada
**convidado** e sem número de posição. O placar que você vê inclui os times oficiais; o placar
deles não inclui os convidados até a organização liberar os resultados.

Se o contest for secreto e você não estiver logado, é preciso entrar para conseguir ver o placar.

## 6. Clarifications (`/contest/clarification/?c=<id>`)

> **Só durante a prova.** Antes do início e depois do fim, o MOJ não aceita perguntas de time. A
> API responde "A competição ainda não começou" ou "A competição já terminou". Uma sede com o
> tempo prorrogado continua perguntando até o fim dela.

Uma clarification é uma pergunta aos juízes sobre um problema. Você precisa estar logado.

Para fazer uma pergunta:

1. Escolha o **problema**. Para uma dúvida geral, escolha **Geral**.
2. Escreva a pergunta. Seja específico. *"No B, o labirinto pode ter mais de uma saída?"* tem
   resposta. *"Não entendi o B"* não tem.
3. Clique em **Enviar pergunta**.

Quebras de linha na pergunta e na resposta são preservadas.

Os juízes não veem quem perguntou. O juiz-chefe e o administrador veem o seu login e o seu nome.
O relatório público da prova não mostra quem perguntou.

A página tem duas seções:

- **Suas perguntas**. Cada pergunta mostra **P:** (pergunta) e **R:** (resposta). Uma pergunta
  sem resposta fica no topo.
- **Respostas públicas e avisos**. Aqui ficam os **avisos oficiais** da organização e as
  respostas públicas de perguntas de outros times. Quando uma dúvida serve à sala inteira, o juiz
  publica a resposta para todos. Por isso a lista tem respostas que você não pediu.

A página atualiza sozinha a cada 30 segundos. Você pode filtrar por problema.

O aviso no topo da página principal sinaliza quando uma dúvida sua foi respondida.

## 7. Impressão (`/contest/print/?c=<id>`)

A impressão aparece só quando existe equipe de impressão e a organização habilitou o recurso.

Para pedir uma impressão:

1. Escolha um **arquivo** (PDF, imagem, texto ou código, até 10 MB).
2. Clique em **Pedir impressão**.

Sai uma folha de rosto com o nome do seu time e um número de conferência. A equipe da sua sede imprime e **entrega em mãos**.

Código-fonte sai em **fonte monoespaçada, com a sua indentação e as linhas numeradas**, e **cada
página repete o login do seu time** e o nome do arquivo — uma folha que se solta do bolo ainda
acha o caminho de volta até a sua mesa.

Em **Meus pedidos** você acompanha o status de cada pedido: pendente, processada ou entregue.

## 8. Backup (`/contest/backup/?c=<id>`)

> **Gravar só durante a prova.** Antes do início e depois do fim, o MOJ não guarda arquivo novo.
> Você continua vendo, baixando e apagando os arquivos que já guardou.

O backup é um espaço privado para você guardar versões das suas soluções.

- **Não conta como submissão**. Só você e a organização do contest veem o que está lá.
- Você envia um arquivo (até 10 MB) e pode baixar ou apagar quando quiser.
- Junto com o arquivo, você pode escrever uma **observação** de uma linha (até 120 caracteres),
  como a mensagem de um commit: "versão com BIT, passou nos exemplos". Na lista, a observação
  vem em destaque e o nome do arquivo, o tamanho e a hora vão embaixo: é ela que separa as várias
  versões de `A.cpp`. A observação não muda depois do envio; para trocá-la, envie de novo.
- Pelo terminal, use a CLI: `moj-comp backup put A.cpp -m "versão com BIT"` guarda, `moj-comp backup ls`
  lista, e `get`/`rm` baixam e apagam. O guia está em `/contest/cli.html`.
- **Não é automático**: o que você não subir, não está guardado. É a gaveta para a versão que
  estava funcionando antes de você reescrever tudo, e para a máquina que resolve morrer no
  minuto 150. Quem baixa de volta a solução **enviada** é o link `cód` da lista de submissões —
  são coisas diferentes.

O backup aparece a menos que a organização o desligue.

## Para saber mais

Como enviar em cada linguagem e como funciona a entrada e a saída dos programas estão na página **Ajuda** (`/treino/ajuda/`), que abre de dentro da prova pelo link "📖 Como enviar", ao lado do seletor de linguagem.
