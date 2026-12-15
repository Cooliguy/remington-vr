# Local build: python3 build_local.py  -> exports glbs into the Godot project + preview renders
import sys, os, math
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
import bpy
from mathutils import Vector
exec(open(os.path.join(HERE, "mk.py")).read())
exec(open(os.path.join(HERE, "m4.py")).read())
exec(open(os.path.join(HERE, "texture.py")).read())
exec(open(os.path.join(HERE, "shotgun.py")).read())
exec(open(os.path.join(HERE, "spawngun.py")).read())
exec(open(os.path.join(HERE, "pistol.py")).read())
import time
what = sys.argv[1] if len(sys.argv) > 1 else "m4"
bpy.ops.wm.read_factory_settings(use_empty=True)
out = "/tmp/renders"; os.makedirs(out, exist_ok=True)

def render(name, cam_pos, target, lens=50, ortho=None, hide=()):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'; sc.cycles.samples = 24; sc.cycles.use_denoising = False
    sc.render.resolution_x, sc.render.resolution_y = 1600, 700
    sc.view_settings.view_transform = 'AgX'; sc.view_settings.exposure = -1.6
    for o in sc.objects:
        o.hide_render = o.name in hide
    world = bpy.data.worlds.new("W"); sc.world = world; world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.32, 0.34, 0.37, 1); world.node_tree.nodes["Background"].inputs[1].default_value = 0.6
    for n, loc, en in [("Key", (0.6, -0.8, 1.0), 120), ("Fill", (-0.8, 0.6, 0.4), 50), ("Top", (0, 0, 1.5), 60)]:
        if n not in bpy.data.objects:
            l = bpy.data.lights.new(n, 'AREA'); l.energy = en; l.size = 1.2
            lo = bpy.data.objects.new(n, l); sc.collection.objects.link(lo); lo.location = loc
            lo.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    cam = bpy.data.objects.get("Cam")
    if cam is None:
        cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam")); sc.collection.objects.link(cam)
    sc.camera = cam
    cam.location = cam_pos
    cam.rotation_euler = (Vector(target) - Vector(cam_pos)).to_track_quat('-Z', 'Y').to_euler()
    if ortho:
        cam.data.type = 'ORTHO'; cam.data.ortho_scale = ortho
    else:
        cam.data.type = 'PERSP'; cam.data.lens = lens
    sc.render.filepath = os.path.join(out, name + ".png")
    bpy.ops.render.render(write_still=True)

if what == "m4":
    C, parts = build_m4()
    LK = {"M4_Anodized": "anodized", "M4_Polymer": "polymer", "M4_Parkerized": "parkerized", "M4_BCG": "nitride",
          "M4_Recess": "recess", "M4_Magazine": "mag", "M4_Brass": "brass", "M4_Copper": "copper",
          "M4_Rubber": "rubber", "M4_Follower": "follower"}
    SIZES = {"Lower": 1024, "Upper": 1024, "Barrel_10": 1024, "Barrel_14": 1024, "Barrel_20": 1024, "Magazine": 512,
             "BCG": 512, "ChargingHandle": 256, "FlashHider": 256}
    only = sys.argv[2].split(",") if len(sys.argv) > 2 else None
    for n, ob in parts.items():
        if only and n not in only:
            continue
        t0 = time.time()
        bake_object(ob, LK, SIZES.get(n, 128), "/tmp/renders/tex", "M4_" + n)
        print("baked", n, round(time.time() - t0, 1), "s", flush=True)
    os.makedirs(os.path.join(ROOT, "game/weapons/m4"), exist_ok=True)
    export_glb(os.path.join(ROOT, "game/weapons/m4/m4.glb"), list(parts.values()))
    bpy.ops.wm.save_as_mainfile(filepath="/tmp/renders/M4.blend")
    hide = ("Barrel_10", "Barrel_20", "Round556")
    parts["FlashHider"].location = G(0, 0, -0.368)
    # gun space -> blender: muzzle +Y, up +Z, right +X. Left side view = camera at -X
    render("m4_left", (-1.6, 0.05, 0.02), (0, 0.05, -0.02), ortho=1.15, hide=hide)
    render("m4_34", (0.7, -0.75, 0.3), (0, -0.05, -0.03), lens=40, hide=hide)
    render("m4_close", (0.32, -0.28, 0.12), (0, -0.08, -0.04), lens=50, hide=hide)
    render("m4_mag", (-0.3, 0.05, -0.1), (0, -0.05, -0.08), lens=50, hide=hide)
    for p in parts.values(): p.hide_render = True
    print("parts", list(parts.keys()))
