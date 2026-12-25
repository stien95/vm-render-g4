"""Escena mínima con EEVEE para comprobar que se renderiza en la gráfica y no en el procesador."""
import sys

import bpy

salida, exigir = sys.argv[sys.argv.index("--") + 1:]
s = bpy.context.scene
s.render.engine = "BLENDER_EEVEE"
s.render.resolution_x, s.render.resolution_y, s.render.resolution_percentage = 540, 960, 100
s.render.filepath = salida
bpy.ops.render.render(write_still=True)
import gpu  # después del render: antes no hay contexto gráfico en segundo plano

nombre = gpu.platform.renderer_get()
print("GRAFICA", nombre, gpu.platform.backend_type_get(), flush=True)
if exigir == "nvidia" and "nvidia" not in nombre.lower():
    sys.exit(f"EEVEE no usa la gráfica NVIDIA, sino: {nombre}")
