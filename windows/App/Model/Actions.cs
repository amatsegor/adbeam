using System.Buffers;
using System.Text;
using System.Text.Json;

namespace ADBeam;

/// The JSON of PairingModel.Action (Sources/WirelessADBCore/Action.swift; every form in
/// Tests/WirelessADBTests/Fixtures/actions.json): {"case":{labelled fields}}, sent with Bridge.Perform.
internal static class Actions
{
    public static string SetAlwaysDiscover(bool on) => Write("setAlwaysDiscover", w => w.WriteBoolean("on", on));
    public static string ScanNow => Write("scanNow");
    public static string StopScanning => Write("stopScanning");
    public static string NewQrCode => Write("newQrCode");
    public static string CopyPayload => Write("copyPayload");

    /// null selects nothing.
    public static string SelectPairingService(string? id) =>
        Write("selectPairingService", w => { if (id is not null) w.WriteString("id", id); });

    public static string EditPairingCode(string text) => Write("editPairingCode", w => w.WriteString("text", text));
    public static string EditManualCode(string text) => Write("editManualCode", w => w.WriteString("text", text));
    public static string PairSelected => Write("pairSelected");

    public static string PairCode(string serviceId, string code) => Write("pairCode", w =>
    {
        w.WriteString("serviceId", serviceId);
        w.WriteString("code", code);
    });

    public static string PairManually(string address, string code) => Write("pairManually", w =>
    {
        w.WriteString("address", address);
        w.WriteString("code", code);
    });

    public static string Connect(string nearbyId) => Write("connect", w => w.WriteString("nearbyId", nearbyId));
    public static string Disconnect(string phoneId) => Write("disconnect", w => w.WriteString("phoneId", phoneId));
    public static string DisconnectTransport(string serial) => Write("disconnectTransport", w => w.WriteString("serial", serial));
    public static string UseAdb(string path) => Write("useAdb", w => w.WriteString("path", path));
    public static string UseAutomaticAdb => Write("useAutomaticAdb");
    public static string RestartAdbServer => Write("restartAdbServer");

    static string Write(string name, Action<Utf8JsonWriter>? fields = null)
    {
        var buffer = new ArrayBufferWriter<byte>();
        using (var w = new Utf8JsonWriter(buffer))
        {
            w.WriteStartObject();
            w.WriteStartObject(name);
            fields?.Invoke(w);
            w.WriteEndObject();
            w.WriteEndObject();
        }
        return Encoding.UTF8.GetString(buffer.WrittenSpan);
    }
}
