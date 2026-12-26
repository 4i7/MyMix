#Requires -Version 5.1
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('MyMixBehavior-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
try {
    # Run against the built application, without adding a test executable to the release directory.
    $assembly = Join-Path $testRoot 'MyMix.exe'
    Copy-Item -LiteralPath (Join-Path $root 'Build\Release\MyMix.exe') -Destination $assembly
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
    $exe = Join-Path $testRoot 'SettingsRecoveryTest.exe'
    & $csc /nologo /platform:x86 /warnaserror+ "/r:$assembly" "/out:$exe" (Join-Path $PSScriptRoot 'tests\SettingsRecovery.cs')
    if ($LASTEXITCODE -ne 0) { throw 'Settings recovery harness compilation failed.' }
    & $exe
    if ($LASTEXITCODE -ne 0) { throw 'Settings recovery regression.' }

    & (Join-Path $PSScriptRoot 'Test-HotkeyEditing.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Hotkey editing regression.' }
    & dotnet run --project (Join-Path $PSScriptRoot 'tests\FlyoutSubscriptions\FlyoutSubscriptions.csproj') --configuration Release
    if ($LASTEXITCODE -ne 0) { throw 'Flyout subscription regression.' }
    # Run these independently in PowerShell 7 so their Add-Type assemblies cannot
    # collide with an earlier fixture or with Windows PowerShell 5.1's .NET Framework.
    & pwsh -NoLogo -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Test-MovedSessionExpiry.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'Moved-session expiry regression.' }
    & pwsh -NoLogo -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Measure-MyMixProcess.ps1') -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'Measurement harness self-test regression.' }
}
finally {
    Remove-Item -LiteralPath $testRoot -Recurse -Force
}
