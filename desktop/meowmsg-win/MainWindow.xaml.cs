using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Threading.Tasks;
using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using MeowMSG.WinUI.Crypto;
using MeowMSG.WinUI.Models;
using MeowMSG.WinUI.Services;
using MeowMSG.WinUI.Views;
using Windows.System;

namespace MeowMSG.WinUI;

public sealed class SidebarEntry
{
    public string Id { get; set; } = string.Empty;
    public string Kind { get; set; } = "channel"; // "channel" | "dm"
    public string ChannelType { get; set; } = "text";
    public string Label { get; set; } = string.Empty;
    public DmThreadSummary? DmThread { get; set; }
}

public sealed class ChatMessageVm
{
    public string AuthorName { get; set; } = string.Empty;
    public string Body { get; set; } = string.Empty;
    public string E2eeStatus { get; set; } = string.Empty;
}

public sealed partial class MainWindow : Window
{
    private readonly ObservableCollection<ServerSummary> _servers = new();
    private readonly ObservableCollection<SidebarEntry> _sidebarItems = new();
    private readonly ObservableCollection<ChatMessageVm> _messages = new();
    private readonly Dictionary<string, DmThreadSummary> _dmMap = new();

    private StoredIdentityBundle? _identity;
    private SidebarEntry? _activeTarget;
    private bool _showingDms = true;

    public MainWindow()
    {
        InitializeComponent();

        // Windows 11 Mica Backdrop + Custom TitleBar with Notification Notch
        if (MicaController.IsSupported())
        {
            SystemBackdrop = new MicaBackdrop { Kind = MicaKind.BaseAlt };
        }
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(TitleBarDragArea);

        AppWindow.Title = "MeowMSG";
        AppWindow.Closing += (_, args) =>
        {
            // Keep background screenshare & Game RPC running in System Tray
            args.Cancel = true;
            AppWindow.Hide();
            App.CurrentApp.TrayService.UpdateTooltip("MeowMSG Background Service • Minimized to Tray");
        };

        ServerRailList.ItemsSource = _servers;
        ChannelList.ItemsSource = _sidebarItems;
        MessagesList.ItemsSource = _messages;

        BindEvents();
        _ = TryRestoreSessionAsync();
    }

    public void RestoreFromTray()
    {
        AppWindow.Show();
        Activate();
    }

    private void BindEvents()
    {
        var socket = App.CurrentApp.SocketService;
        var rtc = App.CurrentApp.RtcEngine;
        var rpc = App.CurrentApp.RpcScanner;

        rtc.BindSocket(socket);

        socket.MessageReceived += msg => DispatcherQueue.TryEnqueue(() => OnSocketMessage(msg));
        socket.MentionReceived += (title, body, channelId) => DispatcherQueue.TryEnqueue(() =>
        {
            NotificationNotch.ShowNotification(new NotchNotification
            {
                Kind = NotchKind.Mention,
                Title = $"{title} mentioned you",
                Body = body,
                TargetKind = "channel",
                TargetId = channelId
            });
        });

        socket.IncomingCall += (dmId, callerId, callerName, withVideo) => DispatcherQueue.TryEnqueue(() =>
        {
            NotificationNotch.ShowNotification(new NotchNotification
            {
                Kind = NotchKind.IncomingCall,
                Title = $"Incoming {(withVideo ? "Video " : "")}Call • {callerName}",
                Body = "Encrypted peer-to-peer WebRTC voice/video stage",
                TargetKind = "dm",
                TargetId = dmId,
                TargetRoomId = $"dm:{dmId}",
                CallerUserId = callerId,
                WithVideo = withVideo
            });
        });

        rtc.StateChanged += () => DispatcherQueue.TryEnqueue(RefreshVoiceUi);
        rtc.ScreenFrameCaptured += (title, w, h) => DispatcherQueue.TryEnqueue(() =>
        {
            ScreenShareStageTitle.Text = $"LIVE: {title} • {rtc.ActivePresetLabel}";
            ScreenShareStageMeta.Text = $"Capturing {w}×{h} via Windows.Graphics.Capture + WASAPI Loopback";
        });

        rpc.ActivityChanged += act => DispatcherQueue.TryEnqueue(() =>
        {
            RpcStatusText.Text = act != null
                ? $"Playing {act.GameName}"
                : "Scanning local processes...";
        });

        NotificationNotch.JoinRequested += async notif =>
        {
            if (!string.IsNullOrEmpty(notif.CallerUserId) && !string.IsNullOrEmpty(notif.TargetId))
            {
                await socket.AcceptCallAsync(notif.CallerUserId, notif.TargetId);
                await rtc.JoinRoomAsync($"dm:{notif.TargetId}", "dm", notif.TargetId, notif.Title);
            }
        };

        NotificationNotch.QuickReplySubmitted += async (notif, replyText) =>
        {
            if (notif.TargetKind == "dm" && !string.IsNullOrEmpty(notif.TargetId))
            {
                await SendDmWithOptionalE2eeAsync(notif.TargetId, replyText);
            }
            else if (notif.TargetKind == "channel" && !string.IsNullOrEmpty(notif.TargetId))
            {
                await App.CurrentApp.ApiClient.SendChannelMessageAsync(notif.TargetId, replyText);
            }
        };
    }

