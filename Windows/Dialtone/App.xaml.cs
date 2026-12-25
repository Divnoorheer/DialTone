using System.IO;
using System.Windows;
using System.Windows.Threading;

namespace Dialtone;

public partial class App : System.Windows.Application
{
    private static readonly string ErrorLogPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Dialtone",
        "startup-error.log");

    protected override void OnStartup(StartupEventArgs e)
    {
        DispatcherUnhandledException += OnDispatcherUnhandledException;
        AppDomain.CurrentDomain.UnhandledException += OnUnhandledException;
        ShutdownMode = ShutdownMode.OnMainWindowClose;
        base.OnStartup(e);

        try
        {
            MainWindow = new Views.MainWindow();
            MainWindow.Show();
        }
        catch (Exception exception)
        {
            ShowStartupError(exception);
            Shutdown(-1);
        }
    }

    private void OnDispatcherUnhandledException(object sender, DispatcherUnhandledExceptionEventArgs e)
    {
        ShowStartupError(e.Exception);
        e.Handled = true;
        Shutdown(-1);
    }

    private static void OnUnhandledException(object sender, UnhandledExceptionEventArgs e)
    {
        if (e.ExceptionObject is Exception exception)
            WriteErrorLog(exception);
    }

    private static void ShowStartupError(Exception exception)
    {
        WriteErrorLog(exception);
        System.Windows.MessageBox.Show(
            $"Dialtone could not open.\n\n{exception.GetType().Name}: {exception.Message}\n\nFull details were saved to:\n{ErrorLogPath}",
            "Dialtone startup error",
            MessageBoxButton.OK,
            MessageBoxImage.Error);
    }

    private static void WriteErrorLog(Exception exception)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(ErrorLogPath)!);
            File.AppendAllText(ErrorLogPath, $"[{DateTimeOffset.Now:O}]{Environment.NewLine}{exception}{Environment.NewLine}{Environment.NewLine}");
        }
        catch (IOException)
        {
        }
        catch (UnauthorizedAccessException)
        {
        }
    }
}
