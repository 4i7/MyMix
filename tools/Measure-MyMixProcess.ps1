#Requires -Version 5.1
<#
.SYNOPSIS
  Optional, isolated Windows process benchmark for two built MyMix Release
  binaries. No UI input, volume changes, hotplug, artifact upload or CI publish.
.DESCRIPTION
  Run ONLY in a disposable Windows test profile/VM. Normal MyMix startup may
  restore persisted endpoint routing; the mutex suffix does not isolate HKCU or
  Core Audio policy. This script does not change or reset the OS file cache.
  "SmokeSpawnToExitMs" combines startup and smoke shutdown (not first paint).
  "Steady" means elapsed from process launch, not proven tray readiness.
  A normal run is terminated only via the Process object and handle returned by
  its own CreateProcess call, never by looking up a PID or killing by name.
  Keep baseline/candidate build trees intact; reference labels are supplied by
  caller. Main executable SHA-256 hashes are measured and rechecked. WorkingSet
  includes shared pages; PrivateBytes is committed private bytes, not resident
  private working set. CPU percent is relative to one logical processor.
.EXAMPLE
  powershell -File .\tools\Measure-MyMixProcess.ps1 -Baseline C:\bench\base\MyMix.exe -BaselineRef <baseline-sha> -Candidate C:\bench\new\MyMix.exe -CandidateRef <candidate-sha> -IsolatedTestProfile > result.json
.EXAMPLE
  pwsh -NoProfile -File ./tools/Measure-MyMixProcess.ps1 -SelfTest
