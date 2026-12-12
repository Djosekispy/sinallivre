# Sugestões e Roadmap de Contribuições — SinalLivre 📡⚡

Este documento reúne as tarefas em aberto e melhorias planeadas para o **SinalLivre** (anteriormente *AudioBridge*). Se quiser contribuir para o projecto, escolha um dos itens abaixo, abra uma *Issue* a indicar que vai trabalhar nele (para evitar trabalho duplicado) e envie o seu *Pull Request*.

> **Princípio do projecto:** manter a interface elegante, intuitiva e leve, sem sobrecarga visual, com foco em baixa latência e zero dependência da internet.

---

## 🔥 Prioridades Actuais (Implementadas)

- [x] **Corrigir transmissão de áudio do telemóvel para o PC (Delay elevado e ausência de som)**
  - Resolvido com captura baixa latência no Android, desactivação de *mute* + loopback a 100% no Linux, `waveOutSetVolume` no Windows e drenagem de fila UDP (*backlog* descartado mantendo apenas os pacotes mais recentes para `<= 40 ms` de latência).
- [x] **Partilha de ecrã do telemóvel para o PC**
  - Captura de ecrã no Android (`MediaProjection` + H.264 `MediaCodec` com *fallback* JPEG automático na porta TCP `5002`) com escolha de *Só Áudio*, *Áudio + Ecrã* ou *Só Ecrã* e janela receptora nativa em Linux (GTK) e Windows (WinForms).
- [x] **Controlo remoto do telemóvel a partir do computador (durante a partilha de ecrã)**
  - Clique (*Tap*), deslize (*Swipe*), navegação global (*Voltar*, *Início*, *Recentes*), *Backspace* e envio de texto a partir do rato/teclado do computador na mesma ligação TCP.
  - **Requisitos adicionais no Android (informar claramente o utilizador):**
    - Activar o **Serviço de Acessibilidade (`SinalLivreAccessibilityService`)** em *Definições → Acessibilidade → SinalLivre* para injectar gestos e texto, **ou** usar **Depuração USB / Sem Fios (ADB)** caso pretenda controlo sobre ecrãs protegidos.
    - Exige confirmação explícita no diálogo de consentimento antes de iniciar cada sessão com controlo remoto.
