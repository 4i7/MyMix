// Isolate the actual flyout and ObservableCollection code from Windows, the registry,
// audio devices and mouse hooks. Queue callbacks rather than calling them inline.
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;

namespace System.Windows
{
    public class FrameworkElement { }
    public struct Point { public Point(double x, double y) { } }
    public struct Rect { public Rect(double x, double y, double w, double h) { } public bool Contains(Point p) => false; }
}
namespace System.Windows.Input
{
    public enum Key { Escape, Space }
    public enum ModifierKeys { Alt }
    public static class Keyboard { public static ModifierKeys Modifiers { get; set; } }
    public class KeyEventArgs : EventArgs { public Key Key, SystemKey; public bool Handled; }
    public class MouseButtonEventArgs : EventArgs { public bool Handled; }
}
namespace System.Windows.Forms { public class MouseEventArgs : EventArgs { public int X, Y, Delta; } }
namespace System.Windows.Threading
{
    public class Dispatcher
    {
        public static Dispatcher CurrentDispatcher { get; } = new Dispatcher();
        private readonly Queue<Action> _queue = new Queue<Action>();
        public void BeginInvoke(Action action) => _queue.Enqueue(action);
        public void Drain() { while (_queue.Count > 0) _queue.Dequeue()(); }
    }
    public class DispatcherTimer
    {
        public TimeSpan Interval { get; set; }
        public bool IsEnabled { get; set; }
        public event EventHandler Tick { add { } remove { } }
        public void Start() { }
    }
}
namespace EarTrumpet.Interop.Helpers
{
    public class MouseHook
    {
        public event Func<object, System.Windows.Forms.MouseEventArgs, int> MouseWheelEvent { add { } remove { } }
        public void SetHook() { }
        public void UnHook() { }
    }
}
namespace EarTrumpet.UI.ViewModels
{
    public interface IPopupHostViewModel { }
    public interface IFlyoutViewModel { }
    public interface IAppItemViewModel { }
    public enum InputType { Command, Keyboard }
    public class AppSettings { public bool IsExpanded, UseGlobalMouseWheelHook; }
    public interface IFocusedViewModel { event Action RequestClose; void Closing(); }
    public class FocusedAppItemViewModel : IFocusedViewModel
    {
        public IAppItemViewModel App { get; }
        public FocusedAppItemViewModel(DeviceCollectionViewModel owner, IAppItemViewModel app) { App = app; }
        public event Action RequestClose { add { } remove { } }
        public void Closing() { }
    }
    public class FocusedDeviceViewModel : IFocusedViewModel
    {
        public FocusedDeviceViewModel(DeviceCollectionViewModel owner, DeviceViewModel device) { }
        public bool IsApplicable => true;
        public event Action RequestClose { add { } remove { } }
        public void Closing() { }
    }
    public class DeviceViewModel
    {
        public string Id { get; }
        public DeviceViewModel(string id) { Id = id; }
        public string DisplayName => Id;
        public bool IsDisplayNameVisible { get; set; }
        public ObservableCollection<IAppItemViewModel> Apps { get; } = new ObservableCollection<IAppItemViewModel>();
        public void IncrementVolume(int delta) { }
    }
    public class DeviceCollectionViewModel
    {
        public ObservableCollection<DeviceViewModel> AllDevices { get; } = new ObservableCollection<DeviceViewModel>();
        public event EventHandler<DeviceViewModel> DefaultChanged;
        public DeviceViewModel Default { get; private set; }
        public void Select(DeviceViewModel d) { Default = d; DefaultChanged?.Invoke(this, d); }
        public void OnTrayFlyoutShown() { }
        public void OnTrayFlyoutHidden() { }
    }
}
