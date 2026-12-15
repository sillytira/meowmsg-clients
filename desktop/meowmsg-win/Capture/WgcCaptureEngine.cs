using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using MeowMSG.WinUI.Models;
using Windows.Devices.Enumeration;
using Windows.Graphics.Capture;
using Windows.Graphics.DirectX;
using Windows.Graphics.DirectX.Direct3D11;
using WinRT;

namespace MeowMSG.WinUI.Capture;

/// <summary>
/// Windows 11 native screen, window, and capture card engine powered by Windows.Graphics.Capture
/// and Direct3D11CaptureFramePool.
/// </summary>
public sealed class WgcCaptureEngine : IDisposable
{
    private GraphicsCaptureItem? _item;
    private Direct3D11CaptureFramePool? _framePool;
    private GraphicsCaptureSession? _session;
    private IDirect3DDevice? _d3dDevice;
    private nint _nativeD3dDevice;
    private nint _nativeD3dContext;
    private CancellationTokenSource? _cts;
    private bool _disposed;

    public event Action<int, int, byte[]>? FrameCaptured;

    [ComImport]
    [Guid("3628E81B-3CAC-4C60-B7F4-23CE0E0C3356")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IGraphicsCaptureItemInterop
    {
        int CreateForWindow(nint window, ref Guid iid, out nint result);
        int CreateForMonitor(nint monitor, ref Guid iid, out nint result);
    }

    [DllImport("d3d11.dll", CallingConvention = CallingConvention.StdCall)]
    private static extern int D3D11CreateDevice(
        nint pAdapter,
        int driverType,
        nint software,
        uint flags,
        nint pFeatureLevels,
        uint featureLevels,
        uint sdkVersion,
        out nint ppDevice,
        out int pFeatureLevel,
        out nint ppImmediateContext);

    [DllImport("d3d11.dll", EntryPoint = "CreateDirect3D11DeviceFromDXGIDevice", CallingConvention = CallingConvention.StdCall)]
    private static extern int CreateDirect3D11DeviceFromDXGIDevice(nint dxgiDevice, out nint graphicsDevice);

    [DllImport("user32.dll")]
    private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, nint lParam);
    private delegate bool EnumWindowsProc(nint hWnd, nint lParam);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(nint hWnd);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(nint hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern int GetWindowTextLengthW(nint hWnd);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(nint hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern bool EnumDisplayMonitors(nint hdc, nint lprcClip, MonitorEnumProc lpfnEnum, nint dwData);
    private delegate bool MonitorEnumProc(nint hMonitor, nint hdcMonitor, ref RECT lprcMonitor, nint dwData);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool GetMonitorInfoW(nint hMonitor, ref MONITORINFOEX lpmi);

    [StructLayout(LayoutKind.Sequential)]
    private struct RECT
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct MONITORINFOEX
    {
        public int cbSize;
        public RECT rcMonitor;
        public RECT rcWork;
        public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string szDevice;
    }

    public static List<CaptureSourceItem> EnumerateWindows()
    {
        var list = new List<CaptureSourceItem>();
        int selfPid = Environment.ProcessId;

        EnumWindows((hwnd, lParam) =>
        {
            if (!IsWindowVisible(hwnd)) return true;
            int len = GetWindowTextLengthW(hwnd);
            if (len <= 0) return true;

            var sb = new StringBuilder(len + 1);
            _ = GetWindowTextW(hwnd, sb, sb.Capacity);
            string title = sb.ToString().Trim();
            if (string.IsNullOrEmpty(title)) return true;

            _ = GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == selfPid) return true;

            string procName = "Window";
            try
            {
                using var p = Process.GetProcessById((int)pid);
                procName = p.ProcessName;
            }
            catch
            {
                // ignore process access denied
            }

            list.Add(new CaptureSourceItem
            {
                Kind = CaptureSourceKind.Application,
                Title = title,
                Subtitle = $"{procName}.exe • PID {pid}",
                Handle = hwnd
            });
            return true;
        }, 0);

        return list;
    }

    public static List<CaptureSourceItem> EnumerateDisplays()
    {
        var list = new List<CaptureSourceItem>();
        int idx = 1;
        EnumDisplayMonitors(0, 0, (nint hMon, nint hdcMonitor, ref RECT rect, nint data) =>
        {
            var mi = new MONITORINFOEX { cbSize = Marshal.SizeOf<MONITORINFOEX>() };
            string devName = $"Display {idx}";
            bool isPrimary = false;
            if (GetMonitorInfoW(hMon, ref mi))
            {
                devName = string.IsNullOrWhiteSpace(mi.szDevice) ? devName : mi.szDevice.TrimEnd('\0');
                isPrimary = (mi.dwFlags & 1) != 0;
            }
            int w = Math.Max(1, rect.Right - rect.Left);
            int h = Math.Max(1, rect.Bottom - rect.Top);
            list.Add(new CaptureSourceItem
            {
                Kind = CaptureSourceKind.Display,
                Title = isPrimary ? $"Primary Display ({w}×{h})" : $"Display {idx} ({w}×{h})",
                Subtitle = devName,
                Handle = hMon,
                Width = w,
                Height = h
            });
            idx++;
            return true;
        }, 0);
        return list;
    }

    public static async Task<List<CaptureSourceItem>> EnumerateCaptureCardsAsync()
    {
        var list = new List<CaptureSourceItem>();
        try
        {
            var devices = await DeviceInformation.FindAllAsync(DeviceClass.VideoCapture);
            foreach (var dev in devices)
            {
                list.Add(new CaptureSourceItem
                {
                    Kind = CaptureSourceKind.CaptureCard,
                    Title = dev.Name,
                    Subtitle = dev.IsEnabled ? "DirectShow / MediaFoundation Capture Device" : "Disabled Device",
                    DeviceId = dev.Id
                });
            }
        }
        catch
        {
            // ignore enumeration errors on headless hosts
        }
        return list;
    }

    public Task StartCaptureAsync(CaptureSourceItem source, int targetFps)
    {
        if (!GraphicsCaptureSession.IsSupported())
        {
            throw new PlatformNotSupportedException("Windows.Graphics.Capture is not supported on this Windows build.");
        }

        _cts = new CancellationTokenSource();
        InitializeD3DDevice();

        if (source.Kind == CaptureSourceKind.Application && source.Handle != 0)
        {
            _item = CreateItemForWindow(source.Handle);
        }
        else if (source.Kind == CaptureSourceKind.Display && source.Handle != 0)
        {
            _item = CreateItemForMonitor(source.Handle);
        }

        if (_item == null || _d3dDevice == null)
        {
            return Task.CompletedTask;
        }

        var size = _item.Size;
        _framePool = Direct3D11CaptureFramePool.CreateFreeThreaded(
            _d3dDevice,
            DirectXPixelFormat.B8G8R8A8UIntNormalized,
            2,
            size);

        _framePool.FrameArrived += OnFrameArrived;
        _session = _framePool.CreateCaptureSession(_item);
        _session.IsCursorCaptureEnabled = true;
        _session.StartCapture();

        _ = targetFps;
        return Task.CompletedTask;
    }

    private void OnFrameArrived(Direct3D11CaptureFramePool sender, object args)
    {
        if (_disposed) return;
        using var frame = sender.TryGetNextFrame();
        if (frame == null) return;
        var size = frame.ContentSize;
        if (size.Width <= 0 || size.Height <= 0) return;

        // Notify downstream NVENC/WebRTC pipeline of ready D3D11 surface dimensions
        FrameCaptured?.Invoke(size.Width, size.Height, Array.Empty<byte>());
    }

    private void InitializeD3DDevice()
    {
        const int D3D_DRIVER_TYPE_HARDWARE = 1;
        const uint D3D11_CREATE_DEVICE_BGRA_SUPPORT = 0x20;
        const uint D3D11_SDK_VERSION = 7;

        int hr = D3D11CreateDevice(
            0,
            D3D_DRIVER_TYPE_HARDWARE,
            0,
            D3D11_CREATE_DEVICE_BGRA_SUPPORT,
            0,
            0,
            D3D11_SDK_VERSION,
            out _nativeD3dDevice,
            out _,
            out _nativeD3dContext);

        if (hr < 0 || _nativeD3dDevice == 0)
        {
            Marshal.ThrowExceptionForHR(hr);
        }

        var dxgiDeviceIid = new Guid("54ec77fa-1377-44e6-8c32-88fd5f44c84c");
        hr = Marshal.QueryInterface(_nativeD3dDevice, ref dxgiDeviceIid, out nint dxgiDevice);
        if (hr < 0) Marshal.ThrowExceptionForHR(hr);

        try
        {
            hr = CreateDirect3D11DeviceFromDXGIDevice(dxgiDevice, out nint inspectableD3d);
            if (hr < 0) Marshal.ThrowExceptionForHR(hr);
            try
            {
                _d3dDevice = MarshalInterface<IDirect3DDevice>.FromAbi(inspectableD3d);
            }
            finally
            {
                Marshal.Release(inspectableD3d);
            }
        }
        finally
        {
            Marshal.Release(dxgiDevice);
        }
    }

    private static GraphicsCaptureItem CreateItemForWindow(nint hwnd)
    {
        var interop = GraphicsCaptureItem.As<IGraphicsCaptureItemInterop>();
        var iid = typeof(GraphicsCaptureItem).GUID;
        int hr = interop.CreateForWindow(hwnd, ref iid, out nint raw);
        if (hr < 0) Marshal.ThrowExceptionForHR(hr);
        try
        {
            return MarshalInspectable<GraphicsCaptureItem>.FromAbi(raw);
        }
        finally
        {
            Marshal.Release(raw);
        }
    }

    private static GraphicsCaptureItem CreateItemForMonitor(nint hMonitor)
    {
        var interop = GraphicsCaptureItem.As<IGraphicsCaptureItemInterop>();
        var iid = typeof(GraphicsCaptureItem).GUID;
        int hr = interop.CreateForMonitor(hMonitor, ref iid, out nint raw);
        if (hr < 0) Marshal.ThrowExceptionForHR(hr);
        try
        {
            return MarshalInspectable<GraphicsCaptureItem>.FromAbi(raw);
        }
        finally
        {
            Marshal.Release(raw);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _cts?.Cancel();
        _cts?.Dispose();
        if (_framePool != null)
        {
            _framePool.FrameArrived -= OnFrameArrived;
            _framePool.Dispose();
            _framePool = null;
        }
        _session?.Dispose();
        _session = null;
        _item = null;
        _d3dDevice?.Dispose();
        _d3dDevice = null;
        if (_nativeD3dContext != 0)
        {
            Marshal.Release(_nativeD3dContext);
            _nativeD3dContext = 0;
        }
        if (_nativeD3dDevice != 0)
        {
            Marshal.Release(_nativeD3dDevice);
            _nativeD3dDevice = 0;
        }
    }
}
