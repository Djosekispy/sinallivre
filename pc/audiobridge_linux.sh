#!/usr/bin/env bash
# ==============================================================================
# AudioBridge Linux Native — Zero dependências externas (PulseAudio / PipeWire)
# Utiliza apenas parec, pacat e pactl nativos do sistema (+ Python3 stdlib/GTK).
#
# Modos:
#   ./audiobridge_linux.sh              -> PC -> Telemóvel(is) (Servidor + aba Canais)
#   ./audiobridge_linux.sh --connect IP -> Envia directamente para 1 ou mais IPs (ex: IP1,IP2)
#   ./audiobridge_linux.sh --mic        -> Cria microfone virtual "AudioBridge_Microfone" no Linux
#   ./audiobridge_linux.sh --gui        -> Abre a janela/ícone gráfico com Reload de IP
#   ./audiobridge_linux.sh --install    -> Instala no sistema com ícone clicável
#   ./audiobridge_linux.sh --uninstall  -> Remove a instalação e os atalhos locais
# ==============================================================================

set -euo pipefail

SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"

INSTALL_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/audiobridge"
BIN_DIR="$HOME/.local/bin"
APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps"
INSTALLED_SCRIPT="$INSTALL_DIR/audiobridge_linux.sh"
INSTALLED_ICON="$ICON_DIR/audiobridge.svg"
DESKTOP_FILENAME="audiobridge.desktop"

PORT="${PORT:-5000}"
VIDEO_PORT="${VIDEO_PORT:-5002}"
BEACON_PORT=5001
PC_NAME="$(hostname 2>/dev/null || echo 'Linux-PC')"
MODE="serve"
CONTENT_MODE="audio"
CONNECT_IPS=""
CUSTOM_DEVICE=""

# Garante ligação correcta ao servidor PulseAudio/PipeWire mesmo quando aberto por ícone gráfico
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [[ -z "${PULSE_SERVER:-}" && -S "${XDG_RUNTIME_DIR}/pulse/native" ]]; then
    export PULSE_SERVER="unix:${XDG_RUNTIME_DIR}/pulse/native"
fi
export PULSE_LATENCY_MSEC="${PULSE_LATENCY_MSEC:-20}"

usage() {
    cat <<EOF
Uso: $0 [OPÇÃO]

Modos de execução:
  (sem argumentos)      PC -> Telemóvel(is) no terminal (Descoberta na aba Canais)
  --gui                 Abre a interface gráfica com selector Áudio/Vídeo e Reload de IP
  --interactive         Menu interactivo no terminal com opção de Reload de IP e Conteúdo
  --connect IP1,IP2     Envia áudio directamente para os IPs indicados
  --mic                 Usa o telemóvel como microfone sem fios no PC
  --audio               Transmite só áudio do PC (padrão)
  --audio-video         Transmite áudio + vídeo (ecrã do PC via ffmpeg)
  --video               Transmite só vídeo (ecrã do PC via ffmpeg)
  --content MODO        Define o conteúdo: audio, audio_video ou video
  --device FONTE        Define manualmente a saída (sink) ou fonte monitor PulseAudio/PipeWire
  --port PORTA          Porta TCP/UDP de áudio (padrão: 5000)
  --video-port PORTA    Porta TCP de vídeo (padrão: 5002)
  --name NOME           Nome do computador anunciado na rede (padrão: $PC_NAME)

Instalação no sistema:
  --install             Instala o AudioBridge em ~/.local e cria ícone clicável
  --uninstall           Remove o AudioBridge instalado e o ícone clicável
  -h, --help            Mostra esta ajuda
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mic)
            MODE="mic"
            shift
            ;;
        --gui)
            MODE="gui"
            shift
            ;;
        --interactive)
            MODE="interactive"
            shift
            ;;
        --install)
            MODE="install"
            shift
            ;;
        --uninstall)
            MODE="uninstall"
            shift
            ;;
        --serve)
            MODE="serve"
            shift
            ;;
        --audio)
            CONTENT_MODE="audio"
            shift
            ;;
        --audio-video)
            CONTENT_MODE="audio_video"
            shift
            ;;
        --video)
            CONTENT_MODE="video"
            shift
            ;;
        --content)
            case "${2:-audio}" in
                audio|audio_video|video)
                    CONTENT_MODE="$2"
                    ;;
                *)
                    echo "[!] Conteúdo inválido '$2'. Use: audio, audio_video ou video."
                    exit 1
                    ;;
            esac
            shift 2
            ;;
        --connect)
            MODE="push"
            CONNECT_IPS="${2:-}"
            shift 2
            ;;
        --device)
            CUSTOM_DEVICE="${2:-}"
            shift 2
            ;;
        --port)
            PORT="${2:-5000}"
            shift 2
            ;;
        --video-port)
            VIDEO_PORT="${2:-5002}"
            shift 2
            ;;
        --name)
            PC_NAME="${2:-$PC_NAME}"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[!] Opção desconhecida: $1"
            usage
            exit 1
            ;;
    esac
done

install_desktop_files() {
    mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$APPS_DIR" "$ICON_DIR"

    cp -f "$SCRIPT_PATH" "$INSTALLED_SCRIPT"
    chmod +x "$INSTALLED_SCRIPT"

    if [[ -f "$SCRIPT_DIR/audiobridge.svg" ]]; then
        cp -f "$SCRIPT_DIR/audiobridge.svg" "$INSTALLED_ICON"
        cp -f "$SCRIPT_DIR/audiobridge.svg" "$INSTALL_DIR/audiobridge.svg"
    elif [[ ! -f "$INSTALLED_ICON" ]]; then
        cat > "$INSTALLED_ICON" <<'SVGEOF'
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128">
  <rect x="8" y="8" width="112" height="112" rx="28" fill="#2563EB"/>
  <rect x="34" y="54" width="10" height="28" rx="5" fill="#FFFFFF"/>
  <rect x="49" y="40" width="10" height="52" rx="5" fill="#FFFFFF"/>
  <rect x="64" y="30" width="10" height="68" rx="5" fill="#FFFFFF"/>
  <rect x="79" y="44" width="10" height="44" rx="5" fill="#FFFFFF"/>
  <circle cx="96" cy="34" r="7" fill="#34D399"/>
</svg>
SVGEOF
        cp -f "$INSTALLED_ICON" "$INSTALL_DIR/audiobridge.svg"
    fi

    cat > "$BIN_DIR/audiobridge" <<EOF
#!/usr/bin/env bash
exec "$INSTALLED_SCRIPT" "\$@"
EOF
    chmod +x "$BIN_DIR/audiobridge"

    local desktop_file="$APPS_DIR/$DESKTOP_FILENAME"
    cat > "$desktop_file" <<EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=AudioBridge PC
GenericName=Coluna e Microfone Sem Fios
Comment=Transmitir áudio do PC para o telemóvel ou usar o telemóvel como microfone via Wi-Fi
Exec=$BIN_DIR/audiobridge --gui
Icon=$INSTALLED_ICON
Terminal=false
Categories=AudioVideo;Audio;Network;
Keywords=Audio;Speaker;Microphone;WiFi;Streaming;
StartupNotify=true
StartupWMClass=audiobridge
EOF
    chmod +x "$desktop_file"

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi
    if command -v gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -f -t "${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor" >/dev/null 2>&1 || true
    fi

    local desktop_dir=""
    if command -v xdg-user-dir >/dev/null 2>&1; then
        desktop_dir="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    fi
    if [[ -z "$desktop_dir" && -d "$HOME/Desktop" ]]; then
        desktop_dir="$HOME/Desktop"
    elif [[ -z "$desktop_dir" && -d "$HOME/Área de Trabalho" ]]; then
        desktop_dir="$HOME/Área de Trabalho"
    fi

    if [[ -n "$desktop_dir" && -d "$desktop_dir" && "$desktop_dir" != "$HOME" ]]; then
        local desktop_shortcut="$desktop_dir/$DESKTOP_FILENAME"
        cp -f "$desktop_file" "$desktop_shortcut"
        chmod +x "$desktop_shortcut"
        if command -v gio >/dev/null 2>&1; then
            gio set "$desktop_shortcut" metadata::trusted true >/dev/null 2>&1 || true
        fi
        echo "[✓] Ícone clicável criado na Área de Trabalho: $desktop_shortcut"
    fi

    echo "[✓] AudioBridge instalado com sucesso!"
    echo "    Aplicação : $desktop_file"
    echo "    Comando   : $BIN_DIR/audiobridge"
    echo "    Ícone     : $INSTALLED_ICON"
    if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
        echo "    Nota: para usar o comando 'audiobridge' no terminal, adicione ~/.local/bin ao PATH."
    fi
}

uninstall_desktop_files() {
    rm -f "$APPS_DIR/$DESKTOP_FILENAME" "$BIN_DIR/audiobridge" "$INSTALLED_ICON"
    rm -rf "$INSTALL_DIR"

    local desktop_dir=""
    if command -v xdg-user-dir >/dev/null 2>&1; then
        desktop_dir="$(xdg-user-dir DESKTOP 2>/dev/null || true)"
    fi
    for candidate in "$desktop_dir" "$HOME/Desktop" "$HOME/Área de Trabalho"; do
        if [[ -n "$candidate" && -f "$candidate/$DESKTOP_FILENAME" ]]; then
            rm -f "$candidate/$DESKTOP_FILENAME"
        fi
    done

    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi
    echo "[✓] AudioBridge removido do sistema."
}

if [[ "$MODE" == "install" ]]; then
    install_desktop_files
    exit 0
fi

if [[ "$MODE" == "uninstall" ]]; then
    uninstall_desktop_files
    exit 0
fi

for cmd in pactl parec pacat; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "[!] Comando '$cmd' não encontrado. Instale pulseaudio-utils ou pipewire-pulse."
        exit 1
    fi
done

if ! command -v python3 >/dev/null 2>&1; then
    echo "[!] python3 (biblioteca padrão do sistema) é necessário para gestão de sockets TCP/UDP."
    exit 1
fi

SINK_MOD_ID=""
SRC_MOD_ID=""

