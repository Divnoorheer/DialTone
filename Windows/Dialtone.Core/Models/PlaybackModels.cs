using System.Linq;

namespace Dialtone.Core.Models;

public enum RepeatMode { Off, All, One }
public enum QueueEnqueueResult { Enqueued, AlreadyQueued }
public sealed partial class PlayerState
{
    private readonly Random random;
    private List<int> shuffleOrder = new();
    private MusicTrack? stoppedTrack;
    public List<MusicTrack> Queue { get; private set; }
    public int CurrentIndex { get; private set; }
    public bool IsPlaying { get; private set; }
    public double Progress { get; private set; }
    public HashSet<string> FavoriteTrackIds { get; } = new(StringComparer.Ordinal);
    public bool IsShuffled { get; private set; }
    public RepeatMode RepeatMode { get; private set; }
    public MusicTrack? CurrentTrack => stoppedTrack ?? (Queue.Count > CurrentIndex && CurrentIndex >= 0 ? Queue[CurrentIndex] : null);
    public bool CanClearQueue => Queue.Count > 0 && (stoppedTrack is not null || Queue.Count > 1);
    public bool IsCurrentTrackFavorite => CurrentTrack is not null && FavoriteTrackIds.Contains(CurrentTrack.Id);
    public PlayerState(IEnumerable<MusicTrack>? queue = null, Random? random = null) { Queue = queue?.ToList() ?? new(); this.random = random ?? new Random(1); }
    public void TogglePlayPause()
    {
        if (CurrentTrack is null) return;
        RestoreStoppedTrackToQueue();
        IsPlaying = !IsPlaying;
    }
    public void Play()
    {
        if (CurrentTrack is null) return;
        RestoreStoppedTrackToQueue();
        IsPlaying = true;
    }
    public void Pause() => IsPlaying = false;
    public void Select(MusicTrack track) { stoppedTrack = null; var i = Queue.FindIndex(x => x.Id == track.Id); if (i < 0) { Queue.Add(track); i = Queue.Count - 1; } CurrentIndex = i; Progress = 0; IsPlaying = true; RebuildShuffle(); }
    public void PlayTrack(MusicTrack track) => Select(track);
    public bool Next(bool automatic = false)
    {
        if (Queue.Count == 0) return false;
        if (stoppedTrack is not null)
        {
            stoppedTrack = null;
            CurrentIndex = PlayOrder[0];
            Progress = 0;
            RebuildShuffle();
            return true;
        }
        if (automatic && RepeatMode == RepeatMode.One) { Progress = 0; return true; }
        var order = PlayOrder; var pos = order.ToList().IndexOf(CurrentIndex);
        if (pos < 0) { CurrentIndex = order[0]; Progress = 0; return true; }
        if (pos + 1 < order.Count) CurrentIndex = order[pos + 1]; else if (RepeatMode == RepeatMode.All || !automatic) { if (RepeatMode == RepeatMode.Off && automatic) return false; CurrentIndex = order[0]; } else return false;
        Progress = 0; return true;
    }
    public MusicTrack? FinishCurrent()
    {
        var finishedTrack = CurrentTrack;
        if (finishedTrack is null) return null;
        var order = PlayOrder.ToList();
        var position = order.IndexOf(CurrentIndex);
        if (position < 0) return null;
        if (RepeatMode == RepeatMode.One) { stoppedTrack = null; Progress = 0; IsPlaying = true; return finishedTrack; }

        var upcoming = order.Skip(position + 1).ToList();
        if (RepeatMode == RepeatMode.All)
        {
            upcoming.AddRange(order.Take(position));
            upcoming.Add(CurrentIndex);
        }

        if (upcoming.Count == 0)
        {
            Queue = new();
            CurrentIndex = 0;
            stoppedTrack = finishedTrack;
            Progress = 0;
            IsPlaying = false;
            shuffleOrder = new();
            return finishedTrack;
        }

        stoppedTrack = null;
        Queue = upcoming.Select(index => Queue[index]).ToList();
        CurrentIndex = 0;
        Progress = 0;
        IsPlaying = Queue.Count > 0;
        shuffleOrder = IsShuffled ? Enumerable.Range(0, Queue.Count).ToList() : new();
        return finishedTrack;
    }
    public void Previous() { if (stoppedTrack is not null || Queue.Count == 0) return; if (Progress > .03) { Progress = 0; return; } var order = PlayOrder; var pos = order.ToList().IndexOf(CurrentIndex); CurrentIndex = pos > 0 ? order[pos - 1] : order[^1]; Progress = 0; }
    public void SetProgress(double value) => Progress = Math.Clamp(value, 0, 1);
    public void Advance(double seconds) { if (CurrentTrack is { Duration: > 0 }) SetProgress(Progress + seconds / CurrentTrack.Duration); }
    public void ToggleFavorite() { if (CurrentTrack is not null) ToggleFavorite(CurrentTrack); }
    public void ToggleFavorite(MusicTrack track) { if (!FavoriteTrackIds.Add(track.Id)) FavoriteTrackIds.Remove(track.Id); }
    public QueueEnqueueResult Enqueue(MusicTrack track) { if (Queue.Any(x => x.Id == track.Id)) return QueueEnqueueResult.AlreadyQueued; Queue.Add(track); if (IsShuffled) shuffleOrder.Add(Queue.Count - 1); return QueueEnqueueResult.Enqueued; }
    public void SetQueue(IEnumerable<MusicTrack> tracks, bool playingFirst) { stoppedTrack = null; Queue = tracks.ToList(); CurrentIndex = 0; Progress = 0; IsPlaying = playingFirst && Queue.Count > 0; RebuildShuffle(); }
    public void RefreshCatalog(IEnumerable<MusicTrack> tracks)
    {
        var catalog = tracks.ToDictionary(track => track.Id, StringComparer.Ordinal);
        var currentTrackId = CurrentTrack?.Id;
        var wasPlaying = IsPlaying;
        var refreshedQueue = new List<MusicTrack>();
        foreach (var (track, index) in Queue.Select((track, index) => (track, index)))
        {
            if (catalog.TryGetValue(track.Id, out var updatedTrack))
                refreshedQueue.Add(updatedTrack);
            else if (stoppedTrack is null && index == CurrentIndex)
                refreshedQueue.Add(track);
        }

        Queue = refreshedQueue;
        if (stoppedTrack is not null)
        {
            stoppedTrack = catalog.GetValueOrDefault(stoppedTrack.Id) ?? stoppedTrack;
            CurrentIndex = 0;
        }
        else
        {
            CurrentIndex = currentTrackId is null ? 0 : Queue.FindIndex(track => track.Id == currentTrackId);
            if (CurrentIndex < 0) CurrentIndex = 0;
        }
        IsPlaying = wasPlaying && CurrentTrack is not null;
        if (CurrentTrack is null) Progress = 0;
        RebuildShuffle();
    }
    public void Remove(string trackId) { var i = Queue.FindIndex(x => x.Id == trackId); if (i < 0 || (stoppedTrack is null && CurrentTrack?.Id == trackId)) return; Queue.RemoveAt(i); if (Queue.Count == 0) { CurrentIndex = 0; IsPlaying = false; Progress = 0; } else if (i < CurrentIndex) CurrentIndex--; else if (CurrentIndex >= Queue.Count) CurrentIndex = Queue.Count - 1; RebuildShuffle(); }
    public void ClearQueue()
    {
        if (CurrentTrack is not { } currentTrack)
        {
            Queue.Clear();
            stoppedTrack = null;
            CurrentIndex = 0;
            IsPlaying = false;
            Progress = 0;
            shuffleOrder = new();
            return;
        }

        Queue = [currentTrack];
        stoppedTrack = null;
        CurrentIndex = 0;
        RebuildShuffle();
    }
    public void ToggleShuffle() { IsShuffled = !IsShuffled; RebuildShuffle(); }
    public void CycleRepeat() => RepeatMode = RepeatMode switch { RepeatMode.Off => RepeatMode.All, RepeatMode.All => RepeatMode.One, _ => RepeatMode.Off };
    public IReadOnlyList<int> PlayOrder => IsShuffled && shuffleOrder.Count == Queue.Count ? shuffleOrder : Enumerable.Range(0, Queue.Count).ToList();
    private void RestoreStoppedTrackToQueue()
    {
        if (stoppedTrack is null) return;
        Queue.Insert(0, stoppedTrack);
        stoppedTrack = null;
        CurrentIndex = 0;
        Progress = 0;
        RebuildShuffle();
    }
    private void RebuildShuffle() { if (!IsShuffled || Queue.Count == 0) { shuffleOrder = new(); return; } if (stoppedTrack is not null) { shuffleOrder = Enumerable.Range(0, Queue.Count).OrderBy(_ => random.Next()).ToList(); return; } shuffleOrder = Enumerable.Range(0, Queue.Count).Where(i => i != CurrentIndex).OrderBy(_ => random.Next()).Prepend(CurrentIndex).ToList(); }
}

