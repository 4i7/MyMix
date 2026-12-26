using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Linq;
using System.Windows;
using System.Windows.Threading;
using EarTrumpet.UI.ViewModels;
using EarTrumpet;
using EarTrumpet.Interop.Helpers;
using EarTrumpet.DataModel.Storage;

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
        TestVolumeWheel();
    }

    private static void Expect(bool ok, string message)
    {
        if (!ok) throw new Exception(message);
    }

    private static void TestVolumeWheel()
    {
        StorageFactory.Reset();
        var settings = new AppSettings(); // The production default and clamping logic.
        Expect(settings.VolumeStep == 2 && !settings.UseGlobalMouseWheelHook, "Default wheel settings changed");
        var model = new DeviceCollectionViewModel();
        var device = new DeviceViewModel("Default") { Volume = 50 };
        var otherDevice = new DeviceViewModel("Other") { Volume = 30 };
        model.AllDevices.Add(device);
        model.AllDevices.Add(otherDevice);
        model.Select(device);
        var flyout = new FlyoutViewModel(model, () => { }, settings);
        flyout.UpdateWindowPos(10, 10, 100, 100);
        var hook = MouseHook.LastCreated;
        flyout.ChangeState(EarTrumpet.UI.Helpers.FlyoutViewState.Hidden);
        flyout.BeginOpen(InputType.Command);
        Expect(!hook.Hooked && hook.Scroll(200, 200, 120) == 0 && device.Volume == 50, "Disabled global hook affected volume");
        flyout.ChangeState(EarTrumpet.UI.Helpers.FlyoutViewState.Open);
        flyout.BeginClose(InputType.Command);
        flyout.ChangeState(EarTrumpet.UI.Helpers.FlyoutViewState.Hidden);
        settings.UseGlobalMouseWheelHook = true;
        flyout.BeginOpen(InputType.Command);
        flyout.ChangeState(EarTrumpet.UI.Helpers.FlyoutViewState.Open);
        Expect(hook.Hooked, "Enabled global hook was not installed");
        Expect(hook.Scroll(200, 200, 120) == -1 && device.LastVolumeDelta == 2 && device.Volume == 52, "Default outside wheel is not +2");
        Expect(hook.Scroll(200, 200, -120) == -1 && device.LastVolumeDelta == -2 && device.Volume == 50, "Default outside wheel is not -2");

        settings.VolumeStep = 7;
        Expect(new AppSettings().VolumeStep == 7, "The existing volume step setting was not persisted");
        Expect(hook.Scroll(200, 200, 240) == -1 && device.LastVolumeDelta == 7 && device.Volume == 57, "Configured +7 step not applied to global hook");
        Expect(hook.Scroll(200, 200, -240) == -1 && device.LastVolumeDelta == -7 && device.Volume == 50, "Configured -7 step not applied to global hook");
        Expect(hook.Scroll(200, 200, 0) == -1 && device.LastVolumeDelta == 0 && device.Volume == 50, "Zero delta changed volume or event consumption");
        var count = device.VolumeAdjustments;
        Expect(hook.Scroll(50, 50, 120) == 0 && device.VolumeAdjustments == count && device.Volume == 50, "Inside-flyout wheel was intercepted by global hook");
        Expect(otherDevice.Volume == 30 && otherDevice.VolumeAdjustments == 0, "Wheel changed a non-default device");

        settings.VolumeStep = 99;
        Expect(settings.VolumeStep == 10, "Maximum step clamp changed");
        device.Volume = 97;
        Expect(hook.Scroll(200, 200, 120) == -1 && device.LastVolumeDelta == 10 && device.Volume == 100, "100% boundary did not saturate");
        Expect(hook.Scroll(200, 200, 120) == -1 && device.Volume == 100, "Further increase exceeded 100%");
        device.Volume = 3;
        Expect(hook.Scroll(200, 200, -120) == -1 && device.LastVolumeDelta == -10 && device.Volume == 0, "0% boundary did not saturate");
        Expect(hook.Scroll(200, 200, -120) == -1 && device.Volume == 0, "Further decrease exceeded 0%");
        settings.VolumeStep = 0;
        Expect(settings.VolumeStep == 1, "Minimum step clamp changed");
        Expect(hook.Scroll(200, 200, 120) == -1 && device.LastVolumeDelta == 1 && device.Volume == 1, "Normalized step not used");
        model.Select(null);
        count = device.VolumeAdjustments;
        Expect(hook.Scroll(200, 200, 120) == 0 && device.VolumeAdjustments == count, "Wheel handled with no default output");
        flyout.BeginClose(InputType.Command);
        Expect(!hook.Hooked && hook.Scroll(200, 200, 120) == 0, "Global hook retained after closing");
        Console.WriteLine("PASS: actual flyout hook and settings: default 2, configured 7, normalized 1..10, both signs, single step, 0/100 saturation, routing and hook lifetime.");
    }
}
