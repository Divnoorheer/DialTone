using System.Diagnostics;
using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Threading;
using Dialtone.Services;
using Dialtone.ViewModels;

namespace Dialtone.Views;

public partial class MainWindow : Window
{
    private readonly MainWindowViewModel viewModel;
    private readonly UiSoundPlayer uiSounds = new();
    private readonly DispatcherTimer playbackTimer = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private WindowsShellIntegration? shell;
    private WindowsMediaKeyHandler? mediaKeys;
    private long lastPlaybackTick;

    public MainWindow()
    {
        InitializeComponent();
        viewModel = new MainWindowViewModel();
        DataContext = viewModel;
        viewModel.PropertyChanged += ViewModel_PropertyChanged;
        viewModel.SearchBoxFocusRequested += () => Dispatcher.BeginInvoke(new Action(() => SearchBox.Focus()));
        playbackTimer.Tick += (_, _) =>
        {
            var now = Stopwatch.GetTimestamp();
            var elapsed = lastPlaybackTick == 0 ? 0.25 : Stopwatch.GetElapsedTime(lastPlaybackTick, now).TotalSeconds;
            lastPlaybackTick = now;
            viewModel.TickPlayback(elapsed);
        };
        SourceInitialized += (_, _) => PositionOnCursorScreen();
        Loaded += OnLoaded;
        Closed += (_, _) =>
        {
            playbackTimer.Stop();
            shell?.Dispose();
            mediaKeys?.Dispose();
            viewModel.PropertyChanged -= ViewModel_PropertyChanged;
            viewModel.Dispose();
            uiSounds.Dispose();
        };
    }

    private void OnLoaded(object sender, RoutedEventArgs e)
    {
        lastPlaybackTick = Stopwatch.GetTimestamp();
        playbackTimer.Start();
        shell = new WindowsShellIntegration(this);
        shell.ToggleRequested += ToggleVisibility;
        shell.SettingsRequested += OpenSettings;
        shell.Attach();

        mediaKeys = new WindowsMediaKeyHandler(this);
        mediaKeys.PlayPause += () => viewModel.TogglePlayCommand.Execute(null);
        mediaKeys.Next += () => viewModel.NextCommand.Execute(null);
        mediaKeys.Previous += () => viewModel.PreviousCommand.Execute(null);
        AnimateCategoryIndicator();
    }

    private void ToggleVisibility()
    {
        if (Visibility == Visibility.Visible && IsActive)
        {
            PlayUiSound(UiSound.Back);
            Hide();
            return;
        }

        PositionOnCursorScreen();
        Show();
        Activate();
    }

    private void PositionOnCursorScreen()
    {
        var bounds = System.Windows.Forms.Screen.FromPoint(System.Windows.Forms.Cursor.Position).Bounds;
        WindowState = WindowState.Normal;
        Left = bounds.Left;
        Top = bounds.Top;
        Width = bounds.Width;
        Height = bounds.Height;
    }

    private void Backdrop_MouseDown(object sender, MouseButtonEventArgs e)
    {
        if (ReferenceEquals(e.OriginalSource, sender) && !viewModel.IsSearchOpen)
        {
            PlayUiSound(UiSound.Back);
            Hide();
        }
    }