    private async Task TryRestoreSessionAsync()
    {
        var api = App.CurrentApp.ApiClient;
        if (string.IsNullOrEmpty(api.SessionToken)) return;

        var me = await api.FetchMeAsync();
        if (me != null)
        {
            await EnterAuthenticatedShellAsync(me);
        }
    }

    private async void SignInButton_Click(object sender, RoutedEventArgs e)
    {
        AuthErrorText.Visibility = Visibility.Collapsed;
        SignInButton.IsEnabled = false;
        try
        {
            var res = await App.CurrentApp.ApiClient.LoginAsync(
                IdentifierBox.Text,
                PasswordBox.Password,
                TotpBox.Visibility == Visibility.Visible ? TotpBox.Text : null);

            if (res.Requires2fa)
            {
                TotpBox.Visibility = Visibility.Visible;
                AuthErrorText.Text = res.Error ?? "Enter your 6-digit 2FA code.";
                AuthErrorText.Visibility = Visibility.Visible;
                return;
            }

            if (!res.Ok || res.User == null)
            {
                AuthErrorText.Text = res.Error ?? "Sign-in failed.";
                AuthErrorText.Visibility = Visibility.Visible;
                return;
            }

            await EnterAuthenticatedShellAsync(res.User);
        }
        finally
        {
            SignInButton.IsEnabled = true;
        }
    }

    private async Task EnterAuthenticatedShellAsync(AuthUser me)
    {
        AuthOverlay.Visibility = Visibility.Collapsed;
        ShellGrid.Visibility = Visibility.Visible;

        string? serverVault = me.E2eeAccountVault ?? await App.CurrentApp.ApiClient.FetchE2eeBackupAsync();
        var (syncedIdentity, vaultToUpload) = MeowE2EE.SyncOrEnsureIdentity(me.Id, serverVault, me.E2eeKeyFingerprint);
        _identity = syncedIdentity;
        if (vaultToUpload != null || me.E2eeKeyFingerprint != _identity.Fingerprint)
        {
            await App.CurrentApp.ApiClient.PublishE2eeKeysAsync(
                _identity.EcdhPublicSpkiB64,
                _identity.EcdsaPublicSpkiB64,
                _identity.Fingerprint,
                vaultToUpload);
        }

        var iceServers = await App.CurrentApp.ApiClient.FetchIceServersAsync();
        App.CurrentApp.RtcEngine.SetIceServers(iceServers);

        if (!string.IsNullOrEmpty(App.CurrentApp.ApiClient.SessionToken))
        {
            await App.CurrentApp.SocketService.ConnectAsync(App.CurrentApp.ApiClient.SessionToken);
        }

        App.CurrentApp.RpcScanner.Start();
        await LoadServersAndDmsAsync();
    }

    private async Task LoadServersAndDmsAsync()
    {
        var api = App.CurrentApp.ApiClient;
        var servers = await api.FetchServersAsync();
        _servers.Clear();
        foreach (var s in servers) _servers.Add(s);

        var dms = await api.FetchDmsAsync();
        _dmMap.Clear();
        foreach (var d in dms) _dmMap[d.Id] = d;

        if (_showingDms)
        {
            ShowDmList();
        }
    }

    private void SelectDmsTab_Click(object sender, RoutedEventArgs e)
    {
        _showingDms = true;
        ServerRailList.SelectedItem = null;
        ShowDmList();
    }

