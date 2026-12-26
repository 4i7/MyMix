# Guard the moved-session terminal cleanup against upstream source drift.
$collectionPath = 'EarTrumpet/DataModel/WindowsAudio/Internal/AudioDeviceSessionCollection.cs'
$collectionText = Read-Text $collectionPath
$oldHandler = @'
        private void MovedSession_PropertyChanged(object sender, System.ComponentModel.PropertyChangedEventArgs e)
        {
            var session = (IAudioDeviceSession)sender;

            if (e.PropertyName == nameof(session.State) && session.State == SessionState.Active)
            {
                _movedSessions.Remove(session);
                session.PropertyChanged -= MovedSession_PropertyChanged;

                AddSession(session);
            }
        }
'@
$newHandler = @'
        private void MovedSession_PropertyChanged(object sender, System.ComponentModel.PropertyChangedEventArgs e)
        {
            var session = (IAudioDeviceSession)sender;
            if (e.PropertyName != nameof(session.State)) return;

            var state = session.State;
            if (state != SessionState.Active && state != SessionState.Expired) return;

            // A moved stream is hidden, not immortal. Forget terminal streams and ignore
            // notifications for a stream that is no longer in this collection.
            if (!_movedSessions.Remove(session)) return;
            session.PropertyChanged -= MovedSession_PropertyChanged;

            if (state == SessionState.Active)
            {
                AddSession(session);
            }
        }
'@
$oldHandler = $oldHandler -replace "\r\n", "`n"
$newHandler = $newHandler -replace "\r\n", "`n"
$handlerMatches = [regex]::Matches($collectionText, '(?ms)^        private void MovedSession_PropertyChanged\(object sender, System\.ComponentModel\.PropertyChangedEventArgs e\)\r?\n        \{.*?^        \}')
if ($handlerMatches.Count -ne 1) { throw 'Expected exactly one moved-session state handler.' }
$handlerMatch = $handlerMatches[0]
$currentHandler = $handlerMatch.Value -replace "\r\n", "`n"
if ($currentHandler -ceq $newHandler) {
    # Already materialized.
}
elseif ($currentHandler -ceq $oldHandler) {
    $replacement = if ($handlerMatch.Value.Contains("`r`n")) { $newHandler.Replace("`n", "`r`n") } else { $newHandler }
    Write-Text $collectionPath ($collectionText.Substring(0, $handlerMatch.Index) + $replacement + $collectionText.Substring($handlerMatch.Index + $handlerMatch.Length))
}
else { throw 'Moved-session state handler changed upstream; review the terminal cleanup before importing.' }
