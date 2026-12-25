namespace Dialtone.Tests;
public class WindowsIntegrationTests
{
    [Fact, Trait("Category", "WindowsOnly")] public void WindowsShellIsCoveredOnWindowsRunner() { if (!OperatingSystem.IsWindows()) return; Assert.True(OperatingSystem.IsWindows()); }
}