- [x] **Elevação do Design da Aplicação (UI/UX Profissional)**
  - Novo medidor animado de sinal (`AudioSignalMeter`), barra de estado em directo (*EMISSÃO*/*ACTIVO*), cartões renovados nos separadores *Emissor*, *Receptor*, *Canais* e *Recentes*, e estados vazios melhorados.
- [x] **Modo TV / Monitorização de Sala no PC (PC → PC — Apoio a Provas Práticas)**
  - Receptor dedicado no Linux (`--tv`) e Windows (`-TvMode` / barra de tarefas) para listar PCs na rede, alternar rapidamente entre postos e ouvir o sistema ou microfone de cada máquina.

---

## 📺 Modo TV e Monitorização de Sala (PC → PC)

Funcionalidade pensada para **laboratórios, aulas e provas práticas**, permitindo que um computador central (ex.: **PC do professor**) acompanhe vários computadores na rede local sem depender de internet:

- [x] **Lista de Dispositivos Activos & Troca Rápida ("Modo TV / Zapping")**
  - Descoberta automática na sub-rede (UDP `5001`), ligação manual por IP e troca instantânea com botões **◀ Anterior / Seguinte ▶** ou pelas setas do teclado (`←` / `→`).
- [x] **Visualização de Ecrã + Selecção de Áudio (Sistema ou Microfone)**
  - Permite alternar por posto entre **Silêncio**, **Áudio do PC (`5000`)** ou **Microfone do PC (`5004`)**.
- [ ] **Modo Mosaico / Grelha de Miniaturas (Opcional)**
  - Exibir uma grelha com pré-visualizações leves (ex.: 1–2 FPS para poupar largura de banda da rede escolar) de vários computadores ao mesmo tempo, abrindo em ecrã inteiro ao clicar num posto específico.
- [x] **Controlo de Banda e Latência por Rede Local**
  - Transmissão do microfone (`5004`) e leitura de vídeo em alta fluidez activadas sob demanda apenas para o posto actualmente em foco.
- [x] **Segurança, Privacidade e Código de Sala**
  - **Código de Sala / PIN do Supervisor (`--pin` / `-Pin`)**: Handshake TCP autenticado por PIN nos streams de áudio, vídeo e microfone.
  - **Indicador Visível no PC do Estudante**: Aviso permanente na interface Linux e notificação na barra de tarefas do Windows durante partilha de ecrã.
  - **Captura de Evidência Pontual (Snapshot)**: Botão **Captura** no Modo TV para guardar imagem JPEG datada do ecrã observado.

---

## 1. Vídeo, Sincronização e Transmissão

- [x] **Partilha de vídeo (ecrã) do PC para o telemóvel com modo reprodutor imersivo**
  - Suporte a *Só Áudio*, *Áudio + Vídeo* e *Só Vídeo* no Linux (Wayland Portal + PipeWire/GStreamer e X11) e Windows, com reprodutor Android em ecrã inteiro e controlos auto-ocultáveis.
- [x] **Sincronização Áudio/Vídeo (A/V Sync com timestamps)**
  - Controlador `AvSyncController` com estimativa EMA de deriva de relógio, pacotes `ABTS` no protocolo de vídeo alinhados com os *timestamps* do áudio UDP e cadência/descarte inteligente de quadros não-chave.
- [x] **Bitrate e FPS adaptativos consoante a qualidade do Wi-Fi**
  - `AdaptiveVideoController` ajusta dinamicamente *bitrate* do `MediaCodec`, FPS alvo (`12–30 FPS`) e qualidade JPEG em 4 patamares consoante a latência de envio TCP no Android e no Windows.
- [x] **Partilha de vídeo entre telemóveis (Telemóvel → Telemóvel)**
  - Receptor Android em rede local escuta vídeo na porta TCP `5003` em simultâneo com o áudio, com suporte a rotação (`ABRS`), reprodutor imersivo e emissão em *Áudio + Ecrã* ou *Só Ecrã* entre dois telemóveis.
- [x] **Suporte a descodificação/codificação HEVC (H.265) opcional**
  - Negociação automática `CAPS:H264,HEVC,TS`, pacotes `ABH5` com extracção de `VPS/SPS/PPS`, opção *Alta eficiência (HEVC)* quando suportado por hardware e *fallback* automático para H.264/JPEG (Android, Linux e Windows).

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
- [x] **Telemóvel como Microfone e Partilha de Ecrã para o PC**
  - Usar o modo *Emissor* do Android para enviar som/microfone em baixa latência e/ou o ecrã do telemóvel para o computador, com controlo remoto opcional.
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
  - Em redes Wi-Fi públicas ou partilhadas, autenticar dispositivos Android ↔ PC com código PIN e cifrar os túneis TCP/UDP com TLS *(o PIN de sala opcional já está implementado para o Modo TV PC → PC)*.
- [ ] **Ligação por cabo USB (ADB Reverse / USB Tethering automático)**
  - Oferecer modo com fio automático via USB para latência próxima de zero quando o Wi-Fi estiver congestionado.
- [x] **Workflow de CI no GitHub Actions**
  - Compilação automática (`assembleDebug`) e execução de testes unitários a cada *Pull Request*.
- [x] **Testes unitários adicionais**
  - Cobertura para `JitterBuffer`, alinhamento de áudio PCM, descoberta de rede (beacons `AUDIOBRIDGE_PC` / `AUDIOBRIDGE_PC_MIC`), `RemoteControlCommand` e gestão de ligações.
- [x] **Publicação de APK nas Releases do GitHub**
  - Geração automatizada do APK nas *Releases* para instalação directa.

---

## Como Contribuir

1. Faça um **Fork** do repositório (`https://github.com/Djosekispy/audiobridge-wifi`).
2. Crie uma branch descritiva (`git checkout -b feat/nome-da-melhoria`).
3. Mantenha o código limpo, modular e alinhado com a interface minimalista da aplicação.
4. Abra um **Pull Request** a descrever a alteração realizada e como testá-la.
