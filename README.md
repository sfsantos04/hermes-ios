# Hermes iOS

Cliente **nativo SwiftUI** para o seu Hermes Agent. Fala direto com o gateway API
(porta `8642`) — o mesmo backend que o Hermes WebUI usa
(`HERMES_WEBUI_CHAT_BACKEND=gateway`) — então as conversas que você vê no
navegador estão na mesma lista aqui.

## O que o app faz

- **Sessões** — lista com título, prévia, nº de mensagens, modelo, custo estimado,
  tempo relativo; busca local; fixar/desafixar; renomear; apagar; carregar mais;
  puxar para atualizar; opção de mostrar/ocultar sessões de cron.
- **Chat por runs duráveis (`/v1/runs`)** — o turno roda no servidor e o app
  acompanha por `GET /v1/runs/{id}/events` (SSE com `seq`/`Last-Event-ID`) ou
  `GET /v1/runs/{id}`. Eventos: `message.delta`, `message.interim`,
  `reasoning.available`, `tool.started`, `tool.completed` (com `error`),
  `approval.request`, `run.completed/failed/cancelled/interrupted`. O POST usa
  `Idempotency-Key` (retry não duplica) e o run é gravado na sessão
  (`session_id` no corpo).
- **Worklog de ferramentas** — chamadas e resultados agrupados em cartão
  expansível (argumentos e saída formatados, truncados).
- **Raciocínio** — `reasoning` / `tool.progress _thinking` em bloco recolhível.
- **Aprovações** — `approval.request` vira cartão com o comando e botões
  `Aprovar / Nesta sessão / Sempre / Negar` → `POST /v1/runs/{run_id}/approval`.
- **Parar execução** — botão de parada → `POST /v1/runs/{run_id}/stop`.
- **Modelo por sessão** — `GET /api/model/options` e lock via
  `POST /api/sessions/{id}/model`; o modelo corrente aparece no rodapé.
- **Markdown** — parágrafos inline (negrito, código) e blocos de código com
  copiar; monospace para código inline.
- **Conexão** — URL + chave `API_SERVER_KEY`; a chave fica no **Keychain** (sobrevive
  a reinstalação do IPA), a URL em `UserDefaults`; tela de teste de conexão.

## Comparação com o que já existe

| | Hermes Conduit (App Store) | Hermes WebUI (navegador) | Este app |
|---|---|---|---|
| Backend | dashboard `9119` | gateway `8642` | gateway `8642` |
| Mesmas sessões do WebUI | depende do dashboard | sim | **sim** (mesmo store) |
| Streaming com eventos de ferramenta | sim | sim | sim |
| Aprovação de comando | via plugin notifier | sim | sim (SSE + `/v1/runs/{id}/approval`) |
| Parar execução | — | sim | sim (`/v1/runs/{id}/stop`) |
| Código aberto e build reproduzível | sim (repo grande) | sim | sim (SPM + XcodeGen) |
| Instalação | App Store | navegador | IPA sem assinatura (Sideloadly/SideStore/ESign) |

O eixo em que este app ganha: **fala o mesmo protocolo do WebUI** (gateway API),
incluindo worklog de ferramentas, aprovações e parada, com núcleo Swift testado
em Linux e contrato verificado contra o servidor real.

## Por que não usa o dashboard (9119)

O `hermes dashboard` e o gateway são processos diferentes. Medido no servidor
(atual, v0.21.6): com o container do dashboard em 536,4 MB de 536,9 MB de limite,
`/login` e `/api/auth/providers` do 9119 passaram de 6 s sem resposta (uma sonda
anterior deu timeout de 30 s), enquanto `GET /health` no 8642 respondeu em 1,3 ms
e `GET /api/sessions` em 143 ms. Por isso o app fala só com o 8642 (o processo
do gateway, que é quem executa os turnos do agente) e nunca com o 9119.