    private void ItemsList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        var oldOffset = viewModel.SelectionIndicatorOffset;
        if (ItemsList.SelectedItem is BrowseTile tile)
            viewModel.SelectCarouselTile(tile);
        if (viewModel.SelectionIndicatorOffset != oldOffset)
            PlayUiSound(UiSound.Scroll);
    }

    private void Items_MouseDoubleClick(object sender, MouseButtonEventArgs e) =>
        ActivateSelectedWithSound();

    private void PreviousItem_Click(object sender, RoutedEventArgs e) => MoveSelection(-1);

    private void NextItem_Click(object sender, RoutedEventArgs e) => MoveSelection(1);

    private void Search_Click(object sender, RoutedEventArgs e) => viewModel.OpenSearch();

    private void Back_Click(object sender, RoutedEventArgs e)
    {
        PlayUiSound(UiSound.Back);
        if (viewModel.IsSearchOpen)
            viewModel.CloseSearch();
        else
            viewModel.CloseDetail();
    }

    private void SearchResults_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.Controls.ListBox list && list.SelectedItem is SearchResultRow row)
        {
            PlayUiSound(UiSound.Select);
            viewModel.ConfirmSearchResult(row);
        }
    }

    private void PlayAll_Click(object sender, RoutedEventArgs e) => viewModel.PlayAllDetails();

    private void DetailTracks_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.Controls.ListBox list && list.SelectedItem is Dialtone.Core.Models.MusicTrack track)
            viewModel.PlayDetailTrack(track);
    }

    private void QueueTracks_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.Controls.ListBox list && list.SelectedItem is Dialtone.Core.Models.MusicTrack track)
            viewModel.SelectQueueTrack(track);
    }

    private void HistoryTracks_MouseDoubleClick(object sender, MouseButtonEventArgs e)
    {
        if (sender is System.Windows.Controls.ListBox list && list.SelectedItem is Dialtone.Core.Models.MusicTrack track)
            viewModel.SelectHistoryTrack(track);
    }

    private void Queue_Click(object sender, RoutedEventArgs e) => viewModel.ToggleQueue();

    private void History_Click(object sender, RoutedEventArgs e) => viewModel.ToggleHistory();

    private void Equalizer_Click(object sender, RoutedEventArgs e) => viewModel.ToggleEqualizer();

    private void Lyrics_Click(object sender, RoutedEventArgs e) => viewModel.ToggleLyrics();

    private void EqualizerClose_Click(object sender, RoutedEventArgs e)
    {
        PlayUiSound(UiSound.Back);
        viewModel.CloseEqualizer();
    }

    private void EqualizerReset_Click(object sender, RoutedEventArgs e) => viewModel.ResetEqualizer();

    private void LyricsClose_Click(object sender, RoutedEventArgs e)
    {
        PlayUiSound(UiSound.Back);
        viewModel.CloseLyrics();
    }

    private void LyricsLines_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (LyricsList.SelectedItem is LyricLineViewModel line)
            ScrollLyricToCenter(line);
    }

    private void LyricsLine_Click(object sender, MouseButtonEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: LyricLineViewModel line } || !line.IsSynced)
            return;

        PlayUiSound(UiSound.Select);
        viewModel.SeekToLyric(line);
        e.Handled = true;
    }

    private void Options_Click(object sender, RoutedEventArgs e) =>
        viewModel.AreQuickActionsVisible = !viewModel.AreQuickActionsVisible;

    private void AddToPlaylist_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not System.Windows.Controls.Button button) return;
        var menu = new System.Windows.Controls.ContextMenu { PlacementTarget = button };
        var create = new System.Windows.Controls.MenuItem { Header = "NEW PLAYLIST…" };
        create.Click += (_, _) => PromptForPlaylistName();
        menu.Items.Add(create);
        menu.Items.Add(new System.Windows.Controls.Separator());

        foreach (var playlist in viewModel.UserPlaylists)
        {
            var item = new System.Windows.Controls.MenuItem { Header = playlist.Name, Tag = playlist.Id };
            item.Click += (_, args) =>
            {
                if (args.OriginalSource is System.Windows.Controls.MenuItem selected && selected.Tag is string id)
                {
                    var message = viewModel.AddSelectedTracksToPlaylist(id);
                    if (message is not null)
                        System.Windows.MessageBox.Show(this, message, "Dialtone", MessageBoxButton.OK,
                            MessageBoxImage.Information);
                }
            };
            menu.Items.Add(item);
        }

        menu.IsOpen = true;
    }

    private void NewPlaylist_Click(object sender, RoutedEventArgs e) => PromptForPlaylistName();

    private void PromptForPlaylistName()
    {
        var input = new System.Windows.Controls.TextBox { MinWidth = 280, Margin = new Thickness(0, 10, 0, 16) };
        var save = new System.Windows.Controls.Button
        {
            Content = "CREATE",
            IsDefault = true,
            HorizontalAlignment = System.Windows.HorizontalAlignment.Right
        };
        var dialog = new Window
        {
            Title = "New playlist",
            Owner = this,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
            SizeToContent = SizeToContent.WidthAndHeight,
            ResizeMode = ResizeMode.NoResize,
            Background = System.Windows.Media.Brushes.Black,
            Foreground = System.Windows.Media.Brushes.White,
            Content = new StackPanel
            {
                Margin = new Thickness(22),
                Children =
                {
                    new TextBlock { Text = "PLAYLIST NAME", FontWeight = FontWeights.SemiBold },
                    input,
                    save
                }
            }
        };
        save.Click += (_, _) => dialog.DialogResult = true;
        input.KeyDown += (_, args) =>
        {
            if (args.Key == Key.Enter) dialog.DialogResult = true;
        };

        if (dialog.ShowDialog() != true) return;

        var error = viewModel.CreatePlaylist(input.Text);
        if (error is not null)
            System.Windows.MessageBox.Show(this, error, "Dialtone", MessageBoxButton.OK, MessageBoxImage.Warning);
    }

    private void Settings_Click(object sender, RoutedEventArgs e) => OpenSettings();

    private void OpenSettings()
    {
        if (new SettingsWindow { Owner = this }.ShowDialog() == true)
            viewModel.ReloadSettings();
    }

    private void Window_PreviewKeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        var focusedElement = Keyboard.FocusedElement;
        var textInputHasFocus = focusedElement is System.Windows.Controls.TextBox or PasswordBox;

        if (e.Key == Key.Escape)
        {
            PlayUiSound(UiSound.Back);
            if (viewModel.IsLyricsOpen)
                viewModel.CloseLyrics();
            else if (viewModel.IsEqualizerOpen)
                viewModel.CloseEqualizer();
            else if (viewModel.IsSearchOpen)
                viewModel.CloseSearch();
            else if (viewModel.IsDetailOpen)
                viewModel.CloseDetail();
            else if (viewModel.IsHistoryOpen)
                viewModel.IsHistoryOpen = false;
            else if (viewModel.IsQueueOpen)
                viewModel.IsQueueOpen = false;
            else
                Hide();
            e.Handled = true;
            return;
        }

        if (Keyboard.Modifiers == ModifierKeys.Control && e.Key == Key.F)
        {
            viewModel.OpenSearch();
            e.Handled = true;
            return;
        }

        if (Keyboard.Modifiers == ModifierKeys.Control && e.Key == Key.OemComma)
        {
            OpenSettings();
            e.Handled = true;
            return;
        }

        var browseKeyboardActive = viewModel.IsBrowseVisible && !viewModel.IsLyricsOpen && !viewModel.IsEqualizerOpen;
        if (browseKeyboardActive && e.Key == Key.Tab)
        {
            viewModel.MoveCategory(Keyboard.Modifiers.HasFlag(ModifierKeys.Shift) ? -1 : 1);
            e.Handled = true;
            return;
        }

        if (browseKeyboardActive && e.Key is (Key.Left or Key.Right or Key.Up or Key.Down))
        {
            if (e.Key == Key.Left)
                MoveSelection(-1);
            else if (e.Key == Key.Right)
                MoveSelection(1);
            e.Handled = true;
            return;
        }

        if (textInputHasFocus || focusedElement is System.Windows.Controls.Button or Slider) return;

        if (e.Key == Key.Space)
        {
            viewModel.TogglePlayCommand.Execute(null);
            e.Handled = true;
        }
        else if (e.Key == Key.Enter && browseKeyboardActive)
        {
            ActivateSelectedWithSound();
            e.Handled = true;
        }
    }

    private void ViewModel_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(MainWindowViewModel.Category)) return;

        AnimateCategoryIndicator();
        PlayUiSound(UiSound.Scroll);
    }

    private void AnimateCategoryIndicator()
    {
        var animation = new DoubleAnimation(
            viewModel.CategoryIndicatorOffset,
            TimeSpan.FromMilliseconds(280))
        {
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        CategoryIndicatorTransform.BeginAnimation(TranslateTransform.YProperty, animation);
    }

    private void MoveSelection(int offset)
    {
        var oldOffset = viewModel.SelectionIndicatorOffset;
        viewModel.MoveSelection(offset);
        if (viewModel.SelectionIndicatorOffset != oldOffset)
            PlayUiSound(UiSound.Scroll);
    }

    private void ActivateSelectedWithSound()
    {
        PlayUiSound(UiSound.Select);
        viewModel.ActivateSelected();
    }

    private void PlayUiSound(UiSound sound)
    {
        if (!viewModel.IsPlaying)
            uiSounds.Play(sound);
    }

    private void ScrollLyricToCenter(LyricLineViewModel line)
    {
        LyricsList.ScrollIntoView(line);
        Dispatcher.BeginInvoke(new Action(() =>
        {
            if (LyricsList.ItemContainerGenerator.ContainerFromItem(line) is not ListBoxItem container)
                return;
            var scrollViewer = FindVisualChild<ScrollViewer>(LyricsList);
            if (scrollViewer is null) return;

            var position = container.TransformToAncestor(scrollViewer).Transform(new System.Windows.Point(0, 0));
            var offset = scrollViewer.VerticalOffset + position.Y
                - Math.Max(0, (scrollViewer.ViewportHeight - container.ActualHeight) / 2);
            scrollViewer.ScrollToVerticalOffset(Math.Max(0, offset));
        }), DispatcherPriority.Background);
    }

    private void Window_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        var width = e.NewSize.Width;
        var height = e.NewSize.Height;
        if (width <= 0 || height <= 0) return;

        var scale = Math.Clamp(Math.Min(width / 1440d, height / 900d), 0.6, 1.2);
        BrowseStack.Margin = new Thickness(width * .018, height * .078, width * .018, height * .02);
        BrowseHeader.Height = Math.Max(228 * scale, height * .289);
        CarouselScale.ScaleX = scale;
        CarouselScale.ScaleY = scale;
        SelectionStrip.Width = Math.Min(185 * scale, width * .18);
        SearchView.Margin = DetailView.Margin = new Thickness(width * .033, height * .042, width * .033, height * .02);
        PlayerBar.Margin = new Thickness(width * .011, 0, width * .011, height * .013);
        LyricsPanel.Width = Math.Min(680, width * .9);
        LyricsPanel.MaxHeight = Math.Min(540, height * .78);
        EqualizerPanel.Width = Math.Min(760, width * .94);
        EqualizerPanel.MaxHeight = Math.Min(430, height * .75);
    }

    private static T? FindVisualChild<T>(DependencyObject parent) where T : DependencyObject
    {
        for (var index = 0; index < VisualTreeHelper.GetChildrenCount(parent); index++)
        {
            var child = VisualTreeHelper.GetChild(parent, index);
            if (child is T result) return result;
            if (FindVisualChild<T>(child) is { } descendant) return descendant;
        }
        return null;
    }
}
