// Windows PowerShell cannot run a script block on a Process reader thread.
// Run the same observer there and hold one callback across child exit.
using System;
using System.IO;
using System.Reflection;
using System.Threading;
using System.Threading.Tasks;

public sealed class ServerProbe : IDisposable
{
    const BindingFlags Methods = BindingFlags.Instance | BindingFlags.NonPublic;
    readonly object observer;
    readonly MethodInfo read;
    readonly string marker, last;
    public readonly ManualResetEventSlim Entered = new ManualResetEventSlim();
    public readonly ManualResetEventSlim Release = new ManualResetEventSlim();
    public readonly Action<string> Receive;
    public Exception Error;
    public int Served;

    public ServerProbe(object observer, string marker, string last)
    {
        this.observer = observer;
        this.marker = marker;
        this.last = last;
        read = observer.GetType().GetMethod("Read", Methods);
        Receive = Line;
    }

    void Line(string value)
    {
        try
        {
            if (value == last)
            {
                Entered.Set();
                if (!Release.Wait(10000)) throw new TimeoutException("Reader was not released");
            }
            bool hidden = (bool)read.Invoke(observer, new object[] { value });
            if (hidden != (value.StartsWith("RT-MOD ") || value.StartsWith("RT-MENU ")))
                throw new InvalidDataException("Unexpected visibility");
            if (value == "READY 12345")
            {
                Interlocked.Increment(ref Served);
                if (marker != null) File.WriteAllText(marker, "");
            }
        }
        catch (Exception ex) { Error = ex; }
    }

    public void Dispose()
    {
        Entered.Dispose();
        Release.Dispose();
    }

    public static string[] Overlap(object a, object b, string server, string game)
    {
        var save = a.GetType().GetMethod("Save", Methods);
        var recent = a.GetType().GetMethod("Recent", Methods);
        var published = new string[40];
        Parallel.For(0, 40, new ParallelOptions { MaxDegreeOfParallelism = 2 }, i =>
        {
            bool host = i % 2 == 0;
            object reports = host ? a : b;
            published[i] = (string)save.Invoke(reports, new object[] { host ? server : game, host });
            string[] view = (string[])recent.Invoke(reports, new object[0]);
            if (view.Length != 10) throw new InvalidDataException("Incorrect archive cap");
        });
        return published;
    }
}
