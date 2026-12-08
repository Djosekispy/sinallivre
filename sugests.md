# Sugestões e Roadmap de Contribuições — SinalLivre 📡⚡

Este documento reúne as tarefas em aberto e melhorias planeadas para o **SinalLivre** (anteriormente *AudioBridge*). Se quiser contribuir para o projecto, escolha um dos itens abaixo, abra uma *Issue* a indicar que vai trabalhar nele (para evitar trabalho duplicado) e envie o seu *Pull Request*.

> **Princípio do projecto:** manter a interface elegante, intuitiva e leve, sem sobrecarga visual, com foco em baixa latência e zero dependência da internet.

---

## 🔥 Prioridades Actuais (Por Fazer)

- [ ] **Corrigir transmissão de áudio do telemóvel para o PC (Delay elevado e ausência de som)**
  - Investigar e resolver o atraso acumulado e os casos em que não se ouve áudio no computador (ex.: alinhamento de *sample rate*/canais entre `AudioSenderService` e os receptores no Linux/Windows, gestão de buffer no `pacat`/WaveOut e detecção automática do dispositivo de saída/microfone virtual sem exigir configuração manual no sistema).
- [ ] **Partilha de ecrã do telemóvel para o PC**
  - Implementar captura de ecrã no Android (`MediaProjection` + codificação H.264 via `MediaCodec` por hardware) e janela receptora leve nos clientes de PC (Linux e Windows) para visualizar o ecrã do telemóvel em tempo real com opção de *Só Áudio*, *Áudio + Vídeo* ou *Só Vídeo*.
- [ ] **Controlo remoto do telemóvel a partir do computador (durante a partilha de ecrã)**
  - Permitir clicar, deslizar, navegar e escrever no telemóvel usando o rato e teclado do PC enquanto o ecrã está a ser partilhado.
  - **Requisitos adicionais no Android (informar claramente o utilizador):**
    - Activar um **Serviço de Acessibilidade (`AccessibilityService`)** dedicado do SinalLivre para injectar gestos (`dispatchGesture`) e acções globais (Voltar, Início, Recentes), **ou** activar a **Depuração USB / Depuração Sem Fios (ADB)** para injecção de eventos de toque e teclado (necessário caso o utilizador pretenda controlo completo inclusive sobre ecrãs protegidos ou fora da app).
    - Exigir confirmação explícita no ecrã do telemóvel antes de aceitar qualquer sessão de controlo remoto.
- [ ] **Elevação do Design da Aplicação (UI/UX Profissional)**
  - Refinar a identidade visual do **SinalLivre** em todos os separadores (*Emissor*, *Receptor*, *Canais*, *Recentes*): hierarquia tipográfica mais nítida, cartões e estados vazios mais elegantes, micro-animações fluidas, consistência entre tema claro e escuro e ícones personalizados para a nova marca.
- [ ] **Modo TV / Monitorização de Sala no PC (PC → PC — Apoio a Provas Práticas)**
  - Receptor no computador capaz de listar vários PCs emissores na mesma rede, alternar rapidamente entre eles para ver o ecrã e ouvir o áudio do sistema ou do microfone de cada máquina *(ver detalhes estruturados na secção abaixo)*.

---

## 📺 Modo TV e Monitorização de Sala (PC → PC)

Funcionalidade pensada para **laboratórios, aulas e provas práticas**, permitindo que um computador central (ex.: **PC do professor**) acompanhe vários computadores na rede local sem depender de internet:

- [ ] **Lista de Dispositivos Activos & Troca Rápida ("Modo TV / Zapping")**
  - Descobrir automaticamente todos os computadores a partilhar na sub-rede (identificados por nome do aluno/posto, ex.: `PC-01`, `Ana-Laptop`), permitindo ao supervisor alternar de um computador para outro com 1 clique ou pelas setas do teclado.
- [ ] **Visualização de Ecrã + Selecção de Áudio (Sistema ou Microfone)**
  - Ao seleccionar um computador na lista, abrir a transmissão de vídeo do ecrã e permitir alternar ou misturar o áudio recebido entre **Som do Sistema** (vídeos, notificações, chamadas), **Microfone do PC** ou **Silenciado** (apenas observar o ecrã).
