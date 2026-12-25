using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.CompilerServices;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dialtone.Core.Models;
using Dialtone.Core.Services;
using Dialtone.Services;

namespace Dialtone.ViewModels;

public sealed class RelayCommand(Action execute, Func<bool>? canExecute = null) : ICommand
{
    public event EventHandler? CanExecuteChanged;
    public bool CanExecute(object? parameter) => canExecute?.Invoke() ?? true;
    public void Execute(object? parameter) => execute();
    public void Refresh() => CanExecuteChanged?.Invoke(this, EventArgs.Empty);
}

public sealed class EqualizerBandViewModel(int frequency, Action<double> setValue) : INotifyPropertyChanged
{
    private double value;

    public event PropertyChangedEventHandler? PropertyChanged;
    public string FrequencyLabel => frequency >= 1000 ? $"{frequency / 1000}K" : frequency.ToString();
    public double Value
    {
        get => value;
        set
        {
            var next = Math.Clamp(Math.Round(value * 2) / 2, -12, 12);
            if (this.value == next) return;
            this.value = next;
            setValue(next);
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Value)));
        }
    }

    public void SetFromState(double next)
    {
        value = next;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(Value)));
    }
}

public sealed class LyricLineViewModel(LyricLine line, int index, bool isSynced) : INotifyPropertyChanged
{
    private bool isCurrent;

    public event PropertyChangedEventHandler? PropertyChanged;
    public LyricLine Line { get; } = line;
    public string Text => Line.Text;
    public bool IsSynced { get; } = isSynced;
    public bool IsCurrent
    {
        get => isCurrent;
        set
        {
            if (isCurrent == value) return;
            isCurrent = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(IsCurrent)));
        }
    }

    public int Index { get; } = index;
}

public sealed class BrowseTile(object value, int sourceIndex, bool isSelected) : INotifyPropertyChanged
{
    private readonly object value = value;
    private ImageSource? artworkImage;

    public event PropertyChangedEventHandler? PropertyChanged;
    public object Value => value;
    public int SourceIndex { get; } = sourceIndex;
    public bool IsSelected { get; } = isSelected;
    public ImageSource? ArtworkImage
    {
        get => artworkImage;
        private set
        {
            artworkImage = value;
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(ArtworkImage)));
        }
    }
    public string Title => value switch
    {
        MusicTrack track => track.Title,
        MusicAlbum album => album.Title,
        MusicArtist artist => artist.Name,
        MusicGenre genre => genre.Name,
        MusicPlaylist playlist => playlist.Name,
        _ => string.Empty
    };
    public string AccentHex => value switch
    {
        MusicTrack track => track.AccentHex,
        MusicAlbum album => album.AccentHex,
        MusicArtist artist => artist.AccentHex,
        MusicGenre genre => genre.AccentHex,
        MusicPlaylist playlist => playlist.AccentHex,
        _ => "#514779"
    };
    public string KindLabel => value switch
    {
        MusicTrack => "SONG",
        MusicAlbum => "ALBUM",
        MusicArtist => "ARTIST",
        MusicGenre => "GENRE",
        MusicPlaylist => "PLAYLIST",
        _ => "MUSIC"
    };

    public void SetArtwork(byte[]? data)
    {
        ArtworkImage = CreateArtworkImage(data);
    }

    public static ImageSource? CreateArtworkImage(byte[]? data)
    {
        if (data is null || data.Length == 0) return null;
        try
        {
            using var stream = new MemoryStream(data, writable: false);
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.StreamSource = stream;
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (Exception exception) when (exception is IOException or NotSupportedException or InvalidOperationException or FormatException)
        {
            Trace.TraceError($"Could not decode artwork: {exception.Message}");
            return null;
        }
    }
}

public sealed record SearchResultRow(MusicSearchResult Result)
{
    public string Title => Result.Title;
    public string Subtitle => Result.Subtitle;
    public string AccentHex => Result.AccentHex;
    public string ResultType => Result switch
    {
        MusicSearchResult.Playlist => "PLAYLIST",
        MusicSearchResult.Album => "ALBUM",
        MusicSearchResult.Artist => "ARTIST",
        _ => "SONG"
    };
}

public sealed class MainWindowViewModel : INotifyPropertyChanged, IDisposable
{
    private readonly MusicCatalogService catalog = new();
    private readonly PlayerState player;
    private readonly SettingsStore settingsStore = new();
    private readonly IAudioPlaybackService audioPlayback = new AudioPlaybackService();
    private readonly ArtworkService artworkService = new();
    private readonly PlaylistStore playlistStore = new();
    private readonly EqualizerState equalizer = new();
    private readonly Dictionary<string, byte[]?> artworkCache = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Task<byte[]?>> pendingArtwork = new(StringComparer.Ordinal);
    private FileSystemWatcher? localFolderWatcher;
    private CancellationTokenSource? catalogLoadCancellation;
    private CancellationTokenSource? autoRescanCancellation;
    private int catalogLoadGeneration;
    private bool disposed;
    private LyricsService? lyricsService;
    private DialtoneSettings settings;
    private CancellationTokenSource? lyricsLoadCancellation;
    private BrowseCategory category = BrowseCategory.Songs;
    private object? selectedItem;
    private object? detailItem;
    private string searchText = "";
    private int selectionIndex;
    private int carouselSelectedIndex;
    private bool isSearchOpen;
    private bool isDetailOpen;
    private bool isQueueOpen;
    private bool isHistoryOpen;
    private bool areQuickActionsVisible;
    private bool isRefreshingCarousel;
    private bool isLyricsOpen;
    private bool isEqualizerOpen;
    private string lyricsStatus = "PLAY A SONG TO VIEW LYRICS";
    private string lyricsSource = "";
    private string? lyricsTrackId;
    private string selectedEqualizerPreset = "Flat";
    private IReadOnlyList<LyricLine> lyricContent = Array.Empty<LyricLine>();
    private bool lyricsAreSynced;
    private string? loadedAudioTrackId;
    private string? loadedAudioPath;
    private string? playbackError;
    private string catalogStatus = "";
    private ImageSource? currentTrackArtworkImage;

    public event PropertyChangedEventHandler? PropertyChanged;
    public ObservableCollection<BrowseCategory> Categories { get; } = new(Enum.GetValues<BrowseCategory>());
    public ObservableCollection<BrowseTile> CarouselTiles { get; } = new();
    public ObservableCollection<SearchResultRow> SearchResults { get; } = new();
    public ObservableCollection<MusicTrack> DetailTracks { get; } = new();
    public ObservableCollection<MusicTrack> QueueTracks { get; } = new();
    public ObservableCollection<MusicTrack> HistoryTracks { get; } = new();
    public ObservableCollection<LyricLineViewModel> LyricsLines { get; } = new();
    public ObservableCollection<EqualizerBandViewModel> EqualizerBands { get; } = new();
    public ObservableCollection<string> EqualizerPresets { get; } =
        ["Flat", "Bass Boost", "Treble Boost", "Vocal", "Rock", "Pop", "Jazz", "Classical", "Electronic", "Custom"];

