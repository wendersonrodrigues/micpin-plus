<p align="center">
  <img src="Resources/icon.png" alt="Ícone do MicPin+" width="128">
</p>

# MicPin+

App de barra de menu para macOS que escolhe o microfone certo para o fone que você está usando.

<img src="Resources/screenshot.png" alt="Menu do MicPin+ nos temas claro e escuro: a qualidade do som do fone, o volume de entrada com o botão de teste e a lista de microfones, com um pin no que está fixado" width="600">

## O que resolve

Quando um app abre o microfone de um fone Bluetooth, o som do fone cai para qualidade de ligação, e muitas vezes não volta. E o macOS costuma passar a entrada para o fone assim que ele conecta.

O MicPin+ deixa você ouvir no fone e falar por outro microfone (o do Mac, um USB). O microfone do fone só entra quando você pede. Ele muda apenas a entrada; a saída de som nunca é alterada.

## Instalar

Precisa de macOS 13 ou mais novo, em Mac com Apple Silicon ou Intel.

### Pelo instalável

1. Baixe o `MicPinPlus-<versão>.dmg` da [página de versões](https://github.com/wendersonrodrigues/micpin-plus/releases/latest).
2. Abra o arquivo e arraste o MicPin+ para a pasta Aplicativos.
3. Abra o app. Na primeira vez o macOS bloqueia, porque o app **não é notarizado pela Apple**. Para liberar, vá em Ajustes do Sistema → Privacidade e Segurança e clique em "Abrir Mesmo Assim". No macOS 13 e 14, também dá para clicar no app com o botão direito e escolher Abrir.

Libere só se confiar neste repositório. Se preferir não depender do arquivo pronto, compile você mesmo. O `.sha256` ao lado do instalável permite conferir o download:

```sh
shasum -a 256 -c MicPinPlus-*.dmg.sha256
```

### Compilando

Para compilar, precisa das ferramentas de linha de comando da Apple com o SDK do macOS 26 ou mais novo (`xcode-select --install`). Não precisa do Xcode nem de nenhuma dependência.

Clone este repositório e, na pasta dele:

```sh
./build.sh
open "/Applications/MicPin+.app"
```

### Permissões

Para escolher o microfone, o MicPin+ não precisa de nenhuma permissão: só lê e altera propriedades dos dispositivos de áudio. Duas funções opcionais pedem uma, na primeira vez que você as usa:

- **Microfone**, para [se ouvir no teste](#testar-o-microfone). O microfone só fica aberto durante o teste, e nada é gravado.
- **Bluetooth**, para "Reconectar o fone com um clique", que vem desligado.

Como o app é assinado localmente (ad-hoc), o macOS pode pedi-las de novo depois de uma atualização.

O app só usa a internet quando você clica em "Verificar atualização" nos Ajustes.

Se o MicPin original estiver aberto, feche-o: os dois disputam a entrada. O MicPin+ avisa e oferece "Encerrar o MicPin original" no menu.

Para abrir junto com o Mac, ligue "Abrir ao iniciar sessão" em Ajustes do MicPin+.

## Como o microfone é escolhido

Vale a primeira regra que se aplicar:

1. MicPin+ desativado: não muda nada.
2. Uma escolha passageira (troca rápida, por 1 hora ou até desconectar), se o microfone dela estiver conectado.
3. A regra do fone que é a saída de som atual, se o microfone dela estiver conectado. Os alto-falantes internos não têm regra.
4. O primeiro microfone da lista de reserva que esteja conectado.
5. Se o microfone atual estiver marcado como "nunca usar", o microfone interno.
6. Nenhum dos casos: fica o que o macOS escolher.

O que conta é o fone em uso como saída, não os que estão apenas conectados.

Exemplo, com a reserva "Microfone USB, MacBook" e as regras "Soundcore usa MacBook" e "AirPods usa Microfone USB":

| Saída de som | Conectado | Microfone | Motivo |
|---|---|---|---|
| Soundcore | tudo | MacBook | regra do Soundcore |
| AirPods | tudo | Microfone USB | regra dos AirPods |
| AirPods | sem o USB | MacBook | lista de reserva |
| Alto-falantes | tudo | Microfone USB | lista de reserva |
| Monitor sem regra | sem o USB | MacBook | lista de reserva |

Na primeira execução, a reserva contém só o microfone interno. Ou seja, sem configurar nada, a entrada já fica no Mac quando um fone conecta.

## Uso

Clique no ícone para abrir o menu.

No topo ficam a qualidade do som do fone e o volume de entrada, com o botão de teste. Abaixo vêm os microfones conectados: o círculo azul marca o que está em uso, e o roxo, um uso passageiro. No rodapé, a chave "Ativo" pausa o app inteiro, e os três ícones abrem os Ajustes do MicPin+ (⌘,), abrem os Ajustes de Som e encerram o app (⌘Q).

### Escolher um microfone

Clique em um microfone da lista:

- com um fone (ou qualquer saída que não sejam os alto-falantes internos), ele vira a regra daquela saída e ganha um pin;
- nos alto-falantes internos, ele vai para o topo da reserva. Se estiver marcado como "nunca usar", a marca continua e ele é usado só até desconectar.

Para apagar a regra, passe o ponteiro sobre o pin, que vira um x, e clique. Pelo teclado, desmarque "Usar sempre com ..." no submenu do microfone.

### Troca rápida

Alterna entre o microfone automático e um segundo microfone, por exemplo o do próprio fone para levantar no meio de uma chamada. Há três formas:

- clicar em "Microfone com ...", acima da lista. Com o ponteiro em cima, a linha diz para qual microfone vai, e o botão fica roxo enquanto a troca vale;
- clicar no ícone com o botão direito, ou com Control;
- o atalho global, que começa como ⌃⌥M e pode ser trocado ou removido nos Ajustes. Ele precisa ter Control, Option ou Command, ou ser uma tecla F.

O automático é o que as regras 3 a 5 dariam. O segundo microfone é, nesta ordem, o que for diferente do automático:

1. o último que você escolheu à mão com essa saída;
2. o microfone do próprio fone;
3. o primeiro permitido da reserva.

Repetir a ação volta. A troca rápida também termina se o fone ou o microfone dela sumir, se a saída mudar ou se o app for reiniciado. Um sumiço de menos de um segundo, comum quando o fone Bluetooth muda de modo, não conta.

Se não havia microfone automático, a volta devolve o que estava em uso antes, uma vez.

### Por 1 hora ou até desconectar

Passe o ponteiro sobre um microfone e use o submenu. Pelo teclado, Return abre o submenu.

- **Usar por 1 hora:** o horário de fim conta mesmo com o Mac em repouso ou com o app reiniciado. Se o microfone for desconectado, a escolha fica suspensa e volta se ele reaparecer dentro da hora.
- **Usar até desconectar:** termina quando o microfone some.

Só uma escolha passageira vale por vez: a mais recente. "Voltar ao automático" aparece no menu enquanto uma destas duas valer, com o que falta.

### Reserva e "nunca usar"

Em Ajustes do MicPin+, cada microfone fica em um de três estados: na reserva, fora da lista ou nunca usar. A reserva é ordenada; arraste para mudar a ordem.

Marcar "nunca usar automaticamente" (no submenu ou nos Ajustes) também apaga as regras que apontam para aquele microfone. Se você o escolher à mão depois, a regra volta. A troca rápida ainda pode oferecê-lo, porque é uma ação sua.

### Qualidade do som do fone

O menu mostra em que qualidade o fone está tocando:

| Onda | Qualidade | Taxa | O que significa |
|---|---|---|---|
| aberta | Máxima | 44,1 kHz ou mais | modo de música |
| meio fechada | Reduzida | entre 16 e 44,1 kHz | nos AirPods, 24 kHz é o modo de ligação |
| uma linha | Ligação | 16 kHz ou menos | modo de ligação dos fones mais antigos |

Com um fone Bluetooth, a onda do ícone na barra de menus se fecha do mesmo jeito. Nos Ajustes dá para deixá-la sempre aberta.

Às vezes o fone fica **preso** no modo de ligação sem nenhum app usando o microfone dele, por exemplo depois de o iPhone e o Mac disputarem os AirPods. Trocar o microfone não resolve: é preciso derrubar a conexão Bluetooth. Quando isso dura mais de 5 segundos, o MicPin+ avisa, e a linha da qualidade no menu vira um botão:

- por padrão, ela abre os Ajustes de Bluetooth;
- com "Reconectar o fone com um clique" ligado (**experimental**), o próprio app desconecta e reconecta o fone e depois confere a taxa, para dizer se resolveu.

Se continuar reduzido, guarde o fone no estojo por uns 10 segundos. Para o iPhone parar de puxar os AirPods, escolha no iPhone, nos ajustes dos AirPods, Conectar a Este iPhone → Quando Conectado pela Última Vez a Este iPhone.

### Volume de entrada

O controle do menu ajusta o volume do microfone em uso. O valor é guardado por microfone e reaplicado quando o app abre, quando aquele microfone volta a ser a entrada ou quando é reconectado. Fora isso o app não mexe, então o ajuste automático de um app de chamada é respeitado. Com o MicPin+ pausado, nada é reaplicado.

Alguns microfones não permitem ajuste; o menu diz isso no lugar do controle.

### Testar o microfone

O botão de fone ao lado do volume toca no fone o que o microfone em uso está captando, para você se ouvir e acertar o volume. Uma barra mostra o nível ao vivo e diz se está baixo, bom ou alto demais. O teste para com outro clique, ao fechar o menu ou se a saída de som mudar.

- Em fone Bluetooth, você se ouve com um pequeno atraso.
- Testar o microfone do próprio fone Bluetooth derruba a qualidade do som enquanto o teste durar.
- O botão fica desativado nos alto-falantes internos e em monitores, para não dar microfonia. O app não sabe distinguir uma caixa de som Bluetooth ou USB de um fone: não teste com uma.

### Avisos

Um aviso curto aparece sob a barra de menu quando o microfone ou o motivo mudam, sem tirar o foco do que você está fazendo. Ele também aparece quando a troca rápida não tem para onde ir, quando o MicPin original é aberto e quando o app desiste de insistir (veja abaixo). "Mostrar avisos" desliga todos, menos os que respondem a um clique seu e o de som preso, que tem a própria chave.

### Ícone

| Ícone | Significado |
|---|---|
| onda com um + | mantendo o microfone escolhido |
| um ponto no lugar do + | há uma escolha passageira |
| um x no lugar do + | o microfone desejado não está conectado |
| só a onda | nada escolhido, vale o macOS |
| onda cortada | pausado |
| onda mais fechada | qualidade menor no fone Bluetooth |

### Atualizar

O topo dos Ajustes mostra a versão, a licença e o endereço do projeto. "Verificar atualização" consulta a última versão publicada aqui e, se houver uma mais nova, o botão vira "Baixar" e abre a página dela. A instalação é a mesma da primeira vez: arraste o app novo para Aplicativos, no lugar do antigo.

### Idioma

Português (Brasil) é o padrão; inglês está disponível nos Ajustes.

## Limites conhecidos

- Apps com um microfone fixo nas próprias configurações ignoram a entrada padrão. O MicPin+ não tem como mudar isso: ajuste dentro do app.
- Mesmo apps configurados para o "padrão do sistema" podem não trocar no meio de uma chamada.
- O app detecta atalho já usado pelo sistema ou registrado com exclusividade por outro app. Atalhos capturados de outras formas não têm como ser detectados.
- O VoiceOver usa ⌃⌥ como as próprias teclas, então ⌃⌥M pode conflitar. Troque o atalho nos Ajustes.
- Em Macs em que a saída P2 e os alto-falantes são o mesmo dispositivo (alguns Intel), o app não observa a troca entre os dois e pode só perceber no próximo evento de áudio. Isso não foi testado.

## Linha de comando

```sh
MicPinPlus="/Applications/MicPin+.app/Contents/MacOS/MicPinPlus"
"$MicPinPlus" --status
"$MicPinPlus" --devices
"$MicPinPlus" --register-login-item
"$MicPinPlus" --unregister-login-item
```

`--status` e `--devices` só leem. O `*` marca a entrada atual.

```
saída atual:    Fone Bluetooth
entrada atual:  Microfone (MacBook Pro)
regra aplicada: Fone Bluetooth → Microfone (MacBook Pro)
motivo:         Regra do Fone Bluetooth
troca ativa:    (nenhum)
reserva:        Microfone (MacBook Pro)
nunca usar:     (nenhum)
pausado:        não
em execução:    sim
entradas:
    Fone Bluetooth
  * Microfone (MacBook Pro)
```

Trecho de `--devices`:

```
Fone Bluetooth [saída padrão]
  UID:                AA-BB-CC-DD-EE-FF:output
  transporte:         Bluetooth
  canais:             entrada 0, saída 2
  taxa de amostragem: 48000 Hz
  microfone pareado:  Fone Bluetooth
Microfone (MacBook Pro) [entrada padrão]
  UID:                BuiltInMicrophoneDevice
  transporte:         integrado
  canais:             entrada 1, saída 0
  taxa de amostragem: 48000 Hz
  volume de entrada:  ajustável (controle principal), 70%
```

## Como funciona

O app reage a eventos do CoreAudio (lista de dispositivos, entrada padrão, saída padrão) e ao Mac acordando; não fica consultando em laço. Como o macOS às vezes muda a entrada um instante depois do evento, ele confere de novo em 0,4 s, 1,0 s e 2,5 s.

Dispositivos são reconhecidos pelo UID e, se o UID mudou, pelo nome.

Fones costumam aparecer como dois dispositivos, um de saída e um de entrada. Para achar o microfone de um fone, o app compara o UID, os dispositivos relacionados que o CoreAudio informa, o começo do UID nos dispositivos Bluetooth e, por último, um nome igual que não seja ambíguo.

Se outro programa ficar retomando a entrada, depois de 5 restaurações em 5 segundos o MicPin+ para de insistir, até que os dispositivos mudem, o Mac acorde ou você faça alguma ação.

Só uma cópia do app roda por vez.

## Desinstalar

```sh
"/Applications/MicPin+.app/Contents/MacOS/MicPinPlus" --unregister-login-item
pkill -x MicPinPlus
rm -rf "/Applications/MicPin+.app"
defaults delete io.github.wendersonrodrigues.micpinplus
```

## Desenvolvimento

```sh
./build.sh                                   # instala em /Applications
./build.sh "$HOME/Applications/MicPin+.app"  # ou em outro lugar
UNIVERSAL=1 ./build.sh                       # arm64 + x86_64
./package.sh                                 # gera o instalável em dist/
./test.sh                                    # testes, sem XCTest
```

O `build.sh` só substitui uma versão anterior do próprio MicPin+, e encerra essa cópia se ela estiver rodando.

| Arquivo | Conteúdo |
|---|---|
| `Sources/Decision.swift` | toda a lógica de escolha, sem CoreAudio |
| `Sources/Audio.swift` | leitura e escrita no CoreAudio |
| `Sources/App.swift` | o controlador: eventos, temporizadores, ações |
| `Sources/Menu.swift`, `Settings.swift`, `Notice.swift` | interface |
| `Sources/Glyph.swift` | desenho da onda, no ícone da barra e na qualidade |
| `Sources/MicTest.swift` | teste do microfone, o único lugar que abre um |
| `Sources/Project.swift` | endereços do projeto e verificação de atualização |
| `Sources/Bluetooth.swift` | reconexão do fone, só quando ligada nos Ajustes |
| `Sources/HotKey.swift` | atalho global |
| `Sources/Preferences.swift`, `Strings.swift` | preferências e textos |
| `Sources/main.swift` | opções de linha de comando e início do app |
| `Tests/` | testes e o renderizador da interface |

Para desenhar o menu, os Ajustes, os avisos e os ícones em PNG, com dispositivos inventados e sem abrir o app:

```sh
./test.sh render /tmp/micpinplus
cp /tmp/micpinplus/screenshot.png Resources/screenshot.png   # atualiza a imagem deste README
```

O ícone vem de `Resources/icon.svg` e, em 16 e 32 pixels, de `Resources/icon-small.svg`, que tem menos barras. Depois de editar, rode `Resources/make-icon.sh`.

## Créditos

O MicPin+ é um fork do [MicPin](https://github.com/IamSwap/micpin), de Swapnil Bhavsar, distribuído sob a licença MIT. O arquivo [LICENSE](LICENSE) original é mantido.
