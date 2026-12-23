<p align="center">
  <img src="docs/assets/cover.svg" alt="Gluon: jogos de Windows no Apple Silicon. Aperte Play no Steam." width="800">
</p>

<h1 align="center">Gluon</h1>

<p align="center">
  Jogue seus jogos do Steam feitos só para Windows em um Mac com chip Apple. O Gluon é uma <b>ferramenta de
  compatibilidade</b> gratuita e de código aberto para o app Steam do Mac: configure uma vez, aperte <b>Jogar</b> no
  Steam e o jogo roda.
</p>

<p align="center">
  <a href="https://github.com/douglasjunior/gluon/releases/latest/download/Gluon.dmg"><img src="https://img.shields.io/badge/download-Gluon.dmg-4169E1?style=flat-square&logo=apple&logoColor=white" alt="Baixar Gluon.dmg"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-GPL--3.0--or--later-FF4F7B?style=flat-square" alt="GPL-3.0-or-later"></a>
  <img src="https://img.shields.io/badge/platform-Apple%20Silicon-000000?style=flat-square&logo=apple&logoColor=white" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/macOS-15%2B-000000?style=flat-square&logo=apple&logoColor=white" alt="macOS 15 ou mais recente">
  <img src="https://img.shields.io/badge/DirectX-9%20%C2%B7%2010%20%C2%B7%2011%20%C2%B7%2012-339933?style=flat-square" alt="DirectX 9, 10, 11 e 12">
  <a href="https://github.com/douglasjunior/gluon/pulls"><img src="https://img.shields.io/badge/PRs-welcome-22C55E?style=flat-square" alt="PRs são bem-vindos"></a>
</p>

<p align="center"><a href="README.md">English</a> · <b>Português (Brasil)</b></p>

<p align="center">
  <a href="#-instalar"><b>Instalar</b></a> ·
  <a href="#%EF%B8%8F-jogar">Jogar</a> ·
  <a href="#-jogos-verificados">Jogos</a> ·
  <a href="#-problemas-e-perguntas-frequentes">Perguntas frequentes</a> ·
  <a href="#%EF%B8%8F-para-desenvolvedores">Desenvolvedores</a> ·
  <a href="#-licença">Licença</a>
</p>

---

## 💡 O que é o Gluon?

O Gluon permite que o Steam para Mac rode jogos que só existem para Windows. Ele faz no Mac o papel que o Proton, da
Valve, faz no Linux: você continua usando o Steam normalmente, e o Gluon executa o jogo de Windows por baixo dos panos.
O foco do Gluon são jogos single-player.

**O que você ganha**

- 🎮 **Jogos do Steam só para Windows no seu Mac**, abertos pelo app do Steam com o botão **Jogar** de sempre.
- 🖼️ Suporte a **DirectX 9, 10, 11 e 12**. Os jogos com DirectX 12 precisam do Game Porting Toolkit, gratuito da Apple,
  e o app de configuração ajuda você a adicioná-lo.
- ☁️ **Saves na Nuvem do Steam** e **overlay do Steam** (Shift+Tab, contador de FPS) funcionam.
- 🪄 **Um app de configuração com um clique**, em inglês e português (Brasil). Sem Terminal, Homebrew ou Xcode.
- 🍎 **Jogos nativos de Mac continuam nativos.** Se o jogo tem uma versão para Mac que roda no seu Mac, o Steam ainda
  abre essa.
- ↩️ **Tudo é reversível.** Um botão deixa o Steam como era antes.

## 🧭 Por que o Gluon?

- **Ele joga a partir da Steam do Mac.** Outras abordagens rodam a versão de Windows da Steam dentro de um ambiente
  Windows. O Gluon é uma ferramenta de compatibilidade para a Steam normal do Mac, como o Proton no Linux: a Steam continua
  nativa e o Gluon só entra em ação quando você aperta Jogar num jogo de Windows. Os recursos da Steam funcionam pelo
  cliente do Mac: saves na nuvem, o overlay e as etapas de DRM da própria Steam que a Steam para Linux roda nos jogos do
  Proton.
- **O objetivo é a experiência do Proton no Mac.** O Gluon segue o design do Proton e reaproveita as partes open source
  dele onde o macOS permite.
