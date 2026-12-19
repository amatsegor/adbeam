using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace ADBeam;

/// Draws one ViewState PhaseLine; collapsed when Line is null.
public sealed partial class PhaseLineView : UserControl
{
    public static readonly DependencyProperty LineProperty = DependencyProperty.Register(
        nameof(Line), typeof(object), typeof(PhaseLineView),
        new PropertyMetadata(null, (d, e) => ((PhaseLineView)d).Show(e.NewValue as PhaseLine)));

    public PhaseLineView() => InitializeComponent();

    public PhaseLine? Line
    {
        get => GetValue(LineProperty) as PhaseLine;
        set => SetValue(LineProperty, value);
    }

    void Show(PhaseLine? line)
    {
        Visibility = Ui.Show(line is not null);
        var indicator = line?.Indicator ?? Indicator.None;
        Ring.IsActive = indicator == Indicator.Progress;
        Ring.Visibility = Ui.Show(indicator == Indicator.Progress);
        SuccessIcon.Visibility = Ui.Show(indicator == Indicator.Success);
        FailureIcon.Visibility = Ui.Show(indicator == Indicator.Failure);

        bool secondary = line?.Secondary == true;
        var shown = secondary ? SecondaryText : PrimaryText;
        var hidden = secondary ? PrimaryText : SecondaryText;
        hidden.Visibility = Visibility.Collapsed;
        hidden.Text = "";
        shown.Visibility = Visibility.Visible;
        shown.Text = line?.Text ?? "";
        shown.IsTextSelectionEnabled = line?.Selectable == true;
    }
}
