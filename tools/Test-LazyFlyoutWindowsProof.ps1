#Requires -Version 5.1
<# One proof-only same-binary eager/lazy comparison. Run on a disposable public
   GitHub-hosted Windows runner only. Never launch on a personal machine.
   -PrepareOnly exercises the pinned-source transformation without building/running. #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [switch]$PrepareOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$subject = (Resolve-Path -LiteralPath $SourceRoot).Path
$harnessRoot = Split-Path -Parent $PSScriptRoot
$expectedSha = 'cc76bf930af13fd5819d964856ce450bf9c9cb08'
$expectedTree = '480b1cab4ddcaae8397cde6dbd12410782205c59'
if ($subject -eq $harnessRoot) { throw 'Use a separate disposable subject checkout.' }
if (-not $PrepareOnly -and ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows')) {
    throw 'Native proof is restricted to GitHub-hosted Windows.'
}
if ((git -C $subject rev-parse HEAD).Trim() -cne $expectedSha -or $LASTEXITCODE -ne 0) { throw 'Subject commit mismatch.' }
if ((git -C $subject rev-parse 'HEAD^{tree}').Trim() -cne $expectedTree -or $LASTEXITCODE -ne 0) { throw 'Subject tree mismatch.' }
if (@(git -C $subject status --porcelain).Count -ne 0 -or $LASTEXITCODE -ne 0) { throw 'Subject must be a clean disposable checkout.' }
$encoding = New-Object System.Text.UTF8Encoding($false)
function Replace-Exact([string]$text, [string]$old, [string]$new) {
    if ([regex]::Matches($text, [regex]::Escape($old)).Count -ne 1) { throw "Proof source anchor changed: $old" }
    $text.Replace($old, $new)
}
$app = Join-Path $subject 'EarTrumpet/App.xaml.cs'
$registry = Join-Path $subject 'EarTrumpet/DataModel/Storage/Internal/RegistrySettingsBag.cs'
$fixture = Join-Path $PSScriptRoot 'tests/LazyFlyoutWindowsProof.cs'
Write-Host "Subject $expectedSha tree $expectedTree; fixture SHA256 $((Get-FileHash $fixture -Algorithm SHA256).Hash)"
$appText = [IO.File]::ReadAllText($app)
$registryText = [IO.File]::ReadAllText($registry)
$anchor = '            _isStartupComplete = true;'
$injection = $anchor + "`r`n" + @'
            if (Environment.GetCommandLineArgs().Contains("--lazy-window-proof"))
            {
                StartLazyWindowProof();
                return;
            }
