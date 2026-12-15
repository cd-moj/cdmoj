# MOJ: Manual da equipe de sala (.staff e .cstaff)

Este manual é para você que faz parte da equipe de sala de um contest no MOJ (o juiz online). Ele cobre dois papéis: **.staff** (equipe de sala) e **.cstaff** (chefe de staff de uma sede). O foco é a interface web.

Se você quer a visão de quem compete, veja o `MANUAL-CONTEST.md`.

## Como o papel funciona

No MOJ o seu papel vem do **sufixo do login**:

- Uma conta que termina em `.staff` é equipe de sala.
- Uma conta que termina em `.cstaff` é chefe de staff de uma sede.

Você entra no contest como qualquer pessoa (usuário e senha) e o sistema já mostra as telas do seu papel. Você não precisa fazer nada de especial: basta usar as credenciais que a organização te entregou.

Uma diferença importante entre os dois papéis: a `.staff` **executa** as tarefas da fila (pega, imprime, entrega), enquanto a `.cstaff` **acompanha** a fila em modo somente leitura e tem acesso às etiquetas com senha. A ideia central da `.cstaff` é: **vê, mas não executa as ações da fila.**

---

## Parte 1: `.staff` (equipe de sala)

Você é a pessoa que fica na sala cuidando das impressões e dos balões. Você não é competidor: não envia código e não vê clarifications.

### Abas que você vê

| Aba | Para que serve |
|---|---|
| **Score** | O placar (a versão congelada, como um usuário comum). |
| **Impressão** | A fila de impressão e balões da sua sede. É a sua tela principal. |
| **Animeitor** | A mesa do telão em modo **somente leitura**: as fotos e músicas dos times da sua sede. Você olha e escuta; não envia, não troca, não baixa o pacote. |
| **Documentos** | Os documentos que a organização publicou (info sheet, caderno da prova, folha de time limits) para você baixar e imprimir. |
| **Rodadas** | O placar e as submissões das rodadas encerradas (o aquecimento, por exemplo). |
| **Logout** | Encerra a sua sessão. |

### A fila de impressão (`/contest/staff/`)

> **Entre pela máquina que tem a impressora da sala instalada e funcionando.** Quem imprime é a sua
> máquina, pelo seu navegador — o servidor só monta o PDF. Numa prova em que os times rodam uma
> imagem fechada, essa imagem é a máquina dos times: a sua é um desktop comum (Windows, macOS ou um
> Linux qualquer), com a impressora configurada. O `.cstaff`, que só acompanha, entra de qualquer
> máquina.

A tela de impressão é uma tabela com **duas coisas na mesma fila**:

1. **Pedidos de impressão** dos times: um arquivo enviado pelo time, já montado com uma folha de rosto.
2. **Balões**: tarefas **automáticas**, criadas no primeiro Accepted de cada dupla (time, problema). O balão mostra a **cor** daquele problema, para você levar o balão certo até a mesa do time.

> **Durante o congelamento do placar (freeze) não entra balão novo — e isso não é defeito.** Um balão
> atravessando a sala conta à plateia exatamente o que o freeze existe para esconder: quem acabou de
> resolver. Então acerto feito com o placar congelado **não vira tarefa** e **não é entregue depois**;
> a tarefa simplesmente não existe. Se a organização preferir o clássico (balão andando durante o
> freeze), o `.admin` liga isso em **Central › Regras** — e aí eles aparecem normalmente. A página de
> **Impressão** avisa a hora do congelamento numa faixa 🧊 (antes e durante), para ninguém achar que a fila travou.
>
> **Pedido de impressão não muda**: o time continua imprimindo a qualquer momento, freeze ou não.

> **Balão esperando o 1º da sede ⏳.** Quando um time resolve um problema, o MOJ precisa saber se ele
> foi o **primeiro da sua sede** naquele problema (o balão sai com a estrela ★ "first to solve"). Se outro
> time da sede enviou antes e essa submissão ainda não tem veredicto (está sendo julgada ou revisada
> pelos juízes), **todos os balões daquele problema na sede esperam** por ela. A página de **Impressão**
> mostra uma faixa ⏳ com quantos balões esperam e de quais problemas. Eles saem sozinhos, com a estrela
> certa, assim que a submissão for julgada. Se a espera demorar, avise o `.admin`: ele pode liberar os
> balões, e aí eles saem sem a estrela.

