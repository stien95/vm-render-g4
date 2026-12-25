#requires -Version 7
<#
Crea una VM G4 que se prepara sola al arrancar. EMPIEZA A COBRAR al crearse.
  ./windows/crear-vm.ps1 -Tipo 48            # 1x RTX PRO 6000
  ./windows/crear-vm.ps1 -Tipo 96            # 2x RTX PRO 6000
Usa tu imagen horneada (familia vm-render-g4) si existe; si no, la de Google con el controlador ya puesto.
#>
param(
  [ValidateSet('48', '96')][string]$Tipo = '96',
  [string]$Nombre = "render-g4-$(Get-Date -Format yyyyMMdd-HHmm)",
  [string[]]$Zonas = @('us-central1-b', 'us-central1-f', 'us-east4-c', 'us-east1-b', 'us-east5-a', 'us-south1-a', 'us-west1-a', 'us-west4-a',
    'europe-north1-c', 'europe-west4-a', 'europe-west1-b', 'europe-west2-b', 'asia-northeast1-b', 'asia-southeast1-b'),
  [int]$DiscoGB = 100,
  [int]$HorasMax = 0,          # >0: Google la apaga sola pasadas esas horas
  [switch]$BajoDemanda,        # sin esto es Spot: más barata, pero Google puede pararla
  [string]$Ref = 'main'
)
$ErrorActionPreference = 'Stop'
$familia = 'vm-render-g4'
$propia = gcloud compute images list --no-standard-images --filter="family=$familia" --format='value(name)' --limit=1
if ($LASTEXITCODE -ne 0) { throw 'gcloud no responde. Prueba: gcloud auth login' }
$imagen = if ($propia) { Write-Host "Imagen horneada: $propia"; @("--image-family=$familia") }
else { @('--image-family=ubuntu-accelerator-2404-amd64-with-nvidia-595', '--image-project=ubuntu-os-accelerator-images') }

$arranque = New-TemporaryFile
@"
#!/bin/bash
[ -f /opt/vm-render-g4/listo ] && exit 0
curl -fsSL --retry 5 https://raw.githubusercontent.com/stien95/vm-render-g4/$Ref/instalar.sh | REF=$Ref bash > /var/log/vm-render-g4.log 2>&1
"@.Replace("`r", '') | Set-Content -NoNewline $arranque

$opciones = @("--machine-type=g4-standard-$Tipo", '--maintenance-policy=TERMINATE',
  "--create-disk=boot=yes,auto-delete=yes,size=$DiscoGB,type=hyperdisk-balanced,provisioned-iops=6000,provisioned-throughput=600,$(($imagen -replace '^--', '') -join ',')",
  '--network-interface=nic-type=GVNIC', '--no-service-account', '--no-scopes', '--metadata=enable-guest-attributes=TRUE',
  "--metadata-from-file=startup-script=$arranque")
$opciones += if ($BajoDemanda) { '--provisioning-model=STANDARD' } else { '--provisioning-model=SPOT' }
if (-not $BajoDemanda -or $HorasMax) { $opciones += '--instance-termination-action=STOP' }
if ($HorasMax) { $opciones += "--max-run-duration=${HorasMax}h" }

$zona = $null
try {
  foreach ($z in $Zonas) {
    Write-Host "Probando $z..."
    $salida = gcloud compute instances create $Nombre "--zone=$z" @opciones --quiet 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { $zona = $z; break }
    if ($salida -notmatch 'ZONE_RESOURCE_POOL_EXHAUSTED|STOCKOUT|does not have enough resources|currently unavailable|not found in zone|does not exist in zone|QUOTA|[Qq]uota') { throw $salida }
    Write-Host '  sin disponibilidad o sin cuota'
  }
} finally { Remove-Item $arranque }
if (-not $zona) { throw 'Ninguna zona tiene G4 libre ahora. Prueba -BajoDemanda, -Tipo 48 u otras -Zonas.' }

$ip = gcloud compute instances describe $Nombre "--zone=$zona" --format='value(networkInterfaces[0].accessConfigs[0].natIP)'
Write-Host "`nVM $Nombre en $zona, IP $ip"
Write-Host 'Huella SSH para comparar la primera vez que te conectes:'
foreach ($i in 1..24) {
  $clave = gcloud compute instances get-guest-attributes $Nombre "--zone=$zona" --query-path=hostkeys/ssh-ed25519 --format='value(value)' 2>$null
  if ($clave) { "$ip ssh-ed25519 $clave" | ssh-keygen -lf -; break }
  Start-Sleep 5
}
Write-Host @"

Siguiente:
  1. Pon la IP $ip en tu alias SSH (gcpip $ip).
  2. ./windows/render.ps1 -Blend escena.blend -Audio master.wav      (espera a que la VM esté lista)
Al acabar, apágala o bórrala (parada solo cobra el disco):
  gcloud compute instances stop $Nombre --zone=$zona
  gcloud compute instances delete $Nombre --zone=$zona
"@
