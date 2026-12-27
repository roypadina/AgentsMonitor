using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using PadinaDesign;
using static PadinaDesign.PD;

namespace AgentsMonitor.App;

// not in the library yet
internal sealed class NeutralSegments<T> : Border
{
    public NeutralSegments(string name, (T Value, string Words)[] options, T value, Action<T> changed)
    {
        var row = H(1);
        KeyboardNavigation.SetTabNavigation(row, KeyboardNavigationMode.Once);
        foreach (var (choice, words) in options)
        {
            var selection = Box(null, PDColor.Ink, PDRadius.Field, stroke: PDColor.ControlEdge);
            var label = Text(words, PDFont.SmallStrong with { Size = 11 }).Margin(8, 0, 8);
            var face = new Grid { Height = 20, Children = { selection, label } };
            var button = new RadioButton
            {
                Content = face,
                IsChecked = EqualityComparer<T>.Default.Equals(choice, value)
            }.Named(words, name);
            button.SetResourceReference(StyleProperty, "PD.Bare");
            void Paint()
            {
                var selected = button.IsChecked == true;
                button.IsTabStop = selected;
                selection.Visibility = selected ? Visibility.Visible : Visibility.Hidden;
                selection.Opacity = PDLook.HighContrast ? 1 : 0.20;
                if (PDLook.HighContrast) selection.SetResourceReference(BackgroundProperty, PDColor.Surface);
                else selection.SetResourceReference(BackgroundProperty, PDColor.Ink);
            }
            AccountRows.FollowTheme(button, Paint);
            button.Unchecked += (_, _) => Paint();
            button.Checked += (_, _) => { Paint(); changed(choice); };
            row.Children.Add(button);
        }
        row.PreviewKeyDown += (_, e) =>
        {
            var step = e.Key switch { Key.Left or Key.Up => -1, Key.Right or Key.Down => 1, _ => 0 };
            if (step == 0 || e.OriginalSource is not RadioButton current) return;
            var next = (row.Children.IndexOf(current) + step + row.Children.Count) % row.Children.Count;
            var button = (RadioButton)row.Children[next];
            button.Focus();
            button.IsChecked = true;
            e.Handled = true;
        };

        var background = Box(null, PDColor.Ink, PDRadius.Field);
        AccountRows.FollowTheme(background, () => background.Opacity = PDLook.HighContrast ? 0 : 0.08);
        Child = new Grid { Children = { background, row.Margin(1, 1, 1, 1) } };
        HorizontalAlignment = HorizontalAlignment.Left;
        VerticalAlignment = VerticalAlignment.Center;
        this.Named(name);
    }
}