- [ ] **Modo Mosaico / Grelha de Miniaturas (Opcional)**
  - Exibir uma grelha com pré-visualizações leves (ex.: 1–2 FPS para poupar largura de banda da rede escolar) de vários computadores ao mesmo tempo, abrindo em ecrã inteiro ao clicar num posto específico.
- [ ] **Controlo de Banda e Latência por Rede Local**
  - Iniciar stream de vídeo em alta fluidez apenas para o computador que o professor está a ver em foco (ou em baixa taxa para a grelha), evitando saturar o router quando há 15–30 computadores ligados.
- [ ] **Segurança, Privacidade e Código de Sala**
  - **Código de Sala / PIN do Supervisor**: Impedir que qualquer computador aleatório ou outro aluno veja os ecrãs dos colegas — apenas o PC receptor autenticado com o PIN da prova pode ligar-se aos emissores.
  - **Indicador Visível no PC do Estudante**: Exibir sempre um ícone/aviso discreto na barra de tarefas a indicar que o ecrã e/ou áudio estão a ser partilhados durante a sessão, garantindo transparência.
  - **Captura de Evidência Pontual (Snapshot)**: Botão rápido para o professor guardar uma imagem do ecrã observado (com nome do posto e hora) em caso de detecção de fraude.

---

## 1. Vídeo, Sincronização e Transmissão

- [x] **Partilha de vídeo (ecrã) do PC para o telemóvel com modo reprodutor imersivo**
  - Suporte a *Só Áudio*, *Áudio + Vídeo* e *Só Vídeo* no Linux (Wayland Portal + PipeWire/GStreamer e X11) e Windows, com reprodutor Android em ecrã inteiro e controlos auto-ocultáveis.
- [ ] **Sincronização Áudio/Vídeo (A/V Sync com timestamps)**
  - Usar relógio comum / *timestamps* nos pacotes de áudio e vídeo para compensar deriva de *clock* e manter lábios/efeitos sonoros sincronizados com a imagem em sessões longas.
- [ ] **Bitrate e FPS adaptativos consoante a qualidade do Wi-Fi**
  - Reduzir automaticamente a taxa de bits ou resolução quando houver perda de pacotes/congestão no router, evitando congelamentos ou aumento progressivo de latência.
- [ ] **Partilha de vídeo entre telemóveis (Telemóvel → Telemóvel)**
  - Estender o envio de ecrã e som também quando o emissor e o receptor são ambos dispositivos Android.
- [ ] **Suporte a descodificação/codificação HEVC (H.265) opcional**
  - Reduzir largura de banda em resoluções 1080p/1440p mantendo nitidez quando ambos os dispositivos tiverem suporte por hardware.

---

## 2. Áudio, Latência e Qualidade

- [ ] **Diagnóstico em tempo real de latência e perda de pacotes**
  - Exibir um indicador técnico discreto (opcional nas definições ou no painel do PC) com *jitter*, taxa de entrega e *bitrate* actual para facilitar resolução de problemas na rede.
- [ ] **Compressão leve de áudio (Opus)**
  - Tornar opcional ou substituir o PCM bruto (~1,4 Mbps) pelo codec **Opus**, reduzindo o tráfego de rede em mais de 80% e melhorando a estabilidade em Wi-Fi congestionado.
- [ ] **Perfis de latência adaptativos (Modo Cinema vs. Baixa Latência)**
  - Permitir alternar entre *Latência Mínima* (ideal para jogos, voz ou controlo remoto) e *Estabilidade Máxima* (buffer ligeiramente maior para filmes sem cortes).
- [ ] **Reconexão automática inteligente**
  - Restabelecer automaticamente a ligação TCP/UDP caso o Wi-Fi oscile temporariamente, sem obrigar o utilizador a reiniciar manualmente.
- [ ] **Cancelamento de eco e supressão de ruído no modo Microfone**
  - Melhorar a clareza quando o telemóvel é usado como microfone para o PC em ambientes com ruído de fundo.

---

## 3. Computador (PC) e Multiplataforma

- [ ] **Suporte oficial para macOS**
  - Criar cliente acompanhante nativo para macOS com captura de áudio do sistema (ScreenCaptureKit) e partilha de ecrã.
