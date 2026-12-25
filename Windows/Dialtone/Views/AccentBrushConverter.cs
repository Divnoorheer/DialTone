using System.Globalization;
using System.Windows.Data;
using System.Windows.Media;
using Brush = System.Windows.Media.Brush;
using Color = System.Windows.Media.Color;
using ColorConverter = System.Windows.Media.ColorConverter;
using WpfBinding = System.Windows.Data.Binding;
using WpfBrushes = System.Windows.Media.Brushes;
using Dialtone.Core.Models;

namespace Dialtone.Views;

public sealed class AccentBrushConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        if (value is string colorText && ColorConverter.ConvertFromString(colorText) is Color color)
            return new SolidColorBrush(color);

        return WpfBrushes.MediumPurple;
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class FavoriteBrushConverter : IValueConverter
{
    private static readonly Brush Active = new SolidColorBrush(Color.FromRgb(232, 143, 159));
    private static readonly Brush Inactive = new SolidColorBrush(Color.FromRgb(204, 201, 211));

    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value is true ? Active : Inactive;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class RepeatBrushConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value?.ToString()?.EndsWith("OFF", StringComparison.Ordinal) == true
            ? new SolidColorBrush(Color.FromRgb(204, 201, 211))
            : new SolidColorBrush(Color.FromRgb(232, 143, 159));

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class PlayPauseTextConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value is true ? "\uE769" : "\uE768";

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class FavoriteIconConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value is true ? "\u2665" : "\u2661";

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class QueueActionIconConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value?.ToString()?.StartsWith("REMOVE", StringComparison.Ordinal) == true ? "−" : "+";

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class BrowseCategoryLabelConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value is BrowseCategory.LikedSongs ? "LIKED SONGS" : value?.ToString()?.ToUpperInvariant() ?? string.Empty;

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class RepeatIconConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture) =>
        value?.ToString()?.EndsWith("ONE", StringComparison.Ordinal) == true ? "\uE8ED" : "\uE8EE";

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}

public sealed class DurationToStringConverter : IValueConverter
{
    public object Convert(object value, Type targetType, object parameter, CultureInfo culture)
    {
        if (value is not double seconds || !double.IsFinite(seconds))
            return "0:00";

        var duration = TimeSpan.FromSeconds(Math.Max(0, seconds));
        return $"{(int)duration.TotalMinutes}:{duration.Seconds:00}";
    }

    public object ConvertBack(object value, Type targetType, object parameter, CultureInfo culture) =>
        WpfBinding.DoNothing;
}
