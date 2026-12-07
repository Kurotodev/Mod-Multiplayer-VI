param(
    [Parameter(Mandatory)][string]$GameRoot,
    [Parameter(Mandatory)][string]$ProfileRoot,
    [string]$StreamlineDir,
    [string]$FidelityFxDir,
    [switch]$Visible,
    [switch]$ReplicaProbe,
    [switch]$ManualTrigger,
    [switch]$VisualProbe,
    [switch]$FrameUpdates,
    [switch]$MotionTrace,
    [switch]$AppearanceTrace,
    [switch]$BootTrace,
    [switch]$MissionTrace,
    [switch]$WorldModeTrace,
    [switch]$PresentationTrace,
    [switch]$PresentationProfile,
    [switch]$PresentationCapture,
    [switch]$ProbeWithoutStorySelection,
    [ValidateSet('OmitStory','ResumeFlag','SavedStyle','SkipIIS','OmitContent','OmitScriptData','ScriptlessFinish','ScriptlessRender','ScriptlessWorld')][string]$WorldBootProbe,
    [switch]$FreshProfile,
    [switch]$SettingsOnly,
    [switch]$KeepSetup,
    [switch]$SkipMovies,
    [switch]$FreeWorld,
    [switch]$ResumeCheckpoint,
    [string]$HostEntry,
    [switch]$AwaitHostEntry,
    [switch]$HostLocal,
    [ValidateRange(0, 65535)][int]$LoopbackPort = 0,
    [ValidateRange(0, 300)][int]$WorldSeconds = 70
)

$ErrorActionPreference = 'Stop'
if ($FreeWorld) {
    if (!$Visible -or $FreshProfile -or $ResumeCheckpoint -or $WorldBootProbe -or $ProbeWithoutStorySelection) {
        throw 'El mundo libre requiere una ventana visible y su propio perfil de arranque.'
    }
    $SettingsOnly = $true
    $KeepSetup = $true
    $SkipMovies = $true
    $WorldModeTrace = $true
}
if ($FreshProfile -and $SettingsOnly) { throw 'Usa -FreshProfile o -SettingsOnly en cada prueba.' }
if ($KeepSetup -and !$SettingsOnly) { throw 'Usa -KeepSetup junto con -SettingsOnly.' }
if ($ProbeWithoutStorySelection) { $WorldBootProbe = 'OmitStory' }
if ($WorldBootProbe) {
    if (!$SettingsOnly -or !$KeepSetup -or !$WorldSeconds -or $LoopbackPort -or $HostLocal) {
        throw 'La prueba de arranque requiere un perfil aislado sin partidas, un límite de tiempo y cero conexiones.'
    }
    $WorldModeTrace = $true
}
if ($PresentationProfile) { $PresentationTrace = $true }
if ($PresentationTrace) { $WorldModeTrace = $true }
if ($MissionTrace -or $WorldModeTrace) { $BootTrace = $true }
if ($HostLocal) {
    if (!$LoopbackPort) { $LoopbackPort = if ($FreeWorld) { 36623 } else { 36610 } }
    $FrameUpdates = $true
}
if ($ResumeCheckpoint) {
    if (!$Visible -or !$LoopbackPort -or $FreshProfile -or $SettingsOnly) {
        throw 'El punto guardado requiere ventana visible, host local y una copia de la partida.'
    }
    $SkipMovies = $true
}
$checkpointPoint = if ($FreeWorld) { @(-1782.70, -1913.00, 5.03) } else { @(-6778.37, 3664.98, 3.96) }
if ($FreeWorld -and $LoopbackPort) {
    if ($HostLocal -and !$HostEntry) { $HostEntry = '-1782.70,-1910.65,5.03' }
    $AwaitHostEntry = $true
}
$entryArgs = @()
if ($HostEntry) {
    if (!$HostLocal -or !($ResumeCheckpoint -or $FreeWorld)) { throw 'La aparición del host requiere un host y un modo de entrada nativo.' }
    $coordinates = $HostEntry.Split(',')
    if ($coordinates.Count -ne 3 -or @($coordinates | Where-Object { $_ -notmatch '^-?\d+(\.\d+)?$' }).Count) {
        throw 'Usa tres coordenadas numéricas en el formato x,y,z.'
    }
    $entryDistanceSquared = 0.0
    for ($i=0; $i -lt 3; $i++) {
        $delta = [double]::Parse($coordinates[$i], [Globalization.CultureInfo]::InvariantCulture) - $checkpointPoint[$i]
        $entryDistanceSquared += $delta * $delta
    }
    if ($entryDistanceSquared -gt 25.0) { throw 'El punto del host debe estar a menos de 5 m de la zona cargada.' }
    $entryArgs = @('--entry') + $coordinates
    $AwaitHostEntry = $true
}
if ($AwaitHostEntry -and !($ResumeCheckpoint -or $FreeWorld)) { throw 'La aparición del host requiere un modo de entrada nativo.' }
if ($VisualProbe -and (!$Visible -or $LoopbackPort -gt 0)) { throw 'La prueba visual requiere -Visible y una sola instancia.' }
if ($FrameUpdates -and $LoopbackPort -eq 0) { throw 'Usa -FrameUpdates con -LoopbackPort.' }
if ($LoopbackPort -gt 0 -and !$HostLocal) {
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()
    $localHost = $listeners | Where-Object { $_.Port -eq $LoopbackPort -and $_.Address.Equals([Net.IPAddress]::Loopback) }
    if (!$localHost) { throw "El host multijugador no escucha en 127.0.0.1:$LoopbackPort. Inicia el host antes de unirte." }
}
$root = Split-Path -Parent $PSScriptRoot
$game = (Resolve-Path -LiteralPath $GameRoot).Path
$sourceProfile = (Resolve-Path -LiteralPath $ProfileRoot).Path
$launcher = Join-Path $root 'tools-src\Darner-native-trace\target\fast\darner.exe'
$title = Join-Path $game 'game_scarlett_master.exe'
if (!(Test-Path -LiteralPath $title -PathType Leaf)) { throw 'No se encontró el ejecutable del juego en -GameRoot.' }
if (!(Test-Path -LiteralPath $launcher -PathType Leaf)) { throw 'Primero ejecuta Build.ps1 desde el repositorio del mod.' }
if (!(Test-Path -LiteralPath (Join-Path $sourceProfile 'darner-settings.txt') -PathType Leaf)) {
    throw 'En -ProfileRoot indica el perfil de Darner con los ajustes iniciales del juego.'
}
$emulators = @(Get-Process darner,victory,victory-admin -ErrorAction SilentlyContinue)
if ($LoopbackPort -eq 0 -and $emulators.Count) { throw 'Ya hay un emulador abierto.' }
if ($LoopbackPort -gt 0 -and ($emulators.Count -ge 2 -or @($emulators | Where-Object Path -ne $launcher).Count)) {
    throw 'La prueba localhost admite dos instancias del ejecutable de diagnóstico.'
}

