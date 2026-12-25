using Dialtone.Core.Models;
using Dialtone.Core.Services;

namespace Dialtone.Tests;
public class ArtworkAndLyricsTests
{
    [Fact] public async Task MissingArtworkUsesDefaultTileState() { var service = new ArtworkService(cacheDirectory: Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString())); var result = await service.ForTrackAsync(MockMusicData.Tracks[0]); Assert.Equal("default", result.Source); }
    [Fact] public void LrcParserHandlesMultipleTimesAndOffset() { var lines = LrcParser.Parse("[offset:1000]\n[00:10.00][00:12.00] hello"); Assert.Equal(9, lines[0].Time, 3); Assert.Equal(2, lines.Count); }
    [Fact] public void LrcParserDropsWordTimestamps() => Assert.Equal("hello world", LrcParser.Parse("[00:01.00]<00:01.00>hello <00:02.00>world")[0].Text);
}
