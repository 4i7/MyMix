#Requires -Version 7.0
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$files = @(
    'EarTrumpet/BindableBase.cs',
    'EarTrumpet/DataModel/Audio/IAudioDevice.cs',
    'EarTrumpet/DataModel/Audio/IAudioDeviceSession.cs',
    'EarTrumpet/DataModel/Audio/IAudioDeviceManager.cs',
    'EarTrumpet/DataModel/Audio/IStreamWithVolumeControl.cs',
    'EarTrumpet/DataModel/Audio/SessionState.cs',
    'EarTrumpet/DataModel/WindowsAudio/Internal/IAudioDeviceSessionInternal.cs',
    'EarTrumpet/DataModel/WindowsAudio/Internal/AudioDeviceSessionCollection.cs',
    'EarTrumpet/DataModel/WindowsAudio/Internal/AudioDeviceSessionGroup.cs',
    'tools/tests/MovedSessionExpiryFixture.cs'
) | ForEach-Object { Join-Path $root $_ }

# Check the actual production getter in isolation against the state projection
# used in the collection fixture. This preserves hidden, potentially reversible
# native expiry until the process/session disconnect is terminal.
$sessionSource = [IO.File]::ReadAllText((Join-Path $root 'EarTrumpet/DataModel/WindowsAudio/Internal/AudioDeviceSession.cs'))
$stateMatches = [regex]::Matches($sessionSource, '(?ms)^        public SessionState State\r?\n        \{.*?^        \}')
if ($stateMatches.Count -ne 1) { throw 'Expected exactly one production session State getter.' }
$fixtureHead = @'
using System;
namespace MyMixMovedStateContract
{
    public enum SessionState { Invalid, Expired, Moved, Inactive, Active }
    public enum AudioSessionState { Inactive, Active, Expired }
    public sealed class GetterFixture
    {
        private bool _isDisconnected;
        private bool _isMoved = true;
        private AudioSessionState _state = AudioSessionState.Inactive;
'@
$fixtureTail = @'
        public static void Run()
        {
            var subject = new GetterFixture();
            if (subject.State != SessionState.Moved) throw new Exception("Moved state was not preserved.");
            subject._state = AudioSessionState.Expired;
            if (subject.State != SessionState.Moved) throw new Exception("Raw native expiry was incorrectly terminal while hidden.");
            subject._isDisconnected = true;
            if (subject.State != SessionState.Expired) throw new Exception("Disconnect did not dominate moved/raw state.");
            subject._isDisconnected = false;
            subject._isMoved = false;
            if (subject.State != SessionState.Expired) throw new Exception("Visible native expiry mapping changed.");
            subject._state = AudioSessionState.Active;
            if (subject.State != SessionState.Active) throw new Exception("Active state mapping changed.");
        }
    }
}
'@
Add-Type -TypeDefinition ($fixtureHead + "`n" + $stateMatches[0].Value + "`n" + $fixtureTail)
[MyMixMovedStateContract.GetterFixture]::Run()

# Compile the production collection/group source, not a reimplementation of
# the state handler. Only external dispatcher/audio objects are substituted.
Add-Type -Path $files
[EarTrumpet.DataModel.WindowsAudio.Internal.MovedSessionExpiryFixture]::Run()
Write-Host 'Moved-session expiry fixture passed: terminal disconnect while moved, reversible native expiry retained, stale notifications, rerouting, active rejoin, visible expiry and 100-cycle churn. No native COM release proof.'
