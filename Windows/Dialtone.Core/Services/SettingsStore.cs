using System.Text.Json;

namespace Dialtone.Core.Services;

public sealed class DialtoneSettings
{
    public string Source { get; set; } = "Local Music Folder";
    public string? MusicFolder { get; set; }
    public bool OnlineLyrics { get; set; } = true;
    public bool OnlineArtwork { get; set; } = true;
    public bool MatchAlbumsOnline { get; set; }
    public string Contact { get; set; } = "Dialtone music player";
    public string? FanartKey { get; set; }
    public string Shortcut { get; set; } = "Alt+Q";
    public double Volume { get; set; } = .8;
    public bool EqualizerEnabled { get; set; } = true;
    public double EqualizerPreamp { get; set; }
    public Dictionary<string, double> Equalizer { get; set; } = new();
    public List<string> FavoriteTrackIds { get; set; } = [];
    public List<string> RecentlyPlayedTrackIds { get; set; } = [];
}
public sealed class SettingsStore
{
    private readonly string path;
    private readonly JsonSerializerOptions options = new(JsonSerializerDefaults.Web) { WriteIndented = true };
    public SettingsStore(string? directory = null) { var root = directory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Dialtone"); Directory.CreateDirectory(root); path = Path.Combine(root, "settings.json"); }
    public DialtoneSettings Load()
    {
        try
        {
            var settings = File.Exists(path)
                ? JsonSerializer.Deserialize<DialtoneSettings>(File.ReadAllText(path), options) ?? new()
                : new();
            settings.Source = "Local Music Folder";
            return settings;
        }
        catch (JsonException)
        {
            return new();
        }
    }
    public void Save(DialtoneSettings settings) => File.WriteAllText(path, JsonSerializer.Serialize(settings, options));
}
