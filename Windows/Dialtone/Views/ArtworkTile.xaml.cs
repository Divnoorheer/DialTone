using System.IO;
using System.Windows.Controls;
using System.Windows.Media.Imaging;

namespace Dialtone.Views;

public partial class ArtworkTile : System.Windows.Controls.UserControl
{
    public ArtworkTile() { InitializeComponent(); }
    public async Task SetArtworkAsync(byte[]? bytes) { if (bytes is null) return; await Dispatcher.InvokeAsync(() => { using var stream = new MemoryStream(bytes); var image = new BitmapImage(); image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.StreamSource = stream; image.EndInit(); Artwork.Source = image; }); }
}
