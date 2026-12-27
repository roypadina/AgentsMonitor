namespace AgentsMonitor;

internal sealed class AnthropicSpendClient(Http http, Endpoints endpoints, TimeProvider time)
{
    private const int MaxPages = 10;

    public async Task<AnthropicSpendSnapshot> Fetch(string adminKey, CancellationToken stop)
    {
        var now = time.GetUtcNow();
        var windowStart = AnthropicSpend.DayStart(now).AddDays(-30);
        var probe = AnthropicSpend.DecodeCost(await Get("analytics/cost",
            [("starting_at", AnthropicSpend.Iso(windowStart)), ("limit", "1")], adminKey, beta: true, stop));
        var split = AnthropicSpend.Split(probe.RefreshedAt, windowStart, now);

        var actual = new Dictionary<string, double>(StringComparer.Ordinal);
        if (split > windowStart)
        {
            string? page = null;
            var done = false;
            for (var i = 0; i < MaxPages; i++)
            {
                List<(string, string)> query =
                [
                    ("starting_at", AnthropicSpend.Iso(windowStart)),
                    ("ending_at", AnthropicSpend.Iso(split)),
                    ("group_by[]", "api_key_id"),
                    ("limit", "1000"),
                ];
                if (page is not null) query.Add(("page", page));
                var decoded = AnthropicSpend.DecodeCost(await Get("analytics/cost", query, adminKey, beta: true, stop));
                foreach (var (id, usd, _) in decoded.Rows)
                    if (id is not null) actual[id] = actual.GetValueOrDefault(id) + usd;
                if (!decoded.HasMore || decoded.NextPage is null)
                {
                    done = true;
                    break;
                }
                page = decoded.NextPage;
            }
            if (!done) throw TooManyPages("cost report");
        }

        var estimated = new Dictionary<string, double>(StringComparer.Ordinal);
        var estimatedByDay = new Dictionary<DateTimeOffset, double>();
        var estimatedByKeyDay = new Dictionary<string, Dictionary<DateTimeOffset, double>>(StringComparer.Ordinal);
        DateTimeOffset? usageThrough = null;
        string? usagePage = null;
        var usageDone = false;
        for (var i = 0; i < MaxPages; i++)
        {
            List<(string, string)> query =
            [
                ("starting_at", AnthropicSpend.Iso(split)),
                ("bucket_width", "1h"),
                ("group_by[]", "api_key_id"),
                ("group_by[]", "model"),
                ("group_by[]", "speed"),
                ("limit", "168"),
            ];
            if (usagePage is not null) query.Add(("page", usagePage));
            var decoded = AnthropicSpend.DecodeUsage(await Get("usage_report/messages", query, adminKey, beta: false, stop));
            foreach (var (id, usd, start) in decoded.Rows)
            {
                if (id is null) continue;
                estimated[id] = estimated.GetValueOrDefault(id) + usd;
                if (start is { } at)
                {
                    var day = AnthropicSpend.DayStart(at);
                    estimatedByDay[day] = estimatedByDay.GetValueOrDefault(day) + usd;
                    AddDay(estimatedByKeyDay, id, day, usd);
                }
            }
            usageThrough = decoded.Through ?? usageThrough;
            if (!decoded.HasMore || decoded.NextPage is null)
            {
                usageDone = true;
                break;
            }
            usagePage = decoded.NextPage;
        }
        if (!usageDone) throw TooManyPages("usage report");

        var names = new Dictionary<string, (string Name, string? Hint, bool Active)>(StringComparer.Ordinal);
        string? after = null;
        var namesDone = false;
        for (var i = 0; i < MaxPages; i++)
        {
            List<(string, string)> query = [("limit", "1000")];
            if (after is not null) query.Add(("after_id", after));
            var decoded = AnthropicSpend.DecodeKeys(await Get("api_keys", query, adminKey, beta: false, stop));
            foreach (var (id, name, hint, active) in decoded.Keys) names[id] = (name, hint, active);
            if (!decoded.HasMore || decoded.LastId is null)
            {
                namesDone = true;
                break;
            }
            after = decoded.LastId;
        }
        if (!namesDone) throw TooManyPages("api_keys");

        Dictionary<string, Dictionary<DateTimeOffset, double>>? actualByKeyDay = new(StringComparer.Ordinal);
        if (split > windowStart)
        {
            try { actualByKeyDay = await DailyCost(windowStart, split, adminKey, stop); }
            catch (UsageException) { actualByKeyDay = null; }
        }
        Seq<AnthropicDaySpend> daily = [];
        if (actualByKeyDay is not null)
        {
            var actualByDay = new Dictionary<DateTimeOffset, double>();
            foreach (var key in actualByKeyDay.Values)
                foreach (var (day, usd) in key)
                    actualByDay[day] = actualByDay.GetValueOrDefault(day) + usd;
            daily = AnthropicSpend.Daily(actualByDay, estimatedByDay, windowStart, now);
        }

        Dictionary<string, Seq<AnthropicModelUse>> models;
        try { models = await ModelUse(windowStart, adminKey, stop); }
        catch (UsageException) { models = new(StringComparer.Ordinal); }
        return AnthropicSpend.Snapshot(actual, names, split, now, estimated, usageThrough, daily,
            actualByKeyDay, estimatedByKeyDay, windowStart, models);
    }