- **Sem pirataria e sem contornar DRM.** O Gluon roda os jogos que você tem, pela Steam, e deixa a Steam e a proteção de
  cada jogo fazerem o trabalho delas. Ele nunca altera nem pula uma proteção.
- **O cliente da Steam não é reescrito.** A Steam fica intacta no disco; o Gluon injeta comportamento em tempo de execução
  para ligar os caminhos de ferramenta de compatibilidade da própria Valve, e um botão tira tudo de novo.
- **Sem recompilação nem ports.** O Gluon roda os jogos originais de Windows como são. Ele não recompila nem porta jogos,
  de PC ou de consoles.

## ✅ Requisitos

- Um Mac com **chip Apple** (M1 ou mais recente).
- **macOS 15 (Sequoia) ou mais recente.**
- O app [**Steam**](https://store.steampowered.com/about/) para Mac, instalado.
- Espaço livre em disco para o runtime que executa seus jogos: o Gluon o baixa na configuração e confere o espaço antes.
- Só para **jogos com DirectX 12**: um **ID Apple**, para baixar o
  [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) gratuito da Apple (um `.dmg`). O Gluon
  não pode incluí-lo, mas o app de configuração guia você e o adiciona para você.

O Rosetta 2 também é necessário para o runtime padrão; o app de configuração verifica isso.

## 📦 Instalar

**[⬇️ Baixe o Gluon.dmg mais recente](https://github.com/douglasjunior/gluon/releases/latest/download/Gluon.dmg)** (todas
as versões estão nos [Releases do GitHub](https://github.com/douglasjunior/gluon/releases))

1. Abra o `.dmg` baixado e arraste o **Gluon** para **Aplicativos**. Execute-o a partir de Aplicativos, não da imagem de
   disco.
2. **Abra pela primeira vez.** Dê dois cliques no Gluon. O macOS pede que você confirme a abertura de um app baixado da
   internet; clique em **Abrir**.
3. **Siga a configuração.** Leva poucos minutos:
   - **Como seus jogos devem rodar?** Escolha o padrão: **Rosetta (x86)**, recomendado, ou **ARM nativo (FEX)**,
     experimental e ainda sem DirectX 12. O Gluon baixa o escolhido (é preciso internet).
   - **Seu Mac:** o Gluon verifica o chip, o macOS, o Rosetta 2, o Steam e o espaço livre.
   - **DirectX 12:** muitos jogos recentes precisam dele. O app explica como baixar o Game Porting Toolkit gratuito da
     Apple (entre com o seu ID Apple) e depois você solta o `.dmg` na janela do Gluon. Se escolher "Fazer isso depois",
     os jogos com DirectX 12 não vão abrir até você adicionar o suporte pela janela do Gluon.
   - **Conectar ao Steam:** clique em **Instalar no Steam**. O Gluon é adicionado ao Steam para você só apertar Jogar, e
     dá para desfazer quando quiser pela janela do Gluon. Você também pode marcar **Usar o Gluon em todos os jogos de
     Windows**. Se o Gluon já foi instalado no Steam antes, a tela também oferece **Testar sem alterar o Steam**: o
     Steam fica como está e o Gluon funciona sempre que você abre o Steam pela janela do Gluon.
4. **Permita o Gerenciamento de Apps** quando o macOS pedir: **Ajustes do Sistema → Privacidade e Segurança →
   Gerenciamento de Apps**, ative a chave ao lado do Gluon. Isso permite que o Gluon altere o `Steam.app`; o app mostra
   esses passos se precisar deles.

O Steam é fechado e reaberto durante a configuração, então salve o que estiver fazendo antes.

**Atualizando o Gluon:** substitua o app em Aplicativos e abra-o. Quando o que está instalado é da versão anterior, a
janela do Gluon avisa; clique em **Configurar de novo**. Isso zera os ajustes do Gluon e as escolhas de cada jogo, e
mantém seus jogos, saves, runtimes baixados e o Game Porting Toolkit.

<details>
<summary>Verificar o download</summary>

Cada release também tem um arquivo `.sha256`: `shasum -a 256 -c Gluon.dmg.sha256`.

</details>

## ▶️ Jogar

1. Abra o Steam e aperte **Jogar** em um jogo só para Windows. Se **Usar o Gluon em todos os jogos de Windows** estiver
   ativado (dá para mudar quando quiser na tela inicial do Gluon), é só isso: os jogos em **Padrão** em **Propriedades →
   Compatibilidade** usam o Gluon.
2. Para escolher o Gluon em um jogo específico: clique com o botão direito nele no Steam → **Propriedades →
   Compatibilidade** → no menu da ferramenta de compatibilidade, escolha **Gluon**.

Dicas:

- Use o modo **sem bordas** ou **em janela** em vez de tela cheia exclusiva. A tela cheia exclusiva pode perder a
  entrada do teclado.
- A primeira abertura de um jogo com DirectX 12 pode ficar em tela preta ou em "Preparando shaders" por **alguns
  minutos** enquanto os shaders são compilados. Espere: as próximas aberturas são bem mais rápidas.
- Reduza o preset gráfico se o jogo estiver lento; o desempenho em chips Apple varia muito de jogo para jogo.

Se um jogo der problema, troque-o para o outro runtime no cartão dele na janela do Gluon (**Roda com**). O cartão
também abre outros programas instalados com o jogo, como as configurações do launcher dele (**Outros programas**),
mostra o que só você pode fazer por ele (**Ver dicas**) e recomeça o Windows dele do zero (**Redefinir**; os saves
locais vão junto para o Lixo).

Usuários avançados podem ajustar o comportamento com opções de inicialização do Steam: veja
[docs/CONFIGURATION.md](docs/CONFIGURATION.md) (em inglês).

## 🎮 Jogos verificados

Guacamelee!, Captain Spirit, Little Nightmares, The Witcher 3 (next-gen) e Hogwarts Legacy foram verificados até agora.
Veja a [lista de compatibilidade](docs/GAMES.md) (em inglês) para detalhes, observações e como relatar um jogo.

## 🛟 Problemas e perguntas frequentes

<details>
<summary><b>Um jogo não abre</b></summary>

- Se ele usa DirectX 12, confirme que o Game Porting Toolkit foi adicionado (abra o Gluon; a etapa de DirectX 12 mostra
  "DirectX 12 pronto").
- Confirme que o Gluon está selecionado para o jogo (veja [Jogar](#%EF%B8%8F-jogar)) ou definido como padrão.
- Veja o registro: `~/Library/Application Support/gluon/last-run.log`. Para mais detalhes, use a opção de inicialização
  do Steam `/usr/bin/env GLUON_LOG=1 %command%`, abra o jogo de novo e leia o registro.
- Problemas de configuração ficam registrados em `~/Library/Logs/Gluon/setup.log` (Gluon → Ajustes → **Mostrar registros
  no Finder**).
- Para relatar o problema, clique em **Relatar um problema** na janela do Gluon ou
  abra o formulário no GitHub: [relatar um jogo](https://github.com/douglasjunior/gluon/issues/new?template=3-game-pt-BR.yml)
  ou [problema no Gluon](https://github.com/douglasjunior/gluon/issues/new?template=4-app-pt-BR.yml).

</details>

<details>
<summary><b>A Nuvem do Steam funciona?</b></summary>

Sim. Os saves sincronizam pela Nuvem do Steam como em qualquer outra plataforma. Se um jogo disser "Fora de sincronia"
ou "Não foi possível resolver o caminho", repita a etapa **Instalar no Steam** pelo Gluon e selecione o Gluon de novo
para esse jogo. O macOS pode perguntar se o Steam pode acessar a sua pasta Documentos; permita.

</details>

<details>
<summary><b>Como desfaço tudo ou desinstalo?</b></summary>

Abra o Gluon → **Ajustes**. **Restaurar o Steam** deixa o Steam como era antes do Gluon (seus jogos não são tocados).
**Desinstalar o Gluon** também remove os arquivos do Gluon e as alterações feitas no Steam; depois, mova o Gluon para o
Lixo.

</details>

<details>
<summary><b>É seguro? Ele inclui software da Apple ou da CrossOver?</b></summary>

O Gluon é de código aberto (GPL-3.0-or-later) e todo o seu código é público. Ele não inclui nenhum binário da Apple ou
da CrossOver: a camada de DirectX 12 (D3DMetal) vem do Game Porting Toolkit da Apple, que você baixa por conta própria
com o seu ID Apple e que fica só no seu Mac. Para funcionar, o Gluon faz uma alteração reversível no `Steam.app` (antes,
ele faz backup do que muda), a menos que você escolha testar sem alterar o Steam. O Gluon é assinado com um Developer ID
e notarizado pela Apple.

</details>

<details>
<summary><b>Roda jogos multiplayer com anti-cheat?</b></summary>

O foco do Gluon são jogos single-player. Sistemas anti-cheat não são um objetivo.

</details>

<details>
<summary><b>O Steam não mostra a opção "Gluon"</b></summary>

Use **Instalar no Steam** na janela do Gluon (o Steam precisa estar fechado e o Gluon precisa da permissão de
Gerenciamento de Apps) e reabra o Steam. No modo de teste, abra o Steam pela janela do Gluon toda vez. Se o Steam se
atualizou, o Gluon pede para instalar no Steam de novo.

</details>

## 🛠️ Para desenvolvedores

Compile a partir do código-fonte, rode os testes e empacote o app: [docs/BUILDING.md](docs/BUILDING.md) (em inglês).
Publicar uma versão e assinar: [docs/RELEASING.md](docs/RELEASING.md) (em inglês). Variáveis das opções de
inicialização: [docs/CONFIGURATION.md](docs/CONFIGURATION.md) (em inglês).

## 🧠 Como funciona

O Gluon é construído com o Wine (código LGPL da CodeWeavers), camadas gráficas baseadas em Metal (DXMT, D3DMetal) e
ideias da ponte Steamworks da Valve. Componentes, comparação com o Proton, backends gráficos, a ferramenta e seus runtimes e notas
de design estão em [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (em inglês). Os benchmarks estão em
[docs/PERFORMANCE.md](docs/PERFORMANCE.md) (em inglês) e o status do projeto e o roadmap em
[docs/STATUS.md](docs/STATUS.md) (em inglês). As razões das principais decisões de design estão nos
[registros de decisões de arquitetura](docs/adr/README.md) (em inglês).

## 🤖 Como o Gluon é desenvolvido

O código do Gluon é escrito por agentes de programação com IA e revisado pelo mantenedor,
[Douglas Junior](https://douglasjunior.work). Os agentes trabalham pelo
[agent-remote-control](https://github.com/douglasjunior/agent-remote-control), ferramenta open source do próprio
mantenedor, que planeja cada mudança, escreve o código e abre um pull request. Todo pull request é revisado pelo
mantenedor antes do merge. As decisões de arquitetura ficam registradas em [docs/adr](docs/adr/README.md), e as regras
que os agentes seguem estão no [AGENTS.md](AGENTS.md).

## 🤝 Contribuindo

Relatos de bugs, relatos de compatibilidade de jogos e pull requests são bem-vindos. Veja
[CONTRIBUTING.md](CONTRIBUTING.md) (em inglês).

## 🙏 Créditos

O Gluon se apoia em [Wine](https://www.winehq.org/) e [CodeWeavers](https://www.codeweavers.com/),
[Proton](https://github.com/ValveSoftware/Proton) da Valve, [DXMT](https://github.com/3Shain/dxmt),
[DXVK](https://github.com/doitsujin/dxvk), [vkd3d-proton](https://github.com/HansKristian-Work/vkd3d-proton),
[Dobby](https://github.com/jmpews/Dobby) e no Game Porting Toolkit da Apple (D3DMetal), que os usuários importam por
conta própria e que nunca é redistribuído.

## 📄 Licença

O Gluon é licenciado sob a **GPL-3.0-or-later** (veja [LICENSE](LICENSE)). Os componentes incluídos mantêm suas próprias
licenças: veja [docs/LICENSES.md](docs/LICENSES.md) (em inglês).

O Gluon é um projeto independente. Ele não é afiliado, endossado nem patrocinado por Valve, Apple, CodeWeavers ou
Microsoft. Steam, Proton, macOS, Apple Silicon, Metal, CrossOver e Windows são marcas registradas de seus respectivos
donos.

---

## 🌐 Autor e mais projetos

<p align="center">
  <a href="https://douglasjunior.work">
    <img src="docs/assets/portfolio-banner.svg" alt="Descubra mais projetos open source de Douglas Junior" width="800" />
  </a>
</p>

<p align="center">
  Descubra mais bibliotecas open source, motores de animação e ferramentas para desenvolvedores em <a
  href="https://douglasjunior.work"><b>douglasjunior.work</b></a>.
</p>