    public BrowseCategory Category
    {
        get => category;
        set
        {
            if (category == value) return;
            category = value;
            CloseLyrics();
            CloseEqualizer();
            areQuickActionsVisible = false;
            catalog.SetCategory(value);
            selectionIndex = 0;
            selectedItem = null;
            isDetailOpen = false;
            OnChanged(nameof(Category));
            OnChanged(nameof(CategoryIndicatorOffset));
            RefreshCarousel();
            NotifyBrowse();
        }
    }

    public string SearchText
    {
        get => searchText;
        set
        {
            if (searchText == value) return;
            searchText = value;
            RefreshSearch();
            OnChanged();
        }
    }

    public int CarouselSelectedIndex
    {
        get => carouselSelectedIndex;
        set
        {
            if (isRefreshingCarousel || value == carouselSelectedIndex || !CarouselTiles.Any()) return;
            SelectCarouselTile(CarouselTiles[Math.Clamp(value, 0, CarouselTiles.Count - 1)]);
        }
    }
    public bool IsSearchOpen { get => isSearchOpen; private set { isSearchOpen = value; NotifyBrowse(); } }
    public bool IsDetailOpen { get => isDetailOpen; private set { isDetailOpen = value; NotifyBrowse(); } }
    public bool IsBrowseVisible => !IsSearchOpen && !IsDetailOpen;
    public bool IsLyricsOpen
    {
        get => isLyricsOpen;
        private set { if (isLyricsOpen == value) return; isLyricsOpen = value; OnChanged(); }
    }
    public bool IsEqualizerOpen
    {
        get => isEqualizerOpen;
        private set { if (isEqualizerOpen == value) return; isEqualizerOpen = value; OnChanged(); }
    }
    public string LyricsStatus { get => lyricsStatus; private set { lyricsStatus = value; OnChanged(); } }
    public string LyricsSource { get => lyricsSource; private set { lyricsSource = value; OnChanged(); } }
    public double Volume
    {
        get => audioPlayback.Volume;
        set
        {
            var next = Math.Clamp(value, 0, 1);
            if (Math.Abs(audioPlayback.Volume - next) < .001) return;
            audioPlayback.Volume = next;
            settings.Volume = next;
            PersistSettings();
            OnChanged();
        }
    }
    public int CurrentLyricIndex => lyricsAreSynced
        ? LyricsTimeline.CurrentIndex((CurrentTrack?.Duration ?? 0) * Progress, lyricContent) ?? -1
        : -1;
    public bool IsEqualizerEnabled
    {
        get => equalizer.Enabled;
        set
        {
            if (equalizer.Enabled == value) return;
            equalizer.Toggle();
            ApplyEqualizer();
            OnChanged();
        }
    }
    public double EqualizerPreamp
    {
        get => equalizer.Preamp;
        set
        {
            equalizer.SetPreamp(value);
            settings.EqualizerPreamp = equalizer.Preamp;
            ApplyEqualizer();
            OnChanged();
        }
    }
    public string SelectedEqualizerPreset
    {
        get => selectedEqualizerPreset;
        set
        {
            if (selectedEqualizerPreset == value) return;
            selectedEqualizerPreset = value;
            if (value != "Custom")
            {
                if (value == "Flat") equalizer.Reset();
                else equalizer.Apply(value);
                SyncEqualizerBands();
                ApplyEqualizer();
            }
            OnChanged();
        }
    }
    public bool IsQueueOpen
    {
        get => isQueueOpen;
        set
        {
            if (isQueueOpen == value) return;
            isQueueOpen = value;
            if (value) IsHistoryOpen = false;
            OnChanged();
        }
    }
    public bool IsHistoryOpen
    {
        get => isHistoryOpen;
        set
        {
            if (isHistoryOpen == value) return;
            isHistoryOpen = value;
            if (value) IsQueueOpen = false;
            OnChanged();
        }
    }
    public bool AreQuickActionsVisible
    {
        get => areQuickActionsVisible;
        set
        {
            if (areQuickActionsVisible == value) return;
            areQuickActionsVisible = value;
            OnChanged();
            OnChanged(nameof(OptionsActionLabel));
        }
    }
    public string OptionsActionLabel => AreQuickActionsVisible ? "CLOSE OPTIONS" : "OPTIONS";
    public MusicTrack? CurrentTrack => player.CurrentTrack;
    public ImageSource? CurrentTrackArtworkImage => currentTrackArtworkImage;
    public string CurrentTrackTitle => CurrentTrack?.Title ?? "Nothing playing";
    public bool IsPlaying => player.IsPlaying;
    public bool IsFavorite => player.IsCurrentTrackFavorite;
    public bool IsShuffled => player.IsShuffled;
    public string RepeatMode => player.RepeatMode switch
    {
        Dialtone.Core.Models.RepeatMode.All => "REPEAT ALL",
        Dialtone.Core.Models.RepeatMode.One => "REPEAT ONE",
        _ => "REPEAT OFF"
    };
    public double Progress
    {
        get => player.Progress;
        set
        {
            player.SetProgress(value);
            if (audioPlayback.Duration > 0)
                audioPlayback.Seek(TimeSpan.FromSeconds(audioPlayback.Duration * player.Progress));
            OnChanged();
            OnChanged(nameof(ProgressTime));
            UpdateLyricsHighlight();
        }
    }
    public string DurationTime => FormatTime(player.CurrentTrack?.Duration ?? 0);
    public string ProgressTime => FormatTime((player.CurrentTrack?.Duration ?? 0) * player.Progress);
    public double SelectionIndicatorOffset
    {
        get
        {
            var count = BrowseItems().Count;
            return count > 1 ? 167 * (double)selectionIndex / (count - 1) : 83.5;
        }
    }
    public double CategoryIndicatorOffset => Math.Max(0, Categories.IndexOf(Category)) * 38 + 6;
    public string PreviewTitle => selectedItem is null
        ? category == BrowseCategory.LikedSongs ? "NO LIKED SONGS YET"
            : catalog.Catalog.Tracks.Count == 0 ? "NO MUSIC FOUND"
            : "SELECT A SONG"
        : ItemTitle(selectedItem);
    public string PreviewSubtitle => selectedItem is null
        ? category == BrowseCategory.LikedSongs ? "FAVORITE A TRACK TO ADD IT HERE"
            : catalog.Catalog.Tracks.Count == 0
                ? catalogStatus : "YOUR MUSIC, IN FOCUS"
        : ItemSubtitle(selectedItem);
    public bool HasSelectedItem => selectedItem is not null;
    public bool IsTrackSelected => selectedItem is MusicTrack;
    public bool IsPlaylistCategory => category == BrowseCategory.Playlists;
    public string DetailTitle => detailItem is null ? "" : ItemTitle(detailItem);
    public string DetailSubtitle => detailItem is null ? "" : ItemSubtitle(detailItem);
    public string DetailKind => detailItem switch
    {
        MusicAlbum => "ALBUM",
        MusicArtist => "ARTIST",
        MusicGenre => "GENRE",
        MusicPlaylist => "PLAYLIST",
        _ => "SONGS"
    };
    public string StatusText
    {
        get
        {
            if (playbackError is not null) return playbackError;
            if (catalogStatus.StartsWith("MUSIC FOLDER ", StringComparison.Ordinal)
                || catalogStatus.StartsWith("MUSIC SCAN FAILED", StringComparison.Ordinal)
                || catalogStatus.StartsWith("AUTOMATIC RESCAN UNAVAILABLE", StringComparison.Ordinal))
                return catalogStatus;
            if (player.CurrentTrack is null)
                return catalog.Catalog.Tracks.Count == 0 ? catalogStatus : "CHOOSE A SONG TO BEGIN";
            return player.IsPlaying
                ? $"NOW PLAYING  /  {player.CurrentTrack.Title.ToUpperInvariant()}"
                : $"PAUSED  /  {player.CurrentTrack.Title.ToUpperInvariant()}";
        }
    }
    public bool IsSelectedFavorite => selectedItem is MusicTrack track && player.FavoriteTrackIds.Contains(track.Id);
    public string FavoriteActionLabel => IsSelectedFavorite ? "♥  LIKED" : "♡  LIKE";
    public string QueueActionLabel => selectedItem is MusicTrack track && player.Queue.Any(item => item.Id == track.Id)
        ? "REMOVE FROM QUEUE"
        : "ADD TO QUEUE";
    public bool CanClearQueue => player.CanClearQueue;

