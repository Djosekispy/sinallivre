# SinalLivre 📡⚡

> *Anteriormente conhecido como AudioBridge.*

**SinalLivre** é uma aplicação Android nativa desenvolvida em **Kotlin** e **Jetpack Compose (Material 3)** com clientes nativos para **Linux** e **Windows**, que permite partilhar **áudio** e **vídeo (ecrã)** em tempo real através da rede Wi-Fi local, Hotspot ou cabo USB — sem Bluetooth e sem precisar de internet.

Com o **SinalLivre**, pode transformar qualquer telemóvel Android numa **coluna sem fios**, num **ecrã secundário para ver o computador em ecrã inteiro** ou num **sistema de áudio directo entre telemóveis**.

---

## 🎯 Visão Geral dos Modos

| Direcção | Conteúdo Suportado | Como Funciona |
| :--- | :--- | :--- |
| **PC → Telemóvel(is)** | **Só Áudio**, **Áudio + Vídeo (Ecrã)** ou **Só Vídeo** | O computador escolhe o que quer transmitir e um ou mais telemóveis recebem em directo por TCP. |
| **Telemóvel → Telemóvel(is)** | **Áudio do Sistema** ou **Microfone** | O emissor captura o som interno ou mic e envia em tempo real por UDP (unicast, vários IPs ou Broadcast). |
| **Telemóvel → PC** *(em melhoria)* | **Microfone sem fios** | O telemóvel envia o microfone para o PC (no Linux cria fonte virtual; ver melhorias planeadas em [`sugests.md`](sugests.md)). |

---

## 🌟 Principais Funcionalidades

### 🎬 Reprodutor de Vídeo Imersivo no Telemóvel (PC → Android)
- **Ecrã Inteiro Automático**: Ao receber vídeo do computador, a aplicação oculta a barra superior, a navegação inferior e as barras do sistema para maximizar a área útil.
- **Controlos Auto-Ocultáveis**: Todos os botões desaparecem automaticamente após **3 segundos**, deixando apenas o vídeo no ecrã (toque simples mostra/esconde os controlos).
- **Ajustar / Preencher & Rotação**: Toque duplo (ou botão no topo) alterna entre ajustar à proporção original do PC e preencher o ecrã; botão dedicado alterna entre retrato e paisagem sem reiniciar o fluxo.
- **Controlo de Som Nativo**: O volume é ajustado directamente pelos botões físicos do próprio telemóvel.

### 🔊 Transmissão de Áudio de Baixa Latência
- **Selecção de Fonte no Emissor**: **Áudio do Sistema** (`AudioPlaybackCapture`) ou **Microfone** em tempo real (`AudioRecord`).
- **Múltiplos Receptores em Simultâneo**:
  - **PC → Vários Telemóveis**: O computador transmite em paralelo para todos os telemóveis ligados.
  - **Telemóvel → Vários Telemóveis**: Aceita IPs separados por vírgula (`192.168.1.20, 192.168.1.21`), botão **`+`** na aba **Canais**, ou **Broadcast** na sub-rede Wi-Fi.
- **Desempenho & Persistência**: `JitterBuffer` para pacotes UDP, streams TCP alinhados por frame estéreo, `AudioTrack` em modo `PERFORMANCE_MODE_LOW_LATENCY`, além de `WakeLock`, `WifiLock` e `MulticastLock` em serviços de primeiro plano.

### 🔍 Ligação Rápida e Experiência Android
- **Descoberta Automática (mDNS / NSD + Beacon UDP)**: A aba **Canais** detecta automaticamente receptores Android e computadores na mesma rede, indicando se o PC está a partilhar *Só Áudio*, *Áudio + Vídeo* ou *Só Vídeo*.
- **Modo Público vs. Privado**: Anuncie o receptor com nome de canal personalizado ou mantenha-o oculto aceitando apenas IP directo.
- **QR Code & Recentes**: Gere um QR Code no Receptor, leia pela câmara no Emissor e volte a ligar-se aos últimos dispositivos com 1 toque.
- **Controlos Rápidos**: Acções de *Silenciar / Retomar* e *Parar* na notificação persistente + **Quick Settings Tile** no painel rápido do Android.
- **Layout Adaptável**: Interface Material 3 responsiva para telemóveis, dobráveis e tablets.

---

## 🛠️ Arquitectura Técnica