elif what == "knife":
    exec(open(os.path.join(HERE, "knife.py")).read())
    C, parts = build_knife()
    LK = {"Knife_BlackCoat": "blackcoat", "Knife_Edge": "edge", "Knife_Steel": "kgsteel", "Knife_Olive": "cord_olive",
          "Knife_Wrap": "cord_black", "Knife_Polymer": "kydex", "Knife_Strap": "webbing", "Knife_Recess": "recess"}
    for n, ob in parts.items():
        t0 = time.time()
        bake_object(ob, LK, 1024 if n == "Knife" else 512, "/tmp/renders/tex", n)
        print("baked", n, round(time.time() - t0, 1), "s", flush=True)
    os.makedirs(os.path.join(ROOT, "game/weapons/knife"), exist_ok=True)
    export_glb(os.path.join(ROOT, "game/weapons/knife/knife.glb"), list(parts.values()))
    bpy.ops.wm.save_as_mainfile(filepath="/tmp/renders/CombatKnife.blend")
    parts["Sheath"].location.x += 0.06
    render("knife_side", (0.9, 0.08, 0.0), (0, 0.08, -0.0), ortho=0.42)
    render("knife_34", (0.35, -0.25, 0.22), (0.03, 0.06, 0.0), lens=50)
    render("knife_close", (0.16, -0.05, 0.1), (0.0, 0.02, 0.0), lens=50)

if what == "shotgun":
    C, parts = build_shotgun()
    LK = {"SG_Walnut": "walnut", "SG_WalnutCheck": "walnut_check", "SG_CaseHard": "casehard", "SG_Blued": "blued",
          "SG_Recess": "recess", "SG_Brass": "brass", "SG_Hull": "hull_red"}
    SIZES = {"Stock": 1024, "Barrels": 1024, "TopLever": 128, "Shell12": 128, "Shell12Spent": 128}
    for n, ob in parts.items():
        t0 = time.time()
        bake_object(ob, LK, SIZES[n], "/tmp/renders/tex", "SG_" + n)
        print("baked", n, round(time.time() - t0, 1), "s", flush=True)
    os.makedirs(os.path.join(ROOT, "game/weapons/shotgun"), exist_ok=True)
    export_glb(os.path.join(ROOT, "game/weapons/shotgun/shotgun.glb"), list(parts.values()))
    bpy.ops.wm.save_as_mainfile(filepath="/tmp/renders/Shotgun.blend")
    parts["Shell12"].location = G(0.06, 0.0, 0.2); parts["Shell12Spent"].location = G(0.09, 0.0, 0.2)
    render("sg_side", (1.5, 0.13, -0.02), (0, 0.13, -0.02), ortho=1.3)
    render("sg_34", (0.45, -0.55, 0.25), (0, 0.0, -0.02), lens=45)
    render("sg_close", (0.2, -0.18, 0.12), (0, -0.04, -0.01), lens=50)
    render("sg_under", (0.25, -0.2, -0.2), (0, -0.06, -0.04), lens=40)
    parts["Barrels"].rotation_euler.x = -0.6
    render("sg_open", (0.45, 0.1, 0.25), (0, -0.05, 0.0), lens=40)
    parts["Barrels"].rotation_euler.x = 0.0

if what == "spawngun":
    C, parts = build_spawngun()
    LK = {"SPG_White": "white_poly", "SPG_Frame": "anodized", "SPG_Grip": "polymer", "SPG_Metal": "nitride", "SPG_Glow": "glow"}
    for n, ob in parts.items():
        bake_object(ob, LK, 512 if n == "SpawnGun" else 64, "/tmp/renders/tex", "SPG_" + n)
    os.makedirs(os.path.join(ROOT, "game/weapons/spawngun"), exist_ok=True)
    export_glb(os.path.join(ROOT, "game/weapons/spawngun/spawngun.glb"), list(parts.values()))
    render("spg_34", (0.3, -0.25, 0.15), (0, -0.07, -0.02), lens=50)
    render("spg_side", (0.6, 0.06, -0.02), (0, 0.06, -0.02), ortho=0.3)

if what == "pistol":
    C, parts = build_pistol()
    LK = {"PST_Steel": "black_oxide", "PST_Bright": "parkerized", "PST_Recess": "recess", "PST_Wood": "walnut_1911",
          "PST_Check": "walnut_1911_check", "PST_Brass": "brass", "PST_Copper": "copper"}
    SIZES = {"Frame": 1024, "Slide": 512, "Hammer": 128, "PMag": 256, "PMagRound": 64, "Round9": 64, "Round9Spent": 64}
    for n, ob in parts.items():
        bake_object(ob, LK, SIZES.get(n, 32), "/tmp/renders/tex", "PST_" + n)
    os.makedirs(os.path.join(ROOT, "game/weapons/pistol"), exist_ok=True)
    export_glb(os.path.join(ROOT, "game/weapons/pistol/pistol.glb"), list(parts.values()))
    parts["Round9"].location = G(0.04, -0.06, 0.06); parts["Round9Spent"].location = G(0.06, -0.06, 0.06)
    render("pst_side", (-0.5, 0.025, -0.05), (0, 0.025, -0.05), ortho=0.3)
    render("pst_right", (0.5, 0.025, -0.05), (0, 0.025, -0.05), ortho=0.3)
    render("pst_34", (-0.3, 0.28, 0.12), (0, 0.02, -0.04), lens=50)
    render("pst_back", (0.16, 0.08, 0.08), (0, -0.003, 0.0), lens=55)
