using System.Collections.Immutable;

namespace AgentsMonitor.App;

internal enum PanelPage { Main, More }
internal enum PanelSection { Totals, OpenRouter, Anthropic }

/// <summary>
/// What is open in the panel. Each opening of the panel gets a new one, so everything is folded again after a close, as on the Mac. The sets
/// are replaced, never changed: a <see cref="Live{T}"/> may compare them.
/// </summary>
internal sealed class PanelState
{
    private PanelPage page;
    private GraphSpan span;
    private bool extraMonth;
    private ImmutableHashSet<Guid> expanded = [];
    private ImmutableHashSet<string> openKeys = [];
    private ImmutableHashSet<PanelSection> openSections = [];

    /// <summary>The very first start: the panel opened by itself and says where the app lives.</summary>
    public bool FirstStart { get; init; }

    public event Action? Changed;

    public PanelPage Page { get => page; set => Set(ref page, value); }
    /// <summary>The History graph's.</summary>
    public GraphSpan Span { get => span; set => Set(ref span, value); }
    /// <summary>Extra usage per month instead of per day.</summary>
    public bool ExtraMonth { get => extraMonth; set => Set(ref extraMonth, value); }
    /// <summary>The open account cards.</summary>
    public ImmutableHashSet<Guid> Expanded { get => expanded; set => Set(ref expanded, value); }
    /// <summary>The open cards of keys (their ids) and totals ("total:main", "total:ID").</summary>
    public ImmutableHashSet<string> OpenKeys { get => openKeys; set => Set(ref openKeys, value); }
    public ImmutableHashSet<PanelSection> OpenSections { get => openSections; set => Set(ref openSections, value); }

    /// <param name="one">`Look.ExpandOne`: opening one closes the others.</param>
    public void Toggle(Guid account, bool one) => Expanded = Toggled(Expanded, account, one);
    public void ToggleKey(string id, bool one) => OpenKeys = Toggled(OpenKeys, id, one);
    public void ToggleSection(PanelSection section) => OpenSections = Toggled(OpenSections, section, one: false);

    private static ImmutableHashSet<T> Toggled<T>(ImmutableHashSet<T> open, T item, bool one) =>
        open.Contains(item) ? one ? [] : open.Remove(item) : one ? [item] : open.Add(item);

    private void Set<T>(ref T field, T value)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        Changed?.Invoke();
    }
}