- **Android**: Kotlin, Jetpack Compose (Material 3), `MediaCodec` (descodificação H.264 por hardware em `TextureView`), `AudioTrack`, `AudioRecord` / `AudioPlaybackCapture`.
- **Linux (`pc/audiobridge_linux.sh`)**: Bash + Python 3 (GTK 3 / Tkinter), áudio nativo via `parec` / `pacat` / `pactl` (PulseAudio/PipeWire), captura de ecrã **Wayland** (`org.freedesktop.portal.ScreenCast` + PipeWire + GStreamer `x264enc`) e **X11** (`ffmpeg x11grab`).
- **Windows (`pc/AudioBridgeWin.ps1`)**: PowerShell + C#/WinForms nativo (Tray Icon sem instalações), captura de áudio WASAPI loopback, captura de ecrã H.264 via `ffmpeg.exe` (`gdigrab`) com fallback nativo GDI+ JPEG.
- **Formato de Áudio**: PCM 16-bit, 44100 Hz, Estéreo.
- **Formato de Vídeo**: H.264 Annex-B (`ABH4`) ou frames JPEG (`ABJP`) com cabeçalho binário de 8 bytes.
- **Portas de Rede**:
  - `5000` (`UDP` / `TCP`): Áudio em tempo real (UDP telemóvel ↔ telemóvel/mic; TCP PC → telemóvel).
  - `5001` (`UDP`): Beacon de descoberta na rede local (anuncia nome, modo de conteúdo e porta de vídeo).
  - `5002` (`TCP`): Fluxo de vídeo (PC → telemóvel).

---

## 📱 Requisitos

1. **Android**: Dispositivo com **Android 10 (API 29)** ou superior.
2. **Rede**: Dispositivos ligados à **mesma rede Wi-Fi**, **Hotspot Wi-Fi**, ou **cabo USB** (via `adb forward`).
3. **Permissões Android**: Gravação de áudio (`RECORD_AUDIO`), captura de ecrã (`MediaProjection` no Emissor), câmara (opcional, apenas para ler QR Code) e notificações.
4. **No PC**:
   - **Windows 10/11**: Zero instalações obrigatórias (para vídeo H.264 mais fluido recomenda-se `ffmpeg` no `PATH` ou na pasta `pc/`; sem `ffmpeg` usa fallback JPEG nativo).
   - **Linux**: PulseAudio ou PipeWire (`parec`, `pacat`, `pactl`) e Python 3. Para vídeo em **Wayland**, recomenda-se `gstreamer1.0-pipewire` e `gstreamer1.0-plugins-ugly`; em **X11**, recomenda-se `ffmpeg`.

---

## 🚀 Como Compilar e Instalar

### No Android
1. Clone o repositório:
   ```bash
   git clone https://github.com/Djosekispy/audiobridge-wifi.git
   cd audiobridge-wifi
   ```
2. Abra o projecto no **Android Studio (Ladybug ou mais recente)** ou compile via terminal:
   ```bash
   ./gradlew assembleDebug
   ./gradlew :app:testDebugUnitTest
   ```
3. Instale o APK no dispositivo — ou descarregue uma versão pronta na secção **Releases** do GitHub (gerada automaticamente em tags `v*` via `.github/workflows/release.yml`).

### No Linux (PC)
Na raiz do repositório, execute o instalador para criar o atalho gráfico no menu de aplicações / Área de Trabalho e o comando no terminal:
```bash
chmod +x pc/audiobridge_linux.sh pc/instalar_linux.sh
./pc/instalar_linux.sh
```
*(Para actualizar após puxar novidades, volte a executar `./pc/instalar_linux.sh`. Para remover: `./pc/audiobridge_linux.sh --uninstall`.)*

### No Windows (PC)
Não precisa de instalar programas nem dependências Python. Na pasta `pc/` existem duas formas de iniciar:

1. **Modo Gráfico na Barra de Tarefas (Tray Icon — recomendado)**:
   - Faça duplo clique em **`pc/Iniciar_AudioBridge_PC.bat`** (ou clique com o botão direito em `pc/AudioBridgeWin.ps1` → *Executar com o PowerShell*).
   - Aparecerá o ícone do **SinalLivre PC** junto ao relógio do Windows com opções para escolher **Só Áudio**, **Áudio + Vídeo (Ecrã)** ou **Só Vídeo (Ecrã)**, copiar o IP ou enviar para IPs específicos.
2. **Via PowerShell / Terminal**:
   ```powershell
   powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1
   powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1 -NoTray -Content audio_video
   powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1 -NoTray -Content video
   powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1 -Connect "192.168.1.45,192.168.1.46"
   powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1 -MicMode
   ```
