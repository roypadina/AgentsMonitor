using System.Threading.Channels;

namespace AgentsMonitor.Tests;

public sealed class OneThread : SynchronizationContext
{
    private readonly Channel<(SendOrPostCallback Callback, object? State)> turns =
        Channel.CreateUnbounded<(SendOrPostCallback, object?)>(new UnboundedChannelOptions { SingleReader = true });

    public override void Post(SendOrPostCallback callback, object? state) => turns.Writer.TryWrite((callback, state));

    public static Task Run(Func<Task> body)
    {
        var result = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() =>
        {
            var context = new OneThread();
            SetSynchronizationContext(context);

            async Task Test()
            {
                try { await body(); }
                finally { context.turns.Writer.TryComplete(); }
            }

            try
            {
                var test = Test();
                while (context.turns.Reader.WaitToReadAsync().AsTask().GetAwaiter().GetResult())
                {
                    while (context.turns.Reader.TryRead(out var turn)) turn.Callback(turn.State);
                }
                test.GetAwaiter().GetResult();
                result.SetResult();
            }
            catch (Exception ex) { result.SetException(ex); }
            finally { SetSynchronizationContext(null); }
        }) { IsBackground = true };
        thread.Start();
        return result.Task;
    }
}
