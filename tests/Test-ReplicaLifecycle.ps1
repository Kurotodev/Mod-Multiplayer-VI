param(
    [Parameter(Mandatory)]
    [string]$Capture
)

$ErrorActionPreference = 'Stop'
$events = @(Import-Csv -LiteralPath $Capture)
$stages = @(
    'replica_created', 'replica_move_before', 'replica_move_after', 'replica_position_at_remove',
    'replica_remove_requested', 'replica_release', 'replica_free'
)
$replica = @{}
$lastTime = -1L
foreach ($stage in $stages) {
    $match = @($events | Where-Object stage -eq $stage)
    if ($match.Count -ne 1) { throw "Se esperaba un evento $stage y se obtuvieron $($match.Count)." }
    $event = $match[0]
    $time = [long]$event.time_us
    if ($time -le $lastTime) { throw "El evento $stage está fuera de orden." }
    $lastTime = $time
    $replica[$stage] = $event
}

$ped = $replica.replica_created.rcx
$tag = $replica.replica_created.stack5
if ($ped -eq '0' -or @($replica.Values | Where-Object rcx -ne $ped).Count) {
    throw 'El puntero de la entidad cambió durante el ciclo.'
}
foreach ($stage in $stages[1..3]) {
    if ($replica[$stage].stack5 -ne $tag) { throw "Cambió la identidad del slot en $stage." }
}
if (@($events | Where-Object { [int]$_.dropped -ne 0 }).Count) { throw 'La captura tiene eventos descartados.' }

function Get-Position($Event) {
    $xyz = foreach ($field in 'rdx', 'r8', 'r9') {
        $bits = [Convert]::ToUInt32($Event.$field, 16)
        $value = [BitConverter]::ToSingle([BitConverter]::GetBytes($bits))
        if (![single]::IsFinite($value)) { throw 'La captura contiene una posición inválida.' }
        $value
    }
    [System.Numerics.Vector3]::new($xyz[0], $xyz[1], $xyz[2])
}

$before = Get-Position $replica.replica_move_before
$after = Get-Position $replica.replica_move_after
$last = Get-Position $replica.replica_position_at_remove
$distance = [System.Numerics.Vector3]::Distance($before, $after)
if ([math]::Abs($distance - 2.0) -gt 0.005) { throw "Se esperaban 2 metros de desplazamiento y se midieron $distance." }

[pscustomobject]@{
    Personaje = "0x$ped"
    Slot = [Convert]::ToUInt32($tag, 16) -band 0x1ffff
    DesplazamientoM = [math]::Round($distance, 4)
    DesplazamientoPosteriorM = [math]::Round([System.Numerics.Vector3]::Distance($after, $last), 4)
    LiberacionMs = ([long]$replica.replica_free.time_us - [long]$replica.replica_remove_requested.time_us) / 1000
    Eventos = $events.Count
}
