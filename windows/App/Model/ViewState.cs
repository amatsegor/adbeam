using System.Text.Json;
using System.Text.Json.Serialization;

namespace ADBeam;

// The ViewState JSON from wadb_view_state (Sources/WirelessADBCore/ViewState.swift; golden form in
// Tests/WirelessADBTests/Fixtures/viewstate.json). camelCase; nil fields are left out, so they are nullable here.
// Read with the source-generated StateJson context: no reflection.

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(ViewState))]
internal sealed partial class StateJson : JsonSerializerContext
{
}

/// Enums as camelCase strings ("waitingToPair"), the form Swift's synthesized Codable writes.
public sealed class CamelCaseEnum<T>() : JsonStringEnumConverter<T>(JsonNamingPolicy.CamelCase, allowIntegerValues: false)
    where T : struct, Enum
{
}

public sealed record ViewState
{
    public BannerState? Banner { get; init; }
    public ScanState Scan { get; init; } = new();
    public QrState Qr { get; init; } = new();
    public CodeState Code { get; init; } = new();
    public IReadOnlyList<PhoneState> Phones { get; init; } = [];
    public NearbyState Nearby { get; init; } = new();
    public FooterState Footer { get; init; } = new();
    public IReadOnlyList<string> Log { get; init; } = [];
    public SettingsState Settings { get; init; } = new();
    public Texts Texts { get; init; } = new();
    public int Abi { get; init; }
}

// Shared pieces

[JsonConverter(typeof(CamelCaseEnum<Indicator>))]
public enum Indicator { None, Progress, Success, Failure }

/// A status line with what goes in front of it.
public sealed record PhaseLine
{
    public Indicator Indicator { get; init; }
    public string Text { get; init; } = "";
    /// Drawn in the secondary color (still waiting).
    public bool Secondary { get; init; }
    /// The text can be selected and copied (failures).
    public bool Selectable { get; init; }
}

/// A piece of a step, bold or not.
public sealed record TextRun
{
    public string Text { get; init; } = "";
    public bool Bold { get; init; }
}

// Sections

[JsonConverter(typeof(CamelCaseEnum<Severity>))]
public enum Severity { Warning, Info }

[JsonConverter(typeof(CamelCaseEnum<BannerKind>))]
public enum BannerKind { ChooseAdb, RestartAdbServer, OpenLocalNetworkSettings }

public sealed record BannerAction
{
    public BannerKind Kind { get; init; }
    public string Title { get; init; } = "";
}

public sealed record BannerState
{
    public string Message { get; init; } = "";
    public Severity Severity { get; init; }
    public BannerAction? Action { get; init; }
}

public sealed record ScanState
{
    public bool AlwaysDiscover { get; init; }
    public bool IsDiscovering { get; init; }
    /// Show "Stop scanning".
    public bool CanStop { get; init; }
}

[JsonConverter(typeof(CamelCaseEnum<QrLook>))]
public enum QrLook { Live, Paused, Busy }

public sealed record QrState
{
    public string Payload { get; init; } = "";
    public QrLook Look { get; init; }
    public bool ShowButton { get; init; }
    public Indicator Badge { get; init; }
    public PhaseLine? Status { get; init; }
    public bool ShowPairAnother { get; init; }
    public bool ShowNewCode { get; init; }
}

[JsonConverter(typeof(CamelCaseEnum<CodeEmpty>))]
public enum CodeEmpty { Scanning, NotScanning }

public sealed record CodeService
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public string Address { get; init; } = "";
    public bool Selected { get; init; }
}

public sealed record CodeState
{
    public IReadOnlyList<CodeService> Services { get; init; } = [];
    public int CodeLength { get; init; } = 6;
    public CodeEmpty? Empty { get; init; }
    public bool Busy { get; init; }
    /// The digits in the selected service's code box (editPairingCode).
    public string Draft { get; init; } = "";
    /// The digits in the "Phone not listed?" code box (editManualCode).
    public string ManualDraft { get; init; } = "";
    public PhaseLine? SelectedPhase { get; init; }
    public PhaseLine? DetachedPhase { get; init; }
    public PhaseLine? ManualPhase { get; init; }
}

[JsonConverter(typeof(CamelCaseEnum<Health>))]
public enum Health { Online, Attention }

[JsonConverter(typeof(CamelCaseEnum<BatteryState>))]
public enum BatteryState { Charging, Normal, Low, Critical }

[JsonConverter(typeof(CamelCaseEnum<Link>))]
public enum Link { Usb, Wifi }

public sealed record PhoneStatus
{
    public string Text { get; init; } = "";
    public Health Health { get; init; }
}

public sealed record PhoneDisconnect
{
    public string Title { get; init; } = "";
    public string Help { get; init; } = "";
}

