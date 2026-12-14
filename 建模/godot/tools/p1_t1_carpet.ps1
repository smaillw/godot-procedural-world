# P1 / T1 -- carpet A/B evidence chain (meshes/light_baking, meshes/ensure_tangents)
#
# Proves, with surface_get_format() bits + .scn bytes + mtime + SCENE_OK, whether
#   meshes/light_baking=1        actually generates UV2 (nothing in the project consumes it)
#   meshes/ensure_tangents=true  actually produces TANGENT (no normal maps, no UV)
# Each variable is A/B'd on its own: edit one key -> --import -> record -> restore -> --import.
#
# Run only when baseline_full.json exists and no other Godot is running:
#   & 'D:\游戏\建模\godot\tools\p1_t1_carpet.ps1'
#
# Artifact: D:\deepseek\_p1\art\t1_carpet_evidence.json
# Ownership: writes only assets\models\<cat>\*.glb.import (backup <name>.bak-p1); deletes nothing.

param(
    [string]$Category = 'carpet'
)

$ErrorActionPreference = 'Stop'
$PROJ    = 'D:\游戏\建模\godot'
$GODOT   = 'D:\游戏\tools\godot\Godot_v4.7.2-stable_win64_console.exe'
$ART     = 'D:\deepseek\_p1\art'
$APPLY   = Join-Path $PROJ 'tools\p1_apply_import.py'
$SNAP    = Join-Path $PROJ 'tools\p1_scn_snapshot.py'
$SIG     = 'D:\deepseek\_p1\perf\baseline_full.json'
$GLOB    = "assets/models/$Category/*.glb"

$evidence = [ordered]@{
    script   = 'p1_t1_carpet.ps1'
    category = $Category
    ps_ver   = $PSVersionTable.PSVersion.ToString()
    started  = (Get-Date).ToString('s')
    steps    = @()
}

$script:IdleConfirmSec = 15
$script:MaxIdleWaitSec  = 900

# Other agents are running Godot too (perf sweep + scene checks). Be a good citizen:
# never launch until the machine has been free of Godot for IdleConfirmSec.
function Wait-IdleWindow {
    param([string]$Why = 'launch')
    $deadline   = (Get-Date).AddSeconds($script:MaxIdleWaitSec)
    $cleanSince = $null
    while ((Get-Date) -lt $deadline) {
        $p = @(Get-Process -Name Godot* -ErrorAction SilentlyContinue)
        if ($p.Count -eq 0) {
            if ($null -eq $cleanSince) { $cleanSince = Get-Date }
            if (((Get-Date) - $cleanSince).TotalSeconds -ge $script:IdleConfirmSec) { return }
        } else {
            if ($null -ne $cleanSince) { Write-Host "  [idle] window broken by: $($p.Id -join ',')" }
            $cleanSince = $null
        }
        Start-Sleep -Seconds 3
    }
    throw "ABORT: no $($script:IdleConfirmSec)s Godot-free window within $($script:MaxIdleWaitSec)s ($Why)"
}

function Invoke-Godot {
    param([string[]]$GodotArgs, [string]$Label)
    Wait-IdleWindow
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $out = & $GODOT @GodotArgs 2>&1 | Out-String
    $code = $LASTEXITCODE
    $sw.Stop()
    [pscustomobject]@{
        label = $Label; exit = $code; wall_ms = $sw.ElapsedMilliseconds
        stdout = $out; args = ($GodotArgs -join ' ')
    }
}

function Get-Formats {
    param([string]$Label)
    Wait-IdleWindow
    $ga = @('--headless','--path',$PROJ,'--script','res://tools/p1_surface_probe.gd',
            '--',"--cat=$Category","--label=$Label")
    $out = & $GODOT @ga 2>&1 | Out-String
    return (($out -split "`r?`n") | Where-Object { $_ -match 'SURFACE' }) -join "`n"
}

function Get-ScnSnapshot {
    $json = python $SNAP --category $Category
    return ($json | ConvertFrom-Json)
}

function Compare-Scn {
    param($Before, $After)
    $rows = @()
    foreach ($k in $Before.PSObject.Properties.Name) {
        $b = $Before.$k
        $a = $After.$k
        $rows += [pscustomobject]@{
            asset        = $k
            scn          = $b.scn
            bytes_before = $b.bytes
            bytes_after  = $a.bytes
            delta        = ($a.bytes - $b.bytes)
            import_bytes_before = $b.import_bytes
            import_bytes_after  = $a.import_bytes
            reimported   = ($a.mtime -ne $b.mtime)
        }
    }
    return $rows
}

