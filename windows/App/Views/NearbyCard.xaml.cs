using System.Collections.ObjectModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ADBeam;

/// The "Nearby" card: ViewState.nearby, synced by id. "Pair…" hands over to the pairing card's code tab.
public sealed partial class NearbyCard : UserControl
{
    Bridge? _bridge;
    PairingCard? _pairing;
    readonly ObservableCollection<NearbyItem> _phones = [];

    public NearbyCard()
    {
        InitializeComponent();
        NearbyRepeater.ItemsSource = _phones;
    }

    internal void Attach(Bridge bridge, PairingCard pairing)
    {
        _bridge = bridge;
        _pairing = pairing;
        bridge.Changed += Apply;
    }

    void Apply(ViewState s)
    {
        var t = s.Texts;
        var nearby = s.Nearby;
        TitleText.Text = t.NearbyTitle;
        NotScanningText.Text = t.NotScanning;
        ScanNowButton.Content = t.ScanNow;
        ToolTipService.SetToolTip(ScanNowButton, t.ScanNowHelp);
        NoNearbyText.Text = t.NoNearby;

        bool empty = nearby.Phones.Count == 0;
        CountPill.Visibility = Ui.Show(!empty);
        CountText.Text = nearby.Phones.Count.ToString();
        NotScanning.Visibility = Ui.Show(!nearby.Scanning);
        NoNearbyText.Visibility = Ui.Show(nearby.Scanning && empty);
        NearbyScroll.Visibility = Ui.Show(nearby.Scanning && !empty);

        ListSync.Sync(_phones, nearby.Phones, p => p.Id, p => new NearbyItem(this, p.Id), (item, p) => item.Update(p));
    }

    internal void Act(NearbyItem item)
    {
        if (item.Kind == NearbyKind.WaitingToPair && item.PairingServiceId is { } serviceId)
            _pairing?.PairWithCode(serviceId);
        else
            _bridge?.Perform(Actions.Connect(item.Key));
    }

    void OnScanNow(object sender, RoutedEventArgs e) => _bridge?.Perform(Actions.ScanNow);
}
