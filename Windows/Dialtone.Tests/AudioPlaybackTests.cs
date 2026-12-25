using Dialtone.Core.Models;

namespace Dialtone.Tests;
public class AudioPlaybackTests
{
    [Fact] public void ProgressAdvancesByTrackDuration() { var p = new PlayerState(MockMusicData.Tracks.Take(1)); p.Play(); p.Advance(107); Assert.Equal(.5, p.Progress, 2); }
    [Fact] public void ShuffleKeepsCurrentTrackFirst() { var p = new PlayerState(MockMusicData.Tracks); p.Play(); p.ToggleShuffle(); Assert.Equal(0, p.PlayOrder[0]); Assert.Equal(p.Queue.Count, p.PlayOrder.Count); }
}
