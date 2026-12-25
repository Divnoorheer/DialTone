using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.CompilerServices;
using Avalonia.Threading;
using Dialtone.Core.Models;
using Dialtone.Core.Services;
using Dialtone.Linux.Services;
using LibVLCSharp.Shared;

namespace Dialtone.Linux.ViewModels;

public sealed class MainWindowViewModel : INotifyPropertyChanged, IDisposable
{
    private readonly LocalFolderCatalogProvider catalogProvider = new();
    private FileSystemWatcher? folderWatcher;
    private CancellationTokenSource? scanCancellation;
    private CancellationTokenSource? rescanDebounce;
    private string? loadedFolder;
    private string searchQuery = string.Empty;
    private int scanGeneration;
    private bool disposed;
    private LinuxAudioPlaybackService? audio;
    private IReadOnlyList<MusicTrack> catalogTracks = Array.Empty<MusicTrack>();
    private MusicTrack? selectedTrack;
    private string statusMessage = "Choose a music folder to load your library.";
    private string playbackMessage = "Choose a local music folder to play your tracks.";
    private string playPauseLabel = "PLAY";
    private double volume = 0.8;

    public ObservableCollection<MusicTrack> Tracks { get; } = [];
    public MusicTrack? SelectedTrack
    {
        get => selectedTrack;
        set
        {
            if (selectedTrack == value) return;
            selectedTrack = value;
            OnPropertyChanged();
        }
    }
    public string StatusMessage { get => statusMessage; private set => SetField(ref statusMessage, value); }
    public string PlaybackMessage { get => playbackMessage; private set => SetField(ref playbackMessage, value); }
    public string PlayPauseLabel { get => playPauseLabel; private set => SetField(ref playPauseLabel, value); }

    public event PropertyChangedEventHandler? PropertyChanged;

    public MainWindowViewModel() => SelectedTrack = Tracks.FirstOrDefault();

    public void LoadFolder(string path)
    {
        var fullPath = Path.GetFullPath(path);
        var preservePlayback = string.Equals(loadedFolder, fullPath, StringComparison.Ordinal);
        loadedFolder = fullPath;
        if (!preservePlayback)
        {
            audio?.Dispose();
            audio = null;
            PlayPauseLabel = "PLAY";
            SelectedTrack = null;
            catalogTracks = Array.Empty<MusicTrack>();
            Search(searchQuery);
        }
        ConfigureFolderWatcher(fullPath);
        StartCatalogScan(fullPath, preservePlayback);
    }

    private void ConfigureFolderWatcher(string path)
    {
        folderWatcher?.Dispose();
        folderWatcher = null;
        if (!Directory.Exists(path)) return;

        try
        {
            var watcher = new FileSystemWatcher(path)
            {
                IncludeSubdirectories = true,
                NotifyFilter = NotifyFilters.FileName | NotifyFilters.DirectoryName | NotifyFilters.LastWrite
                    | NotifyFilters.Size | NotifyFilters.CreationTime
            };
            watcher.Changed += FolderChanged;
            watcher.Created += FolderChanged;
            watcher.Deleted += FolderChanged;
            watcher.Renamed += FolderChanged;
            watcher.Error += (_, args) =>
            {
                Trace.TraceError($"Local music folder watcher failed: {args.GetException().Message}");
                Dispatcher.UIThread.Post(ScheduleAutomaticRescan);
            };
            watcher.EnableRaisingEvents = true;
            folderWatcher = watcher;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                                         or ArgumentException or PlatformNotSupportedException)
        {
            StatusMessage = $"Automatic rescan unavailable: {exception.Message}";
            Trace.TraceError(StatusMessage);
        }
    }

    private void FolderChanged(object sender, FileSystemEventArgs args) =>
        Dispatcher.UIThread.Post(ScheduleAutomaticRescan);

    private void ScheduleAutomaticRescan()
    {
        if (disposed || loadedFolder is null) return;
        rescanDebounce?.Cancel();
        var cancellation = new CancellationTokenSource();
        rescanDebounce = cancellation;
        _ = DebounceAutomaticRescanAsync(cancellation);
    }

