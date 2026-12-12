<#
.SYNOPSIS
    AudioBridge Windows Native — Icone discreto na barra de tarefas (Tray Icon) sem instalacoes.
.DESCRIPTION
    Usa apenas PowerShell, WinForms, GDI+ e WASAPI/WinMM nativos do Windows 10/11:
      - PC -> Telemoveis (So Audio, Audio + Video do Ecra, ou So Video do Ecra)
      - Telemovel -> PC (Microfone sem fios recebido por UDP e reproduzido na saida seleccionada)
.EXAMPLE
    .\AudioBridgeWin.ps1
    .\AudioBridgeWin.ps1 -Content audio_video
    .\AudioBridgeWin.ps1 -Content video
    .\AudioBridgeWin.ps1 -NoTray
    .\AudioBridgeWin.ps1 -Connect "192.168.1.45,192.168.1.46"
#>
param(
    [string]$Connect = "",
    [int]$Port = 5000,
    [int]$VideoPort = 5002,
    [int]$PhoneScreenPort = 5003,
    [int]$MicPort = 5004,
    [ValidateSet("audio", "audio_video", "video")]
    [string]$Content = "audio",
    [string]$Name = $env:COMPUTERNAME,
    [string]$Pin = "",
    [switch]$NoTray,
    [switch]$MicMode,
    [switch]$TvMode,
    [switch]$ReceiveScreen
)

$ErrorActionPreference = "Stop"

