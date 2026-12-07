param(
    [Parameter(Mandatory)] [string]$FirstCapture,
    [Parameter(Mandatory)] [string]$SecondCapture,
    [string]$RangeCapture,
    [switch]$Authoritative
)

$ErrorActionPreference = 'Stop'

function Read-Float([string]$Value) {
    [BitConverter]::ToSingle([BitConverter]::GetBytes([Convert]::ToUInt32($Value, 16)))
}

function Get-Percentile([double[]]$Samples, [double]$Percentile) {
    $ordered = @($Samples | Sort-Object)
    $ordered[[math]::Max(0, [int][math]::Ceiling($Percentile * $ordered.Count) - 1)]
}

$results = foreach ($capture in $FirstCapture, $SecondCapture) {
    $events = @(Import-Csv -LiteralPath $capture)
    if (@($events | Where-Object dropped -ne '0').Count) { throw "Hay eventos descartados en $capture" }
    $frames = @($events | Where-Object stage -eq 'replica_sync_error' | Sort-Object { [long]$_.time_us })
    $created = @($events | Where-Object stage -eq 'replica_created')
    if ($created.Count -ne 1 -or $frames.Count -lt 20) { throw "Faltan muestras del mismo avatar en $capture" }
    if (@($frames | Where-Object rcx -ne $created[0].rcx).Count) { throw "La réplica cambió durante $capture" }

    $position = @($frames | ForEach-Object { Read-Float $_.rdx })
    $heading = @($frames | ForEach-Object { (Read-Float $_.r8) * 180 / [Math]::PI })
    $headings = @($frames | ForEach-Object { [math]::Round((Read-Float $_.r9) * 180 / [Math]::PI) } | Select-Object -Unique)
    if ($headings.Count -lt 5) { throw "La ruta de $capture no ejercitó giros suficientes." }
    $intervals = for ($i = 1; $i -lt $frames.Count; $i++) {
        ([long]$frames[$i].time_us - [long]$frames[$i - 1].time_us) / 1000
    }
    $freed = @($events | Where-Object { $_.stage -eq 'replica_free' -and $_.rcx -eq $created[0].rcx })
    $serverSpawn = @($events | Where-Object stage -eq 'server_spawn')
    if ($Authoritative) {
        if ($serverSpawn.Count -ne 1 -or [long]$serverSpawn[0].time_us -ge [long]$created[0].time_us) {
            throw "Falta el alta fiable antes de la creación en $capture."
        }
        if ($freed.Count -eq 1) {
            $serverRemove = @($events | Where-Object { $_.stage -eq 'server_remove' -and $_.rcx -eq $serverSpawn[0].rcx })
            if ($serverRemove.Count -ne 1 -or [long]$serverRemove[0].time_us -ge [long]$freed[0].time_us) {
                throw "Falta la baja fiable para la misma entidad en $capture."
            }
        }
    }
    [pscustomobject]@{
        Captura = $capture
        Actualizaciones = $frames.Count
        Orientaciones = $headings.Count
        IntervaloMedianoMs = [math]::Round((Get-Percentile $intervals 0.5), 1)
        ErrorPosicionP95M = [math]::Round((Get-Percentile $position 0.95), 4)
        ErrorOrientacionP95Grados = [math]::Round((Get-Percentile $heading 0.95), 3)
        SlotLiberado = $freed.Count -eq 1
        EntidadDelServidor = if ($serverSpawn.Count -eq 1) { $serverSpawn[0].rcx }
    }
}
$results
if (@($results | Where-Object { $_.ErrorPosicionP95M -gt 0.03 -or $_.ErrorOrientacionP95Grados -gt 5 }).Count) {
    throw 'El motor no conservó la posición o la orientación solicitada dentro de la tolerancia.'
}
if (!@($results | Where-Object SlotLiberado).Count) { throw 'Falta la retirada de la réplica al desconectarse.' }

if ($RangeCapture) {
    $rangeEvents = @(Import-Csv -LiteralPath $RangeCapture)
    if (@($rangeEvents | Where-Object dropped -ne '0').Count) { throw "Hay eventos descartados en $RangeCapture" }
    $lifecycle = @($rangeEvents | Where-Object stage -in @(
        'replica_created', 'replica_left_area', 'replica_remove_requested', 'replica_free'
    ) | Sort-Object { [long]$_.time_us })
    $expected = @(
        'replica_created', 'replica_left_area', 'replica_remove_requested', 'replica_free',
        'replica_created', 'replica_remove_requested', 'replica_free'
    )
    if (($lifecycle.stage -join ',') -ne ($expected -join ',')) {
        throw 'La captura no completa el ciclo de salida, reentrada y desconexión.'
    }
    if (@($lifecycle[0..3].rcx | Select-Object -Unique).Count -ne 1 -or
        @($lifecycle[4..6].rcx | Select-Object -Unique).Count -ne 1 -or
        ($lifecycle[0].rcx -eq $lifecycle[4].rcx -and $lifecycle[0].stack5 -eq $lifecycle[4].stack5)) {
        throw 'Los eventos no conservan una identidad distinta por cada alta.'
    }
    [pscustomobject]@{
        CapturaArea = $RangeCapture
        RetiradaFueraDelAreaMs = ([long]$lifecycle[3].time_us - [long]$lifecycle[2].time_us) / 1000
        RetiradaPorDesconexionMs = ([long]$lifecycle[6].time_us - [long]$lifecycle[5].time_us) / 1000
        Reentrada = $true
    }
}
