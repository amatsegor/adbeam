using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media.Imaging;
using WinRT.Interop;

namespace ADBeam;

/// The app's one window: chrome, banner and footer here; the cards bring themselves in line with each state.
public sealed partial class MainWindow : Window
{
    readonly Bridge _bridge;
    readonly Button _bannerButton = new();
    bool _settingsOpen;

    public MainWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        // The caption buttons don't follow a theme switch by themselves once content extends into the title bar.
        Root.ActualThemeChanged += (_, _) => ApplyCaptionColors();
        ApplyCaptionColors();

        string icon = Path.Combine(AppContext.BaseDirectory, "ADBeam.ico");
        if (File.Exists(icon))
        {
            AppWindow.SetIcon(icon);
            AppIconImage.Source = new BitmapImage(new Uri(icon));
        }
        double scale = Win32.GetDpiForWindow(Hwnd) / 96.0;
        if (scale <= 0) scale = 1;
        AppWindow.Resize(new Windows.Graphics.SizeInt32((int)(1180 * scale), (int)(800 * scale)));

        _bannerButton.Click += OnBannerAction;

        _bridge = new Bridge(DispatcherQueue);
        Pairing.Attach(_bridge);
        Connected.Attach(_bridge);
        Nearby.Attach(_bridge, Pairing);
        _bridge.Changed += Apply;
        Closed += (_, _) => _bridge.Dispose();
        _bridge.Start(); // applies the first state before the window shows

        // For testing (e.g. with fake-adb): --use-adb <path> sets the adb path at start; --maximized.
        string[] argv = Environment.GetCommandLineArgs();
        int useAdb = Array.IndexOf(argv, "--use-adb");
        if (useAdb > 0 && useAdb + 1 < argv.Length) _bridge.Perform(Actions.UseAdb(argv[useAdb + 1]));
        if (argv.Contains("--maximized") && AppWindow.Presenter is Microsoft.UI.Windowing.OverlappedPresenter presenter)
            presenter.Maximize();
    }

    public nint Hwnd => WindowNative.GetWindowHandle(this);

    void ApplyCaptionColors()
    {
        bool dark = Root.ActualTheme == ElementTheme.Dark;
        var bar = AppWindow.TitleBar;
        var fg = dark ? Colors.White : Colors.Black;
        bar.ButtonForegroundColor = fg;
        bar.ButtonHoverForegroundColor = fg;
        bar.ButtonPressedForegroundColor = fg;
        bar.ButtonInactiveForegroundColor = dark ? ColorHelper.FromArgb(255, 0x9A, 0x9A, 0x9A) : ColorHelper.FromArgb(255, 0x6E, 0x6E, 0x6E);
        bar.ButtonBackgroundColor = Colors.Transparent;
        bar.ButtonInactiveBackgroundColor = Colors.Transparent;
        bar.ButtonHoverBackgroundColor = dark ? ColorHelper.FromArgb(0x15, 255, 255, 255) : ColorHelper.FromArgb(0x0F, 0, 0, 0);
        bar.ButtonPressedBackgroundColor = dark ? ColorHelper.FromArgb(0x0B, 255, 255, 255) : ColorHelper.FromArgb(0x0A, 0, 0, 0);
    }

    void Apply(ViewState s)
    {
        var t = s.Texts;
        if (Title != t.AppName) Title = t.AppName;
        AppTitle.Text = t.AppName;

        ApplyBanner(s.Banner);

        AdbSummary.Text = s.Footer.AdbSummary;
        ToolTipService.SetToolTip(AdbSummary, s.Footer.AdbSummary);
        SettingsLink.Content = t.Settings;
        LogLink.Content = t.Log;
        CreditBefore.Text = t.CreditBeforeFlag;
        CreditAfter.Text = t.CreditAfterFlag;

        if (LogFlyout.IsOpen) ShowLog(s);
    }

    void ApplyBanner(BannerState? banner)
    {
        Banner.IsOpen = banner is not null;
        if (banner is null) return;
        Banner.Message = banner.Message;
        Banner.Severity = banner.Severity == Severity.Warning ? InfoBarSeverity.Warning : InfoBarSeverity.Informational;
        // openLocalNetworkSettings is macOS only: never offered here.
        bool hasAction = banner.Action is { Kind: not BannerKind.OpenLocalNetworkSettings };
        if (hasAction) _bannerButton.Content = banner.Action!.Title;
        var wanted = hasAction ? _bannerButton : null;
        if (Banner.ActionButton != wanted) Banner.ActionButton = wanted;
    }

    void OnBannerAction(object sender, RoutedEventArgs e)
    {
        switch (_bridge.State?.Banner?.Action?.Kind)
        {
            case BannerKind.ChooseAdb:
                if (PickAdb() is { } path) _bridge.Perform(Actions.UseAdb(path));
                break;
            case BannerKind.RestartAdbServer:
                _bridge.Perform(Actions.RestartAdbServer);
                break;
        }
    }

    /// The Open dialog for adb.exe (Win32, see Win32.ChooseAdb). Null when cancelled.
    internal string? PickAdb() => Win32.ChooseAdb(Hwnd, _bridge.State?.Texts.ChooseAdbTitle ?? "");

    async void OnSettings(object sender, RoutedEventArgs e)
    {
        if (_settingsOpen) return;
        _settingsOpen = true;
        try
        {
            var dialog = new SettingsDialog(_bridge, this) { XamlRoot = Content.XamlRoot };
            await dialog.ShowAsync();
        }
        finally
        {
            _settingsOpen = false;
        }
    }

    void OnLog(object sender, RoutedEventArgs e)
    {
        if (_bridge.State is { } s) LogText.Text = string.Join("\n", s.Log);
        FlyoutBase.ShowAttachedFlyout(LogLink);
    }

    void OnLogOpened(object? sender, object e) => ScrollLogToEnd();

    void ShowLog(ViewState s)
    {
        string text = string.Join("\n", s.Log);
        if (LogText.Text == text) return;
        bool atEnd = LogScroll.VerticalOffset >= LogScroll.ScrollableHeight - 4;
        LogText.Text = text;
        if (atEnd) ScrollLogToEnd();
    }

    void ScrollLogToEnd()
    {
        LogScroll.UpdateLayout();
        LogScroll.ChangeView(null, LogScroll.ScrollableHeight, null, disableAnimation: true);
    }
}
