using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace MeowMSG.WinUI.Audio;

/// <summary>
/// Captures Windows 10/11 system audio using WASAPI Process Loopback
/// (AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK + PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE)
/// excluding MeowMSG's own PID so incoming call voices never echo into the stream.
/// </summary>
public sealed class WasapiProcessLoopback : IDisposable
{
    private const string VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK = "VAD\\Process_Loopback";
    private const int AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK = 1;
    private const int PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE = 1;
    private const ushort VT_BLOB = 65;
    private const uint AUDCLNT_STREAMFLAGS_LOOPBACK = 0x00020000;

    private CancellationTokenSource? _cts;
    private Task? _captureTask;
    private bool _disposed;

    public event Action<byte[]>? AudioCaptured;

    [StructLayout(LayoutKind.Sequential)]
    private struct AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS
    {
        public uint TargetProcessId;
        public int ProcessLoopbackMode;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct AUDIOCLIENT_ACTIVATION_PARAMS
    {
        public int ActivationType;
        public AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS ProcessLoopbackParams;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BLOB
    {
        public uint cbSize;
        public nint pBlobData;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct PROPVARIANT
    {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(2)] public ushort wReserved1;
        [FieldOffset(4)] public ushort wReserved2;
        [FieldOffset(6)] public ushort wReserved3;
        [FieldOffset(8)] public BLOB blob;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WAVEFORMATEX
    {
        public ushort wFormatTag;
        public ushort nChannels;
        public uint nSamplesPerSec;
        public uint nAvgBytesPerSec;
        public ushort nBlockAlign;
        public ushort wBitsPerSample;
        public ushort cbSize;
    }

    [ComImport]
    [Guid("94EA2B94-E9CC-49E0-C0FF-EE64CA8F5B90")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAgileObject { }

    [ComImport]
    [Guid("41D949AB-9862-444A-80F6-C261334DA5EB")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IActivateAudioInterfaceCompletionHandler
    {
        void ActivateCompleted(IActivateAudioInterfaceAsyncOperation activateOperation);
    }

    [ComImport]
    [Guid("72A22D78-CDE4-431D-B8CC-843A71199B6D")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IActivateAudioInterfaceAsyncOperation
    {
        void GetActivateResult(out int activateResult, [MarshalAs(UnmanagedType.IUnknown)] out object? activatedInterface);
    }

    [ComImport]
    [Guid("1CB9AD4C-DBFA-4c32-B178-C2F568A703B2")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioClient
    {
        int Initialize(int shareMode, uint streamFlags, long hnsBufferDuration, long hnsPeriodicity, ref WAVEFORMATEX pFormat, nint audioSessionGuid);
        int GetBufferSize(out uint pNumBufferFrames);
        int GetStreamLatency(out long phnsLatency);
        int GetCurrentPadding(out uint pNumPaddingFrames);
        int IsFormatSupported(int shareMode, ref WAVEFORMATEX pFormat, out nint ppClosestMatch);
        int GetMixFormat(out nint ppDeviceFormat);
        int GetDevicePeriod(out long phnsDefaultDevicePeriod, out long phnsMinimumDevicePeriod);
        int Start();
        int Stop();
        int Reset();
        int SetEventHandle(nint eventHandle);
        int GetService(ref Guid riid, [MarshalAs(UnmanagedType.IUnknown)] out object ppv);
    }

    [ComImport]
    [Guid("C8ADBD64-E71E-48a0-A4DE-185C395CD317")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IAudioCaptureClient
    {
        int GetBuffer(out nint ppData, out uint pNumFramesToRead, out uint pdwFlags, out ulong pu64DevicePosition, out ulong pu64QPCPosition);
        int ReleaseBuffer(uint numFramesRead);
        int GetNextPacketSize(out uint pNumFramesInNextPacket);
    }

    private sealed class ActivationCompletionHandler : IActivateAudioInterfaceCompletionHandler, IAgileObject
    {
        private readonly TaskCompletionSource<IAudioClient> _tcs = new();
        public Task<IAudioClient> Task => _tcs.Task;

        public void ActivateCompleted(IActivateAudioInterfaceAsyncOperation activateOperation)
        {
            try
            {
                activateOperation.GetActivateResult(out int hr, out object? iface);
                if (hr < 0 || iface is not IAudioClient client)
                {
                    _tcs.TrySetException(Marshal.GetExceptionForHR(hr) ?? new InvalidOperationException("WASAPI process loopback activation failed."));
                    return;
                }
                _tcs.TrySetResult(client);
            }
            catch (Exception ex)
            {
                _tcs.TrySetException(ex);
            }
        }
    }

    [DllImport("mmdevapi.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern int ActivateAudioInterfaceAsync(
        string deviceInterfacePath,
        ref Guid riid,
        ref PROPVARIANT activationParams,
        IActivateAudioInterfaceCompletionHandler completionHandler,
        out IActivateAudioInterfaceAsyncOperation activationOperation);

    public void StartExcludingCurrentProcess()
    {
        if (_cts != null) return;
        _cts = new CancellationTokenSource();
        var token = _cts.Token;
        int excludedPid = Environment.ProcessId;

        _captureTask = Task.Run(async () =>
        {
            try
            {
                var client = await ActivateLoopbackClientAsync((uint)excludedPid);
                var wfx = new WAVEFORMATEX
                {
                    wFormatTag = 1, // WAVE_FORMAT_PCM
                    nChannels = 2,
                    nSamplesPerSec = 48000,
                    wBitsPerSample = 16,
                    nBlockAlign = 4,
                    nAvgBytesPerSec = 48000 * 4,
                    cbSize = 0
                };

                int hr = client.Initialize(0, AUDCLNT_STREAMFLAGS_LOOPBACK, 200_000, 0, ref wfx, 0);
                if (hr < 0) return;

                var captureIid = typeof(IAudioCaptureClient).GUID;
                hr = client.GetService(ref captureIid, out object svc);
                if (hr < 0 || svc is not IAudioCaptureClient captureClient) return;

                client.Start();
                try
                {
                    while (!token.IsCancellationRequested)
                    {
                        captureClient.GetNextPacketSize(out uint packetFrames);
                        if (packetFrames == 0)
                        {
                            await Task.Delay(10, token);
                            continue;
                        }

                        hr = captureClient.GetBuffer(out nint dataPtr, out uint numFrames, out uint flags, out _, out _);
                        if (hr < 0) break;

                        int byteCount = (int)numFrames * wfx.nBlockAlign;
                        byte[] pcm = new byte[byteCount];
                        if ((flags & 0x2) == 0 && dataPtr != 0 && byteCount > 0)
                        {
                            Marshal.Copy(dataPtr, pcm, 0, byteCount);
                        }
                        captureClient.ReleaseBuffer(numFrames);

                        if (pcm.Length > 0)
                        {
                            AudioCaptured?.Invoke(pcm);
                        }
                    }
                }
                finally
                {
                    client.Stop();
                }
            }
            catch
            {
                // gracefully fall back if OS build < Windows 10 20348
            }
        }, token);
    }

    private static async Task<IAudioClient> ActivateLoopbackClientAsync(uint targetPid)
    {
        var actParams = new AUDIOCLIENT_ACTIVATION_PARAMS
        {
            ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK,
            ProcessLoopbackParams = new AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS
            {
                TargetProcessId = targetPid,
                ProcessLoopbackMode = PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE
            }
        };

        int size = Marshal.SizeOf<AUDIOCLIENT_ACTIVATION_PARAMS>();
        nint ptr = Marshal.AllocHGlobal(size);
        try
        {
            Marshal.StructureToPtr(actParams, ptr, false);
            var prop = new PROPVARIANT
            {
                vt = VT_BLOB,
                blob = new BLOB { cbSize = (uint)size, pBlobData = ptr }
            };

            var iid = typeof(IAudioClient).GUID;
            var handler = new ActivationCompletionHandler();
            int hr = ActivateAudioInterfaceAsync(
                VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,
                ref iid,
                ref prop,
                handler,
                out _);
            if (hr < 0) Marshal.ThrowExceptionForHR(hr);
            return await handler.Task;
        }
        finally
        {
            Marshal.FreeHGlobal(ptr);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
        _captureTask = null;
    }
}
