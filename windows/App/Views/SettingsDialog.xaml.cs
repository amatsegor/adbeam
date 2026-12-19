using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace ADBeam;

/// Settings: a ContentDialog over the main window, live while open. The path box is a UI-local draft
/// (starts at settings.customAdbPath); Apply / Enter / Browse… send useAdb.
public sealed partial class SettingsDialog : ContentDialog
{
    readonly Bridge _bridge;
    readonly MainWindow _owner;
    ViewState? _state;

    internal SettingsDialog(Bridge bridge, MainWindow owner)
    {
        _bridge = bridge;
        _owner = owner;
        InitializeComponent();
        if (bridge.State is { } s)
        {
            var t = s.Texts;
            Title = t.Settings;
            CloseButtonText = t.Close;
            InUseLabel.Text = t.InUse;
            UseLabel.Text = t.UseThisAdb;
            PathBox.PlaceholderText = t.DetectAutomatically;
            BrowseButton.Content = t.Browse;
            ApplyButton.Content = t.Apply;
            AutomaticButton.Content = t.DetectAutomatically;
            RestartButton.Content = t.RestartAdbServer;
            HelpText.Text = t.AdbSettingsHelp;
            PathBox.Text = s.Settings.CustomAdbPath ?? "";
            Apply(s);
        }
        bridge.Changed += Apply;
        Closed += (_, _) => bridge.Changed -= Apply;
    }

    void Apply(ViewState s)
    {
        _state = s;
        var settings = s.Settings;
        InUseText.Text = settings.InUse;
        ProblemText.Text = settings.Problem ?? "";
        ProblemText.Visibility = Ui.Show(settings.Problem is not null);
        AutomaticButton.IsEnabled = settings.CanUseAutomatic;
        RestartButton.IsEnabled = settings.CanRestart;
        UpdateApply();
    }

    void UpdateApply() => ApplyButton.IsEnabled = PathBox.Text != (_state?.Settings.CustomAdbPath ?? "");

    void UseAdb(string path) => _bridge.Perform(Actions.UseAdb(path));

    void OnPathChanged(object sender, TextChangedEventArgs e) => UpdateApply();

    void OnPathKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != Windows.System.VirtualKey.Enter) return;
        e.Handled = true;
        UseAdb(PathBox.Text);
    }

    void OnBrowse(object sender, RoutedEventArgs e)
    {
        if (_owner.PickAdb() is not { } path) return;
        PathBox.Text = path;
        UseAdb(path);
    }

    void OnApply(object sender, RoutedEventArgs e) => UseAdb(PathBox.Text);

    void OnAutomatic(object sender, RoutedEventArgs e)
    {
        PathBox.Text = "";
        _bridge.Perform(Actions.UseAutomaticAdb);
    }

    void OnRestart(object sender, RoutedEventArgs e) => _bridge.Perform(Actions.RestartAdbServer);
}