#>
[CmdletBinding(DefaultParameterSetName = 'Benchmark')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Benchmark')][string]$Baseline,
    [Parameter(Mandatory, ParameterSetName = 'Benchmark')][string]$BaselineRef,
    [Parameter(Mandatory, ParameterSetName = 'Benchmark')][string]$Candidate,
    [Parameter(Mandatory, ParameterSetName = 'Benchmark')][string]$CandidateRef,
    [Parameter(Mandatory, ParameterSetName = 'Benchmark')][switch]$IsolatedTestProfile,
    [Parameter(ParameterSetName = 'Benchmark')][ValidateRange(1, 10)][int]$Runs = 5,
    [Parameter(ParameterSetName = 'Benchmark')][ValidateRange(15, 120)][int]$WarmSeconds = 45,
    [Parameter(ParameterSetName = 'Benchmark')][ValidateRange(5, 120)][int]$Samples = 20,
    [Parameter(ParameterSetName = 'Benchmark')][ValidateRange(200, 2000)][int]$IntervalMs = 1000,
    [Parameter(ParameterSetName = 'Benchmark')][ValidateRange(1000, 60000)][int]$SmokeTimeoutMs = 15000,
    [Parameter(Mandatory, ParameterSetName = 'SelfTest')][switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-NearestRank([double[]]$Values, [double]$Probability) {
    if ($Values.Count -eq 0 -or $Probability -le 0 -or $Probability -gt 1) {
        throw 'Invalid percentile input.'
    }
    $sorted = @($Values | Sort-Object)
    $index = [int][Math]::Ceiling($Probability * $sorted.Count) - 1
    return $sorted[$index]
}

function Get-SteadySummary([object[]]$Rows, [int]$RequiredSamples) {
    $steady = @($Rows | Where-Object { $_.Phase -eq 'steady' })
    if ($steady.Count -ne $RequiredSamples -or $steady.Count -lt 2) {
        throw 'Incomplete steady sample window.'
    }
    for ($i = 1; $i -lt $steady.Count; $i++) {
        if ($steady[$i].ElapsedMs -le $steady[$i - 1].ElapsedMs -or
            $steady[$i].CpuMs -lt $steady[$i - 1].CpuMs) {
            throw 'Non-monotonic measurement.'
        }
    }
    $wallMs = [double]($steady[-1].ElapsedMs - $steady[0].ElapsedMs)
    $cpuMs = [double]($steady[-1].CpuMs - $steady[0].CpuMs)

    return [pscustomobject]@{
        Samples = $steady.Count
        WindowMs = $wallMs
        CpuDeltaMs = $cpuMs
        CpuPercentOneLogicalProcessor = 100.0 * $cpuMs / $wallMs
        PrivateBytesP50 = Get-NearestRank @($steady | ForEach-Object { [double]$_.PrivateBytes }) 0.50
        PrivateBytesP95 = Get-NearestRank @($steady | ForEach-Object { [double]$_.PrivateBytes }) 0.95
        WorkingSetBytesP50 = Get-NearestRank @($steady | ForEach-Object { [double]$_.WorkingSetBytes }) 0.50
        WorkingSetBytesP95 = Get-NearestRank @($steady | ForEach-Object { [double]$_.WorkingSetBytes }) 0.95
        HandlesP50 = Get-NearestRank @($steady | ForEach-Object { [double]$_.Handles }) 0.50
        HandlesP95 = Get-NearestRank @($steady | ForEach-Object { [double]$_.Handles }) 0.95
    }
}

function Get-CleanupDisposition([bool]$HandlePinned, [bool]$HasExited, [bool]$Smoke, [string]$Status) {
    if (-not $HandlePinned) { return 'originalHandleUnavailable' }
    if (-not $HasExited) { return 'terminateOwnProcess' }
    if (-not $Smoke -and $Status -eq 'ok') { return 'unexpectedNormalExit' }
    return 'none'
}

function Invoke-SummarySelfTest {
    $rows = @(
        [pscustomobject]@{ Phase = 'settling'; ElapsedMs = 10; CpuMs = 800; PrivateBytes = 9999; WorkingSetBytes = 9999; Handles = 9999 }
        [pscustomobject]@{ Phase = 'steady'; ElapsedMs = 1000; CpuMs = 100; PrivateBytes = 30; WorkingSetBytes = 80; Handles = 4 }
        [pscustomobject]@{ Phase = 'steady'; ElapsedMs = 1500; CpuMs = 120; PrivateBytes = 10; WorkingSetBytes = 100; Handles = 2 }
        [pscustomobject]@{ Phase = 'steady'; ElapsedMs = 2000; CpuMs = 150; PrivateBytes = 20; WorkingSetBytes = 90; Handles = 3 }
    )
    $summary = Get-SteadySummary $rows 3
    if ($summary.PrivateBytesP50 -ne 20 -or $summary.PrivateBytesP95 -ne 30 -or
        $summary.WorkingSetBytesP50 -ne 90 -or $summary.WorkingSetBytesP95 -ne 100 -or
        $summary.HandlesP50 -ne 3 -or $summary.HandlesP95 -ne 4 -or
        $summary.CpuDeltaMs -ne 50 -or $summary.CpuPercentOneLogicalProcessor -ne 5) {
        throw 'Steady summary fixture failed.'
    }
    $incompleteRejected = $false
    try { [void](Get-SteadySummary $rows 4) } catch { $incompleteRejected = $true }
    if (-not $incompleteRejected) { throw 'Incomplete sample window was not rejected.' }

    # A bad middle sample must not be hidden by a valid first/last delta.
    $rows[2].CpuMs = 90
    $nonmonotonicRejected = $false
    try { [void](Get-SteadySummary $rows 3) } catch { $nonmonotonicRejected = $true }
    if (-not $nonmonotonicRejected) { throw 'Non-monotonic CPU fixture was not rejected.' }
    $rows[2].CpuMs = 120
    $rows[2].ElapsedMs = 1000
    $duplicateTimeRejected = $false
    try { [void](Get-SteadySummary $rows 3) } catch { $duplicateTimeRejected = $true }
    if (-not $duplicateTimeRejected) { throw 'Duplicate sample time fixture was not rejected.' }
    if ((Get-CleanupDisposition $false $false $false 'failed') -ne 'originalHandleUnavailable' -or
        (Get-CleanupDisposition $true $false $false 'ok') -ne 'terminateOwnProcess' -or
        (Get-CleanupDisposition $true $false $true 'failed') -ne 'terminateOwnProcess' -or
        (Get-CleanupDisposition $true $true $false 'ok') -ne 'unexpectedNormalExit' -or
        (Get-CleanupDisposition $true $true $true 'ok') -ne 'none' -or
        (Get-CleanupDisposition $true $true $false 'failed') -ne 'none') {
        throw 'Cleanup disposition fixture failed.'
    }
    Write-Output 'Measurement self-test passed (steady percentiles, CPU delta, invalid samples, and cleanup disposition including late normal exit).'
}

function Get-Binary([string]$Path, [string]$Ref, [string]$Label) {
    if ($Ref -notmatch '^[0-9a-fA-F]{40}$') { throw 'Use a full Git commit SHA as the reference label.' }
    $file = (Resolve-Path -LiteralPath $Path).Path
    if ((Split-Path -Leaf $file) -ine 'MyMix.exe' -or -not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw 'Expected a built MyMix.exe.'
    }
    return [pscustomobject]@{
        Label = $Label
        Reference = $Ref
        Path = $file
        Sha256 = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    }
}

function Invoke-Measure($Binary, [bool]$Smoke, [int]$Round) {
    if (Get-Process -Name MyMix -ErrorAction SilentlyContinue) {
        throw 'Another MyMix process exists. Refusing to benchmark.'
    }
    $result = [ordered]@{
        Label = $Binary.Label
        Round = $Round
        Mode = $(if ($Smoke) { 'smoke' } else { 'normalHiddenIdle' })
        Status = 'ok'
        Pid = $null
        ExitCode = $null
        SmokeSpawnToExitMs = $null
        Cleanup = 'none'
        Samples = @()
        Steady = $null
        Error = $null
    }

    $process = $null
    $handlePinned = $false
    $rows = @()
    $previousSuffix = $env:MYMIX_MUTEX_SUFFIX
    try {
        $env:MYMIX_MUTEX_SUFFIX = 'bench-' + [Guid]::NewGuid().ToString('N')
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $Binary.Path
        $info.WorkingDirectory = Split-Path -Parent $Binary.Path
        $info.UseShellExecute = $false
        if ($Smoke) { $info.Arguments = '--smoke-test' }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $process = [Diagnostics.Process]::Start($info)
        if ($null -eq $process) { throw 'Process start returned no process.' }
        $result.Pid = $process.Id
        # The non-shell Start retains the original native process handle.
        [void]$process.Handle
        $handlePinned = $true

        if ($Smoke) {
            if (-not $process.WaitForExit($SmokeTimeoutMs)) { throw 'Smoke timed out.' }
            $result.SmokeSpawnToExitMs = $timer.ElapsedMilliseconds
            $result.ExitCode = $process.ExitCode
            if ($result.ExitCode -ne 0) { throw 'Smoke exit code was nonzero.' }
        }
        else {
            $steadyCount = 0
            $deadlineMs = $WarmSeconds * 1000 + ($Samples + 10) * $IntervalMs
            while ($steadyCount -lt $Samples) {
                $process.Refresh()
                if ($process.HasExited) { throw 'Normal launch exited during observation.' }
                $elapsed = $timer.ElapsedMilliseconds
                if ($elapsed -gt $deadlineMs) { throw 'Sample window deadline exceeded.' }
                $phase = if ($elapsed -ge $WarmSeconds * 1000) { 'steady' } else { 'settling' }
                $rows += [pscustomobject]@{
                    ElapsedMs = $elapsed
                    Phase = $phase
                    PrivateBytes = $process.PrivateMemorySize64
                    WorkingSetBytes = $process.WorkingSet64
                    CpuMs = $process.TotalProcessorTime.TotalMilliseconds
                    Handles = $process.HandleCount
                    Threads = $process.Threads.Count
                }
                if ($phase -eq 'steady') { $steadyCount++ }
                if ($steadyCount -lt $Samples) { Start-Sleep -Milliseconds $IntervalMs }
            }
            $result.Steady = Get-SteadySummary $rows $Samples
        }
    }
    catch {
        $result.Status = 'failed'
        $result.Error = $_.Exception.Message
    }
    finally {
        $result.Samples = $rows
        try {
            if ($null -ne $process) {
                # Never re-resolve a missing original handle by PID/name in cleanup.
                $exited = $false
                if ($handlePinned) { $exited = $process.HasExited }
                switch (Get-CleanupDisposition $handlePinned $exited $Smoke $result.Status) {
                    'originalHandleUnavailable' {
                        $result.Cleanup = 'originalHandleUnavailable'
                        $result.Status = 'failed'
                    }
                    'terminateOwnProcess' {
                        $process.Kill()
                        if (-not $process.WaitForExit(5000)) { throw 'Own process did not terminate.' }
                        $result.Cleanup = 'forcedOwnProcess'
                    }
                    'unexpectedNormalExit' {
                        $result.Status = 'failed'
                        $result.ExitCode = $process.ExitCode
                        $result.Error = 'Normal process exited before intended cleanup.'
                    }
                    'none' { }
                    default { throw 'Unknown cleanup disposition.' }
                }
            }
        }
        catch {
            $result.Status = 'failed'
            $result.Error = "$($result.Error); cleanup: $($_.Exception.Message)"
        }
        finally {
            if ($null -ne $process) { $process.Dispose() }
            $env:MYMIX_MUTEX_SUFFIX = $previousSuffix
        }
    }
    return [pscustomobject]$result
}

if ($PSCmdlet.ParameterSetName -eq 'SelfTest') {
    if (-not $SelfTest) { throw 'SelfTest switch must be true.' }
    Invoke-SummarySelfTest
    return
}

if (-not $IsolatedTestProfile -or [Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Requires an isolated disposable Windows test profile, not an active user desktop.'
}
$base = Get-Binary $Baseline $BaselineRef 'baseline'
$next = Get-Binary $Candidate $CandidateRef 'candidate'
if ($base.Path -ieq $next.Path) { throw 'Use separate baseline and candidate build paths.' }

$results = @()
$failed = $false
:runLoop for ($round = 1; $round -le $Runs; $round++) {
    $order = if ($round % 2 -eq 1) { @($base, $next) } else { @($next, $base) }
    foreach ($binary in $order) {
        foreach ($smoke in @($true, $false)) {
            $result = Invoke-Measure $binary $smoke $round
            $results += $result
            if ($result.Status -ne 'ok') {
                $failed = $true
                break runLoop
            }
        }
    }
}
foreach ($binary in @($base, $next)) {
    if ((Get-FileHash -LiteralPath $binary.Path -Algorithm SHA256).Hash -ne $binary.Sha256) {
        throw 'Measured executable changed during the benchmark.'
    }
}

[pscustomobject]@{
    SchemaVersion = 1
    Utc = (Get-Date).ToUniversalTime().ToString('o')
    OS = [Environment]::OSVersion.VersionString
    LogicalProcessors = [Environment]::ProcessorCount
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    WarmSeconds = $WarmSeconds
    IntervalMs = $IntervalMs
    RequestedSamples = $Samples
    Binaries = @($base, $next)
    Results = $results
    Success = (-not $failed)
    Limitations = @(
        'Fresh process, not cleared OS cache'
        'PrivateBytes is private committed memory; WorkingSetBytes includes shared memory'
        'Smoke duration combines launch and exit, not first paint or graceful shutdown alone'
        'Idle cleanup is forced, not a shutdown-latency measurement'
        'Steady means time elapsed, not an observed ready signal'
        'No UI input, paint, hotplug, session event, or routing correctness proof'
        'Reference labels are supplied; executable hashes are measured'
    )
} | ConvertTo-Json -Depth 8
if ($failed) { exit 1 }
