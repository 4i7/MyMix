using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Linq;
using System.Windows;
using System.Windows.Threading;
using EarTrumpet.UI.ViewModels;

public static class FlyoutSubscriptionsTest
{
    private sealed class AppItem : IAppItemViewModel { }

    public static void Main()
    {
        var model = new DeviceCollectionViewModel();
        var a = new DeviceViewModel("A");
        var b = new DeviceViewModel("B");
        model.AllDevices.Add(a);
        model.AllDevices.Add(b);
        model.Select(a);
        var flyout = new FlyoutViewModel(model, () => { }, new AppSettings());
        var dispatcher = Dispatcher.CurrentDispatcher;
        int refreshes = 0;
        flyout.WindowSizeInvalidated += (s, e) => refreshes++;
        var changes = new List<NotifyCollectionChangedAction>();
        flyout.Devices.CollectionChanged += (s, e) => changes.Add(e.Action);

        Action<DeviceViewModel, int> probe = (device, expected) =>
        {
            dispatcher.Drain(); // Ignore pre-existing topology/layout notifications.
            refreshes = 0;
            device.Apps.Add(new AppItem());
            dispatcher.Drain();
            if (refreshes != expected)
                throw new Exception(device.Id + ": expected " + expected + " size invalidations, got " + refreshes);
        };

        for (int i = 0; i < 50; i++)
        {
            changes.Clear();
            model.Select(b);
            if (!changes.SequenceEqual(new[] { NotifyCollectionChangedAction.Reset, NotifyCollectionChangedAction.Add })
                || flyout.Devices.Single() != b) throw new Exception("Collapsed WPF notifications or selection changed.");
            model.Select(a);
        }
        probe(a, 1);
        probe(b, 0);

        // A layout request queued while A was visible can still run. Neither that
        // request nor B's topology notification may act on the now-hidden device.
        var pending = new AppItem();
        a.Apps.Add(pending);
        var aContainer = new FrameworkElement();
        flyout.OpenPopup(pending, aContainer);
        model.Select(a);
        dispatcher.Drain(); // Selecting the current default must not dismiss its popup.
        if (!flyout.Dialog.IsVisible || flyout.Dialog.Source != aContainer)
            throw new Exception("Selecting the same default dismissed the current popup.");

        a.Apps.Add(new AppItem()); // Queue one A layout request immediately before replacement.
        model.Select(b);
        if (flyout.Dialog.IsVisible || flyout.Dialog.Focused != null || flyout.Dialog.Source != null)
            throw new Exception("Collapsed replacement left the old popup or its anchor alive.");
        var observed = new List<DeviceViewModel>();
        EventHandler<object> onRefresh = (s, e) => observed.Add(flyout.Devices.Single());
        flyout.WindowSizeInvalidated += onRefresh;
        dispatcher.Drain();
        flyout.WindowSizeInvalidated -= onRefresh;
        if (observed.Count != 2 || observed.Any(device => device != b))
            throw new Exception("Queued invalidation used a stale device or changed scheduling.");

        // A legitimate B popup must not react to hidden A session churn.
        var bApp = b.Apps.Last();
        var bContainer = new FrameworkElement();
        flyout.OpenPopup(bApp, bContainer);
        a.Apps.Remove(pending);
        if (!flyout.Dialog.IsVisible || flyout.Dialog.Source != bContainer)
            throw new Exception("Hidden device closed the current dialog.");
        b.Apps.Remove(bApp);
        if (flyout.Dialog.IsVisible || flyout.Dialog.Focused != null || flyout.Dialog.Source != null)
            throw new Exception("Removing the focused app no longer closes its popup.");

        model.Select(a);
        flyout.DoExpandCollapse();
        probe(a, 1);
        probe(b, 1);
        model.Select(b);
        if (flyout.Devices.Last() != b) throw new Exception("Expanded default ordering changed.");
        flyout.DoExpandCollapse();
        if (flyout.Devices.Single() != b) throw new Exception("Wrong collapsed default.");
        probe(a, 0);
        probe(b, 1);
        model.AllDevices.Remove(b);
        probe(b, 0);
        model.Select(null);
        model.AllDevices.Clear();
        probe(a, 0);
        Console.WriteLine("PASS: 100 default switches; visible=1, hidden/removed=0 invalidations; reset/add and expanded order preserved.");
    }
}
