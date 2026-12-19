using System.Collections.ObjectModel;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace ADBeam;

// The rows of the three lists, kept by id across snapshots (ListSync) so their elements, focus and typed text
// survive polls. Properties only change when the snapshot does; x:Bind OneWay picks the changes up.

/// A line of text without identity (a phone's problems).
public sealed partial class LineItem(string text)
{
    public string Text { get; } = text;
}

/// A row of the pairing-code list (ViewState.code.services); the selected one shows the code entry.
public sealed partial class ServiceItem : Observable, IKeyed
{
    readonly PairingCard _owner;

    internal ServiceItem(PairingCard owner, string id)
    {
        _owner = owner;
        Key = id;
    }

    public string Key { get; }

    string _name = "", _address = "", _placeholder = "", _pairText = "", _pairHelp = "";
    bool _isSelected, _canPair;
    int _codeLength = 6;
    PhaseLine? _phase;

    public string Name { get => _name; private set => Set(ref _name, value); }
    public string Address { get => _address; private set => Set(ref _address, value); }
    public bool IsSelected { get => _isSelected; private set => Set(ref _isSelected, value); }
    public bool CanPair { get => _canPair; private set => Set(ref _canPair, value); }
    public int CodeLength { get => _codeLength; private set => Set(ref _codeLength, value); }
    public PhaseLine? Phase { get => _phase; private set => Set(ref _phase, value); }
    public string Placeholder { get => _placeholder; private set => Set(ref _placeholder, value); }
    public string PairText { get => _pairText; private set => Set(ref _pairText, value); }
    public string PairHelp { get => _pairHelp; private set => Set(ref _pairHelp, value); }

    internal void Update(CodeService service, CodeState code, Texts texts)
    {
        Name = service.Name;
        Address = service.Address;
        IsSelected = service.Selected;
        CodeLength = code.CodeLength;
        CanPair = service.Selected && code.Draft.Length == code.CodeLength && !code.Busy;
        Phase = service.Selected ? code.SelectedPhase : null;
        Placeholder = texts.CodePlaceholder;
        PairText = texts.Pair;
        PairHelp = texts.PairHelp;
    }

    public void Select() => _owner.Select(Key);

    public void Pair()
    {
        if (CanPair) _owner.PairSelected();
    }

    public void OnCodeChanging(TextBox sender, TextBoxTextChangingEventArgs args)
    {
        if (IsSelected) _owner.EditCode(sender.Text);
    }

    public void OnCodeKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != Windows.System.VirtualKey.Enter) return;
        e.Handled = true;
        Pair();
    }
}

/// A chip in a phone's Connection(s) row.
public sealed partial class TransportItem : Observable, IKeyed
{
    internal TransportItem(string serial) => Key = serial;

    public string Key { get; }
    public string Serial => Key;

    string _label = "", _glyph = ADBeam.Glyph.Usb;
    bool _online = true;

    public string Label { get => _label; private set => Set(ref _label, value); }
    public string Glyph { get => _glyph; private set => Set(ref _glyph, value); }
    public bool Online { get => _online; private set => Set(ref _online, value); }

    internal void Update(TransportState t)
    {
        Label = t.Label;
        Glyph = t.Link == Link.Usb ? ADBeam.Glyph.Usb : ADBeam.Glyph.Wifi;
        Online = t.Online;
    }
}

/// A connected phone (ViewState.phones[]).
public sealed partial class PhoneItem : Observable, IKeyed
{
    readonly Bridge _bridge;

    internal PhoneItem(Bridge bridge, string id)
    {
        _bridge = bridge;
        Key = id;
    }

    public string Key { get; }
    public ObservableCollection<TransportItem> Transports { get; } = [];
    public ObservableCollection<LineItem> Problems { get; } = [];

    string _name = "", _statusText = "", _disconnectTitle = "", _disconnectHelp = "", _systemText = "",
        _batteryText = "", _batteryGlyph = "", _serial = "", _connectionsLabel = "", _systemLabel = "",
        _batteryLabel = "", _serialLabel = "", _readingDetailsText = "";
    bool _online, _healthy, _hasDisconnect, _hasSystem, _hasBattery, _hasSerial, _readingDetails;
    BatteryState _batteryState;

