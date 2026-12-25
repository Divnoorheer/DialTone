using System;
using System.Windows;
using System.Windows.Interop;

namespace Dialtone.Services;

public sealed class WindowsMediaKeyHandler : IDisposable
{
    private readonly HwndSource source;
    public event Action? PlayPause; public event Action? Next; public event Action? Previous;
    public WindowsMediaKeyHandler(Window window) { source = (HwndSource)PresentationSource.FromVisual(window)!; source.AddHook(Handle); }
    private IntPtr Handle(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) { if (msg == 0x0319) { var command = (lParam.ToInt32() >> 16) & 0xFFFF; switch (command) { case 14: PlayPause?.Invoke(); handled = true; break; case 11: Next?.Invoke(); handled = true; break; case 12: Previous?.Invoke(); handled = true; break; } } return IntPtr.Zero; }
    public void Dispose() => source.RemoveHook(Handle);
}