'@
$appText = Replace-Exact $appText $anchor $injection
# The instrumented executable is intentionally not suitable for ordinary use.
# Use a fresh per-process GUID registry namespace, never the user's MyMix key.
$registryText = Replace-Exact $registryText '@"Software\MyMix";' '@"Software\MyMixLazyProof\" + Guid.ParseExact(Environment.GetEnvironmentVariable("MYMIX_LAZY_PROOF_PROFILE"), "N").ToString("N");'
[IO.File]::WriteAllText($app, $appText + "`r`n" + [IO.File]::ReadAllText($fixture), $encoding)
[IO.File]::WriteAllText($registry, $registryText, $encoding)
$changed = @(git -C $subject diff --name-only HEAD --)
$expected = @('EarTrumpet/App.xaml.cs','EarTrumpet/DataModel/Storage/Internal/RegistrySettingsBag.cs')
if ($LASTEXITCODE -ne 0 -or $changed.Count -ne 2 -or @($changed | Where-Object { $_ -notin $expected }).Count -ne 0) { throw 'Proof changed unexpected source paths.' }
foreach ($path in @($app,$registry)) { Write-Host "Instrumented $path $((Get-FileHash $path -Algorithm SHA256).Hash)" }
if ($PrepareOnly) { Write-Host 'PASS pinned-source instrumentation only (no native build/run).'; return }
if (-not $env:MYMIX_TARGET_FRAMEWORK_ROOT) { throw 'Portable .NET Framework reference assemblies must be prepared.' }
& msbuild (Join-Path $subject 'EarTrumpet/MyMix.csproj') /m /p:Configuration=Release /p:Platform=x86 "/p:TargetFrameworkRootPath=$env:MYMIX_TARGET_FRAMEWORK_ROOT"
if ($LASTEXITCODE -ne 0) { throw 'Proof-only application build failed.' }
$exe = Join-Path $subject 'Build/Release/MyMix.exe'
$exeHash = (Get-FileHash $exe -Algorithm SHA256).Hash
Write-Host "One instrumented executable SHA256: $exeHash"
Write-Host 'Same-binary eager control is a proxy: it creates/shows/hides the candidate flyout at CompleteStartup after the audio/tray setup. Pre-#30 ContinueStartup created it earlier, before audio-loaded completion. Do not claim a historical baseline speed comparison.'
$resultsDir = Join-Path $env:RUNNER_TEMP ('MyMixLazyProof-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $resultsDir | Out-Null
$failed = $false
$summaries = @()
# Balanced AB/BA pairs (file cache is not reset), plus a dedicated settings-only run
# so its WPF initialization cannot warm the actual first flyout observations.
$cases = @('eager','lazy','lazy','eager','settings')
for ($index = 0; $index -lt $cases.Count; $index++) {
    $mode = $cases[$index]
    $suffix = [Guid]::NewGuid().ToString('N')
    $result = Join-Path $resultsDir "$index-$mode.tsv"
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $exe
    $start.WorkingDirectory = Split-Path -Parent $exe
    $start.Arguments = '--lazy-window-proof'
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['MYMIX_MUTEX_SUFFIX'] = 'lazy-proof-' + $suffix
    $start.EnvironmentVariables['MYMIX_LAZY_PROOF_PROFILE'] = $suffix
    $start.EnvironmentVariables['MYMIX_LAZY_PROOF_MODE'] = $mode
    $start.EnvironmentVariables['MYMIX_LAZY_PROOF_OUTPUT'] = $result
    $process = $null
    $ownedHandle = $false
    $exitCode = $null
    $cleanupUncertain = $false
    try {
        if ((Get-FileHash $exe -Algorithm SHA256).Hash -cne $exeHash) { throw 'Executable changed between cases.' }
        $process = [Diagnostics.Process]::Start($start)
        [void]$process.Handle # retain the original process handle
        $ownedHandle = $true
        Write-Host "Case $index $mode, owned PID $($process.Id)"
        if (-not $process.WaitForExit(35000)) {
            Write-Host 'Timed out; terminate only this proof-owned process.'
            $process.Kill()
            if (-not $process.WaitForExit(5000)) { $cleanupUncertain = $true }
        } else { $exitCode = $process.ExitCode }
    }
    catch { Write-Host "Case launch/wait failed: $($_.Exception.Message)" }
    finally {
        if ($null -ne $process) {
            try {
                if (-not $process.HasExited) {
                    if ($ownedHandle) {
                        $process.Kill()
                        if (-not $process.WaitForExit(5000)) { $cleanupUncertain = $true }
                    } else { $cleanupUncertain = $true }
                }
            } catch { $cleanupUncertain = $true; Write-Host "Owned process cleanup failed: $($_.Exception.Message)" }
            finally { $process.Dispose() }
        }
        # Raw records first, including failed/partial cases: never gate publication
        # on a successful exit or a favorable benchmark result.
        Write-Host "=== RAW $index $mode (exit=$exitCode) ==="
        if (Test-Path -LiteralPath $result) { Get-Content -LiteralPath $result | Write-Host } else { Write-Host 'No proof rows were produced.' }
    }
    if ($cleanupUncertain) { $failed = $true; Write-Host 'Original proof process cleanup could not be confirmed; do not launch another case.'; break }
    if (-not (Test-Path -LiteralPath $result)) { $failed = $true; continue }
    $rows = @(Import-Csv -LiteralPath $result -Delimiter "`t")
    if ($rows.Count -eq 0) { $failed = $true; Write-Host 'Proof file contains no records.'; continue }
    $required = if ($mode -eq 'settings') { @('settings_open','settings_closed_alive') } else { @('pre_first_open_1','pre_first_open_2','pre_first_open_3','first_open','first_close','reopen','reclose','post_close_1','post_close_2','post_close_3') }
    $required += @('explicit_shutdown_requested','exit_event')
    $missing = @($required | Where-Object { $phase = $_; @($rows | Where-Object Phase -eq $phase).Count -ne 1 })
    if ($exitCode -ne 0 -or $missing.Count -ne 0 -or 'failure' -in $rows.Phase) {
        Write-Host "Case incomplete/failure: exit=$exitCode missing=$($missing -join ',')"
        $failed = $true
        continue
    }
    if ($mode -ne 'settings') {
        $pre = @($rows | Where-Object Phase -like 'pre_first_open_*')
        $post = @($rows | Where-Object Phase -like 'post_close_*')
        $summaries += [pscustomobject]@{
            Index=$index; Mode=$mode; DevicesBefore=($pre | Select-Object -First 1).Devices; AppsBefore=($pre | Select-Object -First 1).Apps
            PrePrivateBytesP50=@($pre | ForEach-Object { [long]$_.PrivateBytes } | Sort-Object)[1]
            PostPrivateBytesP50=@($post | ForEach-Object { [long]$_.PrivateBytes } | Sort-Object)[1]
            PostWorkingSetBytesP50=@($post | ForEach-Object { [long]$_.WorkingSetBytes } | Sort-Object)[1]
            FirstOpenMs=[long]($rows | Where-Object Phase -eq 'first_open').OperationMs
            FirstCloseMs=[long]($rows | Where-Object Phase -eq 'first_close').OperationMs
            ReopenMs=[long]($rows | Where-Object Phase -eq 'reopen').OperationMs
        }
    }
}
Write-Host 'Timings are request-to-WPF Open/Hidden (including debounce/animation and observation interval), not visual first paint. PrivateBytes is committed private memory; WorkingSetBytes is resident including shared pages.'
Write-Host '=== Completed case summaries (raw per-process results, not a significance test) ==='
ConvertTo-Json -InputObject @($summaries) -Depth 4 | Write-Host
if ($failed -or $summaries.Count -ne 4) { throw 'Incomplete native proof: inspect raw records; do not claim a memory/latency pass.' }
Write-Host 'Native lifecycle proof completed. Compare balanced pairs only if the reported device/session topology agrees; no automatic memory target or speed claim.'