O CLI nesta versão (0.21.6) não passa por HTTP: ele roda dentro do container e
lê o `state.db` local. `hermes gateway attach --json` (protocolo WebSocket
`hermes-gateway-v1` com tickets) só existe em versões mais novas — nesta imagem
o subcomando `attach` nem existe. Então, para um cliente remoto, o caminho mais
próximo do CLI é o gateway API no 8642, que é o que este app usa.

Resiliência para segundo plano, offline e oscilação:

- **Run durável** — mensagens vão para `POST /v1/runs {input, session_id, model, provider}`
  (202 `{run_id}`) com `Idempotency-Key`; o turno continua no servidor mesmo que o
  app seja suspenso, perca rede ou seja fechado.
- **Reconexão com replay** — o app guarda o último `seq` por sessão em disco e
  reabre `GET /v1/runs/{id}/events` com `Last-Event-ID`; ao voltar do background
  (`scenePhase == .active`) ou ao abrir o app, `resumeIfNeeded()` consulta
  `GET /v1/runs/{id}` e retoma ou aplica o resultado final.
- **Offline** — lista de sessões, transcrições (últimas 800 mensagens por sessão)
  e runs ativos ficam em `Application Support/HermesCache`; o app abre mostrando o
  cache e avisa "Sem conexão — mostrando …". Runs ativos são retomados ao relançar.
- **Parar/aprovar** — `POST /v1/runs/{id}/stop` e `/approval` usam o run id durável;
  um pedido de parada offline é reenviado quando a conexão volta.
- **Retry** — `GET`/`DELETE` repetem em falha transitória (timeout, conexão perdida,
  5xx/429) com backoff de 1,5 s e 4 s e timeout de 25 s por tentativa.
- **Envio que não falha por conexão** — o `POST /v1/runs` tem timeout de 12 s e é
  repetido pelo app com a MESMA `Idempotency-Key` até o servidor aceitar (uma vez
  aceito, o servidor devolve o mesmo `run_id`, sem duplicar). Enquanto isso a tela
  não trava nem mostra erro: fica "Aguardando conexão para enviar…" e dispara
  sozinha quando o servidor responde; o botão de parar cancela.
- **Diagnóstico** — Ajustes mede `health` e `sessions` em ms na hora.

## Estrutura (1.6.0)

- **Conexões por perfil** — lista de conexões persistentes (rótulo, URL raiz, perfil,
  chave no Keychain). A lista de conversas tem um menu no topo para trocar de
  perfil; Ajustes adiciona/edita/remove conexões com teste (health + sessions)
  antes de salvar. Cache de sessões, mensagens, runs e histórico é separado por
  conexão. Migra automática da URL/chave únicas das versões anteriores.
- **Anexos (imagens)** — PhotosPicker no compositor; a imagem é redimensionada
  (lado maior 1600 px, JPEG 0.75) e enviada em `input` multi-part
  (`role: user`, `content: [text, image_url(data:image/jpeg;base64,...)]`), o
  formato que `/v1/runs` aceita (validado ao vivo; o gateway grava o turno como
  texto + [screenshot]).
- **Interações** — enquanto o run executa, o botão de enviar vira "steer"
  (`POST /v1/runs/{id}/steer`), além do stop e dos cartões de aprovação.
- **Execuções** — botão na barra do chat abre a tela "Execuções": execução atual,
  ferramentas ao vivo, linha do tempo de eventos (envio, ferramenta, aprovação,
  steer, fim) e histórico de runs da conversa persistido por conexão.
- **Modelo** — o app envia `model` + `provider` do `/api/model/options` da conexão
  ativa (ex.: deepseek-flash / deepseek), nunca o modelo com prefixo de provider;
  o seletor por sessão faz POST /api/sessions/{id}/model.

## Perfis (multiplex) e carregamento rápido

- **Perfil** — em Ajustes, campo "Perfil" (ex.: `deekseek`; vazio = padrão) e
  "Chave do perfil". Com perfil, o app usa `/p/<perfil>/...` com a chave
  `API_SERVER_KEY` do `.env` do próprio perfil (o gateway é fail-closed: sem chave
  no perfil, `/p/<perfil>/` responde 401). O perfil deekseek foi habilitado assim
  (chave gravada em `profiles/deekseek/.env`; backup `.env.bak-ios-profilekey`).
