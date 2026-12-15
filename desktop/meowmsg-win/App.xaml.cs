using System;
using System.Runtime.InteropServices;
using System.Threading;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using WinRT;
using MeowMSG.WinUI.Services;

namespace MeowMSG.WinUI;

public partial class App : Application
{
    public static App CurrentApp => (App)Current;
    public static MainWindow? MainWin { get; private set; }

    public MeowApiClient ApiClient { get; } = new();
    public MeowSocketService SocketService { get; } = new();
    public MeowRtcEngine RtcEngine { get; } = new();
    public RpcScanner RpcScanner { get; }
    public TrayService TrayService { get; } = new();

    private static Mutex? _singleInstanceMutex;

    public App()
    {
        InitializeComponent();
        RpcScanner = new RpcScanner(ApiClient);
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        MainWin = new MainWindow();
        TrayService.Initialize(MainWin, RtcEngine, RpcScanner);
        MainWin.Activate();
    }

    public static void ExitCleanly()
    {
        try
        {
            CurrentApp.RpcScanner.Stop();
            CurrentApp.RtcEngine.LeaveRoom();
            _ = CurrentApp.SocketService.DisconnectAsync();
            CurrentApp.TrayService.Dispose();
        }
        catch
        {
            // ignore shutdown cleanup errors
        }
        Environment.Exit(0);
    }

    [STAThread]
    public static void Main(string[] args)
    {
        _singleInstanceMutex = new Mutex(true, "Local\\MeowMSG_WinUI_SingleInstance", out bool createdNew);
        if (!createdNew)
        {
            return;
        }

        ComWrappersSupport.InitializeComWrappers();
        Start((p) =>
        {
            var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(context);
            _ = new App();
        });
    }
}