function Invoke-Step {
    param([string]$Name, [string]$Key, [string]$Value)

    Write-Host ""
    Write-Host "================ STEP $Name : $Key -> $Value ================"
    Wait-IdleWindow

    # 1) edit exactly one key in the .import files
    python $APPLY --asset $GLOB --set "$Key=$Value" --quiet | Write-Host

    # 2) the .scn now on disk is still the OLD-settings artifact -> this is "before"
    $before    = Get-ScnSnapshot
    $fmtBefore = Get-Formats -Label "$Name-before"

    # 3) reimport
    $imp = Invoke-Godot -GodotArgs @('--headless','--path',$PROJ,'--import') -Label "import-$Name"

    # 4) new artifact -> "after"
    $after    = Get-ScnSnapshot
    $fmtAfter = Get-Formats -Label "$Name-after"

    # 5) scene smoke test
    $chk = Invoke-Godot -GodotArgs @('--headless','--path',$PROJ,'--script','res://tools/check_scenes.gd') -Label "check-$Name"

    $rows      = Compare-Scn -Before $before -After $after
    $sumB      = ($rows | Measure-Object bytes_before -Sum).Sum
    $sumA      = ($rows | Measure-Object bytes_after  -Sum).Sum
    $reimported = @($rows | Where-Object { $_.reimported }).Count
    $sceneOk   = [bool]($chk.stdout -match 'SCENE_OK')

    $script:evidence.steps += [ordered]@{
        step             = $Name
        key              = $Key
        value            = $Value
        scn_total_before = $sumB
        scn_total_after  = $sumA
        scn_delta        = ($sumA - $sumB)
        reimported_files = $reimported
        per_asset        = $rows
        scene_ok         = $sceneOk
        scene_check_tail = (($chk.stdout -split "`r?`n") | Where-Object { $_ -ne '' } | Select-Object -Last 6) -join "`n"
        import_exit      = $imp.exit
        import_wall_ms   = $imp.wall_ms
        import_tail      = (($imp.stdout -split "`r?`n") | Where-Object { $_ -ne '' } | Select-Object -Last 8) -join "`n"
        formats_before   = $fmtBefore
        formats_after    = $fmtAfter
    }

    Write-Host ("  .scn total {0:N0} -> {1:N0} B (delta {2:+#;-#;0} B), reimported {3}/{4}" -f $sumB, $sumA, ($sumA - $sumB), $reimported, $rows.Count)
    Write-Host ("  SCENE_OK = {0} ; import exit = {1} ; import {2} ms" -f $sceneOk, $imp.exit, $imp.wall_ms)
    Write-Host "  --- formats before ---"
    $fmtBefore -split "`r?`n" | ForEach-Object { if ($_ -ne '') { Write-Host "    $_" } }
    Write-Host "  --- formats after ---"
    $fmtAfter -split "`r?`n" | ForEach-Object { if ($_ -ne '') { Write-Host "    $_" } }
    return $rows
}

function Restore-All {
    param([string]$Name)
    Write-Host "  -- restoring $Category (.bak-p1) and reimporting --"
    python $APPLY --asset $GLOB --restore --quiet | Write-Host
    Invoke-Godot -GodotArgs @('--headless','--path',$PROJ,'--import') -Label "import-restore-$Name" | Out-Null
}

# ---------------------------- preconditions ----------------------------
Wait-IdleWindow
if (-not (Test-Path $SIG)) { throw "ABORT: signal file $SIG does not exist yet" }
Write-Host "T1 start $(Get-Date -Format 'HH:mm:ss')  (signal present, no Godot running)"

$evidence.scn_baseline         = Get-ScnSnapshot
$evidence.formats_baseline     = Get-Formats -Label 'baseline'
$evidence.scene_check_baseline = (Invoke-Godot -GodotArgs @('--headless','--path',$PROJ,'--script','res://tools/check_scenes.gd') -Label 'check-baseline').stdout

# ---------------------------- A/B 1: light_baking 1 -> 0 ----------------------------
Invoke-Step -Name 'light_baking-1to0' -Key 'meshes/light_baking' -Value '0' | Out-Null
Restore-All -Name 'light_baking'

# ---------------------------- A/B 2: ensure_tangents true -> false ----------------------------
Invoke-Step -Name 'ensure_tangents-true2false' -Key 'meshes/ensure_tangents' -Value 'false' | Out-Null
Restore-All -Name 'ensure_tangents'

# ---------------------------- restore verification ----------------------------
$evidence.scn_restored         = Get-ScnSnapshot
$evidence.formats_restored     = Get-Formats -Label 'restored'
$evidence.scene_check_restored = (Invoke-Godot -GodotArgs @('--headless','--path',$PROJ,'--script','res://tools/check_scenes.gd') -Label 'check-restored').stdout
$evidence.finished             = (Get-Date).ToString('s')

New-Item -ItemType Directory -Force -Path $ART | Out-Null
$evidence | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $ART 't1_carpet_evidence.json')
Write-Host ""
Write-Host "T1 done -> $ART\t1_carpet_evidence.json"
