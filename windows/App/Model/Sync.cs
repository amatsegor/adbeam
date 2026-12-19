using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Runtime.CompilerServices;

namespace ADBeam;

/// Base of the list items: change notification for x:Bind OneWay.
public abstract partial class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}

/// An item that keeps its identity across snapshots.
public interface IKeyed
{
    string Key { get; }
}

internal static class ListSync
{
    /// Brings items in line with states, in place and keyed: an item whose key stays keeps its object (and so
    /// its element, focus and typed text); new keys are inserted, gone ones removed, moved ones moved.
    public static void Sync<TItem, TState>(ObservableCollection<TItem> items, IReadOnlyList<TState> states,
        Func<TState, string> key, Func<TState, TItem> create, Action<TItem, TState> update)
        where TItem : IKeyed
    {
        var wanted = new HashSet<string>(states.Select(key));
        for (int i = items.Count - 1; i >= 0; i--)
            if (!wanted.Contains(items[i].Key)) items.RemoveAt(i);

        for (int i = 0; i < states.Count; i++)
        {
            string k = key(states[i]);
            int found = -1;
            for (int j = i; j < items.Count; j++)
                if (items[j].Key == k) { found = j; break; }
            if (found < 0) items.Insert(i, create(states[i]));
            else if (found != i) items.Move(found, i);
            update(items[i], states[i]);
        }
        while (items.Count > states.Count) items.RemoveAt(items.Count - 1);
    }

    /// For plain lines (no identity): replaced only when they differ.
    public static void Replace(ObservableCollection<LineItem> items, IReadOnlyList<string> lines)
    {
        if (items.Select(l => l.Text).SequenceEqual(lines)) return;
        items.Clear();
        foreach (var line in lines) items.Add(new LineItem(line));
    }
}
