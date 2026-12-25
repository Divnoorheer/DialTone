using System.IO;
using System.Windows;
using System.Windows.Controls;
using Forms = System.Windows.Forms;
using Dialtone.ViewModels;

namespace Dialtone.Views;

public partial class SettingsWindow : Window
{
    private readonly SettingsViewModel viewModel = new();

    public SettingsWindow()
    {
        InitializeComponent();
        DataContext = viewModel;
    }

    private void Window_Loaded(object sender, RoutedEventArgs e) =>
        FanartKeyBox.Password = viewModel.FanartKey ?? string.Empty;

    private void Browse_Click(object sender, RoutedEventArgs e)
    {
        using var dialog = new Forms.FolderBrowserDialog
        {
            Description = "Choose your local music folder",
            UseDescriptionForTitle = true,
            SelectedPath = viewModel.MusicFolder ?? string.Empty
        };

        if (dialog.ShowDialog() == Forms.DialogResult.OK)
            viewModel.MusicFolder = dialog.SelectedPath;
    }

    private void FanartChanged(object sender, RoutedEventArgs e)
    {
        if (DataContext is SettingsViewModel settings && sender is PasswordBox box)
            settings.FanartKey = box.Password;
    }

    private void Save_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            viewModel.Save();
            DialogResult = true;
        }
        catch (IOException exception)
        {
            System.Windows.MessageBox.Show(this, $"Settings could not be saved.\n\n{exception.Message}", "Dialtone Settings",
                System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Error);
        }
        catch (UnauthorizedAccessException exception)
        {
            System.Windows.MessageBox.Show(this, $"Settings could not be saved because access was denied.\n\n{exception.Message}",
                "Dialtone Settings", System.Windows.MessageBoxButton.OK, System.Windows.MessageBoxImage.Error);
        }
    }
}
