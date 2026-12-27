using System.ComponentModel;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace AgentsMonitor.Platform;

/// <summary>
/// Starts Claude Code in a job of its own: it ends with the job, on Cancel and when Agents Monitor ends in any way. It is in the job from its first
/// instruction. What it starts itself, the browser, is never in the job ("silent breakaway"), so ending the job never closes the user's browser.
/// </summary>
public sealed unsafe class ProcessStarter : IProcessStarter
{
    public IRunningProcess Start(string exe, IReadOnlyList<string> arguments, IReadOnlyDictionary<string, string> environment, Action<string> output)
    {
        var job = CreateJobObjectW(0, 0);
        if (job == 0) throw new Win32Exception();
        AnonymousPipeServerStream? input = null, said = null;
        nint list = 0;
        try
        {
            var limits = new ExtendedLimits { Flags = KillOnJobClose | SilentBreakawayOk };
            if (!SetInformationJobObject(job, 9, &limits, sizeof(ExtendedLimits))) throw new Win32Exception();
            input = new(PipeDirection.Out, HandleInheritability.Inheritable);
            said = new(PipeDirection.In, HandleInheritability.Inheritable);
            nint stdin = input.ClientSafePipeHandle.DangerousGetHandle(), stdout = said.ClientSafePipeHandle.DangerousGetHandle();

            nint size = 0;
            InitializeProcThreadAttributeList(0, 2, 0, &size);
            list = Marshal.AllocHGlobal(size);
            if (!InitializeProcThreadAttributeList(list, 2, 0, &size))
            {
                Marshal.FreeHGlobal(list);
                list = 0;
                throw new Win32Exception();
            }
            var inherited = stackalloc nint[] { stdin, stdout };  // these two and no other handle of ours
            if (!UpdateProcThreadAttribute(list, 0, JobList, &job, sizeof(nint), 0, 0) || !UpdateProcThreadAttribute(list, 0, HandleList, inherited, 2 * sizeof(nint), 0, 0))
                throw new Win32Exception();

            var info = new StartupInfo { Size = sizeof(StartupInfo), Flags = UseStdHandles, StdIn = stdin, StdOut = stdout, StdErr = stdout, Attributes = list };
            ProcessInfo made;
            var line = (string.Join(' ', arguments.Prepend(exe).Select(Quoted)) + '\0').ToCharArray();
            var block = string.Concat(environment.OrderBy(e => e.Key, StringComparer.OrdinalIgnoreCase).Select(e => $"{e.Key}={e.Value}\0")) + '\0';
            fixed (char* l = line, e = block)
                // Not in the throwaway folder: the browser would keep it open.
                if (!CreateProcessW(exe, l, 0, 0, true, NoWindow | UnicodeEnvironment | ExtendedStartupInfo, e, Environment.SystemDirectory, &info, &made)) throw new Win32Exception();
            CloseHandle(made.Thread);
            input.DisposeLocalCopyOfClientHandle();
            said.DisposeLocalCopyOfClientHandle();
            return new Running(job, new(made.Process, true), input, said, output);
        }
        catch
        {
            CloseHandle(job);
            input?.Dispose();
            said?.Dispose();
            throw;
        }
        finally
        {
            if (list != 0)
            {
                DeleteProcThreadAttributeList(list);
                Marshal.FreeHGlobal(list);
            }
        }
    }

    private sealed class Running : IRunningProcess
    {
        private readonly TaskCompletionSource<int> exited = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private readonly AnonymousPipeServerStream input, said;
        private nint job;

        public Running(nint job, SafeProcessHandle process, AnonymousPipeServerStream input, AnonymousPipeServerStream said, Action<string> output)
        {
            (this.job, this.input, this.said) = (job, input, said);
            var over = new ManualResetEvent(false) { SafeWaitHandle = new(process.DangerousGetHandle(), false) };
            ThreadPool.RegisterWaitForSingleObject(over, (_, _) =>
            {
                exited.SetResult(GetExitCodeProcess(process, out var code) ? code : -1);
                over.Dispose();
                process.Dispose();
            }, null, Timeout.Infinite, executeOnlyOnce: true);
            Task.Factory.StartNew(() =>
            {
                try
                {
                    using var text = new StreamReader(said, Encoding.UTF8, false, 1024, leaveOpen: true);
                    var part = new char[1024];
                    while (text.Read(part, 0, part.Length) is > 0 and var n) output(new(part, 0, n));
                }
                catch (Exception e) when (e is IOException or ObjectDisposedException) { }
            }, TaskCreationOptions.LongRunning);
        }

        public Task<int> Exited => exited.Task;
        public void Stop() => Dispose();

        public void Dispose()
        {
            var j = Interlocked.Exchange(ref job, 0);
            if (j == 0) return;
            TerminateJobObject(j, 1);
            CloseHandle(j);
            input.Dispose();
            said.Dispose();
        }
    }

    /// <summary>One argument as every C program on Windows reads it back.</summary>
    internal static string Quoted(string argument)
    {
        var s = new StringBuilder("\"");
        var slashes = 0;
        foreach (var c in argument)
        {
            if (c == '\\') { slashes++; continue; }
            s.Append('\\', c == '"' ? slashes * 2 + 1 : slashes).Append(c);  // slashes count double only before a quotation mark
            slashes = 0;
        }
        return s.Append('\\', slashes * 2).Append('"').ToString();
    }

    private const uint KillOnJobClose = 0x2000, SilentBreakawayOk = 0x1000;
    private const uint NoWindow = 0x08000000, UnicodeEnvironment = 0x400, ExtendedStartupInfo = 0x00080000;
    private const int UseStdHandles = 0x100;
    private const nint HandleList = 0x00020002, JobList = 0x0002000D;

    [StructLayout(LayoutKind.Sequential)]
    private struct ExtendedLimits
    {
        public long ProcessTime, JobTime;
        public uint Flags;
        public nuint MinSet, MaxSet;
        public uint ActiveProcesses;
        public nuint Affinity;
        public uint Priority, Scheduling;
        public fixed ulong Io[6];
        public nuint ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfo
    {
        public int Size;
        public nint Reserved, Desktop, Title;
        public int X, Y, Width, Height, CharsWide, CharsHigh, Fill, Flags;
        public short ShowWindow, Reserved2Size;
        public nint Reserved2, StdIn, StdOut, StdErr, Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo
    {
        public nint Process, Thread;
        public int ProcessId, ThreadId;
    }

    [DllImport("kernel32", SetLastError = true)] private static extern nint CreateJobObjectW(nint security, nint name);
    [DllImport("kernel32", SetLastError = true)] private static extern bool SetInformationJobObject(nint job, int kind, void* info, int size);
    [DllImport("kernel32", SetLastError = true)] private static extern bool TerminateJobObject(nint job, uint exitCode);
    [DllImport("kernel32", SetLastError = true)] private static extern bool InitializeProcThreadAttributeList(nint list, int count, int flags, nint* size);
    [DllImport("kernel32", SetLastError = true)] private static extern bool UpdateProcThreadAttribute(nint list, uint flags, nint attribute, void* value, nint size, nint previous, nint returnSize);
    [DllImport("kernel32")] private static extern void DeleteProcThreadAttributeList(nint list);
    [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcessW(string exe, char* line, nint processSecurity, nint threadSecurity, bool inherit, uint flags, char* environment, string folder, StartupInfo* info, ProcessInfo* made);
    [DllImport("kernel32", SetLastError = true)] private static extern bool GetExitCodeProcess(SafeProcessHandle process, out int code);
    [DllImport("kernel32")] private static extern bool CloseHandle(nint handle);
}