$csharpCode = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace AudioBridgeWin
{
    public enum BridgeMode
    {
        PcToPhones = 0,
        PhoneMicToPc = 1,
        PhoneScreenToPc = 2,
        PhoneMicAndScreenToPc = 3,
        ClassroomTv = 4
    }

    public enum PcContentMode
    {
        AudioOnly = 0,
        AudioAndVideo = 1,
        VideoOnly = 2
    }

    internal static class NativeWindowHelper
    {
        [DllImport("kernel32.dll")]
        private static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        public static void EnableDpiAwareness()
        {
            try { SetProcessDPIAware(); } catch { }
        }

        public static void HideConsole()
        {
            try
            {
                IntPtr h = GetConsoleWindow();
                if (h != IntPtr.Zero)
                {
                    ShowWindow(h, 0); // SW_HIDE
                }
            }
            catch { }
        }
    }

    internal static class WinMmAudioOut
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct WAVEOUTCAPS
        {
            public ushort wMid;
            public ushort wPid;
            public uint vDriverVersion;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string szPname;
            public uint dwFormats;
            public ushort wChannels;
            public ushort wReserved1;
            public uint dwSupport;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct WAVEFORMATEX
        {
            public ushort wFormatTag;
            public ushort nChannels;
            public uint nSamplesPerSec;
            public uint nAvgBytesPerSec;
            public ushort nBlockAlign;
            public ushort wBitsPerSample;
            public ushort cbSize;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct WAVEHDR
        {
            public IntPtr lpData;
            public uint dwBufferLength;
            public uint dwBytesRecorded;
            public IntPtr dwUser;
            public uint dwFlags;
            public uint dwLoops;
            public IntPtr lpNext;
            public IntPtr reserved;
        }

        public const int WAVE_MAPPER = -1;
        public const uint WHDR_DONE = 0x00000001;
        public const uint WHDR_PREPARED = 0x00000002;

        [DllImport("winmm.dll")]
        public static extern uint waveOutGetNumDevs();

        [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
        public static extern uint waveOutGetDevCaps(IntPtr uDeviceID, ref WAVEOUTCAPS pwoc, uint cbwoc);

        [DllImport("winmm.dll")]
        public static extern uint waveOutOpen(out IntPtr phwo, int uDeviceID, ref WAVEFORMATEX pwfx, IntPtr dwCallback, IntPtr dwInstance, uint fdwOpen);

        [DllImport("winmm.dll")]
        public static extern uint waveOutPrepareHeader(IntPtr hwo, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveOutUnprepareHeader(IntPtr hwo, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveOutWrite(IntPtr hwo, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveOutReset(IntPtr hwo);

        [DllImport("winmm.dll")]
        public static extern uint waveOutClose(IntPtr hwo);

        [DllImport("winmm.dll")]
        public static extern uint waveOutSetVolume(IntPtr hwo, uint dwVolume);

        public static List<KeyValuePair<int, string>> GetOutputDevices()
        {
            var list = new List<KeyValuePair<int, string>>();
            list.Add(new KeyValuePair<int, string>(WAVE_MAPPER, "Dispositivo padrao do Windows"));
            uint count = waveOutGetNumDevs();
            uint capsSize = (uint)Marshal.SizeOf(typeof(WAVEOUTCAPS));
            for (uint i = 0; i < count; i++)
            {
                WAVEOUTCAPS caps = new WAVEOUTCAPS();
                if (waveOutGetDevCaps(new IntPtr((int)i), ref caps, capsSize) == 0)
                {
                    list.Add(new KeyValuePair<int, string>((int)i, caps.szPname));
                }
            }
            return list;
        }
    }

    internal static class WinMmAudioIn
    {
        public const int WAVE_MAPPER = -1;
        public const uint CALLBACK_EVENT = 0x00050000;
        public const uint WHDR_DONE = 0x00000001;
        public const uint WHDR_PREPARED = 0x00000002;

        [DllImport("winmm.dll")]
        public static extern uint waveInGetNumDevs();

        [DllImport("winmm.dll")]
        public static extern uint waveInOpen(out IntPtr phwi, int uDeviceID, ref WinMmAudioOut.WAVEFORMATEX pwfx, IntPtr dwCallback, IntPtr dwInstance, uint fdwOpen);

        [DllImport("winmm.dll")]
        public static extern uint waveInPrepareHeader(IntPtr hwi, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveInUnprepareHeader(IntPtr hwi, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveInAddBuffer(IntPtr hwi, IntPtr pwh, uint cbwh);

        [DllImport("winmm.dll")]
        public static extern uint waveInStart(IntPtr hwi);

        [DllImport("winmm.dll")]
        public static extern uint waveInStop(IntPtr hwi);

        [DllImport("winmm.dll")]
        public static extern uint waveInReset(IntPtr hwi);

        [DllImport("winmm.dll")]
        public static extern uint waveInClose(IntPtr hwi);
    }

    internal sealed class WaveOutPlayer : IDisposable
    {
        private const int BufferCount = 6;
        private IntPtr _hWaveOut = IntPtr.Zero;
        private readonly IntPtr[] _hdrPtrs = new IntPtr[BufferCount];
        private readonly IntPtr[] _dataPtrs = new IntPtr[BufferCount];
        private readonly int[] _dataSizes = new int[BufferCount];
        private readonly int _hdrSize = Marshal.SizeOf(typeof(WinMmAudioOut.WAVEHDR));
        private readonly int _flagsOffset = Marshal.OffsetOf(typeof(WinMmAudioOut.WAVEHDR), "dwFlags").ToInt32();
        private int _nextIdx = 0;

        public WaveOutPlayer(int deviceId)
        {
            var fmt = new WinMmAudioOut.WAVEFORMATEX
            {
                wFormatTag = 1,
                nChannels = 2,
                nSamplesPerSec = 44100,
                nBlockAlign = 4,
                nAvgBytesPerSec = 44100 * 4,
                wBitsPerSample = 16,
                cbSize = 0
            };

            uint res = WinMmAudioOut.waveOutOpen(out _hWaveOut, deviceId, ref fmt, IntPtr.Zero, IntPtr.Zero, 0);
            if (res != 0 || _hWaveOut == IntPtr.Zero)
            {
                throw new InvalidOperationException("Falha ao abrir dispositivo de saida (codigo " + res + ").");
            }

            try { WinMmAudioOut.waveOutSetVolume(_hWaveOut, 0xFFFFFFFFu); } catch { }

            for (int i = 0; i < BufferCount; i++)
            {
                _hdrPtrs[i] = Marshal.AllocHGlobal(_hdrSize);
                ZeroMemory(_hdrPtrs[i], _hdrSize);
            }
        }

        private static void ZeroMemory(IntPtr ptr, int size)
        {
            for (int i = 0; i < size; i++) Marshal.WriteByte(ptr, i, 0);
        }

        public void WritePcm(byte[] data, int offset, int length)
        {
            if (_hWaveOut == IntPtr.Zero || length <= 0) return;

            int idx = _nextIdx;
            IntPtr hdrPtr = _hdrPtrs[idx];

            // Aguarda este slot ficar livre se ja estiver em reproducao
            int spins = 0;
            while (spins < 40)
            {
                uint flags = (uint)Marshal.ReadInt32(hdrPtr, _flagsOffset);
                if ((flags & WinMmAudioOut.WHDR_PREPARED) == 0 || (flags & WinMmAudioOut.WHDR_DONE) != 0)
                {
                    break;
                }
                Thread.Sleep(2);
                spins++;
            }

            uint curFlags = (uint)Marshal.ReadInt32(hdrPtr, _flagsOffset);
            if ((curFlags & WinMmAudioOut.WHDR_PREPARED) != 0)
            {
                WinMmAudioOut.waveOutUnprepareHeader(_hWaveOut, hdrPtr, (uint)_hdrSize);
            }

            if (_dataPtrs[idx] == IntPtr.Zero || _dataSizes[idx] < length)
            {
                if (_dataPtrs[idx] != IntPtr.Zero) Marshal.FreeHGlobal(_dataPtrs[idx]);
                _dataPtrs[idx] = Marshal.AllocHGlobal(length);
                _dataSizes[idx] = length;
            }

            Marshal.Copy(data, offset, _dataPtrs[idx], length);

            var hdr = new WinMmAudioOut.WAVEHDR
            {
                lpData = _dataPtrs[idx],
                dwBufferLength = (uint)length,
                dwFlags = 0,
                dwLoops = 0
            };
            Marshal.StructureToPtr(hdr, hdrPtr, false);

            if (WinMmAudioOut.waveOutPrepareHeader(_hWaveOut, hdrPtr, (uint)_hdrSize) == 0)
            {
                WinMmAudioOut.waveOutWrite(_hWaveOut, hdrPtr, (uint)_hdrSize);
            }

            _nextIdx = (idx + 1) % BufferCount;
        }

        public void Dispose()
        {
            if (_hWaveOut != IntPtr.Zero)
            {
                try { WinMmAudioOut.waveOutReset(_hWaveOut); } catch { }
                for (int i = 0; i < BufferCount; i++)
                {
                    if (_hdrPtrs[i] != IntPtr.Zero)
                    {
                        try
                        {
                            uint flags = (uint)Marshal.ReadInt32(_hdrPtrs[i], _flagsOffset);
                            if ((flags & WinMmAudioOut.WHDR_PREPARED) != 0)
                            {
                                WinMmAudioOut.waveOutUnprepareHeader(_hWaveOut, _hdrPtrs[i], (uint)_hdrSize);
                            }
                        }
                        catch { }
                        Marshal.FreeHGlobal(_hdrPtrs[i]);
                        _hdrPtrs[i] = IntPtr.Zero;
                    }
                    if (_dataPtrs[i] != IntPtr.Zero)
                    {
                        Marshal.FreeHGlobal(_dataPtrs[i]);
                        _dataPtrs[i] = IntPtr.Zero;
                    }
                }
                try { WinMmAudioOut.waveOutClose(_hWaveOut); } catch { }
                _hWaveOut = IntPtr.Zero;
            }
        }
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorComObject { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int dwStateMask, out IntPtr ppDevices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppEndpoint);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
    }

    [ComImport, Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioClient
    {
        [PreserveSig] int Initialize(int ShareMode, int StreamFlags, long hnsBufferDuration, long hnsPeriodicity, IntPtr pFormat, IntPtr AudioSessionGuid);
        [PreserveSig] int GetBufferSize(out uint pNumBufferFrames);
        [PreserveSig] int GetStreamLatency(out long phnsLatency);
        [PreserveSig] int GetCurrentPadding(out uint pNumPaddingFrames);
        [PreserveSig] int IsFormatSupported(int ShareMode, IntPtr pFormat, out IntPtr ppClosestMatch);
        [PreserveSig] int GetMixFormat(out IntPtr ppDeviceFormat);
        [PreserveSig] int GetDevicePeriod(out long phnsDefaultDevicePeriod, out long phnsMinimumDevicePeriod);
        [PreserveSig] int Start();
        [PreserveSig] int Stop();
        [PreserveSig] int Reset();
        [PreserveSig] int SetEventHandle(IntPtr eventHandle);
        [PreserveSig] int GetService(ref Guid riid, [MarshalAs(UnmanagedType.IUnknown)] out object ppv);
    }

    [ComImport, Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioCaptureClient
    {
        [PreserveSig] int GetBuffer(out IntPtr ppData, out uint pNumFramesToRead, out int pdwFlags, out ulong pu64DevicePosition, out ulong pu64QPCPosition);
        [PreserveSig] int ReleaseBuffer(uint NumFramesRead);
        [PreserveSig] int GetNextPacketSize(out uint pNumFramesInNextPacket);
    }

    public sealed class ClientManager
    {
        private readonly object _lock = new object();
        private readonly List<Queue<byte[]>> _queues = new List<Queue<byte[]>>();

        public int ClientCount
        {
            get { lock (_lock) { return _queues.Count; } }
        }

        public Queue<byte[]> AddClient()
        {
            var q = new Queue<byte[]>();
            lock (_lock) { _queues.Add(q); }
            return q;
        }

        public void RemoveClient(Queue<byte[]> q)
        {
            lock (_lock) { _queues.Remove(q); }
        }

        public void Broadcast(byte[] data)
        {
            List<Queue<byte[]>> snapshot;
            lock (_lock)
            {
                if (_queues.Count == 0) return;
                snapshot = new List<Queue<byte[]>>(_queues);
            }

            for (int i = 0; i < snapshot.Count; i++)
            {
                Queue<byte[]> q = snapshot[i];
                lock (q)
                {
                    while (q.Count >= 25) q.Dequeue();
                    q.Enqueue(data);
                    Monitor.PulseAll(q);
                }
            }
        }
    }

    public sealed class AudioBridgeEngine
    {
        private const int TargetSampleRate = 44100;
        private const int TargetChannels = 2;
        private const int ChunkBytes = 3528;
        private const int BeaconPort = 5001;

        private const int AUDCLNT_SHAREMODE_SHARED = 0;
        private const int AUDCLNT_STREAMFLAGS_LOOPBACK = 0x00020000;
        private const int AUDCLNT_BUFFERFLAGS_SILENT = 0x00000002;

        private static readonly Guid IID_IAudioClient = new Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2");
        private static readonly Guid IID_IAudioCaptureClient = new Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317");
        private static readonly Guid KSDATAFORMAT_SUBTYPE_IEEE_FLOAT = new Guid("00000003-0000-0010-8000-00aa00389b71");
        private static readonly Guid KSDATAFORMAT_SUBTYPE_PCM = new Guid("00000001-0000-0010-8000-00aa00389b71");

        private readonly object _stateLock = new object();
        private volatile bool _running = false;
        private ClientManager _manager = new ClientManager();
        private ClientManager _videoManager = new ClientManager();
        private ClientManager _pcMicManager = new ClientManager();
        private TcpListener _listener;
        private TcpListener _videoListener;
        private TcpListener _pcMicListener;
        private TcpListener _phoneScreenListener;
        private Process _ffmpegProcess;
        private UdpClient _micUdp;
        private readonly List<Thread> _workerThreads = new List<Thread>();
        private readonly object _videoHeaderLock = new object();
        private byte[] _latestSps;
        private byte[] _latestPps;

        public BridgeMode Mode = BridgeMode.PcToPhones;
        public PcContentMode ContentMode = PcContentMode.AudioOnly;
        public string ConnectTargets = ""; // IPs separados por virgula (Push) ou vazio (Servidor)
        public int Port = 5000;
        public int VideoPort = 5002;
        public int PhoneScreenPort = 5003;
        public int MicPort = 5004;
        public string PcName = Environment.MachineName;
        public string RoomPin = "";
        public string ScriptDirectory = "";
        public int OutputDeviceId = WinMmAudioOut.WAVE_MAPPER;

        public event Action StateChanged;
        public event Action<TcpClient, string> PhoneScreenConnected;

        public bool IsRunning { get { return _running; } }
        public int ConnectedClients { get { return Math.Max(_manager.ClientCount, _videoManager.ClientCount); } }

        public string GetBeaconMediaTag()
        {
            if (ContentMode == PcContentMode.AudioAndVideo) return "AUDIO_VIDEO";
            if (ContentMode == PcContentMode.VideoOnly) return "VIDEO";
            return "AUDIO";
        }

        public string GetContentLabel()
        {
            if (ContentMode == PcContentMode.AudioAndVideo) return "Audio + Video";
            if (ContentMode == PcContentMode.VideoOnly) return "So Video";
            return "So Audio";
        }

        public static List<string> GetLocalIPv4Addresses()
        {
            var ips = new List<string>();
            try
            {
                foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up) continue;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                    IPInterfaceProperties props = ni.GetIPProperties();
                    foreach (UnicastIPAddressInformation ua in props.UnicastAddresses)
                    {
                        if (ua.Address.AddressFamily == AddressFamily.InterNetwork)
                        {
                            string ip = ua.Address.ToString();
                            if (!ip.StartsWith("127.") && !ip.StartsWith("169.254.") && !ips.Contains(ip))
                            {
                                ips.Add(ip);
                            }
                        }
                    }
                }
            }
            catch { }
            if (ips.Count == 0) ips.Add("127.0.0.1");
            return ips;
        }

        private void NotifyState()
        {
            var handler = StateChanged;
            if (handler != null)
            {
                try { handler(); } catch { }
            }
        }

        public void Start()
        {
            lock (_stateLock)
            {
                if (_running) return;
                _running = true;
                _manager = new ClientManager();
                _videoManager = new ClientManager();
                _pcMicManager = new ClientManager();
                lock (_videoHeaderLock)
                {
                    _latestSps = null;
                    _latestPps = null;
                }
                _workerThreads.Clear();

                if (Mode == BridgeMode.PcToPhones)
                {
                    bool wantAudio = (ContentMode == PcContentMode.AudioOnly || ContentMode == PcContentMode.AudioAndVideo);
                    bool wantVideo = (ContentMode == PcContentMode.AudioAndVideo || ContentMode == PcContentMode.VideoOnly);
                    List<string> pushTargets = ParseTargets(ConnectTargets);

                    if (wantAudio)
                    {
                        if (pushTargets.Count > 0)
                        {
                            for (int i = 0; i < pushTargets.Count; i++)
                            {
                                string ip = pushTargets[i];
                                StartWorker(delegate() { RunPushClient(ip, Port, _manager); }, ApartmentState.MTA);
                            }
                        }
                        else
                        {
                            StartWorker(delegate() { RunTcpServer(Port, _manager); }, ApartmentState.MTA);
                        }
                        StartWorker(delegate() { CaptureLoopInternal(_manager); }, ApartmentState.MTA);
                    }

                    if (wantVideo)
                    {
                        StartWorker(delegate() { RunVideoTcpServer(VideoPort, _videoManager); }, ApartmentState.MTA);
                        StartWorker(delegate() { VideoCaptureLoop(_videoManager); }, ApartmentState.MTA);
                    }

                    if (PhoneScreenConnected != null)
                    {
                        StartWorker(delegate() { RunPhoneScreenServer(PhoneScreenPort); }, ApartmentState.MTA);
                    }

                    if (pushTargets.Count == 0)
                    {
                        StartWorker(delegate() { RunPcMicTcpServer(MicPort, _pcMicManager); }, ApartmentState.MTA);
                        string pinFlag = string.IsNullOrWhiteSpace(RoomPin) ? "0" : "1";
                        string beacon = "AUDIOBRIDGE_PC|" + PcName + "|" + Port + "|" + GetBeaconMediaTag() + "|" + VideoPort + "|" + MicPort + "|" + pinFlag + "|" + PhoneScreenPort;
                        StartWorker(delegate() { RunBeaconLoop(beacon); }, ApartmentState.MTA);
                    }
                }
                else if (Mode == BridgeMode.PhoneScreenToPc)
                {
                    StartWorker(delegate() { RunPhoneScreenServer(PhoneScreenPort); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunBeaconLoop("AUDIOBRIDGE_PC_MIC|" + PcName + "|" + Port + "|" + PhoneScreenPort + "|VIDEO"); }, ApartmentState.MTA);
                }
                else if (Mode == BridgeMode.PhoneMicAndScreenToPc)
                {
                    StartWorker(delegate() { RunPhoneMicReceiver(Port, OutputDeviceId); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunPhoneScreenServer(PhoneScreenPort); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunBeaconLoop("AUDIOBRIDGE_PC_MIC|" + PcName + "|" + Port + "|" + PhoneScreenPort + "|AUDIO_VIDEO"); }, ApartmentState.MTA);
                }
                else if (Mode == BridgeMode.ClassroomTv)
                {
                    Console.WriteLine("[OK] Modo TV activo (Ver Sala).");
                }
                else
                {
                    StartWorker(delegate() { RunPhoneMicReceiver(Port, OutputDeviceId); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunPhoneScreenServer(PhoneScreenPort); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunBeaconLoop("AUDIOBRIDGE_PC_MIC|" + PcName + "|" + Port + "|" + PhoneScreenPort + "|AUDIO"); }, ApartmentState.MTA);
                }
            }
            NotifyState();
        }

        public void Stop()
        {
            lock (_stateLock)
            {
                if (!_running) return;
                _running = false;
                if (_listener != null) { try { _listener.Stop(); } catch { } _listener = null; }
                if (_videoListener != null) { try { _videoListener.Stop(); } catch { } _videoListener = null; }
                if (_pcMicListener != null) { try { _pcMicListener.Stop(); } catch { } _pcMicListener = null; }
                if (_phoneScreenListener != null) { try { _phoneScreenListener.Stop(); } catch { } _phoneScreenListener = null; }
                if (_micUdp != null) { try { _micUdp.Close(); } catch { } _micUdp = null; }
                if (_ffmpegProcess != null)
                {
                    try { if (!_ffmpegProcess.HasExited) _ffmpegProcess.Kill(); } catch { }
                    try { _ffmpegProcess.Dispose(); } catch { }
                    _ffmpegProcess = null;
                }
            }
            for (int i = 0; i < _workerThreads.Count; i++)
            {
                try { _workerThreads[i].Join(400); } catch { }
            }
            _workerThreads.Clear();
            NotifyState();
        }

        private void StartWorker(ThreadStart start, ApartmentState apt)
        {
            var t = new Thread(start);
            t.SetApartmentState(apt);
            t.IsBackground = true;
            _workerThreads.Add(t);
            t.Start();
        }

        private static List<string> ParseTargets(string raw)
        {
            var list = new List<string>();
            if (string.IsNullOrWhiteSpace(raw)) return list;
            string[] parts = raw.Split(new char[] { ',', ';', ' ' }, StringSplitOptions.RemoveEmptyEntries);
            for (int i = 0; i < parts.Length; i++)
            {
                IPAddress addr;
                if (IPAddress.TryParse(parts[i].Trim(), out addr))
                {
                    string s = addr.ToString();
                    if (!list.Contains(s)) list.Add(s);
                }
            }
            return list;
        }

        private void RunTcpServer(int port, ClientManager manager)
        {
            try
            {
                _listener = new TcpListener(IPAddress.Any, port);
                _listener.Start();
                while (_running)
                {
                    if (!_listener.Pending())
                    {
                        Thread.Sleep(40);
                        continue;
                    }
                    TcpClient client = _listener.AcceptTcpClient();
                    StartWorker(delegate() { HandleConnectedClient(client, manager); }, ApartmentState.MTA);
                }
            }
            catch (Exception ex)
            {
                if (_running) Console.WriteLine("[!] Erro TCP: " + ex.Message);
            }
        }

        private bool VerifyPinHandshake(NetworkStream stream)
        {
            string pin = (RoomPin ?? "").Trim();
            if (pin.Length == 0) return true;
            try
            {
                stream.ReadTimeout = 900;
                byte[] buf = new byte[64];
                int len = 0;
                while (len < buf.Length)
                {
                    int b = stream.ReadByte();
                    if (b == -1 || b == (int)'\n') break;
                    if (b != (int)'\r') buf[len++] = (byte)b;
                }
                string line = Encoding.UTF8.GetString(buf, 0, len).Trim();
                if (line == ("PIN:" + pin)) return true;
            }
            catch { }
            try
            {
                byte[] err = Encoding.UTF8.GetBytes("ERR:PIN\n");
                stream.Write(err, 0, err.Length);
            }
            catch { }
            return false;
        }

        private void HandleConnectedClient(TcpClient client, ClientManager manager)
        {
            string remote = "Telemovel";
            try { remote = client.Client.RemoteEndPoint.ToString(); } catch { }
            Queue<byte[]> queue = null;
            try
            {
                client.NoDelay = true;
                NetworkStream stream = client.GetStream();
                if (!VerifyPinHandshake(stream))
                {
                    try { client.Close(); } catch { }
                    return;
                }
                Console.WriteLine("[+] Cliente ligado (audio): " + remote);
                queue = manager.AddClient();
                NotifyState();
                stream.WriteTimeout = 3000;
                while (_running && client.Connected)
                {
                    byte[] packet = null;
                    lock (queue)
                    {
                        while (queue.Count == 0 && _running) Monitor.Wait(queue, 200);
                        if (queue.Count > 0) packet = queue.Dequeue();
                    }
                    if (packet != null) stream.Write(packet, 0, packet.Length);
                }
            }
            catch { }
            finally
            {
                if (queue != null) manager.RemoveClient(queue);
                try { client.Close(); } catch { }
                if (queue != null)
                {
                    Console.WriteLine("[-] Cliente desligado (audio): " + remote);
                    NotifyState();
                }
            }
        }

        private void RunPushClient(string targetIp, int port, ClientManager manager)
        {
            while (_running)
            {
                Queue<byte[]> queue = manager.AddClient();
                TcpClient client = null;
                try
                {
                    Console.WriteLine("[i] A ligar a " + targetIp + ":" + port + "...");
                    client = new TcpClient();
                    IAsyncResult ar = client.BeginConnect(targetIp, port, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(TimeSpan.FromSeconds(4))) throw new TimeoutException("Timeout");
                    client.EndConnect(ar);
                    client.NoDelay = true;
                    NetworkStream stream = client.GetStream();
                    stream.WriteTimeout = 3000;
                    Console.WriteLine("[OK] Ligado a " + targetIp + ":" + port);
                    NotifyState();

                    while (_running && client.Connected)
                    {
                        byte[] packet = null;
                        lock (queue)
                        {
                            while (queue.Count == 0 && _running) Monitor.Wait(queue, 200);
                            if (queue.Count > 0) packet = queue.Dequeue();
                        }
                        if (packet != null) stream.Write(packet, 0, packet.Length);
                    }
                }
                catch { }
                finally
                {
                    manager.RemoveClient(queue);
                    if (client != null) { try { client.Close(); } catch { } }
                    NotifyState();
                }

                for (int i = 0; i < 20 && _running; i++) Thread.Sleep(100);
            }
        }

        private void RunVideoTcpServer(int videoPort, ClientManager videoManager)
        {
            try
            {
                _videoListener = new TcpListener(IPAddress.Any, videoPort);
                _videoListener.Start();
                Console.WriteLine("[OK] Servidor de video TCP activo na porta " + videoPort);
                while (_running)
                {
                    if (!_videoListener.Pending())
                    {
                        Thread.Sleep(30);
                        continue;
                    }
                    TcpClient client = _videoListener.AcceptTcpClient();
                    StartWorker(delegate() { HandleConnectedVideoClient(client, videoManager); }, ApartmentState.MTA);
                }
            }
            catch (Exception ex)
            {
                if (_running) Console.WriteLine("[!] Erro TCP video: " + ex.Message);
            }
        }

        private void HandleConnectedVideoClient(TcpClient client, ClientManager videoManager)
        {
            string remote = "Telemovel";
            try { remote = client.Client.RemoteEndPoint.ToString(); } catch { }
            Queue<byte[]> queue = null;
            try
            {
                client.NoDelay = true;
                client.SendBufferSize = 262144;
                NetworkStream stream = client.GetStream();
                if (!VerifyPinHandshake(stream))
                {
                    try { client.Close(); } catch { }
                    return;
                }

                Console.WriteLine("[+] Cliente ligado (video): " + remote);
                queue = videoManager.AddClient();

                byte[] spsCopy = null;
                byte[] ppsCopy = null;
                lock (_videoHeaderLock)
                {
                    spsCopy = _latestSps;
                    ppsCopy = _latestPps;
                }
                lock (queue)
                {
                    if (spsCopy != null) queue.Enqueue(BuildVideoFramePacket("ABH4", spsCopy));
                    if (ppsCopy != null) queue.Enqueue(BuildVideoFramePacket("ABH4", ppsCopy));
                }
                NotifyState();

                stream.WriteTimeout = 3000;
                while (_running && client.Connected)
                {
                    byte[] packet = null;
                    lock (queue)
                    {
                        while (queue.Count == 0 && _running) Monitor.Wait(queue, 200);
                        if (queue.Count > 0) packet = queue.Dequeue();
                    }
                    if (packet != null) stream.Write(packet, 0, packet.Length);
                }
            }
            catch { }
            finally
            {
                if (queue != null) videoManager.RemoveClient(queue);
                try { client.Close(); } catch { }
                if (queue != null)
                {
                    Console.WriteLine("[-] Cliente desligado (video): " + remote);
                    NotifyState();
                }
            }
        }

        private static byte[] BuildVideoFramePacket(string magic, byte[] payload)
        {
            byte[] packet = new byte[8 + payload.Length];
            packet[0] = (byte)magic[0];
            packet[1] = (byte)magic[1];
            packet[2] = (byte)magic[2];
            packet[3] = (byte)magic[3];
            int len = payload.Length;
            packet[4] = (byte)((len >> 24) & 0xFF);
            packet[5] = (byte)((len >> 16) & 0xFF);
            packet[6] = (byte)((len >> 8) & 0xFF);
            packet[7] = (byte)(len & 0xFF);
            Buffer.BlockCopy(payload, 0, packet, 8, payload.Length);
            return packet;
        }

        private string FindFfmpegExecutable()
        {
            try
            {
                if (!string.IsNullOrEmpty(ScriptDirectory))
                {
                    string local = Path.Combine(ScriptDirectory, "ffmpeg.exe");
                    if (File.Exists(local)) return local;
                }
                string cwdLocal = Path.Combine(Directory.GetCurrentDirectory(), "ffmpeg.exe");
                if (File.Exists(cwdLocal)) return cwdLocal;

                string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
                string[] dirs = pathEnv.Split(';');
                for (int i = 0; i < dirs.Length; i++)
                {
                    string d = dirs[i].Trim();
                    if (d.Length == 0) continue;
                    string candidate = Path.Combine(d, "ffmpeg.exe");
                    if (File.Exists(candidate)) return candidate;
                }
            }
            catch { }
            return null;
        }

        private void VideoCaptureLoop(ClientManager videoManager)
        {
            string ffmpegPath = FindFfmpegExecutable();
            if (ffmpegPath != null)
            {
                try
                {
                    RunFfmpegScreenCapture(ffmpegPath, videoManager);
                    return;
                }
                catch (Exception ex)
                {
                    if (_running) Console.WriteLine("[!] ffmpeg falhou (" + ex.Message + "), a usar modo GDI+ nativo.");
                }
            }
            RunGdiScreenCapture(videoManager);
        }

        private static int FindStartCode(byte[] buf, int length, int offset, out int prefixLen)
        {
            prefixLen = 0;
            for (int i = offset; i <= length - 3; i++)
            {
                if (buf[i] == 0 && buf[i + 1] == 0 && buf[i + 2] == 1)
                {
                    if (i > offset && buf[i - 1] == 0)
                    {
                        prefixLen = 4;
                        return i - 1;
                    }
                    prefixLen = 3;
                    return i;
                }
            }
            return -1;
        }

        private void RunFfmpegScreenCapture(string ffmpegPath, ClientManager videoManager)
        {
            var psi = new ProcessStartInfo
            {
                FileName = ffmpegPath,
                Arguments = "-nostdin -loglevel error -f gdigrab -framerate 24 -i desktop -an -vf \"scale='min(1280,iw)':-2\" -c:v libx264 -preset ultrafast -tune zerolatency -profile:v baseline -pix_fmt yuv420p -g 24 -keyint_min 24 -sc_threshold 0 -b:v 2200k -maxrate 2600k -bufsize 1100k -x264-params repeat-headers=1 -f h264 pipe:1",
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true
            };
            Process proc = Process.Start(psi);
            _ffmpegProcess = proc;
            Console.WriteLine("[OK] Captura de ecra H.264 activa (ffmpeg gdigrab)");

            Stream stdout = proc.StandardOutput.BaseStream;
            byte[] readBuf = new byte[65536];
            byte[] acc = new byte[512 * 1024];
            int accLen = 0;

            try
            {
                while (_running && !proc.HasExited)
                {
                    int n = stdout.Read(readBuf, 0, readBuf.Length);
                    if (n <= 0) break;

                    if (accLen + n > acc.Length)
                    {
                        byte[] bigger = new byte[Math.Max(acc.Length * 2, accLen + n)];
                        Buffer.BlockCopy(acc, 0, bigger, 0, accLen);
                        acc = bigger;
                    }
                    Buffer.BlockCopy(readBuf, 0, acc, accLen, n);
                    accLen += n;

                    int firstPrefix;
                    int firstPos = FindStartCode(acc, accLen, 0, out firstPrefix);
                    if (firstPos < 0)
                    {
                        if (accLen > 4)
                        {
                            Buffer.BlockCopy(acc, accLen - 4, acc, 0, 4);
                            accLen = 4;
                        }
                        continue;
                    }
                    if (firstPos > 0)
                    {
                        Buffer.BlockCopy(acc, firstPos, acc, 0, accLen - firstPos);
                        accLen -= firstPos;
                    }

                    while (accLen >= 4)
                    {
                        int curPrefix = (acc[0] == 0 && acc[1] == 0 && acc[2] == 0 && acc[3] == 1) ? 4 : 3;
                        int nextPrefix;
                        int nextPos = FindStartCode(acc, accLen, curPrefix, out nextPrefix);
                        if (nextPos < 0) break;

                        int nalBodyLen = nextPos - curPrefix;
                        if (nalBodyLen > 0)
                        {
                            byte[] nalPacket = new byte[4 + nalBodyLen];
                            nalPacket[0] = 0;
                            nalPacket[1] = 0;
                            nalPacket[2] = 0;
                            nalPacket[3] = 1;
                            Buffer.BlockCopy(acc, curPrefix, nalPacket, 4, nalBodyLen);

                            int nalType = acc[curPrefix] & 0x1F;
                            if (nalType == 7) { lock (_videoHeaderLock) { _latestSps = nalPacket; } }
                            else if (nalType == 8) { lock (_videoHeaderLock) { _latestPps = nalPacket; } }

                            videoManager.Broadcast(BuildVideoFramePacket("ABH4", nalPacket));
                        }

                        Buffer.BlockCopy(acc, nextPos, acc, 0, accLen - nextPos);
                        accLen -= nextPos;
                    }
                }
            }
            finally
            {
                try { if (!proc.HasExited) proc.Kill(); } catch { }
                try { proc.Dispose(); } catch { }
                if (_ffmpegProcess == proc) _ffmpegProcess = null;
            }
        }

        private static ImageCodecInfo GetJpegEncoder()
        {
            ImageCodecInfo[] codecs = ImageCodecInfo.GetImageEncoders();
            for (int i = 0; i < codecs.Length; i++)
            {
                if (codecs[i].MimeType == "image/jpeg") return codecs[i];
            }
            return null;
        }

        private void RunGdiScreenCapture(ClientManager videoManager)
        {
            ImageCodecInfo jpegCodec = GetJpegEncoder();
            if (jpegCodec == null) return;

            EncoderParameters encParams = new EncoderParameters(1);
            long adaptiveQuality = 62L;
            int targetIntervalMs = 45;
            encParams.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, adaptiveQuality);

            Console.WriteLine("[OK] Captura de ecra nativa GDI+ activa (JPEG adaptativo)");
            Stopwatch sw = new Stopwatch();
            MemoryStream ms = new MemoryStream(131072);

            try
            {
                while (_running)
                {
                    sw.Restart();
                    if (videoManager.ClientCount > 0)
                    {
                        Rectangle bounds = Screen.PrimaryScreen.Bounds;
                        int srcW = Math.Max(1, bounds.Width);
                        int srcH = Math.Max(1, bounds.Height);
                        int dstW = Math.Min(960, srcW);
                        int dstH = Math.Max(1, (int)Math.Round((double)srcH * dstW / srcW));

                        using (var screenBmp = new Bitmap(srcW, srcH, PixelFormat.Format24bppRgb))
                        using (var gScreen = Graphics.FromImage(screenBmp))
                        {
                            gScreen.CopyFromScreen(bounds.X, bounds.Y, 0, 0, new Size(srcW, srcH), CopyPixelOperation.SourceCopy);

                            ms.SetLength(0);
                            if (dstW == srcW && dstH == srcH)
                            {
                                screenBmp.Save(ms, jpegCodec, encParams);
                            }
                            else
                            {
                                using (var scaledBmp = new Bitmap(dstW, dstH, PixelFormat.Format24bppRgb))
                                using (var gScaled = Graphics.FromImage(scaledBmp))
                                {
                                    gScaled.InterpolationMode = InterpolationMode.Bilinear;
                                    gScaled.DrawImage(screenBmp, 0, 0, dstW, dstH);
                                    scaledBmp.Save(ms, jpegCodec, encParams);
                                }
                            }
                            videoManager.Broadcast(BuildVideoFramePacket("ABJP", ms.ToArray()));
                        }
                    }

                    long elapsedMs = sw.ElapsedMilliseconds;
                    if (elapsedMs > 58 && adaptiveQuality > 42L)
                    {
                        adaptiveQuality = 42L;
                        targetIntervalMs = 75;
                        encParams.Param[0].Dispose();
                        encParams.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, adaptiveQuality);
                    }
                    else if (elapsedMs < 24 && adaptiveQuality < 64L)
                    {
                        adaptiveQuality = 64L;
                        targetIntervalMs = 45;
                        encParams.Param[0].Dispose();
                        encParams.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, adaptiveQuality);
                    }

                    int sleepMs = targetIntervalMs - (int)elapsedMs;
                    if (sleepMs > 0) Thread.Sleep(sleepMs);
                }
            }
            catch (Exception ex)
            {
                if (_running) Console.WriteLine("[!] Erro na captura GDI+ de ecra: " + ex.Message);
            }
            finally
            {
                ms.Dispose();
                encParams.Dispose();
            }
        }

        private void RunBeaconLoop(string message)
        {
            byte[] payload = Encoding.UTF8.GetBytes(message);
            while (_running)
            {
                List<string> ips = GetLocalIPv4Addresses();
                for (int i = 0; i < ips.Count; i++)
                {
                    UdpClient udp = null;
                    try
                    {
                        IPAddress localIp = IPAddress.Parse(ips[i]);
                        udp = new UdpClient(new IPEndPoint(localIp, 0));
                        udp.EnableBroadcast = true;
                        udp.Send(payload, payload.Length, new IPEndPoint(IPAddress.Broadcast, BeaconPort));
                        byte[] b = localIp.GetAddressBytes();
                        b[3] = 255;
                        udp.Send(payload, payload.Length, new IPEndPoint(new IPAddress(b), BeaconPort));
                    }
                    catch { }
                    finally { if (udp != null) try { udp.Close(); } catch { } }
                }
                for (int i = 0; i < 20 && _running; i++) Thread.Sleep(100);
            }
        }

        private void RunPhoneMicReceiver(int port, int outputDeviceId)
        {
            WaveOutPlayer player = null;
            try
            {
                player = new WaveOutPlayer(outputDeviceId);
                _micUdp = new UdpClient(port);
                _micUdp.Client.ReceiveTimeout = 250;
                _micUdp.Client.ReceiveBufferSize = 16384;
                Console.WriteLine("[OK] Microfone/Audio do telemovel a escutar UDP na porta " + port);

                IPEndPoint remote = new IPEndPoint(IPAddress.Any, 0);
                var batch = new List<byte[]>(16);
                while (_running)
                {
                    try
                    {
                        byte[] first = _micUdp.Receive(ref remote);
                        batch.Clear();
                        if (first != null && first.Length > 8) batch.Add(first);
                        while (_micUdp.Available > 0 && batch.Count < 32)
                        {
                            byte[] extra = _micUdp.Receive(ref remote);
                            if (extra != null && extra.Length > 8) batch.Add(extra);
                        }
                        // Descarta backlog acumulado para manter latencia baixa (<= 40ms)
                        int startIdx = (batch.Count > 2) ? (batch.Count - 2) : 0;
                        for (int i = startIdx; i < batch.Count; i++)
                        {
                            byte[] packet = batch[i];
                            int pcmLen = packet.Length - 8;
                            int alignedLen = pcmLen - (pcmLen % 4);
                            if (alignedLen > 0)
                            {
                                player.WritePcm(packet, 8, alignedLen);
                            }
                        }
                    }
                    catch (SocketException)
                    {
                        // Timeout periodico para verificar _running
                    }
                }
            }
            catch (Exception ex)
            {
                if (_running) Console.WriteLine("[!] Erro ao receber microfone do telemovel: " + ex.Message);
            }
            finally
            {
                if (_micUdp != null) { try { _micUdp.Close(); } catch { } _micUdp = null; }
                if (player != null) { try { player.Dispose(); } catch { } }
            }
        }

        private void RunPhoneScreenServer(int phoneScreenPort)
        {
            try
            {
                _phoneScreenListener = new TcpListener(IPAddress.Any, phoneScreenPort);
                _phoneScreenListener.Start();
                Console.WriteLine("[OK] Pronto para receber o ecra do telemovel");
                while (_running)
                {
                    if (!_phoneScreenListener.Pending())
                    {
                        Thread.Sleep(40);
                        continue;
                    }
                    TcpClient client = _phoneScreenListener.AcceptTcpClient();
                    string remote = "Telemovel";
                    try { remote = ((IPEndPoint)client.Client.RemoteEndPoint).Address.ToString(); } catch { }
                    var handler = PhoneScreenConnected;
                    if (handler != null)
                    {
                        handler(client, remote);
                    }
                    else
                    {
                        try { client.Close(); } catch { }
                    }
                }
            }
            catch
            {
                if (_running) Console.WriteLine("[!] Nao foi possivel receber o ecra do telemovel.");
            }
        }

        private void RunPcMicTcpServer(int micPort, ClientManager micManager)
        {
            Thread capThread = null;
            object capLock = new object();
            bool capActive = false;

            Action ensureMicCapture = delegate()
            {
                lock (capLock)
                {
                    if (capActive) return;
                    capActive = true;
                    capThread = new Thread(delegate()
                    {
                        RunWinMmMicCapture(micManager, delegate() { return _running && micManager.ClientCount > 0; });
                        lock (capLock) { capActive = false; }
                    });
                    capThread.IsBackground = true;
                    capThread.Start();
                }
            };

            try
            {
                _pcMicListener = new TcpListener(IPAddress.Any, micPort);
                _pcMicListener.Start();
                while (_running)
                {
                    if (!_pcMicListener.Pending())
                    {
                        Thread.Sleep(50);
                        continue;
                    }
                    TcpClient client = _pcMicListener.AcceptTcpClient();
                    StartWorker(delegate()
                    {
                        Queue<byte[]> q = null;
                        try
                        {
                            client.NoDelay = true;
                            NetworkStream stream = client.GetStream();
                            if (!VerifyPinHandshake(stream))
                            {
                                try { client.Close(); } catch { }
                                return;
                            }
                            q = micManager.AddClient();
                            ensureMicCapture();
                            stream.WriteTimeout = 3000;
                            while (_running && client.Connected)
                            {
                                byte[] pkt = null;
                                lock (q)
                                {
                                    while (q.Count == 0 && _running) Monitor.Wait(q, 200);
                                    if (q.Count > 0) pkt = q.Dequeue();
                                }
                                if (pkt != null) stream.Write(pkt, 0, pkt.Length);
                            }
                        }
                        catch { }
                        finally
                        {
                            if (q != null) micManager.RemoveClient(q);
                            try { client.Close(); } catch { }
                        }
                    }, ApartmentState.MTA);
                }
            }
            catch { }
        }

        private static void RunWinMmMicCapture(ClientManager manager, Func<bool> shouldKeepRunning)
        {
            if (WinMmAudioIn.waveInGetNumDevs() == 0) return;
            IntPtr hWaveIn = IntPtr.Zero;
            const int BufCount = 6;
            const int BufBytes = 3528;
            IntPtr[] hdrs = new IntPtr[BufCount];
            IntPtr[] bufs = new IntPtr[BufCount];
            int hdrSize = Marshal.SizeOf(typeof(WinMmAudioOut.WAVEHDR));
            int flagsOff = Marshal.OffsetOf(typeof(WinMmAudioOut.WAVEHDR), "dwFlags").ToInt32();
            int recOff = Marshal.OffsetOf(typeof(WinMmAudioOut.WAVEHDR), "dwBytesRecorded").ToInt32();
            AutoResetEvent evt = new AutoResetEvent(false);

            try
            {
                var fmt = new WinMmAudioOut.WAVEFORMATEX
                {
                    wFormatTag = 1,
                    nChannels = 2,
                    nSamplesPerSec = 44100,
                    nBlockAlign = 4,
                    nAvgBytesPerSec = 44100 * 4,
                    wBitsPerSample = 16,
                    cbSize = 0
                };
                uint res = WinMmAudioIn.waveInOpen(out hWaveIn, WinMmAudioIn.WAVE_MAPPER, ref fmt, evt.SafeWaitHandle.DangerousGetHandle(), IntPtr.Zero, WinMmAudioIn.CALLBACK_EVENT);
                if (res != 0 || hWaveIn == IntPtr.Zero) return;

                for (int i = 0; i < BufCount; i++)
                {
                    hdrs[i] = Marshal.AllocHGlobal(hdrSize);
                    bufs[i] = Marshal.AllocHGlobal(BufBytes);
                    var hdr = new WinMmAudioOut.WAVEHDR { lpData = bufs[i], dwBufferLength = BufBytes, dwFlags = 0, dwLoops = 0 };
                    Marshal.StructureToPtr(hdr, hdrs[i], false);
                    WinMmAudioIn.waveInPrepareHeader(hWaveIn, hdrs[i], (uint)hdrSize);
                    WinMmAudioIn.waveInAddBuffer(hWaveIn, hdrs[i], (uint)hdrSize);
                }

                WinMmAudioIn.waveInStart(hWaveIn);
                int idx = 0;
                while (shouldKeepRunning())
                {
                    evt.WaitOne(100);
                    for (int n = 0; n < BufCount; n++)
                    {
                        int cur = (idx + n) % BufCount;
                        uint flags = (uint)Marshal.ReadInt32(hdrs[cur], flagsOff);
                        if ((flags & WinMmAudioIn.WHDR_DONE) != 0)
                        {
                            int recorded = Marshal.ReadInt32(hdrs[cur], recOff);
                            if (recorded > 0)
                            {
                                byte[] pcm = new byte[recorded];
                                Marshal.Copy(bufs[cur], pcm, 0, recorded);
                                manager.Broadcast(pcm);
                            }
                            WinMmAudioIn.waveInUnprepareHeader(hWaveIn, hdrs[cur], (uint)hdrSize);
                            var hdr = new WinMmAudioOut.WAVEHDR { lpData = bufs[cur], dwBufferLength = BufBytes, dwFlags = 0, dwLoops = 0 };
                            Marshal.StructureToPtr(hdr, hdrs[cur], false);
                            WinMmAudioIn.waveInPrepareHeader(hWaveIn, hdrs[cur], (uint)hdrSize);
                            WinMmAudioIn.waveInAddBuffer(hWaveIn, hdrs[cur], (uint)hdrSize);
                            idx = (cur + 1) % BufCount;
                        }
                    }
                }
            }
            catch { }
            finally
            {
                if (hWaveIn != IntPtr.Zero)
                {
                    try { WinMmAudioIn.waveInStop(hWaveIn); } catch { }
                    try { WinMmAudioIn.waveInReset(hWaveIn); } catch { }
                    for (int i = 0; i < BufCount; i++)
                    {
                        if (hdrs[i] != IntPtr.Zero)
                        {
                            try { WinMmAudioIn.waveInUnprepareHeader(hWaveIn, hdrs[i], (uint)hdrSize); } catch { }
                            Marshal.FreeHGlobal(hdrs[i]);
                        }
                        if (bufs[i] != IntPtr.Zero) Marshal.FreeHGlobal(bufs[i]);
                    }
                    try { WinMmAudioIn.waveInClose(hWaveIn); } catch { }
                }
                evt.Dispose();
            }
        }

        private void CaptureLoopInternal(ClientManager manager)
        {
            IntPtr pMixFormat = IntPtr.Zero;
            IAudioClient audioClient = null;
            IAudioCaptureClient captureClient = null;

            try
            {
                var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
                IMMDevice device;
                int hr = enumerator.GetDefaultAudioEndpoint(0, 1, out device);
                if (hr != 0 || device == null) hr = enumerator.GetDefaultAudioEndpoint(0, 0, out device);
                if (hr != 0 || device == null) return;

                Guid iidClient = IID_IAudioClient;
                object clientObj;
                hr = device.Activate(ref iidClient, 23, IntPtr.Zero, out clientObj);
                if (hr != 0 || clientObj == null) return;
                audioClient = (IAudioClient)clientObj;

                hr = audioClient.GetMixFormat(out pMixFormat);
                if (hr != 0 || pMixFormat == IntPtr.Zero) return;

                ushort formatTag = (ushort)Marshal.ReadInt16(pMixFormat, 0);
                ushort srcChannels = (ushort)Marshal.ReadInt16(pMixFormat, 2);
                int srcRate = Marshal.ReadInt32(pMixFormat, 4);
                ushort blockAlign = (ushort)Marshal.ReadInt16(pMixFormat, 12);
                ushort bitsPerSample = (ushort)Marshal.ReadInt16(pMixFormat, 14);

                bool isFloat = (formatTag == 3);
                if (formatTag == 0xFFFE)
                {
                    byte[] guidBytes = new byte[16];
                    Marshal.Copy(new IntPtr(pMixFormat.ToInt64() + 24), guidBytes, 0, 16);
                    var subFormat = new Guid(guidBytes);
                    isFloat = (subFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
                    if (!isFloat && subFormat != KSDATAFORMAT_SUBTYPE_PCM) return;
                }

                hr = audioClient.Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK, 1000000L, 0L, pMixFormat, IntPtr.Zero);
                if (hr != 0) return;

                Guid iidCapture = IID_IAudioCaptureClient;
                object captureObj;
                hr = audioClient.GetService(ref iidCapture, out captureObj);
                if (hr != 0 || captureObj == null) return;
                captureClient = (IAudioCaptureClient)captureObj;

                hr = audioClient.Start();
                if (hr != 0) return;

                Console.WriteLine("[OK] Captura WASAPI Loopback activa (" + srcRate + " Hz)");

                byte[] outChunk = new byte[ChunkBytes];
                int outOffset = 0;
                double srcPos = 0.0;
                double step = (double)srcRate / (double)TargetSampleRate;
                float prevL = 0f, prevR = 0f;
                bool hasPrev = false;

                byte[] silenceChunk = new byte[ChunkBytes];
                Stopwatch idleWatch = Stopwatch.StartNew();

                while (_running)
                {
                    uint nextPacketFrames = 0;
                    captureClient.GetNextPacketSize(out nextPacketFrames);

                    if (nextPacketFrames == 0)
                    {
                        if (idleWatch.ElapsedMilliseconds >= 20)
                        {
                            manager.Broadcast(silenceChunk);
                            idleWatch.Restart();
                        }
                        Thread.Sleep(5);
                        continue;
                    }

                    while (nextPacketFrames > 0 && _running)
                    {
                        IntPtr pData;
                        uint numFrames;
                        int flags;
                        ulong devPos, qpcPos;

                        hr = captureClient.GetBuffer(out pData, out numFrames, out flags, out devPos, out qpcPos);
                        if (hr != 0) break;

                        if (numFrames > 0)
                        {
                            idleWatch.Restart();
                            bool isSilentBuffer = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || pData == IntPtr.Zero;
                            float[] leftBuf = new float[numFrames];
                            float[] rightBuf = new float[numFrames];

                            if (!isSilentBuffer)
                            {
                                int rawBytes = (int)numFrames * blockAlign;
                                byte[] raw = new byte[rawBytes];
                                Marshal.Copy(pData, raw, 0, rawBytes);
                                DecodeFrames(raw, (int)numFrames, srcChannels, bitsPerSample, isFloat, leftBuf, rightBuf);
                            }

                            ResampleAndSend(
                                leftBuf, rightBuf, (int)numFrames, srcRate,
                                step, ref srcPos, ref prevL, ref prevR, ref hasPrev,
                                outChunk, ref outOffset, manager
                            );
                        }

                        captureClient.ReleaseBuffer(numFrames);
                        captureClient.GetNextPacketSize(out nextPacketFrames);
                    }
                }
            }
            catch (Exception ex)
            {
                if (_running) Console.WriteLine("[!] Erro na captura WASAPI: " + ex.Message);
            }
            finally
            {
                if (audioClient != null) { try { audioClient.Stop(); } catch { } }
                if (pMixFormat != IntPtr.Zero) Marshal.FreeCoTaskMem(pMixFormat);
            }
        }

        private static void DecodeFrames(
            byte[] raw, int frameCount, int srcChannels, int bitsPerSample, bool isFloat,
            float[] leftOut, float[] rightOut)
        {
            if (isFloat && bitsPerSample == 32)
            {
                float[] samples = new float[frameCount * srcChannels];
                Buffer.BlockCopy(raw, 0, samples, 0, raw.Length);
                for (int i = 0; i < frameCount; i++)
                {
                    int idx = i * srcChannels;
                    float l = samples[idx];
                    leftOut[i] = l;
                    rightOut[i] = (srcChannels >= 2) ? samples[idx + 1] : l;
                }
            }
            else if (!isFloat && bitsPerSample == 16)
            {
                short[] samples = new short[frameCount * srcChannels];
                Buffer.BlockCopy(raw, 0, samples, 0, raw.Length);
                for (int i = 0; i < frameCount; i++)
                {
                    int idx = i * srcChannels;
                    float l = samples[idx] / 32768.0f;
                    leftOut[i] = l;
                    rightOut[i] = (srcChannels >= 2) ? (samples[idx + 1] / 32768.0f) : l;
                }
            }
            else if (!isFloat && bitsPerSample == 24)
            {
                for (int i = 0; i < frameCount; i++)
                {
                    int b = i * srcChannels * 3;
                    int sL = (sbyte)raw[b + 2] << 16 | (raw[b + 1] << 8) | raw[b];
                    float l = sL / 8388608.0f;
                    float r = l;
                    if (srcChannels >= 2)
                    {
                        int br = b + 3;
                        int sR = (sbyte)raw[br + 2] << 16 | (raw[br + 1] << 8) | raw[br];
                        r = sR / 8388608.0f;
                    }
                    leftOut[i] = l;
                    rightOut[i] = r;
                }
            }
            else if (!isFloat && bitsPerSample == 32)
            {
                int[] samples = new int[frameCount * srcChannels];
                Buffer.BlockCopy(raw, 0, samples, 0, raw.Length);
                for (int i = 0; i < frameCount; i++)
                {
                    int idx = i * srcChannels;
                    float l = samples[idx] / 2147483648.0f;
                    leftOut[i] = l;
                    rightOut[i] = (srcChannels >= 2) ? (samples[idx + 1] / 2147483648.0f) : l;
                }
            }
        }

        private static void ResampleAndSend(
            float[] leftBuf, float[] rightBuf, int frameCount, int srcRate,
            double step, ref double srcPos, ref float prevL, ref float prevR, ref bool hasPrev,
            byte[] outChunk, ref int outOffset, ClientManager manager)
        {
            if (srcRate == TargetSampleRate)
            {
                for (int i = 0; i < frameCount; i++)
                {
                    WriteStereoSample(leftBuf[i], rightBuf[i], outChunk, ref outOffset, manager);
                }
                return;
            }

            while (srcPos < frameCount)
            {
                int idx0 = (int)Math.Floor(srcPos);
                double frac = srcPos - idx0;
                float l0, r0, l1, r1;
                if (idx0 < 0)
                {
                    l0 = hasPrev ? prevL : leftBuf[0];
                    r0 = hasPrev ? prevR : rightBuf[0];
                    l1 = leftBuf[0];
                    r1 = rightBuf[0];
                }
                else
                {
                    l0 = leftBuf[idx0];
                    r0 = rightBuf[idx0];
                    int idx1 = idx0 + 1;
                    l1 = (idx1 < frameCount) ? leftBuf[idx1] : l0;
                    r1 = (idx1 < frameCount) ? rightBuf[idx1] : r0;
                }
                WriteStereoSample(
                    (float)(l0 + (l1 - l0) * frac),
                    (float)(r0 + (r1 - r0) * frac),
                    outChunk, ref outOffset, manager
                );
                srcPos += step;
            }
            srcPos -= frameCount;
            prevL = leftBuf[frameCount - 1];
            prevR = rightBuf[frameCount - 1];
            hasPrev = true;
        }

        private static void WriteStereoSample(float l, float r, byte[] outChunk, ref int outOffset, ClientManager manager)
        {
            if (l > 1.0f) l = 1.0f; else if (l < -1.0f) l = -1.0f;
            if (r > 1.0f) r = 1.0f; else if (r < -1.0f) r = -1.0f;
            short sl = (short)(l * 32767.0f);
            short sr = (short)(r * 32767.0f);
            outChunk[outOffset++] = (byte)(sl & 0xFF);
            outChunk[outOffset++] = (byte)((sl >> 8) & 0xFF);
            outChunk[outOffset++] = (byte)(sr & 0xFF);
            outChunk[outOffset++] = (byte)((sr >> 8) & 0xFF);
            if (outOffset >= ChunkBytes)
            {
                byte[] copy = new byte[ChunkBytes];
                Buffer.BlockCopy(outChunk, 0, copy, 0, ChunkBytes);
                manager.Broadcast(copy);
                outOffset = 0;
            }
        }
    }

    internal static class VideoStreamDecoder
    {
        public static string FindFfmpeg(string scriptDir)
        {
            try
            {
                if (!string.IsNullOrEmpty(scriptDir))
                {
                    string local = Path.Combine(scriptDir, "ffmpeg.exe");
                    if (File.Exists(local)) return local;
                }
                string cwd = Path.Combine(Directory.GetCurrentDirectory(), "ffmpeg.exe");
                if (File.Exists(cwd)) return cwd;
                string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
                string[] dirs = pathEnv.Split(';');
                for (int i = 0; i < dirs.Length; i++)
                {
                    string d = dirs[i].Trim();
                    if (d.Length == 0) continue;
                    string cand = Path.Combine(d, "ffmpeg.exe");
                    if (File.Exists(cand)) return cand;
                }
            }
            catch { }
            return null;
        }

        private static byte[] ReadExact(NetworkStream stream, int count, Func<bool> isActive)
        {
            byte[] buf = new byte[count];
            int off = 0;
            while (off < count)
            {
                if (!isActive()) return null;
                try
                {
                    int r = stream.Read(buf, off, count - off);
                    if (r <= 0) return null;
                    off += r;
                }
                catch (IOException ioEx)
                {
                    var sockEx = ioEx.InnerException as SocketException;
                    if (sockEx != null && (sockEx.SocketErrorCode == SocketError.TimedOut || sockEx.SocketErrorCode == SocketError.WouldBlock))
                    {
                        continue;
                    }
                    throw;
                }
                catch (SocketException sockEx)
                {
                    if (sockEx.SocketErrorCode == SocketError.TimedOut || sockEx.SocketErrorCode == SocketError.WouldBlock)
                    {
                        continue;
                    }
                    throw;
                }
            }
            return buf;
        }

        public static void DecodeStream(
            TcpClient client,
            Func<bool> isActive,
            string scriptDir,
            string pin,
            Action<byte[]> onJpeg,
            Action<string> onStatus)
        {
            Process ffProc = null;
            Thread ffThread = null;
            string ffCodec = null;

            Action closeFfmpeg = delegate()
            {
                Process proc = ffProc;
                Thread th = ffThread;
                ffProc = null;
                ffThread = null;
                ffCodec = null;
                if (proc != null)
                {
                    try { proc.StandardInput.Close(); } catch { }
                    try { if (!proc.HasExited) proc.Kill(); } catch { }
                    try { proc.Dispose(); } catch { }
                }
                if (th != null && th != Thread.CurrentThread)
                {
                    try { th.Join(300); } catch { }
                }
            };

            Func<string, bool> ensureFfmpeg = delegate(string codecFmt)
            {
                if (ffProc != null && !ffProc.HasExited && ffCodec == codecFmt) return true;
                if (ffProc != null) closeFfmpeg();
                string ffPath = FindFfmpeg(scriptDir);
                if (ffPath == null) return false;
                ffCodec = codecFmt;
                var psi = new ProcessStartInfo
                {
                    FileName = ffPath,
                    Arguments = "-hide_banner -loglevel error -fflags nobuffer+flush_packets -flags low_delay -probesize 32 -analyzeduration 0 -f " + codecFmt + " -i pipe:0 -f image2pipe -vcodec mjpeg -q:v 5 pipe:1",
                    UseShellExecute = false,
                    RedirectStandardInput = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true
                };
                Process localProc = Process.Start(psi);
                ffProc = localProc;
                Stream stdout = localProc.StandardOutput.BaseStream;
                ffThread = new Thread(delegate()
                {
                    byte[] rbuf = new byte[65536];
                    byte[] acc = new byte[512 * 1024];
                    int accLen = 0;
                    try
                    {
                        while (isActive() && ffProc == localProc && !localProc.HasExited)
                        {
                            int n = stdout.Read(rbuf, 0, rbuf.Length);
                            if (n <= 0) break;
                            if (accLen + n > acc.Length)
                            {
                                byte[] big = new byte[Math.Max(acc.Length * 2, accLen + n)];
                                Buffer.BlockCopy(acc, 0, big, 0, accLen);
                                acc = big;
                            }
                            Buffer.BlockCopy(rbuf, 0, acc, accLen, n);
                            accLen += n;

                            while (true)
                            {
                                int soi = -1;
                                for (int i = 0; i < accLen - 1; i++)
                                {
                                    if (acc[i] == 0xFF && acc[i + 1] == 0xD8) { soi = i; break; }
                                }
                                if (soi < 0)
                                {
                                    if (accLen > 2) { acc[0] = acc[accLen - 1]; accLen = 1; }
                                    break;
                                }
                                if (soi > 0)
                                {
                                    Buffer.BlockCopy(acc, soi, acc, 0, accLen - soi);
                                    accLen -= soi;
                                }
                                int eoi = -1;
                                for (int i = 2; i < accLen - 1; i++)
                                {
                                    if (acc[i] == 0xFF && acc[i + 1] == 0xD9) { eoi = i; break; }
                                }
                                if (eoi < 0) break;
                                int jpgLen = eoi + 2;
                                byte[] jpg = new byte[jpgLen];
                                Buffer.BlockCopy(acc, 0, jpg, 0, jpgLen);
                                Buffer.BlockCopy(acc, jpgLen, acc, 0, accLen - jpgLen);
                                accLen -= jpgLen;
                                onJpeg(jpg);
                            }
                        }
                    }
                    catch { }
                });
                ffThread.IsBackground = true;
                ffThread.Start();
                return true;
            };

            try
            {
                NetworkStream stream = client.GetStream();
                stream.ReadTimeout = 2000;
                if (!string.IsNullOrEmpty(pin))
                {
                    byte[] pBytes = Encoding.UTF8.GetBytes("PIN:" + pin + "\n");
                    stream.Write(pBytes, 0, pBytes.Length);
                }

                while (isActive() && client.Connected)
                {
                    byte[] hdr = ReadExact(stream, 8, isActive);
                    if (hdr == null) break;
                    string magic = Encoding.ASCII.GetString(hdr, 0, 4);
                    if (magic == "ERR:")
                    {
                        if (onStatus != null) onStatus("PIN invalido ou recusado pelo PC.");
                        break;
                    }
                    int length = (hdr[4] << 24) | (hdr[5] << 16) | (hdr[6] << 8) | hdr[7];
                    if (length <= 0 || length > 8 * 1024 * 1024) continue;
                    byte[] payload = ReadExact(stream, length, isActive);
                    if (payload == null) break;

                    if (magic == "ABTS")
                    {
                        continue;
                    }
                    else if (magic == "ABJP")
                    {
                        onJpeg(payload);
                    }
                    else if (magic == "ABRS")
                    {
                        closeFfmpeg();
                    }
                    else if (magic == "ABH4" || magic == "ABH5")
                    {
                        string codecFmt = (magic == "ABH5") ? "hevc" : "h264";
                        if (!ensureFfmpeg(codecFmt))
                        {
                            if (onStatus != null) onStatus("Instale ffmpeg.exe para video ou aguarde JPEG.");
                            break;
                        }
                        try
                        {
                            Stream stdin = ffProc.StandardInput.BaseStream;
                            stdin.Write(payload, 0, payload.Length);
                            stdin.Flush();
                        }
                        catch
                        {
                            closeFfmpeg();
                            if (ensureFfmpeg(codecFmt))
                            {
                                try
                                {
                                    Stream stdin = ffProc.StandardInput.BaseStream;
                                    stdin.Write(payload, 0, payload.Length);
                                    stdin.Flush();
                                }
                                catch { closeFfmpeg(); }
                            }
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                if (isActive() && onStatus != null) onStatus("Ligacao de ecra terminada: " + ex.Message);
            }
            finally
            {
                closeFfmpeg();
            }
        }
    }

    internal sealed class BufferedCanvasPanel : Panel
    {
        public BufferedCanvasPanel()
        {
            DoubleBuffered = true;
            BackColor = Color.FromArgb(14, 18, 26);
        }
    }

    internal static class UsbDeviceTools
    {
        public static string FindTool(string exeName, string scriptDir)
        {
            try
            {
                var candidates = new List<string>();
                if (!string.IsNullOrEmpty(scriptDir))
                {
                    candidates.Add(Path.Combine(scriptDir, exeName));
                    candidates.Add(Path.Combine(scriptDir, "platform-tools", exeName));
                }
                candidates.Add(Path.Combine(Directory.GetCurrentDirectory(), exeName));
                string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
                string[] dirs = pathEnv.Split(';');
                for (int i = 0; i < dirs.Length; i++)
                {
                    string d = dirs[i].Trim();
                    if (d.Length > 0) candidates.Add(Path.Combine(d, exeName));
                }
                string localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                if (!string.IsNullOrEmpty(localApp))
                {
                    candidates.Add(Path.Combine(localApp, "Android", "Sdk", "platform-tools", exeName));
                }
                string userProf = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                if (!string.IsNullOrEmpty(userProf))
                {
                    candidates.Add(Path.Combine(userProf, "Downloads", "platform-tools", exeName));
                }
                candidates.Add(Path.Combine("C:\\platform-tools", exeName));
                candidates.Add(Path.Combine("C:\\scrcpy", exeName));
                for (int i = 0; i < candidates.Count; i++)
                {
                    if (File.Exists(candidates[i])) return candidates[i];
                }
            }
            catch { }
            return null;
        }

        public static string FindAdb(string scriptDir)
        {
            string adb = FindTool("adb.exe", scriptDir);
            if (adb != null) return adb;
            string sc = FindTool("scrcpy.exe", scriptDir);
            if (sc != null)
            {
                string near = Path.Combine(Path.GetDirectoryName(sc), "adb.exe");
                if (File.Exists(near)) return near;
            }
            return null;
        }

        public static void ListUsbDevices(string scriptDir, out List<string> authorized, out List<string> unauthorized)
        {
            authorized = new List<string>();
            unauthorized = new List<string>();
            string adb = FindAdb(scriptDir);
            if (adb == null) return;
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = adb,
                    Arguments = "devices",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true
                };
                using (var p = Process.Start(psi))
                {
                    string output = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(1800);
                    string[] lines = output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    for (int i = 1; i < lines.Length; i++)
                    {
                        string[] parts = lines[i].Trim().Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries);
                        if (parts.Length < 2) continue;
                        string ser = parts[0], st = parts[1];
                        if (ser.Contains(":") && !ser.StartsWith("emulator-")) continue;
                        if (st == "device") authorized.Add(ser);
                        else if (st == "unauthorized") unauthorized.Add(ser);
                    }
                }
            }
            catch { }
        }
    }

    public sealed class PhoneScreenViewerForm : Form
    {
        private readonly string _scriptDir;
        private readonly Label _statusLbl;
        private readonly BufferedCanvasPanel _canvas;
        private readonly object _connLock = new object();
        private readonly object _usbProcLock = new object();
        private TcpClient _client;
        private NetworkStream _stream;
        private volatile bool _active = false;
        private volatile string _usbSerial = null;
        private readonly List<Process> _usbProcs = new List<Process>();
        private int _usbDevW = 0;
        private int _usbDevH = 0;
        private Bitmap _currentBmp;
        private RectangleF _drawRect = new RectangleF(0, 0, 1, 1);
        private Point _pressPt;
        private long _pressTicks;
        private bool _dragging = false;
        private int _orientState = 0; // 0 = indefinido, 1 = retrato, 2 = paisagem
        private int _aspectTenths = 0;
        public event Action<string> UserClosed;

        public PhoneScreenViewerForm(string scriptDir)
        {
            _scriptDir = scriptDir ?? "";
            Text = "SinalLivre — Telemovel";
            Width = 380;
            Height = 760;
            MinimumSize = new Size(240, 240);
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(5, 7, 11);
            KeyPreview = true;

            var topBar = new Panel
            {
                Dock = DockStyle.Top,
                Height = 22,
                BackColor = Color.FromArgb(5, 7, 11),
                Padding = new Padding(8, 2, 8, 2)
            };
            _statusLbl = new Label
            {
                Dock = DockStyle.Left,
                Width = 110,
                TextAlign = ContentAlignment.MiddleLeft,
                Font = new Font("Segoe UI", 8.5f, FontStyle.Bold)
            };
            topBar.Controls.Add(_statusLbl);

            _canvas = new BufferedCanvasPanel
            {
                Dock = DockStyle.Fill,
                BackColor = Color.FromArgb(5, 7, 11)
            };
            _canvas.Paint += OnCanvasPaint;
            _canvas.MouseDown += OnCanvasMouseDown;
            _canvas.MouseUp += OnCanvasMouseUp;

            Controls.Add(_canvas);
            Controls.Add(topBar);

            KeyPress += delegate(object s, KeyPressEventArgs e)
            {
                if (!_active) return;
                if (e.KeyChar == '\b')
                {
                    SendJson("{\"cmd\":\"backspace\"}");
                    e.Handled = true;
                }
                else if (!char.IsControl(e.KeyChar))
                {
                    string ch = e.KeyChar.ToString().Replace("\\", "\\\\").Replace("\"", "\\\"");
                    SendJson("{\"cmd\":\"text\",\"value\":\"" + ch + "\"}");
                    e.Handled = true;
                }
            };
            KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (!_active) return;
                if (e.KeyCode == Keys.Escape)
                {
                    SendJson("{\"cmd\":\"nav\",\"action\":\"back\"}");
                    e.Handled = true;
                }
                else if (e.KeyCode == Keys.Home)
                {
                    SendJson("{\"cmd\":\"nav\",\"action\":\"home\"}");
                    e.Handled = true;
                }
            };

            SetConnectionBadge(false);

            FormClosing += delegate(object s, FormClosingEventArgs e)
            {
                if (e.CloseReason == CloseReason.UserClosing)
                {
                    string closedUsb = _usbSerial;
                    CloseStream();
                    if (UserClosed != null) { try { UserClosed(closedUsb); } catch { } }
                    e.Cancel = true;
                    Hide();
                }
            };
        }

        public bool IsActiveSession { get { return _active; } }
        public bool IsWifiConnected { get { lock (_connLock) { return _active && _client != null; } } }
        public string ActiveUsbSerial { get { return _active ? _usbSerial : null; } }

        private void SetConnectionBadge(bool connected)
        {
            if (connected)
            {
                _statusLbl.Text = "● Ligado";
                _statusLbl.ForeColor = Color.FromArgb(34, 197, 94);
            }
            else
            {
                _statusLbl.Text = "○ Desligado";
                _statusLbl.ForeColor = Color.FromArgb(148, 163, 184);
            }
        }

        private void ResetToStandby()
        {
            if (_currentBmp != null) { _currentBmp.Dispose(); _currentBmp = null; }
            _orientState = 0;
            _aspectTenths = 0;
            SetConnectionBadge(false);
            _canvas.Invalidate();
        }

        private void AdaptWindowOrientation(int iw, int ih)
        {
            if (iw <= 0 || ih <= 0) return;
            int nextOrient = (iw > ih) ? 2 : 1;
            int nextAspect = (int)Math.Round(((double)iw / ih) * 100.0);
            if (_orientState == nextOrient && _aspectTenths == nextAspect) return;
            _orientState = nextOrient;
            _aspectTenths = nextAspect;

            Rectangle wa = Screen.FromControl(this).WorkingArea;
            int chromeW = Math.Max(16, Width - _canvas.ClientSize.Width);
            int chromeH = Math.Max(48, Height - _canvas.ClientSize.Height);
            double ratio = (double)iw / ih;
            int targetScreenW, targetScreenH;

            if (nextOrient == 2)
            {
                targetScreenW = Math.Min((int)(wa.Width * 0.80) - chromeW, 960);
                targetScreenH = (int)Math.Round(targetScreenW / ratio);
                int maxH = (int)(wa.Height * 0.84) - chromeH;
                if (targetScreenH > maxH && maxH > 180)
                {
                    targetScreenH = maxH;
                    targetScreenW = (int)Math.Round(targetScreenH * ratio);
                }
            }
            else
            {
                targetScreenH = Math.Min((int)(wa.Height * 0.86) - chromeH, 760);
                targetScreenW = (int)Math.Round(targetScreenH * ratio);
                int maxW = (int)(wa.Width * 0.72) - chromeW;
                if (targetScreenW > maxW && maxW > 180)
                {
                    targetScreenW = maxW;
                    targetScreenH = (int)Math.Round(targetScreenW / ratio);
                }
            }

            Size = new Size(Math.Max(240, targetScreenW + chromeW), Math.Max(240, targetScreenH + chromeH));
        }

        private void KillUsbProcs()
        {
            List<Process> copy;
            lock (_usbProcLock)
            {
                copy = new List<Process>(_usbProcs);
                _usbProcs.Clear();
            }
            for (int i = 0; i < copy.Count; i++)
            {
                try { if (!copy[i].HasExited) copy[i].Kill(); } catch { }
                try { copy[i].Dispose(); } catch { }
            }
        }

        public void CloseStream()
        {
            CloseStream(true);
        }

        private void CloseStream(bool notifyUi)
        {
            _active = false;
            _usbSerial = null;
            KillUsbProcs();
            lock (_connLock)
            {
                if (_client != null) { try { _client.Close(); } catch { } _client = null; }
                _stream = null;
            }
            if (notifyUi && IsHandleCreated && !IsDisposed)
            {
                try { BeginInvoke((Action)delegate { ResetToStandby(); }); } catch { }
            }
        }

        private bool PushFrameBytes(byte[] raw)
        {
            try
            {
                using (var ms = new MemoryStream(raw))
                {
                    var bmp = new Bitmap(ms);
                    if (IsHandleCreated && !IsDisposed)
                    {
                        BeginInvoke((Action)delegate
                        {
                            if (_currentBmp != null) _currentBmp.Dispose();
                            _currentBmp = bmp;
                            AdaptWindowOrientation(bmp.Width, bmp.Height);
                            _canvas.Invalidate();
                        });
                        return true;
                    }
                    bmp.Dispose();
                }
            }
            catch { }
            return false;
        }

        public void AttachConnection(TcpClient client, string remoteIp)
        {
            CloseStream(false);
            _active = true;
            NetworkStream netStream = client.GetStream();
            lock (_connLock)
            {
                _client = client;
                _stream = netStream;
            }
            string caps = (VideoStreamDecoder.FindFfmpeg(_scriptDir) != null) ? "CAPS:H264,HEVC,TS\n" : "CAPS:JPEG,TS\n";
            try
            {
                client.NoDelay = true;
                byte[] capsBytes = Encoding.ASCII.GetBytes(caps);
                netStream.Write(capsBytes, 0, capsBytes.Length);
            }
            catch { }

            BeginInvoke((Action)delegate
            {
                SetConnectionBadge(true);
                Show();
                BringToFront();
            });

            var t = new Thread(delegate()
            {
                VideoStreamDecoder.DecodeStream(
                    client,
                    delegate() { return _active; },
                    _scriptDir,
                    "",
                    delegate(byte[] jpg) { PushFrameBytes(jpg); },
                    delegate(string msg)
                    {
                        if (_usbSerial == null && IsHandleCreated && !IsDisposed)
                        {
                            BeginInvoke((Action)delegate { ResetToStandby(); });
                        }
                    }
                );
                if (_usbSerial == null && IsHandleCreated && !IsDisposed)
                {
                    BeginInvoke((Action)delegate { ResetToStandby(); });
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private string QueryUsbOrientation(string adb, string serial)
        {
            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = adb,
                    Arguments = "-s " + serial + " shell dumpsys input",
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    CreateNoWindow = true
                };
                using (var p = Process.Start(psi))
                {
                    string outStr = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(1200);
                    string[] lines = outStr.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    for (int i = 0; i < lines.Length; i++)
                    {
                        if (lines[i].Contains("SurfaceOrientation"))
                        {
                            int idx = lines[i].LastIndexOf(':');
                            if (idx >= 0) return lines[i].Substring(idx + 1).Trim();
                        }
                    }
                }
            }
            catch { }
            return null;
        }

        public void AttachUsbDevice(string serial)
        {
            string adb = UsbDeviceTools.FindAdb(_scriptDir);
            if (adb == null || string.IsNullOrEmpty(serial)) return;
            CloseStream(false);
            _active = true;
            _usbSerial = serial;

            if (IsHandleCreated && !IsDisposed)
            {
                BeginInvoke((Action)delegate
                {
                    SetConnectionBadge(true);
                    Show();
                    BringToFront();
                });
            }

            var t = new Thread(delegate()
            {
                try
                {
                    var psiWm = new ProcessStartInfo
                    {
                        FileName = adb,
                        Arguments = "-s " + serial + " shell wm size",
                        UseShellExecute = false,
                        RedirectStandardOutput = true,
                        CreateNoWindow = true
                    };
                    using (var pw = Process.Start(psiWm))
                    {
                        string outWm = pw.StandardOutput.ReadToEnd();
                        pw.WaitForExit(1500);
                        string[] wlines = outWm.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                        for (int i = wlines.Length - 1; i >= 0; i--)
                        {
                            int colon = wlines[i].LastIndexOf(':');
                            if (colon >= 0)
                            {
                                string[] dims = wlines[i].Substring(colon + 1).Trim().Split('x');
                                int dw, dh;
                                if (dims.Length == 2 && int.TryParse(dims[0], out dw) && int.TryParse(dims[1], out dh))
                                {
                                    _usbDevW = dw; _usbDevH = dh;
                                    break;
                                }
                            }
                        }
                    }
                }
                catch { }

                string ffPath = VideoStreamDecoder.FindFfmpeg(_scriptDir);
                string scrcpyPath = UsbDeviceTools.FindTool("scrcpy.exe", _scriptDir);
                bool screencapOnly = (ffPath == null);

                while (_active && _usbSerial == serial)
                {
                    if (!screencapOnly)
                    {
                        string curOrient = QueryUsbOrientation(adb, serial);
                        int framesOk = 0;
                        long startedAt = Environment.TickCount;
                        bool rotStop = false;
                        Process srProc = null;
                        Process ffProc = null;
                        try
                        {
                            srProc = Process.Start(new ProcessStartInfo
                            {
                                FileName = adb,
                                Arguments = "-s " + serial + " exec-out screenrecord --output-format=h264 --bit-rate 4000000 --time-limit 180 -",
                                UseShellExecute = false,
                                RedirectStandardOutput = true,
                                RedirectStandardError = true,
                                CreateNoWindow = true
                            });
                            ffProc = Process.Start(new ProcessStartInfo
                            {
                                FileName = ffPath,
                                Arguments = "-hide_banner -loglevel error -fflags nobuffer+flush_packets -flags low_delay -probesize 32 -analyzeduration 0 -f h264 -i pipe:0 -f image2pipe -vcodec mjpeg -q:v 5 pipe:1",
                                UseShellExecute = false,
                                RedirectStandardInput = true,
                                RedirectStandardOutput = true,
                                RedirectStandardError = true,
                                CreateNoWindow = true
                            });
                            lock (_usbProcLock) { _usbProcs.Add(srProc); _usbProcs.Add(ffProc); }

                            var pipeThread = new Thread(delegate()
                            {
                                byte[] pbuf = new byte[65536];
                                try
                                {
                                    Stream srOut = srProc.StandardOutput.BaseStream;
                                    Stream ffIn = ffProc.StandardInput.BaseStream;
                                    while (_active && !srProc.HasExited && !ffProc.HasExited)
                                    {
                                        int n = srOut.Read(pbuf, 0, pbuf.Length);
                                        if (n <= 0) break;
                                        ffIn.Write(pbuf, 0, n);
                                        ffIn.Flush();
                                    }
                                }
                                catch { }
                                try { ffProc.StandardInput.Close(); } catch { }
                            });
                            pipeThread.IsBackground = true;
                            pipeThread.Start();

                            var rotThread = new Thread(delegate()
                            {
                                string lastO = curOrient;
                                while (_active && !rotStop && !srProc.HasExited)
                                {
                                    Thread.Sleep(300);
                                    string nextO = QueryUsbOrientation(adb, serial);
                                    if (nextO != null && lastO != null && nextO != lastO)
                                    {
                                        KillUsbProcs();
                                        break;
                                    }
                                    if (nextO != null) lastO = nextO;
                                }
                            });
                            rotThread.IsBackground = true;
                            rotThread.Start();

                            Stream stdout = ffProc.StandardOutput.BaseStream;
                            byte[] rbuf = new byte[65536];
                            byte[] acc = new byte[512 * 1024];
                            int accLen = 0;
                            while (_active && _usbSerial == serial && !ffProc.HasExited)
                            {
                                int n = stdout.Read(rbuf, 0, rbuf.Length);
                                if (n <= 0) break;
                                if (accLen + n > acc.Length)
                                {
                                    byte[] big = new byte[Math.Max(acc.Length * 2, accLen + n)];
                                    Buffer.BlockCopy(acc, 0, big, 0, accLen);
                                    acc = big;
                                }
                                Buffer.BlockCopy(rbuf, 0, acc, accLen, n);
                                accLen += n;
                                while (true)
                                {
                                    int soi = -1;
                                    for (int i = 0; i < accLen - 1; i++) { if (acc[i] == 0xFF && acc[i + 1] == 0xD8) { soi = i; break; } }
                                    if (soi < 0) { if (accLen > 2) { acc[0] = acc[accLen - 1]; accLen = 1; } break; }
                                    if (soi > 0) { Buffer.BlockCopy(acc, soi, acc, 0, accLen - soi); accLen -= soi; }
                                    int eoi = -1;
                                    for (int i = 2; i < accLen - 1; i++) { if (acc[i] == 0xFF && acc[i + 1] == 0xD9) { eoi = i; break; } }
                                    if (eoi < 0) break;
                                    int jpgLen = eoi + 2;
                                    byte[] jpg = new byte[jpgLen];
                                    Buffer.BlockCopy(acc, 0, jpg, 0, jpgLen);
                                    Buffer.BlockCopy(acc, jpgLen, acc, 0, accLen - jpgLen);
                                    accLen -= jpgLen;
                                    if (PushFrameBytes(jpg)) framesOk++;
                                }
                            }
                        }
                        catch { }
                        finally
                        {
                            rotStop = true;
                            KillUsbProcs();
                        }

                        if (!_active || _usbSerial != serial) break;
                        List<string> authNow, unauthNow;
                        UsbDeviceTools.ListUsbDevices(_scriptDir, out authNow, out unauthNow);
                        if (!authNow.Contains(serial)) break;

                        if (framesOk == 0 && (Environment.TickCount - startedAt) < 4000)
                        {
                            if (scrcpyPath != null)
                            {
                                try
                                {
                                    if (IsHandleCreated && !IsDisposed) { BeginInvoke((Action)delegate { Hide(); }); }
                                    var sp = Process.Start(new ProcessStartInfo
                                    {
                                        FileName = scrcpyPath,
                                        Arguments = "-s " + serial + " --window-title \"SinalLivre — Telemovel\"",
                                        UseShellExecute = false,
                                        CreateNoWindow = true
                                    });
                                    lock (_usbProcLock) { _usbProcs.Add(sp); }
                                    while (_active && !sp.HasExited) Thread.Sleep(250);
                                    break;
                                }
                                catch { screencapOnly = true; }
                            }
                            else { screencapOnly = true; }
                        }
                    }
                    else
                    {
                        try
                        {
                            using (var p = Process.Start(new ProcessStartInfo
                            {
                                FileName = adb,
                                Arguments = "-s " + serial + " exec-out screencap -p",
                                UseShellExecute = false,
                                RedirectStandardOutput = true,
                                CreateNoWindow = true
                            }))
                            using (var ms = new MemoryStream())
                            {
                                p.StandardOutput.BaseStream.CopyTo(ms);
                                p.WaitForExit(3000);
                                byte[] png = ms.ToArray();
                                if (p.ExitCode == 0 && png.Length > 64) { PushFrameBytes(png); }
                                else
                                {
                                    List<string> authNow, unauthNow;
                                    UsbDeviceTools.ListUsbDevices(_scriptDir, out authNow, out unauthNow);
                                    if (!authNow.Contains(serial)) break;
                                    Thread.Sleep(250);
                                }
                            }
                        }
                        catch { break; }
                        Thread.Sleep(30);
                    }
                }

                if (_usbSerial == serial)
                {
                    _usbSerial = null;
                    _active = false;
                    if (IsHandleCreated && !IsDisposed) { BeginInvoke((Action)delegate { ResetToStandby(); }); }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void SendAdbInput(string inputArgs)
        {
            string serial = _usbSerial;
            string adb = UsbDeviceTools.FindAdb(_scriptDir);
            if (serial == null || adb == null) return;
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    using (var p = Process.Start(new ProcessStartInfo
                    {
                        FileName = adb,
                        Arguments = "-s " + serial + " shell input " + inputArgs,
                        UseShellExecute = false,
                        CreateNoWindow = true
                    }))
                    {
                        p.WaitForExit(2000);
                    }
                }
                catch { }
            });
        }

        private void GetUsbPixelCoords(double nx, double ny, out int px, out int py)
        {
            int iw = (_currentBmp != null) ? _currentBmp.Width : 1080;
            int ih = (_currentBmp != null) ? _currentBmp.Height : 1920;
            int tw = iw, th = ih;
            if (_usbDevW > 0 && _usbDevH > 0)
            {
                int shortS = Math.Min(_usbDevW, _usbDevH);
                int longS = Math.Max(_usbDevW, _usbDevH);
                if (iw > ih) { tw = longS; th = shortS; } else { tw = shortS; th = longS; }
            }
            px = (int)Math.Round(nx * Math.Max(1, tw));
            py = (int)Math.Round(ny * Math.Max(1, th));
        }

        private void SendJson(string json)
        {
            if (_usbSerial != null)
            {
                if (json.Contains("\"cmd\":\"backspace\"")) { SendAdbInput("keyevent 67"); }
                else if (json.Contains("\"action\":\"back\"")) { SendAdbInput("keyevent 4"); }
                else if (json.Contains("\"action\":\"home\"")) { SendAdbInput("keyevent 3"); }
                else if (json.Contains("\"cmd\":\"text\""))
                {
                    int idx = json.IndexOf("\"value\":\"");
                    if (idx >= 0)
                    {
                        string val = json.Substring(idx + 9);
                        if (val.EndsWith("\"}")) val = val.Substring(0, val.Length - 2);
                        val = val.Replace("\\\"", "\"").Replace("\\\\", "\\").Replace(" ", "%s");
                        if (!string.IsNullOrEmpty(val)) SendAdbInput("text \"" + val + "\"");
                    }
                }
                return;
            }

            byte[] data = Encoding.UTF8.GetBytes(json + "\n");
            lock (_connLock)
            {
                if (_stream == null) return;
                try { _stream.Write(data, 0, data.Length); } catch { }
            }
        }

        private static GraphicsPath CreateRoundedPath(RectangleF rect, float radius)
        {
            float d = Math.Max(1f, Math.Min(radius * 2f, Math.Min(rect.Width, rect.Height)));
            var path = new GraphicsPath();
            path.AddArc(rect.X, rect.Y, d, d, 180, 90);
            path.AddArc(rect.Right - d, rect.Y, d, d, 270, 90);
            path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
            path.AddArc(rect.X, rect.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        private void OnCanvasPaint(object sender, PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            float cw = Math.Max(1f, _canvas.ClientSize.Width);
            float ch = Math.Max(1f, _canvas.ClientSize.Height);

            using (var bg = new SolidBrush(Color.FromArgb(5, 7, 11)))
            {
                e.Graphics.FillRectangle(bg, 0, 0, cw, ch);
            }

            if (_currentBmp == null)
            {
                float ph = Math.Min(132f, ch * 0.34f);
                float pw = Math.Min(74f, ph * 0.54f);
                float px = (cw - pw) / 2f;
                float py = (ch - ph) / 2f;
                using (var pPen = new Pen(Color.FromArgb(90, 100, 116, 139), 2f))
                using (var dotBrush = new SolidBrush(Color.FromArgb(115, 100, 116, 139)))
                using (var phonePath = CreateRoundedPath(new RectangleF(px, py, pw, ph), 11f))
                {
                    e.Graphics.DrawPath(pPen, phonePath);
                    e.Graphics.FillEllipse(dotBrush, cw / 2f - 7f, ch / 2f - 7f, 14f, 14f);
                }
                return;
            }

            float iw = Math.Max(1f, _currentBmp.Width);
            float ih = Math.Max(1f, _currentBmp.Height);
            float scale = Math.Min(cw / iw, ch / ih);
            float dw = iw * scale;
            float dh = ih * scale;
            float dx = (cw - dw) / 2f;
            float dy = (ch - dh) / 2f;
            _drawRect = new RectangleF(dx, dy, dw, dh);

            e.Graphics.InterpolationMode = InterpolationMode.Bilinear;
            e.Graphics.DrawImage(_currentBmp, dx, dy, dw, dh);
        }

        private PointF ToNormalized(Point p)
        {
            float nx = (p.X - _drawRect.X) / Math.Max(1f, _drawRect.Width);
            float ny = (p.Y - _drawRect.Y) / Math.Max(1f, _drawRect.Height);
            if (nx < 0f) nx = 0f; else if (nx > 1f) nx = 1f;
            if (ny < 0f) ny = 0f; else if (ny > 1f) ny = 1f;
            return new PointF(nx, ny);
        }

        private void OnCanvasMouseDown(object sender, MouseEventArgs e)
        {
            if (e.Button == MouseButtons.Right)
            {
                SendJson("{\"cmd\":\"nav\",\"action\":\"back\"}");
                return;
            }
            if (e.Button == MouseButtons.Middle)
            {
                SendJson("{\"cmd\":\"nav\",\"action\":\"home\"}");
                return;
            }
            if (e.Button != MouseButtons.Left) return;
            _pressPt = e.Location;
            _pressTicks = Environment.TickCount;
            _dragging = true;
        }

        private void OnCanvasMouseUp(object sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left || !_dragging) return;
            _dragging = false;
            double dist = Math.Sqrt(Math.Pow(e.X - _pressPt.X, 2) + Math.Pow(e.Y - _pressPt.Y, 2));
            PointF p1 = ToNormalized(_pressPt);
            if (_usbSerial != null)
            {
                if (dist < 14.0)
                {
                    int px, py;
                    GetUsbPixelCoords(p1.X, p1.Y, out px, out py);
                    SendAdbInput(string.Format("tap {0} {1}", px, py));
                }
                else
                {
                    PointF p2 = ToNormalized(e.Location);
                    int x1, y1, x2, y2;
                    GetUsbPixelCoords(p1.X, p1.Y, out x1, out y1);
                    GetUsbPixelCoords(p2.X, p2.Y, out x2, out y2);
                    int ms = Math.Max(120, Math.Min(900, Environment.TickCount - (int)_pressTicks));
                    SendAdbInput(string.Format("swipe {0} {1} {2} {3} {4}", x1, y1, x2, y2, ms));
                }
                return;
            }
            if (dist < 14.0)
            {
                SendJson(string.Format(
                    System.Globalization.CultureInfo.InvariantCulture,
                    "{{\"cmd\":\"tap\",\"x\":{0:F4},\"y\":{1:F4}}}", p1.X, p1.Y));
            }
            else
            {
                PointF p2 = ToNormalized(e.Location);
                int ms = Math.Max(120, Math.Min(900, Environment.TickCount - (int)_pressTicks));
                SendJson(string.Format(
                    System.Globalization.CultureInfo.InvariantCulture,
                    "{{\"cmd\":\"swipe\",\"x1\":{0:F4},\"y1\":{1:F4},\"x2\":{2:F4},\"y2\":{3:F4},\"ms\":{4}}}",
                    p1.X, p1.Y, p2.X, p2.Y, ms));
            }
        }
    }

    internal sealed class DiscoveredPcEntry
    {
        public string Ip;
        public string Name;
        public int AudioPort;
        public string MediaTag;
        public int VideoPort;
        public int MicPort;
        public bool PinRequired;
        public DateTime LastSeen;

        public string Key { get { return Ip + ":" + VideoPort; } }
        public override string ToString()
        {
            string tag = MediaTag.Contains("VIDEO") ? "[Ecra]" : "[Som]";
            string lk = PinRequired ? " [PIN]" : "";
            return tag + " " + Name + lk;
        }
    }

    public sealed class ClassroomTvForm : Form
    {
        private readonly string _scriptDir;
        private readonly bool _exitAppOnClose;
        private readonly Dictionary<string, DiscoveredPcEntry> _devices = new Dictionary<string, DiscoveredPcEntry>();
        private readonly List<DiscoveredPcEntry> _ordered = new List<DiscoveredPcEntry>();
        private readonly ListBox _listBox;
        private readonly TextBox _pinBox;
        private readonly TextBox _manualIpBox;
        private readonly Label _activeLbl;
        private readonly Label _statusLbl;
        private readonly ComboBox _audioCombo;
        private readonly BufferedCanvasPanel _canvas;
        private readonly System.Windows.Forms.Timer _pruneTimer;

        private string _selectedKey;
        private volatile bool _discRunning = false;
        private volatile bool _videoActive = false;
        private volatile bool _audioActive = false;
        private UdpClient _discUdp;
        private TcpClient _videoSock;
        private TcpClient _audioSock;
        private Bitmap _currentBmp;
        private byte[] _latestJpg;
        private bool _isFullscreen = false;
        private FormBorderStyle _prevBorder;
        private FormWindowState _prevState;

        public ClassroomTvForm(string initialPin, string scriptDir, bool exitAppOnClose)
        {
            _scriptDir = scriptDir ?? "";
            _exitAppOnClose = exitAppOnClose;

            Text = "SinalLivre — Modo TV (Monitorizacao de Sala)";
            Width = 1080;
            Height = 680;
            StartPosition = FormStartPosition.CenterScreen;
            KeyPreview = true;

            var side = new Panel { Dock = DockStyle.Left, Width = 285, Padding = new Padding(8) };
            var lblTitle = new Label { Dock = DockStyle.Top, Height = 24, Text = "Computadores na Rede", Font = new Font("Segoe UI", 10f, FontStyle.Bold) };
            var pinPanel = new Panel { Dock = DockStyle.Top, Height = 28 };
            var lblPin = new Label { Dock = DockStyle.Left, Width = 42, Text = "PIN:", TextAlign = ContentAlignment.MiddleLeft };
            _pinBox = new TextBox { Dock = DockStyle.Fill, Text = initialPin ?? "" };
            pinPanel.Controls.Add(_pinBox);
            pinPanel.Controls.Add(lblPin);

            _listBox = new ListBox { Dock = DockStyle.Fill, IntegralHeight = false };
            _listBox.SelectedIndexChanged += delegate
            {
                var entry = _listBox.SelectedItem as DiscoveredPcEntry;
                if (entry != null && entry.Key != _selectedKey) ConnectEntry(entry);
            };

            var manPanel = new Panel { Dock = DockStyle.Bottom, Height = 64, Padding = new Padding(0, 6, 0, 0) };
            _manualIpBox = new TextBox { Dock = DockStyle.Top };
            var btnManual = new Button { Dock = DockStyle.Bottom, Height = 26, Text = "Ligar manualmente" };
            btnManual.Click += delegate
            {
                string ip = _manualIpBox.Text.Trim();
                if (ip.Length == 0) return;
                var e = new DiscoveredPcEntry
                {
                    Ip = ip, Name = ip, AudioPort = 5000, MediaTag = "AUDIO_VIDEO",
                    VideoPort = 5002, MicPort = 5004, PinRequired = false, LastSeen = DateTime.UtcNow
                };
                _devices[e.Key] = e;
                RebuildList();
                ConnectEntry(e);
            };
            manPanel.Controls.Add(_manualIpBox);
            manPanel.Controls.Add(btnManual);

            side.Controls.Add(_listBox);
            side.Controls.Add(pinPanel);
            side.Controls.Add(lblTitle);
            side.Controls.Add(manPanel);

            var topBar = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 40, Padding = new Padding(6) };
            var btnPrev = new Button { Text = "< Anterior", Width = 86, Height = 28 };
            var btnNext = new Button { Text = "Seguinte >", Width = 86, Height = 28 };
            _activeLbl = new Label { AutoSize = false, Width = 240, Height = 28, TextAlign = ContentAlignment.MiddleLeft, Text = "Nenhum computador seleccionado", Font = new Font("Segoe UI", 9.5f, FontStyle.Bold) };
            _audioCombo = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 155 };
            _audioCombo.Items.AddRange(new object[] { "Sem som", "Som do computador", "Microfone" });
            _audioCombo.SelectedIndex = 0;
            _audioCombo.SelectedIndexChanged += delegate
            {
                StopAudioStream();
                if (_selectedKey != null && _devices.ContainsKey(_selectedKey)) StartAudioStream(_devices[_selectedKey]);
            };
            var btnSnap = new Button { Text = "Captura", Width = 78, Height = 28 };
            var btnFs = new Button { Text = "Ecra Inteiro", Width = 92, Height = 28 };
            btnPrev.Click += delegate { Zap(-1); };
            btnNext.Click += delegate { Zap(+1); };
            btnSnap.Click += delegate { SaveSnapshot(); };
            btnFs.Click += delegate { ToggleFullscreen(); };
            topBar.Controls.AddRange(new Control[] { btnPrev, btnNext, _activeLbl, _audioCombo, btnSnap, btnFs });

            _statusLbl = new Label { Dock = DockStyle.Bottom, Height = 24, TextAlign = ContentAlignment.MiddleLeft, Text = "  A procura de computadores na mesma rede..." };
            _canvas = new BufferedCanvasPanel { Dock = DockStyle.Fill };
            _canvas.Paint += OnPaintCanvas;

            var right = new Panel { Dock = DockStyle.Fill };
            right.Controls.Add(_canvas);
            right.Controls.Add(topBar);
            right.Controls.Add(_statusLbl);

            Controls.Add(right);
            Controls.Add(side);

            KeyDown += delegate(object s, KeyEventArgs e)
            {
                if (_pinBox.Focused || _manualIpBox.Focused) return;
                if (e.KeyCode == Keys.Left) { Zap(-1); e.Handled = true; }
                else if (e.KeyCode == Keys.Right) { Zap(+1); e.Handled = true; }
                else if (e.KeyCode == Keys.F11) { ToggleFullscreen(); e.Handled = true; }
                else if (e.KeyCode == Keys.Escape && _isFullscreen) { ToggleFullscreen(); e.Handled = true; }
            };

            _pruneTimer = new System.Windows.Forms.Timer { Interval = 2000 };
            _pruneTimer.Tick += delegate
            {
                DateTime now = DateTime.UtcNow;
                var rm = new List<string>();
                foreach (var kv in _devices)
                {
                    if ((now - kv.Value.LastSeen).TotalSeconds > 12.0) rm.Add(kv.Key);
                }
                if (rm.Count > 0)
                {
                    for (int i = 0; i < rm.Count; i++) _devices.Remove(rm[i]);
                    RebuildList();
                }
            };

            Shown += delegate { StartDiscovery(); _pruneTimer.Start(); };
            FormClosing += delegate(object s, FormClosingEventArgs e)
            {
                StopStreams();
                StopDiscovery();
                _pruneTimer.Stop();
                if (!_exitAppOnClose && e.CloseReason == CloseReason.UserClosing)
                {
                    e.Cancel = true;
                    Hide();
                }
            };
        }

        private void ToggleFullscreen()
        {
            if (_isFullscreen)
            {
                FormBorderStyle = _prevBorder;
                WindowState = _prevState;
                _isFullscreen = false;
            }
            else
            {
                _prevBorder = FormBorderStyle;
                _prevState = WindowState;
                FormBorderStyle = FormBorderStyle.None;
                WindowState = FormWindowState.Maximized;
                _isFullscreen = true;
            }
        }

        private void StartDiscovery()
        {
            if (_discRunning) return;
            _discRunning = true;
            var t = new Thread(delegate()
            {
                try
                {
                    _discUdp = new UdpClient();
                    _discUdp.Client.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
                    _discUdp.Client.Bind(new IPEndPoint(IPAddress.Any, 5001));
                    _discUdp.Client.ReceiveTimeout = 800;
                    IPEndPoint ep = new IPEndPoint(IPAddress.Any, 0);
                    while (_discRunning)
                    {
                        try
                        {
                            byte[] data = _discUdp.Receive(ref ep);
                            string msg = Encoding.UTF8.GetString(data).Trim();
                            string[] p = msg.Split('|');
                            if (p.Length < 3 || p[0] != "AUDIOBRIDGE_PC") continue;
                            string ip = ep.Address.ToString();
                            string name = string.IsNullOrWhiteSpace(p[1]) ? ip : p[1].Trim();
                            int aPort = 5000; int.TryParse(p[2], out aPort);
                            string mTag = p.Length >= 4 ? p[3].Trim() : "AUDIO";
                            int vPort = 5002; if (p.Length >= 5) int.TryParse(p[4], out vPort);
                            int mPort = 5004; if (p.Length >= 6) int.TryParse(p[5], out mPort);
                            bool pinReq = (p.Length >= 7 && p[6].Trim() == "1");
                            if (IsHandleCreated && !IsDisposed)
                            {
                                BeginInvoke((Action)delegate
                                {
                                    string key = ip + ":" + vPort;
                                    bool isNew = !_devices.ContainsKey(key);
                                    _devices[key] = new DiscoveredPcEntry
                                    {
                                        Ip = ip, Name = name, AudioPort = aPort, MediaTag = mTag,
                                        VideoPort = vPort, MicPort = mPort, PinRequired = pinReq, LastSeen = DateTime.UtcNow
                                    };
                                    if (isNew) RebuildList();
                                });
                            }
                        }
                        catch (SocketException) { }
                    }
                }
                catch { }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void StopDiscovery()
        {
            _discRunning = false;
            if (_discUdp != null) { try { _discUdp.Close(); } catch { } _discUdp = null; }
        }

        private void RebuildList()
        {
            _ordered.Clear();
            foreach (var v in _devices.Values) _ordered.Add(v);
            _ordered.Sort(delegate(DiscoveredPcEntry a, DiscoveredPcEntry b) { return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase); });
            _listBox.BeginUpdate();
            _listBox.Items.Clear();
            int selIdx = -1;
            for (int i = 0; i < _ordered.Count; i++)
            {
                _listBox.Items.Add(_ordered[i]);
                if (_ordered[i].Key == _selectedKey) selIdx = i;
            }
            if (selIdx >= 0) _listBox.SelectedIndex = selIdx;
            _listBox.EndUpdate();
        }

        private void Zap(int delta)
        {
            if (_ordered.Count == 0) return;
            int idx = 0;
            for (int i = 0; i < _ordered.Count; i++)
            {
                if (_ordered[i].Key == _selectedKey) { idx = (i + delta + _ordered.Count) % _ordered.Count; break; }
            }
            ConnectEntry(_ordered[idx]);
            RebuildList();
        }

        private void StopStreams()
        {
            _videoActive = false;
            if (_videoSock != null) { try { _videoSock.Close(); } catch { } _videoSock = null; }
            StopAudioStream();
        }

        private void StopAudioStream()
        {
            _audioActive = false;
            if (_audioSock != null) { try { _audioSock.Close(); } catch { } _audioSock = null; }
        }

        private void ConnectEntry(DiscoveredPcEntry dev)
        {
            StopStreams();
            _selectedKey = dev.Key;
            if (_currentBmp != null) { _currentBmp.Dispose(); _currentBmp = null; }
            _latestJpg = null;
            _canvas.Invalidate();
            _activeLbl.Text = dev.Name;
            StartVideoStream(dev);
            StartAudioStream(dev);
        }

        private void StartVideoStream(DiscoveredPcEntry dev)
        {
            _videoActive = true;
            string pin = _pinBox.Text.Trim();
            var t = new Thread(delegate()
            {
                TcpClient client = new TcpClient();
                _videoSock = client;
                try
                {
                    IAsyncResult ar = client.BeginConnect(dev.Ip, dev.VideoPort, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(TimeSpan.FromSeconds(4))) throw new TimeoutException("Timeout");
                    client.EndConnect(ar);
                    if (IsHandleCreated && !IsDisposed)
                        BeginInvoke((Action)delegate { _statusLbl.Text = "  Ligado ao ecra de " + dev.Name; });
                    VideoStreamDecoder.DecodeStream(
                        client,
                        delegate() { return _videoActive; },
                        _scriptDir,
                        pin,
                        delegate(byte[] jpg)
                        {
                            _latestJpg = jpg;
                            try
                            {
                                using (var ms = new MemoryStream(jpg))
                                {
                                    var bmp = new Bitmap(ms);
                                    if (IsHandleCreated && !IsDisposed)
                                    {
                                        BeginInvoke((Action)delegate
                                        {
                                            if (_currentBmp != null) _currentBmp.Dispose();
                                            _currentBmp = bmp;
                                            _canvas.Invalidate();
                                        });
                                    }
                                    else { bmp.Dispose(); }
                                }
                            }
                            catch { }
                        },
                        delegate(string msg)
                        {
                            if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)delegate { _statusLbl.Text = "  " + msg; });
                        }
                    );
                }
                catch
                {
                    if (_videoActive && IsHandleCreated && !IsDisposed)
                        BeginInvoke((Action)delegate { _statusLbl.Text = "  Nao foi possivel mostrar o ecra de " + dev.Name; });
                }
                finally { try { client.Close(); } catch { } }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void StartAudioStream(DiscoveredPcEntry dev)
        {
            int idx = _audioCombo.SelectedIndex;
            if (idx <= 0) return;
            _audioActive = true;
            string pin = _pinBox.Text.Trim();
            int targetPort = (idx == 2) ? dev.MicPort : dev.AudioPort;

            var t = new Thread(delegate()
            {
                WaveOutPlayer player = null;
                TcpClient client = new TcpClient();
                _audioSock = client;
                try
                {
                    player = new WaveOutPlayer(WinMmAudioOut.WAVE_MAPPER);
                    IAsyncResult ar = client.BeginConnect(dev.Ip, targetPort, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(TimeSpan.FromSeconds(4))) throw new TimeoutException("Timeout");
                    client.EndConnect(ar);
                    NetworkStream ns = client.GetStream();
                    ns.ReadTimeout = 2000;
                    if (!string.IsNullOrEmpty(pin))
                    {
                        byte[] pb = Encoding.UTF8.GetBytes("PIN:" + pin + "\n");
                        ns.Write(pb, 0, pb.Length);
                    }
                    byte[] buf = new byte[4096];
                    bool checkedPin = false;
                    while (_audioActive && client.Connected)
                    {
                        int n = ns.Read(buf, 0, buf.Length);
                        if (n <= 0) break;
                        if (!checkedPin)
                        {
                            checkedPin = true;
                            if (n >= 7 && Encoding.ASCII.GetString(buf, 0, 7) == "ERR:PIN")
                            {
                                if (IsHandleCreated && !IsDisposed) BeginInvoke((Action)delegate { _statusLbl.Text = "  PIN incorreto."; });
                                break;
                            }
                        }
                        int aligned = n - (n % 4);
                        if (aligned > 0) player.WritePcm(buf, 0, aligned);
                    }
                }
                catch
                {
                    if (_audioActive && IsHandleCreated && !IsDisposed)
                        BeginInvoke((Action)delegate { _statusLbl.Text = "  Som indisponivel neste momento."; });
                }
                finally
                {
                    try { client.Close(); } catch { }
                    if (player != null) { try { player.Dispose(); } catch { } }
                }
            });
            t.IsBackground = true;
            t.Start();
        }

        private void SaveSnapshot()
        {
            byte[] jpg = _latestJpg;
            if (jpg == null)
            {
                _statusLbl.Text = "  Sem imagem disponivel para capturar.";
                return;
            }
            try
            {
                string dir = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
                if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) dir = Environment.GetFolderPath(Environment.SpecialFolder.Desktop);
                string file = Path.Combine(dir, "SinalLivre_" + DateTime.Now.ToString("yyyyMMdd_HHmmss") + ".jpg");
                File.WriteAllBytes(file, jpg);
                _statusLbl.Text = "  Captura guardada: " + file;
            }
            catch (Exception ex) { _statusLbl.Text = "  Erro captura: " + ex.Message; }
        }

        private void OnPaintCanvas(object sender, PaintEventArgs e)
        {
            if (_currentBmp == null) return;
            float cw = Math.Max(1, _canvas.ClientSize.Width);
            float ch = Math.Max(1, _canvas.ClientSize.Height);
            float iw = Math.Max(1, _currentBmp.Width);
            float ih = Math.Max(1, _currentBmp.Height);
            float scale = Math.Min(cw / iw, ch / ih);
            float dw = iw * scale;
            float dh = ih * scale;
            e.Graphics.InterpolationMode = InterpolationMode.Bilinear;
            e.Graphics.DrawImage(_currentBmp, (cw - dw) / 2f, (ch - dh) / 2f, dw, dh);
        }
    }

    public sealed class TrayApplicationContext : ApplicationContext
    {
        private readonly AudioBridgeEngine _engine;
        private readonly NotifyIcon _notifyIcon;
        private readonly ContextMenuStrip _menu;
        private readonly ToolStripMenuItem _statusItem;
        private readonly ToolStripMenuItem _ipItem;
        private readonly ToolStripMenuItem _toggleItem;
        private readonly ToolStripMenuItem _modePcToPhonesItem;
        private readonly ToolStripMenuItem _modePhoneMicItem;
        private readonly ToolStripMenuItem _modePhoneScreenItem;
        private readonly ToolStripMenuItem _modePhoneMicScreenItem;
        private readonly ToolStripMenuItem _modeTvItem;
        private readonly ToolStripMenuItem _contentMenuItem;
        private readonly ToolStripMenuItem _contentAudioItem;
        private readonly ToolStripMenuItem _contentAudioVideoItem;
        private readonly ToolStripMenuItem _contentVideoItem;
        private readonly ToolStripMenuItem _pinItem;
        private readonly ToolStripMenuItem _targetsItem;
        private readonly ToolStripMenuItem _outputMenuItem;
        private readonly ToolStripMenuItem _tvModeItem;
        private readonly ToolStripMenuItem _phoneScreenItem;
        private readonly SynchronizationContext _uiSync;
        private readonly string _primaryIp;
        private readonly Icon _activeIcon;
        private readonly Icon _inactiveIcon;
        private PhoneScreenViewerForm _phoneViewer;
        private ClassroomTvForm _tvForm;
        private volatile bool _usbWatcherStop = false;
        private volatile string _dismissedUsbSerial = null;
        private readonly HashSet<string> _warnedUnauthUsb = new HashSet<string>();

        public TrayApplicationContext(AudioBridgeEngine engine)
        {
            _engine = engine;
            _uiSync = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
            List<string> ips = AudioBridgeEngine.GetLocalIPv4Addresses();
            _primaryIp = ips[0];
            _activeIcon = CreateTrayIcon(true);
            _inactiveIcon = CreateTrayIcon(false);

            _menu = new ContextMenuStrip();
            _statusItem = new ToolStripMenuItem("SinalLivre PC") { Enabled = false };
            _ipItem = new ToolStripMenuItem("Copiar endereco: " + _primaryIp);
            _ipItem.Click += delegate
            {
                try { Clipboard.SetText(_primaryIp); } catch { }
                _notifyIcon.ShowBalloonTip(1500, "SinalLivre PC", "Endereco copiado: " + _primaryIp, ToolTipIcon.Info);
            };

            _toggleItem = new ToolStripMenuItem("Parar");
            _toggleItem.Click += delegate
            {
                if (_engine.IsRunning)
                {
                    _engine.Stop();
                }
                else
                {
                    _engine.Start();
                    if (_engine.Mode == BridgeMode.PhoneScreenToPc || _engine.Mode == BridgeMode.PhoneMicAndScreenToPc)
                    {
                        var viewer = GetOrCreatePhoneViewer();
                        viewer.Show();
                        viewer.BringToFront();
                    }
                    else if (_engine.Mode == BridgeMode.ClassroomTv)
                    {
                        OpenTvWindow();
                    }
                }
            };

            _modePcToPhonesItem = new ToolStripMenuItem("PC -> Telemoveis (Som / Ecra)");
            _modePcToPhonesItem.Click += delegate { SwitchMode(BridgeMode.PcToPhones); };

            _modePhoneMicItem = new ToolStripMenuItem("Telemovel -> PC (Microfone / Som)");
            _modePhoneMicItem.Click += delegate { SwitchMode(BridgeMode.PhoneMicToPc); };

            _modePhoneScreenItem = new ToolStripMenuItem("Telemovel -> PC (Ecra e Controlo)");
            _modePhoneScreenItem.Click += delegate { SwitchMode(BridgeMode.PhoneScreenToPc); };

            _modePhoneMicScreenItem = new ToolStripMenuItem("Telemovel -> PC (Som + Ecra)");
            _modePhoneMicScreenItem.Click += delegate { SwitchMode(BridgeMode.PhoneMicAndScreenToPc); };

            _modeTvItem = new ToolStripMenuItem("Ver Sala (Modo TV)");
            _modeTvItem.Click += delegate { SwitchMode(BridgeMode.ClassroomTv); };

            var modeMenu = new ToolStripMenuItem("Modo");
            modeMenu.DropDownItems.Add(_modePcToPhonesItem);
            modeMenu.DropDownItems.Add(_modePhoneMicItem);
            modeMenu.DropDownItems.Add(_modePhoneScreenItem);
            modeMenu.DropDownItems.Add(_modePhoneMicScreenItem);
            modeMenu.DropDownItems.Add(new ToolStripSeparator());
            modeMenu.DropDownItems.Add(_modeTvItem);

            _contentAudioItem = new ToolStripMenuItem("So Som");
            _contentAudioItem.Click += delegate { SwitchContentMode(PcContentMode.AudioOnly); };

            _contentAudioVideoItem = new ToolStripMenuItem("Som + Ecra");
            _contentAudioVideoItem.Click += delegate { SwitchContentMode(PcContentMode.AudioAndVideo); };

            _contentVideoItem = new ToolStripMenuItem("So Ecra");
            _contentVideoItem.Click += delegate { SwitchContentMode(PcContentMode.VideoOnly); };

            _contentMenuItem = new ToolStripMenuItem("O que partilhar");
            _contentMenuItem.DropDownItems.Add(_contentAudioItem);
            _contentMenuItem.DropDownItems.Add(_contentAudioVideoItem);
            _contentMenuItem.DropDownItems.Add(_contentVideoItem);

            _pinItem = new ToolStripMenuItem("Definir PIN da Sala...");
            _pinItem.Click += delegate { PromptPinDialog(); };

            _targetsItem = new ToolStripMenuItem("Enviar para dispositivos especificos...");
            _targetsItem.Click += delegate { PromptTargetsDialog(); };

            _outputMenuItem = new ToolStripMenuItem("Saida de som (Telemovel -> PC)");
            PopulateOutputDevices();

            _tvModeItem = new ToolStripMenuItem("Ver Sala (Modo TV)...");
            _tvModeItem.Click += delegate { OpenTvWindow(); };

            _phoneScreenItem = new ToolStripMenuItem("Ecra do Telemovel...");
            _phoneScreenItem.Click += delegate
            {
                _dismissedUsbSerial = null;
                var viewer = GetOrCreatePhoneViewer();
                viewer.Show();
                viewer.BringToFront();
                if (!viewer.IsActiveSession)
                {
                    List<string> auth, unauth;
                    UsbDeviceTools.ListUsbDevices(_engine.ScriptDirectory, out auth, out unauth);
                    if (auth.Count > 0) viewer.AttachUsbDevice(auth[0]);
                }
            };

            var exitItem = new ToolStripMenuItem("Sair");
            exitItem.Click += delegate
            {
                _usbWatcherStop = true;
                if (_phoneViewer != null) { try { _phoneViewer.CloseStream(); _phoneViewer.Dispose(); } catch { } }
                if (_tvForm != null) { try { _tvForm.Dispose(); } catch { } }
                _engine.Stop();
                _notifyIcon.Visible = false;
                _notifyIcon.Dispose();
                _activeIcon.Dispose();
                _inactiveIcon.Dispose();
                ExitThread();
            };

            _menu.Items.Add(_statusItem);
            _menu.Items.Add(_ipItem);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(_toggleItem);
            _menu.Items.Add(modeMenu);
            _menu.Items.Add(_contentMenuItem);
            _menu.Items.Add(_pinItem);
            _menu.Items.Add(_targetsItem);
            _menu.Items.Add(_outputMenuItem);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(_tvModeItem);
            _menu.Items.Add(_phoneScreenItem);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(exitItem);

            _notifyIcon = new NotifyIcon
            {
                Icon = _activeIcon,
                Text = "SinalLivre PC (" + _primaryIp + ")",
                ContextMenuStrip = _menu,
                Visible = true
            };

            _notifyIcon.MouseUp += delegate(object sender, MouseEventArgs e)
            {
                if (e.Button == MouseButtons.Left)
                {
                    var mi = typeof(NotifyIcon).GetMethod("ShowContextMenu", System.Reflection.BindingFlags.Instance | System.Reflection.BindingFlags.NonPublic);
                    if (mi != null) mi.Invoke(_notifyIcon, null);
                }
            };

            GetOrCreatePhoneViewer();

            _engine.PhoneScreenConnected += delegate(TcpClient client, string ip)
            {
                _uiSync.Post(delegate
                {
                    GetOrCreatePhoneViewer().AttachConnection(client, ip);
                }, null);
            };

            _engine.StateChanged += delegate
            {
                _uiSync.Post(delegate { UpdateUi(); }, null);
            };

            _engine.Start();
            UpdateUi();

            var usbWatchThread = new Thread(delegate()
            {
                while (!_usbWatcherStop)
                {
                    if (_engine.IsRunning && (_engine.Mode == BridgeMode.PhoneScreenToPc || _engine.Mode == BridgeMode.PhoneMicAndScreenToPc))
                    {
                        var viewer = GetOrCreatePhoneViewer();
                        if (!viewer.IsWifiConnected)
                        {
                            List<string> auth, unauth;
                            UsbDeviceTools.ListUsbDevices(_engine.ScriptDirectory, out auth, out unauth);
                            for (int i = 0; i < unauth.Count; i++)
                            {
                                string u = unauth[i];
                                if (!_warnedUnauthUsb.Contains(u))
                                {
                                    _warnedUnauthUsb.Add(u);
                                    _uiSync.Post(delegate
                                    {
                                        _notifyIcon.ShowBalloonTip(3000, "Telemovel ligado por USB", "Aceite o pedido de ligacao no ecra do telemovel.", ToolTipIcon.Info);
                                    }, null);
                                }
                            }
                            if (auth.Count == 0)
                            {
                                _dismissedUsbSerial = null;
                            }
                            else
                            {
                                string ser = auth[0];
                                if (ser != _dismissedUsbSerial && viewer.ActiveUsbSerial != ser)
                                {
                                    _uiSync.Post(delegate
                                    {
                                        GetOrCreatePhoneViewer().AttachUsbDevice(ser);
                                    }, null);
                                }
                            }
                        }
                        else { _dismissedUsbSerial = null; }
                    }
                    Thread.Sleep(1200);
                }
            });
            usbWatchThread.IsBackground = true;
            usbWatchThread.Start();

            _notifyIcon.ShowBalloonTip(2500, "SinalLivre PC pronto", "Endereco: " + _primaryIp + " | Clique no icone para opcoes.", ToolTipIcon.Info);
        }

        private PhoneScreenViewerForm GetOrCreatePhoneViewer()
        {
            if (_phoneViewer == null || _phoneViewer.IsDisposed)
            {
                _phoneViewer = new PhoneScreenViewerForm(_engine.ScriptDirectory);
                _phoneViewer.UserClosed += delegate(string closedSerial)
                {
                    if (!string.IsNullOrEmpty(closedSerial)) _dismissedUsbSerial = closedSerial;
                };
                IntPtr h = _phoneViewer.Handle;
            }
            return _phoneViewer;
        }

        private void OpenTvWindow()
        {
            if (_tvForm == null || _tvForm.IsDisposed)
            {
                _tvForm = new ClassroomTvForm(_engine.RoomPin, _engine.ScriptDirectory, false);
            }
            _tvForm.Show();
            _tvForm.BringToFront();
        }

        private void SwitchMode(BridgeMode newMode)
        {
            if (_engine.Mode == newMode)
            {
                if (newMode == BridgeMode.PhoneScreenToPc || newMode == BridgeMode.PhoneMicAndScreenToPc)
                {
                    var viewer = GetOrCreatePhoneViewer();
                    viewer.Show();
                    viewer.BringToFront();
                }
                else if (newMode == BridgeMode.ClassroomTv)
                {
                    OpenTvWindow();
                }
                return;
            }
            bool wasRunning = _engine.IsRunning;
            _engine.Stop();
            _engine.Mode = newMode;
            if (wasRunning) _engine.Start();
            UpdateUi();
            if (newMode == BridgeMode.PhoneScreenToPc || newMode == BridgeMode.PhoneMicAndScreenToPc)
            {
                var viewer = GetOrCreatePhoneViewer();
                viewer.Show();
                viewer.BringToFront();
            }
            else if (newMode == BridgeMode.ClassroomTv)
            {
                OpenTvWindow();
            }
        }

        private void SwitchContentMode(PcContentMode newContent)
        {
            if (_engine.ContentMode == newContent && _engine.Mode == BridgeMode.PcToPhones) return;
            bool wasRunning = _engine.IsRunning;
            _engine.Stop();
            _engine.Mode = BridgeMode.PcToPhones;
            _engine.ContentMode = newContent;
            if (wasRunning) _engine.Start();
            UpdateUi();
            if (newContent != PcContentMode.AudioOnly)
            {
                _notifyIcon.ShowBalloonTip(2500, "Partilha de Ecra Activa", "O seu ecra esta visivel na rede local (Modo TV / Telemoveis).", ToolTipIcon.Warning);
            }
        }

        private void PromptPinDialog()
        {
            using (var form = new Form())
            using (var label = new Label())
            using (var textBox = new TextBox())
            using (var btnOk = new Button())
            using (var btnClear = new Button())
            {
                form.Text = "PIN da Sala (Modo TV)";
                form.Width = 360;
                form.Height = 160;
                form.FormBorderStyle = FormBorderStyle.FixedDialog;
                form.StartPosition = FormStartPosition.CenterScreen;
                form.MaximizeBox = false;
                form.MinimizeBox = false;

                label.Text = "Codigo PIN opcional (vazio = livre):";
                label.Left = 14; label.Top = 14; label.Width = 320;
                textBox.Text = _engine.RoomPin;
                textBox.Left = 14; textBox.Top = 38; textBox.Width = 315;

                btnClear.Text = "Remover PIN";
                btnClear.Left = 14; btnClear.Top = 74; btnClear.Width = 110;
                btnClear.Click += delegate { textBox.Text = ""; form.DialogResult = DialogResult.OK; form.Close(); };

                btnOk.Text = "Aplicar";
                btnOk.Left = 229; btnOk.Top = 74; btnOk.Width = 100;
                btnOk.DialogResult = DialogResult.OK;
                form.AcceptButton = btnOk;
                form.Controls.AddRange(new Control[] { label, textBox, btnClear, btnOk });

                if (form.ShowDialog() == DialogResult.OK)
                {
                    _engine.RoomPin = textBox.Text.Trim();
                    if (_engine.IsRunning) { _engine.Stop(); _engine.Start(); }
                    UpdateUi();
                }
            }
        }

        private void PopulateOutputDevices()
        {
            _outputMenuItem.DropDownItems.Clear();
            List<KeyValuePair<int, string>> devices = WinMmAudioOut.GetOutputDevices();
            for (int i = 0; i < devices.Count; i++)
            {
                int devId = devices[i].Key;
                string devName = devices[i].Value;
                var item = new ToolStripMenuItem(devName) { Checked = (devId == _engine.OutputDeviceId) };
                item.Click += delegate
                {
                    _engine.OutputDeviceId = devId;
                    PopulateOutputDevices();
                    if ((_engine.Mode == BridgeMode.PhoneMicToPc || _engine.Mode == BridgeMode.PhoneMicAndScreenToPc) && _engine.IsRunning)
                    {
                        _engine.Stop();
                        _engine.Start();
                    }
                };
                _outputMenuItem.DropDownItems.Add(item);
            }
        }

        private void PromptTargetsDialog()
        {
            using (var form = new Form())
            using (var label = new Label())
            using (var textBox = new TextBox())
            using (var btnOk = new Button())
            using (var btnClear = new Button())
            {
                form.Text = "Multiplos Telemoveis (Push)";
                form.Width = 380;
                form.Height = 165;
                form.FormBorderStyle = FormBorderStyle.FixedDialog;
                form.StartPosition = FormStartPosition.CenterScreen;
                form.MaximizeBox = false;
                form.MinimizeBox = false;

                label.Text = "IPs separados por virgula (vazio = modo automatico):";
                label.Left = 14; label.Top = 14; label.Width = 340;

                textBox.Text = _engine.ConnectTargets;
                textBox.Left = 14; textBox.Top = 38; textBox.Width = 335;

                btnClear.Text = "Modo Automatico";
                btnClear.Left = 14; btnClear.Top = 76; btnClear.Width = 120;
                btnClear.Click += delegate { textBox.Text = ""; form.DialogResult = DialogResult.OK; form.Close(); };

                btnOk.Text = "Aplicar";
                btnOk.Left = 249; btnOk.Top = 76; btnOk.Width = 100;
                btnOk.DialogResult = DialogResult.OK;

                form.AcceptButton = btnOk;
                form.Controls.AddRange(new Control[] { label, textBox, btnClear, btnOk });

                if (form.ShowDialog() == DialogResult.OK)
                {
                    _engine.ConnectTargets = textBox.Text.Trim();
                    _engine.Mode = BridgeMode.PcToPhones;
                    _engine.Stop();
                    _engine.Start();
                    UpdateUi();
                }
            }
        }

        private void UpdateUi()
        {
            bool running = _engine.IsRunning;
            _toggleItem.Text = running ? "Parar transmissao" : "Iniciar transmissao";
            _modePcToPhonesItem.Checked = (_engine.Mode == BridgeMode.PcToPhones);
            _modePhoneMicItem.Checked = (_engine.Mode == BridgeMode.PhoneMicToPc);
            _modePhoneScreenItem.Checked = (_engine.Mode == BridgeMode.PhoneScreenToPc);
            _modePhoneMicScreenItem.Checked = (_engine.Mode == BridgeMode.PhoneMicAndScreenToPc);
            _modeTvItem.Checked = (_engine.Mode == BridgeMode.ClassroomTv);

            _contentMenuItem.Enabled = (_engine.Mode == BridgeMode.PcToPhones);
            _contentAudioItem.Checked = (_engine.ContentMode == PcContentMode.AudioOnly);
            _contentAudioVideoItem.Checked = (_engine.ContentMode == PcContentMode.AudioAndVideo);
            _contentVideoItem.Checked = (_engine.ContentMode == PcContentMode.VideoOnly);
            _pinItem.Enabled = (_engine.Mode == BridgeMode.PcToPhones || _engine.Mode == BridgeMode.ClassroomTv);
            _pinItem.Text = string.IsNullOrEmpty(_engine.RoomPin) ? "Definir PIN da Sala..." : ("PIN da Sala: " + _engine.RoomPin + "...");
            _targetsItem.Enabled = (_engine.Mode == BridgeMode.PcToPhones && _engine.ContentMode == PcContentMode.AudioOnly);
            _outputMenuItem.Enabled = (_engine.Mode == BridgeMode.PhoneMicToPc || _engine.Mode == BridgeMode.PhoneMicAndScreenToPc);
            _phoneScreenItem.Enabled = true;

            string modeStr;
            if (_engine.Mode == BridgeMode.PcToPhones) modeStr = _engine.GetContentLabel();
            else if (_engine.Mode == BridgeMode.PhoneScreenToPc) modeStr = "Ecra do Telemovel";
            else if (_engine.Mode == BridgeMode.PhoneMicAndScreenToPc) modeStr = "Som + Ecra do Telemovel";
            else if (_engine.Mode == BridgeMode.ClassroomTv) modeStr = "Modo TV (Ver Sala)";
            else modeStr = "Microfone do Telemovel";

            string statusStr;
            if (!running)
            {
                statusStr = "Parado (" + modeStr + ")";
            }
            else if (_engine.Mode == BridgeMode.PcToPhones)
            {
                int c = _engine.ConnectedClients;
                statusStr = "Activo - " + modeStr + " (" + c + " ligado" + (c == 1 ? "" : "s") + ")";
            }
            else if (_engine.Mode == BridgeMode.PhoneScreenToPc)
            {
                statusStr = "A aguardar ecra do telemovel";
            }
            else if (_engine.Mode == BridgeMode.PhoneMicAndScreenToPc)
            {
                statusStr = "A receber som + ecra do telemovel";
            }
            else if (_engine.Mode == BridgeMode.ClassroomTv)
            {
                statusStr = "Modo TV activo (Ver Sala)";
            }
            else
            {
                statusStr = "A receber microfone do telemovel";
            }

            _statusItem.Text = statusStr;
            string trayText = "SinalLivre: " + statusStr;
            _notifyIcon.Text = (trayText.Length > 63) ? trayText.Substring(0, 63) : trayText;
            _notifyIcon.Icon = running ? _activeIcon : _inactiveIcon;
        }

        private static Icon CreateTrayIcon(bool active)
        {
            using (var bmp = new Bitmap(32, 32))
            using (var g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                Color bg = active ? Color.FromArgb(79, 70, 229) : Color.FromArgb(100, 116, 139);
                using (var brush = new SolidBrush(bg))
                {
                    g.FillEllipse(brush, 2, 2, 28, 28);
                }
                using (var pen = new Pen(Color.White, 2.5f))
                {
                    pen.StartCap = LineCap.Round;
                    pen.EndCap = LineCap.Round;
                    g.DrawLine(pen, 10, 13, 10, 19);
                    g.DrawLine(pen, 16, 9, 16, 23);
                    g.DrawLine(pen, 22, 13, 22, 19);
                }
                return Icon.FromHandle(bmp.GetHicon());
            }
        }
    }

    public static class ProgramRunner
    {
        private static PcContentMode ParseContentMode(string raw)
        {
            if (string.Equals(raw, "audio_video", StringComparison.OrdinalIgnoreCase)) return PcContentMode.AudioAndVideo;
            if (string.Equals(raw, "video", StringComparison.OrdinalIgnoreCase)) return PcContentMode.VideoOnly;
            return PcContentMode.AudioOnly;
        }

        public static void RunTvMode(string pin, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            NativeWindowHelper.HideConsole();
            var uiThread = new Thread(delegate()
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new ClassroomTvForm(pin, scriptDir, true));
            });
            uiThread.SetApartmentState(ApartmentState.STA);
            uiThread.Start();
            uiThread.Join();
        }

        public static void RunReceiveScreen(int port, int phoneScreenPort, string pcName, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            NativeWindowHelper.HideConsole();
            var uiThread = new Thread(delegate()
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                var form = new PhoneScreenViewerForm(scriptDir);
                IntPtr ensureHandle = form.Handle;
                bool running = true;
                var srv = new TcpListener(IPAddress.Any, phoneScreenPort);
                srv.Start();

                var beaconThread = new Thread(delegate()
                {
                    byte[] payload = Encoding.UTF8.GetBytes("AUDIOBRIDGE_PC_MIC|" + pcName + "|" + port + "|" + phoneScreenPort);
                    while (running)
                    {
                        List<string> ips = AudioBridgeEngine.GetLocalIPv4Addresses();
                        for (int i = 0; i < ips.Count; i++)
                        {
                            UdpClient udp = null;
                            try
                            {
                                IPAddress localIp = IPAddress.Parse(ips[i]);
                                udp = new UdpClient(new IPEndPoint(localIp, 0));
                                udp.EnableBroadcast = true;
                                udp.Send(payload, payload.Length, new IPEndPoint(IPAddress.Broadcast, 5001));
                                byte[] b = localIp.GetAddressBytes();
                                b[3] = 255;
                                udp.Send(payload, payload.Length, new IPEndPoint(new IPAddress(b), 5001));
                            }
                            catch { }
                            finally { if (udp != null) try { udp.Close(); } catch { } }
                        }
                        for (int i = 0; i < 20 && running; i++) Thread.Sleep(100);
                    }
                });
                beaconThread.IsBackground = true;
                beaconThread.Start();

                var acceptThread = new Thread(delegate()
                {
                    try
                    {
                        while (running)
                        {
                            if (!srv.Pending()) { Thread.Sleep(40); continue; }
                            TcpClient c = srv.AcceptTcpClient();
                            string ip = "Telemovel";
                            try { ip = ((IPEndPoint)c.Client.RemoteEndPoint).Address.ToString(); } catch { }
                            form.AttachConnection(c, ip);
                        }
                    }
                    catch { }
                });
                acceptThread.IsBackground = true;
                acceptThread.Start();
                form.FormClosing += delegate { running = false; try { srv.Stop(); } catch { } Application.ExitThread(); };
                Application.Run(form);
            });
            uiThread.SetApartmentState(ApartmentState.STA);
            uiThread.Start();
            uiThread.Join();
        }

        public static void RunTray(string connectIp, int port, int videoPort, int phoneScreenPort, int micPort, string contentMode, string pcName, string pin, bool micMode, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            NativeWindowHelper.HideConsole();
            var engine = new AudioBridgeEngine
            {
                ConnectTargets = connectIp ?? "",
                Port = port,
                VideoPort = videoPort,
                PhoneScreenPort = phoneScreenPort,
                MicPort = micPort,
                ContentMode = ParseContentMode(contentMode),
                PcName = pcName,
                RoomPin = pin ?? "",
                ScriptDirectory = scriptDir ?? "",
                Mode = micMode ? BridgeMode.PhoneMicToPc : BridgeMode.PcToPhones
            };

            var uiThread = new Thread(delegate()
            {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new TrayApplicationContext(engine));
            });
            uiThread.SetApartmentState(ApartmentState.STA);
            uiThread.IsBackground = false;
            uiThread.Start();
            uiThread.Join();
        }

        public static void RunConsole(string connectIp, int port, int videoPort, int phoneScreenPort, int micPort, string contentMode, string pcName, string pin, bool micMode, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            var engine = new AudioBridgeEngine
            {
                ConnectTargets = connectIp ?? "",
                Port = port,
                VideoPort = videoPort,
                PhoneScreenPort = phoneScreenPort,
                MicPort = micPort,
                ContentMode = ParseContentMode(contentMode),
                PcName = pcName,
                RoomPin = pin ?? "",
                ScriptDirectory = scriptDir ?? "",
                Mode = micMode ? BridgeMode.PhoneMicToPc : BridgeMode.PcToPhones
            };

            var done = new ManualResetEvent(false);
            Console.CancelKeyPress += delegate(object s, ConsoleCancelEventArgs e)
            {
                e.Cancel = true;
                engine.Stop();
                done.Set();
            };

            engine.Start();
            Console.WriteLine("Prima Ctrl+C para encerrar.");
            done.WaitOne();
        }
    }
}
'@

Add-Type -TypeDefinition $csharpCode -ReferencedAssemblies @("System.Windows.Forms", "System.Drawing") -Language CSharp

$scriptDir = $PSScriptRoot
if ([string]::IsNullOrEmpty($scriptDir)) { $scriptDir = (Get-Location).Path }

if ($TvMode) {
    [AudioBridgeWin.ProgramRunner]::RunTvMode($Pin, $scriptDir)
} elseif ($ReceiveScreen) {
    [AudioBridgeWin.ProgramRunner]::RunReceiveScreen($Port, $PhoneScreenPort, $Name, $scriptDir)
} elseif ($NoTray) {
    $ips = [AudioBridgeWin.AudioBridgeEngine]::GetLocalIPv4Addresses()
    Write-Host ""
    Write-Host "SinalLivre PC | Endereco(s): $($ips -join ', ')" -ForegroundColor Cyan
    [AudioBridgeWin.ProgramRunner]::RunConsole($Connect, $Port, $VideoPort, $PhoneScreenPort, $MicPort, $Content, $Name, $Pin, $MicMode.IsPresent, $scriptDir)
} else {
    [AudioBridgeWin.ProgramRunner]::RunTray($Connect, $Port, $VideoPort, $PhoneScreenPort, $MicPort, $Content, $Name, $Pin, $MicMode.IsPresent, $scriptDir)
}
