using System.Collections.ObjectModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace ADBeam;

/// The "Pair a new phone" card: ViewState.scan, .qr and .code. UI-local: the selected tab, the expander, the
/// typed address. The code boxes' digits live in the model (editPairingCode / editManualCode) and come back
/// filtered in code.draft / code.manualDraft.
public sealed partial class PairingCard : UserControl
{
    Bridge? _bridge;
    ViewState? _state;
    bool _textsShown;
    /// Focus this service's code box once it is selected and shown (row click, Nearby's "Pair…").
    string? _focusService;
    readonly ObservableCollection<ServiceItem> _services = [];

    public PairingCard()
    {
        InitializeComponent();
        ServicesRepeater.ItemsSource = _services;
    }

    internal void Attach(Bridge bridge)
    {
        _bridge = bridge;
        bridge.Changed += Apply;
    }

    void Perform(string action) => _bridge?.Perform(action);

    // MARK: State → controls

    void Apply(ViewState s)
    {
        _state = s;
        if (!_textsShown)
        {
            ShowTexts(s.Texts);
            _textsShown = true;
        }
        if (ScanToggle.IsOn != s.Scan.AlwaysDiscover) ScanToggle.IsOn = s.Scan.AlwaysDiscover;
        ApplyQr(s);
        ApplyCode(s);
    }

    void ShowTexts(Texts t)
    {
        TitleText.Text = t.PairTitle;
        ScanLabel.Text = t.ScanForPhones;
        ToolTipService.SetToolTip(ScanAccessory, t.ScanForPhonesHelp);
        QrTabItem.Text = t.QrTab;
        CodeTabItem.Text = t.CodeTab;

        ShowQrButton.Content = t.ShowQrCode;
        ToolTipService.SetToolTip(ShowQrButton, t.ShowQrCodeHelp);
        CopyPayloadItem.Text = t.CopyPayload;
        PairAnotherButton.Content = t.PairAnother;
        NewCodeLink.Content = t.NewCode;
        QrStopLink.Content = t.StopScanning;
        QrSteps.Show(t.QrSteps);

        CodeSteps.Show(t.CodeSteps);
        ScanningText.Text = t.ScanningForPairing;
        CodeStopLink.Content = t.StopScanning;
        CodeNotScanningText.Text = t.NotScanning;
        CodeScanNowButton.Content = t.ScanNow;
        ToolTipService.SetToolTip(CodeScanNowButton, t.ScanNowHelp);
        ManualExpander.Header = t.ManualPairing;
        ManualAddress.PlaceholderText = t.ManualAddressPlaceholder;
        ManualCode.PlaceholderText = t.CodeShort;
        ManualPair.Content = t.Pair;
        ToolTipService.SetToolTip(ManualPair, t.PairHelp);
    }

    void ApplyQr(ViewState s)
    {
        var qr = s.Qr;
        Qr.Show(qr.Payload);
        Qr.Opacity = qr.Look switch { QrLook.Live => 1, QrLook.Paused => 0.08, _ => 0.15 };
        ShowQrButton.Visibility = Ui.Show(qr.ShowButton);
        QrProgress.IsActive = qr.Badge == Indicator.Progress;
        QrProgress.Visibility = Ui.Show(qr.Badge == Indicator.Progress);
        QrSuccess.Visibility = Ui.Show(qr.Badge == Indicator.Success);
        QrFailure.Visibility = Ui.Show(qr.Badge == Indicator.Failure);
        QrStatus.Line = qr.Status;
        PairAnotherButton.Visibility = Ui.Show(qr.ShowPairAnother);
        NewCodeLink.Visibility = Ui.Show(qr.ShowNewCode);
        QrStopLink.Visibility = Ui.Show(qr.ShowNewCode && s.Scan.CanStop);
    }

