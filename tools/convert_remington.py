"""Convert Remington700.blend (from Documents\\Remington700) to a glTF for Godot.
Run: python3 tools/convert_remington.py <path/to/Remington700.blend> <out.glb>
Keeps each part as its own node with its origin at the pivot:
Handle (stock), Action, Bolt, Trigger, Floorplate, Round.
glTF axes: muzzle -Z, up +Y, rifle's right side +X.
"""
import sys, bpy
from mathutils import Matrix

src, out = sys.argv[-2], sys.argv[-1]
bpy.ops.wm.open_mainfile(filepath=src)
PARTS = ['Handle', 'Action', 'Bolt', 'Trigger', 'Floorplate', 'Round']

for a in list(bpy.data.objects):
    if a.type == 'ARMATURE':
        for o in bpy.data.objects:
            if o.parent == a:
                mw = o.matrix_world.copy(); o.parent = None; o.matrix_world = mw
for o in bpy.data.objects:
    if o.type == 'MESH':
        for m in list(o.modifiers):
            if m.type == 'ARMATURE': o.modifiers.remove(m)
        o.vertex_groups.clear()
        if o.animation_data: o.animation_data_clear()

for o in bpy.context.scene.objects: o.select_set(False)
found = []
for n in PARTS:
    o = bpy.data.objects.get(n)
    if o is None:
        print('MISSING', n); continue
    o.hide_set(False); o.hide_viewport = False
    o.select_set(True); found.append(n)
    print(n, tuple(round(v, 4) for v in o.matrix_world.translation), len(o.data.polygons), [s.material.name if s.material else None for s in o.material_slots])
bpy.context.view_layer.objects.active = bpy.data.objects[found[0]]
bpy.ops.export_scene.gltf(filepath=out, export_format='GLB', use_selection=True, export_apply=True,
                          export_animations=False, export_skins=False, export_yup=True,
                          export_image_format='AUTO', export_materials='EXPORT')
print('exported', out)