cleanup() {
    if [[ -n "$SRC_MOD_ID" ]]; then
        LC_ALL=C pactl unload-module "$SRC_MOD_ID" >/dev/null 2>&1 || true
    fi
    if [[ -n "$SINK_MOD_ID" ]]; then
        LC_ALL=C pactl unload-module "$SINK_MOD_ID" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT INT TERM

get_local_ips() {
    python3 - <<'PYEOF'
import ipaddress, shutil, socket, subprocess

results = []
seen = set()

def prio(iface, ip):
    low = (iface or "").lower()
    if low.startswith(("wl", "wifi", "wlp", "wlo")):
        return 0
    if low.startswith(("en", "eth", "eno", "enp", "ens", "usb", "rndis")):
        return 1
    if low.startswith(("docker", "br-", "veth", "virbr", "vmnet", "vbox", "tun", "tap", "wg", "zt")):
        return 3
    return 2

if shutil.which("ip"):
    try:
        out = subprocess.check_output(["ip", "-4", "-o", "addr", "show", "scope", "global", "up"], universal_newlines=True, stderr=subprocess.DEVNULL)
        items = []
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 4:
                iface = parts[1]
                ip = parts[3].split("/")[0]
                if not ip.startswith("127.") and ip not in seen:
                    seen.add(ip)
                    items.append((prio(iface, ip), ip))
        items.sort(key=lambda x: x[0])
        results = [x[1] for x in items]
    except Exception:
        pass

if not results and shutil.which("hostname"):
    try:
        out = subprocess.check_output(["hostname", "-I"], universal_newlines=True, stderr=subprocess.DEVNULL)
        for tok in out.split():
            try:
                addr = ipaddress.IPv4Address(tok)
                if not addr.is_loopback and tok not in seen:
                    seen.add(tok)
                    results.append(tok)
            except ValueError:
                pass
    except Exception:
        pass

if not results:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        if ip and not ip.startswith("127."):
            results.append(ip)
    except Exception:
        pass

print(", ".join(results) if results else "127.0.0.1")
PYEOF
}

resolve_monitor_source() {
    local requested="${1:-}"

    if [[ -n "$requested" ]]; then
        if [[ "$requested" == *.monitor || "$requested" == "@DEFAULT_MONITOR@" ]]; then
            echo "$requested"
            return 0
        fi
        local candidate="${requested}.monitor"
        if LC_ALL=C pactl list short sources 2>/dev/null | awk '{print $2}' | grep -Fxq "$candidate"; then
            echo "$candidate"
            return 0
        fi
        echo "$requested"
        return 0
    fi

    local default_sink=""
    # 1. pactl get-default-sink (PulseAudio 15+ / PipeWire)
    default_sink="$(LC_ALL=C LANG=C LANGUAGE=C pactl get-default-sink 2>/dev/null | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)"
    if [[ "$default_sink" == "@DEFAULT_SINK@" || "$default_sink" == "(null)" || "$default_sink" == "none" || "$default_sink" == "auto_null" ]]; then
        default_sink=""
    fi

    # 2. Fallback para pactl info em inglês forçado (PulseAudio 12/13/14 no Ubuntu/Mint)
    if [[ -z "$default_sink" ]]; then
        default_sink="$(LC_ALL=C LANG=C LANGUAGE=C pactl info 2>/dev/null | awk -F': ' '/^Default Sink:/ {print $2; exit}' | tr -d '\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' || true)"
        if [[ "$default_sink" == "@DEFAULT_SINK@" || "$default_sink" == "(null)" || "$default_sink" == "none" || "$default_sink" == "auto_null" ]]; then
            default_sink=""
        fi
    fi

    # 3. Se o sink padrão existir, valida se há .monitor correspondente
    if [[ -n "$default_sink" ]]; then
        local mon="${default_sink}.monitor"
        local sources_list
        sources_list="$(LC_ALL=C LANG=C LANGUAGE=C pactl list short sources 2>/dev/null | awk '{print $2}' || true)"
        if [[ -z "$sources_list" ]] || echo "$sources_list" | grep -Fxq "$mon"; then
            echo "$mon"
            return 0
        fi
    fi

    # 4. Fallback pela lista de sinks activos (RUNNING > IDLE > SUSPENDED > qualquer não-nulo)
    local sinks_table
    sinks_table="$(LC_ALL=C LANG=C LANGUAGE=C pactl list short sinks 2>/dev/null || true)"
    if [[ -n "$sinks_table" ]]; then
        local best_sink=""
        for state in RUNNING IDLE SUSPENDED ""; do
            if [[ -n "$state" ]]; then
                best_sink="$(echo "$sinks_table" | awk -v st="$state" '$2 !~ /^AudioBridge_VirtualMic_Sink$/ && $2 != "auto_null" && $NF == st {print $2; exit}')"
            else
                best_sink="$(echo "$sinks_table" | awk '$2 !~ /^AudioBridge_VirtualMic_Sink$/ && $2 != "auto_null" {print $2; exit}')"
            fi
            if [[ -n "$best_sink" ]]; then
                echo "${best_sink}.monitor"
                return 0
            fi
        done
    fi

    # 5. Fallback directo pela lista de sources .monitor
    local sources_table
    sources_table="$(LC_ALL=C pactl list short sources 2>/dev/null || true)"
    if [[ -n "$sources_table" ]]; then
        local best_mon=""
        for state in RUNNING IDLE SUSPENDED ""; do
            if [[ -n "$state" ]]; then
                best_mon="$(echo "$sources_table" | awk -v st="$state" '$2 ~ /\.monitor$/ && $2 !~ /^AudioBridge_VirtualMic_Sink\.monitor$/ && $NF == st {print $2; exit}')"
            else
                best_mon="$(echo "$sources_table" | awk '$2 ~ /\.monitor$/ && $2 !~ /^AudioBridge_VirtualMic_Sink\.monitor$/ {print $2; exit}')"
            fi
            if [[ -n "$best_mon" ]]; then
                echo "$best_mon"
                return 0
            fi
        done
    fi

    # 6. Último recurso: @DEFAULT_MONITOR@ se o servidor Pulse/PipeWire estiver a responder
    if LC_ALL=C pactl info >/dev/null 2>&1; then
        echo "@DEFAULT_MONITOR@"
        return 0
    fi

    return 1
}

if [[ "$MODE" == "gui" || "$MODE" == "interactive" || ( "$MODE" == "serve" && "$CONTENT_MODE" != "audio" ) ]]; then
    LAUNCH_PY_MODE="$MODE"
    if [[ "$MODE" == "serve" ]]; then
        LAUNCH_PY_MODE="cli"
    fi
    # Se foi pedido --gui e não há toolkit gráfico instalado (GTK/Tk), abre no terminal em modo interactivo
    if [[ "$MODE" == "gui" ]]; then
        if [[ -z "${DISPLAY:-}" && -z "${WAYLAND_DISPLAY:-}" ]]; then
            LAUNCH_PY_MODE="interactive"
        elif ! python3 -c "import gi; gi.require_version('Gtk','3.0'); gi.require_version('Gdk','3.0'); from gi.repository import Gtk, Gdk, GLib" >/dev/null 2>&1 && \
             ! python3 -c "import tkinter" >/dev/null 2>&1; then
            for term in x-terminal-emulator gnome-terminal xfce4-terminal mate-terminal konsole lxterminal xterm; do
                if command -v "$term" >/dev/null 2>&1; then
                    case "$term" in
                        gnome-terminal|xfce4-terminal|mate-terminal)
                            exec "$term" -- "$SCRIPT_PATH" --interactive --port "$PORT" --video-port "$VIDEO_PORT" --content "$CONTENT_MODE" --name "$PC_NAME"
                            ;;
                        *)
                            exec "$term" -e "$SCRIPT_PATH --interactive --port $PORT --video-port $VIDEO_PORT --content $CONTENT_MODE --name $PC_NAME"
                            ;;
                    esac
                fi
            done
            LAUNCH_PY_MODE="interactive"
        fi
    fi

    python3 /dev/fd/3 "$LAUNCH_PY_MODE" "$PORT" "$BEACON_PORT" "$PC_NAME" "$CONNECT_IPS" "$CUSTOM_DEVICE" "$INSTALLED_ICON" "$SCRIPT_PATH" "$VIDEO_PORT" "$CONTENT_MODE" 3<<'PYEOF'
import ipaddress
import os
import queue
import re
import shutil
import socket
import struct
import subprocess
import sys
import threading
import time

launch_mode = sys.argv[1]
default_port = int(sys.argv[2])
beacon_port = int(sys.argv[3])
pc_name = sys.argv[4]
initial_connect = sys.argv[5].strip()
initial_device = sys.argv[6].strip()
icon_path = sys.argv[7]
script_path = sys.argv[8]
default_video_port = int(sys.argv[9])
initial_content = sys.argv[10].strip() if len(sys.argv) > 10 else "audio"
if initial_content not in ("audio", "audio_video", "video"):
    initial_content = "audio"


def pulse_env():
    env = os.environ.copy()
    env["LC_ALL"] = "C"
    env["LANG"] = "C"
    env["PULSE_LATENCY_MSEC"] = "20"
    runtime_dir = env.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    env["XDG_RUNTIME_DIR"] = runtime_dir
    pulse_sock = os.path.join(runtime_dir, "pulse", "native")
    if not env.get("PULSE_SERVER") and os.path.exists(pulse_sock):
        env["PULSE_SERVER"] = f"unix:{pulse_sock}"
    return env


def supports_process_time(tool, env):
    try:
        out = subprocess.check_output([tool, "--help"], universal_newlines=True, stderr=subprocess.STDOUT, env=env)
        return "--process-time-msec" in out
    except Exception:
        return False


def write_all_fd(fd, data):
    view = memoryview(data)
    total = 0
    while total < len(view):
        written = os.write(fd, view[total:])
        if written <= 0:
            raise BrokenPipeError("Pipe fechado")
        total += written


