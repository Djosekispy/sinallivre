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
    [ValidateSet("audio", "audio_video", "video")]
    [string]$Content = "audio",
    [string]$Name = $env:COMPUTERNAME,
    [switch]$NoTray,
    [switch]$MicMode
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
        PhoneMicToPc = 1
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

    internal sealed class WaveOutPlayer : IDisposable
    {
        private const int BufferCount = 10;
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
        private TcpListener _listener;
        private TcpListener _videoListener;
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
        public string PcName = Environment.MachineName;
        public string ScriptDirectory = "";
        public int OutputDeviceId = WinMmAudioOut.WAVE_MAPPER;

        public event Action StateChanged;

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

                    if (pushTargets.Count == 0)
                    {
                        string beacon = "AUDIOBRIDGE_PC|" + PcName + "|" + Port + "|" + GetBeaconMediaTag() + "|" + VideoPort;
                        StartWorker(delegate() { RunBeaconLoop(beacon); }, ApartmentState.MTA);
                    }
                }
                else
                {
                    StartWorker(delegate() { RunPhoneMicReceiver(Port, OutputDeviceId); }, ApartmentState.MTA);
                    StartWorker(delegate() { RunBeaconLoop("AUDIOBRIDGE_PC_MIC|" + PcName + "|" + Port); }, ApartmentState.MTA);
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

        private void HandleConnectedClient(TcpClient client, ClientManager manager)
        {
            string remote = "Telemovel";
            try { remote = client.Client.RemoteEndPoint.ToString(); } catch { }
            Console.WriteLine("[+] Telemovel ligado: " + remote);
            Queue<byte[]> queue = manager.AddClient();
            NotifyState();
            try
            {
                client.NoDelay = true;
                NetworkStream stream = client.GetStream();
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
                manager.RemoveClient(queue);
                try { client.Close(); } catch { }
                Console.WriteLine("[-] Telemovel desligado: " + remote);
                NotifyState();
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
            Console.WriteLine("[+] Telemovel ligado (video): " + remote);
            Queue<byte[]> queue = videoManager.AddClient();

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

            try
            {
                client.NoDelay = true;
                client.SendBufferSize = 262144;
                NetworkStream stream = client.GetStream();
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
                videoManager.RemoveClient(queue);
                try { client.Close(); } catch { }
                Console.WriteLine("[-] Telemovel desligado (video): " + remote);
                NotifyState();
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
            encParams.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, 62L);

            Console.WriteLine("[OK] Captura de ecra nativa GDI+ activa (JPEG ~18 fps)");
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

                    int sleepMs = 55 - (int)sw.ElapsedMilliseconds;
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
                _micUdp.Client.ReceiveTimeout = 1000;
                _micUdp.Client.ReceiveBufferSize = 512 * 1024;
                Console.WriteLine("[OK] Microfone sem fios a escutar UDP na porta " + port);

                IPEndPoint remote = new IPEndPoint(IPAddress.Any, 0);
                while (_running)
                {
                    try
                    {
                        byte[] packet = _micUdp.Receive(ref remote);
                        // Pacotes do AudioBridge Emissor tem cabecalho de 8 bytes (seq + timestamp)
                        if (packet != null && packet.Length > 8)
                        {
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
        private readonly ToolStripMenuItem _contentMenuItem;
        private readonly ToolStripMenuItem _contentAudioItem;
        private readonly ToolStripMenuItem _contentAudioVideoItem;
        private readonly ToolStripMenuItem _contentVideoItem;
        private readonly ToolStripMenuItem _targetsItem;
        private readonly ToolStripMenuItem _outputMenuItem;
        private readonly SynchronizationContext _uiSync;
        private readonly string _primaryIp;
        private readonly Icon _activeIcon;
        private readonly Icon _inactiveIcon;

        public TrayApplicationContext(AudioBridgeEngine engine)
        {
            _engine = engine;
            _uiSync = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
            List<string> ips = AudioBridgeEngine.GetLocalIPv4Addresses();
            _primaryIp = ips[0];
            _activeIcon = CreateTrayIcon(true);
            _inactiveIcon = CreateTrayIcon(false);

            _menu = new ContextMenuStrip();
            _statusItem = new ToolStripMenuItem("AudioBridge PC") { Enabled = false };
            _ipItem = new ToolStripMenuItem("Copiar IP: " + _primaryIp);
            _ipItem.Click += delegate
            {
                try { Clipboard.SetText(_primaryIp); } catch { }
                _notifyIcon.ShowBalloonTip(1500, "AudioBridge PC", "IP copiado: " + _primaryIp, ToolTipIcon.Info);
            };

            _toggleItem = new ToolStripMenuItem("Parar");
            _toggleItem.Click += delegate
            {
                if (_engine.IsRunning) _engine.Stop();
                else _engine.Start();
            };

            _modePcToPhonesItem = new ToolStripMenuItem("PC -> Telemoveis (Transmitir)");
            _modePcToPhonesItem.Click += delegate { SwitchMode(BridgeMode.PcToPhones); };

            _modePhoneMicItem = new ToolStripMenuItem("Telemovel -> PC (Microfone)");
            _modePhoneMicItem.Click += delegate { SwitchMode(BridgeMode.PhoneMicToPc); };

            var modeMenu = new ToolStripMenuItem("Modo");
            modeMenu.DropDownItems.Add(_modePcToPhonesItem);
            modeMenu.DropDownItems.Add(_modePhoneMicItem);

            _contentAudioItem = new ToolStripMenuItem("So Audio");
            _contentAudioItem.Click += delegate { SwitchContentMode(PcContentMode.AudioOnly); };

            _contentAudioVideoItem = new ToolStripMenuItem("Audio + Video (Ecra)");
            _contentAudioVideoItem.Click += delegate { SwitchContentMode(PcContentMode.AudioAndVideo); };

            _contentVideoItem = new ToolStripMenuItem("So Video (Ecra)");
            _contentVideoItem.Click += delegate { SwitchContentMode(PcContentMode.VideoOnly); };

            _contentMenuItem = new ToolStripMenuItem("Conteudo (PC -> Telemovel)");
            _contentMenuItem.DropDownItems.Add(_contentAudioItem);
            _contentMenuItem.DropDownItems.Add(_contentAudioVideoItem);
            _contentMenuItem.DropDownItems.Add(_contentVideoItem);

            _targetsItem = new ToolStripMenuItem("Enviar para IPs especificos...");
            _targetsItem.Click += delegate { PromptTargetsDialog(); };

            _outputMenuItem = new ToolStripMenuItem("Saida de audio (Microfone)");
            PopulateOutputDevices();

            var exitItem = new ToolStripMenuItem("Sair");
            exitItem.Click += delegate
            {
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
            _menu.Items.Add(_targetsItem);
            _menu.Items.Add(_outputMenuItem);
            _menu.Items.Add(new ToolStripSeparator());
            _menu.Items.Add(exitItem);

            _notifyIcon = new NotifyIcon
            {
                Icon = _activeIcon,
                Text = "AudioBridge PC (" + _primaryIp + ")",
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

            _engine.StateChanged += delegate
            {
                _uiSync.Post(delegate { UpdateUi(); }, null);
            };

            _engine.Start();
            UpdateUi();
            _notifyIcon.ShowBalloonTip(2500, "AudioBridge PC activo", "IP: " + _primaryIp + " | Clique no icone para opcoes.", ToolTipIcon.Info);
        }

        private void SwitchMode(BridgeMode newMode)
        {
            if (_engine.Mode == newMode) return;
            bool wasRunning = _engine.IsRunning;
            _engine.Stop();
            _engine.Mode = newMode;
            if (wasRunning) _engine.Start();
            UpdateUi();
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
                    if (_engine.Mode == BridgeMode.PhoneMicToPc && _engine.IsRunning)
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
                label.Left = 14;
                label.Top = 14;
                label.Width = 340;

                textBox.Text = _engine.ConnectTargets;
                textBox.Left = 14;
                textBox.Top = 38;
                textBox.Width = 335;

                btnClear.Text = "Modo Automatico";
                btnClear.Left = 14;
                btnClear.Top = 76;
                btnClear.Width = 120;
                btnClear.Click += delegate { textBox.Text = ""; form.DialogResult = DialogResult.OK; form.Close(); };

                btnOk.Text = "Aplicar";
                btnOk.Left = 249;
                btnOk.Top = 76;
                btnOk.Width = 100;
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
            _contentMenuItem.Enabled = (_engine.Mode == BridgeMode.PcToPhones);
            _contentAudioItem.Checked = (_engine.ContentMode == PcContentMode.AudioOnly);
            _contentAudioVideoItem.Checked = (_engine.ContentMode == PcContentMode.AudioAndVideo);
            _contentVideoItem.Checked = (_engine.ContentMode == PcContentMode.VideoOnly);
            _targetsItem.Enabled = (_engine.Mode == BridgeMode.PcToPhones && _engine.ContentMode == PcContentMode.AudioOnly);
            _outputMenuItem.Enabled = (_engine.Mode == BridgeMode.PhoneMicToPc);

            string modeStr = (_engine.Mode == BridgeMode.PcToPhones) ? _engine.GetContentLabel() : "Microfone do Telemovel";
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
            else
            {
                statusStr = "Microfone activo (porta " + _engine.Port + ")";
            }

            _statusItem.Text = statusStr;
            string trayText = "AudioBridge: " + statusStr;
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

        public static void RunTray(string connectIp, int port, int videoPort, string contentMode, string pcName, bool micMode, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            NativeWindowHelper.HideConsole();
            var engine = new AudioBridgeEngine
            {
                ConnectTargets = connectIp ?? "",
                Port = port,
                VideoPort = videoPort,
                ContentMode = ParseContentMode(contentMode),
                PcName = pcName,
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

        public static void RunConsole(string connectIp, int port, int videoPort, string contentMode, string pcName, bool micMode, string scriptDir)
        {
            NativeWindowHelper.EnableDpiAwareness();
            var engine = new AudioBridgeEngine
            {
                ConnectTargets = connectIp ?? "",
                Port = port,
                VideoPort = videoPort,
                ContentMode = ParseContentMode(contentMode),
                PcName = pcName,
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

if ($NoTray) {
    $ips = [AudioBridgeWin.AudioBridgeEngine]::GetLocalIPv4Addresses()
    Write-Host ""
    Write-Host "AudioBridge PC (Modo Consola | Conteudo: $Content) | IP(s): $($ips -join ', ') | Audio: $Port | Video: $VideoPort" -ForegroundColor Cyan
    [AudioBridgeWin.ProgramRunner]::RunConsole($Connect, $Port, $VideoPort, $Content, $Name, $MicMode.IsPresent, $scriptDir)
} else {
    [AudioBridgeWin.ProgramRunner]::RunTray($Connect, $Port, $VideoPort, $Content, $Name, $MicMode.IsPresent, $scriptDir)
}