- **Abertura rápida** — a conversa carrega primeiro as **últimas 60 mensagens**
  (uma página, `order=latest`); um botão "Carregar mensagens anteriores" pagina
  as antigas de 60 em 60. Antes, abrir uma sessão de 500 mensagens baixava 2,5 MB
  de uma vez (1,1 MB em outra sessão) e travava a tela.

## Conexão que não derruba o agente

Igual ao CLI, o trabalho roda no container (processo do gateway) e não dentro do app.
A conexão do app é só observação:

- `POST /v1/runs` recebe 202 com `run_id`; a partir daí o turno pertence ao servidor.
  Se o app for suspenso, ficar sem rede, trocar Wi-Fi↔5G ou for fechado, o agente
  continua — inclusive usando ferramentas. Provado ao vivo: run com `terminal`
  (`sleep 4`) sem nenhum cliente assinando terminou `completed` e gravou a saída.
- Ao voltar (`scenePhase == .active`) ou quando a rede muda (`NWPathMonitor`), o app
  cancela o stream antigo (que pode estar preso num socket meio-aberto) e reabre
  `GET /v1/runs/{id}/events` com `Last-Event-ID`; o servidor faz replay do `seq`
  seguinte até o fim.
- Keepalive do servidor chega a cada 10 s; o app usa timeout de inatividade de 35 s
  no SSE, então socket meio-aberto é detectado e reaberto em segundos, não em minutos.
- Se o buffer de eventos (1000 eventos / 300 s) já expirou, o app consulta
  `GET /v1/runs/{id}` (status guardado por 1 h) e aplica o resultado final.

## Estrutura

```
App/                 SwiftUI (telas, store, cliente SSE)
Sources/HermesKit/   núcleo portável: modelos Codable, parser SSE, markdown, filtro, endpoints, formatos
Tests/HermesKitTests/ testes do núcleo (rodam em ubuntu-latest com swift test)
tools/conformance.py teste de contrato contra o gateway real
tools/check_swift.py checador de delimitadores Swift (sem compilador)
scripts/make_app_icon.py gera o Assets.xcassets e o preview de 120 px
project.yml          projeto XcodeGen
.github/workflows/ios.yml  core (swift test) + IPA sem assinatura + release
```

## Como conectar no app

1. Suba o gateway API do Hermes com `API_SERVER_KEY` definido no `.env`.
2. Deixe a porta `8642` alcançável pelo iPhone (por exemplo pelo IP do Tailscale;
   a imagem oficial publica `127.0.0.1:8642`, então use o sidecar `hermes-api-edge`
   ou um bind no IP do Tailscale).
3. No app, preencha a URL (`http://<host>:8642`) e a chave, toque em **Conectar**.

## Verificação

- `python3 tools/check_swift.py` — balanceamento de `App/`, `Sources/`, `Tests/`.
- `python3 tools/conformance.py` — 46 checagens contra o gateway real
  (health, auth 401, capabilities, models, model options, sessões, criar/patchear/
  apagar, lock de modelo, SSE da sessão, paginação `order=latest`, stop real, fork,
  e o fluxo `/v1/runs`: queda no meio do stream, replay com `Last-Event-ID`,
  status terminal, mensagens gravadas e `Idempotency-Key`). Resultado medido:
  **46 PASS, 0 FAIL**.
- CI: job `core` roda `swift build && swift test` no `ubuntu-latest`;
  job `ipa` compila no `macos-15` com XcodeGen + `xcodebuild` sem assinatura e
  publica o IPA + sha256 como release.

### O que ainda não foi executado

- Compilação Swift deste repo no host local (sem Swift instalado; roda no CI).
- Build do app e geração do IPA (acontece no job macOS do Actions).
- Instalação e teste no aparelho — inclusive o ciclo background → foreground e
  modo avião, que só dá para exercitar no iPhone.

## Licença

MIT.
