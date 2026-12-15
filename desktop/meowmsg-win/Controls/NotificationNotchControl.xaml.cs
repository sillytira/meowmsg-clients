using System;
using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using MeowMSG.WinUI.Models;
using Windows.System;
using Windows.UI;

namespace MeowMSG.WinUI.Controls;

public sealed partial class NotificationNotchControl : UserControl
{
    private NotchNotification? _current;
    private DispatcherTimer? _autoCollapseTimer;

    public event Action<NotchNotification>? JoinRequested;
    public event Action<NotchNotification, string>? QuickReplySubmitted;

    public NotificationNotchControl()
    {
        InitializeComponent();
        Loaded += (_, _) =>
        {
            var visual = ElementCompositionPreview.GetElementVisual(NotchShell);
            visual.CenterPoint = new Vector3(140, 0, 0);
        };
    }

    public void SetIdleStatus(string text, string badge, bool isLive = false)
    {
        if (_current != null && _current.Kind != NotchKind.Idle && _current.Kind != NotchKind.ScreenShareLive)
            return;

        CompactLabel.Text = text;
        CompactBadge.Text = badge;
        StatusDot.Fill = new SolidColorBrush(isLive
            ? Color.FromArgb(255, 255, 176, 103)
            : Color.FromArgb(255, 52, 211, 153));
    }

    public void ShowNotification(NotchNotification notification)
    {
        _current = notification;
        _autoCollapseTimer?.Stop();

        CompactLabel.Text = notification.Title;
        NotchBodyText.Text = notification.Body;
        CompactBadge.Text = notification.Kind switch
        {
            NotchKind.IncomingCall => "CALL",
            NotchKind.Mention => "@MENTION",
            NotchKind.DirectMessage => "DM • E2EE",
            NotchKind.ScreenShareLive => "LIVE",
            _ => "P-256"
        };

        StatusDot.Fill = new SolidColorBrush(notification.Kind switch
        {
            NotchKind.IncomingCall => Color.FromArgb(255, 52, 211, 153),
            NotchKind.Mention => Color.FromArgb(255, 255, 176, 103),
            _ => Color.FromArgb(255, 255, 176, 103)
        });

        ExpandedPanel.Visibility = Visibility.Visible;
        ReplyBoxRow.Visibility = Visibility.Collapsed;
        JoinBtn.Visibility = notification.Kind == NotchKind.IncomingCall ? Visibility.Visible : Visibility.Collapsed;
        ReplyToggleBtn.Visibility = (notification.Kind == NotchKind.DirectMessage || notification.Kind == NotchKind.Mention)
            ? Visibility.Visible
            : Visibility.Collapsed;

        AnimateSpring(new Vector3(1.04f, 1.04f, 1f), new Vector3(1f, 1f, 1f));

        if (notification.Kind != NotchKind.IncomingCall)
        {
            _autoCollapseTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
            _autoCollapseTimer.Tick += (_, _) =>
            {
                _autoCollapseTimer?.Stop();
                if (ReplyBoxRow.Visibility != Visibility.Visible)
                {
                    Collapse();
                }
            };
            _autoCollapseTimer.Start();
        }
    }

    public void Collapse()
    {
        _autoCollapseTimer?.Stop();
        _current = null;
        ExpandedPanel.Visibility = Visibility.Collapsed;
        ReplyBoxRow.Visibility = Visibility.Collapsed;
        QuickReplyBox.Text = string.Empty;
        CompactLabel.Text = "MeowMSG • E2EE Connected";
        CompactBadge.Text = "P-256";
        StatusDot.Fill = new SolidColorBrush(Color.FromArgb(255, 52, 211, 153));
        AnimateSpring(new Vector3(0.96f, 0.96f, 1f), new Vector3(1f, 1f, 1f));
    }

    private void AnimateSpring(Vector3 initialScale, Vector3 targetScale)
    {
        try
        {
            var visual = ElementCompositionPreview.GetElementVisual(NotchShell);
            var compositor = visual.Compositor;
            visual.CenterPoint = new Vector3((float)NotchShell.ActualWidth / 2f, 0f, 0f);
            visual.Scale = initialScale;

            var spring = compositor.CreateSpringVector3Animation();
            spring.FinalValue = targetScale;
            spring.DampingRatio = 0.62f;
            spring.Period = TimeSpan.FromMilliseconds(55);
            visual.StartAnimation(nameof(visual.Scale), spring);
        }
        catch
        {
            // ignore visual animation if unmounted
        }
    }

    private void JoinBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_current != null) JoinRequested?.Invoke(_current);
        Collapse();
    }

    private void ReplyToggleBtn_Click(object sender, RoutedEventArgs e)
    {
        _autoCollapseTimer?.Stop();
        ReplyBoxRow.Visibility = ReplyBoxRow.Visibility == Visibility.Visible
            ? Visibility.Collapsed
            : Visibility.Visible;
        if (ReplyBoxRow.Visibility == Visibility.Visible)
        {
            QuickReplyBox.Focus(FocusState.Programmatic);
        }
    }

    private void SendReply_Click(object sender, RoutedEventArgs e) => SubmitQuickReply();

    private void QuickReplyBox_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Enter)
        {
            SubmitQuickReply();
            e.Handled = true;
        }
    }

    private void SubmitQuickReply()
    {
        string text = QuickReplyBox.Text.Trim();
        if (string.IsNullOrEmpty(text) || _current == null) return;
        QuickReplySubmitted?.Invoke(_current, text);
        Collapse();
    }

    private void DismissBtn_Click(object sender, RoutedEventArgs e) => Collapse();
}