$run = Join-Path $PSScriptRoot ('runs\cped-' + (Get-Date -Format 'yyyyMMdd-HHmmssfff'))
$env:DARNER_HOME = $run
$env:DARNER_DATA_DIR = Join-Path $run 'data'
$env:DARNER_CACHE_DIR = Join-Path $sourceProfile 'cache-pareto'
$env:DARNER_GAME_DIR = $game
if ($StreamlineDir) { $env:DARNER_STREAMLINE_DIR = (Resolve-Path -LiteralPath $StreamlineDir).Path }
if ($FidelityFxDir) { $env:DARNER_FIDELITYFX_DIR = (Resolve-Path -LiteralPath $FidelityFxDir).Path }
$env:DARNER_LOG = 'warn,darner_gpu::host=info,darner_hle::modules::gameinput=info'
if ($SkipMovies) { $env:DARNER_LOG += ',darner_hle::modules::bink=info' }
if ($ResumeCheckpoint) { $env:DARNER_LOG += ',darner_hle::modules::lifecycle=info' }
$env:DARNER_CPED_TRACE = Join-Path $run 'characters.csv'
$env:DARNER_KEYS_FILE = Join-Path $run 'keys.txt'

$testTitleData = Join-Path $env:DARNER_DATA_DIR '7952987A'
New-Item -ItemType Directory -Path $testTitleData -Force | Out-Null
if ($SettingsOnly) {
    $original = Join-Path $sourceProfile 'data\7952987A\storage\settings'
    if (!(Test-Path -LiteralPath $original -PathType Container)) { throw 'No se encontraron los ajustes del título.' }
    $storage = Join-Path $testTitleData 'storage'
    New-Item -ItemType Directory -Path $storage -Force | Out-Null
    Copy-Item -LiteralPath $original -Destination $storage -Recurse
    if ($KeepSetup) {
        $saveRoot = Join-Path $sourceProfile 'data\7952987A\saves'
        foreach ($container in 'SettingsProfileSettings','Player') {
            $profiles = @(Get-ChildItem -LiteralPath $saveRoot -Directory -Recurse -Filter "$container~*")
            if ($profiles.Count -ne 1) { throw "Se requiere un solo contenedor local $container." }
            $relativeParent = [IO.Path]::GetRelativePath($saveRoot, $profiles[0].Parent.FullName)
            $setupParent = Join-Path $testTitleData "saves\$relativeParent"
            New-Item -ItemType Directory -Path $setupParent -Force | Out-Null
            Copy-Item -LiteralPath $profiles[0].FullName -Destination $setupParent -Recurse
        }
    }
} elseif (!$FreshProfile) {
    foreach ($section in 'saves','storage') {
        $original = Join-Path $sourceProfile "data\7952987A\$section"
        if (Test-Path -LiteralPath $original -PathType Container) {
            Copy-Item -LiteralPath $original -Destination $testTitleData -Recurse
        }
    }
}
$settings = Join-Path $run 'darner-settings.txt'
Copy-Item -LiteralPath (Join-Path $sourceProfile 'darner-settings.txt') -Destination $settings
$testSettings = [IO.File]::ReadAllText($settings)
$testSettings = [regex]::Replace($testSettings, '(?m)^DARNER_MENU_FRAMEGEN=[^\r\n]*', 'DARNER_MENU_FRAMEGEN=0')
$testSettings = [regex]::Replace($testSettings, '(?m)^DARNER_CONTROLS=[^\r\n]*', 'DARNER_CONTROLS=')
[IO.File]::WriteAllText($settings, $testSettings)
New-Item -Path $env:DARNER_KEYS_FILE -ItemType File | Out-Null