Você só vê a fila da **sua sede**. Pedidos e balões de outras sedes não aparecem para você.

### Como tratar uma tarefa

Cada botão é uma etapa do processo. O fluxo normal é: **Pegar**, depois **🖨️ Imprimir** (ou
**Abrir PDF**), e por fim **✅ Entregue**. O idioma da tela é o do contest: numa prova em inglês
esses mesmos botões aparecem como *Claim*, *🖨️ Print*, *Open PDF* e *✅ Delivered* — é o que você
vê nas telas do [tutorial ilustrado](/contest/ajuda/staff.html).

| Botão | O que faz |
|---|---|
| **Pegar** | Reserva a tarefa para você. Se outra pessoa já pegou, aparece um aviso. |
| **🖨️ Imprimir** | Abre o PDF combinado, chama a impressão e marca a tarefa como processada. |
| **Abrir PDF** | Só abre o PDF, sem imprimir. |
| **✅ Entregue** | Marca que você entregou o material em mãos ao time. |

#### O que sai na impressora

Primeiro a **folha de rosto**, depois o documento. Na folha de rosto, o **login do time é o maior texto**: é por ele
que você acha o time na sala. Embaixo vêm o nome do time, a universidade e a sede, o nº de páginas e a linha para
assinar. O **número da tarefa** fica pequeno no canto de cima: serve só para conferir com o sistema. A folha do
balão segue o mesmo molde: login no topo, depois o problema e a cor do balão. Código-fonte sai em **fonte monoespaçada, com a
indentação original e as linhas numeradas** — dá para apontar o dedo e dizer "linha 42".

**Cada página de código se identifica sozinha**, em cima e embaixo: no alto, a data e o nome do
arquivo; no rodapé, o **login do time**, o arquivo e o número da tarefa. Numa mesa com trinta
impressões empilhadas, uma folha que se solta da capa continua dizendo de quem é.

#### Modo automático

Há uma **caixa de seleção** de modo automático, e a sua escolha fica guardada. Com o modo automático ligado e a aba aberta, cada nova tarefa é **pega, impressa e marcada** sozinha, sem você clicar.

Para que a janela de impressão do navegador não apareça a cada tarefa, rode o navegador em **modo quiosque**. No Chrome/Chromium, use a opção `--kiosk-printing`.

#### Teste de impressora

Antes da prova, meça as impressoras com tarefas de teste. A caixa **🧪 Teste de impressora** fica embaixo da fila.

1. Deixe cada estação da sede com a página da fila aberta e o **modo automático** ligado.
2. Abra a caixa e escolha a quantidade (até 200), o tipo (impressão, balão ou misto) e as páginas por impressão.
3. Clique em **🧪 Gerar**. As tarefas vão para a fila da **sua sede**, e as estações dividem o lote como na prova.
4. Leia o resumo: tarefas impressas por minuto no total e por estação, e o maior intervalo entre duas impressões.
5. Clique em **🧹 Apagar testes** no fim.

- A folha de teste sai com a faixa **TESTE — NÃO ENTREGAR** e a numeração própria (T1, T2…). Não entregue essa folha.
- A numeração da prova não muda, e o teste não entra no relatório da prova.
- O tempo inclui a geração da folha: é o mesmo caminho de uma tarefa da prova. A folha é preparada no servidor
  quando a tarefa nasce, então a estação já a encontra pronta.
- O admin pode trocar o **formato da folha** para HTML (experimental): a estação monta e imprime a folha no
  navegador, e o botão **Abrir PDF** vira **Abrir folha**. Um pedido que não é texto (PDF, imagem) continua em PDF.
  Gere um lote de teste em cada formato e compare as tarefas por minuto.
- **Durante a prova o teste é proibido.** No início da prova, as tarefas de teste que sobraram são apagadas.

### Aquecimento: o seu ensaio (e a prova pode ter duas rodadas)

Muita prova roda um **aquecimento** antes da prova oficial — mesma sala, mesmas contas, mesmo
endereço. Para você ele não é simulação: os pedidos e as tarefas de balão que aparecem na fila
são de verdade, e é a única chance de descobrir se o balcão funciona antes que isso custe caro.

Quatro testes, nesta ordem:

1. **A impressora** — papel, toner e a fila do sistema operacional. Imprima uma tarefa de ponta a
   ponta, e confira a cor do balão no papel contra o balão que está na sua mão.
