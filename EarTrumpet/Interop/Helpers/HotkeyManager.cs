using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Windows.Forms;

namespace EarTrumpet.Interop.Helpers
{
    public class HotkeyManager
    {
        private class Entry
        {
            public HotkeyData Hotkey;
            public int RefCount;
            public int Id;
            public bool IsRegistered;
        }

        public static HotkeyManager Current { get; } = new HotkeyManager();

        public event Action<HotkeyData> KeyPressed;

        private readonly Dictionary<HotkeyData, Entry> _data;
        private readonly Win32Window _window;
        private int _lastId;
        private bool _isPaused;

        public HotkeyManager()
        {
            _data = new Dictionary<HotkeyData, Entry>();
            _window = new Win32Window();
            _window.Initialize(WndProc);
        }

        private void WndProc(Message msg)
        {
            if (!_isPaused && msg.Msg == User32.WM_HOTKEY)
            {
                var hotkey = new HotkeyData(msg);
                // Ignore queued messages from removed registrations and any native
                // registrations that failed to unregister while editing.
                if (_data.TryGetValue(hotkey, out var entry) && entry.RefCount > 0 &&
                    entry.IsRegistered && msg.WParam.ToInt64() == entry.Id)
                {
                    Trace.WriteLine($"HotkeyManager: KeyPressed: {hotkey}");
                    KeyPressed?.Invoke(hotkey);
                }
            }
        }

        public void Register(HotkeyData hotkey)
        {
            if (hotkey == null || hotkey.IsEmpty) return;

            if (!_data.TryGetValue(hotkey, out var entry))
            {
                // The manager owns an unexposed snapshot: mutable caller values cannot rehash the entry.
                var snapshot = hotkey.Copy();
                entry = _data[snapshot] = new Entry { Id = ++_lastId, Hotkey = snapshot };
            }

            entry.RefCount++;
            RegisterIfNeeded(entry);
            Trace.WriteLine($"HotkeyManager: Register: {hotkey}");
        }

        public void Unregister(HotkeyData hotkey)
        {
            if (hotkey == null || hotkey.IsEmpty || !_data.TryGetValue(hotkey, out var entry) || entry.RefCount == 0) return;

            entry.RefCount--;
            Trace.WriteLine($"HotkeyManager: Unregister: {hotkey} {entry.RefCount}");
            if (entry.RefCount == 0)
            {
                UnregisterIfNeeded(entry);
                // If native release failed, retain the ID for a later release attempt.
                // RefCount == 0 prevents dispatch or re-registration in the meantime.
                if (!entry.IsRegistered) _data.Remove(hotkey);
            }
        }

        public void Pause()
        {
            if (_isPaused) return;
            _isPaused = true;
            Trace.WriteLine($"HotkeyManager: Pause");
            foreach (var entry in _data.Values)
            {
                UnregisterIfNeeded(entry);
            }
        }

        public void Resume()
        {
            if (!_isPaused) return;
            _isPaused = false;
            Trace.WriteLine($"HotkeyManager: Resume");
            List<HotkeyData> released = null;
            foreach (var entry in _data.Values)
            {
                if (entry.RefCount > 0)
                {
                    RegisterIfNeeded(entry);
                }
                else
                {
                    UnregisterIfNeeded(entry);
                    if (!entry.IsRegistered)
                    {
                        if (released == null) released = new List<HotkeyData>();
                        released.Add(entry.Hotkey);
                    }
                }
            }
            if (released != null)
            {
                foreach (var hotkey in released) _data.Remove(hotkey);
            }
        }

        private void RegisterIfNeeded(Entry entry)
        {
            if (_isPaused || entry.IsRegistered || entry.RefCount == 0) return;
            entry.IsRegistered = User32.RegisterHotKey(_window.Handle, entry.Id,
                entry.Hotkey.GetInteropModifiers(), (uint)entry.Hotkey.Key);
            if (!entry.IsRegistered) Trace.WriteLine($"HotkeyManager: RegisterHotKey failed (id={entry.Id})");
        }

        private void UnregisterIfNeeded(Entry entry)
        {
            if (!entry.IsRegistered) return;
            if (User32.UnregisterHotKey(_window.Handle, entry.Id)) entry.IsRegistered = false;
            else Trace.WriteLine($"HotkeyManager: UnregisterHotKey failed (id={entry.Id})");
        }
    }
}
