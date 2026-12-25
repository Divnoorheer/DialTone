using LibVLCSharp.Shared;

namespace Dialtone.Linux.Services;

public sealed class LinuxAudioPlaybackService : IDisposable
{
    private readonly LibVLC libVlc;
    private readonly MediaPlayer player;
    private double volume = 0.8;
    private bool hasTrack;

    public bool IsPlaying => player.IsPlaying;
    public bool HasTrack => hasTrack;
    public double Volume
    {
        get => volume;
        set
        {
            volume = Math.Clamp(value, 0, 1);
            player.Volume = (int)Math.Round(volume * 100);
        }
    }

    public LinuxAudioPlaybackService()
    {
        LibVLCSharp.Shared.Core.Initialize();
        libVlc = new LibVLC("--no-video");
        player = new MediaPlayer(libVlc) { Volume = (int)(volume * 100) };
    }

    public void Play(string path)
    {
        if (!File.Exists(path))
        {
            throw new FileNotFoundException("The selected audio file no longer exists.", path);
        }

        player.Stop();
        using var media = new Media(libVlc, path, FromType.FromPath);
        if (!player.Play(media))
        {
            throw new InvalidOperationException("LibVLC could not start playback for the selected file.");
        }

        hasTrack = true;
    }

    public void Pause() => player.Pause();
    public void Resume() => player.Play();

    public void Dispose()
    {
        player.Stop();
        player.Dispose();
        libVlc.Dispose();
    }
}