2. **O pop-up** — o **🖨️ Imprimir** abre outra aba; se o navegador bloquear, a tarefa **não** é
   marcada como impressa. Libere os pop-ups deste site no aquecimento, não no minuto 3 da prova.
3. **O modo automático**, se for usá-lo — com o navegador em modo kiosk (`--kiosk-printing`),
   para nada parar num diálogo de impressão.
4. **O trajeto** — leve um papel até uma mesa e um balão até um time. Quem descobre o número da
   sala durante a prova já está atrasado.

Quando a organização promove a prova oficial:

- a **numeração dos pedidos volta a 1** e os **balões do aquecimento não contam** (a fila começa
  limpa) — se você anotou números, eles se referem ao aquecimento. Papel do aquecimento ainda no
  balcão: entregue **antes** da promoção;
- o seu **escopo de sede sobrevive** (é configuração, não dado da rodada): o que você viu no
  aquecimento é o que verá na prova;
- o que aconteceu no aquecimento continua consultável na aba **Rodadas**.

### O que a `.staff` NÃO faz

- Não envia solução.
- Não vê clarifications.
- Não vê o placar completo (vê o placar congelado, como um usuário comum).
- Não vê as senhas nem as etiquetas de credenciais: a tela de etiquetas responde **acesso negado** para `.staff`.

---

## Parte 2: `.cstaff` (chefe de staff de uma sede)

Você supervisiona uma sede. Você acompanha a fila da sua sede, imprime as etiquetas com as credenciais (incluindo senha) e, no fim, conduz a revelação do placar da sua sede. A ideia central: **vê, mas não executa as ações da fila.**

### Abas que você vê

| Aba | Para que serve |
|---|---|
| **Score** | O placar (a versão congelada, como um usuário comum). |
| **Impressão** | A fila da sua sede, em modo **somente leitura**. |
| **Etiquetas** | As folhas de credenciais da sua sede, com senha. |
| **Animeitor** | A mesa do telão recortada na sua sede: aqui você **escreve** (envia/troca/remove foto e música dos seus times, e baixa o pacote .zip da sede). Não troca o padrão do contest nem vê chaves de webcast. |
| **Documentos** | Os documentos publicados da prova, para baixar e imprimir na sede. |
| **Rodadas** | O placar e as submissões das rodadas já encerradas. |
| **Logout** | Encerra a sua sessão. |
| **Revelação** | A cerimônia de revelação da sua sede. Só aparece **depois que a prova encerra para todas as sedes** e, quando o evento usa o telão do Animeitor, **depois que o operador do telão libera a revelação**. |

### Impressão, somente leitura (`/contest/staff/`)

É a mesma tela da `.staff`, mas **sem os botões de ação**: a coluna de ações fica vazia e a barra indica "somente leitura". Você acompanha a fila da sua sede, mas quem pega, imprime e entrega é a `.staff`.

### Etiquetas (`/contest/badges/`), com senha

Aqui está o que a `.staff` não tem: as folhas de credenciais prontas para imprimir (modelo Pimaco A4), com **nome, login, senha, sede e instituição** de cada conta.

- Você vê só a **sua sede**: os times dela e, das contas de papel, só as **`.staff`**. A sua própria credencial (de chefe) **não** sai em etiqueta, porque é ela que abre esta tela.
- Serve para imprimir as etiquetas das mesas e as credenciais dos times da sua sede.
- As opções de administração (escolher o arquivo de outra sede, incluir contas desabilitadas) **não aparecem** para você.
- **Contest que usa as contas do Treino Livre não tem senha na etiqueta**: a credencial é pessoal
  de cada participante (a mesma que ele usa no treino), então a etiqueta sai com "use sua senha do
  treino" no lugar. A lista traz **só quem está inscrito** naquele contest.
- **Conta desabilitada** sai com "conta desabilitada" em vez de senha — desabilitar troca a senha
  por uma aleatória, então não existe credencial para imprimir (o admin reabilita com um reset).
- Todo acesso a esta tela é registrado.

### Documentos da prova (`/contest/docs/`)

Aqui ficam os documentos que a organização **publicou**, prontos para você baixar e imprimir na sede:

