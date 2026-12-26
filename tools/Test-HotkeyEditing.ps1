#Requires -Version 5.1
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Compile the actual editor/settings/manager sources against deterministic boundary doubles.
# Does not access the desktop, register a real global hotkey, or touch the user registry.
$project = Join-Path $PSScriptRoot 'tests\HotkeyEditingHarness.csproj'
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('MyMixHotkeyTest-' + [Guid]::NewGuid().ToString('N'))
$output = Join-Path $testRoot 'bin'
$intermediate = Join-Path $testRoot 'obj'
try {
    New-Item -ItemType Directory -Path $testRoot | Out-Null
    $buildArguments = @($project, '/nologo', '/p:Configuration=Release', "/p:OutputPath=$output", "/p:BaseIntermediateOutputPath=$intermediate")
    if ($env:MYMIX_TARGET_FRAMEWORK_ROOT) {
        $buildArguments += "/p:TargetFrameworkRootPath=$env:MYMIX_TARGET_FRAMEWORK_ROOT"
    }
    & msbuild @buildArguments
    if ($LASTEXITCODE -ne 0) { throw 'Hotkey editing harness build failed.' }
    & (Join-Path $output 'MyMix.HotkeyEditingHarness.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Hotkey editing regression test failed.' }
}
finally {
    if (Test-Path -LiteralPath $testRoot) { Remove-Item -LiteralPath $testRoot -Recurse -Force }
}
