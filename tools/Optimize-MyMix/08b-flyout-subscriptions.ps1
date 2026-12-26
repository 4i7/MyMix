# Upstream's collapsed replacement clears Devices without detaching the flyout.
# Preserve the Reset/Add notifications expected by the bound view.
& {
    $path = Resolve-RepoPath 'EarTrumpet/UI/ViewModels/FlyoutViewModel.cs'
    $source = [IO.File]::ReadAllText($path)
    $nl = if ($source.Contains("`r`n")) { "`r`n" } else { "`n" }
    $old = @(
        '                    Devices.Clear();'
        '                    foundAllDevice.Apps.CollectionChanged += Apps_CollectionChanged;'
        '                    Devices.Add(foundAllDevice);'
    ) -join $nl
    $new = @(
        '                    // Close any popup before removing its visual anchor.'
        '                    Dialog.IsVisible = false;'
        '                    foreach (var previous in Devices)'
        '                    {'
        '                        previous.Apps.CollectionChanged -= Apps_CollectionChanged;'
        '                    }'
        '                    Devices.Clear();'
        '                    AddDevice(foundAllDevice);'
    ) -join $nl
    $oldCount = [regex]::Matches($source, [regex]::Escape($old)).Count
    $newCount = [regex]::Matches($source, [regex]::Escape($new)).Count
    if ($oldCount -eq 0 -and $newCount -eq 1) { return }
    if ($oldCount -ne 1 -or $newCount -ne 0) {
        throw 'Flyout default-device replacement changed upstream; review ownership before regenerating.'
    }
    # This upstream file uses UTF-8 with BOM.
    [IO.File]::WriteAllText($path, $source.Replace($old, $new), [Text.UTF8Encoding]::new($true))
}
