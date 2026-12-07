param(
    [string]$Upstream = 'https://git.gtahub.st/TrustNo1/Darner.git'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$revision = '8758f2b32103ee0ffb894b66861fc922b7794788'
$checkout = Join-Path $PSScriptRoot 'tools-src\Darner-native-trace'
$patch = Join-Path $PSScriptRoot 'patches\darner-multiplayer.patch'

if (!(Test-Path -LiteralPath (Join-Path $checkout '.git'))) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $checkout) -Force | Out-Null
    git clone --no-checkout -- $Upstream $checkout
    git -C $checkout switch --detach $revision
}

if ((git -C $checkout rev-parse HEAD) -ne $revision) {
    throw "La copia de Darner debe estar en $revision. Usa una copia dedicada a este mod."
}

$alreadyApplied = & {
    $PSNativeCommandUseErrorActionPreference = $false
    git -C $checkout apply --reverse --check -- $patch 2>$null
    $LASTEXITCODE -eq 0
}
if (!$alreadyApplied) {
    if (git -C $checkout status --porcelain) {
        throw 'La copia de Darner tiene cambios propios. La compilación requiere una copia dedicada.'
    }
    git -C $checkout apply --check -- $patch
    git -C $checkout apply -- $patch
}

Push-Location -LiteralPath $checkout
try {
    cargo build --locked --features diagnostics --profile fast -p darner
} finally {
    Pop-Location
}