    void ApplyCode(ViewState s)
    {
        var code = s.Code;
        EmptyScanning.Visibility = Ui.Show(code.Empty == CodeEmpty.Scanning);
        EmptyRing.IsActive = code.Empty == CodeEmpty.Scanning;
        CodeStopLink.Visibility = Ui.Show(s.Scan.CanStop);
        EmptyNotScanning.Visibility = Ui.Show(code.Empty == CodeEmpty.NotScanning);

        ListSync.Sync(_services, code.Services, x => x.Id, x => new ServiceItem(this, x.Id),
            (item, x) => item.Update(x, code, s.Texts));
        DetachedPhase.Line = code.DetachedPhase;

        ManualCode.MaxLength = code.CodeLength;
        Ui.SyncText(ManualCode, code.ManualDraft);
        UpdateManualPair();
        ManualPhase.Line = code.ManualPhase;

        SyncSelectedCodeBox();
    }

    void UpdateManualPair()
    {
        if (_state is not { } s) return;
        var code = s.Code;
        ManualPair.IsEnabled = code.ManualDraft.Length == code.CodeLength && ManualAddress.Text.Trim().Length > 0 && !code.Busy;
    }

    /// The selected row's box shows code.draft (and gets the focus when asked for). Only the selected row's
    /// entry is visible; it is found in the realized row after a layout pass.
    void SyncSelectedCodeBox()
    {
        if (_state is not { } s) return;
        int index = -1;
        for (int i = 0; i < _services.Count; i++)
            if (_services[i].IsSelected) { index = i; break; }
        // A stale request (the select was ignored) is dropped.
        if (_focusService is not null && (index < 0 || _services[index].Key != _focusService)) _focusService = null;
        if (index < 0 || CodePanel.Visibility != Visibility.Visible) return;

        ServicesRepeater.UpdateLayout();
        if (ServicesRepeater.TryGetElement(index) is not { } row || Ui.FindDescendant<TextBox>(row) is not { } box) return;
        Ui.SyncText(box, s.Code.Draft);
        if (_focusService == _services[index].Key)
        {
            _focusService = null;
            box.Focus(FocusState.Programmatic);
        }
    }

    // MARK: Called by rows and the window

    internal void Select(string serviceId)
    {
        _focusService = serviceId;
        Perform(Actions.SelectPairingService(serviceId));
    }

    internal void PairSelected() => Perform(Actions.PairSelected);

    internal void EditCode(string text)
    {
        if (_state is { } s && text != s.Code.Draft) Perform(Actions.EditPairingCode(text));
    }

    /// Nearby's "Pair…": the Pairing code tab, that phone selected, its code box focused.
    internal void PairWithCode(string serviceId)
    {
        Tabs.SelectedItem = CodeTabItem;
        Select(serviceId);
    }

    // MARK: Control events

    void OnScanToggled(object sender, RoutedEventArgs e)
    {
        if (_state is { } s && ScanToggle.IsOn != s.Scan.AlwaysDiscover) Perform(Actions.SetAlwaysDiscover(ScanToggle.IsOn));
    }

    void OnTabChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs args)
    {
        if (QrPanel is null || CodePanel is null) return; // raised while the XAML loads
        bool code = sender.SelectedItem == CodeTabItem;
        QrPanel.Visibility = Ui.Show(!code);
        CodePanel.Visibility = Ui.Show(code);
        if (code) SyncSelectedCodeBox();
    }

    void OnScanNow(object sender, RoutedEventArgs e) => Perform(Actions.ScanNow);
    void OnStopScanning(object sender, RoutedEventArgs e) => Perform(Actions.StopScanning);
    void OnNewQrCode(object sender, RoutedEventArgs e) => Perform(Actions.NewQrCode);
    void OnCopyPayload(object sender, RoutedEventArgs e) => Perform(Actions.CopyPayload);

    void OnManualAddressChanged(object sender, TextChangedEventArgs e) => UpdateManualPair();

    void OnManualCodeChanging(TextBox sender, TextBoxTextChangingEventArgs args)
    {
        if (_state is { } s && sender.Text != s.Code.ManualDraft) Perform(Actions.EditManualCode(sender.Text));
    }

    void OnManualKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != Windows.System.VirtualKey.Enter) return;
        e.Handled = true;
        if (ManualPair.IsEnabled) PairManually();
    }

    void OnManualPair(object sender, RoutedEventArgs e) => PairManually();

    void PairManually()
    {
        if (_state is { } s) Perform(Actions.PairManually(ManualAddress.Text.Trim(), s.Code.ManualDraft));
    }
}
