// Isolate the actual flyout and ObservableCollection code from Windows, the registry,
// audio devices and mouse hooks. Queue callbacks rather than calling them inline.
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using EarTrumpet.Extensions;

namespace System.Windows
{
    public class FrameworkElement { }
    public struct Point
    {
        public double X, Y;
        public Point(double x, double y) { X = x; Y = y; }
    }
    public struct Rect
    {
        private readonly double _x, _y, _w, _h;
        public Rect(double x, double y, double w, double h) { _x = x; _y = y; _w = w; _h = h; }
        public bool Contains(Point p) => p.X >= _x && p.X <= _x + _w && p.Y >= _y && p.Y <= _y + _h;
    }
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
        public static MouseHook LastCreated { get; private set; }
        public MouseHook() { LastCreated = this; }
        public event Func<object, System.Windows.Forms.MouseEventArgs, int> MouseWheelEvent;
        public bool Hooked { get; private set; }
        public void SetHook() { Hooked = true; }
        public void UnHook() { Hooked = false; }
        public int Scroll(int x, int y, int delta) => Hooked && MouseWheelEvent != null
            ? MouseWheelEvent(this, new System.Windows.Forms.MouseEventArgs { X = x, Y = y, Delta = delta }) : 0;
    }
    // Real AppSettings is linked. Only its unused OS-dependent hotkey/placement and
    // registry boundaries are replaced in this flyout fixture.
    public class HotkeyData { }
    public class HotkeyManager
    {
        public static HotkeyManager Current { get; } = new HotkeyManager();
        public event Action<HotkeyData> KeyPressed { add { } remove { } }
        public void Register(HotkeyData key) { }
        public void Unregister(HotkeyData key) { }
    }
}
namespace EarTrumpet.Interop
{
    public static class User32 { public struct WINDOWPLACEMENT { } }
}
namespace EarTrumpet.DataModel.Storage
{
    public static class StorageFactory
    {
        private static ISettingsBag _bag = new MemoryBag();
        public static ISettingsBag GetSettings() => _bag;
        public static void Reset() { _bag = new MemoryBag(); }
        private sealed class MemoryBag : ISettingsBag
        {
            private readonly Dictionary<string, object> _values = new Dictionary<string, object>();
            public string Namespace => "";
            public bool HasKey(string key) => _values.ContainsKey(key);
            public event EventHandler<string> SettingChanged;
            public T Get<T>(string key, T defaultValue) => _values.TryGetValue(key, out var value) ? (T)value : defaultValue;
            public void Set<T>(string key, T value) { _values[key] = value; SettingChanged?.Invoke(this, key); }
        }
    }
}
namespace EarTrumpet.UI.ViewModels
{
    public interface IPopupHostViewModel { }
    public interface IFlyoutViewModel { }
    public interface IAppItemViewModel { }
    public enum InputType { Command, Keyboard }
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
        // Mirror the hardware boundary's displayed-volume saturation using the linked
        // production Bound and ToVolumeInt extensions (the real AudioDevice is COM-backed).
        private float _displayVolume;
        public int Volume { get => _displayVolume.ToVolumeInt(); set => _displayVolume = (value / 100f).Bound(0, 1f); }
        public int LastVolumeDelta { get; private set; }
        public int VolumeAdjustments { get; private set; }
        public void IncrementVolume(int delta) { LastVolumeDelta = delta; VolumeAdjustments++; Volume += delta; }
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