$keys = if ($FreeWorld) {
    (25..180 | Where-Object { ($_ - 25) % 3 -eq 0 } | ForEach-Object { "${_}:Enter" }) -join ','
} elseif ($FreshProfile -or $SettingsOnly) { '' } else {
    (10..180 | Where-Object { ($_ - 10) % 3 -eq 0 } | ForEach-Object { "${_}:Enter" }) -join ','
}
$switches = @(
    'DARNER_PIPELINE_WORKERS=6', 'DARNER_PRELOAD_JOBS=6', 'DARNER_THIN=0', 'DARNER_ASYNC_SUBMIT=1',
    'DARNER_RELAY=1', 'DARNER_MFG_UNLOCKER=0', 'DARNER_FORCE_MFG_RTX40=0', 'DARNER_FIRST_START_PRELOAD=0',
    'DARNER_SHOW_AFTER=1', 'DARNER_SHOW_NEW_LATER=1', 'DARNER_NO_NEUTRAL=0', 'DARNER_KEEP_SHOWN=2',
    'DARNER_UPDATE_CHECK=0', "DARNER_KEYS=$keys", 'DARNER_KEYS_UNTIL=world',
    "DARNER_CPED_TRACE=$($env:DARNER_CPED_TRACE)", "DARNER_KEYS_FILE=$($env:DARNER_KEYS_FILE)"
)
if ($WorldSeconds) { $switches += "DARNER_EXIT_AFTER_WORLD_S=$WorldSeconds" }
if ($ReplicaProbe -or $VisualProbe) { $switches += 'DARNER_CPED_REPLICA_PROBE=1' }
if ($VisualProbe -or ($ReplicaProbe -and $ManualTrigger)) { $switches += 'DARNER_CPED_REPLICA_MANUAL=1' }
if ($VisualProbe) { $switches += 'DARNER_CPED_VISUAL=1' }
if ($FrameUpdates) { $switches += 'DARNER_CPED_FRAME_UPDATES=1' }
if ($MotionTrace) { $switches += 'DARNER_CPED_MOTION_TRACE=1' }
if ($AppearanceTrace) { $switches += 'DARNER_CPED_APPEARANCE_TRACE=1' }
if ($BootTrace) { $switches += 'DARNER_CPED_BOOT_TRACE=1' }
if ($WorldModeTrace) { $switches += 'DARNER_CPED_WORLD_MODE_TRACE=1' }
if ($PresentationTrace) { $switches += 'DARNER_CPED_PRESENTATION_TRACE=1' }
if ($PresentationProfile) {
    $switches += @(
        "DARNER_PROFILE=44,58,20,$(Join-Path $run 'presentation-stacks.txt')",
        'DARNER_PROFILE_THREAD=title-main',
        "DARNER_TIMELINE=48,4,$(Join-Path $run 'presentation-frames.json')"
    )
}
if ($PresentationCapture) {
    $captureDir = Join-Path $run 'presentation-capture'
    New-Item -ItemType Directory -Path $captureDir | Out-Null
    $switches += @("DARNER_CAPTURE=$captureDir", 'DARNER_CAPTURE_ON_REQUEST=1', 'DARNER_DUMP_TARGETS=1')
}
if ($WorldBootProbe) { $switches += "DARNER_CPED_WORLD_BOOT_PROBE=$WorldBootProbe" }
if ($FreeWorld) { $switches += @('DARNER_CPED_WORLD_BOOT_PROBE=ScriptlessWorld', 'DARNER_CPED_FREE_WORLD=1') }
if ($MissionTrace) {
    $switches += 'DARNER_CPED_MISSION_TRACE=1'
}
if ($MissionTrace -or $PresentationProfile) { $switches += "DARNER_DSTORAGE_LOG=$(Join-Path $run 'streaming.tsv')" }
if ($SkipMovies) { $switches += 'DARNER_SKIP_BINK=all' }
if ($ResumeCheckpoint) {
    $encodedPoint = ($checkpointPoint | ForEach-Object { $_.ToString([Globalization.CultureInfo]::InvariantCulture) }) -join ','
    $switches += "DARNER_CPED_CHECKPOINT=$encodedPoint"
}
if ($AwaitHostEntry) { $switches += 'DARNER_CPED_HOST_ENTRY=1' }
if ($LoopbackPort -gt 0) {
    $switches += @("DARNER_CPED_LOOPBACK_PORT=$LoopbackPort", 'DARNER_VRAM_BUDGET_MB=6144', 'DARNER_TEXTURE_SOFT_MB=1700', 'DARNER_FRAME_INTERVAL_US=33333')
}
if (!$Visible -or $ResumeCheckpoint) { $switches += 'DARNER_WINDOW_OFFSCREEN=1' }
$command = @('play', $title, '--no-framegen-ready')
foreach ($switch in $switches) { $command += @('--set', $switch) }