    public ICommand TogglePlayCommand { get; }
    public ICommand NextCommand { get; }
    public ICommand PreviousCommand { get; }
    public ICommand FavoriteCommand { get; }
    public ICommand ShuffleCommand { get; }
    public ICommand RepeatCommand { get; }
    public ICommand PlaySelectedCommand { get; }
    public ICommand QueueSelectedCommand { get; }
    public ICommand ClearQueueCommand { get; }
    public ICommand FavoriteSelectedCommand { get; }
    public ICommand ClearHistoryCommand { get; }

    public MainWindowViewModel()
    {
        settings = settingsStore.Load();
        settings.RecentlyPlayedTrackIds ??= [];
        var initialCatalog = new MusicCatalog([], [], [], []);
        catalog.SetCatalog(initialCatalog);
        catalog.SetCategory(category);
        player = new PlayerState(initialCatalog.Tracks);
        player.FavoriteTrackIds.UnionWith(settings.FavoriteTrackIds);
        audioPlayback.Volume = settings.Volume;
        if (settings.EqualizerEnabled) equalizer.Toggle();
        equalizer.SetPreamp(settings.EqualizerPreamp);
        for (var index = 0; index < EqualizerState.Frequencies.Length; index++)
        {
            if (settings.Equalizer.TryGetValue(
                    EqualizerState.Frequencies[index].ToString(System.Globalization.CultureInfo.InvariantCulture),
                    out var gain))
                equalizer.SetBand(index, gain);
        }
        audioPlayback.SetEqualizer(equalizer);
        if (equalizer.Bands.Any(gain => gain != 0))
            selectedEqualizerPreset = "Custom";

        for (var index = 0; index < EqualizerState.Frequencies.Length; index++)
        {
            var bandIndex = index;
            var band = new EqualizerBandViewModel(
                EqualizerState.Frequencies[index],
                value =>
                {
                    equalizer.SetBand(bandIndex, value);
                    selectedEqualizerPreset = "Custom";
                    OnChanged(nameof(SelectedEqualizerPreset));
                    ApplyEqualizer();
                });
            band.SetFromState(equalizer.Bands[index]);
            EqualizerBands.Add(band);
        }
        TogglePlayCommand = new RelayCommand(() => { player.TogglePlayPause(); NotifyPlayer(); });
        NextCommand = new RelayCommand(() => { player.Next(); NotifyPlayer(); });
        PreviousCommand = new RelayCommand(() => { player.Previous(); NotifyPlayer(); });
        FavoriteCommand = new RelayCommand(ToggleCurrentFavorite);
        ShuffleCommand = new RelayCommand(() => { player.ToggleShuffle(); NotifyPlayer(); });
        RepeatCommand = new RelayCommand(() => { player.CycleRepeat(); NotifyPlayer(); });
        PlaySelectedCommand = new RelayCommand(PlaySelected);
        QueueSelectedCommand = new RelayCommand(ToggleSelectedQueue);
        ClearQueueCommand = new RelayCommand(() => { player.ClearQueue(); NotifyPlayer(); });
        FavoriteSelectedCommand = new RelayCommand(ToggleSelectedFavorite);
        ClearHistoryCommand = new RelayCommand(ClearPlaybackHistory);
        RefreshCarousel();
        SyncQueue();
        SyncHistory();
        ConfigureLocalFolderWatcher(settings.MusicFolder);
        StartCatalogScan(settings.MusicFolder, replaceQueue: true);
    }

    public void TickPlayback(double elapsed)
    {
        if (!player.IsPlaying || CurrentTrack is not { } track) return;

        if (!string.IsNullOrWhiteSpace(track.PlaybackPath))
        {
            if (audioPlayback.Duration <= 0) return;
            if (!audioPlayback.IsPlaying && audioPlayback.CurrentTime >= audioPlayback.Duration - .05)
            {
                AdvancePlayback();
                return;
            }
            player.SetProgress(audioPlayback.CurrentTime / audioPlayback.Duration);
        }
        else
        {
            player.Advance(elapsed);
        }

        if (player.Progress >= 1)
        {
            AdvancePlayback();
            return;
        }

        OnChanged(nameof(Progress));
        OnChanged(nameof(ProgressTime));
        UpdateLyricsHighlight();
    }

    public void ReloadSettings()
    {
        var updated = settingsStore.Load();
        updated.RecentlyPlayedTrackIds ??= [];
        var sourceChanged = settings.Source != updated.Source || settings.MusicFolder != updated.MusicFolder;
        var artworkSettingsChanged = settings.OnlineArtwork != updated.OnlineArtwork || settings.FanartKey != updated.FanartKey;
        var lyricsSettingsChanged = settings.OnlineLyrics != updated.OnlineLyrics;
        settings = updated;
        SyncHistory();
        audioPlayback.Volume = settings.Volume;
        if (equalizer.Enabled != settings.EqualizerEnabled) equalizer.Toggle();
        equalizer.Reset();
        equalizer.SetPreamp(settings.EqualizerPreamp);
        for (var index = 0; index < EqualizerState.Frequencies.Length; index++)
        {
            if (settings.Equalizer.TryGetValue(
                    EqualizerState.Frequencies[index].ToString(System.Globalization.CultureInfo.InvariantCulture),
                    out var gain))
                equalizer.SetBand(index, gain);
        }
        audioPlayback.SetEqualizer(equalizer);
        SyncEqualizerBands();
        OnChanged(nameof(Volume));

        if (!sourceChanged)
        {
            if (artworkSettingsChanged)
            {
                artworkCache.Clear();
                RefreshCarousel();
            }
            if (lyricsSettingsChanged && IsLyricsOpen)
                _ = LoadLyricsAsync(CurrentTrack);
            return;
        }

        audioPlayback.Stop();
        loadedAudioTrackId = null;
        loadedAudioPath = null;
        artworkCache.Clear();
        catalog.SetCatalog(new MusicCatalog([], [], [], []));
        catalog.SetCategory(category);
        player.FavoriteTrackIds.Clear();
        player.FavoriteTrackIds.UnionWith(settings.FavoriteTrackIds);
        player.SetQueue([], false);
        SyncHistory();
        selectionIndex = 0;
        selectedItem = null;
        IsDetailOpen = false;
        RefreshCarousel();
        NotifyPlayer();
        ConfigureLocalFolderWatcher(settings.MusicFolder);
        StartCatalogScan(settings.MusicFolder, replaceQueue: true);
        if (IsLyricsOpen)
            _ = LoadLyricsAsync(CurrentTrack);
    }

