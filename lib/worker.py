"""Renderiza bloques de fotogramas repartidos entre varios procesos mediante candados. Salta los PNG ya hechos.

blender -b escena.blend --python worker.py -- --info info.json
blender -b escena.blend --python worker.py -- --frames DIR --candados DIR --inicio 0 --fin 99 [opciones]
"""
import argparse
import json
import os
import sys
import time

import bpy

p = argparse.ArgumentParser()
p.add_argument("--info")
p.add_argument("--frames")
p.add_argument("--candados")
p.add_argument("--inicio", type=int)
p.add_argument("--fin", type=int)
p.add_argument("--bloque", type=int, default=12)
p.add_argument("--planos", help='JSON {"planos": [{"f0": 0, "f1": 40, "set": "Plaza"}]}: solo dibuja el set de cada plano')
p.add_argument("--muestras", type=int)
p.add_argument("--escala", type=int, default=100)
a = p.parse_args(sys.argv[sys.argv.index("--") + 1:])

s = bpy.context.scene
r = s.render


def faltantes():
    """Texturas y bibliotecas externas que no existen aquí: en el render saldrían en magenta."""
    falta = []
    for i in bpy.data.images:
        if i.source == "FILE" and i.users and i.filepath and not i.packed_file:
            ruta = bpy.path.abspath(i.filepath, library=i.library)
            if not os.path.exists(ruta):
                falta.append(ruta)
    for b in bpy.data.libraries:
        ruta = bpy.path.abspath(b.filepath)
        if not os.path.exists(ruta):
            falta.append(ruta)
    return sorted(set(falta))


if a.info:
    with open(a.info, "w", encoding="utf-8") as f:
        json.dump({"inicio": s.frame_start, "fin": s.frame_end, "fps": f"{r.fps * 1000}/{round(r.fps_base * 1000)}",
                   "motor": r.engine, "ancho": r.resolution_x, "alto": r.resolution_y,
                   "faltantes": faltantes()}, f, ensure_ascii=False)
    sys.exit(0)

r.resolution_percentage = a.escala
r.use_file_extension = True
i = r.image_settings
i.file_format, i.color_mode, i.color_depth, i.compression = "PNG", "RGB", "8", 15

if r.engine == "CYCLES":
    prefs = bpy.context.preferences.addons["cycles"].preferences
    for tipo in ("OPTIX", "CUDA"):
        try:
            prefs.compute_device_type = tipo
        except TypeError:
            continue
        prefs.get_devices()
        if any(d.type == tipo for d in prefs.devices):
            break
    else:
        sys.exit("Cycles no encuentra ninguna GPU.")
    for d in prefs.devices:
        d.use = d.type == tipo
    s.cycles.device = "GPU"
    r.use_persistent_data = True
    if a.muestras:
        s.cycles.samples = a.muestras
    print("CYCLES", tipo, flush=True)
elif "EEVEE" in r.engine:
    if hasattr(s.eevee, "shadow_pool_size"):
        s.eevee.shadow_pool_size = "1024"  # evita «Shadow buffer full»
    if a.muestras:
        s.eevee.taa_render_samples = a.muestras

planos, sets = [], {}
if a.planos:
    with open(a.planos, encoding="utf-8") as f:
        planos = json.load(f)["planos"]
    sets = {c.name.removeprefix("Set · "): c for c in bpy.data.collections if c.name.startswith("Set · ")}
    desconocidos = {q["set"] for q in planos} - sets.keys()
    if desconocidos:
        sys.exit(f"Sets del JSON que no están en la escena: {sorted(desconocidos)}")


def mostrar_set(f):
    actual = next((q["set"] for q in planos if q["f0"] <= f <= q["f1"]), None)
    if actual is None:
        sys.exit(f"El fotograma {f} no pertenece a ningún plano del JSON.")
    for nombre, c in sets.items():
        if c.hide_render != (nombre != actual):
            c.hide_render = nombre != actual


for b in range(a.inicio, a.fin + 1, a.bloque):
    pendientes = [f for f in range(b, min(b + a.bloque, a.fin + 1))
                  if not os.path.exists(f"{a.frames}/frame_{f:04d}.png")]
    if not pendientes:
        continue
    try:
        os.close(os.open(f"{a.candados}/{b}", os.O_CREAT | os.O_EXCL))
    except FileExistsError:
        continue
    for f in pendientes:
        t = time.time()
        if planos:
            mostrar_set(f)
        s.frame_set(f)
        tmp = f"{a.frames}/tmp_{f:04d}.png"
        r.filepath = tmp
        bpy.ops.render.render(write_still=True)
        os.replace(tmp, f"{a.frames}/frame_{f:04d}.png")
        print(f"HECHO {f} {time.time() - t:.2f}s", flush=True)
print("FIN", flush=True)
