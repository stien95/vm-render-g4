# shellcheck shell=bash
# Funciones comunes. Se carga con source.
RAIZ=${RAIZ:-/opt/vm-render-g4}
indices_gpu() { nvidia-smi --query-gpu=index --format=csv,noheader; }
# Entorno para que un proceso use solo la gráfica N. EEVEE/Vulkan necesita DRI_PRIME; Cycles, CUDA_VISIBLE_DEVICES.
entorno_gpu() {
  local bus; bus=$(nvidia-smi -i "$1" --query-gpu=pci.bus_id --format=csv,noheader | tr 'A-Z' 'a-z')
  bus=${bus#0000}
  echo "DRI_PRIME=pci-${bus//[:.]/_} MESA_VK_DEVICE_SELECT_FORCE_DEFAULT_DEVICE=1 CUDA_DEVICE_ORDER=PCI_BUS_ID CUDA_VISIBLE_DEVICES=$1"
}
