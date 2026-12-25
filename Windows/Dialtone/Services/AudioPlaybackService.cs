using System.IO;
using System.Runtime.InteropServices;
using Dialtone.Core.Models;
using NAudio.Dsp;
using NAudio.Wave;

namespace Dialtone.Services;

public interface IAudioPlaybackService : IDisposable
{
    bool IsPlaying { get; }
    double CurrentTime { get; }
    double Duration { get; }
    void Play(string path); void Pause(); void Stop(); void Seek(TimeSpan position);
    void Resume();
    void SetEqualizer(EqualizerState state);
    double Volume { get; set; }
}
public sealed class AudioPlaybackService : IAudioPlaybackService
{
    private IWavePlayer? output; private WaveStream? reader;
    private EqualizerSampleProvider? equalizerProvider;
    private FadeSampleProvider? fadeProvider;
    private EqualizerState equalizer = new();
    private int playbackGeneration;
    public bool IsPlaying => output?.PlaybackState == PlaybackState.Playing;
    public double CurrentTime => reader?.CurrentTime.TotalSeconds ?? 0;
    public double Duration => reader?.TotalTime.TotalSeconds ?? 0;
    public double Volume { get => volume; set { volume = Math.Clamp(value, 0, 1); if (output is not null) output.Volume = (float)volume; } }
    private double volume = .8;
    public void Play(string path)
    {
        Stop();
        if (Path.GetExtension(path).Equals(".flac", StringComparison.OrdinalIgnoreCase))
        {
            try { reader = new MediaFoundationReader(path); }
            catch (COMException exception)
            {
                throw new NotSupportedException(
                    "Windows Media Foundation could not decode this FLAC file. Check that Windows has FLAC media support installed.",
                    exception);
            }
        }
        else
        {
            try { reader = new AudioFileReader(path); }
            catch (Exception exception) when (exception is NotSupportedException or InvalidOperationException or ArgumentException or FormatException)
            {
                reader = new MediaFoundationReader(path);
            }
        }

        ISampleProvider source = reader is AudioFileReader audioFile
            ? audioFile
            : reader.ToSampleProvider();
        equalizerProvider = new EqualizerSampleProvider(source, equalizer);
        fadeProvider = new FadeSampleProvider(equalizerProvider);
        fadeProvider.BeginFadeIn(TimeSpan.FromMilliseconds(350));
        output = new WaveOutEvent { Volume = (float)volume };
        output.Init(fadeProvider);
        output.Play();
    }
    public void Pause()
    {
        if (output is null || fadeProvider is null || !IsPlaying) return;
        var currentOutput = output;
        var generation = Interlocked.Increment(ref playbackGeneration);
        fadeProvider.BeginFadeOut(TimeSpan.FromMilliseconds(200));
        _ = PauseAfterFadeAsync(currentOutput, generation);
    }

    public void Resume()
    {
        if (output is null) return;
        Interlocked.Increment(ref playbackGeneration);
        fadeProvider?.BeginFadeIn(TimeSpan.FromMilliseconds(200));
        output.Play();
    }

    public void Stop()
    {
        Interlocked.Increment(ref playbackGeneration);
        var stoppedOutput = output;
        var stoppedReader = reader;
        var stoppedFade = fadeProvider;
        output = null;
        reader = null;
        equalizerProvider = null;
        fadeProvider = null;

        if (stoppedOutput is null) { stoppedReader?.Dispose(); return; }
        if (stoppedFade is not null && stoppedOutput.PlaybackState == PlaybackState.Playing)
        {
            stoppedFade.BeginFadeOut(TimeSpan.FromMilliseconds(250));
            _ = DisposeAfterFadeAsync(stoppedOutput, stoppedReader);
            return;
        }

        stoppedOutput.Stop();
        stoppedReader?.Dispose();
        stoppedOutput.Dispose();
    }
    public void Seek(TimeSpan position) { if (reader is not null && reader.CanSeek) reader.CurrentTime = position; }
    public void SetEqualizer(EqualizerState state)
    {
        equalizer = state;
        equalizerProvider?.SetState(state);
    }
    public void Dispose()
    {
        Interlocked.Increment(ref playbackGeneration);
        output?.Stop();
        reader?.Dispose();
        output?.Dispose();
        output = null;
        reader = null;
        equalizerProvider = null;
        fadeProvider = null;
    }

    private async Task PauseAfterFadeAsync(IWavePlayer pausedOutput, int generation)
    {
        await Task.Delay(220);
        if (generation == Volatile.Read(ref playbackGeneration)
            && ReferenceEquals(output, pausedOutput)
            && pausedOutput.PlaybackState == PlaybackState.Playing)
            pausedOutput.Pause();
    }

