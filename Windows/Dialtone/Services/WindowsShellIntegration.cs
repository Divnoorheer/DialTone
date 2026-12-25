using System.Runtime.InteropServices;
using System.Windows;
using Forms = System.Windows.Forms;

namespace Dialtone.Services;

public sealed class WindowsShellIntegration : IDisposable
{
    private const int WmHotKey = 0x0312; private const int ModAlt = 0x0001; private const int HotKeyId = 0x4449;
    private readonly Window window; private readonly Forms.NotifyIcon tray;
    private readonly bool hotKeyRegistered;
    public event Action? ToggleRequested;
    public event Action? SettingsRequested;
    public WindowsShellIntegration(Window window)
    {
        this.window = window;
        tray = new Forms.NotifyIcon
        {
            Text = "Dialtone",
            Icon = System.Drawing.SystemIcons.Application,
            Visible = true,
            ContextMenuStrip = new Forms.ContextMenuStrip()
        };
        tray.ContextMenuStrip.Items.Add("Show Music Browser", null, (_, _) => ToggleRequested?.Invoke());
        tray.ContextMenuStrip.Items.Add("Settings", null, (_, _) => SettingsRequested?.Invoke());
        tray.ContextMenuStrip.Items.Add("Quit", null, (_, _) => System.Windows.Application.Current.Shutdown());
        hotKeyRegistered = RegisterHotKey(new System.Windows.Interop.WindowInteropHelper(window).Handle, HotKeyId, ModAlt, 0x51);
        tray.Text = hotKeyRegistered ? "Dialtone · Alt+Q" : "Dialtone · open from tray";
    }
    public void Attach() { var source = System.Windows.Interop.HwndSource.FromHwnd(new System.Windows.Interop.WindowInteropHelper(window).Handle); source?.AddHook(WndProc); }
    private System.IntPtr WndProc(System.IntPtr hwnd, int msg, System.IntPtr wParam, System.IntPtr lParam, ref bool handled) { if (msg == WmHotKey && wParam.ToInt32() == HotKeyId) { ToggleRequested?.Invoke(); handled = true; } return System.IntPtr.Zero; }
    public void Dispose() { if (hotKeyRegistered) UnregisterHotKey(new System.Windows.Interop.WindowInteropHelper(window).Handle, HotKeyId); tray.Visible = false; tray.Dispose(); }
    [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hWnd, int id);
}
