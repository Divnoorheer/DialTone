namespace Dialtone.Core.Models;

/// Service-facing partial surface for the platform-neutral playback state.
public sealed partial class PlayerState
{
    public bool AdvanceClock(double seconds) { Advance(seconds); return Progress < 1; }
    public bool FinishTrack() => Next(true);
}
