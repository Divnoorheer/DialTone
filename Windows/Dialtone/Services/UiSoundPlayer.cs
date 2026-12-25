using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using NAudio;
using NAudio.Wave;

namespace Dialtone.Services;

public enum UiSound
{
    Back,
    Scroll,
    Select
}

public sealed class UiSoundPlayer : IDisposable
{
    private readonly ConcurrentDictionary<WaveOutEvent, AudioFileReader> activePlayers = new();
    private volatile bool disposed;

    public void Play(UiSound sound)
    {
        if (disposed) return;

        var fileName = sound switch
        {
            UiSound.Back => "back ui.wav",
            UiSound.Scroll => "scroll.wav",
            UiSound.Select => "select.wav",
            _ => throw new ArgumentOutOfRangeException(nameof(sound), sound, "Unknown UI sound")
        };
        var path = Path.Combine(AppContext.BaseDirectory, "Resources", fileName);
        if (!File.Exists(path))
        {
            Trace.TraceError($"Dialtone UI sound not found: {path}");
            return;
        }

        AudioFileReader? reader = null;
        WaveOutEvent? output = null;
        try
        {
            reader = new AudioFileReader(path);
            output = new WaveOutEvent();
            output.PlaybackStopped += OnPlaybackStopped;
            output.Init(reader);
            activePlayers.TryAdd(output, reader);
            output.Play();
        }
        catch (Exception exception) when (
            exception is IOException or InvalidOperationException or ArgumentException or MmException)
        {
            Trace.TraceError($"Could not play Dialtone UI sound '{fileName}': {exception}");
            if (output is not null)
            {
                output.PlaybackStopped -= OnPlaybackStopped;
                if (activePlayers.TryRemove(output, out var activeReader))
                    reader = activeReader;
                output.Dispose();
            }
            reader?.Dispose();
        }
    }

    private void OnPlaybackStopped(object? sender, StoppedEventArgs e)
    {
        if (sender is not WaveOutEvent output || !activePlayers.TryRemove(output, out var reader))
            return;

        output.PlaybackStopped -= OnPlaybackStopped;
        output.Dispose();
        reader.Dispose();
        if (e.Exception is not null)
            Trace.TraceError($"Dialtone UI sound playback failed: {e.Exception}");
    }

    public void Dispose()
    {
        disposed = true;
        foreach (var (output, _) in activePlayers.ToArray())
        {
            output.PlaybackStopped -= OnPlaybackStopped;
            if (!activePlayers.TryRemove(output, out var reader)) continue;
            output.Dispose();
            reader.Dispose();
        }
    }
}
