# Dialtone Linux port

The Linux app is a separate Avalonia desktop target that reuses the platform-neutral `Windows/Dialtone.Core` models and local music catalog. It does not run the WPF app under Wine and does not change the macOS or Windows applications.

The initial implementation provides a native Linux window, local music-folder scanning, searching, and playback through the system's LibVLC installation. Local folders are watched recursively and rescanned in the background after changes settle; same-folder refreshes preserve the active player and selection. Linux desktop integration (MPRIS media controls, global shortcuts, and Discord Rich Presence) is not implemented yet.

## Build and run

The current host is macOS, so the project can be compiled here but native Linux behavior must be tested on a Linux machine.

```sh
dotnet restore Linux/Dialtone.Linux/Dialtone.Linux.csproj
dotnet run --project Linux/Dialtone.Linux/Dialtone.Linux.csproj
```

Install LibVLC from the distribution's package manager before starting playback. To publish a self-contained x64 Linux build:

```sh
dotnet publish Linux/Dialtone.Linux/Dialtone.Linux.csproj -c Release -r linux-x64 --self-contained true
```
