using System.ComponentModel;
using System.Runtime.CompilerServices;
using Dialtone.Core.Services;

namespace Dialtone.ViewModels;

public sealed class SettingsViewModel : INotifyPropertyChanged
{
    private readonly SettingsStore store;
    private readonly DialtoneSettings settings;

    public event PropertyChangedEventHandler? PropertyChanged;

    public string? MusicFolder
    {
        get => settings.MusicFolder;
        set { settings.MusicFolder = value; OnChanged(); }
    }

    public bool OnlineLyrics
    {
        get => settings.OnlineLyrics;
        set { settings.OnlineLyrics = value; OnChanged(); }
    }

    public bool OnlineArtwork
    {
        get => settings.OnlineArtwork;
        set { settings.OnlineArtwork = value; OnChanged(); }
    }

    public bool MatchAlbumsOnline
    {
        get => settings.MatchAlbumsOnline;
        set { settings.MatchAlbumsOnline = value; OnChanged(); }
    }

    public string Contact
    {
        get => settings.Contact;
        set { settings.Contact = value; OnChanged(); }
    }

    public string? FanartKey
    {
        get => settings.FanartKey;
        set { settings.FanartKey = value; OnChanged(); }
    }

    public string Shortcut
    {
        get => settings.Shortcut;
        set { settings.Shortcut = value; OnChanged(); }
    }

    public SettingsViewModel(SettingsStore? store = null)
    {
        this.store = store ?? new SettingsStore();
        settings = this.store.Load();
    }

    public void Save() => store.Save(settings);

    private void OnChanged([CallerMemberName] string? property = null) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(property));
}
