using System.Collections.ObjectModel;
using Microsoft.UI.Xaml.Controls;

namespace ADBeam;

/// The "Connected" card: ViewState.phones, synced by id.
public sealed partial class ConnectedCard : UserControl
{
    Bridge? _bridge;
    readonly ObservableCollection<PhoneItem> _phones = [];

    public ConnectedCard()
    {
        InitializeComponent();
        PhonesRepeater.ItemsSource = _phones;
    }

    internal void Attach(Bridge bridge)
    {
        _bridge = bridge;
        bridge.Changed += Apply;
    }

    void Apply(ViewState s)
    {
        var t = s.Texts;
        TitleText.Text = t.ConnectedTitle;
        NoPhonesTitle.Text = t.NoPhones;
        NoPhonesHint.Text = t.NoPhonesHint;

        bool empty = s.Phones.Count == 0;
        CountPill.Visibility = Ui.Show(!empty);
        CountText.Text = s.Phones.Count.ToString();
        NoPhones.Visibility = Ui.Show(empty);
        PhonesScroll.Visibility = Ui.Show(!empty);

        ListSync.Sync(_phones, s.Phones, p => p.Id, p => new PhoneItem(_bridge!, p.Id), (item, p) => item.Update(p, t));
    }
}
