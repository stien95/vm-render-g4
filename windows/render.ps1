#requires -Version 7
<#
Sube la escena, renderiza en la VM, baja el MP4 y lo comprueba. Si se corta, repite el mismo comando.
  ./windows/render.ps1 -Blend episodio.blend -Audio master.wav -Planos planos.json -Destino base-clean.mp4 -Apagar
  ./windows/render.ps1 -Blend episodio.blend -Extra '--rango 100-160 --escala 50'      # preview
#>
param(
  [Parameter(Mandatory)][string]$Blend,
  [string]$Audio, [string]$Planos,
  [string]$Destino,                     # por defecto, base-clean.mp4 junto al .blend
  [string]$Trabajo,                     # nombre de la carpeta en la VM; por defecto, según la escena y las opciones
  [string]$Servidor = 'gcp',            # alias de ~/.ssh/config
  [string]$Extra = '',                  # opciones de render-episodio
  [switch]$Apagar                       # apaga la VM solo si el MP4 llegó bien
)
$ErrorActionPreference = 'Stop'
$ssh = @('-o', 'BatchMode=yes', '-o', 'ConnectTimeout=15', '-o', 'ServerAliveInterval=15')
function Remoto([string]$orden) {
  $r = & ssh @ssh $Servidor $orden
  if ($LASTEXITCODE -ne 0) { throw "Falló en la VM: $orden`n$r" }
  $r
}
$Blend = (Resolve-Path $Blend).Path
if (-not $Destino) { $Destino = Join-Path (Split-Path $Blend) 'base-clean.mp4' }
if (Test-Path $Destino) { throw "$Destino ya existe y no se pisa." }
$opciones = @(-split $Extra)
foreach ($e in $opciones) { if ($e -notmatch '^[\w.:-]+$') { throw "Opción no válida: $e" } }
$hash = (Get-FileHash $Blend).Hash.ToLower()
if (-not $Trabajo) {
  $base = [IO.Path]::GetFileNameWithoutExtension($Blend) -replace '[^\w-]', '-'
  $Trabajo = (@($base, $hash.Substring(0, 8)) + ($opciones -replace '^--', '' -replace '[^\w-]', '-')) -join '_'
}
if ($Trabajo -notmatch '^[\w-]+$') { throw 'El nombre del trabajo solo admite letras, números y guiones.' }

Write-Host 'Esperando a que la VM esté lista...'
$fin = (Get-Date).AddMinutes(15)
while ((& ssh @ssh $Servidor 'test -f /opt/vm-render-g4/listo && echo si' 2>$null) -ne 'si') {
  if ((Get-Date) -gt $fin) { throw 'La VM no está lista. Mira /var/log/vm-render-g4.log (o ejecuta instalar.sh).' }
  Start-Sleep 5
}
$dir = "renders/$Trabajo"
Remoto "mkdir -p $dir" | Out-Null
function Subir([string]$local, [string]$remoto) {
  $h = (Get-FileHash $local).Hash.ToLower()
  $r = Remoto "sha256sum $remoto 2>/dev/null | cut -d' ' -f1; true"
  if ($r -eq $h) { return }
  Write-Host "Subiendo $(Split-Path $local -Leaf)"
  & scp -q @ssh $local "${Servidor}:$remoto"
  if ($LASTEXITCODE -ne 0) { throw "No se pudo subir $local" }
}
$orden = "render-episodio $dir/escena.blend --salida $dir"
Subir $Blend "$dir/escena.blend"
if ($Audio) { $a = "$dir/audio$([IO.Path]::GetExtension($Audio).ToLower())"; Subir (Resolve-Path $Audio).Path $a; $orden += " --audio $a" }
if ($Planos) { Subir (Resolve-Path $Planos).Path "$dir/planos.json"; $orden += " --planos $dir/planos.json" }
if ($opciones) { $orden += ' ' + ($opciones -join ' ') }

# Si ya hay un render en marcha en esa carpeta, solo se sigue.
$activo = Remoto "touch $dir/.candado; flock -n $dir/.candado true && echo no || echo si"
if ($activo -eq 'no') { Remoto "$orden --fondo" }
$fallos = 0
while ($true) {
  Start-Sleep 10
  $e = & ssh @ssh $Servidor "cat $dir/fin 2>/dev/null || echo '...'; ls $dir/frames | grep -c ^frame_; tail -n 1 $dir/render.log" 2>$null
  if (-not $e) {
    if (++$fallos -ge 12) { throw 'La VM no responde (¿Google la paró?). Arráncala y repite el mismo comando: sigue donde iba.' }
    continue
  }
  $fallos = 0
  Write-Host "$(Get-Date -Format HH:mm:ss)  $($e[1]) fotogramas  $($e[2])"
  if ($e[0] -eq 'OK') { break }
  if ($e[0] -like 'FALLO*') { Remoto "tail -n 25 $dir/render.log" | Write-Host; throw 'El render falló.' }
}
$tmp = "$Destino.bajando.mp4"
& scp -q @ssh "${Servidor}:$dir/base-clean.mp4" $tmp
if ($LASTEXITCODE -ne 0) { throw 'No se pudo bajar el MP4. Repite el comando.' }
$esperado = (Remoto "cat $dir/base-clean.mp4.sha256").Split(' ')[0]
if ((Get-FileHash $tmp).Hash.ToLower() -ne $esperado) { throw 'El MP4 bajado no coincide con el de la VM. Repite el comando.' }
$errores = & ffmpeg -v error -i $tmp -f null - 2>&1
if ($LASTEXITCODE -ne 0 -or $errores) { throw "El MP4 no se decodifica bien: $errores" }
Move-Item $tmp $Destino
Write-Host "Listo y comprobado: $Destino"
if ($Apagar) { & ssh @ssh $Servidor 'sudo poweroff' 2>$null; Write-Host 'VM apagándose. Confírmalo con: gcloud compute instances list' }
