# Shared Blender modeling helpers (Blender 5.x). "Gun space" = Godot space:
# -Z = muzzle / blade tip, +Y = up, +X = right side. glTF export (Y-up) maps Blender (x, y, z)
# to Godot (x, z, -y), so gun (x, y, z) is built at Blender (x, -z, y).
import bpy, bmesh, math
from mathutils import Vector, Matrix

def G(x, y, z):
    return Vector((x, -z, y))

def reset_collection(name):
    if name in bpy.data.collections:
        c = bpy.data.collections[name]
        for o in list(c.objects):
            bpy.data.objects.remove(o, do_unlink=True)
    else:
        c = bpy.data.collections.new(name)
        bpy.context.scene.collection.children.link(c)
    return c

def mat(name, color, metallic=0.0, rough=0.5):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*color, 1.0)
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = rough
    m.diffuse_color = (*color, 1.0)
    return m

def _obj(name, bm, m, coll):
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    me.materials.append(m)
    return ob

def extrude(name, pts, x0, x1, m, coll):
    """Side-view polygon pts [(z, y)] in gun space, extruded from x0 to x1."""
    bm = bmesh.new()
    a = [bm.verts.new(G(x0, y, z)) for z, y in pts]
    b = [bm.verts.new(G(x1, y, z)) for z, y in pts]
    n = len(pts)
    bm.faces.new(a)
    bm.faces.new(list(reversed(b)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new([a[i], a[j], b[j], b[i]])
    return _obj(name, bm, m, coll)

def lathe(name, prof, m, coll, segs=24, cx=0.0, cy=0.0, radial=None, caps=True):
    """Revolve [(z, r)] around a gun-Z axis through (cx, cy). radial(i, angle) -> radius scale."""
    bm = bmesh.new()
    rings = []
    for z, r in prof:
        ring = []
        for i in range(segs):
            a = 2 * math.pi * i / segs
            k = radial(i, a) if radial else 1.0
            ring.append(bm.verts.new(G(cx + math.cos(a) * r * k, cy + math.sin(a) * r * k, z)))
        rings.append(ring)
    for r0, r1 in zip(rings, rings[1:]):
        for i in range(segs):
            j = (i + 1) % segs
            bm.faces.new([r0[i], r0[j], r1[j], r1[i]])
    if caps:
        bm.faces.new(rings[0])
        bm.faces.new(list(reversed(rings[-1])))
    return _obj(name, bm, m, coll)

def loft(name, sections, m, coll, caps=True):
    """sections: list of lists of gun-space (x, y, z) points, same count each."""
    bm = bmesh.new()
    rings = [[bm.verts.new(G(*p)) for p in s] for s in sections]
    n = len(sections[0])
    for r0, r1 in zip(rings, rings[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new([r0[i], r0[j], r1[j], r1[i]])
    if caps:
        bm.faces.new(rings[0])
        bm.faces.new(list(reversed(rings[-1])))
    return _obj(name, bm, m, coll)

def box(name, size, center, m, coll):
    sx, sy, sz = size
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = G(center[0] + v.co.x * sx, center[1] + v.co.z * sy, center[2] - v.co.y * sz)
    return _obj(name, bm, m, coll)

def cyl_x(name, r, x0, x1, y, z, m, coll, segs=16):
    """Cylinder along gun X (pins, buttons, screws)."""
    bm = bmesh.new()
    r0, r1 = [], []
    for i in range(segs):
        a = 2 * math.pi * i / segs
        r0.append(bm.verts.new(G(x0, y + math.cos(a) * r, z + math.sin(a) * r)))
        r1.append(bm.verts.new(G(x1, y + math.cos(a) * r, z + math.sin(a) * r)))
    for i in range(segs):
        j = (i + 1) % segs
        bm.faces.new([r0[i], r0[j], r1[j], r1[i]])
    bm.faces.new(r0)
    bm.faces.new(list(reversed(r1)))
    return _obj(name, bm, m, coll)

def finish(ob, bevel=0.0006, segs=2, angle=40):
    for p in ob.data.polygons:
        p.use_smooth = True
    if bevel > 0:
        md = ob.modifiers.new("Bevel", "BEVEL")
        md.width = bevel
        md.segments = segs
        md.limit_method = 'ANGLE'
        md.angle_limit = math.radians(angle)
        md.harden_normals = True
    wn = ob.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    wn.keep_sharp = True
    return ob

def join(name, objs, coll):
    """Apply modifiers and join objects into one (keeps per-object materials)."""
    dg = bpy.context.evaluated_depsgraph_get()
    bm = bmesh.new()
    mats = []
    for o in objs:
        eo = o.evaluated_get(dg)
        me = bpy.data.meshes.new_from_object(eo, preserve_all_data_layers=True, depsgraph=dg)
        me.transform(o.matrix_world)
        slot_map = []
        for mm in me.materials:
            if mm not in mats:
                mats.append(mm)
            slot_map.append(mats.index(mm))
        for p in me.polygons:
            p.material_index = slot_map[p.material_index] if slot_map else 0
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    for o in objs:
        bpy.data.objects.remove(o, do_unlink=True)
    me = bpy.data.meshes.new(name)
    for mm in mats:
        me.materials.append(mm)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob

def set_origin(ob, gun_point):
    """Move the object's origin to a gun-space point without moving the geometry."""
    p = G(*gun_point)
    ob.data.transform(Matrix.Translation(-p))
    ob.location = p

def export_glb(path, objs):
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_apply=True,
                              export_yup=True, export_animations=False, export_materials='EXPORT')

def _se(v, e):
    return math.copysign(abs(v) ** e, v)

def rsec(cx, cy, hx, hy, z, n=20, e=0.45, hy_lo=None):
    """Rounded-rectangle (superellipse) section perpendicular to gun Z. hy_lo: separate lower half-height."""
    out = []
    for j in range(n):
        a = 2 * math.pi * j / n
        c, s = math.cos(a), math.sin(a)
        h = hy if (s >= 0 or hy_lo is None) else hy_lo
        out.append((cx + hx * _se(c, e), cy + h * _se(s, e), z))
    return out

def hsec(cx, cz, hx, hz_front, hz_back, y, n=20, e=0.45):
    """Horizontal rounded section at height y (for pistol grips): front = -Z side."""
    out = []
    for j in range(n):
        a = 2 * math.pi * j / n
        c, s = math.cos(a), math.sin(a)
        h = hz_back if s >= 0 else hz_front
        out.append((cx + hx * _se(c, e), y, cz + h * _se(s, e)))
    return out

def cyl_z(name, r, z0, z1, x, y, m, coll, segs=12):
    return lathe(name, [(z0, r), (z1, r)], m, coll, segs, cx=x, cy=y)

def interp(pts, x):
    """Piecewise-linear lookup in [(x, y)] sorted by x."""
    if x <= pts[0][0]:
        return pts[0][1]
    for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
        if x <= x1:
            t = (x - x0) / (x1 - x0)
            return y0 + (y1 - y0) * t
    return pts[-1][1]