- *(Opcional para vídeo H.264 mais fluido)*: coloque o `ffmpeg.exe` na pasta `pc\` ou no `PATH` do sistema; caso contrário, o Windows usa automaticamente captura JPEG nativa via GDI+.
- *(Nota de rede)*: se o telemóvel não encontrar o computador ou não ligar, confirme que a rede Wi-Fi está definida como **Privada** no Windows e permita o PowerShell na **Firewall do Windows** (portas TCP `5000`/`5002` e UDP `5001`).

---

## 📖 Instruções de Utilização

### 1. Partilhar Áudio e/ou Vídeo do PC para o Telemóvel (PC → Android)
- **No Linux**:
  - Interface gráfica: `./pc/audiobridge_linux.sh --gui` (ou abra **SinalLivre PC** pelo ícone instalado) e seleccione **Só Áudio**, **Áudio + Vídeo (Ecrã)** ou **Só Vídeo (Ecrã)**.
  - Terminal:
    ```bash
    ./pc/audiobridge_linux.sh                # Só Áudio (padrão)
    ./pc/audiobridge_linux.sh --audio-video  # Áudio + Vídeo (ecrã)
    ./pc/audiobridge_linux.sh --video        # Só Vídeo (ecrã)
    ```
  - Em sessões **Wayland**, o sistema abrirá o diálogo nativo do ambiente gráfico para autorizar e escolher o monitor/janela a partilhar.
- **No Windows**:
  - Abra **`pc/Iniciar_AudioBridge_PC.bat`** → clique no ícone do **SinalLivre PC** na barra de tarefas → **Conteudo (PC -> Telemovel)** → escolha *So Audio*, *Audio + Video (Ecra)* ou *So Video (Ecra)*.
  - Ou execute em consola: `powershell -ExecutionPolicy Bypass -File pc\AudioBridgeWin.ps1 -NoTray -Content audio_video`
- **No Telemóvel**:
  - Abra a aba **Canais** e toque no seu computador (ou vá a **Receptor → Computador**, introduza o IP do PC e prima **Ouvir**).
- **Via Cabo USB (latência mínima)**:
  ```bash
  adb forward tcp:5000 tcp:5000
  adb forward tcp:5002 tcp:5002
  ```
  No telemóvel, ligue-se a `127.0.0.1` em **Receptor → Computador**.

### 2. Transmitir Áudio entre Telemóveis (Telemóvel → Telemóvel)
1. **No Receptor**: Vá a **Receptor → Telemóvel**, active **Canal público** (ou copie o IP mostrado) e prima **Ouvir**.
2. **No Emissor**: Escolha **Áudio do Sistema** ou **Microfone**, seleccione o receptor na aba **Canais** (ou leia o QR Code / introduza o IP / toque no ícone **Broadcast**) e prima **Emitir**.

### 3. Telemóvel como Microfone para o PC *(experimental)*
- **Linux**: `./pc/audiobridge_linux.sh --mic`
- **Windows**: Ícone da barra de tarefas → **Modo** → **Telemóvel -> PC (Microfone)**
- **Android**: Aba **Canais** → toque em **Microfone no PC** (ou **Emissor → Microfone**).

---

## ⚡ Dicas para Melhor Desempenho

- **Prefira Wi-Fi de 5 GHz ou Hotspot Directo**: Reduz significativamente o *jitter* e evita engasgos em vídeo 1080p e áudio de baixa latência.
- **Desactive o Bluetooth se houver cortes**: Em dispositivos com antena partilhada Wi-Fi/Bluetooth, desligar o Bluetooth estabiliza o tráfego UDP.
- **Wayland no Ubuntu/Fedora**: Instale `gstreamer1.0-pipewire` e `gstreamer1.0-plugins-ugly` para captura de ecrã nativa sem ecrã preto.

---

## 🗺️ Próximos Passos & Contribuições

Consulte o ficheiro **[`sugests.md`](sugests.md)** para ver a lista detalhada de tarefas por fazer e melhorias planeadas (como correcção do atraso/som no modo Microfone Telemóvel → PC, partilha de ecrã do telemóvel para o PC, controlo remoto e refinamento de design).

---

## 🔒 Protecção de Conteúdos (DRM)

Algumas aplicações Android (como plataformas de streaming protegidas, aplicações bancárias ou chamadas) bloqueiam nativamente a captura de áudio por `AudioPlaybackCapture` por motivos de segurança. Nesses casos, o sistema Android envia silêncio ao emissor.

---

## 📄 Licença

Este projecto está licenciado sob a licença MIT — consulte o ficheiro [LICENSE](LICENSE) para mais detalhes.