Write-Host "CPED_RUN: $run"
if ($ResumeCheckpoint) { Write-Host 'Cargando el punto de entrada de la sesión local…' }
$serverProcess = $null
try {
    if ($HostLocal) {
        $serverName = if ($HostEntry) { 'replica-entry-server.exe' } else { 'replica-relay.exe' }
        $server = Join-Path $PSScriptRoot "runs\$serverName"
        if (!(Test-Path -LiteralPath $server -PathType Leaf)) {
            & rustc --edition 2024 -O (Join-Path $PSScriptRoot 'replica-relay.rs') -o $server
            if ($LASTEXITCODE) { throw 'No se pudo compilar el servidor local.' }
        }
        $hostLog = Join-Path $run 'host.log'
        $serverArgs = @($LoopbackPort.ToString()) + $entryArgs
        $serverProcess = Start-Process -FilePath $server -ArgumentList $serverArgs -WindowStyle Hidden -PassThru -RedirectStandardOutput $hostLog -RedirectStandardError (Join-Path $run 'host-errors.log')
        $ready = $false
        for ($attempt = 0; $attempt -lt 40 -and !$serverProcess.HasExited; $attempt++) {
            if (Select-String -LiteralPath $hostLog -Pattern '^Replica server listening on ' -Quiet) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 100
        }
        if (!$ready) { throw "El host local no abrió el puerto $LoopbackPort. Revisa host-errors.log." }
    }
    Push-Location -LiteralPath $game
    try {
        & $launcher @command
        $gameExit = $LASTEXITCODE
    } finally {
        Pop-Location
    }
} finally {
    if ($serverProcess -and !$serverProcess.HasExited) { Stop-Process -InputObject $serverProcess }
}
exit $gameExit
