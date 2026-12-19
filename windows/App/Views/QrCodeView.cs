using Microsoft.UI;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace ADBeam;

/// The pairing QR code from wadb_qr_modules: one Path whose GeometryGroup holds a rectangle per horizontal run
/// of dark modules (vector, so crisp at any scale), on white with the 4-module quiet zone phones need, also
/// in dark mode.
public sealed partial class QrCodeView : UserControl
{
    const int QuietZone = 4;
    readonly Microsoft.UI.Xaml.Shapes.Path _path = new()
    {
        Fill = new SolidColorBrush(ColorHelper.FromArgb(255, 0x1A, 0x1A, 0x1A)),
    };
    string? _payload;

    public QrCodeView()
    {
        Width = Side;
        Height = Side;
        var canvas = new Canvas { Width = Side, Height = Side, Background = new SolidColorBrush(Colors.White) };
        canvas.Children.Add(_path);
        Content = canvas;
    }

    public double Side { get; } = 236;

    public void Show(string payload)
    {
        if (payload == _payload) return;
        _payload = payload;
        var (size, modules) = Native.QrModules(payload);
        if (size == 0)
        {
            _path.Data = null;
            return;
        }
        double unit = Side / (size + 2 * QuietZone);
        // A hair of overlap hides seams between neighbouring rows when anti-aliased.
        double seam = Math.Min(0.4, unit / 4);
        var group = new GeometryGroup { FillRule = FillRule.Nonzero };
        for (int y = 0; y < size; y++)
        {
            int x = 0;
            while (x < size)
            {
                if (modules[y * size + x] == 0) { x++; continue; }
                int start = x;
                while (x < size && modules[y * size + x] != 0) x++;
                group.Children.Add(new RectangleGeometry
                {
                    Rect = new Rect((start + QuietZone) * unit, (y + QuietZone) * unit, (x - start) * unit, unit + seam),
                });
            }
        }
        _path.Data = group;
    }
}