def get_network_interfaces():
    entries = []
    seen = set()

    def prio(iface):
        low = (iface or "").lower()
        if low.startswith(("wl", "wifi", "wlp", "wlo")):
            return 0
        if low.startswith(("en", "eth", "eno", "enp", "ens", "usb", "rndis")):
            return 1
        if low.startswith(("docker", "br-", "veth", "virbr", "vmnet", "vbox", "tun", "tap", "wg", "zt")):
            return 3
        return 2

    if shutil.which("ip"):
        try:
            out = subprocess.check_output(
                ["ip", "-4", "-o", "addr", "show", "scope", "global", "up"],
                universal_newlines=True,
                stderr=subprocess.DEVNULL,
            )
            for line in out.splitlines():
                parts = line.split()
                if len(parts) < 4:
                    continue
                iface = parts[1]
                ip = parts[3].split("/")[0]
                if ip.startswith("127.") or ip in seen:
                    continue
                brd = None
                if "brd" in parts:
                    b_idx = parts.index("brd") + 1
                    if b_idx < len(parts):
                        brd = parts[b_idx]
                if not brd:
                    octets = ip.split(".")
                    if len(octets) == 4:
                        brd = f"{octets[0]}.{octets[1]}.{octets[2]}.255"
                seen.add(ip)
                entries.append((prio(iface), iface, ip, brd))
            entries.sort(key=lambda x: x[0])
        except Exception:
            pass

    if not entries and shutil.which("hostname"):
        try:
            out = subprocess.check_output(["hostname", "-I"], universal_newlines=True, stderr=subprocess.DEVNULL)
            for tok in out.split():
                try:
                    addr = ipaddress.IPv4Address(tok)
                    if not addr.is_loopback and tok not in seen:
                        seen.add(tok)
                        octets = tok.split(".")
                        entries.append((2, "net", tok, f"{octets[0]}.{octets[1]}.{octets[2]}.255"))
                except ValueError:
                    pass
        except Exception:
            pass

    if not entries:
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(("8.8.8.8", 80))
            ip = s.getsockname()[0]
            s.close()
            if ip and not ip.startswith("127."):
                octets = ip.split(".")
                entries.append((2, "default", ip, f"{octets[0]}.{octets[1]}.{octets[2]}.255"))
        except Exception:
            pass

    if not entries:
        entries.append((9, "lo", "127.0.0.1", "255.255.255.255"))

    return [(iface, ip, brd) for _, iface, ip, brd in entries]