- [ ] **Instaladores e empacotamento simplificado para PC**
  - Disponibilizar `.AppImage` / `.deb` no Linux e executável portátil (`.exe`) no Windows com dependências integradas (como `ffmpeg` opcional embutido), sem exigir linha de comandos.
- [ ] **Área de transferência partilhada (Clipboard Sync) e envio rápido de texto/URLs**
  - Permitir copiar um link no PC e colar instantaneamente no telemóvel (ou vice-versa) durante a sessão activa.
- [x] **Múltiplos receptores em simultâneo (Broadcast / Multicast)**
  - Permitir que o PC ou um telemóvel emissor envie o mesmo fluxo para **2 ou mais telemóveis ao mesmo tempo**.
- [x] **Ícone discreto na barra de tarefas no Windows (Tray Icon)**
  - Interface minimalista na área de notificação do Windows (PowerShell/WinForms nativo, zero instalações) com selector de conteúdo e exibição rápida do IP.
- [x] **Telemóvel como Microfone para o PC**
  - Usar o modo *Emissor (Microfone)* do Android como microfone sem fios reconhecido pelo computador *(requer correcção de latência/som listada nas prioridades)*.
- [x] **Script nativo para Linux (PulseAudio / PipeWire / Wayland)**
  - Script `.sh` em `pc/` com interface GTK/Tk, captura de áudio nativa (`parec`/`pactl`) e captura de ecrã Wayland (`xdg-desktop-portal` + PipeWire) e X11.

---

## 4. Experiência de Utilização (UX) e Gestão de Energia no Android

- [ ] **Preservar optimização de bateria / WakeLock inteligente**
  - Orientar o utilizador com um aviso claro caso o fabricante (Xiaomi, Samsung, etc.) esteja a suspender o serviço em segundo plano durante transmissões longas.
- [ ] **Atalhos directos por dispositivo recente (Pin / Favoritos)**
  - Fixar o PC principal no topo ou criar atalho no ecrã inicial do Android para ligar em 1 toque.
- [x] **Reprodutor de vídeo em ecrã inteiro imersivo**
  - Esconder barras do sistema e botões automaticamente após 3 segundos, com suporte a rotação e ajuste/preenchimento por toque duplo.
- [x] **Controlos rápidos na notificação e ecrã de bloqueio**
  - Acções de **Silenciar / Retomar** e **Parar** directamente na notificação persistente do serviço em segundo plano.
- [x] **Quick Settings Tile (Atalho no painel rápido do Android)**
  - Activar ou parar o **SinalLivre** directamente a partir dos atalhos rápidos da barra de estado do Android.
- [x] **Histórico de ligações recentes**
  - Guardar os últimos IPs/computadores utilizados para ligação rápida com 1 toque.
- [x] **Ligação por QR Code**
  - Gerar QR Code discreto no modo *Receptor* para leitura instantânea pela câmara do emissor.

---

## 5. Segurança, Rede e Comunidade Open Source

- [ ] **PIN de emparelhamento e encriptação do tráfego (TLS)**
  - Em redes Wi-Fi públicas ou partilhadas, autenticar os dispositivos com código PIN de 4–6 dígitos e cifrar o túnel (essencial antes de activar partilha de ecrã Android e controlo remoto).
- [ ] **Ligação por cabo USB (ADB Reverse / USB Tethering automático)**
  - Oferecer modo com fio automático via USB para latência próxima de zero quando o Wi-Fi estiver congestionado.
- [x] **Workflow de CI no GitHub Actions**
  - Compilação automática (`assembleDebug`) e execução de testes unitários a cada *Pull Request*.
- [x] **Testes unitários adicionais**
  - Cobertura para `JitterBuffer`, alinhamento de áudio PCM, descoberta de rede e gestão de ligações.
- [x] **Publicação de APK nas Releases do GitHub**
  - Geração automatizada do APK nas *Releases* para instalação directa.

---

## Como Contribuir

1. Faça um **Fork** do repositório (`https://github.com/Djosekispy/audiobridge-wifi`).
2. Crie uma branch descritiva (`git checkout -b feat/nome-da-melhoria`).
3. Mantenha o código limpo, modular e alinhado com a interface minimalista da aplicação.
4. Abra um **Pull Request** a descrever a alteração realizada e como testá-la.