    public string Name { get => _name; private set => Set(ref _name, value); }
    public bool Online { get => _online; private set => Set(ref _online, value); }
    public string StatusText { get => _statusText; private set => Set(ref _statusText, value); }
    public bool Healthy { get => _healthy; private set => Set(ref _healthy, value); }
    public bool HasDisconnect { get => _hasDisconnect; private set => Set(ref _hasDisconnect, value); }
    public string DisconnectTitle { get => _disconnectTitle; private set => Set(ref _disconnectTitle, value); }
    public string DisconnectHelp { get => _disconnectHelp; private set => Set(ref _disconnectHelp, value); }
    public bool HasSystem { get => _hasSystem; private set => Set(ref _hasSystem, value); }
    public string SystemText { get => _systemText; private set => Set(ref _systemText, value); }
    public bool HasBattery { get => _hasBattery; private set => Set(ref _hasBattery, value); }
    public string BatteryText { get => _batteryText; private set => Set(ref _batteryText, value); }
    public string BatteryGlyph { get => _batteryGlyph; private set => Set(ref _batteryGlyph, value); }
    public BatteryState BatteryState { get => _batteryState; private set => Set(ref _batteryState, value); }
    public bool HasSerial { get => _hasSerial; private set => Set(ref _hasSerial, value); }
    public string Serial { get => _serial; private set => Set(ref _serial, value); }
    public string ConnectionsLabel { get => _connectionsLabel; private set => Set(ref _connectionsLabel, value); }
    public bool ReadingDetails { get => _readingDetails; private set => Set(ref _readingDetails, value); }
    public string SystemLabel { get => _systemLabel; private set => Set(ref _systemLabel, value); }
    public string BatteryLabel { get => _batteryLabel; private set => Set(ref _batteryLabel, value); }
    public string SerialLabel { get => _serialLabel; private set => Set(ref _serialLabel, value); }
    public string ReadingDetailsText { get => _readingDetailsText; private set => Set(ref _readingDetailsText, value); }

    internal void Update(PhoneState p, Texts texts)
    {
        Name = p.Name;
        Online = p.Online;
        StatusText = p.Status.Text;
        Healthy = p.Status.Health == Health.Online;
        HasDisconnect = p.Disconnect is not null;
        DisconnectTitle = p.Disconnect?.Title ?? "";
        DisconnectHelp = p.Disconnect?.Help ?? "";
        HasSystem = p.SystemDescription is not null;
        SystemText = p.SystemDescription ?? "";
        HasBattery = p.Battery is not null;
        BatteryText = p.Battery?.Text ?? "";
        BatteryState = p.Battery?.State ?? BatteryState.Normal;
        BatteryGlyph = p.Battery is { } b ? Glyph.Battery(b.Step, b.State == BatteryState.Charging) : "";
        HasSerial = p.Serial is not null;
        Serial = p.Serial ?? "";
        ConnectionsLabel = p.ConnectionsLabel;
        ReadingDetails = p.ReadingDetails;
        SystemLabel = texts.SystemLabel;
        BatteryLabel = texts.Battery;
        SerialLabel = texts.Serial;
        ReadingDetailsText = texts.ReadingDetails;
        ListSync.Sync(Transports, p.Transports, t => t.Serial, t => new TransportItem(t.Serial), (item, t) => item.Update(t));
        ListSync.Replace(Problems, p.Problems);
    }

    public void Disconnect() => _bridge.Perform(Actions.Disconnect(Key));
}

/// A phone in the Nearby card (ViewState.nearby.phones[]).
public sealed partial class NearbyItem : Observable, IKeyed
{
    readonly NearbyCard _owner;

    internal NearbyItem(NearbyCard owner, string id)
    {
        _owner = owner;
        Key = id;
    }

    public string Key { get; }

    string _name = "", _subtitle = "", _glyph = ADBeam.Glyph.Wifi, _actionTitle = "", _actionHelp = "", _failure = "";
    bool _actionEnabled, _busy, _hasFailure;

    public string Name { get => _name; private set => Set(ref _name, value); }
    public string Subtitle { get => _subtitle; private set => Set(ref _subtitle, value); }
    public string Glyph { get => _glyph; private set => Set(ref _glyph, value); }
    public string ActionTitle { get => _actionTitle; private set => Set(ref _actionTitle, value); }
    public string ActionHelp { get => _actionHelp; private set => Set(ref _actionHelp, value); }
    public bool ActionEnabled { get => _actionEnabled; private set => Set(ref _actionEnabled, value); }
    public bool Busy { get => _busy; private set => Set(ref _busy, value); }
    public bool HasFailure { get => _hasFailure; private set => Set(ref _hasFailure, value); }
    public string Failure { get => _failure; private set => Set(ref _failure, value); }

    internal NearbyKind Kind { get; private set; }
    internal string? PairingServiceId { get; private set; }

    internal void Update(NearbyEntry e)
    {
        Kind = e.Kind;
        PairingServiceId = e.PairingServiceId;
        Name = e.Name;
        Subtitle = e.Subtitle;
        Glyph = e.Kind == NearbyKind.WaitingToPair ? ADBeam.Glyph.Qr : ADBeam.Glyph.Wifi;
        ActionTitle = e.Action.Title;
        ActionHelp = e.Action.Help;
        ActionEnabled = e.Action.Enabled;
        Busy = e.Busy;
        HasFailure = e.Failure is not null;
        Failure = e.Failure ?? "";
    }

    public void Act() => _owner.Act(this);
}
