using System.IO.Pipes;

namespace Dialtone.Services;

public sealed class DiscordPresenceService
{
    public bool Enabled { get; set; }
    public string? ApplicationId { get; set; }
    public async Task<bool> TryConnectAsync(CancellationToken cancellationToken = default)
    {
        if (!Enabled || string.IsNullOrWhiteSpace(ApplicationId) || !ulong.TryParse(ApplicationId, out _)) return false;
        try { using var pipe = new NamedPipeClientStream(".", "discord-ipc-0", PipeDirection.InOut, PipeOptions.Asynchronous); await pipe.ConnectAsync(200, cancellationToken); return pipe.IsConnected; } catch { return false; }
    }
}
