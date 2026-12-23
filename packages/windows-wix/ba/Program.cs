using System;
using System.IO;
using WixToolset.BootstrapperApplicationApi;

namespace WpmuBA
{
    internal static class Program
    {
        // not [STAThread]: the host library initialises COM itself (multithreaded); the window runs on its own STA thread (SetupApp.Run)
        private static int Main()
        {
            try
            {
                ManagedBootstrapperApplication.Run(new SetupApp());
                return 0;
            }
            catch (Exception e)
            {
                try
                {
                    File.AppendAllText(Path.Combine(Path.GetTempPath(), "wpmu-setup-crash.txt"),
                        DateTime.Now.ToString("s") + " HRESULT 0x" + e.HResult.ToString("x8") + "\r\n" + e + "\r\nargs: " + Environment.CommandLine + "\r\n");
                }
                catch { }
                return e.HResult != 0 ? e.HResult : 1;
            }
        }
    }
}
