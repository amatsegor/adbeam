using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace ADBeam;

/// Segoe Fluent Icons code points.
public static class Glyph
{
    public const string Phone = "\uE8EA";
    public const string Wifi = "\uE701";
    public const string Usb = "\uE88E";
    public const string Qr = "\uED14";
    public const string Warning = "\uE7BA";
    public const string Error = "\uEB90";
    public const string Done = "\uEC61";
    public const string Charging = "\uE83E";

    /// Battery0 (E850) … Battery9 (E859), Battery10 (E83F); step is ViewState's 0…10.
    public static string Battery(int step, bool charging)
    {
        if (charging) return Charging;
        step = Math.Clamp(step, 0, 10);
        return step == 10 ? "\uE83F" : ((char)(0xE850 + step)).ToString();
    }
}

/// Small helpers, also used as x:Bind functions: they pick a style from App.xaml by state, so colors keep
/// following the theme (the styles' setters are ThemeResources).
public static class Ui
{
    public static Style StyleOf(string key) => (Style)Application.Current.Resources[key];

    public static Visibility Show(bool shown) => shown ? Visibility.Visible : Visibility.Collapsed;

    public static Style TileIcon(bool online) => StyleOf(online ? "IconAccentStyle" : "IconSecondaryStyle");
    public static Style StatusText(bool healthy) => StyleOf(healthy ? "StatusOnlineTextStyle" : "StatusAttentionTextStyle");
    public static Style StatusDot(bool healthy) => StyleOf(healthy ? "DotOnlineStyle" : "DotAttentionStyle");
    public static Style Chip(bool online) => StyleOf(online ? "ChipStyle" : "ChipWarningStyle");
    public static Style ChipText(bool online) => StyleOf(online ? "ChipTextStyle" : "ChipWarningTextStyle");
    public static Style ChipIcon(bool online) => StyleOf(online ? "ChipIconStyle" : "ChipWarningIconStyle");
    public static Style ServiceRow(bool selected) => StyleOf(selected ? "ServiceRowSelectedStyle" : "ServiceRowStyle");

    public static Style BatteryIcon(BatteryState state) => StyleOf(state switch
    {
        BatteryState.Charging => "IconSuccessStyle",
        BatteryState.Critical => "IconCriticalStyle",
        BatteryState.Low => "IconCautionStyle",
        _ => "IconSecondaryStyle",
    });

    /// The first T under root in the visual tree.
    public static T? FindDescendant<T>(DependencyObject root) where T : DependencyObject
    {
        int count = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is T match) return match;
            if (FindDescendant<T>(child) is { } deeper) return deeper;
        }
        return null;
    }

    /// Puts the model's text in a box, leaving it alone (caret and all) when it already matches.
    public static void SyncText(TextBox box, string text)
    {
        if (box.Text == text) return;
        box.Text = text;
        box.SelectionStart = text.Length;
    }
}