| Documento | O que é |
|---|---|
| **Ambiente de julgamento** | O *info sheet*: sistema e versões de compilador, linguagens aceitas, limites, linhas de compilação e execução, veredictos e penalidade. Costuma ser afixado na sala ou entregue com o caderno. |
| **Caderno da prova** | Capa + todos os enunciados. É o que vai impresso na mesa de cada time. |
| **Folha de time limits** | A tabela `letra · nome · tempo limite` (com errata, se houver). |

Cada um sai em **PDF** (para imprimir) e **HTML**, em **português, inglês e espanhol** — escolha a linha do idioma que a sua sede usa. O botão **abrir** mostra o arquivo na hora, para conferir antes de mandar para a impressora.

- Você só vê o que já foi **publicado**. Antes disso, o caderno é conteúdo de prova e nem aparece — inclusive para você.
- Se a lista estiver vazia, a organização ainda não publicou nada: volte mais perto da prova.
- **Confira a versão da capa** antes de imprimir em quantidade: se a organização corrigir um enunciado, ela regera o caderno e sobe a versão. Imprimir na véspera pode significar reimprimir.

### Score congelado

O seu placar é o **congelado**, como um usuário comum. Um administrador pode liberar a visão completa para uma conta específica (a lista `SCORE_FULL_USERS`), mas isso é uma exceção controlada pelo admin.

### Revelação por sede (`/contest/score/reveal.html`)

Você conduz a cerimônia de revelação da sua sede, no estilo ICPC (de baixo para cima).

1. A tela filtra para os times que você enxerga (a sua sede).
2. Ela só destrava **depois que a prova encerra para todas as sedes** (o horário base mais as prorrogações). Quando o
   evento usa o **telão do Animeitor**, ela também espera o operador do telão **liberar a revelação** (o mesmo botão
   que libera o **Reveleitor**). Antes disso a tela diz que a revelação ainda não foi liberada.
3. Você revela do último para o primeiro. **Espaço** (ou **→**, ou o botão **⏭ Passo**) avança um passo; **▶ Auto**
   avança sozinho. O cursor para em cada time:
   - o 1º Espaço **destaca** a célula pendente mais à esquerda;
   - cada Espaço seguinte abre **um envio**: o errado conta como tentativa (a célula mostra quantos erros já se
     conhecem e quantos envios faltam revelar); o aceito resolve, o balão sobe e o time sobe no placar, com a tela
     acompanhando;
   - quando não sobra nada a revelar, a posição do time está **fixada** e abre a **tela da foto**: a foto do time em
     tela cheia (sem foto, o brasão da instituição; sem os dois, o nome), com a posição final, os problemas
     resolvidos, a penalidade e a linha do time embaixo, tocando a **música do time** (a padrão do evento, se o time
     não mandou a sua). Espaço fecha a foto e o cursor sobe. No **▶ Auto**, a foto fica enquanto a música toca, até
     15 segundos.
4. Toda célula com tentativa depois do congelamento aparece com **?** até você a revelar. Depois de revelada, o erro
   fica **vermelho** e o acerto ganha a cor do balão. Se o MOJ não tiver a sequência dos envios de uma célula, ela
   abre de uma vez, num passo só.
5. **🎵 Música dos times** liga e desliga o som; **⛶ Tela cheia** é para o projetor. Teste o som da sala antes.
6. **🏅 Medalhas da sede.** A barra traz os números da sua sede: ouro até, prata até e bronze até, cada um a
   **última colocação** que recebe a medalha, pela posição **dentro da sede** (empate divide; time que não resolveu
   nada não leva). Quem define é o operador do telão; você pode ajustar e **salvar**, ou deixar **sem medalhas**,
   antes do 1º passo — a caixa aparece mesmo antes de a revelação ser liberada e, até lá, acompanha o que a mesa
   muda (menos o que você está digitando). Quando a cerimônia começa, a caixa trava e valem os números daquele momento. Na tela da foto a medalha cai ao lado da posição e fica na linha do time.
   Sem números, a sua sede não tem medalhas. Se o seu escopo não é uma sede só (regex ou várias sedes), a tela avisa
   e a revelação sai sem medalhas. Toda mudança fica no registro de auditoria.

Descongelar tudo e publicar o placar global são ações do **administrador**, não suas (ele faz isso pelo botão **🏁 Encerrar evento**, na Central do painel — ver `MANUAL-ADMIN.md` §6½).

### Reveleitor do telão (Animeitor)