public sealed record BatteryInfo
{
    public string Text { get; init; } = "";
    public int Level { get; init; }
    /// 0…10, the level rounded to tens.
    public int Step { get; init; }
    public BatteryState State { get; init; }
}

public sealed record TransportState
{
    public string Serial { get; init; } = "";
    public string Label { get; init; } = "";
    public Link Link { get; init; }
    public bool Online { get; init; }
}

public sealed record PhoneState
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public bool Online { get; init; }
    public PhoneStatus Status { get; init; } = new();
    public PhoneDisconnect? Disconnect { get; init; }
    [JsonPropertyName("system")] public string? SystemDescription { get; init; }
    public BatteryInfo? Battery { get; init; }
    public string? Serial { get; init; }
    public string ConnectionsLabel { get; init; } = "";
    public IReadOnlyList<TransportState> Transports { get; init; } = [];
    public bool ReadingDetails { get; init; }
    public IReadOnlyList<string> Problems { get; init; } = [];
}

[JsonConverter(typeof(CamelCaseEnum<NearbyKind>))]
public enum NearbyKind { WaitingToPair, ReadyToConnect }

public sealed record NearbyAction
{
    public string Title { get; init; } = "";
    public string Help { get; init; } = "";
    public bool Enabled { get; init; }
}

public sealed record NearbyEntry
{
    public string Id { get; init; } = "";
    public string Name { get; init; } = "";
    public string Subtitle { get; init; } = "";
    public NearbyKind Kind { get; init; }
    /// What "Pair…" selects; null unless waiting to pair.
    public string? PairingServiceId { get; init; }
    public NearbyAction Action { get; init; } = new();
    public bool Busy { get; init; }
    public string? Failure { get; init; }
}

public sealed record NearbyState
{
    public bool Scanning { get; init; }
    public IReadOnlyList<NearbyEntry> Phones { get; init; } = [];
}

public sealed record FooterState
{
    public string AdbSummary { get; init; } = "";
}

public sealed record SettingsState
{
    public string InUse { get; init; } = "";
    public string? Problem { get; init; }
    public string? CustomAdbPath { get; init; }
    public bool CanUseAutomatic { get; init; }
    public bool CanRestart { get; init; }
}

/// The fixed texts (Wording), the same in every snapshot.
public sealed record Texts
{
    public string AppName { get; init; } = "";
    public string ScanForPhones { get; init; } = "";
    public string ScanForPhonesHelp { get; init; } = "";
    public string NotScanning { get; init; } = "";
    public string ScanNow { get; init; } = "";
    public string ScanNowHelp { get; init; } = "";
    public string StopScanning { get; init; } = "";
    public string QrTab { get; init; } = "";
    public string CodeTab { get; init; } = "";
    public string ShowQrCode { get; init; } = "";
    public string ShowQrCodeHelp { get; init; } = "";
    public string NewCode { get; init; } = "";
    public string PairAnother { get; init; } = "";
    public string CopyPayload { get; init; } = "";
    public string WaitingForScan { get; init; } = "";
    public IReadOnlyList<IReadOnlyList<TextRun>> QrSteps { get; init; } = [];
    public IReadOnlyList<IReadOnlyList<TextRun>> CodeSteps { get; init; } = [];
    public string ScanningForPairing { get; init; } = "";
    public string CodePlaceholder { get; init; } = "";
    public string CodeShort { get; init; } = "";
    public string Pair { get; init; } = "";
    public string PairHelp { get; init; } = "";
    public string ManualPairing { get; init; } = "";
    public string ManualAddressPlaceholder { get; init; } = "";
    public string PairTitle { get; init; } = "";
    public string ConnectedTitle { get; init; } = "";
    public string NearbyTitle { get; init; } = "";
    public string NoPhones { get; init; } = "";
    public string NoPhonesHint { get; init; } = "";
    public string NoNearby { get; init; } = "";
    public string ReadingDetails { get; init; } = "";
    [JsonPropertyName("system")] public string SystemLabel { get; init; } = "";
    public string Battery { get; init; } = "";
    public string Serial { get; init; } = "";
    public string Log { get; init; } = "";
    public string Settings { get; init; } = "";
    public string ChooseAdb { get; init; } = "";
    public string ChooseAdbTitle { get; init; } = "";
    public string RestartAdbServer { get; init; } = "";
    public string AdbSettingsHelp { get; init; } = "";
    public string InUse { get; init; } = "";
    public string UseThisAdb { get; init; } = "";
    public string DetectAutomatically { get; init; } = "";
    public string Browse { get; init; } = "";
    public string Apply { get; init; } = "";
    public string Close { get; init; } = "";
    public string AdbNotFound { get; init; } = "";
    public string Credit { get; init; } = "";
    public string CreditBeforeFlag { get; init; } = "";
    public string CreditAfterFlag { get; init; } = "";
}
