using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using Avalonia.Markup.Xaml;
using Dialtone.Linux.ViewModels;

namespace Dialtone.Linux.Views;

public sealed partial class MainWindow : Window
{
    private readonly MainWindowViewModel viewModel;

    public MainWindow()
    {
        InitializeComponent();
        viewModel = new MainWindowViewModel();
        DataContext = viewModel;
        Closed += (_, _) => viewModel.Dispose();
    }

    private void InitializeComponent() => AvaloniaXamlLoader.Load(this);

    private async void OnChooseFolderClick(object? sender, RoutedEventArgs e)
    {
        var folders = await StorageProvider.OpenFolderPickerAsync(new FolderPickerOpenOptions
        {
            Title = "Choose your music folder",
            AllowMultiple = false
        });

        var path = folders.FirstOrDefault()?.TryGetLocalPath();
        if (!string.IsNullOrWhiteSpace(path))
        {
            viewModel.LoadFolder(path);
        }
    }

    private void OnSearchTextChanged(object? sender, TextChangedEventArgs e)
    {
        if (sender is TextBox searchBox)
        {
            viewModel.Search(searchBox.Text ?? string.Empty);
        }
    }

    private void OnTrackDoubleTapped(object? sender, TappedEventArgs e) => viewModel.PlaySelected();
    private void OnPlayPauseClick(object? sender, RoutedEventArgs e) => viewModel.TogglePlayback();

    private void OnVolumeChanged(object? sender, RangeBaseValueChangedEventArgs e)
    {
        if (DataContext is MainWindowViewModel vm)
        {
            vm.SetVolume(e.NewValue / 100);
        }
    }
}
