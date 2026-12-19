using Microsoft.UI.Xaml;

namespace ADBeam;

public partial class App : Application
{
    MainWindow? _window;

    public App()
    {
        InitializeComponent();
        UnhandledException += (_, e) => Program.Log($"unhandled: {e.Message}\n{e.Exception}");
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _window = new MainWindow();
        _window.Activate();
    }
}
