using System;
using System.IO;
using System.Runtime.InteropServices;

namespace MeowMSG.WinUI.Services;

/// <summary>
/// Win32 Shell_NotifyIconW system tray service so closing the WinUI window keeps MeowMSG active
/// in the background for Screen Share, Voice Calls, and Game RPC.
/// </summary>
public sealed class TrayService : IDisposable
{
    private const int WM_USER = 0x0400;
    private const int WM_TRAYICON = WM_USER + 42;
    private const int WM_COMMAND = 0x0111;
    private const int WM_LBUTTONDBLCLK = 0x0203;
    private const int WM_RBUTTONUP = 0x0205;

    private const int NIM_ADD = 0x00000000;
    private const int NIM_MODIFY = 0x00000001;
    private const int NIM_DELETE = 0x00000002;
    private const int NIF_MESSAGE = 0x00000001;
    private const int NIF_ICON = 0x00000002;
    private const int NIF_TIP = 0x00000004;

    private const int CMD_OPEN = 1001;
    private const int CMD_TOGGLE_MUTE = 1002;
    private const int CMD_STOP_SHARE = 1003;
    private const int CMD_TOGGLE_RPC = 1004;
    private const int CMD_QUIT = 1005;

    private MainWindow? _window;
    private MeowRtcEngine? _rtc;
    private RpcScanner? _rpc;
    private nint _msgHwnd;
    private nint _hIcon;
    private WndProcDelegate? _wndProc;
    private bool _disposed;

