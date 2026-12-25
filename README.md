# vm-render-g4

Prepara una VM G4 de Google Cloud y renderiza en ella episodios de Blender (EEVEE o Cycles) usando todas sus gráficas.

| Máquina | Gráficas | CPU | Procesos de EEVEE |
| --- | --- | --- | --- |
| `g4-standard-48` | 1 × RTX PRO 6000 (96 GB) | 48 | 14 |
| `g4-standard-96` | 2 × RTX PRO 6000 (96 GB) | 96 | 28 |

## Uso rápido desde Windows (PowerShell 7)

Necesitas `gcloud` con sesión iniciada, `ssh`, `ffmpeg` y un alias SSH (por defecto `gcp`) con tu usuario y tu clave.

```powershell
git clone https://github.com/stien95/vm-render-g4; cd vm-render-g4
```

Crear la VM (**empieza a cobrar**). Prueba varias zonas hasta encontrar una con sitio y se prepara sola:

```powershell
./windows/crear-vm.ps1 -Tipo 96
```

Pon la IP que muestra en tu alias SSH, conéctate una vez para aceptar la huella (compárala con la que imprime el script) y renderiza:

```powershell
./windows/render.ps1 -Blend episodio.blend -Audio master.wav -Planos planos.json -Destino base-clean.mp4 -Apagar
```

Sube lo que falte, renderiza, baja el MP4, compara su SHA-256 y lo decodifica entero. `-Apagar` apaga la VM solo si todo salió bien. Si se corta, repite el mismo comando: sigue donde iba.

Preview:

```powershell
./windows/render.ps1 -Blend episodio.blend -Destino preview.mp4 -Extra '--rango 100-160 --escala 50 --muestras 16'
```

## En una VM que ya tienes (Ubuntu 24.04)

```bash
curl -fsSL https://raw.githubusercontent.com/stien95/vm-render-g4/main/instalar.sh | sudo bash
```

```bash
render-episodio escena.blend --audio master.wav --planos planos.json --fondo
render-estado          # avance, ritmo, gráficas y errores
vm-comprobar           # render de prueba en cada gráfica
```

`render-episodio --help` muestra todas las opciones.

## Aún más rápido: imagen horneada

Con una VM recién creada y ya preparada, guarda su disco como imagen privada en tu proyecto. `crear-vm.ps1` la usará sola y las siguientes nacerán con todo instalado. La imagen cobra almacenamiento mientras exista.

```powershell
./windows/hornear-imagen.ps1 -Nombre NOMBRE_VM -Zona ZONA
```

## Qué está optimizado

- **Controlador ya puesto.** Parte de `ubuntu-accelerator-2404-amd64-with-nvidia-595`. Esa imagen trae solo la parte de cómputo, así que se añade `libnvidia-gl` de la misma versión exacta: sin ella EEVEE no puede usar la gráfica.
- **Instalación en paralelo.** Blender se descarga, verifica (SHA-256) y descomprime a la vez que `apt`.
- **Varios procesos por gráfica.** EEVEE no llena una RTX PRO 6000 con un solo proceso. El número se ajusta a la CPU, la RAM y la memoria libre de la gráfica.
- **Reparto entre gráficas.** Todos los procesos toman bloques de 12 fotogramas de la misma lista, así que las dos gráficas trabajan hasta el final. Cada proceso se fija a su gráfica con `DRI_PRIME` (EEVEE) o `CUDA_VISIBLE_DEVICES` (Cycles, con OptiX).
- **Solo el set visible.** Con `--planos`, cada fotograma dibuja únicamente la colección `Set · <nombre>` de su plano.
- **A prueba de cortes.** Cada PNG se valida al reanudar; si algo falla, se reintenta con la mitad de procesos.
- **Sin sorpresas.** Se niega a renderizar si faltan texturas (saldrían en magenta) o a mezclar fotogramas de dos versiones de la escena.

Formato de `--planos`:

```json
{"planos": [{"f0": 0, "f1": 41, "set": "Plaza"}, {"f0": 42, "f1": 90, "set": "Cocina"}]}
```

## Tiempos medidos

- Instalación en Ubuntu 24.04 limpio (GitHub Actions, sin controlador NVIDIA): 26 s. Repetirla: 3 s.
- EEVEE, 1080×1920, 32 muestras con trazado de rayos: 0,71 s por fotograma con un solo proceso.
- Con 28 procesos en una `g4-standard-96`, el mismo método renderizó 3441 fotogramas en 6 min 23 s.

## Coste y seguridad

- La VM es Spot por defecto: más barata, pero Google puede pararla. `-BajoDemanda` lo evita y `-HorasMax 3` la para sola pasado ese tiempo.
- Una VM parada sigue cobrando el disco. Bórrala cuando no la necesites.
- La VM se crea sin cuenta de servicio, así que no tiene acceso a tu proyecto.
- La instalación para las actualizaciones automáticas de Ubuntu hasta el siguiente arranque, para que no bloqueen `apt`.
- Aquí no hay escenas, audios, claves ni direcciones. No los subas: el repositorio es público.

## Si algo falla

| Síntoma | Qué mirar |
| --- | --- |
| La VM no termina de prepararse | `sudo tail -50 /var/log/vm-render-g4.log` |
| `vm-comprobar` dice `llvmpipe` | Falta `libnvidia-gl` de la versión del controlador: repite `instalar.sh` |
| Out of memory | `--procesos 8` |
| Otra versión de Blender | `sudo BLENDER_VERSION=x.y.z BLENDER_SHA256=... ./instalar.sh` |
