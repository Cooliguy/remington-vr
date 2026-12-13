# Thepa (Roblox R6 export) -> dummy skin glb: one node per dummy bone, vertices in dummy rest space.
# python3 thepa.py <clean.blend> <Hey1_diff.png> <out.glb> <front_sign>
import bpy, bmesh, sys, mathutils
src, tex, out = sys.argv[1], sys.argv[2], sys.argv[3]
bpy.ops.wm.open_mainfile(filepath=src)
img = bpy.data.images.load(tex)
mat = bpy.data.materials.new("Thepa")
mat.use_nodes = True
b = mat.node_tree.nodes["Principled BSDF"]
t = mat.node_tree.nodes.new("ShaderNodeTexImage"); t.image = img; t.interpolation = "Closest"
mat.node_tree.links.new(t.outputs[0], b.inputs["Base Color"]); b.inputs["Roughness"].default_value = 0.85
# target boxes in dummy (Godot) space: (xmin, xmax, ymin, ymax, zmin, zmax). Dummy faces +Z, its "_l" side is -X.
BOX = {
    "Torso_MBlocky": (-0.19, 0.19, 0.88, 1.49, -0.11, 0.11),
    "Head_MBlocky": (-0.125, 0.125, 1.575, 1.83, -0.125, 0.125),
    "Left Arm_MBlocky": (-0.315, -0.19, 0.80, 1.48, -0.065, 0.065),
    "Right Arm_MBlocky": (0.19, 0.315, 0.80, 1.48, -0.065, 0.065),
    "Left Leg_MBlocky": (-0.185, -0.01, 0.0, 0.90, -0.085, 0.085),
    "Right Leg_MBlocky": (0.01, 0.185, 0.0, 0.90, -0.085, 0.085),
}
# vertical cuts: part -> [(y, bone below), ..., bone above]
CUTS = {
    "Torso_MBlocky": ([1.06, 1.23], ["pelvis", "belly", "chest"]),
    "Head_MBlocky": ([], ["head"]),
    "Left Arm_MBlocky": ([0.91, 1.17], ["hand_l", "lower_arm_l", "upper_arm_l"]),
    "Right Arm_MBlocky": ([0.91, 1.17], ["hand_r", "lower_arm_r", "upper_arm_r"]),
    "Left Leg_MBlocky": ([0.08, 0.48], ["foot_l", "shin_l", "thigh_l"]),
    "Right Leg_MBlocky": ([0.08, 0.48], ["foot_r", "shin_r", "thigh_r"]),
}
# The R6 body parts are stored Y-up, the accessories Z-up. Both go to dummy (Godot) space:
#   front of the avatar = dummy +Z, up = +Y.  (Face faces body -Z; badge accessory faces acc +Y.)
def conv_body(p):
    return mathutils.Vector((-p.x, p.y, -p.z))
def conv_acc(p):
    return mathutils.Vector((-p.x, p.z, p.y))
def bb(pts):
    mn = mathutils.Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = mathutils.Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return mn, mx
def fitter(box, mn, mx):
    x0, x1, y0, y1, z0, z1 = box
    def f(q):
        u = (q.x - mn.x) / max(mx.x - mn.x, 1e-6)
        v = (q.y - mn.y) / max(mx.y - mn.y, 1e-6)
        w = (q.z - mn.z) / max(mx.z - mn.z, 1e-6)
        return mathutils.Vector((x0 + u * (x1 - x0), y0 + v * (y1 - y0), z0 + w * (z1 - z0)))
    return f
def G(v):  # Godot -> Blender for glTF export (+Y up)
    return mathutils.Vector((v.x, -v.z, v.y))
# Roblox "Left" ends up on the avatar's left = dummy +X, which the dummy calls "_r".
SWAP = {"Left Arm_MBlocky": "Right Arm_MBlocky", "Right Arm_MBlocky": "Left Arm_MBlocky",
        "Left Leg_MBlocky": "Right Leg_MBlocky", "Right Leg_MBlocky": "Left Leg_MBlocky"}
pieces = {}
fits = {}
for name, box_key in [(n, SWAP.get(n, n)) for n in BOX]:
    o = bpy.data.objects[name]
    pts = [conv_body(o.matrix_world @ v.co) for v in o.data.vertices]
    mn, mx = bb(pts)
    f = fitter(BOX[box_key], mn, mx)
    fits[name] = f
    bm = bmesh.new(); bm.from_mesh(o.data)
    for v in bm.verts:
        v.co = G(f(conv_body(o.matrix_world @ v.co)))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    cuts, bones = CUTS[box_key]
    edges = [-1e9] + cuts + [1e9]
    for i, bone in enumerate(bones):
        c = bm.copy()
        lo, hi = edges[i], edges[i + 1]
        if lo > -1e8:
            bmesh.ops.bisect_plane(c, geom=c.verts[:] + c.edges[:] + c.faces[:], plane_co=(0, 0, lo), plane_no=(0, 0, 1), clear_inner=True)
            bmesh.ops.holes_fill(c, edges=[e for e in c.edges if e.is_boundary])
        if hi < 1e8:
            bmesh.ops.bisect_plane(c, geom=c.verts[:] + c.edges[:] + c.faces[:], plane_co=(0, 0, hi), plane_no=(0, 0, 1), clear_outer=True)
            bmesh.ops.holes_fill(c, edges=[e for e in c.edges if e.is_boundary])
        if len(c.faces):
            pieces.setdefault(bone, []).append(c)
# accessories: same fit as the part they sit on (head; the badge sits on the chest)
for name in ["Handle1", "Handle3", "Handle4", "Handle6"]:
    o = bpy.data.objects.get(name)
    if o is None:
        continue
    on_chest = name == "Handle6"
    f = fits["Torso_MBlocky" if on_chest else "Head_MBlocky"]
    # accessories are Z-up; express them in the body's (Y-up) source frame first, then fit
    bm = bmesh.new(); bm.from_mesh(o.data)
    for v in bm.verts:
        p = o.matrix_world @ v.co
        v.co = G(f(conv_acc(p)))
    pieces.setdefault("chest" if on_chest else "head", []).append(bm)
coll = bpy.data.collections.new("ThepaSkin"); bpy.context.scene.collection.children.link(coll)
objs = []
for bone, bms in pieces.items():
    me = bpy.data.meshes.new(bone)
    acc = bmesh.new()
    for bm in bms:
        tmp = bpy.data.meshes.new("tmp"); bm.to_mesh(tmp); acc.from_mesh(tmp); bpy.data.meshes.remove(tmp)
    acc.to_mesh(me); acc.free()
    me.materials.append(mat)
    ob = bpy.data.objects.new(bone, me); coll.objects.link(ob); objs.append(ob)
bpy.ops.object.select_all(action="DESELECT")
for o in objs:
    o.select_set(True)
bpy.context.view_layer.objects.active = objs[0]
bpy.ops.export_scene.gltf(filepath=out, export_format="GLB", use_selection=True, export_yup=True, export_animations=False, export_materials="EXPORT")
print("exported", sorted(pieces.keys()))
