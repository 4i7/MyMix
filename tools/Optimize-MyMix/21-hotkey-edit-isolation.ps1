# Isolate mutable shortcut values between the editor, saved settings, and native registrations.
# Use narrow, required anchors so an upstream refactor cannot silently drop this repair.
function Replace-HotkeyOnce([string]$Text, [string]$Old, [string]$New) {
    $Old = $Old.Replace("`r`n", "`n")
    $New = $New.Replace("`r`n", "`n")
    if ($Text.Contains($New)) { return $Text }
    $index = $Text.IndexOf($Old, [StringComparison]::Ordinal)
    if ($index -lt 0 -or $Text.IndexOf($Old, $index + $Old.Length, [StringComparison]::Ordinal) -ge 0) {
        throw "Hotkey editing upstream anchor changed: $Old"
    }
    return $Text.Replace($Old, $New)
}

$hotkeyDataPath = 'EarTrumpet/Interop/Helpers/HotkeyData.cs'
$hotkeyData = (Read-Text $hotkeyDataPath).Replace("`r`n", "`n")
$hotkeyData = Replace-HotkeyOnce $hotkeyData '        public HotkeyData() { }' @'
        public HotkeyData() { }

        public HotkeyData Copy() => new HotkeyData { Key = Key, Modifiers = Modifiers };
'@
$hotkeyData = Replace-HotkeyOnce $hotkeyData @'
            var other = (HotkeyData)obj;
            return other.Key == Key && other.Modifiers == Modifiers;
'@ @'
            var other = obj as HotkeyData;
            return other != null && other.Key == Key && other.Modifiers == Modifiers;
'@
$hotkeyData = Replace-HotkeyOnce $hotkeyData '            return ToString().GetHashCode();' @'
            unchecked { return ((int)Key * 397) ^ (int)Modifiers; }
'@
Write-Text $hotkeyDataPath $hotkeyData.Replace("`n", "`r`n")

$hotkeyEditorPath = 'EarTrumpet/UI/ViewModels/HotkeyViewModel.cs'
$hotkeyEditor = (Read-Text $hotkeyEditorPath).Replace("`r`n", "`n")
$hotkeyEditor = Replace-HotkeyOnce $hotkeyEditor '        private HotkeyData _hotkey;' '        private readonly HotkeyData _hotkey;'
$hotkeyEditor = Replace-HotkeyOnce $hotkeyEditor @'
            _hotkey = hotkey;
            _savedHotkey = new HotkeyData { Key = hotkey.Key, Modifiers = hotkey.Modifiers };
'@ @'
            // Editing must not mutate the settings object or the registered dictionary key.
            _hotkey = hotkey.Copy();
            _savedHotkey = hotkey.Copy();
'@
$hotkeyEditor = Replace-HotkeyOnce $hotkeyEditor @'
        public void OnLostFocus(object sender, RoutedEventArgs e)
        {
            // Disallow e.g. Alt+None modifier-only hotkeys.
            if (_hotkey.Key == System.Windows.Forms.Keys.None &&
                _hotkey.Modifiers != System.Windows.Forms.Keys.None)
            {
                _hotkey.Modifiers = System.Windows.Forms.Keys.None;
                SetHotkeyText();
            }

            if (_hotkey != _savedHotkey)
            {
                _save(_hotkey);
                _savedHotkey = new HotkeyData { Key = _hotkey.Key, Modifiers = _hotkey.Modifiers };
            }
            HotkeyManager.Current.Resume();
        }
'@ @'
        public void OnLostFocus(object sender, RoutedEventArgs e)
        {
            try
            {
                // Disallow e.g. Alt+None modifier-only hotkeys.
                if (_hotkey.Key == System.Windows.Forms.Keys.None &&
                    _hotkey.Modifiers != System.Windows.Forms.Keys.None)
                {
                    _hotkey.Modifiers = System.Windows.Forms.Keys.None;
                    SetHotkeyText();
                }

                if (!_hotkey.Equals(_savedHotkey))
                {
                    // Transfer a snapshot, not the editor's repeatedly reused object.
                    _save(_hotkey.Copy());
                    _savedHotkey = _hotkey.Copy();
                }
            }
            finally
            {
                // A failed save must not leave every native shortcut paused.
                HotkeyManager.Current.Resume();
            }
        }
'@
Write-Text $hotkeyEditorPath $hotkeyEditor.Replace("`n", "`r`n")

$hotkeyManagerPath = 'EarTrumpet/Interop/Helpers/HotkeyManager.cs'
$hotkeyManager = (Read-Text $hotkeyManagerPath).Replace("`r`n", "`n")
$hotkeyManager = Replace-HotkeyOnce $hotkeyManager @'
            public int Id;
'@ @'
            public int Id;
            public bool IsRegistered;
'@
$hotkeyManager = Replace-HotkeyOnce $hotkeyManager @'
        private int _lastId;
'@ @'
        private int _lastId;
        private bool _isPaused;
'@
$hotkeyManager = Replace-HotkeyOnce $hotkeyManager @'
        private void WndProc(Message msg)
        {
            if (msg.Msg == User32.WM_HOTKEY)
            {
                var hotkey = new HotkeyData(msg);
                Trace.WriteLine($"HotkeyManager: KeyPressed: {hotkey}");
                KeyPressed?.Invoke(hotkey);
            }
        }
'@ @'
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
'@
$hotkeyManager = Replace-HotkeyOnce $hotkeyManager @'
        public void Register(HotkeyData hotkey)
        {
            if (hotkey.IsEmpty)
            {
                return;
            }

            Entry entry;
            if (_data.ContainsKey(hotkey))
            {
                entry = _data[hotkey];
            }
            else
            {
                entry = _data[hotkey] = new Entry { Id = ++_lastId, Hotkey = hotkey };
                User32.RegisterHotKey(_window.Handle, entry.Id, hotkey.GetInteropModifiers(), (uint)hotkey.Key);
            }

            entry.RefCount++;

            Trace.WriteLine($"HotkeyManager: Register: {hotkey}");
        }

        public void Unregister(HotkeyData hotkey)
        {
            if (hotkey.IsEmpty) return;

            var entry = _data[hotkey];
            entry.RefCount--;

            Trace.WriteLine($"HotkeyManager: Unregister: {hotkey} {entry.RefCount}");
            if (entry.RefCount == 0)
            {
                User32.UnregisterHotKey(_window.Handle, entry.Id);
                _data.Remove(hotkey);
            }

        }

        public void Pause()
        {
            Trace.WriteLine($"HotkeyManager: Pause");
            foreach (var entry in _data.Values)
            {
                User32.UnregisterHotKey(_window.Handle, entry.Id);
            }
        }

        public void Resume()
        {
            Trace.WriteLine($"HotkeyManager: Resume");
            foreach (var entry in _data.Values)
            {
                User32.RegisterHotKey(_window.Handle, entry.Id, entry.Hotkey.GetInteropModifiers(), (uint)entry.Hotkey.Key);
            }
        }
'@ @'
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
'@
Write-Text $hotkeyManagerPath $hotkeyManager.Replace("`n", "`r`n")