    private delegate nint WndProcDelegate(nint hwnd, uint msg, nint wParam, nint lParam);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NOTIFYICONDATA
    {
        public uint cbSize;
        public nint hWnd;
        public uint uID;
        public uint uFlags;
        public uint uCallbackMessage;
        public nint hIcon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
        public string szTip;
        public uint dwState;
        public uint dwStateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)]
        public string szInfo;
        public uint uTimeoutOrVersion;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
        public string szInfoTitle;
        public uint dwInfoFlags;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct WNDCLASSEX
    {
        public uint cbSize;
        public uint style;
        public nint lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public nint hInstance;
        public nint hIcon;
        public nint hCursor;
        public nint hbrBackground;
        public string? lpszMenuName;
        public string lpszClassName;
        public nint hIconSm;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern ushort RegisterClassExW(ref WNDCLASSEX lpwcx);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern nint CreateWindowExW(
        uint dwExStyle, string lpClassName, string lpWindowName, uint dwStyle,
        int x, int y, int nWidth, int nHeight, nint hWndParent, nint hMenu, nint hInstance, nint lpParam);

    [DllImport("user32.dll")]
    private static extern nint DefWindowProcW(nint hWnd, uint msg, nint wParam, nint lParam);

    [DllImport("user32.dll")]
    private static extern bool DestroyWindow(nint hWnd);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(nint hWnd);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    [DllImport("user32.dll")]
    private static extern nint CreatePopupMenu();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool AppendMenuW(nint hMenu, uint uFlags, nuint uIDNewItem, string lpNewItem);

    [DllImport("user32.dll")]
    private static extern bool TrackPopupMenuEx(nint hMenu, uint uFlags, int x, int y, nint hwnd, nint lptpm);

    [DllImport("user32.dll")]
    private static extern bool DestroyMenu(nint hMenu);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern nint LoadImageW(nint hInst, string name, uint type, int cx, int cy, uint fuLoad);

    [DllImport("user32.dll")]
    private static extern nint LoadIconW(nint hInstance, nint lpIconName);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern bool Shell_NotifyIconW(uint dwMessage, ref NOTIFYICONDATA lpData);

    public void Initialize(MainWindow window, MeowRtcEngine rtc, RpcScanner rpc)
    {
        _window = window;
        _rtc = rtc;
        _rpc = rpc;

        _wndProc = WndProc;
        string className = "MeowMSG_TrayHost_" + Environment.ProcessId;
        var wc = new WNDCLASSEX
        {
            cbSize = (uint)Marshal.SizeOf<WNDCLASSEX>(),
            lpfnWndProc = Marshal.GetFunctionPointerForDelegate(_wndProc),
            lpszClassName = className
        };
        RegisterClassExW(ref wc);

        _msgHwnd = CreateWindowExW(0, className, "MeowMSG Tray Host", 0, 0, 0, 0, 0, -3 /* HWND_MESSAGE */, 0, 0, 0);

        string icoPath = Path.Combine(AppContext.BaseDirectory, "Assets", "meowmsg.ico");
        _hIcon = File.Exists(icoPath)
            ? LoadImageW(0, icoPath, 1 /* IMAGE_ICON */, 16, 16, 0x10 /* LR_LOADFROMFILE */)
            : LoadIconW(0, 32512 /* IDI_APPLICATION */);

        var nid = CreateNotifyData("MeowMSG Background Service • Screenshare & Game RPC Active");
        Shell_NotifyIconW(NIM_ADD, ref nid);
    }

    public void UpdateTooltip(string tip)
    {
        if (_msgHwnd == 0) return;
        var nid = CreateNotifyData(tip);
        nid.uFlags = NIF_TIP;
        Shell_NotifyIconW(NIM_MODIFY, ref nid);
    }

    private NOTIFYICONDATA CreateNotifyData(string tip) => new()
    {
        cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATA>(),
        hWnd = _msgHwnd,
        uID = 1,
        uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP,
        uCallbackMessage = WM_TRAYICON,
        hIcon = _hIcon,
        szTip = tip.Length > 127 ? tip[..127] : tip
    };

    private nint WndProc(nint hwnd, uint msg, nint wParam, nint lParam)
    {
        if (msg == WM_TRAYICON)
        {
            int ev = (int)(lParam & 0xFFFF);
            if (ev == WM_LBUTTONDBLCLK)
            {
                _window?.DispatcherQueue.TryEnqueue(() => _window.RestoreFromTray());
            }
            else if (ev == WM_RBUTTONUP)
            {
                ShowContextMenu();
            }
            return 0;
        }
        if (msg == WM_COMMAND)
        {
            int cmd = (int)(wParam & 0xFFFF);
            switch (cmd)
            {
                case CMD_OPEN:
                    _window?.DispatcherQueue.TryEnqueue(() => _window.RestoreFromTray());
                    break;
                case CMD_TOGGLE_MUTE:
                    _rtc?.SetMuted(!_rtc.Muted);
                    break;
                case CMD_STOP_SHARE:
                    _rtc?.StopScreenShare();
                    break;
                case CMD_TOGGLE_RPC:
                    if (_rpc != null) _rpc.Enabled = !_rpc.Enabled;
                    break;
                case CMD_QUIT:
                    App.ExitCleanly();
                    break;
            }
            return 0;
        }
        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }

    private void ShowContextMenu()
    {
        nint menu = CreatePopupMenu();
        if (menu == 0) return;
        try
        {
            AppendMenuW(menu, 0, CMD_OPEN, "Open MeowMSG");
            AppendMenuW(menu, 0x0800 /* MF_SEPARATOR */, 0, "");
            AppendMenuW(menu, 0, CMD_TOGGLE_MUTE, _rtc?.Muted == true ? "Unmute Microphone" : "Mute Microphone");
            if (_rtc?.ScreenSharing == true)
            {
                AppendMenuW(menu, 0, CMD_STOP_SHARE, "Stop Screen Share");
            }
            string rpcLabel = _rpc?.CurrentActivity != null
                ? $"Game RPC: {_rpc.CurrentActivity.GameName}"
                : _rpc?.Enabled == true
                    ? "Game RPC: Active (Click to Pause)"
                    : "Game RPC: Paused (Click to Resume)";
            AppendMenuW(menu, 0, CMD_TOGGLE_RPC, rpcLabel);
            AppendMenuW(menu, 0x0800 /* MF_SEPARATOR */, 0, "");
            AppendMenuW(menu, 0, CMD_QUIT, "Quit MeowMSG");

            GetCursorPos(out var pt);
            SetForegroundWindow(_msgHwnd);
            TrackPopupMenuEx(menu, 0x0100 /* TPM_RIGHTBUTTON */, pt.X, pt.Y, _msgHwnd, 0);
        }
        finally
        {
            DestroyMenu(menu);
        }
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        if (_msgHwnd != 0)
        {
            var nid = CreateNotifyData("");
            Shell_NotifyIconW(NIM_DELETE, ref nid);
            DestroyWindow(_msgHwnd);
            _msgHwnd = 0;
        }
    }
}