Quando a cerimônia é no **telão do Animeitor**, a revelação da sua sede é um **link** que o operador do telão
libera. Depois que ele libera, aparece o botão **Reveleitor** na sua barra, com o cartão **🎬 Reveleitor da sua
sede** (abrir / copiar). O cartão traz o **selo da conferência** — o MOJ pergunta ao Animeitor se ele tem todas as
submissões da sua sede:

- **✓ Validado**: a prova acabou para todas as sedes, nada está em julgamento e o Animeitor tem tudo. Pode começar.
- **✓ Conferido**: bateu na última conferência; a validação final sai quando a prova acabar para todas as sedes.
- **⚠**: faltava alguma coisa na última conferência. O MOJ já reenviou; espere o "Validado" ou fale com o operador.

O link mostra as respostas depois do congelamento: abra só no computador do telão da sede e não repasse. Conta sem
sede definida não recebe link.

### Aquecimento: o ensaio da sede

O aquecimento é quando as credenciais que você entregou passam pelo único teste que vale. O que
você quer sair do aquecimento sabendo é uma coisa só: **todo time da sua sede entrou pelo menos
uma vez**. Etiqueta que não loga é problema para resolver antes de o relógio começar — e quem
tem a senha é você.

É também o momento do resto da lista: conferir que a fila mostra os seus times e só eles, ver a
equipe de sala da sua sede ensaiando com fila de verdade, e recolher as **fotos** que faltam
enquanto ninguém está sob pressão.

> Duas coisas **não** se perdem na promoção para a prova oficial: o seu **escopo de sede** (é
> configuração) e as **fotos e músicas** que você recolheu (elas são da conta do time, não da
> rodada). O que é arquivado é a rodada: placar, submissões, fila de impressão, clarifications.

### O que a `.cstaff` NÃO faz

- Não envia solução.
- Não executa as ações de impressão: pegar, imprimir e entregar dão **acesso negado**.
- Não vê etiquetas de outras sedes.
- Não descongela nem publica o placar global.

---

## Tabela-resumo: o que cada papel pode e não pode

| Ação | `.staff` | `.cstaff` |
|---|:---:|:---:|
| Ver o placar congelado (Score) | Sim | Sim |
| Ver a fila de impressão da sua sede | Sim | Sim (somente leitura) |
| Pegar, imprimir e entregar tarefas da fila | Sim | Não (acesso negado) |
| Usar o modo automático de impressão | Sim | Não |
| Ver etiquetas com senha (Etiquetas) | Não (acesso negado) | Sim (só a sua sede) |
| Baixar os documentos publicados (Documentos) | Sim | Sim |
| Gerar/publicar documentos | Não (é do admin/juiz-chefe) | Não (é do admin/juiz-chefe) |
| Conduzir a revelação da sua sede (🏆) | Não | Sim (após encerrar todas as sedes e, com o telão do Animeitor, após a liberação) |
| Ajustar as medalhas da sua sede na revelação | Não | Sim (antes do 1º passo) |
| Ver a mesa do telão (Animeitor) da sua sede | Sim (só olhar/ouvir) | Sim |
| Enviar/trocar foto e música dos times da sede | Não (acesso negado) | Sim (só a sua sede) |
| Baixar o pacote .zip do telão | Não | Sim (recortado na sede) |
| Trocar a foto/música PADRÃO do contest | Não | Não (é do `.animeitor`/admin) |
| Ver ou criar chaves de webcast | Não | Não (é do `.animeitor`/admin) |
| Enviar solução (competir) | Não | Não |
| Ver clarifications | Não | Não |
| Ver o placar completo | Não | Não (salvo liberação do admin) |
| Ver etiquetas de outras sedes | Não | Não |
| Descongelar tudo / publicar placar global | Não | Não (é do admin) |

---

## Ponteiros

- **Tutorial web do seu papel** (com screenshots das telas, PT/EN/ES): `/contest/ajuda/staff.html`
  e `/contest/ajuda/cstaff.html` — abre pelo botão **📖 Como funciona este papel** na sua tela.
- **[MANUAL-ANIMEITOR.md](MANUAL-ANIMEITOR.md)**: quem opera o telão (o dono da foto/música padrão
  e das chaves de webcast que vocês NÃO têm).

- Para a visão de quem compete (login, envio de soluções, placar, clarifications, impressão e backup), veja o `MANUAL-CONTEST.md`.