    private async Task DebounceAutomaticRescanAsync(CancellationTokenSource cancellation)
    {
        try
        {
            await Task.Delay(TimeSpan.FromMilliseconds(900), cancellation.Token);
            if (!disposed && !cancellation.IsCancellationRequested && loadedFolder is { } path)
                StartCatalogScan(path, preservePlayback: true);
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        finally
        {
            if (ReferenceEquals(rescanDebounce, cancellation))
                rescanDebounce = null;
            cancellation.Dispose();
        }
    }

    private void StartCatalogScan(string path, bool preservePlayback)
    {
        scanCancellation?.Cancel();
        var cancellation = new CancellationTokenSource();
        scanCancellation = cancellation;
        var generation = ++scanGeneration;
        StatusMessage = "Scanning local music…";
        _ = ScanFolderAsync(path, preservePlayback, generation, cancellation);
    }

    private async Task ScanFolderAsync(
        string path,
        bool preservePlayback,
        int generation,
        CancellationTokenSource cancellation)
    {
        try
        {
            var result = await Task.Run(() => catalogProvider.Scan(path, cancellation.Token), cancellation.Token);
            if (disposed || cancellation.IsCancellationRequested || generation != scanGeneration) return;

            var previousTrack = SelectedTrack;
            catalogTracks = result.Catalog.Tracks;
            Search(searchQuery);
            var refreshedTrack = previousTrack is null
                ? null
                : catalogTracks.FirstOrDefault(track => track.Id == previousTrack.Id);
            SelectedTrack = refreshedTrack ?? (preservePlayback && audio?.HasTrack == true
                ? previousTrack
                : Tracks.FirstOrDefault());
            StatusMessage = $"{catalogTracks.Count} tracks in {path}";
            if (audio?.HasTrack != true)
                PlaybackMessage = result.Catalog.ScanNote ?? "Double-click a track to play.";
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        catch (IOException exception)
        {
            ReportScanFailure($"Couldn't scan this folder: {exception.Message}", generation);
        }
        catch (UnauthorizedAccessException exception)
        {
            ReportScanFailure($"Couldn't access this folder: {exception.Message}", generation);
        }
        catch (Exception exception)
        {
            Trace.TraceError($"Local music catalog scan failed: {exception}");
            ReportScanFailure($"Couldn't scan this folder: {exception.Message}", generation);
        }
        finally
        {
            if (ReferenceEquals(scanCancellation, cancellation))
                scanCancellation = null;
            cancellation.Dispose();
        }
    }

    private void ReportScanFailure(string message, int generation)
    {
        if (generation != scanGeneration || disposed) return;
        StatusMessage = message;
        if (audio?.HasTrack != true)
            PlaybackMessage = message;
    }

    public void Search(string query)
    {
        searchQuery = query;
        var matches = string.IsNullOrWhiteSpace(query)
            ? catalogTracks
            : catalogTracks.Where(track =>
                $"{track.Title} {track.ArtistName} {track.AlbumTitle}"
                    .Contains(query.Trim(), StringComparison.CurrentCultureIgnoreCase)).ToList();

        Tracks.Clear();
        foreach (var track in matches)
        {
            Tracks.Add(track);
        }

        if (SelectedTrack is not null && !Tracks.Contains(SelectedTrack))
        {
            SelectedTrack = Tracks.FirstOrDefault();
        }
    }

    public void PlaySelected()
    {
        if (SelectedTrack?.PlaybackPath is not { Length: > 0 } path)
        {
            PlaybackMessage = "Add a local music folder to play tracks.";
            return;
        }

        try
        {
            var player = GetAudioPlayer();
            if (player is null) return;
            player.Play(path);
            PlaybackMessage = $"Playing {SelectedTrack.Title}";
            PlayPauseLabel = "PAUSE";
        }
        catch (IOException exception)
        {
            PlaybackMessage = $"Couldn't play this file: {exception.Message}";
        }
        catch (VLCException exception)
        {
            PlaybackMessage = $"LibVLC couldn't play this file: {exception.Message}";
        }
        catch (InvalidOperationException exception)
        {
            PlaybackMessage = exception.Message;
        }
    }

    public void TogglePlayback()
    {
        if (audio?.IsPlaying == true)
        {
            audio.Pause();
            PlaybackMessage = "Paused";
            PlayPauseLabel = "PLAY";
            return;
        }

        if (audio?.HasTrack == true)
        {
            audio.Resume();
            PlaybackMessage = $"Playing {SelectedTrack?.Title}";
            PlayPauseLabel = "PAUSE";
            return;
        }

        PlaySelected();
    }

    public void SetVolume(double value)
    {
        volume = Math.Clamp(value, 0, 1);
        if (audio is not null)
        {
            audio.Volume = volume;
        }
    }

    public void Dispose()
    {
        disposed = true;
        folderWatcher?.Dispose();
        folderWatcher = null;
        rescanDebounce?.Cancel();
        scanCancellation?.Cancel();
        audio?.Dispose();
    }

    private LinuxAudioPlaybackService? GetAudioPlayer()
    {
        if (audio is not null) return audio;

        try
        {
            audio = new LinuxAudioPlaybackService { Volume = volume };
            return audio;
        }
        catch (DllNotFoundException exception)
        {
            PlaybackMessage = $"Install LibVLC to enable audio playback: {exception.Message}";
            return null;
        }
        catch (VLCException exception)
        {
            PlaybackMessage = $"LibVLC could not initialize: {exception.Message}";
            return null;
        }
    }

    private void SetField<T>(ref T field, T value, [CallerMemberName] string? propertyName = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        OnPropertyChanged(propertyName);
    }

    private void OnPropertyChanged([CallerMemberName] string? propertyName = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(propertyName));
}