public sealed class EqualizerState
{
    public static readonly int[] Frequencies = { 32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 };
    public double Preamp { get; private set; }
    public bool Enabled { get; private set; }
    public double[] Bands { get; } = new double[10];
    public void SetBand(int index, double value) { if (index is >= 0 and < 10) Bands[index] = Math.Clamp(Math.Round(value * 2) / 2, -12, 12); }
    public void SetPreamp(double value) => Preamp = Math.Clamp(value, -12, 12);
    public void Toggle() => Enabled = !Enabled;
    public void Reset() { Array.Clear(Bands); Preamp = 0; }
    public void Apply(string preset) { Reset(); var values = preset.ToLowerInvariant() switch { "bass boost" => new[] { 5d, 4, 3, 1, 0, 0, 0, 0, 0, 0 }, "treble boost" => new[] { 0d, 0, 0, 0, 0, 1, 2, 3, 4, 5 }, "vocal" => new[] { -2d, -1, 1, 3, 4, 3, 1, 0, -1, -2 }, "rock" => new[] { 4d, 3, 1, -1, -2, 1, 3, 4, 4, 3 }, "pop" => new[] { -1d, 1, 3, 4, 2, -1, -2, -1, 1, 2 }, "jazz" => new[] { 3d, 2, 0, 1, -1, -1, 0, 1, 2, 3 }, "classical" => new[] { 3d, 2, 1, 0, -1, -1, 0, 1, 2, 3 }, "electronic" => new[] { 4d, 3, 1, 0, -2, 1, 2, 3, 4, 4 }, _ => new double[10] }; Array.Copy(values, Bands, 10); }
}