    private static (MusicCatalog Catalog, string Status) ScanCatalog(string? folder, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(folder) || !Directory.Exists(folder))
            return (new MusicCatalog([], [], [], []), "CHOOSE A MUSIC FOLDER IN SETTINGS");

        try
        {
            var scan = new LocalFolderCatalogProvider().Scan(folder, cancellationToken);
            return (scan.Catalog, scan.Catalog.ScanNote
                ?? (scan.Catalog.Tracks.Count == 0 ? "NO SUPPORTED MUSIC FILES FOUND" : ""));
        }
        catch (OperationCanceledException) { throw; }
        catch (IOException exception)
        {
            return (new MusicCatalog([], [], [], []), $"MUSIC FOLDER COULD NOT BE READ: {exception.Message}");
        }
        catch (UnauthorizedAccessException exception)
        {
            return (new MusicCatalog([], [], [], []), $"MUSIC FOLDER ACCESS DENIED: {exception.Message}");
        }
    }

    private void ConfigureLocalFolderWatcher(string? folder)
    {
        localFolderWatcher?.Dispose();
        localFolderWatcher = null;
        if (string.IsNullOrWhiteSpace(folder) || !Directory.Exists(folder)) return;

        try
        {
            var watcher = new FileSystemWatcher(folder)
            {
                IncludeSubdirectories = true,
                NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite
                    | NotifyFilters.Size | NotifyFilters.CreationTime
            };
            watcher.Changed += WatchedFolderChanged;
            watcher.Created += WatchedFolderChanged;
            watcher.Deleted += WatchedFolderChanged;
            watcher.Renamed += WatchedFolderChanged;
            watcher.Error += (_, args) =>
            {
                Trace.TraceError($"Local music folder watcher failed: {args.GetException().Message}");
                ScheduleAutomaticRescan();
            };
            watcher.EnableRaisingEvents = true;
            localFolderWatcher = watcher;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                                         or ArgumentException or PlatformNotSupportedException)
        {
            catalogStatus = $"AUTOMATIC RESCAN UNAVAILABLE: {exception.Message}";
            Trace.TraceError(catalogStatus);
            OnChanged(nameof(StatusText));
            OnChanged(nameof(PreviewSubtitle));
        }
    }

    private void WatchedFolderChanged(object sender, FileSystemEventArgs args) => ScheduleAutomaticRescan();

    private void ScheduleAutomaticRescan()
    {
        var dispatcher = System.Windows.Application.Current?.Dispatcher;
        if (dispatcher is null) return;
        if (!dispatcher.CheckAccess())
        {
            _ = dispatcher.BeginInvoke(new Action(ScheduleAutomaticRescan));
            return;
        }

        if (disposed || string.IsNullOrWhiteSpace(settings.MusicFolder)) return;
        autoRescanCancellation?.Cancel();
        var cancellation = new CancellationTokenSource();
        autoRescanCancellation = cancellation;
        _ = DebounceAutomaticRescanAsync(cancellation);
    }

    private async Task DebounceAutomaticRescanAsync(CancellationTokenSource cancellation)
    {
        try
        {
            await Task.Delay(TimeSpan.FromMilliseconds(900), cancellation.Token);
            if (!disposed && !cancellation.IsCancellationRequested)
                StartCatalogScan(settings.MusicFolder, replaceQueue: false);
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(autoRescanCancellation, cancellation))
                autoRescanCancellation = null;
            cancellation.Dispose();
        }
    }

    private void StartCatalogScan(string? folder, bool replaceQueue)
    {
        if (disposed) return;
        catalogLoadCancellation?.Cancel();
        var cancellation = new CancellationTokenSource();
        catalogLoadCancellation = cancellation;
        var generation = ++catalogLoadGeneration;
        if (!string.IsNullOrWhiteSpace(folder) && Directory.Exists(folder))
        {
            catalogStatus = "SCANNING LOCAL MUSIC…";
            OnChanged(nameof(PreviewSubtitle));
            OnChanged(nameof(StatusText));
        }

        _ = LoadCatalogAsync(folder, replaceQueue, generation, cancellation);
    }

    private async Task LoadCatalogAsync(
        string? folder,
        bool replaceQueue,
        int generation,
        CancellationTokenSource cancellation)
    {
        try
        {
            var result = await Task.Run(() => ScanCatalog(folder, cancellation.Token), cancellation.Token);
            if (cancellation.IsCancellationRequested || generation != catalogLoadGeneration) return;
            if (!replaceQueue && (result.Status.StartsWith("MUSIC FOLDER ", StringComparison.Ordinal)
                                  || result.Status == "CHOOSE A MUSIC FOLDER IN SETTINGS"))
            {
                catalogStatus = result.Status;
                OnChanged(nameof(PreviewSubtitle));
                OnChanged(nameof(StatusText));
                return;
            }

            catalogStatus = result.Status;
            var selectedItemId = CatalogItemId(selectedItem);
            catalog.SetCatalog(result.Catalog);
            catalog.SetCategory(category);
            if (replaceQueue)
            {
                player.SetQueue(result.Catalog.Tracks, false);
                selectionIndex = 0;
                selectedItem = null;
                IsDetailOpen = false;
                detailItem = null;
                DetailTracks.Clear();
            }
            else
            {
                player.RefreshCatalog(result.Catalog.Tracks);
                selectedItem = ResolveCatalogItem(selectedItem);
                detailItem = ResolveCatalogItem(detailItem);
                if (IsDetailOpen && detailItem is null)
                    CloseDetail();
                else if (detailItem is not null)
                {
                    DetailTracks.Clear();
                    foreach (var track in TracksForItem(detailItem))
                        DetailTracks.Add(track);
                }

                if (IsSearchOpen)
                {
                    RefreshSearch();
                    selectionIndex = SearchResults.Count == 0 ? 0 : Math.Clamp(selectionIndex, 0, SearchResults.Count - 1);
                }
                else if (selectedItemId is not null)
                {
                    var refreshedIndex = BrowseItems().FindIndex(item => CatalogItemId(item) == selectedItemId);
                    if (refreshedIndex >= 0)
                        selectionIndex = refreshedIndex;
                    else
                    {
                        selectedItem = null;
                        selectionIndex = 0;
                    }
                }
            }
            SyncHistory();
            RefreshCarousel();
            NotifyPlayer();
            if (IsLyricsOpen)
                _ = LoadLyricsAsync(CurrentTrack);
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (Exception exception)
        {
            Trace.TraceError($"Local music catalog scan failed: {exception}");
            if (generation == catalogLoadGeneration)
            {
                catalogStatus = $"MUSIC SCAN FAILED: {exception.Message}";
                OnChanged(nameof(PreviewSubtitle));
                OnChanged(nameof(StatusText));
            }
        }
        finally
        {
            if (ReferenceEquals(catalogLoadCancellation, cancellation))
                catalogLoadCancellation = null;
            cancellation.Dispose();
        }
    }

    private object? ResolveCatalogItem(object? item) => item switch
    {
        MusicTrack track => catalog.Catalog.Tracks.FirstOrDefault(candidate => candidate.Id == track.Id),
        MusicAlbum album => catalog.Catalog.Albums.FirstOrDefault(candidate => candidate.Id == album.Id),
        MusicArtist artist => catalog.Catalog.Artists.FirstOrDefault(candidate => candidate.Id == artist.Id),
        MusicGenre genre => catalog.Catalog.Genres.FirstOrDefault(candidate => candidate.Id == genre.Id),
        MusicPlaylist musicPlaylist => catalog.Catalog.Playlists.FirstOrDefault(candidate => candidate.Id == musicPlaylist.Id)
            ?? playlistStore.Playlists.Select(AsMusicPlaylist).FirstOrDefault(candidate => candidate.Id == musicPlaylist.Id),
        UserPlaylist userPlaylist => playlistStore.Playlists.FirstOrDefault(candidate => candidate.Id == userPlaylist.Id),
        _ => item
    };

    private static string? CatalogItemId(object? item) => item switch
    {
        MusicTrack track => track.Id,
        MusicAlbum album => album.Id,
        MusicArtist artist => artist.Id,
        MusicGenre genre => genre.Id,
        MusicPlaylist playlist => playlist.Id,
        UserPlaylist playlist => playlist.Id,
        _ => null
    };

    private void AdvancePlayback()
    {
        var finishedTrack = player.FinishCurrent();
        if (finishedTrack is not null)
            RecordPlayedTrack(finishedTrack);
        NotifyPlayer();
        if (finishedTrack is not null && player.Queue.Count == 0 && player.CurrentTrack?.Id == finishedTrack.Id
            && !string.IsNullOrWhiteSpace(finishedTrack.PlaybackPath))
            audioPlayback.Seek(TimeSpan.Zero);
    }

    private void SyncAudioPlayback()
    {
        if (CurrentTrack is not { PlaybackPath: { Length: > 0 } path } track)
        {
            if (loadedAudioTrackId is not null) audioPlayback.Stop();
            loadedAudioTrackId = null;
            loadedAudioPath = null;
            if (playbackError is not null)
            {
                playbackError = null;
                OnChanged(nameof(StatusText));
            }
            return;
        }

        if (!File.Exists(path))
        {
            audioPlayback.Stop();
            loadedAudioTrackId = null;
            loadedAudioPath = null;
            SetPlaybackError($"AUDIO FILE NOT FOUND: {Path.GetFileName(path)}");
            return;
        }

        if (loadedAudioTrackId != track.Id || loadedAudioPath != path)
        {
            audioPlayback.Stop();
            try
            {
                audioPlayback.Play(path);
            }
            catch (IOException exception)
            {
                SetPlaybackError($"COULD NOT PLAY {track.Title}: {exception.Message}");
                return;
            }
            catch (UnauthorizedAccessException exception)
            {
                SetPlaybackError($"AUDIO FILE ACCESS DENIED: {exception.Message}");
                return;
            }
            catch (InvalidOperationException exception)
            {
                SetPlaybackError($"COULD NOT PLAY {track.Title}: {exception.Message}");
                return;
            }
            catch (ArgumentException exception)
            {
                SetPlaybackError($"COULD NOT PLAY {track.Title}: {exception.Message}");
                return;
            }
            catch (NotSupportedException exception)
            {
                SetPlaybackError($"UNSUPPORTED AUDIO FILE: {exception.Message}");
                return;
            }

            loadedAudioTrackId = track.Id;
            loadedAudioPath = path;
            if (!player.IsPlaying) audioPlayback.Pause();
            if (player.Progress > 0)
                audioPlayback.Seek(TimeSpan.FromSeconds(audioPlayback.Duration * player.Progress));
            SetPlaybackError(null);
            return;
        }

        if (!player.IsPlaying)
        {
            if (audioPlayback.IsPlaying) audioPlayback.Pause();
            return;
        }

        if (!audioPlayback.IsPlaying)
        {
            if (player.Progress >= 1) player.SetProgress(0);
            audioPlayback.Seek(TimeSpan.FromSeconds(audioPlayback.Duration * player.Progress));
            audioPlayback.Resume();
            SetPlaybackError(null);
        }
    }

    private void SetPlaybackError(string? error)
    {
        if (playbackError == error) return;
        playbackError = error;
        OnChanged(nameof(StatusText));
    }

    private void ApplyEqualizer()
    {
        audioPlayback.SetEqualizer(equalizer);
        settings.EqualizerEnabled = equalizer.Enabled;
        settings.EqualizerPreamp = equalizer.Preamp;
        settings.Equalizer = EqualizerState.Frequencies
            .Select((frequency, index) => new KeyValuePair<string, double>(
                frequency.ToString(System.Globalization.CultureInfo.InvariantCulture),
                equalizer.Bands[index]))
            .ToDictionary(pair => pair.Key, pair => pair.Value);
        PersistSettings();
    }

    private void PersistSettings()
    {
        try
        {
            settings.Volume = audioPlayback.Volume;
            settings.FavoriteTrackIds = player.FavoriteTrackIds.Order(StringComparer.Ordinal).ToList();
            settingsStore.Save(settings);
        }
        catch (IOException exception)
        {
            SetPlaybackError($"SETTINGS COULD NOT BE SAVED: {exception.Message}");
        }
        catch (UnauthorizedAccessException exception)
        {
            SetPlaybackError($"SETTINGS ACCESS DENIED: {exception.Message}");
        }
    }

    public void SelectCarouselTile(BrowseTile? tile)
    {
        if (isRefreshingCarousel || tile is null || tile.SourceIndex == selectionIndex) return;
        selectionIndex = tile.SourceIndex;
        selectedItem = tile.Value;
        areQuickActionsVisible = false;
        RefreshCarousel();
        NotifyBrowse();
    }

    public void MoveSelection(int offset)
    {
        var items = BrowseItems();
        if (items.Count == 0) return;
        selectionIndex = (selectionIndex + offset % items.Count + items.Count) % items.Count;
        selectedItem = items[selectionIndex];
        areQuickActionsVisible = false;
        RefreshCarousel();
        NotifyBrowse();
    }

    public void MoveCategory(int offset)
    {
        if (Categories.Count == 0) return;
        var index = Categories.IndexOf(Category);
        Category = Categories[(index + offset % Categories.Count + Categories.Count) % Categories.Count];
    }

    public void ToggleLyrics()
    {
        if (IsLyricsOpen)
        {
            CloseLyrics();
            return;
        }

        IsEqualizerOpen = false;
        IsLyricsOpen = true;
        _ = LoadLyricsAsync(CurrentTrack);
    }

    public void ToggleEqualizer()
    {
        IsEqualizerOpen = !IsEqualizerOpen;
        if (IsEqualizerOpen) CloseLyrics();
    }

    public void CloseLyrics()
    {
        IsLyricsOpen = false;
        CancelLyricsLoad();
    }

    public void CloseEqualizer() => IsEqualizerOpen = false;

    public void ResetEqualizer()
    {
        equalizer.Reset();
        foreach (var band in EqualizerBands) band.SetFromState(0);
        EqualizerPreamp = 0;
        SelectedEqualizerPreset = "Flat";
    }

    public void SeekToLyric(LyricLineViewModel? line)
    {
        if (line is null || !line.IsSynced || CurrentTrack is not { Duration: > 0 } track) return;
        Progress = line.Line.Time / track.Duration;
    }

    public void OpenSearch()
    {
        CloseLyrics();
        CloseEqualizer();
        IsDetailOpen = false;
        IsSearchOpen = true;
        AreQuickActionsVisible = false;
        SearchText = "";
        SearchBoxFocusRequested?.Invoke();
    }

    public event Action? SearchBoxFocusRequested;

    public void CloseSearch()
    {
        IsSearchOpen = false;
        SearchText = "";
        RefreshCarousel();
    }

    public void ConfirmSearchResult(SearchResultRow? row)
    {
        if (row is null) return;
        switch (row.Result)
        {
            case MusicSearchResult.Track track:
                player.PlayTrack(track.Value);
                IsSearchOpen = false;
                break;
            case MusicSearchResult.Album album:
                OpenDetail(album.Value);
                break;
            case MusicSearchResult.Artist artist:
                OpenDetail(artist.Value);
                break;
            case MusicSearchResult.Playlist playlist:
                OpenDetail(playlist.Value);
                break;
        }
        NotifyPlayer();
    }

    public IReadOnlyList<MusicTrack> TracksForSelectedItem() =>
        selectedItem is null ? Array.Empty<MusicTrack>() : TracksForItem(selectedItem).ToList();

    public IReadOnlyList<UserPlaylist> UserPlaylists => playlistStore.Playlists;

    public string? AddSelectedTracksToPlaylist(string playlistId)
    {
        var tracks = TracksForSelectedItem();
        if (tracks.Count == 0) return "Choose a song, album, artist, genre, or playlist first.";

        var added = tracks.Count(track => playlistStore.Add(playlistId, track.Id));
        if (added == 0) return "Those songs are already in that playlist.";
        return $"Added {added} song{(added == 1 ? "" : "s")} to the playlist.";
    }

    public string? CreatePlaylist(string name)
    {
        var (created, error) = playlistStore.Create(name);
        if (error is not null) return error switch
        {
            PlaylistError.EmptyName => "Enter a playlist name.",
            PlaylistError.NameTooLong => "Playlist names can be up to 60 characters.",
            PlaylistError.DuplicateName => "A playlist with that name already exists.",
            _ => "The playlist could not be created."
        };

        if (created is not null)
        {
            var tracks = TracksForSelectedItem();
            foreach (var track in tracks) playlistStore.Add(created.Id, track.Id);
            RefreshCarousel();
            OnChanged(nameof(UserPlaylists));
        }
        return null;
    }

    public void ActivateSelected()
    {
        if (selectedItem is null) return;
        if (selectedItem is MusicTrack track)
        {
            player.PlayTrack(track);
            NotifyPlayer();
            return;
        }
        OpenDetail(selectedItem);
    }

    public void OpenDetail(object item)
    {
        CloseLyrics();
        CloseEqualizer();
        AreQuickActionsVisible = false;
        detailItem = item;
        DetailTracks.Clear();
        var tracks = item switch
        {
            MusicAlbum album => TracksFor(album.TrackIds),
            MusicArtist artist => catalog.Catalog.Tracks.Where(track => track.ArtistId == artist.Id),
            MusicGenre genre => TracksFor(genre.TrackIds),
            MusicPlaylist playlist => TracksFor(playlist.TrackIds),
            UserPlaylist playlist => TracksFor(playlist.TrackIds),
            _ => Array.Empty<MusicTrack>()
        };
        foreach (var track in tracks) DetailTracks.Add(track);
        IsSearchOpen = false;
        IsDetailOpen = true;
    }

    public void CloseDetail()
    {
        IsDetailOpen = false;
        detailItem = null;
    }

    public void PlayAllDetails()
    {
        if (DetailTracks.Count == 0) return;
        player.SetQueue(DetailTracks, true);
        NotifyPlayer();
    }

    public void PlayDetailTrack(MusicTrack? track)
    {
        if (track is null) return;
        var index = DetailTracks.IndexOf(track);
        if (index < 0) return;
        player.SetQueue(DetailTracks.Skip(index).Concat(DetailTracks.Take(index)), true);
        NotifyPlayer();
    }

    private void PlaySelected()
    {
        if (selectedItem is MusicTrack track)
            player.PlayTrack(track);
        else
            ActivateSelected();
        NotifyPlayer();
    }

    private void ToggleSelectedQueue()
    {
        if (selectedItem is not MusicTrack track) return;
        if (player.Queue.Any(item => item.Id == track.Id) && player.CurrentTrack?.Id != track.Id)
            player.Remove(track.Id);
        else
            player.Enqueue(track);
        SyncQueue();
        OnChanged(nameof(QueueActionLabel));
        OnChanged(nameof(CanClearQueue));
    }

    private void ToggleSelectedFavorite()
    {
        if (selectedItem is MusicTrack track)
            player.ToggleFavorite(track);
        PersistSettings();
        NotifyPlayer();
        RefreshLikedSongs();
        OnChanged(nameof(FavoriteActionLabel));
    }

    private void ToggleCurrentFavorite()
    {
        player.ToggleFavorite();
        PersistSettings();
        NotifyPlayer();
        RefreshLikedSongs();
    }

    private void RefreshLikedSongs()
    {
        if (category != BrowseCategory.LikedSongs) return;
        selectedItem = null;
        RefreshCarousel();
    }

    public void ToggleQueue() => IsQueueOpen = !IsQueueOpen;

    public void ToggleHistory() => IsHistoryOpen = !IsHistoryOpen;

    public void SelectQueueTrack(MusicTrack? track)
    {
        if (track is null) return;
        player.PlayTrack(track);
        NotifyPlayer();
    }

    public void SelectHistoryTrack(MusicTrack? track)
    {
        if (track is null) return;
        IsHistoryOpen = false;
        player.PlayTrack(track);
        NotifyPlayer();
    }

    private void RecordPlayedTrack(MusicTrack track)
    {
        settings.RecentlyPlayedTrackIds ??= [];
        settings.RecentlyPlayedTrackIds.RemoveAll(id => id == track.Id);
        settings.RecentlyPlayedTrackIds.Insert(0, track.Id);
        if (settings.RecentlyPlayedTrackIds.Count > 100)
            settings.RecentlyPlayedTrackIds.RemoveRange(100, settings.RecentlyPlayedTrackIds.Count - 100);
        SyncHistory();
        PersistSettings();
    }

    private void ClearPlaybackHistory()
    {
        if (settings.RecentlyPlayedTrackIds.Count == 0) return;
        settings.RecentlyPlayedTrackIds.Clear();
        SyncHistory();
        PersistSettings();
    }

    private IEnumerable<MusicTrack> TracksFor(IEnumerable<string> ids)
    {
        var index = catalog.Catalog.Tracks.ToDictionary(track => track.Id);
        return ids.Where(index.ContainsKey).Select(id => index[id]);
    }

    private void RefreshSearch()
    {
        SearchResults.Clear();
        if (!string.IsNullOrWhiteSpace(SearchText))
        {
            var localPlaylists = playlistStore.Playlists.Select(AsMusicPlaylist).ToArray();
            var playlistCatalog = new MusicCatalog([], [], [], localPlaylists);
            foreach (var result in playlistCatalog.Search(SearchText).Concat(catalog.Catalog.Search(SearchText)))
                SearchResults.Add(new SearchResultRow(result));
        }
    }

    private void RefreshCarousel()
    {
        var items = BrowseItems();
        if (items.Count == 0)
        {
            selectionIndex = 0;
            selectedItem = null;
        }
        else
        {
            selectionIndex = Math.Clamp(selectionIndex, 0, items.Count - 1);
            selectedItem ??= items[selectionIndex];
        }

        var start = items.Count >= 5 ? -2 : -selectionIndex;
        var end = items.Count >= 5 ? 2 : items.Count - selectionIndex - 1;
        isRefreshingCarousel = true;
        CarouselTiles.Clear();
        for (var offset = start; offset <= end; offset++)
        {
            if (items.Count == 0) break;
            var sourceIndex = items.Count >= 5
                ? (selectionIndex + offset + items.Count) % items.Count
                : selectionIndex + offset;
            CarouselTiles.Add(new BrowseTile(items[sourceIndex], sourceIndex, sourceIndex == selectionIndex));
            _ = LoadTileArtworkAsync(CarouselTiles[^1]);
        }
        carouselSelectedIndex = items.Count >= 5 ? 2 : selectionIndex;
        isRefreshingCarousel = false;
        OnChanged(nameof(CarouselSelectedIndex));
        OnChanged(nameof(SelectionIndicatorOffset));
        OnChanged(nameof(CategoryIndicatorOffset));
        OnChanged(nameof(PreviewTitle));
        OnChanged(nameof(PreviewSubtitle));
        OnChanged(nameof(HasSelectedItem));
        OnChanged(nameof(IsTrackSelected));
        OnChanged(nameof(IsPlaylistCategory));
        OnChanged(nameof(QueueActionLabel));
        OnChanged(nameof(FavoriteActionLabel));
        OnChanged(nameof(IsSelectedFavorite));
        OnChanged(nameof(OptionsActionLabel));
        NotifyBrowse();
    }

    private async Task LoadTileArtworkAsync(BrowseTile tile)
    {
        var track = TracksForItem(tile.Value).FirstOrDefault();
        if (track is null) return;

        try
        {
            var data = await GetArtworkDataAsync(track);
            tile.SetArtwork(data);
            if (CurrentTrack?.Id == track.Id)
                UpdateCurrentTrackArtwork(data);
        }
        catch (IOException exception)
        {
            LogArtworkFailure(track, exception);
        }
        catch (UnauthorizedAccessException exception)
        {
            LogArtworkFailure(track, exception);
        }
        catch (OperationCanceledException exception)
        {
            LogArtworkFailure(track, exception);
        }
    }

    private async Task LoadCurrentTrackArtworkAsync(MusicTrack track)
    {
        try
        {
            var data = await GetArtworkDataAsync(track);
            if (CurrentTrack?.Id == track.Id)
                UpdateCurrentTrackArtwork(data);
        }
        catch (IOException exception)
        {
            LogArtworkFailure(track, exception);
        }
        catch (UnauthorizedAccessException exception)
        {
            LogArtworkFailure(track, exception);
        }
        catch (OperationCanceledException exception)
        {
            LogArtworkFailure(track, exception);
        }
    }

    private async Task<byte[]?> GetArtworkDataAsync(MusicTrack track)
    {
        if (artworkCache.TryGetValue(track.Id, out var data)) return data;
        if (!pendingArtwork.TryGetValue(track.Id, out var request))
        {
            request = LoadArtworkDataAsync(track);
            pendingArtwork[track.Id] = request;
        }

        try
        {
            data = await request;
            artworkCache[track.Id] = data;
            return data;
        }
        finally
        {
            pendingArtwork.Remove(track.Id);
        }
    }

    private static void LogArtworkFailure(MusicTrack track, Exception exception) =>
        Trace.TraceError($"Could not load artwork for {track.Title}: {exception.Message}");

    private async Task<byte[]?> LoadArtworkDataAsync(MusicTrack track)
    {
        var onlineEnabled = settings.Source == "Local Music Folder" && settings.OnlineArtwork;
        var result = await artworkService.FindOnlineAsync(track, settings.FanartKey, onlineEnabled);
        return result.Data;
    }

    private void UpdateCurrentTrackArtwork(byte[]? knownData = null)
    {
        if (knownData is null && CurrentTrack is { } track)
            artworkCache.TryGetValue(track.Id, out knownData);

        currentTrackArtworkImage = BrowseTile.CreateArtworkImage(knownData);
        OnChanged(nameof(CurrentTrackArtworkImage));
    }

    private void SyncQueue()
    {
        QueueTracks.Clear();
        foreach (var track in player.Queue) QueueTracks.Add(track);
    }

    private void SyncHistory()
    {
        HistoryTracks.Clear();
        var index = catalog.Catalog.Tracks.ToDictionary(track => track.Id, StringComparer.Ordinal);
        foreach (var trackId in settings.RecentlyPlayedTrackIds.Distinct(StringComparer.Ordinal))
        {
            if (index.TryGetValue(trackId, out var track))
                HistoryTracks.Add(track);
        }
    }

    private List<object> BrowseItems() => category switch
    {
        BrowseCategory.Playlists => playlistStore.Playlists.Select(AsMusicPlaylist).Cast<object>()
            .Concat(catalog.Catalog.Playlists.Cast<object>()).ToList(),
        BrowseCategory.LikedSongs => catalog.Catalog.Tracks
            .Where(track => player.FavoriteTrackIds.Contains(track.Id)).Cast<object>().ToList(),
        _ => catalog.ItemsFor(category).ToList()
    };

    private IEnumerable<MusicTrack> TracksForItem(object item) => item switch
    {
        MusicTrack track => [track],
        MusicAlbum album => TracksFor(album.TrackIds),
        MusicArtist artist => catalog.Catalog.Tracks.Where(track => track.ArtistId == artist.Id),
        MusicGenre genre => TracksFor(genre.TrackIds),
        MusicPlaylist playlist => TracksFor(playlist.TrackIds),
        UserPlaylist playlist => TracksFor(playlist.TrackIds),
        _ => Array.Empty<MusicTrack>()
    };

    private MusicPlaylist AsMusicPlaylist(UserPlaylist playlist) =>
        new(playlist.Id, playlist.Name, $"{playlist.TrackIds.Count} songs", playlist.TrackIds,
            "#8D7BFF", (int)(MusicCatalogService.StableHash(playlist.Id) % 997));

    private static string ItemTitle(object item) => item switch
    {
        MusicTrack track => track.Title,
        MusicAlbum album => album.Title,
        MusicArtist artist => artist.Name,
        MusicGenre genre => genre.Name,
        MusicPlaylist playlist => playlist.Name,
        _ => string.Empty
    };

    private static string ItemSubtitle(object item) => item switch
    {
        MusicTrack track => $"{track.ArtistName}  ·  {track.AlbumTitle}",
        MusicAlbum album => album.ArtistName,
        MusicArtist artist => artist.Genre,
        MusicGenre genre => $"{genre.TrackIds.Count} TRACKS",
        MusicPlaylist playlist => playlist.Description,
        _ => string.Empty
    };

    private static string FormatTime(double seconds)
    {
        var time = TimeSpan.FromSeconds(Math.Max(0, seconds));
        return $"{(int)time.TotalMinutes}:{time.Seconds:00}";
    }

    private void NotifyPlayer()
    {
        SyncAudioPlayback();
        OnChanged(nameof(CurrentTrack));
        UpdateCurrentTrackArtwork();
        if (CurrentTrack is { } track)
            _ = LoadCurrentTrackArtworkAsync(track);
        OnChanged(nameof(CurrentTrackTitle));
        OnChanged(nameof(IsPlaying));
        OnChanged(nameof(IsFavorite));
        OnChanged(nameof(IsShuffled));
        OnChanged(nameof(RepeatMode));
        OnChanged(nameof(Progress));
        OnChanged(nameof(CurrentLyricIndex));
        OnChanged(nameof(EqualizerPreamp));
        OnChanged(nameof(ProgressTime));
        OnChanged(nameof(DurationTime));
        OnChanged(nameof(StatusText));
        OnChanged(nameof(FavoriteActionLabel));
        OnChanged(nameof(IsSelectedFavorite));
        OnChanged(nameof(QueueActionLabel));
        OnChanged(nameof(CanClearQueue));
        OnChanged(nameof(OptionsActionLabel));
        OnChanged(nameof(Volume));
        SyncQueue();
        if (IsLyricsOpen && CurrentTrack?.Id != lyricsTrackId)
            _ = LoadLyricsAsync(CurrentTrack);
    }

    private async Task LoadLyricsAsync(MusicTrack? track)
    {
        CancelLyricsLoad();
        LyricsLines.Clear();
        LyricsSource = "";
        lyricContent = Array.Empty<LyricLine>();
        lyricsAreSynced = false;
        OnChanged(nameof(CurrentLyricIndex));
        lyricsTrackId = track?.Id;

        if (track is null)
        {
            LyricsStatus = "PLAY A SONG TO VIEW LYRICS";
            return;
        }

        var cancellation = new CancellationTokenSource();
        lyricsLoadCancellation = cancellation;
        LyricsStatus = "LOOKING UP LYRICS…";
        try
        {
            var onlineEnabled = settings.OnlineLyrics;
            lyricsService ??= new LyricsService();
            var content = await lyricsService.GetAsync(track, onlineEnabled, cancellation.Token);
            if (cancellation.IsCancellationRequested || CurrentTrack?.Id != track.Id) return;

            if (content is null || content.Lines.Count == 0)
            {
                LyricsStatus = onlineEnabled ? "NO LYRICS FOUND" : "ONLINE LYRICS ARE DISABLED IN SETTINGS";
                return;
            }

            SetLyrics(content);
            LyricsStatus = content.IsSynced ? "CLICK A LINE TO SEEK" : "PLAIN LYRICS · NOT SYNCED";
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
        {
        }
        catch (OperationCanceledException)
        {
            LyricsStatus = "LYRICS LOOKUP TIMED OUT";
        }
        catch (IOException exception)
        {
            LyricsStatus = $"LOCAL LYRICS COULD NOT BE READ: {exception.Message}";
        }
        catch (UnauthorizedAccessException exception)
        {
            LyricsStatus = $"LYRICS ACCESS DENIED: {exception.Message}";
        }
        finally
        {
            if (ReferenceEquals(lyricsLoadCancellation, cancellation))
            {
                lyricsLoadCancellation.Dispose();
                lyricsLoadCancellation = null;
            }
        }
    }

    private void CancelLyricsLoad()
    {
        lyricsLoadCancellation?.Cancel();
        lyricsLoadCancellation?.Dispose();
        lyricsLoadCancellation = null;
    }

    private void SetLyrics(LyricsContent content)
    {
        lyricContent = content.Lines;
        lyricsAreSynced = content.IsSynced;
        LyricsLines.Clear();
        for (var index = 0; index < content.Lines.Count; index++)
            LyricsLines.Add(new LyricLineViewModel(content.Lines[index], index, content.IsSynced));
        LyricsSource = content.Source.ToUpperInvariant();
        UpdateLyricsHighlight();
    }

    private void UpdateLyricsHighlight()
    {
        var current = CurrentLyricIndex;
        foreach (var line in LyricsLines)
            line.IsCurrent = line.Index == current;
        OnChanged(nameof(CurrentLyricIndex));
    }

    private void SyncEqualizerBands()
    {
        for (var index = 0; index < EqualizerBands.Count; index++)
            EqualizerBands[index].SetFromState(equalizer.Bands[index]);
        OnChanged(nameof(EqualizerPreamp));
    }

    public void Dispose()
    {
        disposed = true;
        localFolderWatcher?.Dispose();
        localFolderWatcher = null;
        autoRescanCancellation?.Cancel();
        catalogLoadCancellation?.Cancel();
        CancelLyricsLoad();
        audioPlayback.Dispose();
    }

    private void NotifyBrowse()
    {
        OnChanged(nameof(IsBrowseVisible));
        OnChanged(nameof(IsSearchOpen));
        OnChanged(nameof(IsDetailOpen));
        OnChanged(nameof(PreviewTitle));
        OnChanged(nameof(PreviewSubtitle));
        OnChanged(nameof(DetailTitle));
        OnChanged(nameof(DetailSubtitle));
        OnChanged(nameof(DetailKind));
    }

    private void OnChanged([CallerMemberName] string? name = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