def list_audio_sinks():
    env = pulse_env()
    sinks = []
    default_sink = ""
    try:
        out = subprocess.check_output(["pactl", "get-default-sink"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env).strip()
        if out not in ("", "@DEFAULT_SINK@", "(null)", "none", "auto_null"):
            default_sink = out
    except Exception:
        pass

    if not default_sink:
        try:
            info = subprocess.check_output(["pactl", "info"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env)
            for line in info.splitlines():
                if line.startswith("Default Sink:"):
                    cand = line.split(":", 1)[1].strip()
                    if cand not in ("", "@DEFAULT_SINK@", "(null)", "none", "auto_null"):
                        default_sink = cand
                    break
        except Exception:
            pass

    try:
        short = subprocess.check_output(["pactl", "list", "short", "sinks"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env)
        for line in short.splitlines():
            cols = line.split()
            if len(cols) >= 2:
                name = cols[1]
                state = cols[-1]
                if name == "AudioBridge_VirtualMic_Sink":
                    continue
                sinks.append((name, state))
    except Exception:
        pass

    if default_sink and all(s[0] != default_sink for s in sinks):
        sinks.insert(0, (default_sink, "DEFAULT"))

    # Coloca o padrão ou o primeiro RUNNING no topo
    if default_sink:
        sinks.sort(key=lambda item: (0 if item[0] == default_sink else 1, 0 if item[1] == "RUNNING" else 1))
    else:
        sinks.sort(key=lambda item: (0 if item[1] == "RUNNING" else (1 if item[1] == "IDLE" else 2)))

    return default_sink, sinks


def resolve_monitor_for_sink(selected_sink=""):
    env = pulse_env()
    if selected_sink:
        if selected_sink.endswith(".monitor") or selected_sink == "@DEFAULT_MONITOR@":
            return selected_sink
        return f"{selected_sink}.monitor"

    default_sink, sinks = list_audio_sinks()
    if default_sink:
        return f"{default_sink}.monitor"
    for name, _ in sinks:
        if name != "auto_null":
            return f"{name}.monitor"
    try:
        sources = subprocess.check_output(["pactl", "list", "short", "sources"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env)
        for state in ("RUNNING", "IDLE", "SUSPENDED", ""):
            for line in sources.splitlines():
                cols = line.split()
                if len(cols) >= 2 and cols[1].endswith(".monitor") and cols[1] != "AudioBridge_VirtualMic_Sink.monitor":
                    if not state or cols[-1] == state:
                        return cols[1]
    except Exception:
        pass
    try:
        subprocess.check_call(["pactl", "info"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
        return "@DEFAULT_MONITOR@"
    except Exception:
        return None


def detect_screen_size(env):
    if shutil.which("xrandr"):
        try:
            out = subprocess.check_output(["xrandr", "--current"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env)
            m = re.search(r"current\s+(\d+)\s*x\s*(\d+)", out)
            if m:
                w, h = int(m.group(1)), int(m.group(2))
                if w > 0 and h > 0:
                    return f"{w}x{h}"
        except Exception:
            pass
    if shutil.which("xdpyinfo"):
        try:
            out = subprocess.check_output(["xdpyinfo"], universal_newlines=True, stderr=subprocess.DEVNULL, env=env)
            m = re.search(r"dimensions:\s+(\d+x\d+)", out)
            if m:
                return m.group(1)
        except Exception:
            pass
    return None


def find_annexb_start_code(data, offset):
    idx = data.find(b"\x00\x00\x01", offset)
    if idx < 0:
        return -1, 0
    if idx > offset and data[idx - 1] == 0:
        return idx - 1, 4
    return idx, 3


class LinuxAudioBridgeEngine:
    def __init__(self, on_update=None, on_log=None):
        self.mode = "serve"  # "serve" ou "mic"
        self.content_mode = initial_content  # "audio", "audio_video", "video"
        self.port = default_port
        self.video_port = default_video_port
        self.pc_name = pc_name
        self.connect_ips = initial_connect
        self.selected_sink = initial_device
        self.running = False

        self.on_update = on_update
        self.on_log = on_log

        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._beacon_wake = threading.Event()
        self._clients = []
        self._video_clients = []
        self._latest_sps = None
        self._latest_pps = None
        self._threads = []
        self._proc = None
        self._video_proc = None
        self._sock = None
        self._video_sock = None
        self._sink_mod_id = None
        self._src_mod_id = None
        self._last_error = ""

        self.interfaces = get_network_interfaces()

    def primary_ip(self):
        return self.interfaces[0][1] if self.interfaces else "127.0.0.1"

    def all_ips_text(self):
        return ", ".join(ip for _, ip, _ in self.interfaces)

    def beacon_media_tag(self):
        if self.content_mode == "audio_video":
            return "AUDIO_VIDEO"
        if self.content_mode == "video":
            return "VIDEO"
        return "AUDIO"

    def content_label(self):
        if self.content_mode == "audio_video":
            return "Áudio + Vídeo (Ecrã)"
        if self.content_mode == "video":
            return "Só Vídeo (Ecrã)"
        return "Só Áudio"

    def client_count(self):
        with self._lock:
            return max(len(self._clients), len(self._video_clients))

    def _emit_update(self):
        if self.on_update:
            try:
                self.on_update()
            except Exception:
                pass

    def _log(self, msg):
        if self.on_log:
            try:
                self.on_log(msg)
            except Exception:
                pass
        else:
            print(msg, flush=True)

    def reload_network(self):
        old_ips = self.all_ips_text()
        self.interfaces = get_network_interfaces()
        new_ips = self.all_ips_text()
        self._beacon_wake.set()
        if old_ips != new_ips:
            self._log(f"[↻] IP actualizado: {new_ips}")
        else:
            self._log(f"[↻] Rede verificada (IP actual: {new_ips})")
        self._emit_update()
        return new_ips

    def _add_client(self):
        q = queue.Queue(maxsize=4)
        with self._lock:
            self._clients.append(q)
        self._emit_update()
        return q

    def _remove_client(self, q):
        with self._lock:
            if q in self._clients:
                self._clients.remove(q)
        self._emit_update()

    def _broadcast_pcm(self, chunk):
        with self._lock:
            snap = list(self._clients)
        for q in snap:
            if q.full():
                try:
                    q.get_nowait()
                except queue.Empty:
                    pass
            try:
                q.put_nowait(chunk)
            except queue.Full:
                pass

    def _add_video_client(self):
        q = queue.Queue(maxsize=90)
        with self._lock:
            sps = self._latest_sps
            pps = self._latest_pps
            self._video_clients.append(q)
        for hdr in (sps, pps):
            if hdr:
                try:
                    q.put_nowait(struct.pack(">4sI", b"ABH4", len(hdr)) + hdr)
                except queue.Full:
                    pass
        self._emit_update()
        return q

    def _remove_video_client(self, q):
        with self._lock:
            if q in self._video_clients:
                self._video_clients.remove(q)
        self._emit_update()

    def _broadcast_video_nal(self, nal_packet, nal_type):
        frame = struct.pack(">4sI", b"ABH4", len(nal_packet)) + nal_packet
        with self._lock:
            if nal_type == 7:
                self._latest_sps = nal_packet
            elif nal_type == 8:
                self._latest_pps = nal_packet
            snap = list(self._video_clients)
        for q in snap:
            if q.full():
                if nal_type in (5, 7, 8):
                    for _ in range(20):
                        try:
                            q.get_nowait()
                        except queue.Empty:
                            break
                else:
                    continue
            try:
                q.put_nowait(frame)
            except queue.Full:
                pass

    def start(self):
        if self.running:
            return True
        self._last_error = ""
        self._stop_event.clear()
        self._beacon_wake.clear()
        self._latest_sps = None
        self._latest_pps = None
        self.interfaces = get_network_interfaces()

        if self.mode == "mic":
            ok = self._start_mic_mode()
        else:
            ok = self._start_pc_media_mode()

        self.running = ok
        self._emit_update()
        return ok

    def stop(self):
        self._stop_event.set()
        self._beacon_wake.set()
        self.running = False

        for s_attr in ("_sock", "_video_sock"):
            sock = getattr(self, s_attr, None)
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
                setattr(self, s_attr, None)

        for p_attr in ("_proc", "_video_proc"):
            proc = getattr(self, p_attr, None)
            if proc is not None:
                try:
                    proc.terminate()
                    proc.wait(timeout=1.5)
                except Exception:
                    try:
                        proc.kill()
                    except Exception:
                        pass
                setattr(self, p_attr, None)

        self._unload_virtual_mic()

        for t in self._threads:
            t.join(timeout=1.0)
        self._threads.clear()

        with self._lock:
            self._clients.clear()
            self._video_clients.clear()
            self._latest_sps = None
            self._latest_pps = None

        self._emit_update()

    def _unload_virtual_mic(self):
        env = pulse_env()
        for mod_id in (self._src_mod_id, self._sink_mod_id):
            if mod_id:
                try:
                    subprocess.call(["pactl", "unload-module", str(mod_id)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                except Exception:
                    pass
        self._src_mod_id = None
        self._sink_mod_id = None

    def _beacon_loop(self, prefix):
        while not self._stop_event.is_set():
            if prefix == "AUDIOBRIDGE_PC":
                raw_msg = f"{prefix}|{self.pc_name}|{self.port}|{self.beacon_media_tag()}|{self.video_port}"
            else:
                raw_msg = f"{prefix}|{self.pc_name}|{self.port}"
            msg = raw_msg.encode("utf-8")
            ifaces = self.interfaces or get_network_interfaces()
            for _, local_ip, brd in ifaces:
                for target in ("255.255.255.255", brd):
                    if not target:
                        continue
                    s = None
                    try:
                        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                        if local_ip != "127.0.0.1":
                            s.bind((local_ip, 0))
                        s.sendto(msg, (target, beacon_port))
                    except OSError:
                        pass
                    finally:
                        if s is not None:
                            try:
                                s.close()
                            except OSError:
                                pass
            self._beacon_wake.wait(timeout=2.0)
            self._beacon_wake.clear()

    def _start_pc_media_mode(self):
        want_audio = self.content_mode in ("audio", "audio_video")
        want_video = self.content_mode in ("audio_video", "video")
        targets = [x.strip() for x in self.connect_ips.split(",") if x.strip()]

        audio_started = False
        video_started = False

        if want_audio:
            audio_started = self._setup_audio_capture(targets)
            if not audio_started and not want_video:
                return False

        if want_video:
            video_started = self._setup_video_capture()
            if not video_started and not audio_started:
                return False

        if not audio_started and not video_started:
            return False

        if not targets:
            self._threads.append(threading.Thread(target=self._beacon_loop, args=("AUDIOBRIDGE_PC",), daemon=True))

        for t in self._threads:
            t.start()
        return True

    def _setup_audio_capture(self, targets):
        monitor_src = resolve_monitor_for_sink(self.selected_sink)
        if not monitor_src:
            self._last_error = "PulseAudio/PipeWire não respondeu ou nenhuma saída encontrada."
            self._log(f"[!] {self._last_error}")
            return False

        env = pulse_env()
        cmd = [
            "parec",
            "--format=s16le",
            "--rate=44100",
            "--channels=2",
            "--latency-msec=20",
        ]
        if supports_process_time("parec", env):
            cmd.append("--process-time-msec=10")
        cmd.extend(["-d", monitor_src])
        try:
            proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0, env=env)
        except Exception as exc:
            self._last_error = f"Falha ao iniciar parec: {exc}"
            self._log(f"[!] {self._last_error}")
            return False

        self._proc = proc
        self._log(f"[✓] Captura áudio activa: {monitor_src}")

        def capture_worker():
            leftover = b""
            stdout_fd = proc.stdout.fileno()
            try:
                while not self._stop_event.is_set():
                    chunk = os.read(stdout_fd, 1764)
                    if not chunk:
                        break
                    data = leftover + chunk
                    aligned = len(data) - (len(data) % 4)
                    if aligned > 0:
                        self._broadcast_pcm(data[:aligned])
                    leftover = data[aligned:]
            finally:
                if not self._stop_event.is_set():
                    err = ""
                    try:
                        err = proc.stderr.read().decode("utf-8", errors="ignore").strip()
                    except Exception:
                        pass
                    self._last_error = err or "Captura de áudio terminada pelo sistema."
                    self._log(f"[!] {self._last_error}")
                    if self.content_mode == "audio":
                        self.running = False
                        self._stop_event.set()
                        self._emit_update()

        def serve_client(conn, addr):
            self._log(f"[+] Telemóvel ligado (áudio): {addr[0]}:{addr[1]}")
            q = self._add_client()
            try:
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                conn.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
                conn.settimeout(1.5)
                while not self._stop_event.is_set():
                    try:
                        data = q.get(timeout=0.4)
                        conn.sendall(data)
                    except queue.Empty:
                        continue
            except OSError:
                pass
            finally:
                self._remove_client(q)
                try:
                    conn.close()
                except OSError:
                    pass
                self._log(f"[-] Telemóvel desligado (áudio): {addr[0]}")

        def tcp_server():
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
            try:
                srv.bind(("0.0.0.0", self.port))
                srv.listen(8)
                srv.settimeout(0.8)
                self._sock = srv
                while not self._stop_event.is_set():
                    try:
                        conn, addr = srv.accept()
                        t = threading.Thread(target=serve_client, args=(conn, addr), daemon=True)
                        t.start()
                    except socket.timeout:
                        continue
                    except OSError:
                        break
            except OSError as exc:
                if not self._stop_event.is_set():
                    self._last_error = f"Porta TCP {self.port} indisponível: {exc}"
                    self._log(f"[!] {self._last_error}")
                    if self.content_mode == "audio":
                        self.running = False
                        self._stop_event.set()
                        self._emit_update()
            finally:
                try:
                    srv.close()
                except OSError:
                    pass

        def push_worker(target_ip):
            while not self._stop_event.is_set():
                q = self._add_client()
                sock = None
                try:
                    sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
                    sock.settimeout(4.0)
                    sock.connect((target_ip, self.port))
                    sock.settimeout(1.5)
                    sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                    self._log(f"[✓] Ligado a {target_ip}:{self.port}")
                    while not self._stop_event.is_set():
                        try:
                            sock.sendall(q.get(timeout=0.5))
                        except queue.Empty:
                            continue
                except OSError:
                    if not self._stop_event.is_set():
                        self._stop_event.wait(2.0)
                finally:
                    self._remove_client(q)
                    if sock is not None:
                        try:
                            sock.close()
                        except OSError:
                            pass

        self._threads.append(threading.Thread(target=capture_worker, daemon=True))
        if targets:
            for ip in targets:
                self._threads.append(threading.Thread(target=push_worker, args=(ip,), daemon=True))
        else:
            self._threads.append(threading.Thread(target=tcp_server, daemon=True))
        return True

    def _try_wayland_portal_capture(self, env):
        if not (shutil.which("gst-launch-1.0") and shutil.which("gst-inspect-1.0")):
            return None, "GStreamer não instalado (instale gstreamer1.0-pipewire e gstreamer1.0-plugins-ugly)."
        try:
            has_pw = subprocess.call(["gst-inspect-1.0", "pipewiresrc"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env) == 0
            has_x264 = subprocess.call(["gst-inspect-1.0", "x264enc"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env) == 0
            if not (has_pw and has_x264):
                return None, "Plugins GStreamer em falta (instale gstreamer1.0-pipewire gstreamer1.0-plugins-ugly)."
            import gi
            gi.require_version("Gio", "2.0")
            from gi.repository import Gio, GLib
        except Exception as exc:
            return None, f"Portal Wayland indisponível: {exc}"

        pw_fd = None
        try:
            bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
            sender = bus.get_unique_name().lstrip(":").replace(".", "_")
            portal_bus = "org.freedesktop.portal.Desktop"
            portal_path = "/org/freedesktop/portal/desktop"
            sc_iface = "org.freedesktop.portal.ScreenCast"

            def portal_request(method, signature, arg_tuple, token):
                req_path = f"/org/freedesktop/portal/desktop/request/{sender}/{token}"
                loop = GLib.MainLoop()
                outcome = {"code": -1, "results": {}, "timed_out": False}

                def on_response(_conn, _sender_name, _obj_path, _iface_name, _sig_name, params):
                    code, results = params.unpack()
                    outcome["code"] = code
                    outcome["results"] = results
                    if loop.is_running():
                        loop.quit()

                def on_timeout():
                    outcome["timed_out"] = True
                    if loop.is_running():
                        loop.quit()
                    return False

                sub_id = bus.signal_subscribe(
                    portal_bus,
                    "org.freedesktop.portal.Request",
                    "Response",
                    req_path,
                    None,
                    Gio.DBusSignalFlags.NONE,
                    on_response,
                )
                timeout_id = GLib.timeout_add_seconds(30, on_timeout)
                try:
                    bus.call_sync(
                        portal_bus,
                        portal_path,
                        sc_iface,
                        method,
                        GLib.Variant(signature, arg_tuple),
                        None,
                        Gio.DBusCallFlags.NONE,
                        -1,
                        None,
                    )
                    if outcome["code"] == -1 and not outcome["timed_out"]:
                        loop.run()
                finally:
                    if not outcome["timed_out"]:
                        GLib.source_remove(timeout_id)
                    bus.signal_unsubscribe(sub_id)
                return outcome["code"], outcome["results"]

            suffix = str(int(time.time() * 1000))
            tok1 = f"ab_cs_{suffix}"
            code1, res1 = portal_request(
                "CreateSession",
                "(a{sv})",
                ({
                    "handle_token": GLib.Variant("s", tok1),
                    "session_handle_token": GLib.Variant("s", f"ab_sess_{suffix}"),
                },),
                tok1,
            )
            if code1 != 0 or "session_handle" not in res1:
                return None, "Não foi possível criar sessão de ecrã Wayland."
            session_handle = res1["session_handle"]

            tok2 = f"ab_ss_{suffix}"
            code2, _ = portal_request(
                "SelectSources",
                "(oa{sv})",
                (
                    session_handle,
                    {
                        "handle_token": GLib.Variant("s", tok2),
                        "types": GLib.Variant("u", 1),
                        "multiple": GLib.Variant("b", False),
                        "cursor_mode": GLib.Variant("u", 2),
                    },
                ),
                tok2,
            )
            if code2 != 0:
                return None, "Seleção de monitor Wayland falhou."

            tok3 = f"ab_st_{suffix}"
            code3, res3 = portal_request(
                "Start",
                "(osa{sv})",
                (
                    session_handle,
                    "",
                    {"handle_token": GLib.Variant("s", tok3)},
                ),
                tok3,
            )
            if code3 != 0 or not res3.get("streams"):
                return None, "Partilha de ecrã Wayland cancelada pelo utilizador."
            node_id = res3["streams"][0][0]

            res_var, out_fd_list = bus.call_with_unix_fd_list_sync(
                portal_bus,
                portal_path,
                sc_iface,
                "OpenPipeWireRemote",
                GLib.Variant("(oa{sv})", (session_handle, {})),
                GLib.VariantType("(h)"),
                Gio.DBusCallFlags.NONE,
                -1,
                None,
                None,
            )
            fd_idx = res_var.unpack()[0]
            pw_fd = out_fd_list.get(fd_idx)

            gst_cmd = [
                "gst-launch-1.0", "-q",
                "pipewiresrc", f"fd={pw_fd}", f"path={node_id}", "do-timestamp=true", "keepalive-time=1000",
                "!", "videoconvert",
                "!", "videorate",
                "!", "video/x-raw,max-framerate=24/1",
                "!", "x264enc", "tune=zerolatency", "speed-preset=ultrafast", "bitrate=2200", "key-int-max=24",
                "!", "video/x-h264,profile=baseline,stream-format=byte-stream,alignment=nal",
                "!", "fdsink", "fd=1",
            ]
            vproc = subprocess.Popen(
                gst_cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                bufsize=0,
                pass_fds=(pw_fd,),
                env=env,
            )
            os.close(pw_fd)
            pw_fd = None
            return vproc, f"Wayland PipeWire (nó {node_id})"
        except Exception as exc:
            if pw_fd is not None:
                try:
                    os.close(pw_fd)
                except OSError:
                    pass
            return None, f"Falha no portal Wayland: {exc}"

    def _setup_video_capture(self):
        env = os.environ.copy()
        is_wayland = (env.get("XDG_SESSION_TYPE", "").lower() == "wayland") or bool(env.get("WAYLAND_DISPLAY"))
        vproc = None
        capture_desc = ""

        if is_wayland:
            vproc, info = self._try_wayland_portal_capture(env)
            if vproc is not None:
                capture_desc = info
            else:
                self._log(f"[!] Wayland detectado ({info})")
                self._log("[!] A tentar x11grab — se o ecrã ficar preto, instale: sudo apt install gstreamer1.0-pipewire gstreamer1.0-plugins-ugly (ou use sessão 'Ubuntu on Xorg').")

        if vproc is None:
            if not shutil.which("ffmpeg"):
                self._last_error = "ffmpeg não encontrado. Instale com: sudo apt install ffmpeg"
                self._log(f"[!] {self._last_error}")
                return False

            display = env.get("DISPLAY") or ":0"
            screen_size = detect_screen_size(env)

            cmd = [
                "ffmpeg",
                "-nostdin",
                "-loglevel", "error",
                "-f", "x11grab",
                "-framerate", "24",
            ]
            if screen_size:
                cmd.extend(["-video_size", screen_size])
            cmd.extend([
                "-i", display,
                "-an",
                "-vf", "scale='min(1280,iw)':-2",
                "-c:v", "libx264",
                "-preset", "ultrafast",
                "-tune", "zerolatency",
                "-profile:v", "baseline",
                "-pix_fmt", "yuv420p",
                "-g", "24",
                "-keyint_min", "24",
                "-sc_threshold", "0",
                "-b:v", "2200k",
                "-maxrate", "2600k",
                "-bufsize", "1100k",
                "-x264-params", "repeat-headers=1",
                "-f", "h264",
                "pipe:1",
            ])

            try:
                vproc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0, env=env)
            except Exception as exc:
                self._last_error = f"Falha ao iniciar captura de ecrã (ffmpeg): {exc}"
                self._log(f"[!] {self._last_error}")
                return False
            res_info = screen_size if screen_size else "padrão"
            capture_desc = f"Ecrã {display} {res_info}"

        self._video_proc = vproc
        self._log(f"[✓] Captura vídeo activa ({capture_desc} -> porta {self.video_port})")

        def video_capture_worker():
            buf = bytearray()
            stdout_fd = vproc.stdout.fileno()
            try:
                while not self._stop_event.is_set():
                    chunk = os.read(stdout_fd, 65536)
                    if not chunk:
                        break
                    buf.extend(chunk)
                    pos, _ = find_annexb_start_code(buf, 0)
                    if pos < 0:
                        if len(buf) > 4:
                            del buf[:-4]
                        continue
                    if pos > 0:
                        del buf[:pos]
                    while True:
                        if len(buf) < 4:
                            break
                        cur_prefix = 4 if buf[:4] == b"\x00\x00\x00\x01" else 3
                        next_pos, _ = find_annexb_start_code(buf, cur_prefix)
                        if next_pos < 0:
                            break
                        raw_nal = bytes(buf[cur_prefix:next_pos])
                        del buf[:next_pos]
                        if raw_nal:
                            nal_type = raw_nal[0] & 0x1F
                            nal_packet = b"\x00\x00\x00\x01" + raw_nal
                            self._broadcast_video_nal(nal_packet, nal_type)
            finally:
                if not self._stop_event.is_set():
                    err = ""
                    try:
                        err = vproc.stderr.read().decode("utf-8", errors="ignore").strip()
                    except Exception:
                        pass
                    self._last_error = err or "Captura de vídeo terminada pelo sistema."
                    self._log(f"[!] {self._last_error}")
                    if self.content_mode == "video":
                        self.running = False
                        self._stop_event.set()
                        self._emit_update()

        def serve_video_client(conn, addr):
            self._log(f"[+] Telemóvel ligado (vídeo): {addr[0]}:{addr[1]}")
            q = self._add_video_client()
            try:
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                conn.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 262144)
                conn.settimeout(2.5)
                while not self._stop_event.is_set():
                    try:
                        frame = q.get(timeout=0.4)
                        conn.sendall(frame)
                    except queue.Empty:
                        continue
            except OSError:
                pass
            finally:
                self._remove_video_client(q)
                try:
                    conn.close()
                except OSError:
                    pass
                self._log(f"[-] Telemóvel desligado (vídeo): {addr[0]}")

        def video_tcp_server():
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 262144)
            try:
                srv.bind(("0.0.0.0", self.video_port))
                srv.listen(8)
                srv.settimeout(0.8)
                self._video_sock = srv
                while not self._stop_event.is_set():
                    try:
                        conn, addr = srv.accept()
                        t = threading.Thread(target=serve_video_client, args=(conn, addr), daemon=True)
                        t.start()
                    except socket.timeout:
                        continue
                    except OSError:
                        break
            except OSError as exc:
                if not self._stop_event.is_set():
                    self._last_error = f"Porta TCP vídeo {self.video_port} indisponível: {exc}"
                    self._log(f"[!] {self._last_error}")
                    if self.content_mode == "video":
                        self.running = False
                        self._stop_event.set()
                        self._emit_update()
            finally:
                try:
                    srv.close()
                except OSError:
                    pass

        self._threads.append(threading.Thread(target=video_capture_worker, daemon=True))
        self._threads.append(threading.Thread(target=video_tcp_server, daemon=True))
        return True

    def _start_mic_mode(self):
        env = pulse_env()
        try:
            self._sink_mod_id = subprocess.check_output(
                [
                    "pactl", "load-module", "module-null-sink",
                    "sink_name=AudioBridge_VirtualMic_Sink",
                    "sink_properties=device.description=AudioBridge_Saida_Interna",
                ],
                universal_newlines=True,
                stderr=subprocess.PIPE,
                env=env,
            ).strip()
        except Exception as exc:
            self._last_error = f"Não foi possível criar sink virtual: {exc}"
            self._log(f"[!] {self._last_error}")
            return False

        try:
            self._src_mod_id = subprocess.check_output(
                [
                    "pactl", "load-module", "module-remap-source",
                    "master=AudioBridge_VirtualMic_Sink.monitor",
                    "source_name=AudioBridge_VirtualMic",
                    "source_properties=device.description=AudioBridge_Microfone",
                ],
                universal_newlines=True,
                stderr=subprocess.PIPE,
                env=env,
            ).strip()
            self._log("[✓] Microfone virtual criado: AudioBridge_Microfone")
        except Exception:
            self._src_mod_id = None
            self._log("[✓] Fonte virtual criada: Monitor of AudioBridge_Saida_Interna")

        pacat_cmd = [
            "pacat", "--playback",
            "--device=AudioBridge_VirtualMic_Sink",
            "--rate=44100", "--channels=2", "--format=s16le", "--latency-msec=20",
        ]
        if supports_process_time("pacat", env):
            pacat_cmd.append("--process-time-msec=10")

        try:
            proc = subprocess.Popen(
                pacat_cmd,
                stdin=subprocess.PIPE,
                stderr=subprocess.PIPE,
                bufsize=0,
                env=env,
            )
            self._proc = proc
        except Exception as exc:
            self._unload_virtual_mic()
            self._last_error = f"Falha ao iniciar pacat: {exc}"
            self._log(f"[!] {self._last_error}")
            return False

        def udp_mic_worker():
            sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16384)
            stdin_fd = proc.stdin.fileno() if proc.stdin else None
            try:
                sock.bind(("0.0.0.0", self.port))
                sock.settimeout(0.8)
                self._sock = sock
                while not self._stop_event.is_set():
                    try:
                        data, _ = sock.recvfrom(8192)
                        if len(data) > 8 and stdin_fd is not None:
                            pcm = data[8:]
                            aligned = len(pcm) - (len(pcm) % 4)
                            if aligned > 0:
                                write_all_fd(stdin_fd, pcm[:aligned])
                    except socket.timeout:
                        continue
                    except (OSError, BrokenPipeError):
                        break
            except OSError as exc:
                if not self._stop_event.is_set():
                    self._last_error = f"Porta UDP {self.port} indisponível: {exc}"
                    self._log(f"[!] {self._last_error}")
                    self.running = False
                    self._stop_event.set()
                    self._emit_update()
            finally:
                try:
                    sock.close()
                except OSError:
                    pass

        self._threads.append(threading.Thread(target=udp_mic_worker, daemon=True))
        self._threads.append(threading.Thread(target=self._beacon_loop, args=("AUDIOBRIDGE_PC_MIC",), daemon=True))
        for t in self._threads:
            t.start()
        return True


def run_cli_headless():
    engine = LinuxAudioBridgeEngine()
    print("==============================================================")
    print("  AudioBridge Linux — PC -> Telemóvel(is)")
    print(f"  Conteúdo    : {engine.content_label()}")
    print(f"  IP(s) do PC : {engine.all_ips_text()}")
    if engine.content_mode in ("audio", "audio_video"):
        print(f"  Porta Áudio : TCP {engine.port}")
    if engine.content_mode in ("audio_video", "video"):
        print(f"  Porta Vídeo : TCP {engine.video_port}")
    print(f"  Descoberta  : Visível na aba Canais como '{engine.pc_name}'")
    print("==============================================================")
    print("  Dica: digite 'r' + Enter para Reload de IP se mudar de rede.")
    print("  Prima Ctrl+C para terminar.")

    if not engine.start():
        sys.exit(1)

    def tty_listener():
        try:
            with open("/dev/tty", "r") as tty:
                while engine.running:
                    line = tty.readline()
                    if not line:
                        break
                    if line.strip().lower() == "r":
                        engine.reload_network()
        except OSError:
            pass

    threading.Thread(target=tty_listener, daemon=True).start()
    try:
        while engine.running:
            time.sleep(0.5)
    except KeyboardInterrupt:
        pass
    finally:
        engine.stop()


def run_interactive_cli():
    engine = LinuxAudioBridgeEngine()
    engine.start()
    content_cycle = ["audio", "audio_video", "video"]
    while True:
        print("\n==============================================================")
        print("  AudioBridge Linux — Modo Interactivo")
        print(f"  Estado      : {'ACTIVO' if engine.running else 'PARADO'}")
        if engine.mode == "serve":
            print(f"  Modo        : PC -> Telemóvel ({engine.content_label()})")
            ports_txt = f"Áudio {engine.port}" if engine.content_mode == "audio" else (
                f"Vídeo {engine.video_port}" if engine.content_mode == "video"
                else f"Áudio {engine.port} / Vídeo {engine.video_port}"
            )
            print(f"  IP(s) do PC : {engine.all_ips_text()} ({ports_txt})")
        else:
            print("  Modo        : Telemóvel -> PC (Microfone)")
            print(f"  IP(s) do PC : {engine.all_ips_text()} (UDP {engine.port})")
        print(f"  Ligados     : {engine.client_count()}")
        print("--------------------------------------------------------------")
        print("  [r] Reload IP (actualizar IP / rede)")
        print("  [s] Ligar / Parar")
        print("  [m] Alternar Modo (PC -> Telemóvel / Microfone)")
        if engine.mode == "serve":
            print("  [c] Conteúdo (Só Áudio / Áudio + Vídeo / Só Vídeo)")
        print("  [q] Sair")
        print("==============================================================")
        try:
            choice = input("Opção: ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            break
        if choice == "r":
            engine.reload_network()
        elif choice == "s":
            if engine.running:
                engine.stop()
            else:
                engine.start()
        elif choice == "m":
            was = engine.running
            engine.stop()
            engine.mode = "mic" if engine.mode == "serve" else "serve"
            if was:
                engine.start()
        elif choice == "c" and engine.mode == "serve":
            was = engine.running
            engine.stop()
            idx = content_cycle.index(engine.content_mode) if engine.content_mode in content_cycle else 0
            engine.content_mode = content_cycle[(idx + 1) % len(content_cycle)]
            if was:
                engine.start()
        elif choice == "q":
            break
    engine.stop()


def run_gtk_gui():
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("Gdk", "3.0")
    from gi.repository import Gtk, Gdk, GLib

    app_indicator = None
    indicator_mod = None
    for mod_name in ("AyatanaAppIndicator3", "AppIndicator3"):
        try:
            gi.require_version(mod_name, "0.1")
            indicator_mod = __import__(f"gi.repository.{mod_name}", fromlist=[mod_name])
            break
        except Exception:
            continue

    win = Gtk.Window(title="AudioBridge PC")
    win.set_default_size(440, 500)
    win.set_border_width(14)
    try:
        win.set_wmclass("audiobridge", "AudioBridge PC")
    except Exception:
        pass
    if os.path.exists(icon_path):
        try:
            win.set_icon_from_file(icon_path)
        except Exception:
            pass

    vbox = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
    win.add(vbox)

    header = Gtk.Label()
    header.set_markup("<b>AudioBridge PC</b>  —  Áudio &amp; Vídeo Wi-Fi para Android")
    header.set_xalign(0)
    vbox.pack_start(header, False, False, 0)

    # Cartão de IP + Botão Reload IP
    ip_frame = Gtk.Frame(label=" Rede Local (IP do PC) ")
    ip_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
    ip_box.set_border_width(10)
    ip_frame.add(ip_box)

    ip_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    ip_label = Gtk.Label()
    ip_label.set_selectable(True)
    ip_label.set_xalign(0)
    ip_row.pack_start(ip_label, True, True, 0)

    btn_copy_ip = Gtk.Button(label="Copiar IP")
    btn_reload_ip = Gtk.Button(label="↻ Reload IP")
    ip_row.pack_start(btn_copy_ip, False, False, 0)
    ip_row.pack_start(btn_reload_ip, False, False, 0)
    ip_box.pack_start(ip_row, False, False, 0)

    all_ips_label = Gtk.Label()
    all_ips_label.set_xalign(0)
    all_ips_label.set_line_wrap(True)
    ip_box.pack_start(all_ips_label, False, False, 0)
    vbox.pack_start(ip_frame, False, False, 0)

    # Modo, Conteúdo e Dispositivo de Áudio
    cfg_frame = Gtk.Frame(label=" Configuração ")
    cfg_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
    cfg_box.set_border_width(10)
    cfg_frame.add(cfg_box)

    mode_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    mode_row.pack_start(Gtk.Label(label="Modo:", xalign=0), False, False, 0)
    mode_combo = Gtk.ComboBoxText()
    mode_combo.append("serve", "PC → Telemóveis (Transmitir)")
    mode_combo.append("mic", "Telemóvel → PC (Microfone)")
    mode_combo.set_active(0)
    mode_row.pack_start(mode_combo, True, True, 0)
    cfg_box.pack_start(mode_row, False, False, 0)

    content_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    content_row.pack_start(Gtk.Label(label="Conteúdo:", xalign=0), False, False, 0)
    content_combo = Gtk.ComboBoxText()
    content_combo.append("audio", "Só Áudio")
    content_combo.append("audio_video", "Áudio + Vídeo (Ecrã)")
    content_combo.append("video", "Só Vídeo (Ecrã)")
    content_combo.set_active_id(initial_content)
    content_row.pack_start(content_combo, True, True, 0)
    cfg_box.pack_start(content_row, False, False, 0)

    sink_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    sink_row.pack_start(Gtk.Label(label="Saída:", xalign=0), False, False, 0)
    sink_combo = Gtk.ComboBoxText()
    sink_row.pack_start(sink_combo, True, True, 0)
    btn_reload_sinks = Gtk.Button(label="↻")
    btn_reload_sinks.set_tooltip_text("Actualizar saídas de áudio")
    sink_row.pack_start(btn_reload_sinks, False, False, 0)
    cfg_box.pack_start(sink_row, False, False, 0)

    ips_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    ips_row.pack_start(Gtk.Label(label="IP(s) destino:", xalign=0), False, False, 0)
    target_entry = Gtk.Entry()
    target_entry.set_placeholder_text("Vazio = automático na aba Canais")
    target_entry.set_text(initial_connect)
    ips_row.pack_start(target_entry, True, True, 0)
    cfg_box.pack_start(ips_row, False, False, 0)

    vbox.pack_start(cfg_frame, False, False, 0)

    # Controlo principal e estado
    ctrl_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
    status_label = Gtk.Label(xalign=0)
    btn_toggle = Gtk.Button(label="Parar")
    ctrl_row.pack_start(status_label, True, True, 0)
    ctrl_row.pack_start(btn_toggle, False, False, 0)
    vbox.pack_start(ctrl_row, False, False, 0)

    # Registo de actividade
    log_view = Gtk.TextView()
    log_view.set_editable(False)
    log_view.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
    log_scroll = Gtk.ScrolledWindow()
    log_scroll.set_min_content_height(110)
    log_scroll.add(log_view)
    vbox.pack_start(log_scroll, True, True, 0)

    def append_log(msg):
        def _ui():
            buf = log_view.get_buffer()
            end = buf.get_end_iter()
            buf.insert(end, f"{msg}\n")
            mark = buf.create_mark(None, buf.get_end_iter(), False)
            log_view.scroll_to_mark(mark, 0.0, True, 0.0, 1.0)
            return False
        GLib.idle_add(_ui)

    engine = LinuxAudioBridgeEngine(on_log=append_log)

    def populate_sinks():
        sink_combo.remove_all()
        sink_combo.append("", "Automática (Padrão do sistema)")
        _, sinks = list_audio_sinks()
        for name, state in sinks:
            sink_combo.append(name, f"{name} [{state}]")
        if engine.selected_sink:
            sink_combo.set_active_id(engine.selected_sink)
        if sink_combo.get_active_id() is None:
            sink_combo.set_active(0)

    tray_status_item = None
    tray_toggle_item = None
    status_icon = None

    def refresh_ui():
        if engine.mode == "serve" and engine.content_mode != "audio":
            port_info = (
                f"(Vídeo {engine.video_port})"
                if engine.content_mode == "video"
                else f"(Áudio {engine.port} / Vídeo {engine.video_port})"
            )
        else:
            port_info = f"(Porta {engine.port})"
        ip_label.set_markup(f"<big><b>{GLib.markup_escape_text(engine.primary_ip())}</b></big>  {port_info}")
        all_ips_label.set_markup(
            f"<small>Todos os IPs: {GLib.markup_escape_text(engine.all_ips_text())}</small>"
        )
        if engine.running:
            btn_toggle.set_label("Parar")
            if engine.mode == "serve":
                c = engine.client_count()
                status_text = f"● Activo ({engine.content_label()}) — {c} ligado(s)"
            else:
                status_text = "● Microfone virtual activo"
            status_label.set_markup(f"<span foreground='#16A34A'><b>{GLib.markup_escape_text(status_text)}</b></span>")
        else:
            btn_toggle.set_label("Iniciar")
            if engine._last_error:
                status_label.set_markup(
                    f"<span foreground='#DC2626'><b>● Erro: {GLib.markup_escape_text(engine._last_error)}</b></span>"
                )
            else:
                status_label.set_markup("<span foreground='#6B7280'><b>○ Parado</b></span>")

        content_row.set_sensitive(engine.mode == "serve")
        sink_row.set_sensitive(not engine.running and engine.mode == "serve" and engine.content_mode != "video")
        mode_combo.set_sensitive(True)
        target_entry.set_sensitive(not engine.running and engine.mode == "serve" and engine.content_mode == "audio")

        if tray_status_item is not None:
            tray_status_item.set_label(f"IP: {engine.primary_ip()} ({'Activo' if engine.running else 'Parado'})")
        if tray_toggle_item is not None:
            tray_toggle_item.set_label("Parar" if engine.running else "Iniciar")
        return False

    engine.on_update = lambda: GLib.idle_add(refresh_ui)

    def on_toggle(_widget=None):
        if engine.running:
            engine.stop()
        else:
            engine.mode = mode_combo.get_active_id() or "serve"
            engine.content_mode = content_combo.get_active_id() or "audio"
            engine.selected_sink = sink_combo.get_active_id() or ""
            engine.connect_ips = target_entry.get_text().strip()
            engine.start()
        refresh_ui()

    def on_reload_ip(_widget=None):
        engine.reload_network()
        refresh_ui()

    def on_copy_ip(_widget=None):
        clip = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
        clip.set_text(engine.primary_ip(), -1)
        append_log(f"[i] IP copiado: {engine.primary_ip()}")

    def on_mode_changed(_widget):
        new_mode = mode_combo.get_active_id() or "serve"
        if new_mode == engine.mode:
            return
        was_running = engine.running
        engine.stop()
        engine.mode = new_mode
        if was_running:
            engine.start()
        refresh_ui()

    def on_content_changed(_widget):
        new_content = content_combo.get_active_id() or "audio"
        if new_content == engine.content_mode:
            return
        was_running = engine.running
        engine.stop()
        engine.content_mode = new_content
        if was_running:
            engine.start()
        refresh_ui()

    def on_quit(_widget=None):
        engine.stop()
        Gtk.main_quit()

    btn_toggle.connect("clicked", on_toggle)
    btn_reload_ip.connect("clicked", on_reload_ip)
    btn_copy_ip.connect("clicked", on_copy_ip)
    btn_reload_sinks.connect("clicked", lambda _w: (populate_sinks(), append_log("[↻] Saídas de áudio actualizadas.")))
    mode_combo.connect("changed", on_mode_changed)
    content_combo.connect("changed", on_content_changed)

    # Tray / AppIndicator opcional (se o ambiente gráfico suportar)
    tray_menu = Gtk.Menu()
    tray_status_item = Gtk.MenuItem(label=f"IP: {engine.primary_ip()}")
    tray_status_item.set_sensitive(False)
    tray_menu.append(tray_status_item)

    tray_show_item = Gtk.MenuItem(label="Mostrar Janela")
    tray_show_item.connect("activate", lambda _w: (win.show_all(), win.present()))
    tray_menu.append(tray_show_item)

    tray_reload_item = Gtk.MenuItem(label="↻ Reload IP")
    tray_reload_item.connect("activate", on_reload_ip)
    tray_menu.append(tray_reload_item)

    tray_toggle_item = Gtk.MenuItem(label="Parar")
    tray_toggle_item.connect("activate", on_toggle)
    tray_menu.append(tray_toggle_item)

    tray_menu.append(Gtk.SeparatorMenuItem())
    tray_quit_item = Gtk.MenuItem(label="Sair")
    tray_quit_item.connect("activate", on_quit)
    tray_menu.append(tray_quit_item)
    tray_menu.show_all()

    has_tray = False
    if indicator_mod is not None:
        try:
            ind_icon = icon_path if os.path.exists(icon_path) else "audio-speakers"
            app_indicator = indicator_mod.Indicator.new(
                "audiobridge-pc",
                ind_icon,
                indicator_mod.IndicatorCategory.APPLICATION_STATUS,
            )
            app_indicator.set_status(indicator_mod.IndicatorStatus.ACTIVE)
            app_indicator.set_menu(tray_menu)
            has_tray = True
        except Exception:
            app_indicator = None

    if not has_tray:
        try:
            if os.path.exists(icon_path):
                status_icon = Gtk.StatusIcon.new_from_file(icon_path)
            else:
                status_icon = Gtk.StatusIcon.new_from_icon_name("audio-speakers")
            status_icon.set_tooltip_text("AudioBridge PC")
            status_icon.connect("activate", lambda _i: (win.hide() if win.get_visible() else (win.show_all(), win.present())))
            status_icon.connect("popup-menu", lambda _i, btn, t: tray_menu.popup(None, None, None, None, btn, t))
            has_tray = True
        except Exception:
            status_icon = None

    def on_window_delete(_w, _ev):
        on_quit()
        return True

    win.connect("delete-event", on_window_delete)

    populate_sinks()
    engine.start()
    refresh_ui()
    win.show_all()
    Gtk.main()


def run_tk_gui():
    import tkinter as tk
    from tkinter import ttk

    root = tk.Tk()
    root.title("AudioBridge PC")
    root.geometry("450x480")

    ip_var = tk.StringVar()
    all_ips_var = tk.StringVar()
    status_var = tk.StringVar()
    mode_var = tk.StringVar(value="serve")
    content_var = tk.StringVar(value=initial_content)
    targets_var = tk.StringVar(value=initial_connect)

    log_q = queue.Queue()
    engine = LinuxAudioBridgeEngine(on_log=lambda m: log_q.put(m))

    def refresh():
        ip_var.set(f"{engine.primary_ip()}  (Áudio {engine.port} / Vídeo {engine.video_port})")
        all_ips_var.set(f"Todos os IPs: {engine.all_ips_text()}")
        if engine.running:
            btn_toggle.config(text="Parar")
            if engine.mode == "serve":
                status_var.set(f"Activo ({engine.content_label()}) — {engine.client_count()} ligado(s)")
            else:
                status_var.set("Microfone virtual activo")
        else:
            btn_toggle.config(text="Iniciar")
            status_var.set(f"Erro: {engine._last_error}" if engine._last_error else "Parado")

    def poll_ui():
        while not log_q.empty():
            msg = log_q.get_nowait()
            log_box.configure(state="normal")
            log_box.insert("end", msg + "\n")
            log_box.see("end")
            log_box.configure(state="disabled")
        refresh()
        root.after(400, poll_ui)

    frame = ttk.Frame(root, padding=12)
    frame.pack(fill="both", expand=True)

    ttk.Label(frame, text="AudioBridge PC", font=("Sans", 12, "bold")).pack(anchor="w")
    ip_row = ttk.Frame(frame)
    ip_row.pack(fill="x", pady=(8, 2))
    ttk.Label(ip_row, textvariable=ip_var, font=("Monospace", 10, "bold")).pack(side="left")
    ttk.Button(ip_row, text="↻ Reload IP", command=lambda: (engine.reload_network(), refresh())).pack(side="right", padx=(4, 0))
    ttk.Button(ip_row, text="Copiar IP", command=lambda: (root.clipboard_clear(), root.clipboard_append(engine.primary_ip()))).pack(side="right")
    ttk.Label(frame, textvariable=all_ips_var).pack(anchor="w", pady=(0, 8))

    def switch_mode():
        was = engine.running
        engine.stop()
        engine.mode = mode_var.get()
        engine.content_mode = content_var.get()
        if was:
            engine.start()
        refresh()

    ttk.Radiobutton(frame, text="PC → Telemóveis (Transmitir)", variable=mode_var, value="serve", command=switch_mode).pack(anchor="w")
    ttk.Radiobutton(frame, text="Telemóvel → PC (Microfone)", variable=mode_var, value="mic", command=switch_mode).pack(anchor="w")

    ttk.Label(frame, text="Conteúdo (PC → Telemóveis):").pack(anchor="w", pady=(8, 2))
    content_row = ttk.Frame(frame)
    content_row.pack(fill="x")
    ttk.Radiobutton(content_row, text="Só Áudio", variable=content_var, value="audio", command=switch_mode).pack(side="left", padx=(0, 8))
    ttk.Radiobutton(content_row, text="Áudio + Vídeo", variable=content_var, value="audio_video", command=switch_mode).pack(side="left", padx=(0, 8))
    ttk.Radiobutton(content_row, text="Só Vídeo", variable=content_var, value="video", command=switch_mode).pack(side="left")

    ttk.Label(frame, text="IP(s) destino (vazio = automático):").pack(anchor="w", pady=(8, 2))
    ttk.Entry(frame, textvariable=targets_var).pack(fill="x")

    ctrl = ttk.Frame(frame)
    ctrl.pack(fill="x", pady=10)
    ttk.Label(ctrl, textvariable=status_var).pack(side="left")
    btn_toggle = ttk.Button(
        ctrl,
        text="Parar",
        command=lambda: (engine.stop() if engine.running else (setattr(engine, "connect_ips", targets_var.get().strip()), setattr(engine, "content_mode", content_var.get()), engine.start()), refresh()),
    )
    btn_toggle.pack(side="right")

    log_box = tk.Text(frame, height=8, state="disabled")
    log_box.pack(fill="both", expand=True)

    root.protocol("WM_DELETE_WINDOW", lambda: (engine.stop(), root.destroy()))
    engine.start()
    refresh()
    root.after(300, poll_ui)
    root.mainloop()


if launch_mode == "cli":
    run_cli_headless()
elif launch_mode == "interactive":
    run_interactive_cli()
else:
    try:
        run_gtk_gui()
    except Exception as gtk_exc:
        print(f"[!] Não foi possível abrir a interface GTK ({gtk_exc}); a tentar alternativa...", file=sys.stderr, flush=True)
        try:
            run_tk_gui()
        except Exception:
            run_interactive_cli()
PYEOF
    exit $?
fi

if [[ "$MODE" == "mic" ]]; then
    echo "=============================================================="
    echo "  AudioBridge Linux — Microfone sem fios (Telemóvel -> PC)"
    echo "  IP(s) do PC : $(get_local_ips)"
    echo "  Porta UDP   : $PORT"
    echo "=============================================================="

    # Cria um sink nulo e remapeia o monitor como microfone virtual real no PulseAudio/PipeWire
    SINK_MOD_ID=$(LC_ALL=C pactl load-module module-null-sink \
        sink_name=AudioBridge_VirtualMic_Sink \
        sink_properties=device.description="AudioBridge_Saida_Interna")

    SRC_MOD_ID=$(LC_ALL=C pactl load-module module-remap-source \
        master=AudioBridge_VirtualMic_Sink.monitor \
        source_name=AudioBridge_VirtualMic \
        source_properties=device.description="AudioBridge_Microfone" 2>/dev/null || true)

    if [[ -n "$SRC_MOD_ID" ]]; then
        echo "[✓] Microfone virtual criado: 'AudioBridge_Microfone'"
    else
        echo "[✓] Fonte virtual criada: 'Monitor of AudioBridge_Saida_Interna'"
    fi
    echo "    Seleccione-o no Zoom, Discord, OBS ou Chrome."
    echo "    No telemóvel: escolha '$PC_NAME' na aba Canais e prima Emitir."
    echo "    Dica: digite 'r' + Enter para Reload de IP se mudar de rede. Ctrl+C para sair."

    PACAT_PROC_FLAG=""
    if [[ "$(pacat --help 2>&1 || true)" == *"--process-time-msec"* ]]; then
        PACAT_PROC_FLAG="--process-time-msec=10"
    fi

    # Recebe UDP na porta 5000, remove o cabeçalho de 8 bytes e envia PCM sem buffering para pacat
    python3 /dev/fd/3 "$PORT" "$BEACON_PORT" "$PC_NAME" 3<<'PYEOF' | PULSE_LATENCY_MSEC=20 pacat --playback --device=AudioBridge_VirtualMic_Sink --rate=44100 --channels=2 --format=s16le --latency-msec=20 ${PACAT_PROC_FLAG:+"$PACAT_PROC_FLAG"}
import ipaddress, os, shutil, socket, subprocess, sys, threading

port = int(sys.argv[1])
beacon_port = int(sys.argv[2])
pc_name = sys.argv[3]
stop = threading.Event()
beacon_wake = threading.Event()

def write_all_fd(fd, data):
    view = memoryview(data)
    total = 0
    while total < len(view):
        written = os.write(fd, view[total:])
        if written <= 0:
            raise BrokenPipeError("Pipe fechado")
        total += written

def get_net_targets():
    items = []
    seen = set()
    if shutil.which("ip"):
        try:
            out = subprocess.check_output(["ip", "-4", "-o", "addr", "show", "scope", "global", "up"], universal_newlines=True, stderr=subprocess.DEVNULL)
            for line in out.splitlines():
                parts = line.split()
                if len(parts) >= 4:
                    ip = parts[3].split("/")[0]
                    if ip.startswith("127.") or ip in seen:
                        continue
                    brd = parts[parts.index("brd") + 1] if "brd" in parts else None
                    if not brd:
                        o = ip.split(".")
                        brd = f"{o[0]}.{o[1]}.{o[2]}.255"
                    seen.add(ip)
                    items.append((ip, brd))
        except Exception:
            pass
    if not items and shutil.which("hostname"):
        try:
            for tok in subprocess.check_output(["hostname", "-I"], universal_newlines=True, stderr=subprocess.DEVNULL).split():
                try:
                    if not ipaddress.IPv4Address(tok).is_loopback and tok not in seen:
                        o = tok.split(".")
                        seen.add(tok)
                        items.append((tok, f"{o[0]}.{o[1]}.{o[2]}.255"))
                except ValueError:
                    pass
        except Exception:
            pass
    return items or [(None, "255.255.255.255")]

def beacon_loop():
    msg = f"AUDIOBRIDGE_PC_MIC|{pc_name}|{port}".encode("utf-8")
    while not stop.is_set():
        for local_ip, brd in get_net_targets():
            for target in ("255.255.255.255", brd):
                if not target:
                    continue
                try:
                    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                    if local_ip:
                        s.bind((local_ip, 0))
                    s.sendto(msg, (target, beacon_port))
                    s.close()
                except OSError:
                    pass
        beacon_wake.wait(2.0)
        beacon_wake.clear()

def tty_reload_listener():
    try:
        with open("/dev/tty", "r") as tty:
            while not stop.is_set():
                line = tty.readline()
                if not line:
                    break
                if line.strip().lower() == "r":
                    ips = ", ".join(ip for ip, _ in get_net_targets() if ip) or "127.0.0.1"
                    print(f"[↻] IP(s) actualizados: {ips}", file=sys.stderr, flush=True)
                    beacon_wake.set()
    except OSError:
        pass

threading.Thread(target=beacon_loop, daemon=True).start()
threading.Thread(target=tty_reload_listener, daemon=True).start()

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16384)
sock.bind(("0.0.0.0", port))
out_fd = sys.stdout.fileno()

try:
    while True:
        data, _ = sock.recvfrom(8192)
        if len(data) > 8:
            pcm = data[8:]
            aligned = len(pcm) - (len(pcm) % 4)
            if aligned > 0:
                write_all_fd(out_fd, pcm[:aligned])
except (KeyboardInterrupt, BrokenPipeError):
    pass
finally:
    stop.set()
    beacon_wake.set()
    sock.close()
PYEOF
    exit 0
fi

# Modo PC -> Telemóvel(is) usando monitor nativo do sistema via parec
MONITOR_SOURCE="$(resolve_monitor_source "$CUSTOM_DEVICE" || true)"
if [[ -z "$MONITOR_SOURCE" ]]; then
    echo "[!] Não foi possível identificar a saída de áudio padrão do PulseAudio/PipeWire."
    echo "    Verifique se o servidor de som está activo: 'pactl info'"
    echo "    Saídas disponíveis:"
    LC_ALL=C pactl list short sinks 2>/dev/null || echo "    (nenhuma saída devolvida pelo pactl)"
    echo "    Também pode indicar uma saída manualmente com: $0 --device NOME_DA_SAIDA"
    exit 1
fi

echo "=============================================================="
echo "  AudioBridge Linux — PC -> Telemóvel(is) (parec nativo)"
echo "  Fonte       : $MONITOR_SOURCE"
echo "  IP(s) do PC : $(get_local_ips)"
echo "  Porta TCP   : $PORT"
if [[ -n "$CONNECT_IPS" ]]; then
    echo "  Destinos    : $CONNECT_IPS"
else
    echo "  Descoberta  : Visível na aba Canais como '$PC_NAME'"
fi
echo "=============================================================="
echo "  Dica: digite 'r' + Enter para Reload de IP se mudar de rede."
echo "  Prima Ctrl+C para terminar."

PAREC_PROC_FLAG=""
if [[ "$(parec --help 2>&1 || true)" == *"--process-time-msec"* ]]; then
    PAREC_PROC_FLAG="--process-time-msec=10"
fi

PULSE_LATENCY_MSEC=20 parec --format=s16le --rate=44100 --channels=2 --latency-msec=20 ${PAREC_PROC_FLAG:+"$PAREC_PROC_FLAG"} -d "$MONITOR_SOURCE" | \
python3 /dev/fd/3 "$PORT" "$BEACON_PORT" "$PC_NAME" "$CONNECT_IPS" 3<<'PYEOF'
import ipaddress, os, queue, shutil, socket, subprocess, sys, threading

port = int(sys.argv[1])
beacon_port = int(sys.argv[2])
pc_name = sys.argv[3]
connect_raw = sys.argv[4].strip()

stop = threading.Event()
beacon_wake = threading.Event()
lock = threading.Lock()
clients = []

def get_net_targets():
    items = []
    seen = set()
    if shutil.which("ip"):
        try:
            out = subprocess.check_output(["ip", "-4", "-o", "addr", "show", "scope", "global", "up"], universal_newlines=True, stderr=subprocess.DEVNULL)
            for line in out.splitlines():
                parts = line.split()
                if len(parts) >= 4:
                    ip = parts[3].split("/")[0]
                    if ip.startswith("127.") or ip in seen:
                        continue
                    brd = parts[parts.index("brd") + 1] if "brd" in parts else None
                    if not brd:
                        o = ip.split(".")
                        brd = f"{o[0]}.{o[1]}.{o[2]}.255"
                    seen.add(ip)
                    items.append((ip, brd))
        except Exception:
            pass
    if not items and shutil.which("hostname"):
        try:
            for tok in subprocess.check_output(["hostname", "-I"], universal_newlines=True, stderr=subprocess.DEVNULL).split():
                try:
                    if not ipaddress.IPv4Address(tok).is_loopback and tok not in seen:
                        o = tok.split(".")
                        seen.add(tok)
                        items.append((tok, f"{o[0]}.{o[1]}.{o[2]}.255"))
                except ValueError:
                    pass
        except Exception:
            pass
    return items or [(None, "255.255.255.255")]

def add_client():
    q = queue.Queue(maxsize=4)
    with lock:
        clients.append(q)
    return q

def remove_client(q):
    with lock:
        if q in clients:
            clients.remove(q)

def broadcast(chunk):
    with lock:
        snap = list(clients)
    for q in snap:
        if q.full():
            try:
                q.get_nowait()
            except queue.Empty:
                pass
        try:
            q.put_nowait(chunk)
        except queue.Full:
            pass

def serve_client(conn, addr):
    print(f"[+] Telemóvel ligado: {addr[0]}:{addr[1]}", file=sys.stderr, flush=True)
    q = add_client()
    try:
        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        conn.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
        conn.settimeout(1.5)
        while not stop.is_set():
            try:
                data = q.get(timeout=0.4)
                conn.sendall(data)
            except queue.Empty:
                continue
    except OSError:
        pass
    finally:
        remove_client(q)
        try:
            conn.close()
        except OSError:
            pass
        print(f"[-] Telemóvel desligado: {addr[0]}:{addr[1]}", file=sys.stderr, flush=True)

def tcp_server():
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
    srv.bind(("0.0.0.0", port))
    srv.listen(8)
    srv.settimeout(1.0)
    try:
        while not stop.is_set():
            try:
                conn, addr = srv.accept()
                threading.Thread(target=serve_client, args=(conn, addr), daemon=True).start()
            except socket.timeout:
                continue
    finally:
        srv.close()

def push_worker(target_ip):
    while not stop.is_set():
        q = add_client()
        sock = None
        try:
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 8192)
            sock.settimeout(4.0)
            sock.connect((target_ip, port))
            sock.settimeout(1.5)
            sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            print(f"[✓] Ligado a {target_ip}:{port}", file=sys.stderr, flush=True)
            while not stop.is_set():
                try:
                    sock.sendall(q.get(timeout=0.5))
                except queue.Empty:
                    continue
        except OSError:
            if not stop.is_set():
                stop.wait(2.0)
        finally:
            remove_client(q)
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass

def beacon_loop():
    msg = f"AUDIOBRIDGE_PC|{pc_name}|{port}".encode("utf-8")
    while not stop.is_set():
        for local_ip, brd in get_net_targets():
            for target in ("255.255.255.255", brd):
                if not target:
                    continue
                try:
                    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
                    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
                    if local_ip:
                        s.bind((local_ip, 0))
                    s.sendto(msg, (target, beacon_port))
                    s.close()
                except OSError:
                    pass
        beacon_wake.wait(2.0)
        beacon_wake.clear()

def tty_reload_listener():
    try:
        with open("/dev/tty", "r") as tty:
            while not stop.is_set():
                line = tty.readline()
                if not line:
                    break
                if line.strip().lower() == "r":
                    ips = ", ".join(ip for ip, _ in get_net_targets() if ip) or "127.0.0.1"
                    print(f"[↻] IP(s) actualizados: {ips}", file=sys.stderr, flush=True)
                    beacon_wake.set()
    except OSError:
        pass

if connect_raw:
    for ip in [x.strip() for x in connect_raw.split(",") if x.strip()]:
        threading.Thread(target=push_worker, args=(ip,), daemon=True).start()
else:
    threading.Thread(target=tcp_server, daemon=True).start()
    threading.Thread(target=beacon_loop, daemon=True).start()

threading.Thread(target=tty_reload_listener, daemon=True).start()

stdin_fd = sys.stdin.fileno()
leftover = b""
try:
    while not stop.is_set():
        chunk = os.read(stdin_fd, 1764)
        if not chunk:
            break
        data = leftover + chunk
        aligned = len(data) - (len(data) % 4)
        if aligned > 0:
            broadcast(data[:aligned])
        leftover = data[aligned:]
except KeyboardInterrupt:
    pass
finally:
    stop.set()
    beacon_wake.set()
PYEOF
