using System;
using WixToolset.BootstrapperApplicationApi;

namespace WpmuBA
{
    internal static class Program
    {
        [STAThread]
        private static int Main()
        {
            ManagedBootstrapperApplication.Run(new SetupApp());
            return 0;
        }
    }
}
