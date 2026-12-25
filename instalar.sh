#!/bin/bash
# Prepara una VM G4 (Ubuntu 24.04) para renderizar con Blender. Se puede repetir: salta lo que ya está.
#   curl -fsSL https://raw.githubusercontent.com/stien95/vm-render-g4/main/instalar.sh | sudo bash
# Variables: BLENDER_VERSION, BLENDER_SHA256, REPO, REF, SIN_GPU=1 (solo para pruebas sin gráfica).
set -euo pipefail
BLENDER_VERSION=${BLENDER_VERSION:-5.3.1}
BLENDER_SHA256=${BLENDER_SHA256:-32949925325bb85ee4273ea4c05841aa7abad81c5549c1543409f6824bc182fe}
REPO=${REPO:-stien95/vm-render-g4}
REF=${REF:-main}
SIN_GPU=${SIN_GPU:-0}
RAIZ=/opt/vm-render-g4
BLENDER=/opt/blender-$BLENDER_VERSION
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo."; exit 1; }
exec 9>/run/vm-render-g4.lock; flock 9
T0=$SECONDS
paso() { echo "[$((SECONDS - T0)) s] $*"; }
fallo() { echo "ERROR: $*" >&2; exit 1; }

mkdir -p "$RAIZ"
rm -f "$RAIZ/listo"

# 1. Blender: descarga, comprobación y descompresión a la vez, en paralelo con apt.
bajar_blender() {
  [ -x "$BLENDER/blender" ] && return 0
  local tmp suma url
  url=https://download.blender.org/release/Blender${BLENDER_VERSION%.*}/blender-$BLENDER_VERSION-linux-x64.tar.xz
  for _ in 1 2 3; do
    tmp=$(mktemp -d /opt/.blender-XXXXXX)
    mkdir "$tmp/b"
    if curl -fsSL "$url" | tee >(sha256sum | cut -d' ' -f1 > "$tmp/suma") | tar -xJ -C "$tmp/b" --strip-components=1; then
      for _ in $(seq 50); do [ -s "$tmp/suma" ] && break; sleep 0.1; done
      suma=$(cat "$tmp/suma")
      if [ "$suma" = "$BLENDER_SHA256" ]; then
        chmod 755 "$tmp/b"; mv "$tmp/b" "$BLENDER"; rm -rf "$tmp"
        return 0
      fi
      echo "SHA-256 de Blender incorrecto: $suma" >&2
    fi
    rm -rf "$tmp"
  done
  return 1
}
command -v xz >/dev/null || { apt-get -o DPkg::Lock::Timeout=300 update -qq; apt-get -o DPkg::Lock::Timeout=300 install -y -qq xz-utils >/dev/null; }
bajar_blender 9>&- & PID_BLENDER=$!

# 2. Paquetes. Las actualizaciones automáticas se paran solo hasta el próximo arranque, para no pelear por apt.
systemctl stop apt-daily.timer apt-daily-upgrade.timer unattended-upgrades 2>/dev/null || true
APT=(apt-get -y -qq --no-install-recommends -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-unsafe-io -o Dpkg::Options::=--force-confold)
PAQUETES=(ca-certificates curl ffmpeg jq xz-utils tmux
  libegl1 libgl1 libsm6 libvulkan1 libx11-6 libxext6 libxfixes3 libxi6 libxkbcommon0 libxrender1 libxxf86vm1
  mesa-vulkan-drivers vulkan-tools)   # mesa trae la capa que reparte procesos entre gráficas (DRI_PRIME)
"${APT[@]}" update
REINICIAR=0
if [ "$SIN_GPU" = 0 ]; then
  if version=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1) && [ -n "$version" ]; then
    # La imagen de Google trae solo cómputo: EEVEE necesita también libnvidia-gl, de la MISMA versión.
    rama=${version%%.*}
    for p in libnvidia-gl libnvidia-encode libnvidia-decode; do
      dpkg -s "$p-$rama-server" >/dev/null 2>&1 || dpkg -s "$p-$rama" >/dev/null 2>&1 && continue
      exacta=$(apt-cache madison "$p-$rama-server" | awk -v v="$version-" 'index($3, v) == 1 {print $3; exit}')
      if [ -n "$exacta" ]; then PAQUETES+=("$p-$rama-server=$exacta")
      else
        paso "$p $version ya no está en apt: se actualiza el controlador entero"
        PAQUETES+=("nvidia-driver-$rama-server-open" "linux-modules-nvidia-$rama-server-open-gcp"); REINICIAR=1; break
      fi
    done
  else
    paso "No hay controlador NVIDIA: se instala el 595"
    PAQUETES+=(nvidia-driver-595-server-open linux-modules-nvidia-595-server-open-gcp)
  fi
fi
"${APT[@]}" install "${PAQUETES[@]}" > "$RAIZ/apt.log" 2>&1 || { tail -30 "$RAIZ/apt.log"; fallo "apt"; }
paso "Paquetes listos"
wait $PID_BLENDER || fallo "No se pudo bajar Blender $BLENDER_VERSION"
ln -sfn "$BLENDER/blender" /usr/local/bin/blender
paso "Blender $BLENDER_VERSION listo"

# 3. Herramientas de este repositorio (o la copia local, si se ejecuta desde un clon).
origen=$(cd "$(dirname "${BASH_SOURCE[0]:-/}")" 2>/dev/null && pwd || true)
if [ -f "$origen/lib/worker.py" ]; then
  [ "$origen" = "$RAIZ" ] || cp -r "$origen/bin" "$origen/lib" "$RAIZ/"
else
  curl -fsSL "https://codeload.github.com/$REPO/tar.gz/$REF" | tar -xz -C "$RAIZ" --strip-components=1
fi
chmod 755 "$RAIZ"/bin/*
for f in "$RAIZ"/bin/*; do ln -sfn "$f" "/usr/local/bin/$(basename "$f")"; done

# 4. Comprobación con un render real en cada gráfica.
if [ "$SIN_GPU" = 0 ]; then
  if [ $REINICIAR = 1 ]; then
    paso "Falta reiniciar: sudo reboot && vm-comprobar"; exit 0
  fi
  nvidia-smi >/dev/null 2>&1 || modprobe nvidia || true
  nvidia-smi >/dev/null 2>&1 || { paso "El controlador pide reiniciar: sudo reboot && vm-comprobar"; exit 0; }
  "$RAIZ/bin/vm-comprobar" || fallo "La comprobación de la gráfica falló"
fi
date -Is > "$RAIZ/listo"
paso "VM LISTA"
