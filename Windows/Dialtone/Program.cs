namespace Dialtone;

// WPF generates the STA entry point from App.xaml. This helper keeps startup construction explicit
// for hosts that want to create the application without changing the generated WPF entry point.
internal static class Program
{
    public static App CreateApplication() => new();
}