    private static async Task DisposeAfterFadeAsync(IWavePlayer stoppedOutput, WaveStream? stoppedReader)
    {
        await Task.Delay(275);
        stoppedOutput.Stop();
        stoppedReader?.Dispose();
        stoppedOutput.Dispose();
    }
}

internal sealed class FadeSampleProvider : ISampleProvider
{
    private sealed record FadeCommand(float Target, int Frames);

    private readonly ISampleProvider source;
    private FadeCommand? nextCommand;
    private float gain = 1;
    private float target = 1;
    private int framesRemaining;

    public WaveFormat WaveFormat => source.WaveFormat;

    public FadeSampleProvider(ISampleProvider source) => this.source = source;

    public void BeginFadeIn(TimeSpan duration) => BeginFade(1, duration);
    public void BeginFadeOut(TimeSpan duration) => BeginFade(0, duration);

    public int Read(float[] buffer, int offset, int count)
    {
        var samplesRead = source.Read(buffer, offset, count);
        var command = Interlocked.Exchange(ref nextCommand, null);
        if (command is not null)
        {
            target = command.Target;
            framesRemaining = command.Frames;
        }

        var channels = WaveFormat.Channels;
        for (var index = 0; index < samplesRead; index += channels)
        {
            if (framesRemaining > 0)
            {
                gain += (target - gain) / framesRemaining;
                framesRemaining--;
            }
            else
            {
                gain = target;
            }

            var frameEnd = Math.Min(index + channels, samplesRead);
            for (var channelIndex = index; channelIndex < frameEnd; channelIndex++)
                buffer[offset + channelIndex] *= gain;
        }
        return samplesRead;
    }

    private void BeginFade(float targetGain, TimeSpan duration)
    {
        var frames = (int)Math.Clamp(duration.TotalSeconds * WaveFormat.SampleRate, 1, int.MaxValue);
        Interlocked.Exchange(ref nextCommand, new FadeCommand(targetGain, frames));
    }
}

internal sealed class EqualizerSampleProvider : ISampleProvider
{
    private sealed record Configuration(bool Enabled, float Preamp, float[] Gains);

    private readonly ISampleProvider source;
    private readonly object configurationLock = new();
    private Configuration configuration;
    private int configurationVersion;
    private int appliedVersion = -1;
    private BiQuadFilter[][] filters = [];
    private float preampGain = 1;

    public WaveFormat WaveFormat => source.WaveFormat;

    public EqualizerSampleProvider(ISampleProvider source, EqualizerState state)
    {
        this.source = source;
        configuration = Snapshot(state);
    }

    public void SetState(EqualizerState state)
    {
        lock (configurationLock)
        {
            configuration = Snapshot(state);
            configurationVersion++;
        }
    }

    public int Read(float[] buffer, int offset, int count)
    {
        var samplesRead = source.Read(buffer, offset, count);
        ApplyPendingConfiguration();
        if (!configuration.Enabled || (filters.Length == 0 && preampGain == 1))
            return samplesRead;

        var channels = WaveFormat.Channels;
        for (var index = 0; index < samplesRead; index++)
        {
            var sample = buffer[offset + index];
            foreach (var filter in filters[index % channels])
                sample = filter.Transform(sample);
            buffer[offset + index] = sample * preampGain;
        }
        return samplesRead;
    }

    private void ApplyPendingConfiguration()
    {
        Configuration snapshot;
        int version;
        lock (configurationLock)
        {
            version = configurationVersion;
            if (version == appliedVersion) return;
            snapshot = configuration;
        }

        var sampleRate = WaveFormat.SampleRate;
        filters = snapshot.Enabled
            ? Enumerable.Range(0, WaveFormat.Channels)
                .Select(_ => snapshot.Gains
                    .Select((gain, index) => (gain, index))
                    .Where(item => item.gain != 0 && Dialtone.Core.Models.EqualizerState.Frequencies[item.index] < sampleRate * .49)
                    .Select(item => CreateFilter(sampleRate, item.index, item.gain))
                    .ToArray())
                .ToArray()
            : [];
        preampGain = snapshot.Enabled ? (float)Math.Pow(10, snapshot.Preamp / 20) : 1;
        appliedVersion = version;
    }

    private static BiQuadFilter CreateFilter(int sampleRate, int index, float gain)
    {
        var frequency = Dialtone.Core.Models.EqualizerState.Frequencies[index];
        return index switch
        {
            0 => BiQuadFilter.LowShelf(sampleRate, frequency, 1, gain),
            9 => BiQuadFilter.HighShelf(sampleRate, frequency, 1, gain),
            _ => BiQuadFilter.PeakingEQ(sampleRate, frequency, 1, gain)
        };
    }

    private static Configuration Snapshot(EqualizerState state) =>
        new(state.Enabled, (float)state.Preamp, state.Bands.Select(value => (float)value).ToArray());
}
