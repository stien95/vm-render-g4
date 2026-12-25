#requires -Version 7
<#
Guarda una VM recién preparada como imagen privada (familia vm-render-g4). crear-vm.ps1 la usará sola:
las siguientes VM nacen con todo instalado. Usa una VM limpia: todo lo que haya en su disco queda en la imagen.
PARA la VM. La imagen cobra almacenamiento mientras exista.
  ./windows/hornear-imagen.ps1 -Nombre render-g4-20261225-1000 -Zona us-central1-b
#>
param([Parameter(Mandatory)][string]$Nombre, [Parameter(Mandatory)][string]$Zona, [string]$Servidor = 'gcp')
$ErrorActionPreference = 'Stop'
$ip = gcloud compute instances describe $Nombre "--zone=$Zona" --format='value(networkInterfaces[0].accessConfigs[0].natIP)'
if ($LASTEXITCODE -ne 0) { throw 'No encuentro esa VM.' }
$alias = ((ssh -G $Servidor) -match '^hostname ') -replace '^hostname ', ''
if ("$alias" -ne "$ip") { throw "El alias $Servidor apunta a $alias, pero la VM es $ip." }
$estado = ssh -o BatchMode=yes $Servidor 'test -f /opt/vm-render-g4/listo || { echo "sin preparar"; exit 0; }; [ -z "$(ls -A ~/renders 2>/dev/null)" ] || { echo "con renders"; exit 0; }; echo limpia; sync'
if ($estado -ne 'limpia') { throw "La VM está $estado. Hornea una recién creada y ya preparada." }
gcloud compute instances stop $Nombre "--zone=$Zona"
if ($LASTEXITCODE -ne 0) { throw 'No se pudo parar.' }
$disco = (gcloud compute instances describe $Nombre "--zone=$Zona" --format='value(disks[0].source)').Split('/')[-1]
gcloud compute images create "vm-render-g4-$(Get-Date -Format yyyyMMdd-HHmm)" "--source-disk=$disco" "--source-disk-zone=$Zona" --family=vm-render-g4
if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear la imagen.' }
Write-Host 'Imagen lista. La próxima VM de crear-vm.ps1 la usará.'
