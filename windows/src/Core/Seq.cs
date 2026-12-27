using System.Collections;
using System.Runtime.CompilerServices;

namespace AgentsMonitor;

/// <summary>A fixed list that is equal to another one with equal items, as a Swift array is. Records can hold it and stay comparable.</summary>
[CollectionBuilder(typeof(Seq), nameof(Seq.Create))]
public sealed class Seq<T> : IReadOnlyList<T>, IEquatable<Seq<T>>
{
    public static readonly Seq<T> Empty = new([]);
    private readonly T[] items;
    internal Seq(T[] items) => this.items = items;

    public int Count => items.Length;
    public T this[int index] => items[index];
    public bool Equals(Seq<T>? other) => other is not null && items.AsSpan().SequenceEqual(other.items, EqualityComparer<T>.Default);
    public override bool Equals(object? obj) => Equals(obj as Seq<T>);

    public override int GetHashCode()
    {
        var h = new HashCode();
        foreach (var i in items) h.Add(i);
        return h.ToHashCode();
    }

    public IEnumerator<T> GetEnumerator() => ((IEnumerable<T>)items).GetEnumerator();
    IEnumerator IEnumerable.GetEnumerator() => items.GetEnumerator();
}

public static class Seq
{
    public static Seq<T> Create<T>(ReadOnlySpan<T> items) => items.Length == 0 ? Seq<T>.Empty : new(items.ToArray());
    public static Seq<T> ToSeq<T>(this IEnumerable<T> items) => new([.. items]);
}
