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
            if (_hotkey != _savedHotkey)
            {
                _save(_hotkey);
                _savedHotkey = new HotkeyData { Key = _hotkey.Key, Modifiers = _hotkey.Modifiers };
            }
'@ @'
            if (!_hotkey.Equals(_savedHotkey))
            {
                // Transfer a snapshot, not the editor's repeatedly reused object.
                _save(_hotkey.Copy());
                _savedHotkey = _hotkey.Copy();
            }
'@
Write-Text $hotkeyEditorPath $hotkeyEditor.Replace("`n", "`r`n")

$hotkeyManagerPath = 'EarTrumpet/Interop/Helpers/HotkeyManager.cs'
$hotkeyManager = (Read-Text $hotkeyManagerPath).Replace("`r`n", "`n")
$hotkeyManager = Replace-HotkeyOnce $hotkeyManager @'
                entry = _data[hotkey] = new Entry { Id = ++_lastId, Hotkey = hotkey };
                User32.RegisterHotKey(_window.Handle, entry.Id, hotkey.GetInteropModifiers(), (uint)hotkey.Key);
'@ @'
                // The manager owns an unexposed snapshot: mutable caller values cannot rehash the entry.
                var snapshot = hotkey.Copy();
                entry = _data[snapshot] = new Entry { Id = ++_lastId, Hotkey = snapshot };
                User32.RegisterHotKey(_window.Handle, entry.Id, snapshot.GetInteropModifiers(), (uint)snapshot.Key);
'@
Write-Text $hotkeyManagerPath $hotkeyManager.Replace("`n", "`r`n")
