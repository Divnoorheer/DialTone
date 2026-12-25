using Dialtone.Core.Models;

namespace Dialtone.Tests;
public class PlayerStateTests
{
    [Fact] public void QueueDoesNotDuplicate() { var p = new PlayerState(); var t = MockMusicData.Tracks[0]; Assert.Equal(QueueEnqueueResult.Enqueued, p.Enqueue(t)); Assert.Equal(QueueEnqueueResult.AlreadyQueued, p.Enqueue(t)); }
    [Fact] public void RepeatOneOnlyAppliesToAutomaticAdvance() { var p = new PlayerState(MockMusicData.Tracks.Take(2)); p.Play(); p.CycleRepeat(); p.CycleRepeat(); Assert.Equal(RepeatMode.One, p.RepeatMode); Assert.True(p.Next(true)); Assert.Equal(0, p.CurrentIndex); Assert.True(p.Next(false)); Assert.Equal(1, p.CurrentIndex); }
    [Fact] public void PreviousRestartsAfterProgress() { var p = new PlayerState(MockMusicData.Tracks.Take(2)); p.Play(); p.Advance(20); p.Previous(); Assert.Equal(0, p.Progress); Assert.Equal(0, p.CurrentIndex); }
    [Fact] public void FavoritesAndProgressAreBounded() { var p = new PlayerState(MockMusicData.Tracks.Take(1)); p.Play(); p.ToggleFavorite(); p.SetProgress(2); Assert.True(p.IsCurrentTrackFavorite); Assert.Equal(1, p.Progress); }
    [Fact] public void ContextQueueStartsAtFirstTrack() { var p = new PlayerState(); p.SetQueue(MockMusicData.Tracks.Skip(2).Take(2), true); Assert.Equal("glass-frequency", p.CurrentTrack!.Id); Assert.True(p.IsPlaying); }
    [Fact] public void FinishingTrackMovesOnAndAllowsReplayToBeQueuedAtTheEnd()
    {
        var p = new PlayerState(MockMusicData.Tracks.Take(2));
        var finished = p.CurrentTrack!;
        p.Play();

        Assert.Equal(finished, p.FinishCurrent());
        Assert.Equal(new[] { MockMusicData.Tracks[1].Id }, p.Queue.Select(track => track.Id));
        Assert.True(p.IsPlaying);
        Assert.Equal(QueueEnqueueResult.Enqueued, p.Enqueue(finished));
        Assert.Equal(new[] { MockMusicData.Tracks[1].Id, finished.Id }, p.Queue.Select(track => track.Id));
    }

    [Fact] public void FinishingLastTrackLeavesItPausedOutsideTheQueueAndCanReplayIt()
    {
        var p = new PlayerState(MockMusicData.Tracks.Take(1));
        var finished = p.CurrentTrack!;
        p.Play();

        Assert.Equal(finished, p.FinishCurrent());
        Assert.Empty(p.Queue);
        Assert.Equal(finished, p.CurrentTrack);
        Assert.False(p.IsPlaying);
        Assert.Equal(0, p.Progress);

        p.TogglePlayPause();

        Assert.Equal(new[] { finished.Id }, p.Queue.Select(track => track.Id));
        Assert.Equal(finished, p.CurrentTrack);
        Assert.True(p.IsPlaying);
    }

    [Fact] public void ClearingQueueKeepsTheCurrentTrackAndPlaybackPosition()
    {
        var p = new PlayerState(MockMusicData.Tracks.Take(3));
        var current = MockMusicData.Tracks[1];
        p.PlayTrack(current);
        p.Advance(current.Duration * .4);
        Assert.True(p.CanClearQueue);

        p.ClearQueue();

        Assert.False(p.CanClearQueue);
        Assert.Equal(new[] { current.Id }, p.Queue.Select(track => track.Id));
        Assert.Equal(current, p.CurrentTrack);
        Assert.Equal(.4, p.Progress, 3);
        Assert.True(p.IsPlaying);
    }

    [Fact] public void NewTrackStartsImmediatelyAfterTheQueueEnds()
    {
        var p = new PlayerState(MockMusicData.Tracks.Take(1));
        p.Play();
        p.FinishCurrent();

        var next = MockMusicData.Tracks[1];
        p.PlayTrack(next);

        Assert.Equal(next, p.CurrentTrack);
        Assert.Equal(new[] { next.Id }, p.Queue.Select(track => track.Id));
        Assert.Equal(0, p.Progress);
        Assert.True(p.IsPlaying);
    }

    [Fact] public void FinishingTrackPreservesRepeatModes()
    {
        var repeatOne = new PlayerState(MockMusicData.Tracks.Take(2));
        repeatOne.CycleRepeat();
        repeatOne.CycleRepeat();
        var repeated = repeatOne.CurrentTrack;
        Assert.Equal(repeated, repeatOne.FinishCurrent());
        Assert.Equal(repeated, repeatOne.CurrentTrack);
        Assert.Equal(0, repeatOne.Progress);

        var repeatAll = new PlayerState(MockMusicData.Tracks.Take(3));
        repeatAll.CycleRepeat();
        Assert.NotNull(repeatAll.FinishCurrent());
        Assert.Equal(new[] { MockMusicData.Tracks[1].Id, MockMusicData.Tracks[2].Id, MockMusicData.Tracks[0].Id },
            repeatAll.Queue.Select(track => track.Id));
    }

    [Fact] public void RefreshingCatalogPreservesCurrentPlaybackAndDropsMissingUpcomingTracks()
    {
        var current = MockMusicData.Tracks[0];
        var p = new PlayerState(MockMusicData.Tracks.Take(2));
        p.Play();
        p.Advance(current.Duration * .2);

        var updated = current with { Title = "Updated title" };
        p.RefreshCatalog([updated]);

        Assert.Equal(updated, p.CurrentTrack);
        Assert.Single(p.Queue);
        Assert.Equal(.2, p.Progress, 3);
        Assert.True(p.IsPlaying);
    }
}