    private async Task<Dictionary<string, Dictionary<DateTimeOffset, double>>> DailyCost(
        DateTimeOffset start, DateTimeOffset end, string key, CancellationToken stop)
    {
        var byKeyDay = new Dictionary<string, Dictionary<DateTimeOffset, double>>(StringComparer.Ordinal);
        string? page = null;
        for (var i = 0; i < MaxPages; i++)
        {
            List<(string, string)> query =
            [
                ("starting_at", AnthropicSpend.Iso(start)),
                ("ending_at", AnthropicSpend.Iso(end)),
                ("time_bucket_width", "1d"),
                ("group_by[]", "api_key_id"),
                ("limit", "1000"),
            ];
            if (page is not null) query.Add(("page", page));
            var decoded = AnthropicSpend.DecodeCost(await Get("analytics/cost", query, key, beta: true, stop));
            foreach (var (id, usd, day) in decoded.Rows)
            {
                if (id is null) continue;
                if (day is null) throw new UsageException(UsageFault.Decode, detail: "cost report: day bucket without starting_at");
                AddDay(byKeyDay, id, AnthropicSpend.DayStart(day.Value), usd);
            }
            if (!decoded.HasMore || decoded.NextPage is null) return byKeyDay;
            page = decoded.NextPage;
        }
        throw TooManyPages("cost report");
    }

    private async Task<Dictionary<string, Seq<AnthropicModelUse>>> ModelUse(DateTimeOffset start, string key, CancellationToken stop)
    {
        var sums = new Dictionary<string, Dictionary<string, AnthropicModelUse>>(StringComparer.Ordinal);
        string? page = null;
        for (var i = 0; i < MaxPages; i++)
        {
            List<(string, string)> query =
            [
                ("starting_at", AnthropicSpend.Iso(start)),
                ("bucket_width", "1d"),
                ("group_by[]", "api_key_id"),
                ("group_by[]", "model"),
                ("group_by[]", "speed"),
                ("limit", "31"),
            ];
            if (page is not null) query.Add(("page", page));
            var decoded = AnthropicSpend.DecodeModelUsage(await Get("usage_report/messages", query, key, beta: false, stop));
            foreach (var (id, model, tokens, usd) in decoded.Rows)
            {
                if (id is null) continue;
                if (!sums.TryGetValue(id, out var byModel)) sums[id] = byModel = new(StringComparer.Ordinal);
                var old = byModel.GetValueOrDefault(model);
                byModel[model] = new(model, (old?.Usd ?? 0) + usd,
                    (old?.InputTokens ?? 0) + tokens.Input, (old?.OutputTokens ?? 0) + tokens.Output,
                    (old?.CacheReadTokens ?? 0) + tokens.CacheRead,
                    (old?.CacheWriteTokens ?? 0) + tokens.CacheWrite5m + tokens.CacheWrite1h);
            }
            if (!decoded.HasMore || decoded.NextPage is null)
                return sums.ToDictionary(pair => pair.Key, pair => pair.Value.Values
                    .OrderByDescending(row => row.Usd).ThenBy(row => row.Model, StringComparer.Ordinal).ToSeq(),
                    StringComparer.Ordinal);
            page = decoded.NextPage;
        }
        throw TooManyPages("usage report");
    }

    private static void AddDay(Dictionary<string, Dictionary<DateTimeOffset, double>> perKey, string id, DateTimeOffset day, double usd)
    {
        if (!perKey.TryGetValue(id, out var days)) perKey[id] = days = new();
        days[day] = days.GetValueOrDefault(day) + usd;
    }

    private static UsageException TooManyPages(string report) => new(UsageFault.Decode, detail: $"{report}: too many pages");

    private async Task<byte[]> Get(string path, List<(string, string)> query, string key, bool beta, CancellationToken stop)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, Http.Address(endpoints.AnthropicAdmin, path, query));
        request.Headers.TryAddWithoutValidation("x-api-key", key);
        request.Headers.TryAddWithoutValidation("anthropic-version", "2026-10-21");
        if (beta) request.Headers.TryAddWithoutValidation("anthropic-beta", "analytics-usage-cost-2026-08-24");
        request.Headers.TryAddWithoutValidation("Accept", "application/json");
        request.Headers.TryAddWithoutValidation("User-Agent", "agents-monitor");
        return Http.CheckedBody(await http.Send(request, stop));
    }
}
