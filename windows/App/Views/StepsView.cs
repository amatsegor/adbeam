using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;

namespace ADBeam;

/// Numbered instructions (texts.qrSteps / codeSteps), bold where the Wording has **…**.
public sealed partial class StepsView : UserControl
{
    readonly StackPanel _list = new() { Spacing = 8 };
    IReadOnlyList<IReadOnlyList<TextRun>>? _shown;

    public StepsView() => Content = _list;

    public void Show(IReadOnlyList<IReadOnlyList<TextRun>> steps)
    {
        if (_shown is not null && _shown.Count == steps.Count
            && _shown.Zip(steps).All(pair => pair.First.SequenceEqual(pair.Second))) return;
        _shown = steps;
        _list.Children.Clear();
        for (int i = 0; i < steps.Count; i++)
        {
            var badge = new Border
            {
                Style = Ui.StyleOf("StepBadgeStyle"),
                Child = new TextBlock { Text = (i + 1).ToString(), Style = Ui.StyleOf("StepNumberStyle") },
            };
            var text = new TextBlock { TextWrapping = TextWrapping.Wrap };
            foreach (var run in steps[i])
                text.Inlines.Add(new Run { Text = run.Text, FontWeight = run.Bold ? FontWeights.SemiBold : FontWeights.Normal });

            var line = new Grid { ColumnSpacing = 10 };
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            line.Children.Add(badge);
            Grid.SetColumn(text, 1);
            line.Children.Add(text);
            _list.Children.Add(line);
        }
    }
}
