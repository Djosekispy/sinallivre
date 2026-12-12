#!/usr/bin/env bash
# ==============================================================================
# AudioBridge Linux Native — Zero dependências externas (PulseAudio / PipeWire)
# Utiliza apenas parec, pacat e pactl nativos do sistema (+ Python3 stdlib/GTK).
#
# Modos:
#   ./audiobridge_linux.sh              -> PC -> Telemóvel(is) (Servidor + aba Canais)
#   ./audiobridge_linux.sh --connect IP -> Envia directamente para 1 ou mais IPs (ex: IP1,IP2)
#   ./audiobridge_linux.sh --mic        -> Cria microfone virtual "AudioBridge_Microfone" no Linux
#   ./audiobridge_linux.sh --gui        -> Abre a janela gráfica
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
PHONE_SCREEN_PORT="${PHONE_SCREEN_PORT:-5003}"
PC_MIC_PORT="${PC_MIC_PORT:-5004}"
BEACON_PORT=5001
PC_NAME="$(hostname 2>/dev/null || echo 'Linux-PC')"
MODE="serve"
CONTENT_MODE="audio"
CONNECT_IPS=""
CUSTOM_DEVICE=""
ROOM_PIN=""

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
  (sem argumentos)      PC -> Telemóveis no terminal
  --gui                 Abre a janela principal do SinalLivre PC
  --tv                  Abre o Modo TV (ver vários computadores na mesma rede)
  --receive-screen      Abre a janela para ver e controlar o ecrã do telemóvel
  --interactive         Menu interactivo no terminal
  --connect END1,END2   Envia som directamente para os endereços indicados
  --mic                 Recebe som do telemóvel no computador
  --audio               Partilha só som do computador (padrão)
  --audio-video         Partilha som e ecrã do computador
  --video               Partilha só ecrã do computador
  --content MODO        Define o conteúdo: audio, audio_video ou video
  --pin CÓDIGO          Define um PIN opcional para proteger a partilha da sala
  --device FONTE        Define manualmente a saída de som do sistema
  --name NOME           Nome deste computador visível na rede (padrão: $PC_NAME)

Instalação no sistema:
  --install             Instala o SinalLivre no sistema e cria ícone
  --uninstall           Remove o SinalLivre instalado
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
        --tv)
            MODE="tv"
            shift
            ;;
        --receive-screen)
            MODE="receive_screen"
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
        --pin)
            ROOM_PIN="${2:-}"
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
        --phone-screen-port)
            PHONE_SCREEN_PORT="${2:-5003}"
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
Name=SinalLivre PC
GenericName=Áudio e Vídeo Sem Fios
Comment=Transmitir áudio e vídeo do PC para o telemóvel ou usar o telemóvel como microfone via Wi-Fi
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

    echo "[✓] SinalLivre instalado com sucesso!"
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
    echo "[✓] SinalLivre removido do sistema."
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
LOOPBACK_MOD_ID=""