public sealed record LyricsContent(IReadOnlyList<LyricLine> Lines, bool IsSynced, string Source);
public static class LrcParser
{
    public static IReadOnlyList<LyricLine> Parse(string text)
    {
        var result = new List<LyricLine>(); double offset = 0;
        foreach (var raw in text.Split('\n')) { var line = raw.Trim(); var times = new List<double>(); while (line.StartsWith('[') && line.IndexOf(']') > 0) { var end = line.IndexOf(']'); var tag = line[1..end]; line = line[(end + 1)..]; if (tag.StartsWith("offset:", StringComparison.OrdinalIgnoreCase) && double.TryParse(tag[7..], out var ms)) offset = ms / 1000; else if (TryTimestamp(tag, out var t)) times.Add(t); } line = System.Text.RegularExpressions.Regex.Replace(line, @"<\d+:\d+(?:[.:]\d+)?>", "").Trim(); foreach (var t in times.Where(_ => line.Length > 0)) result.Add(new(Math.Max(0, t - offset), line)); }
        return result.OrderBy(x => x.Time).ToList();
    }
    public static bool TryTimestamp(string value, out double seconds) { seconds = 0; var p = value.Split(':'); if (p.Length is < 2 or > 3 || !double.TryParse(p[^1], out var tail)) return false; seconds = tail; for (var i = p.Length - 2; i >= 0; i--) { if (!double.TryParse(p[i], out var whole)) return false; seconds += whole * Math.Pow(60, p.Length - 2 - i + 1); } return true; }
}