    private void ShowDmList()
    {
        SidebarTitleText.Text = "Direct Messages";
        _sidebarItems.Clear();
        foreach (var dm in _dmMap.Values)
        {
            _sidebarItems.Add(new SidebarEntry
            {
                Id = dm.Id,
                Kind = "dm",
                Label = $"@ {dm.Name}",
                DmThread = dm
            });
        }
        if (_sidebarItems.Count > 0)
        {
            ChannelList.SelectedIndex = 0;
        }
    }

    private async void ServerRailList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (ServerRailList.SelectedItem is not ServerSummary srv) return;
        _showingDms = false;
        SidebarTitleText.Text = srv.Name;

        var detail = await App.CurrentApp.ApiClient.FetchServerDetailAsync(srv.Id);
        _sidebarItems.Clear();
        if (detail != null)
        {
            foreach (var ch in detail.Channels)
            {
                string prefix = ch.Type == "voice" ? "🔊 " : "# ";
                _sidebarItems.Add(new SidebarEntry
                {
                    Id = ch.Id,
                    Kind = "channel",
                    ChannelType = ch.Type,
                    Label = prefix + ch.Name
                });
            }
        }
        if (_sidebarItems.Count > 0) ChannelList.SelectedIndex = 0;
    }

    private async void ChannelList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (ChannelList.SelectedItem is not SidebarEntry entry) return;
        _activeTarget = entry;
        ActiveHeaderText.Text = entry.Label;
        E2eeBadge.Visibility = entry.Kind == "dm" ? Visibility.Visible : Visibility.Collapsed;

        await App.CurrentApp.SocketService.JoinRoomAsync(entry.Kind, entry.Id);
        await LoadActiveMessagesAsync();
    }

    private async Task LoadActiveMessagesAsync()
    {
        if (_activeTarget == null) return;
        var api = App.CurrentApp.ApiClient;
        List<MessageRecord> msgs = _activeTarget.Kind == "dm"
            ? await api.FetchDmMessagesAsync(_activeTarget.Id)
            : await api.FetchChannelMessagesAsync(_activeTarget.Id);

        _messages.Clear();
        foreach (var m in msgs)
        {
            _messages.Add(ToViewModel(m));
        }
    }

    private ChatMessageVm ToViewModel(MessageRecord msg)
    {
        string body = msg.Content;
        string e2eeTag = string.Empty;

        if (msg.IsEncrypted && !string.IsNullOrEmpty(msg.Ciphertext) && !string.IsNullOrEmpty(msg.Iv)
            && !string.IsNullOrEmpty(msg.DmThreadId) && _identity != null
            && _dmMap.TryGetValue(msg.DmThreadId, out var dm) && dm.Peer?.E2eePublicKey != null)
        {
            try
            {
                var (pt, sigOk) = MeowE2EE.DecryptDirectMessage(
                    _identity,
                    dm.Peer.E2eePublicKey,
                    msg.DmThreadId,
                    msg.Ciphertext,
                    msg.Iv,
                    msg.Signature,
                    msg.Author?.E2eeSigningPublicKey ?? dm.Peer.E2eeSigningPublicKey);
                body = pt;
                e2eeTag = sigOk ? "E2EE Verified" : "E2EE";
            }
            catch
            {
                body = "[Encrypted message — key mismatch]";
                e2eeTag = "E2EE Locked";
            }
        }

        return new ChatMessageVm
        {
            AuthorName = msg.Author?.DisplayName ?? "User",
            Body = body,
            E2eeStatus = e2eeTag
        };
    }

    private void OnSocketMessage(MessageRecord msg)
    {
        string? myId = App.CurrentApp.ApiClient.CurrentUser?.Id;
        bool matchesActive = _activeTarget != null &&
            ((_activeTarget.Kind == "dm" && msg.DmThreadId == _activeTarget.Id) ||
             (_activeTarget.Kind == "channel" && msg.ChannelId == _activeTarget.Id));

        var vm = ToViewModel(msg);
        if (matchesActive)
        {
            _messages.Add(vm);
        }
        else if (msg.AuthorId != myId && !string.IsNullOrEmpty(msg.DmThreadId))
        {
            NotificationNotch.ShowNotification(new NotchNotification
            {
                Kind = NotchKind.DirectMessage,
                Title = vm.AuthorName,
                Body = vm.Body,
                TargetKind = "dm",
                TargetId = msg.DmThreadId
            });
        }
    }

    private async void SendMessageBtn_Click(object sender, RoutedEventArgs e) => await SendCurrentInputAsync();

    private async void MessageInputBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter)
        {
            await SendCurrentInputAsync();
            e.Handled = true;
        }
    }

    private async Task SendCurrentInputAsync()
    {
        if (_activeTarget == null) return;
        string text = MessageInputBox.Text.Trim();
        if (string.IsNullOrEmpty(text)) return;
        MessageInputBox.Text = string.Empty;

        if (_activeTarget.Kind == "dm")
        {
            await SendDmWithOptionalE2eeAsync(_activeTarget.Id, text);
        }
        else
        {
            await App.CurrentApp.ApiClient.SendChannelMessageAsync(_activeTarget.Id, text);
        }
    }

    private async Task SendDmWithOptionalE2eeAsync(string dmId, string plaintext)
    {
        if (_identity != null && _dmMap.TryGetValue(dmId, out var dm) && !dm.IsGroup && dm.Peer?.E2eePublicKey != null)
        {
            var env = MeowE2EE.EncryptDirectMessage(_identity, dm.Peer.E2eePublicKey, dmId, plaintext);
            await App.CurrentApp.ApiClient.SendDmMessageAsync(
                dmId,
                "",
                isEncrypted: true,
                env.Ciphertext,
                env.Iv,
                env.Signature,
                env.SenderKeyFingerprint);
        }
        else
        {
            await App.CurrentApp.ApiClient.SendDmMessageAsync(dmId, plaintext);
        }
    }

    private async void JoinVoiceStageBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_activeTarget == null) return;
        string roomId = $"{_activeTarget.Kind}:{_activeTarget.Id}";
        await App.CurrentApp.RtcEngine.JoinRoomAsync(roomId, _activeTarget.Kind, _activeTarget.Id, _activeTarget.Label);
    }

    private void LeaveVoiceBtn_Click(object sender, RoutedEventArgs e) => App.CurrentApp.RtcEngine.LeaveRoom();
    private void MuteBtn_Click(object sender, RoutedEventArgs e) => App.CurrentApp.RtcEngine.SetMuted(!App.CurrentApp.RtcEngine.Muted);
    private void DeafenBtn_Click(object sender, RoutedEventArgs e) => App.CurrentApp.RtcEngine.SetDeafened(!App.CurrentApp.RtcEngine.Deafened);
    private void StopShareBtn_Click(object sender, RoutedEventArgs e) => App.CurrentApp.RtcEngine.StopScreenShare();

    private async void ShareScreenBtn_Click(object sender, RoutedEventArgs e)
    {
        var dlg = new ShareScreenDialog { XamlRoot = Content.XamlRoot };
        if (await dlg.ShowAsync() == ContentDialogResult.Primary && dlg.ResultSelection != null)
        {
            if (string.IsNullOrEmpty(App.CurrentApp.RtcEngine.ActiveRoomId) && _activeTarget != null)
            {
                string roomId = $"{_activeTarget.Kind}:{_activeTarget.Id}";
                await App.CurrentApp.RtcEngine.JoinRoomAsync(roomId, _activeTarget.Kind, _activeTarget.Id, _activeTarget.Label);
            }
            await App.CurrentApp.RtcEngine.StartScreenShareAsync(dlg.ResultSelection);
        }
    }

    private void RefreshVoiceUi()
    {
        var rtc = App.CurrentApp.RtcEngine;
        bool inVoice = !string.IsNullOrEmpty(rtc.ActiveRoomId);
        VoiceStatusText.Text = inVoice ? $"Connected: {rtc.ActiveRoomLabel}" : "Voice Disconnected";
        LeaveVoiceBtn.Visibility = inVoice ? Visibility.Visible : Visibility.Collapsed;
        MuteBtn.Content = rtc.Muted ? "Unmute" : "Mic";
        DeafenBtn.Content = rtc.Deafened ? "Undeaf" : "Deaf";
        ScreenShareStageBanner.Visibility = rtc.ScreenSharing ? Visibility.Visible : Visibility.Collapsed;

        if (rtc.ScreenSharing)
        {
            NotificationNotch.SetIdleStatus($"Live Share • {rtc.ActivePresetLabel}", "LIVE", isLive: true);
        }
        else if (inVoice)
        {
            NotificationNotch.SetIdleStatus($"Voice • {rtc.ActiveRoomLabel}", "RTC", isLive: false);
        }
        else
        {
            NotificationNotch.SetIdleStatus("MeowMSG • E2EE Connected", "P-256", isLive: false);
        }
    }
}