cleanup() {
    if [[ -n "$LOOPBACK_MOD_ID" ]]; then
        LC_ALL=C pactl unload-module "$LOOPBACK_MOD_ID" >/dev/null 2>&1 || true
    fi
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

if [[ "$MODE" == "gui" || "$MODE" == "interactive" || "$MODE" == "tv" || "$MODE" == "receive_screen" || ( "$MODE" == "serve" && "$CONTENT_MODE" != "audio" ) ]]; then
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

    python3 /dev/fd/3 "$LAUNCH_PY_MODE" "$PORT" "$BEACON_PORT" "$PC_NAME" "$CONNECT_IPS" "$CUSTOM_DEVICE" "$INSTALLED_ICON" "$SCRIPT_PATH" "$VIDEO_PORT" "$CONTENT_MODE" "$PC_MIC_PORT" "$ROOM_PIN" "$PHONE_SCREEN_PORT" 3<<'PYEOF'
import ipaddress
import json
import os
import queue
import re
import select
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
default_pc_mic_port = int(sys.argv[11]) if len(sys.argv) > 11 else 5004
initial_pin = sys.argv[12].strip() if len(sys.argv) > 12 else ""
default_phone_screen_port = int(sys.argv[13]) if len(sys.argv) > 13 else 5003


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
    def __init__(self, on_update=None, on_log=None, on_phone_screen=None):
        self.mode = "serve"  # "serve", "mic", "phone_screen", "mic_screen", "tv"
        self.content_mode = initial_content  # "audio", "audio_video", "video"
        self.mic_output_mode = "both"  # "both", "speakers", "virtual_mic"
        self.port = default_port
        self.video_port = default_video_port
        self.phone_screen_port = default_phone_screen_port
        self.pc_mic_port = default_pc_mic_port
        self.pc_name = pc_name
        self.room_pin = initial_pin
        self.connect_ips = initial_connect
        self.selected_sink = initial_device
        self.running = False

        self.on_update = on_update
        self.on_log = on_log
        self.on_phone_screen = on_phone_screen

        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._beacon_wake = threading.Event()
        self._clients = []
        self._video_clients = []
        self._pc_mic_clients = []
        self._latest_sps = None
        self._latest_pps = None
        self._threads = []
        self._proc = None
        self._video_proc = None
        self._pc_mic_proc = None
        self._sock = None
        self._video_sock = None
        self._phone_screen_sock = None
        self._pc_mic_sock = None
        self._sink_mod_id = None
        self._src_mod_id = None
        self._loopback_mod_id = None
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
            self._log(f"[↻] Endereço actualizado: {new_ips}")
        else:
            self._log(f"[↻] Ligação de rede verificada: {new_ips}")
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

        if self.mode in ("mic", "mic_screen"):
            ok = self._start_mic_mode()
        elif self.mode == "phone_screen":
            ok = self._start_phone_screen_mode()
        elif self.mode == "tv":
            ok = self._start_tv_mode()
        else:
            ok = self._start_pc_media_mode()

        self.running = ok
        self._emit_update()
        return ok

    def stop(self):
        self._stop_event.set()
        self._beacon_wake.set()
        self.running = False

        for s_attr in ("_sock", "_video_sock", "_phone_screen_sock", "_pc_mic_sock"):
            sock = getattr(self, s_attr, None)
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
                setattr(self, s_attr, None)

        for p_attr in ("_proc", "_video_proc", "_pc_mic_proc"):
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
            self._pc_mic_clients.clear()
            self._latest_sps = None
            self._latest_pps = None

        self._emit_update()

    def _unload_virtual_mic(self):
        env = pulse_env()
        for mod_id in (self._loopback_mod_id, self._src_mod_id, self._sink_mod_id):
            if mod_id:
                try:
                    subprocess.call(["pactl", "unload-module", str(mod_id)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                except Exception:
                    pass
        self._loopback_mod_id = None
        self._src_mod_id = None
        self._sink_mod_id = None

    def _verify_pin_handshake(self, conn):
        pin = (self.room_pin or "").strip()
        if not pin:
            return True
        try:
            conn.settimeout(0.9)
            buf = bytearray()
            while len(buf) < 64:
                b = conn.recv(1)
                if not b or b == b"\n":
                    break
                if b != b"\r":
                    buf.extend(b)
            line = buf.decode("utf-8", errors="ignore").strip()
            if line == ("PIN:" + pin):
                return True
            try:
                conn.sendall(b"ERR:PIN\n")
            except OSError:
                pass
            return False
        except OSError:
            try:
                conn.sendall(b"ERR:PIN\n")
            except OSError:
                pass
            return False

    def _beacon_loop(self, prefix):
        while not self._stop_event.is_set():
            if prefix == "AUDIOBRIDGE_PC":
                pin_flag = 1 if (self.room_pin or "").strip() else 0
                raw_msg = f"{prefix}|{self.pc_name}|{self.port}|{self.beacon_media_tag()}|{self.video_port}|{self.pc_mic_port}|{pin_flag}|{self.phone_screen_port}"
            else:
                if self.mode == "phone_screen":
                    phone_tag = "VIDEO"
                elif self.mode == "mic_screen":
                    phone_tag = "AUDIO_VIDEO"
                else:
                    phone_tag = "AUDIO"
                raw_msg = f"{prefix}|{self.pc_name}|{self.port}|{self.phone_screen_port}|{phone_tag}"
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

    def _setup_phone_screen_server(self):
        if self.on_phone_screen is None:
            return

        def phone_screen_server():
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                srv.bind(("0.0.0.0", self.phone_screen_port))
                srv.listen(4)
                srv.settimeout(0.8)
                self._phone_screen_sock = srv
                while not self._stop_event.is_set():
                    try:
                        conn, addr = srv.accept()
                        self._log("[+] Telemóvel ligado para partilhar ecrã")
                        if self.on_phone_screen is not None:
                            self.on_phone_screen(conn, addr)
                        else:
                            try:
                                conn.close()
                            except OSError:
                                pass
                    except socket.timeout:
                        continue
                    except OSError:
                        break
            except OSError:
                self._log("[!] Não foi possível preparar a recepção do ecrã do telemóvel.")
            finally:
                try:
                    srv.close()
                except OSError:
                    pass

        self._threads.append(threading.Thread(target=phone_screen_server, daemon=True))

    def _start_phone_screen_mode(self):
        if self.on_phone_screen is None:
            self._last_error = "Janela de visualização indisponível."
            self._log(f"[!] {self._last_error}")
            return False
        self._setup_phone_screen_server()
        self._threads.append(threading.Thread(target=self._beacon_loop, args=("AUDIOBRIDGE_PC_MIC",), daemon=True))
        for t in self._threads:
            t.start()
        self._log("[✓] Pronto para receber e controlar o ecrã do telemóvel.")
        return True

    def _start_tv_mode(self):
        self._log("[✓] Modo TV activo. Seleccione um computador na janela Ver Sala.")
        return True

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

        self._setup_phone_screen_server()
        if not targets:
            self._setup_pc_mic_server()
            self._threads.append(threading.Thread(target=self._beacon_loop, args=("AUDIOBRIDGE_PC",), daemon=True))

        for t in self._threads:
            t.start()
        return True

    def _setup_pc_mic_server(self):
        # Servidor sob demanda na porta 5004 para Modo TV (só captura o microfone do PC quando há supervisor ligado)
        env = pulse_env()

        def ensure_mic_proc():
            if self._pc_mic_proc is not None and self._pc_mic_proc.poll() is None:
                return
            cmd = ["parec", "--format=s16le", "--rate=44100", "--channels=2", "--latency-msec=20"]
            if supports_process_time("parec", env):
                cmd.append("--process-time-msec=10")
            cmd.extend(["-d", "@DEFAULT_SOURCE@"])
            try:
                proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0, env=env)
                self._pc_mic_proc = proc
            except Exception:
                return

            def mic_reader():
                stdout_fd = proc.stdout.fileno()
                leftover = b""
                while not self._stop_event.is_set() and proc.poll() is None:
                    with self._lock:
                        has_clients = len(self._pc_mic_clients) > 0
                    if not has_clients:
                        break
                    try:
                        chunk = os.read(stdout_fd, 1764)
                    except OSError:
                        break
                    if not chunk:
                        break
                    data = leftover + chunk
                    aligned = len(data) - (len(data) % 4)
                    if aligned > 0:
                        with self._lock:
                            snap = list(self._pc_mic_clients)
                        for q in snap:
                            if q.full():
                                try:
                                    q.get_nowait()
                                except queue.Empty:
                                    pass
                            try:
                                q.put_nowait(data[:aligned])
                            except queue.Full:
                                pass
                    leftover = data[aligned:]
                try:
                    proc.terminate()
                except Exception:
                    pass
                if self._pc_mic_proc is proc:
                    self._pc_mic_proc = None

            threading.Thread(target=mic_reader, daemon=True).start()

        def serve_mic_client(conn, addr):
            if not self._verify_pin_handshake(conn):
                try:
                    conn.close()
                except OSError:
                    pass
                return
            q = queue.Queue(maxsize=4)
            with self._lock:
                self._pc_mic_clients.append(q)
                ensure_mic_proc()
            self._log(f"[+] Monitorização áudio (Mic PC): {addr[0]}")
            try:
                conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                conn.settimeout(1.5)
                while not self._stop_event.is_set():
                    try:
                        conn.sendall(q.get(timeout=0.4))
                    except queue.Empty:
                        continue
            except OSError:
                pass
            finally:
                with self._lock:
                    if q in self._pc_mic_clients:
                        self._pc_mic_clients.remove(q)
                try:
                    conn.close()
                except OSError:
                    pass

        def mic_tcp_server():
            srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                srv.bind(("0.0.0.0", self.pc_mic_port))
                srv.listen(4)
                srv.settimeout(0.8)
                self._pc_mic_sock = srv
                while not self._stop_event.is_set():
                    try:
                        conn, addr = srv.accept()
                        threading.Thread(target=serve_mic_client, args=(conn, addr), daemon=True).start()
                    except socket.timeout:
                        continue
                    except OSError:
                        break
            except OSError:
                pass
            finally:
                try:
                    srv.close()
                except OSError:
                    pass

        self._threads.append(threading.Thread(target=mic_tcp_server, daemon=True))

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
            if not self._verify_pin_handshake(conn):
                try:
                    conn.close()
                except OSError:
                    pass
                return
            self._log(f"[+] Dispositivo ligado (áudio): {addr[0]}:{addr[1]}")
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
                self._log(f"[-] Dispositivo desligado (áudio): {addr[0]}")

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
                "!", "video/x-raw,format=I420",
                "!", "x264enc", "tune=zerolatency", "speed-preset=ultrafast", "bitrate=2200", "key-int-max=24", "bframes=0", "byte-stream=true",
                "!", "video/x-h264,stream-format=byte-stream",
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
            if not self._verify_pin_handshake(conn):
                try:
                    conn.close()
                except OSError:
                    pass
                return
            self._log(f"[+] Dispositivo ligado (vídeo): {addr[0]}:{addr[1]}")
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
                self._log(f"[-] Dispositivo desligado (vídeo): {addr[0]}")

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
        out_mode = self.mic_output_mode if self.mic_output_mode in ("both", "speakers", "virtual_mic") else "both"
        playback_device = "@DEFAULT_SINK@"

        if out_mode in ("both", "virtual_mic"):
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
                subprocess.call(["pactl", "set-sink-mute", "AudioBridge_VirtualMic_Sink", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                subprocess.call(["pactl", "set-sink-volume", "AudioBridge_VirtualMic_Sink", "100%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                playback_device = "AudioBridge_VirtualMic_Sink"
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
                subprocess.call(["pactl", "set-source-mute", "AudioBridge_VirtualMic", "0"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                subprocess.call(["pactl", "set-source-volume", "AudioBridge_VirtualMic", "100%"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=env)
                self._log("[✓] Microfone virtual criado: AudioBridge_Microfone")
            except Exception:
                self._src_mod_id = None
                self._log("[✓] Fonte virtual criada: Monitor of AudioBridge_Saida_Interna")

            if out_mode == "both":
                try:
                    self._loopback_mod_id = subprocess.check_output(
                        [
                            "pactl", "load-module", "module-loopback",
                            "source=AudioBridge_VirtualMic_Sink.monitor",
                            "latency_msec=15",
                        ],
                        universal_newlines=True,
                        stderr=subprocess.DEVNULL,
                        env=env,
                    ).strip()
                    self._log("[✓] Escuta directa activa nos altifalantes + Microfone Virtual")
                except Exception:
                    self._loopback_mod_id = None
                    playback_device = "@DEFAULT_SINK@"
                    self._log("[i] Loopback indisponível; a reproduzir nos altifalantes padrão.")
        else:
            self._log("[✓] Modo Altifalantes: som do telemóvel directo no dispositivo padrão")

        pacat_cmd = [
            "pacat", "--playback",
            f"--device={playback_device}",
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
                sock.setblocking(False)
                self._sock = sock
                while not self._stop_event.is_set():
                    try:
                        ready, _, _ = select.select([sock], [], [], 0.25)
                    except (OSError, ValueError):
                        break
                    if not ready:
                        continue
                    pkts = []
                    while not self._stop_event.is_set():
                        try:
                            data, _ = sock.recvfrom(8192)
                            if len(data) > 8:
                                pkts.append(data)
                        except BlockingIOError:
                            break
                        except OSError:
                            break
                    if pkts and stdin_fd is not None:
                        # Descarta backlog antigo para manter latência <= 40ms
                        for pkt in pkts[-2:]:
                            pcm = pkt[8:]
                            aligned = len(pcm) - (len(pcm) % 4)
                            if aligned > 0:
                                write_all_fd(stdin_fd, pcm[:aligned])
            except (OSError, BrokenPipeError) as exc:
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
        self._setup_phone_screen_server()
        self._threads.append(threading.Thread(target=self._beacon_loop, args=("AUDIOBRIDGE_PC_MIC",), daemon=True))
        for t in self._threads:
            t.start()
        return True


def run_cli_headless():
    engine = LinuxAudioBridgeEngine()
    print("==============================================================")
    print("  SinalLivre — PC -> Telemóveis")
    print(f"  A partilhar : {engine.content_label()}")
    print(f"  Endereço    : {engine.all_ips_text()}")
    print(f"  Nome na rede: '{engine.pc_name}'")
    print("==============================================================")
    print("  Dica: escreva 'r' + Enter para actualizar a rede.")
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
    mode_cycle = ["serve", "mic", "phone_screen", "mic_screen"]
    mode_labels = {
        "serve": f"PC -> Telemóveis ({engine.content_label()})",
        "mic": "Telemóvel -> PC (Microfone / Som)",
        "phone_screen": "Telemóvel -> PC (Ecrã e Controlo)",
        "mic_screen": "Telemóvel -> PC (Som + Ecrã)",
    }
    while True:
        print("\n==============================================================")
        print("  SinalLivre — Menu")
        print(f"  Estado      : {'ACTIVO' if engine.running else 'PARADO'}")
        print(f"  Modo        : {mode_labels.get(engine.mode, engine.mode)}")
        print(f"  Endereço    : {engine.all_ips_text()}")
        print(f"  Ligados     : {engine.client_count()}")
        print("--------------------------------------------------------------")
        print("  [r] Actualizar rede")
        print("  [s] Ligar / Parar")
        print("  [m] Alternar Modo")
        if engine.mode == "serve":
            print("  [c] Conteúdo (Só Som / Som + Ecrã / Só Ecrã)")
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
            idx = mode_cycle.index(engine.mode) if engine.mode in mode_cycle else 0
            engine.mode = mode_cycle[(idx + 1) % len(mode_cycle)]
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


def recv_exact(sock, n, stop_event=None):
    buf = bytearray()
    while len(buf) < n:
        if stop_event is not None and stop_event.is_set():
            return None
        try:
            chunk = sock.recv(n - len(buf))
        except socket.timeout:
            continue
        if not chunk:
            return None
        buf.extend(chunk)
    return bytes(buf)


def ffmpeg_supports_hevc():
    if not shutil.which("ffmpeg"):
        return False
    try:
        res = subprocess.run(
            ["ffmpeg", "-hide_banner", "-decoders"],
            capture_output=True, text=True, timeout=2.0
        )
        return " hevc " in (res.stdout or "")
    except Exception:
        return False


def decode_video_stream_to_jpegs(conn, stop_event, on_jpeg, on_status=None, pin=""):
    ffmpeg_proc = None
    ffmpeg_thread = None
    ffmpeg_codec = None

    def close_ffmpeg():
        nonlocal ffmpeg_proc, ffmpeg_thread, ffmpeg_codec
        proc = ffmpeg_proc
        th = ffmpeg_thread
        ffmpeg_proc = None
        ffmpeg_thread = None
        ffmpeg_codec = None
        if proc is not None:
            try:
                if proc.stdin:
                    proc.stdin.close()
            except Exception:
                pass
            try:
                proc.terminate()
                proc.wait(timeout=0.8)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
            try:
                if proc.stdout:
                    proc.stdout.close()
            except Exception:
                pass
        if th is not None and th is not threading.current_thread():
            try:
                th.join(timeout=0.4)
            except Exception:
                pass

    def start_ffmpeg(codec_fmt="h264"):
        nonlocal ffmpeg_proc, ffmpeg_thread, ffmpeg_codec
        if ffmpeg_proc is not None and ffmpeg_proc.poll() is None and ffmpeg_codec == codec_fmt:
            return True
        if ffmpeg_proc is not None:
            close_ffmpeg()
        if not shutil.which("ffmpeg"):
            return False
        cmd = [
            "ffmpeg", "-hide_banner", "-loglevel", "error",
            "-fflags", "nobuffer+flush_packets", "-flags", "low_delay",
            "-probesize", "32", "-analyzeduration", "0",
            "-f", codec_fmt, "-i", "pipe:0",
            "-f", "image2pipe", "-vcodec", "mjpeg", "-q:v", "5", "pipe:1",
        ]
        try:
            proc = subprocess.Popen(
                cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
            )
            ffmpeg_proc = proc
            ffmpeg_codec = codec_fmt
        except Exception:
            ffmpeg_proc = None
            ffmpeg_codec = None
            return False

        def stdout_reader(target_proc):
            data_buf = bytearray()
            out_fd = target_proc.stdout.fileno()
            try:
                while not stop_event.is_set() and ffmpeg_proc is target_proc:
                    chunk = os.read(out_fd, 65536)
                    if not chunk:
                        break
                    data_buf.extend(chunk)
                    while True:
                        soi = data_buf.find(b"\xff\xd8")
                        if soi < 0:
                            if len(data_buf) > 1048576:
                                del data_buf[:-2]
                            break
                        if soi > 0:
                            del data_buf[:soi]
                        eoi = data_buf.find(b"\xff\xd9", 2)
                        if eoi < 0:
                            break
                        jpg = bytes(data_buf[: eoi + 2])
                        del data_buf[: eoi + 2]
                        on_jpeg(jpg)
            except Exception:
                pass

        ffmpeg_thread = threading.Thread(target=stdout_reader, args=(proc,), daemon=True)
        ffmpeg_thread.start()
        return True

    try:
        conn.settimeout(2.0)
        if pin:
            conn.sendall(f"PIN:{pin}\n".encode("utf-8"))
        while not stop_event.is_set():
            hdr = recv_exact(conn, 8, stop_event)
            if not hdr:
                break
            if hdr == b"ERR:PIN\n":
                if on_status:
                    on_status("PIN inválido ou recusado pelo PC.")
                break
            magic, length = struct.unpack(">4sI", hdr)
            if length <= 0 or length > 8 * 1024 * 1024:
                continue
            payload = recv_exact(conn, length, stop_event)
            if payload is None:
                break
            if magic == b"ABTS":
                # Timestamp A/V sync do emissor (8 bytes)
                continue
            elif magic == b"ABJP":
                on_jpeg(payload)
            elif magic == b"ABRS":
                close_ffmpeg()
            elif magic in (b"ABH4", b"ABH5"):
                codec_fmt = "hevc" if magic == b"ABH5" else "h264"
                if not start_ffmpeg(codec_fmt):
                    if on_status:
                        on_status("Instale 'ffmpeg' para descodificar vídeo ou aguarde JPEG.")
                    break
                try:
                    ffmpeg_proc.stdin.write(payload)
                    ffmpeg_proc.stdin.flush()
                except Exception:
                    close_ffmpeg()
                    if start_ffmpeg(codec_fmt):
                        try:
                            ffmpeg_proc.stdin.write(payload)
                            ffmpeg_proc.stdin.flush()
                        except Exception:
                            close_ffmpeg()
            else:
                continue
    except OSError as exc:
        if not stop_event.is_set() and on_status:
            on_status(f"Ligação de ecrã terminada: {exc}")
    finally:
        close_ffmpeg()


def find_scrcpy_bin():
    candidates = [
        shutil.which("scrcpy"),
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "scrcpy"),
        "/usr/bin/scrcpy",
        "/usr/local/bin/scrcpy",
    ]
    for cand in candidates:
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def find_adb_bin():
    scrcpy_bin = find_scrcpy_bin()
    candidates = [
        shutil.which("adb"),
        os.path.join(os.path.dirname(scrcpy_bin), "adb") if scrcpy_bin else None,
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "adb"),
        os.path.join(os.path.dirname(os.path.abspath(__file__)), "platform-tools", "adb"),
        os.path.expanduser("~/Android/Sdk/platform-tools/adb"),
        "/usr/lib/android-sdk/platform-tools/adb",
        "/usr/bin/adb",
    ]
    for cand in candidates:
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    return None


def list_usb_adb_devices():
    adb = find_adb_bin()
    if not adb:
        return [], []
    try:
        res = subprocess.run(
            [adb, "devices"],
            capture_output=True,
            text=True,
            timeout=1.8,
        )
        authorized, unauthorized = [], []
        for line in (res.stdout or "").splitlines()[1:]:
            parts = line.strip().split()
            if len(parts) < 2:
                continue
            serial, state = parts[0], parts[1]
            # Ignora ligações Wi-Fi ADB (ip:porta), foca apenas cabo USB / emulador directo
            if ":" in serial and not serial.startswith("emulator-"):
                continue
            if state == "device":
                authorized.append(serial)
            elif state == "unauthorized":
                unauthorized.append(serial)
        return authorized, unauthorized
    except Exception:
        return [], []


class PhoneScreenViewerWindow:
    def __init__(self, on_log=None, on_user_close=None):
        import math
        import gi
        gi.require_version("Gtk", "3.0")
        gi.require_version("Gdk", "3.0")
        gi.require_version("GdkPixbuf", "2.0")
        from gi.repository import Gtk, Gdk, GdkPixbuf, GLib

        self.Gtk = Gtk
        self.Gdk = Gdk
        self.GdkPixbuf = GdkPixbuf
        self.GLib = GLib
        self._math = math
        self.on_log = on_log
        self.on_user_close = on_user_close

        self._conn = None
        self._conn_lock = threading.Lock()
        self._stop_event = threading.Event()
        self._usb_serial = None
        self._usb_procs = []
        self._usb_dev_size = (0, 0)
        self._pixbuf = None
        self._draw_rect = (0, 0, 1, 1)
        self._press_xy = None
        self._press_time = 0.0
        self._last_aspect_key = None
        self._connected = False

        css = b"""
        window.phone-shell {
            background-color: #05070B;
            color: #E2E8F0;
        }
        """
        provider = Gtk.CssProvider()
        try:
            provider.load_from_data(css)
            Gtk.StyleContext.add_provider_for_screen(
                Gdk.Screen.get_default(),
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION,
            )
        except Exception:
            pass

        self.win = Gtk.Window(title="SinalLivre — Telemóvel")
        self.win.get_style_context().add_class("phone-shell")
        self.win.set_default_size(380, 760)
        self.win.connect("delete-event", self._on_delete)
        self.win.connect("key-press-event", self._on_key_press)

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.win.add(body)

        # Apenas um pequeno sinalizador discreto Ligado / Desligado no topo
        top = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        top.set_margin_start(8)
        top.set_margin_end(8)
        top.set_margin_top(3)
        top.set_margin_bottom(3)
        self.status_lbl = Gtk.Label(xalign=0)
        self.status_lbl.set_tooltip_text("Estado da ligação do telemóvel")
        top.pack_start(self.status_lbl, False, False, 0)
        self._top_bar = top
        body.pack_start(top, False, False, 0)

        # Ecrã do telemóvel renderizado por completo sem botões de controlo
        self.canvas = Gtk.DrawingArea()
        self.canvas.set_hexpand(True)
        self.canvas.set_vexpand(True)
        self.canvas.add_events(
            Gdk.EventMask.BUTTON_PRESS_MASK
            | Gdk.EventMask.BUTTON_RELEASE_MASK
            | Gdk.EventMask.POINTER_MOTION_MASK
        )
        self.canvas.connect("draw", self._on_draw)
        self.canvas.connect("button-press-event", self._on_btn_press)
        self.canvas.connect("button-release-event", self._on_btn_release)
        body.pack_start(self.canvas, True, True, 0)

        self._set_connection_badge(False)

    def is_active_session(self):
        return self._connected and not self._stop_event.is_set()

    def is_wifi_connected(self):
        with self._conn_lock:
            return self._conn is not None and not self._stop_event.is_set()

    def active_usb_serial(self):
        return self._usb_serial if (self._connected and not self._stop_event.is_set()) else None

    def _set_connection_badge(self, connected):
        self._connected = bool(connected)
        if connected:
            self.status_lbl.set_markup("<span foreground='#22C55E'><small>● Ligado</small></span>")
            self.status_lbl.set_tooltip_text("Telemóvel ligado")
        else:
            self.status_lbl.set_markup("<span foreground='#94A3B8'><small>○ Desligado</small></span>")
            self.status_lbl.set_tooltip_text("Sem ligação activa")

    def show(self):
        self.win.show_all()
        self.win.present()

    def _on_delete(self, _w, _ev):
        closed_usb = self._usb_serial
        self.close_stream()
        if self.on_user_close is not None:
            try:
                self.on_user_close(closed_usb)
            except Exception:
                pass
        self.win.hide()
        return True

    def _kill_usb_procs(self):
        procs = list(self._usb_procs)
        self._usb_procs = []
        for p in procs:
            try:
                p.terminate()
            except Exception:
                pass
        for p in procs:
            try:
                p.kill()
            except Exception:
                pass

    def close_stream(self, notify_ui=True):
        self._stop_event.set()
        self._usb_serial = None
        self._kill_usb_procs()
        with self._conn_lock:
            if self._conn is not None:
                try:
                    self._conn.close()
                except OSError:
                    pass
                self._conn = None
        self._pixbuf = None
        self._last_aspect_key = None
        if notify_ui:
            try:
                self.GLib.idle_add(self._set_connection_badge, False)
                self.GLib.idle_add(self.canvas.queue_draw)
            except Exception:
                pass

    def _adapt_window_orientation(self, iw, ih):
        if iw <= 0 or ih <= 0:
            return
        is_land = iw > ih
        aspect_key = (is_land, round(iw / float(ih), 2))
        if self._last_aspect_key == aspect_key:
            return
        self._last_aspect_key = aspect_key

        work_w, work_h = 1280, 800
        try:
            disp = self.Gdk.Display.get_default()
            if disp is not None:
                gdk_win = self.win.get_window()
                mon = disp.get_monitor_at_window(gdk_win) if gdk_win is not None else disp.get_primary_monitor()
                if mon is not None:
                    wa = mon.get_workarea()
                    if wa.width > 300 and wa.height > 300:
                        work_w, work_h = wa.width, wa.height
        except Exception:
            pass

        top_alloc = self._top_bar.get_allocation()
        chrome_h = top_alloc.height if top_alloc.height > 10 else 24
        ratio = iw / float(ih)
        if is_land:
            target_screen_w = min(int(work_w * 0.80), 960)
            target_screen_h = int(round(target_screen_w / ratio))
            max_screen_h = int(work_h * 0.84) - chrome_h
            if target_screen_h > max_screen_h > 180:
                target_screen_h = max_screen_h
                target_screen_w = int(round(target_screen_h * ratio))
        else:
            target_screen_h = min(int(work_h * 0.86) - chrome_h, 760)
            target_screen_w = int(round(target_screen_h * ratio))
            max_screen_w = int(work_w * 0.72)
            if target_screen_w > max_screen_w > 180:
                target_screen_w = max_screen_w
                target_screen_h = int(round(target_screen_w / ratio))

        try:
            self.win.unmaximize()
        except Exception:
            pass
        self.win.resize(max(240, target_screen_w), max(240, target_screen_h + chrome_h))
        self.win.queue_resize()

    def _push_image_bytes(self, raw_bytes):
        try:
            loader = self.GdkPixbuf.PixbufLoader()
            loader.write(raw_bytes)
            loader.close()
            pb = loader.get_pixbuf()
            if pb is not None:
                def _update():
                    self._pixbuf = pb
                    self._adapt_window_orientation(pb.get_width(), pb.get_height())
                    self.canvas.queue_draw()
                    return False
                self.GLib.idle_add(_update)
                return True
        except Exception:
            pass
        return False

    def attach_connection(self, conn, addr):
        self.close_stream(notify_ui=False)
        self._stop_event.clear()
        with self._conn_lock:
            self._conn = conn
        has_ff = shutil.which("ffmpeg") is not None
        if has_ff and ffmpeg_supports_hevc():
            caps_line = b"CAPS:H264,HEVC,TS\n"
        elif has_ff:
            caps_line = b"CAPS:H264,TS\n"
        else:
            caps_line = b"CAPS:JPEG,TS\n"
        try:
            conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            conn.sendall(caps_line)
        except OSError:
            pass
        self.GLib.idle_add(self.show)
        self.GLib.idle_add(self._set_connection_badge, True)

        def worker():
            def on_jpg(jpg):
                self._push_image_bytes(jpg)

            def on_err(_msg):
                def _off():
                    self._pixbuf = None
                    self._last_aspect_key = None
                    self._set_connection_badge(False)
                    self.canvas.queue_draw()
                    return False
                self.GLib.idle_add(_off)

            decode_video_stream_to_jpegs(conn, self._stop_event, on_jpg, on_status=on_err)
            def _ended():
                if self._usb_serial is None:
                    self._pixbuf = None
                    self._last_aspect_key = None
                    self._set_connection_badge(False)
                    self.canvas.queue_draw()
                return False
            self.GLib.idle_add(_ended)

        threading.Thread(target=worker, daemon=True).start()

    def attach_usb_device(self, serial):
        adb = find_adb_bin()
        if not adb or not serial:
            return
        self.close_stream(notify_ui=False)
        self._stop_event.clear()
        self._usb_serial = serial
        self.GLib.idle_add(self.show)
        self.GLib.idle_add(self._set_connection_badge, True)
        if self.on_log:
            self.on_log(f"[USB] Telemóvel ligado por cabo — ecrã em directo sem precisar de clicar em Partilhar.")

        def query_orientation():
            try:
                r = subprocess.run(
                    [adb, "-s", serial, "shell", "dumpsys", "input"],
                    capture_output=True, text=True, timeout=1.2
                )
                for ln in (r.stdout or "").splitlines():
                    if "SurfaceOrientation" in ln:
                        return ln.split(":")[-1].strip()
            except Exception:
                pass
            return None

        def query_wm_size():
            try:
                r = subprocess.run(
                    [adb, "-s", serial, "shell", "wm", "size"],
                    capture_output=True, text=True, timeout=1.5
                )
                for ln in reversed((r.stdout or "").splitlines()):
                    if "x" in ln and ":" in ln:
                        dim = ln.split(":")[-1].strip()
                        parts = dim.split("x")
                        if len(parts) == 2:
                            return int(parts[0]), int(parts[1])
            except Exception:
                pass
            return (0, 0)

        def usb_worker():
            dw, dh = query_wm_size()
            if dw > 0 and dh > 0:
                self._usb_dev_size = (dw, dh)

            has_ff = shutil.which("ffmpeg") is not None
            scrcpy_bin = find_scrcpy_bin()
            use_screencap_only = not has_ff

            while not self._stop_event.is_set() and self._usb_serial == serial:
                if not use_screencap_only:
                    cur_orient = query_orientation()
                    frames_ok = [0]
                    started_at = time.time()
                    rot_stop = threading.Event()
                    sr_proc = None
                    ff_proc = None
                    try:
                        sr_proc = subprocess.Popen(
                            [
                                adb, "-s", serial, "exec-out",
                                "screenrecord", "--output-format=h264", "--bit-rate", "4000000", "--time-limit", "180", "-"
                            ],
                            stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL,
                            bufsize=0,
                        )
                        ff_proc = subprocess.Popen(
                            [
                                "ffmpeg", "-hide_banner", "-loglevel", "error",
                                "-fflags", "nobuffer+flush_packets", "-flags", "low_delay",
                                "-probesize", "32", "-analyzeduration", "0",
                                "-f", "h264", "-i", "pipe:0",
                                "-f", "image2pipe", "-vcodec", "mjpeg", "-q:v", "5", "pipe:1",
                            ],
                            stdin=sr_proc.stdout,
                            stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL,
                            bufsize=0,
                        )
                        sr_proc.stdout.close()
                        self._usb_procs = [sr_proc, ff_proc]

                        def rot_watcher():
                            last_o = cur_orient
                            while not self._stop_event.is_set() and not rot_stop.is_set() and sr_proc.poll() is None:
                                time.sleep(0.30)
                                next_o = query_orientation()
                                if next_o is not None and last_o is not None and next_o != last_o:
                                    # Reinicia screenrecord imediatamente ao rodar
                                    self._kill_usb_procs()
                                    break
                                if next_o is not None:
                                    last_o = next_o

                        rw = threading.Thread(target=rot_watcher, daemon=True)
                        rw.start()

                        data_buf = bytearray()
                        out_fd = ff_proc.stdout.fileno()
                        while not self._stop_event.is_set() and self._usb_serial == serial:
                            chunk = os.read(out_fd, 65536)
                            if not chunk:
                                break
                            data_buf.extend(chunk)
                            while True:
                                soi = data_buf.find(b"\xff\xd8")
                                if soi < 0:
                                    if len(data_buf) > 1048576:
                                        del data_buf[:-2]
                                    break
                                if soi > 0:
                                    del data_buf[:soi]
                                eoi = data_buf.find(b"\xff\xd9", 2)
                                if eoi < 0:
                                    break
                                jpg = bytes(data_buf[: eoi + 2])
                                del data_buf[: eoi + 2]
                                if self._push_image_bytes(jpg):
                                    frames_ok[0] += 1
                    except Exception:
                        pass
                    finally:
                        rot_stop.set()
                        self._kill_usb_procs()

                    if self._stop_event.is_set() or self._usb_serial != serial:
                        break

                    # Verifica se o dispositivo ainda está ligado por USB
                    auth, _ = list_usb_adb_devices()
                    if serial not in auth:
                        break

                    # Se screenrecord não devolveu frames rapidamente, tenta scrcpy ou screencap
                    if frames_ok[0] == 0 and (time.time() - started_at) < 4.0:
                        if scrcpy_bin:
                            try:
                                def _hide_for_scrcpy():
                                    self.win.hide()
                                    return False
                                self.GLib.idle_add(_hide_for_scrcpy)
                                sp = subprocess.Popen(
                                    [scrcpy_bin, "-s", serial, "--window-title", "SinalLivre — Telemóvel"],
                                    stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL,
                                )
                                self._usb_procs = [sp]
                                while not self._stop_event.is_set() and sp.poll() is None:
                                    time.sleep(0.25)
                                break
                            except Exception:
                                use_screencap_only = True
                        else:
                            use_screencap_only = True
                else:
                    # Fallback universal: screencap PNG contínuo via USB
                    try:
                        res = subprocess.run(
                            [adb, "-s", serial, "exec-out", "screencap", "-p"],
                            capture_output=True,
                            timeout=3.0,
                        )
                        if res.returncode == 0 and len(res.stdout) > 64:
                            self._push_image_bytes(res.stdout)
                        else:
                            auth, _ = list_usb_adb_devices()
                            if serial not in auth:
                                break
                            time.sleep(0.25)
                    except Exception:
                        break
                    time.sleep(0.03)

            def _ended():
                if self._usb_serial == serial:
                    self._usb_serial = None
                    self._pixbuf = None
                    self._last_aspect_key = None
                    self._set_connection_badge(False)
                    self.canvas.queue_draw()
                return False
            self.GLib.idle_add(_ended)

        threading.Thread(target=usb_worker, daemon=True).start()

    def _send_adb_input(self, args):
        serial = self._usb_serial
        adb = find_adb_bin()
        if not serial or not adb:
            return
        def _run():
            try:
                subprocess.run([adb, "-s", serial, "shell", "input"] + args, timeout=2.0, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except Exception:
                pass
        threading.Thread(target=_run, daemon=True).start()

    def _usb_coords(self, nx, ny):
        pb = self._pixbuf
        iw = pb.get_width() if pb is not None else 1080
        ih = pb.get_height() if pb is not None else 1920
        dw, dh = self._usb_dev_size
        if dw > 0 and dh > 0:
            short_s, long_s = min(dw, dh), max(dw, dh)
            tw, th = (long_s, short_s) if iw > ih else (short_s, long_s)
        else:
            tw, th = iw, ih
        return str(int(round(nx * max(1, tw)))), str(int(round(ny * max(1, th))))

    def _send_cmd(self, payload):
        if self._usb_serial is not None:
            cmd = payload.get("cmd")
            if cmd == "tap":
                px, py = self._usb_coords(payload.get("x", 0.5), payload.get("y", 0.5))
                self._send_adb_input(["tap", px, py])
            elif cmd == "swipe":
                x1, y1 = self._usb_coords(payload.get("x1", 0.5), payload.get("y1", 0.5))
                x2, y2 = self._usb_coords(payload.get("x2", 0.5), payload.get("y2", 0.5))
                ms = str(int(payload.get("ms", 250)))
                self._send_adb_input(["swipe", x1, y1, x2, y2, ms])
            elif cmd == "nav":
                act = payload.get("action")
                if act == "back":
                    self._send_adb_input(["keyevent", "4"])
                elif act == "home":
                    self._send_adb_input(["keyevent", "3"])
            elif cmd == "backspace":
                self._send_adb_input(["keyevent", "67"])
            elif cmd == "text":
                val = str(payload.get("value", ""))
                if val:
                    self._send_adb_input(["text", val.replace(" ", "%s")])
            return

        line = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
        with self._conn_lock:
            conn = self._conn
            if conn is None:
                return
            try:
                conn.sendall(line)
            except OSError:
                pass

    def _on_key_press(self, _w, ev):
        if not self._connected:
            return False
        if ev.keyval == self.Gdk.KEY_BackSpace:
            self._send_cmd({"cmd": "backspace"})
            return True
        if ev.keyval == self.Gdk.KEY_Escape:
            self._send_cmd({"cmd": "nav", "action": "back"})
            return True
        if ev.keyval == self.Gdk.KEY_Home:
            self._send_cmd({"cmd": "nav", "action": "home"})
            return True
        ch = ev.string
        if ch and ch.isprintable():
            self._send_cmd({"cmd": "text", "value": ch})
            return True
        return False

    def _rounded_rect_path(self, cr, x, y, w, h, r):
        r = max(0.0, min(r, min(w, h) / 2.0))
        pi = self._math.pi
        cr.new_sub_path()
        cr.arc(x + w - r, y + r, r, -pi / 2, 0)
        cr.arc(x + w - r, y + h - r, r, 0, pi / 2)
        cr.arc(x + r, y + h - r, r, pi / 2, pi)
        cr.arc(x + r, y + r, r, pi, 3 * pi / 2)
        cr.close_path()

    def _on_draw(self, widget, cr):
        alloc = widget.get_allocation()
        w, h = max(1, alloc.width), max(1, alloc.height)
        cr.set_source_rgb(0.020, 0.027, 0.043)  # #05070B fundo limpo
        cr.paint()

        pb = self._pixbuf
        if pb is None:
            # Silhueta minimalista de telemóvel quando desligado
            cx, cy = w / 2.0, h / 2.0
            pw, ph = min(76.0, w * 0.34), min(134.0, h * 0.34)
            if pw > ph * 0.62:
                pw = ph * 0.54
            self._rounded_rect_path(cr, cx - pw / 2.0, cy - ph / 2.0, pw, ph, 12)
            cr.set_source_rgba(0.39, 0.45, 0.55, 0.35)
            cr.set_line_width(2.0)
            cr.stroke()
            cr.arc(cx, cy, 8.0, 0, 2 * self._math.pi)
            cr.set_source_rgba(0.39, 0.45, 0.55, 0.45)
            cr.fill()
            return False

        iw, ih = pb.get_width(), pb.get_height()
        if iw <= 0 or ih <= 0:
            return False
        scale = min(w / float(iw), h / float(ih))
        dw = max(1, int(iw * scale))
        dh = max(1, int(ih * scale))
        dx = (w - dw) // 2
        dy = (h - dh) // 2
        self._draw_rect = (dx, dy, dw, dh)

        scaled = pb.scale_simple(dw, dh, self.GdkPixbuf.InterpType.BILINEAR)
        if scaled is not None:
            self.Gdk.cairo_set_source_pixbuf(cr, scaled, dx, dy)
            cr.paint()
        return False

    def _to_norm(self, x, y):
        dx, dy, dw, dh = self._draw_rect
        nx = max(0.0, min(1.0, (x - dx) / float(max(1, dw))))
        ny = max(0.0, min(1.0, (y - dy) / float(max(1, dh))))
        return nx, ny

    def _on_btn_press(self, _w, ev):
        if ev.button == 3:
            self._send_cmd({"cmd": "nav", "action": "back"})
            return True
        if ev.button == 2:
            self._send_cmd({"cmd": "nav", "action": "home"})
            return True
        if ev.button != 1:
            return False
        self._press_xy = (ev.x, ev.y)
        self._press_time = time.time()
        return True

    def _on_btn_release(self, _w, ev):
        if ev.button != 1 or self._press_xy is None:
            return False
        x0, y0 = self._press_xy
        self._press_xy = None
        dist = ((ev.x - x0) ** 2 + (ev.y - y0) ** 2) ** 0.5
        nx1, ny1 = self._to_norm(x0, y0)
        if dist < 14.0:
            self._send_cmd({"cmd": "tap", "x": round(nx1, 4), "y": round(ny1, 4)})
        else:
            nx2, ny2 = self._to_norm(ev.x, ev.y)
            dur_ms = max(120, min(900, int((time.time() - self._press_time) * 1000)))
            self._send_cmd({
                "cmd": "swipe",
                "x1": round(nx1, 4), "y1": round(ny1, 4),
                "x2": round(nx2, 4), "y2": round(ny2, 4),
                "ms": dur_ms,
            })
        return True


class ClassroomTvWindow:
    """Modo TV (Monitorização de Sala / Provas Práticas — PC -> PC)."""
    def __init__(self, initial_pin="", standalone=False):
        import gi
        gi.require_version("Gtk", "3.0")
        gi.require_version("Gdk", "3.0")
        gi.require_version("GdkPixbuf", "2.0")
        from gi.repository import Gtk, Gdk, GdkPixbuf, GLib

        self.Gtk = Gtk
        self.Gdk = Gdk
        self.GdkPixbuf = GdkPixbuf
        self.GLib = GLib
        self.standalone = standalone

        self._devices = {}  # key=(ip, video_port) -> dict
        self._ordered_keys = []
        self._selected_key = None
        self._audio_mode = "mute"  # "mute", "system", "mic"
        self._stream_stop = threading.Event()
        self._audio_stop = threading.Event()
        self._video_sock = None
        self._audio_sock = None
        self._pacat_proc = None
        self._pixbuf = None
        self._latest_jpg = None
        self._discovery_stop = threading.Event()
        self._is_fullscreen = False

        self.win = Gtk.Window(title="SinalLivre — Ver Sala (Modo TV)")
        self.win.set_default_size(1060, 680)
        self.win.connect("delete-event", self._on_delete)
        self.win.connect("key-press-event", self._on_key_press)

        main_hbox = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        main_hbox.set_border_width(10)
        self.win.add(main_hbox)

        # Barra lateral esquerda: Lista de PCs + ligação manual + PIN
        side = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        side.set_size_request(280, -1)
        main_hbox.pack_start(side, False, True, 0)

        side_hdr = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        lbl = Gtk.Label(xalign=0)
        lbl.set_markup("<b>Computadores na Rede</b>")
        side_hdr.pack_start(lbl, True, True, 0)
        btn_refresh = Gtk.Button(label="↻")
        btn_refresh.set_tooltip_text("Actualizar lista de computadores")
        btn_refresh.connect("clicked", self._clear_and_refresh)
        side_hdr.pack_start(btn_refresh, False, False, 0)
        side.pack_start(side_hdr, False, False, 0)

        pin_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        pin_row.pack_start(Gtk.Label(label="PIN:", xalign=0), False, False, 0)
        self.pin_entry = Gtk.Entry()
        self.pin_entry.set_placeholder_text("Opcional (se a sala exigir)")
        self.pin_entry.set_text(initial_pin)
        pin_row.pack_start(self.pin_entry, True, True, 0)
        side.pack_start(pin_row, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.dev_list = Gtk.ListBox()
        self.dev_list.set_selection_mode(Gtk.SelectionMode.SINGLE)
        self.dev_list.connect("row-selected", self._on_row_selected)
        scroll.add(self.dev_list)
        side.pack_start(scroll, True, True, 0)

        manual_frame = Gtk.Frame(label=" Ligação Manual ")
        man_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        man_box.set_border_width(8)
        manual_frame.add(man_box)
        self.manual_ip = Gtk.Entry()
        self.manual_ip.set_placeholder_text("Endereço do computador")
        man_box.pack_start(self.manual_ip, False, False, 0)
        btn_add_manual = Gtk.Button(label="Ligar")
        btn_add_manual.connect("clicked", self._on_manual_connect)
        man_box.pack_start(btn_add_manual, False, False, 0)
        side.pack_start(manual_frame, False, False, 0)

        # Painel direito: Controlos TV + Ecrã em directo
        right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        main_hbox.pack_start(right, True, True, 0)

        top_bar = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        self.btn_prev = Gtk.Button(label="◀ Anterior")
        self.btn_next = Gtk.Button(label="Seguinte ▶")
        self.btn_prev.connect("clicked", lambda _w: self._zap(-1))
        self.btn_next.connect("clicked", lambda _w: self._zap(+1))

        self.active_lbl = Gtk.Label(xalign=0)
        self.active_lbl.set_markup("<b>Nenhum computador seleccionado</b>")

        self.audio_combo = Gtk.ComboBoxText()
        self.audio_combo.append("mute", "🔇 Sem som")
        self.audio_combo.append("system", "🔊 Som do computador")
        self.audio_combo.append("mic", "🎤 Microfone")
        self.audio_combo.set_active_id("mute")
        self.audio_combo.connect("changed", self._on_audio_changed)

        btn_snap = Gtk.Button(label="📷 Captura")
        btn_snap.set_tooltip_text("Guardar imagem do ecrã actual")
        btn_snap.connect("clicked", self._save_snapshot)

        btn_fs = Gtk.Button(label="⛶ Ecrã Inteiro")
        btn_fs.connect("clicked", self._toggle_fullscreen)

        top_bar.pack_start(self.btn_prev, False, False, 0)
        top_bar.pack_start(self.btn_next, False, False, 0)
        top_bar.pack_start(self.active_lbl, True, True, 8)
        top_bar.pack_start(self.audio_combo, False, False, 0)
        top_bar.pack_start(btn_snap, False, False, 0)
        top_bar.pack_start(btn_fs, False, False, 0)
        right.pack_start(top_bar, False, False, 0)

        self.tv_canvas = Gtk.DrawingArea()
        self.tv_canvas.set_hexpand(True)
        self.tv_canvas.set_vexpand(True)
        self.tv_canvas.connect("draw", self._on_draw)
        right.pack_start(self.tv_canvas, True, True, 0)

        self.status_bar = Gtk.Label(xalign=0)
        self.status_bar.set_markup("<small>À procura de computadores na mesma rede… Use ◀ / ▶ ou as setas para alternar.</small>")
        right.pack_start(self.status_bar, False, False, 0)

    def show(self):
        self._start_discovery()
        self.GLib.timeout_add(1500, self._prune_stale)
        self.win.show_all()
        self.win.present()

    def _on_delete(self, _w, _ev):
        self._stop_streams()
        self._discovery_stop.set()
        if self.standalone:
            self.Gtk.main_quit()
        else:
            self.win.hide()
        return True

    def _toggle_fullscreen(self, _w=None):
        if self._is_fullscreen:
            self.win.unfullscreen()
            self._is_fullscreen = False
        else:
            self.win.fullscreen()
            self._is_fullscreen = True

    def _on_key_press(self, _w, ev):
        focus = self.win.get_focus()
        if isinstance(focus, self.Gtk.Entry):
            return False
        keyval = ev.keyval
        if keyval == self.Gdk.KEY_Left:
            self._zap(-1)
            return True
        if keyval == self.Gdk.KEY_Right:
            self._zap(+1)
            return True
        if keyval == self.Gdk.KEY_Escape and self._is_fullscreen:
            self._toggle_fullscreen()
            return True
        return False

    def _start_discovery(self):
        if hasattr(self, "_disc_thread") and self._disc_thread.is_alive():
            return
        self._discovery_stop.clear()

        def listen():
            sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            try:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
            except Exception:
                pass
            try:
                sock.bind(("0.0.0.0", beacon_port))
                sock.settimeout(0.8)
            except OSError:
                self.GLib.idle_add(self.status_bar.set_text, "Não foi possível procurar computadores na rede.")
                return
            try:
                while not self._discovery_stop.is_set():
                    try:
                        data, addr = sock.recvfrom(1024)
                    except socket.timeout:
                        continue
                    except OSError:
                        break
                    msg = data.decode("utf-8", errors="ignore").strip()
                    parts = msg.split("|")
                    if len(parts) < 3 or parts[0] != "AUDIOBRIDGE_PC":
                        continue
                    name = parts[1].strip() or addr[0]
                    audio_port = int(parts[2]) if parts[2].isdigit() else 5000
                    media_tag = parts[3].strip() if len(parts) >= 4 else "AUDIO"
                    video_port = int(parts[4]) if len(parts) >= 5 and parts[4].isdigit() else 5002
                    mic_port = int(parts[5]) if len(parts) >= 6 and parts[5].isdigit() else 5004
                    pin_req = (parts[6].strip() == "1") if len(parts) >= 7 else False
                    ip = addr[0]
                    self.GLib.idle_add(
                        self._upsert_device,
                        ip, name, audio_port, media_tag, video_port, mic_port, pin_req,
                    )
            finally:
                sock.close()

        self._disc_thread = threading.Thread(target=listen, daemon=True)
        self._disc_thread.start()

    def _upsert_device(self, ip, name, audio_port, media_tag, video_port, mic_port, pin_req):
        key = (ip, video_port)
        is_new = key not in self._devices
        self._devices[key] = {
            "ip": ip,
            "name": name,
            "audio_port": audio_port,
            "media_tag": media_tag,
            "video_port": video_port,
            "mic_port": mic_port,
            "pin_req": pin_req,
            "last_seen": time.time(),
        }
        if is_new:
            self._rebuild_list()
        return False

    def _prune_stale(self):
        if self._discovery_stop.is_set():
            return False
        now = time.time()
        stale = [k for k, d in self._devices.items() if now - d["last_seen"] > 12.0]
        if stale:
            for k in stale:
                self._devices.pop(k, None)
            self._rebuild_list()
        return True

    def _clear_and_refresh(self, _w=None):
        self._devices.clear()
        self._rebuild_list()

    def _rebuild_list(self):
        for child in self.dev_list.get_children():
            self.dev_list.remove(child)
        self._ordered_keys = sorted(self._devices.keys(), key=lambda k: self._devices[k]["name"].lower())
        sel_row = None
        for k in self._ordered_keys:
            d = self._devices[k]
            row = self.Gtk.ListBoxRow()
            row._device_key = k
            lock_txt = " 🔒" if d["pin_req"] else ""
            has_vid = "📺" if "VIDEO" in d["media_tag"] else "🔊"
            media_desc = "Ecrã e som" if d["media_tag"] == "AUDIO_VIDEO" else ("Só ecrã" if d["media_tag"] == "VIDEO" else "Só som")
            lbl = self.Gtk.Label(xalign=0)
            lbl.set_padding(8, 6)
            lbl.set_markup(
                f"<b>{has_vid} {self.GLib.markup_escape_text(d['name'])}{lock_txt}</b>\n"
                f"<small>{media_desc}</small>"
            )
            row.add(lbl)
            self.dev_list.add(row)
            if k == self._selected_key:
                sel_row = row
        self.dev_list.show_all()
        if sel_row is not None:
            self.dev_list.select_row(sel_row)

    def _on_row_selected(self, _lb, row):
        if row is None:
            return
        key = getattr(row, "_device_key", None)
        if key and key != self._selected_key:
            self._connect_device(key)

    def _on_manual_connect(self, _w=None):
        ip = self.manual_ip.get_text().strip()
        if not ip:
            return
        key = (ip, 5002)
        self._devices[key] = {
            "ip": ip, "name": ip, "audio_port": 5000,
            "media_tag": "AUDIO_VIDEO", "video_port": 5002,
            "mic_port": 5004, "pin_req": False, "last_seen": time.time(),
        }
        self._rebuild_list()
        self._connect_device(key)

    def _zap(self, delta):
        if not self._ordered_keys:
            return
        if self._selected_key not in self._ordered_keys:
            idx = 0
        else:
            idx = (self._ordered_keys.index(self._selected_key) + delta) % len(self._ordered_keys)
        self._connect_device(self._ordered_keys[idx])
        self._rebuild_list()

    def _stop_streams(self):
        self._stream_stop.set()
        self._audio_stop.set()
        for attr in ("_video_sock", "_audio_sock"):
            s = getattr(self, attr, None)
            if s is not None:
                try:
                    s.close()
                except OSError:
                    pass
                setattr(self, attr, None)
        if self._pacat_proc is not None:
            try:
                self._pacat_proc.terminate()
                self._pacat_proc.wait(timeout=0.8)
            except Exception:
                try:
                    self._pacat_proc.kill()
                except Exception:
                    pass
            self._pacat_proc = None

    def _connect_device(self, key):
        dev = self._devices.get(key)
        if not dev:
            return
        self._stop_streams()
        self._selected_key = key
        self._pixbuf = None
        self._latest_jpg = None
        self.tv_canvas.queue_draw()
        self.active_lbl.set_markup(
            f"<b>{self.GLib.markup_escape_text(dev['name'])}</b>"
        )
        self._start_video_stream(dev)
        self._start_audio_stream(dev)

    def _start_video_stream(self, dev):
        self._stream_stop.clear()
        pin = self.pin_entry.get_text().strip()

        def worker():
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self._video_sock = sock
            try:
                sock.settimeout(4.0)
                sock.connect((dev["ip"], dev["video_port"]))
                self.GLib.idle_add(self.status_bar.set_text, f"A ver o ecrã de {dev['name']}")
            except OSError:
                self.GLib.idle_add(self.status_bar.set_text, f"Não foi possível mostrar o ecrã de {dev['name']}")
                sock.close()
                return

            def on_jpg(jpg):
                self._latest_jpg = jpg
                try:
                    loader = self.GdkPixbuf.PixbufLoader.new_with_type("jpeg")
                    loader.write(jpg)
                    loader.close()
                    pb = loader.get_pixbuf()
                    if pb is not None:
                        def _ui():
                            self._pixbuf = pb
                            self.tv_canvas.queue_draw()
                            return False
                        self.GLib.idle_add(_ui)
                except Exception:
                    pass

            def on_err(msg):
                self.GLib.idle_add(self.status_bar.set_text, msg)

            decode_video_stream_to_jpegs(sock, self._stream_stop, on_jpg, on_status=on_err, pin=pin)
            try:
                sock.close()
            except OSError:
                pass

        threading.Thread(target=worker, daemon=True).start()

    def _on_audio_changed(self, _w):
        self._audio_mode = self.audio_combo.get_active_id() or "mute"
        self._audio_stop.set()
        if self._audio_sock is not None:
            try:
                self._audio_sock.close()
            except OSError:
                pass
            self._audio_sock = None
        if self._pacat_proc is not None:
            try:
                self._pacat_proc.terminate()
            except Exception:
                pass
            self._pacat_proc = None
        if self._selected_key and self._selected_key in self._devices:
            self._start_audio_stream(self._devices[self._selected_key])

    def _start_audio_stream(self, dev):
        mode = self.audio_combo.get_active_id() or "mute"
        if mode == "mute":
            return
        self._audio_stop.clear()
        pin = self.pin_entry.get_text().strip()
        target_port = dev["mic_port"] if mode == "mic" else dev["audio_port"]

        def worker():
            env = pulse_env()
            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self._audio_sock = sock
            try:
                sock.settimeout(4.0)
                sock.connect((dev["ip"], target_port))
                if pin:
                    sock.sendall(f"PIN:{pin}\n".encode("utf-8"))
                sock.settimeout(2.0)
                cmd = ["pacat", "--playback", "--rate=44100", "--channels=2", "--format=s16le", "--latency-msec=25"]
                proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0, env=env)
                self._pacat_proc = proc
                stdin_fd = proc.stdin.fileno()
                checked_pin = False
                while not self._audio_stop.is_set():
                    try:
                        chunk = sock.recv(4096)
                    except socket.timeout:
                        continue
                    if not chunk:
                        break
                    if not checked_pin:
                        checked_pin = True
                        if chunk.startswith(b"ERR:PIN"):
                            self.GLib.idle_add(self.status_bar.set_text, "PIN incorreto.")
                            break
                    write_all_fd(stdin_fd, chunk)
            except Exception:
                if not self._audio_stop.is_set():
                    self.GLib.idle_add(self.status_bar.set_text, "Som indisponível neste momento.")
            finally:
                try:
                    sock.close()
                except OSError:
                    pass

        threading.Thread(target=worker, daemon=True).start()

    def _save_snapshot(self, _w=None):
        jpg = self._latest_jpg
        if not jpg:
            self.status_bar.set_text("Sem imagem disponível para guardar.")
            return
        base_dir = os.path.expanduser("~/Imagens")
        if not os.path.isdir(base_dir):
            base_dir = os.path.expanduser("~")
        name = "pc"
        if self._selected_key and self._selected_key in self._devices:
            name = re.sub(r"[^A-Za-z0-9_-]", "_", self._devices[self._selected_key]["name"])
        out_path = os.path.join(base_dir, f"SinalLivre_{name}_{time.strftime('%Y%m%d_%H%M%S')}.jpg")
        try:
            with open(out_path, "wb") as f:
                f.write(jpg)
            self.status_bar.set_text(f"Captura guardada: {out_path}")
        except OSError as exc:
            self.status_bar.set_text(f"Erro ao guardar captura: {exc}")

    def _on_draw(self, widget, cr):
        alloc = widget.get_allocation()
        w, h = max(1, alloc.width), max(1, alloc.height)
        cr.set_source_rgb(0.05, 0.07, 0.10)
        cr.paint()
        pb = self._pixbuf
        if pb is None:
            return False
        iw, ih = pb.get_width(), pb.get_height()
        if iw <= 0 or ih <= 0:
            return False
        scale = min(w / float(iw), h / float(ih))
        dw = max(1, int(iw * scale))
        dh = max(1, int(ih * scale))
        dx = (w - dw) // 2
        dy = (h - dh) // 2
        scaled = pb.scale_simple(dw, dh, self.GdkPixbuf.InterpType.BILINEAR)
        if scaled is not None:
            self.Gdk.cairo_set_source_pixbuf(cr, scaled, dx, dy)
            cr.paint()
        return False


def run_tv_mode():
    import gi
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk
    tv = ClassroomTvWindow(initial_pin=initial_pin, standalone=True)
    tv.show()
    Gtk.main()


def run_phone_screen_standalone():
    import gi
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk, GLib
    viewer = PhoneScreenViewerWindow()
    stop_srv = threading.Event()
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", default_phone_screen_port))
    srv.listen(4)
    srv.settimeout(0.8)

    def beacon_loop():
        msg = f"AUDIOBRIDGE_PC_MIC|{pc_name}|{default_port}|{default_phone_screen_port}".encode("utf-8")
        while not stop_srv.is_set():
            for _, local_ip, brd in get_network_interfaces():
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
            stop_srv.wait(2.0)

    def accept_loop():
        while not stop_srv.is_set():
            try:
                conn, addr = srv.accept()
                viewer.attach_connection(conn, addr)
            except socket.timeout:
                continue
            except OSError:
                break

    viewer.win.connect("delete-event", lambda _w, _e: (stop_srv.set(), srv.close(), Gtk.main_quit(), True)[-1])
    threading.Thread(target=beacon_loop, daemon=True).start()
    threading.Thread(target=accept_loop, daemon=True).start()
    viewer.show()
    Gtk.main()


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

    win = Gtk.Window(title="SinalLivre PC")
    win.set_default_size(440, 500)
    win.set_border_width(14)
    try:
        win.set_wmclass("audiobridge", "SinalLivre PC")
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
    header.set_markup("<b>SinalLivre PC</b>")
    header.set_xalign(0)
    vbox.pack_start(header, False, False, 0)

    # Cartão de endereço do computador
    ip_frame = Gtk.Frame(label=" Endereço do computador ")
    ip_box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
    ip_box.set_border_width(10)
    ip_frame.add(ip_box)

    ip_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    ip_label = Gtk.Label()
    ip_label.set_selectable(True)
    ip_label.set_xalign(0)
    ip_row.pack_start(ip_label, True, True, 0)

    btn_copy_ip = Gtk.Button(label="Copiar")
    btn_reload_ip = Gtk.Button(label="↻ Actualizar")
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
    mode_combo.append("serve", "PC → Telemóveis (Som / Ecrã)")
    mode_combo.append("mic", "Telemóvel → PC (Microfone / Som)")
    mode_combo.append("phone_screen", "Telemóvel → PC (Ecrã e Controlo)")
    mode_combo.append("mic_screen", "Telemóvel → PC (Som + Ecrã)")
    mode_combo.append("tv", "Ver Sala (Modo TV)")
    mode_combo.set_active(0)
    mode_row.pack_start(mode_combo, True, True, 0)
    cfg_box.pack_start(mode_row, False, False, 0)

    content_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    content_row.pack_start(Gtk.Label(label="Partilhar:", xalign=0), False, False, 0)
    content_combo = Gtk.ComboBoxText()
    content_combo.append("audio", "Só Som")
    content_combo.append("audio_video", "Som + Ecrã")
    content_combo.append("video", "Só Ecrã")
    content_combo.set_active_id(initial_content)
    content_row.pack_start(content_combo, True, True, 0)
    cfg_box.pack_start(content_row, False, False, 0)

    sink_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    sink_row.pack_start(Gtk.Label(label="Som:", xalign=0), False, False, 0)
    sink_combo = Gtk.ComboBoxText()
    sink_row.pack_start(sink_combo, True, True, 0)
    btn_reload_sinks = Gtk.Button(label="↻")
    btn_reload_sinks.set_tooltip_text("Actualizar dispositivos de som")
    sink_row.pack_start(btn_reload_sinks, False, False, 0)
    cfg_box.pack_start(sink_row, False, False, 0)

    mic_out_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    mic_out_row.pack_start(Gtk.Label(label="Destino som:", xalign=0), False, False, 0)
    mic_out_combo = Gtk.ComboBoxText()
    mic_out_combo.append("both", "Altifalantes + Microfone")
    mic_out_combo.append("speakers", "Só Altifalantes")
    mic_out_combo.append("virtual_mic", "Só Microfone (chamadas)")
    mic_out_combo.set_active_id("both")
    mic_out_row.pack_start(mic_out_combo, True, True, 0)
    cfg_box.pack_start(mic_out_row, False, False, 0)

    pin_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    pin_row.pack_start(Gtk.Label(label="PIN:", xalign=0), False, False, 0)
    pin_entry = Gtk.Entry()
    pin_entry.set_placeholder_text("Opcional (para proteger a sala)")
    pin_entry.set_text(initial_pin)
    pin_row.pack_start(pin_entry, True, True, 0)
    cfg_box.pack_start(pin_row, False, False, 0)

    ips_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    ips_row.pack_start(Gtk.Label(label="Destinos:", xalign=0), False, False, 0)
    target_entry = Gtk.Entry()
    target_entry.set_placeholder_text("Automático se ficar vazio")
    target_entry.set_text(initial_connect)
    ips_row.pack_start(target_entry, True, True, 0)
    cfg_box.pack_start(ips_row, False, False, 0)

    vbox.pack_start(cfg_frame, False, False, 0)

    # Aviso visível quando partilha ecrã
    privacy_lbl = Gtk.Label(xalign=0)
    privacy_lbl.set_line_wrap(True)
    privacy_lbl.set_markup(
        "<span foreground='#B45309'><small>👁 O seu ecrã está visível para dispositivos ligados na mesma rede.</small></span>"
    )
    vbox.pack_start(privacy_lbl, False, False, 0)

    # Barra rápida: Ver Sala (Modo TV) + Ecrã do Telemóvel
    tools_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
    btn_tv_mode = Gtk.Button(label="📺 Ver Sala (Modo TV)")
    btn_phone_screen = Gtk.Button(label="📱 Ecrã do Telemóvel")
    tools_row.pack_start(btn_tv_mode, True, True, 0)
    tools_row.pack_start(btn_phone_screen, True, True, 0)
    vbox.pack_start(tools_row, False, False, 0)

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

    usb_stop_event = threading.Event()
    dismissed_usb_serial = [None]
    warned_unauth_serials = set()

    def on_viewer_user_close(closed_serial):
        if closed_serial:
            dismissed_usb_serial[0] = closed_serial

    phone_viewer_ref = [PhoneScreenViewerWindow(on_log=append_log, on_user_close=on_viewer_user_close)]
    tv_window_ref = [None]

    def get_or_create_phone_viewer():
        return phone_viewer_ref[0]

    def on_phone_screen_cb(conn, addr):
        viewer = get_or_create_phone_viewer()
        viewer.attach_connection(conn, addr)

    engine = LinuxAudioBridgeEngine(on_log=append_log, on_phone_screen=on_phone_screen_cb)

    def usb_watcher_loop():
        while not usb_stop_event.is_set():
            if engine.running and engine.mode in ("phone_screen", "mic_screen"):
                viewer = get_or_create_phone_viewer()
                if not viewer.is_wifi_connected():
                    auth, unauth = list_usb_adb_devices()
                    for ser in unauth:
                        if ser not in warned_unauth_serials:
                            warned_unauth_serials.add(ser)
                            append_log("[USB] Telemóvel ligado por cabo: aceite a ligação no ecrã do telemóvel.")
                    if not auth:
                        dismissed_usb_serial[0] = None
                    else:
                        ser = auth[0]
                        if ser != dismissed_usb_serial[0] and viewer.active_usb_serial() != ser:
                            viewer.attach_usb_device(ser)
                else:
                    dismissed_usb_serial[0] = None
            usb_stop_event.wait(1.2)

    threading.Thread(target=usb_watcher_loop, daemon=True).start()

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
        ip_label.set_markup(f"<big><b>{GLib.markup_escape_text(engine.primary_ip())}</b></big>")
        all_ips_label.set_markup(
            f"<small>Ligações: {GLib.markup_escape_text(engine.all_ips_text())}</small>"
        )
        if engine.running:
            btn_toggle.set_label("Parar")
            if engine.mode == "serve":
                c = engine.client_count()
                status_text = f"● Activo ({engine.content_label()}) — {c} ligado(s)"
            elif engine.mode == "phone_screen":
                status_text = "● A aguardar ecrã do telemóvel"
            elif engine.mode == "mic_screen":
                status_text = "● A receber som + ecrã do telemóvel"
            elif engine.mode == "tv":
                status_text = "● Modo TV activo (Ver Sala)"
            else:
                status_text = "● A receber microfone do telemóvel"
            status_label.set_markup(f"<span foreground='#16A34A'><b>{GLib.markup_escape_text(status_text)}</b></span>")
        else:
            btn_toggle.set_label("Iniciar")
            if engine._last_error:
                status_label.set_markup(
                    f"<span foreground='#DC2626'><b>● Erro: {GLib.markup_escape_text(engine._last_error)}</b></span>"
                )
            else:
                status_label.set_markup("<span foreground='#6B7280'><b>○ Parado</b></span>")

        is_serve = (engine.mode == "serve")
        is_mic_audio = (engine.mode in ("mic", "mic_screen"))
        content_row.set_visible(is_serve)
        content_row.set_sensitive(is_serve)
        mic_out_row.set_visible(is_mic_audio)
        pin_row.set_visible(is_serve)
        pin_row.set_sensitive(not engine.running)
        ips_row.set_visible(is_serve)
        privacy_lbl.set_visible(engine.running and is_serve and engine.content_mode != "audio")
        btn_phone_screen.set_sensitive(True)
        sink_row.set_visible(is_serve)
        sink_row.set_sensitive(not engine.running and is_serve and engine.content_mode != "video")
        mode_combo.set_sensitive(True)
        target_entry.set_sensitive(not engine.running and is_serve and engine.content_mode == "audio")

        if tray_status_item is not None:
            tray_status_item.set_label(f"{engine.primary_ip()} ({'Activo' if engine.running else 'Parado'})")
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
            engine.mic_output_mode = mic_out_combo.get_active_id() or "both"
            engine.room_pin = pin_entry.get_text().strip()
            engine.selected_sink = sink_combo.get_active_id() or ""
            engine.connect_ips = target_entry.get_text().strip()
            if engine.start():
                if engine.mode in ("phone_screen", "mic_screen"):
                    on_open_phone_screen()
                elif engine.mode == "tv":
                    on_open_tv()
        refresh_ui()

    def on_reload_ip(_widget=None):
        engine.reload_network()
        refresh_ui()

    def on_copy_ip(_widget=None):
        clip = Gtk.Clipboard.get(Gdk.SELECTION_CLIPBOARD)
        clip.set_text(engine.primary_ip(), -1)
        append_log(f"[i] Endereço copiado: {engine.primary_ip()}")

    def on_mode_changed(_widget):
        new_mode = mode_combo.get_active_id() or "serve"
        if new_mode == engine.mode:
            return
        was_running = engine.running
        engine.stop()
        engine.mode = new_mode
        engine.mic_output_mode = mic_out_combo.get_active_id() or "both"
        if was_running and engine.start():
            if new_mode in ("phone_screen", "mic_screen"):
                on_open_phone_screen()
            elif new_mode == "tv":
                on_open_tv()
        elif new_mode == "tv":
            on_open_tv()
        refresh_ui()

    def on_mic_out_changed(_widget):
        new_out = mic_out_combo.get_active_id() or "both"
        if new_out == engine.mic_output_mode:
            return
        engine.mic_output_mode = new_out
        if engine.running and engine.mode in ("mic", "mic_screen"):
            engine.stop()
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

    def on_open_tv(_widget=None):
        if tv_window_ref[0] is None:
            tv_window_ref[0] = ClassroomTvWindow(initial_pin=pin_entry.get_text().strip(), standalone=False)
        tv_window_ref[0].show()

    def on_open_phone_screen(_widget=None):
        dismissed_usb_serial[0] = None
        viewer = get_or_create_phone_viewer()
        viewer.show()
        if not viewer.is_active_session():
            auth, _ = list_usb_adb_devices()
            if auth:
                viewer.attach_usb_device(auth[0])

    def on_quit(_widget=None):
        usb_stop_event.set()
        if phone_viewer_ref[0] is not None:
            phone_viewer_ref[0].close_stream()
        engine.stop()
        Gtk.main_quit()

    mic_out_combo.connect("changed", on_mic_out_changed)
    btn_tv_mode.connect("clicked", on_open_tv)
    btn_phone_screen.connect("clicked", on_open_phone_screen)

    btn_toggle.connect("clicked", on_toggle)
    btn_reload_ip.connect("clicked", on_reload_ip)
    btn_copy_ip.connect("clicked", on_copy_ip)
    btn_reload_sinks.connect("clicked", lambda _w: (populate_sinks(), append_log("[↻] Saídas de áudio actualizadas.")))
    mode_combo.connect("changed", on_mode_changed)
    content_combo.connect("changed", on_content_changed)

    # Tray / AppIndicator opcional (se o ambiente gráfico suportar)
    tray_menu = Gtk.Menu()
    tray_status_item = Gtk.MenuItem(label=f"{engine.primary_ip()}")
    tray_status_item.set_sensitive(False)
    tray_menu.append(tray_status_item)

    tray_show_item = Gtk.MenuItem(label="Mostrar Janela")
    tray_show_item.connect("activate", lambda _w: (win.show_all(), win.present()))
    tray_menu.append(tray_show_item)

    tray_reload_item = Gtk.MenuItem(label="↻ Actualizar rede")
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
            status_icon.set_tooltip_text("SinalLivre PC")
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
    win.show_all()
    refresh_ui()
    Gtk.main()


def run_tk_gui():
    import tkinter as tk
    from tkinter import ttk

    root = tk.Tk()
    root.title("SinalLivre PC")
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
        ip_var.set(f"{engine.primary_ip()}")
        all_ips_var.set(f"Ligações: {engine.all_ips_text()}")
        if engine.running:
            btn_toggle.config(text="Parar")
            if engine.mode == "serve":
                status_var.set(f"Activo ({engine.content_label()}) — {engine.client_count()} ligado(s)")
            elif engine.mode == "phone_screen":
                status_var.set("A aguardar ecrã do telemóvel")
            elif engine.mode == "mic_screen":
                status_var.set("A receber som + ecrã do telemóvel")
            elif engine.mode == "tv":
                status_var.set("Modo TV activo (Ver Sala)")
            else:
                status_var.set("A receber microfone do telemóvel")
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

    ttk.Label(frame, text="SinalLivre PC", font=("Sans", 12, "bold")).pack(anchor="w")
    ip_row = ttk.Frame(frame)
    ip_row.pack(fill="x", pady=(8, 2))
    ttk.Label(ip_row, textvariable=ip_var, font=("Monospace", 10, "bold")).pack(side="left")
    ttk.Button(ip_row, text="↻ Actualizar", command=lambda: (engine.reload_network(), refresh())).pack(side="right", padx=(4, 0))
    ttk.Button(ip_row, text="Copiar", command=lambda: (root.clipboard_clear(), root.clipboard_append(engine.primary_ip()))).pack(side="right")
    ttk.Label(frame, textvariable=all_ips_var).pack(anchor="w", pady=(0, 8))

    def switch_mode():
        was = engine.running
        engine.stop()
        engine.mode = mode_var.get()
        engine.content_mode = content_var.get()
        if engine.mode == "tv" and os.path.exists(script_path):
            subprocess.Popen([script_path, "--tv"])
        elif engine.mode in ("phone_screen", "mic_screen") and os.path.exists(script_path):
            subprocess.Popen([script_path, "--receive-screen"])
        if was and engine.mode != "phone_screen":
            engine.start()
        refresh()

    ttk.Radiobutton(frame, text="PC → Telemóveis (Som / Ecrã)", variable=mode_var, value="serve", command=switch_mode).pack(anchor="w")
    ttk.Radiobutton(frame, text="Telemóvel → PC (Microfone / Som)", variable=mode_var, value="mic", command=switch_mode).pack(anchor="w")
    ttk.Radiobutton(frame, text="Telemóvel → PC (Ecrã e Controlo)", variable=mode_var, value="phone_screen", command=switch_mode).pack(anchor="w")
    ttk.Radiobutton(frame, text="Telemóvel → PC (Som + Ecrã)", variable=mode_var, value="mic_screen", command=switch_mode).pack(anchor="w")
    ttk.Radiobutton(frame, text="Ver Sala (Modo TV)", variable=mode_var, value="tv", command=switch_mode).pack(anchor="w")

    ttk.Label(frame, text="Partilhar:").pack(anchor="w", pady=(8, 2))
    content_row = ttk.Frame(frame)
    content_row.pack(fill="x")
    ttk.Radiobutton(content_row, text="Só Som", variable=content_var, value="audio", command=switch_mode).pack(side="left", padx=(0, 8))
    ttk.Radiobutton(content_row, text="Som + Ecrã", variable=content_var, value="audio_video", command=switch_mode).pack(side="left", padx=(0, 8))
    ttk.Radiobutton(content_row, text="Só Ecrã", variable=content_var, value="video", command=switch_mode).pack(side="left")

    ttk.Label(frame, text="Destinos (automático se vazio):").pack(anchor="w", pady=(8, 2))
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


if launch_mode == "tv":
    run_tv_mode()
elif launch_mode == "receive_screen":
    run_phone_screen_standalone()
elif launch_mode == "cli":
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
    echo "  SinalLivre — Telemóvel -> PC"
    echo "  Endereço    : $(get_local_ips)"
    echo "=============================================================="

    # Cria um sink nulo, desactiva mute a 100%, remapeia microfone virtual e liga loopback nos altifalantes
    SINK_MOD_ID=$(LC_ALL=C pactl load-module module-null-sink \
        sink_name=AudioBridge_VirtualMic_Sink \
        sink_properties=device.description="AudioBridge_Saida_Interna")
    LC_ALL=C pactl set-sink-mute AudioBridge_VirtualMic_Sink 0 >/dev/null 2>&1 || true
    LC_ALL=C pactl set-sink-volume AudioBridge_VirtualMic_Sink 100% >/dev/null 2>&1 || true

    SRC_MOD_ID=$(LC_ALL=C pactl load-module module-remap-source \
        master=AudioBridge_VirtualMic_Sink.monitor \
        source_name=AudioBridge_VirtualMic \
        source_properties=device.description="AudioBridge_Microfone" 2>/dev/null || true)
    LC_ALL=C pactl set-source-mute AudioBridge_VirtualMic 0 >/dev/null 2>&1 || true
    LC_ALL=C pactl set-source-volume AudioBridge_VirtualMic 100% >/dev/null 2>&1 || true

    LOOPBACK_MOD_ID=$(LC_ALL=C pactl load-module module-loopback \
        source=AudioBridge_VirtualMic_Sink.monitor \
        latency_msec=15 2>/dev/null || true)

    if [[ -n "$SRC_MOD_ID" ]]; then
        echo "[✓] Microfone virtual criado: 'AudioBridge_Microfone'"
    else
        echo "[✓] Fonte virtual criada: 'Monitor of AudioBridge_Saida_Interna'"
    fi
    if [[ -n "$LOOPBACK_MOD_ID" ]]; then
        echo "[✓] Som activo nos altifalantes do computador."
    fi
    echo "    No telemóvel: escolha '$PC_NAME' em Canais e inicie a partilha."
    echo "    Dica: escreva 'r' + Enter para actualizar a rede. Ctrl+C para sair."

    PACAT_PROC_FLAG=""
    if [[ "$(pacat --help 2>&1 || true)" == *"--process-time-msec"* ]]; then
        PACAT_PROC_FLAG="--process-time-msec=10"
    fi

    # Recebe som do telemóvel e anuncia na rede (incluindo porta de ecrã)
    python3 /dev/fd/3 "$PORT" "$BEACON_PORT" "$PC_NAME" "$PHONE_SCREEN_PORT" 3<<'PYEOF' | PULSE_LATENCY_MSEC=20 pacat --playback --device=AudioBridge_VirtualMic_Sink --rate=44100 --channels=2 --format=s16le --latency-msec=20 ${PACAT_PROC_FLAG:+"$PACAT_PROC_FLAG"}
import ipaddress, os, select, shutil, socket, subprocess, sys, threading

port = int(sys.argv[1])
beacon_port = int(sys.argv[2])
pc_name = sys.argv[3]
video_port = int(sys.argv[4]) if len(sys.argv) > 4 else 5003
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
    msg = f"AUDIOBRIDGE_PC_MIC|{pc_name}|{port}|{video_port}".encode("utf-8")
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
sock.setblocking(False)
out_fd = sys.stdout.fileno()

try:
    while not stop.is_set():
        ready, _, _ = select.select([sock], [], [], 0.25)
        if not ready:
            continue
        pkts = []
        while True:
            try:
                data, _ = sock.recvfrom(8192)
                if len(data) > 8:
                    pkts.append(data)
            except BlockingIOError:
                break
        if pkts:
            for pkt in pkts[-2:]:
                pcm = pkt[8:]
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
echo "  SinalLivre — PC -> Telemóveis"
echo "  Endereço    : $(get_local_ips)"
if [[ -n "$CONNECT_IPS" ]]; then
    echo "  Destinos    : $CONNECT_IPS"
else
    echo "  Nome na rede: '$PC_NAME'"
fi
echo "=============================================================="
echo "  Dica: escreva 'r' + Enter para actualizar a rede."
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
