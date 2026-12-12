// Minimal managed executable: it has a CLR header and imports only mscoree's _CorExeMain, as .NET games do, so it
// runs only when Wine finds Wine Mono. scripts/smoke.sh compiles it with Wine Mono's own C# compiler.
using System;

static class ManagedTest
{
    static int Main()
    {
        Console.WriteLine("gluon-managed-ok " + Environment.Version.Major);
        return 0;
    }
}
