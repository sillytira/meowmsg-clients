using System;
using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MeowMSG.WinUI.Capture;
using MeowMSG.WinUI.Models;

namespace MeowMSG.WinUI.Views;

public sealed partial class ShareScreenDialog : ContentDialog
{
    private List<CaptureSourceItem> _apps = new();
    private List<CaptureSourceItem> _displays = new();
    private List<CaptureSourceItem> _cards = new();

    public ScreenShareSelection? ResultSelection { get; private set; }

    public ShareScreenDialog()
    {
        InitializeComponent();
        Loaded += ShareScreenDialog_Loaded;
        PrimaryButtonClick += ShareScreenDialog_PrimaryButtonClick;
    }

    private async void ShareScreenDialog_Loaded(object sender, RoutedEventArgs e)
    {
        _apps = WgcCaptureEngine.EnumerateWindows();
        _displays = WgcCaptureEngine.EnumerateDisplays();
        _cards = await WgcCaptureEngine.EnumerateCaptureCardsAsync();
        RefreshList();
    }

    private void Tab_Checked(object sender, RoutedEventArgs e)
    {
        RefreshList();
    }

    private void RefreshList()
    {
        if (SourceListView == null) return;
        if (TabDisplays?.IsChecked == true)
        {
            SourceListView.ItemsSource = _displays;
        }
        else if (TabCaptureCards?.IsChecked == true)
        {
            SourceListView.ItemsSource = _cards;
        }
        else
        {
            SourceListView.ItemsSource = _apps;
        }

        if (SourceListView.Items.Count > 0)
        {
            SourceListView.SelectedIndex = 0;
        }
    }

    private void ShareScreenDialog_PrimaryButtonClick(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        var selected = SourceListView.SelectedItem as CaptureSourceItem
            ?? (_displays.Count > 0 ? _displays[0] : new CaptureSourceItem { Kind = CaptureSourceKind.Display, Title = "Primary Display" });

        string presetTag = (QualityPresetCombo.SelectedItem as ComboBoxItem)?.Tag?.ToString() ?? "1080p60";
        ResultSelection = new ScreenShareSelection
        {
            Source = selected,
            ShareSystemAudioLoopback = WasapiLoopbackToggle.IsOn,
            UseHardwareNvenc = presetTag != "720p30",
            Preset = presetTag
        };
    }
}
