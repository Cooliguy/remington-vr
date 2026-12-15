# Procedural surface library + Cycles baker. Run after mk.py.
# Each part gets a UV unwrap and baked maps: albedo (with cavity AO), roughness+metallic, normal.
# Wear follows real edges (Bevel-node curvature) and dirt collects in cavities (local AO).
import bpy, math, os
import numpy as np

# name -> look. base/wear: (r,g,b) linear. rough/metal: base, wear. var: albedo noise amount.
# bump: (scale, strength, type) type in noise|stipple|cord|brushed|knurl
LOOKS = {
    "anodized":  dict(base=(0.030, 0.031, 0.034), wear=(0.50, 0.51, 0.53), rough=(0.48, 0.32), metal=(0.25, 1.0), var=0.18, wear_amt=0.9, bump=(300, 0.15, "noise")),
    "parkerized": dict(base=(0.048, 0.050, 0.046), wear=(0.42, 0.42, 0.43), rough=(0.62, 0.30), metal=(0.55, 1.0), var=0.35, wear_amt=0.8, bump=(733, 0.20, "noise")),
    "nitride":   dict(base=(0.028, 0.028, 0.030), wear=(0.55, 0.55, 0.56), rough=(0.30, 0.22), metal=(0.85, 1.0), var=0.15, wear_amt=1.2, bump=(500, 0.07, "noise")),
    "polymer":   dict(base=(0.030, 0.030, 0.031), wear=(0.075, 0.075, 0.078), rough=(0.70, 0.50), metal=(0.0, 0.0), var=0.12, wear_amt=0.7, bump=(466, 0.55, "stipple")),
    "rubber":    dict(base=(0.022, 0.022, 0.022), wear=(0.05, 0.05, 0.05), rough=(0.88, 0.8), metal=(0.0, 0.0), var=0.10, wear_amt=0.4, bump=(600, 0.62, "stipple")),
    "mag":       dict(base=(0.085, 0.088, 0.084), wear=(0.55, 0.56, 0.57), rough=(0.55, 0.30), metal=(0.5, 1.0), var=0.2, wear_amt=1.0, bump=(400, 0.12, "noise")),
    "follower":  dict(base=(0.045, 0.065, 0.035), wear=(0.08, 0.1, 0.06), rough=(0.55, 0.45), metal=(0.0, 0.0), var=0.1, wear_amt=0.4, bump=(266, 0.05, "noise")),
    "brass":     dict(base=(0.78, 0.55, 0.22), wear=(0.92, 0.72, 0.38), rough=(0.28, 0.15), metal=(1.0, 1.0), var=0.35, wear_amt=0.6, bump=(200, 0.05, "noise"), tarnish=(0.35, 0.22, 0.08)),
    "copper":    dict(base=(0.70, 0.36, 0.21), wear=(0.85, 0.5, 0.32), rough=(0.30, 0.18), metal=(1.0, 1.0), var=0.3, wear_amt=0.5, bump=(200, 0.05, "noise"), tarnish=(0.3, 0.12, 0.07)),
    "recess":    dict(base=(0.006, 0.006, 0.006), wear=(0.006, 0.006, 0.006), rough=(0.85, 0.85), metal=(0.0, 0.0), var=0.0, wear_amt=0.0, bump=(166, 0.00, "noise")),
    "blackcoat": dict(base=(0.022, 0.022, 0.024), wear=(0.48, 0.48, 0.49), rough=(0.42, 0.25), metal=(0.35, 1.0), var=0.15, wear_amt=1.1, bump=(533, 0.12, "noise")),
    "edge":      dict(base=(0.52, 0.53, 0.54), wear=(0.62, 0.63, 0.64), rough=(0.24, 0.16), metal=(1.0, 1.0), var=0.15, wear_amt=0.5, bump=(150, 0.10, "brushed")),
    "kgsteel":   dict(base=(0.035, 0.035, 0.037), wear=(0.45, 0.45, 0.46), rough=(0.45, 0.28), metal=(0.8, 1.0), var=0.2, wear_amt=1.0, bump=(600, 0.12, "noise")),
    "cord_olive": dict(base=(0.115, 0.135, 0.068), wear=(0.17, 0.18, 0.11), rough=(0.92, 0.85), metal=(0.0, 0.0), var=0.25, wear_amt=0.5, bump=(150, 1.00, "cord")),
    "cord_black": dict(base=(0.014, 0.014, 0.014), wear=(0.04, 0.04, 0.04), rough=(0.85, 0.75), metal=(0.0, 0.0), var=0.2, wear_amt=0.6, bump=(150, 1.00, "cord")),
    "kydex":     dict(base=(0.018, 0.018, 0.019), wear=(0.06, 0.06, 0.063), rough=(0.48, 0.38), metal=(0.0, 0.0), var=0.1, wear_amt=0.8, bump=(600, 0.18, "stipple")),
    "white_poly": dict(base=(0.62, 0.64, 0.66), wear=(0.4, 0.4, 0.41), rough=(0.42, 0.55), metal=(0.0, 0.0), var=0.06, wear_amt=0.35, bump=(400, 0.12, "noise")),
    "glow":      dict(base=(0.25, 0.85, 1.0), wear=(0.25, 0.85, 1.0), rough=(0.3, 0.3), metal=(0.0, 0.0), var=0.0, wear_amt=0.0, bump=(100, 0.0, "noise")),
    "pistol_poly": dict(base=(0.018, 0.018, 0.02), wear=(0.05, 0.05, 0.055), rough=(0.62, 0.5), metal=(0.0, 0.0), var=0.06, wear_amt=0.5, bump=(2200, 0.12, "noise")),
    "stipple":   dict(base=(0.026, 0.026, 0.028), wear=(0.06, 0.06, 0.065), rough=(0.88, 0.95), metal=(0.0, 0.0), var=0.05, wear_amt=0.2, bump=(1300, 0.85, "stipple")),
    "sight_white": dict(base=(0.85, 0.85, 0.8), wear=(0.6, 0.6, 0.55), rough=(0.5, 0.5), metal=(0.0, 0.0), var=0.0, wear_amt=0.0, bump=(100, 0.0, "noise")),
    "walnut":    dict(base=(0.13, 0.05, 0.022), wear=(0.22, 0.1, 0.045), rough=(0.36, 0.3), metal=(0.0, 0.0), var=0.22, wear_amt=0.4, bump=(120, 0.2, "grain"), figure=((0.05, 0.017, 0.008), 24.0)),
    "walnut_1911": dict(base=(0.17, 0.058, 0.022), wear=(0.32, 0.13, 0.055), rough=(0.4, 0.32), metal=(0.0, 0.0), var=0.25, wear_amt=0.35, bump=(140, 0.18, "grain"), figure=((0.07, 0.022, 0.01), 18.0)),
    "walnut_1911_check": dict(base=(0.14, 0.048, 0.019), wear=(0.3, 0.11, 0.045), rough=(0.6, 0.48), metal=(0.0, 0.0), var=0.22, wear_amt=0.3, bump=(640, 0.9, "checker"), figure=((0.06, 0.02, 0.009), 18.0)),
    "black_oxide": dict(base=(0.02, 0.02, 0.022), wear=(0.36, 0.36, 0.37), rough=(0.46, 0.3), metal=(0.75, 1.0), var=0.12, wear_amt=0.55, bump=(600, 0.05, "noise")),
    "walnut_check": dict(base=(0.08, 0.03, 0.014), wear=(0.12, 0.05, 0.025), rough=(0.6, 0.5), metal=(0.0, 0.0), var=0.15, wear_amt=0.3, bump=(520, 0.9, "checker")),
    "casehard":  dict(base=(0.3, 0.28, 0.3), wear=(0.55, 0.55, 0.56), rough=(0.28, 0.2), metal=(1.0, 1.0), var=0.08, wear_amt=0.7, bump=(520, 0.18, "engrave"),
                      mottle=[(0.2, 0.2, 0.21), (0.05, 0.08, 0.15), (0.3, 0.3, 0.31), (0.2, 0.14, 0.08), (0.12, 0.11, 0.13), (0.36, 0.35, 0.34)]),
    "blued":     dict(base=(0.018, 0.024, 0.045), wear=(0.4, 0.4, 0.42), rough=(0.2, 0.18), metal=(0.9, 1.0), var=0.12, wear_amt=0.8, bump=(1500, 0.03, "noise")),
    "hull_red":  dict(base=(0.5, 0.035, 0.025), wear=(0.6, 0.12, 0.08), rough=(0.45, 0.4), metal=(0.0, 0.0), var=0.1, wear_amt=0.3, bump=(300, 0.15, "brushed")),
    "webbing":   dict(base=(0.10, 0.115, 0.065), wear=(0.15, 0.16, 0.1), rough=(0.95, 0.9), metal=(0.0, 0.0), var=0.2, wear_amt=0.3, bump=(300, 0.88, "cord")),
}

def _n(nt, t, loc, **kw):
    n = nt.nodes.new(t)
    n.location = loc
    for k, v in kw.items():
        setattr(n, k, v)
    return n

def _math(nt, op, a, b=None, loc=(0, 0), clamp=False):
    m = _n(nt, "ShaderNodeMath", loc, operation=op, use_clamp=clamp)
    for i, v in enumerate((a, b)):
        if v is None:
            continue
        if isinstance(v, (int, float)):
            m.inputs[i].default_value = v
        else:
            nt.links.new(v, m.inputs[i])
    return m.outputs[0]

def build_look(m, look_name, mask_img):
    """Rewrite material m into the procedural look. Exposes outputs on nodes named OUT_COL/OUT_R/OUT_M."""
    L = LOOKS[look_name]
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = _n(nt, "ShaderNodeOutputMaterial", (1400, 0))
    bsdf = _n(nt, "ShaderNodeBsdfPrincipled", (1100, 0))
    nt.links.new(bsdf.outputs[0], out.inputs[0])
    tc = _n(nt, "ShaderNodeTexCoord", (-1400, 0))
    uv = _n(nt, "ShaderNodeUVMap", (-1400, -300))
    mtex = _n(nt, "ShaderNodeTexImage", (-1150, -300), image=mask_img, name="MASK")
    nt.links.new(uv.outputs[0], mtex.inputs[0])
    sep = _n(nt, "ShaderNodeSeparateColor", (-900, -300))
    nt.links.new(mtex.outputs[0], sep.inputs[0])
    edge, ao = sep.outputs[0], sep.outputs[1]
    # noises in object space (independent of UV seams)
    def noise(scale, detail=4, rough=0.55, loc=(-1100, 200)):
        n = _n(nt, "ShaderNodeTexNoise", loc)
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = rough
        nt.links.new(tc.outputs["Object"], n.inputs["Vector"])
        return n.outputs["Fac"]
    big = noise(18, 3, 0.5, (-1100, 400))
    mid = noise(70, 6, 0.6, (-1100, 200))
    fine = noise(260, 2, 0.5, (-1100, 0))
    # wear mask: curvature edges broken up by noise, sharpened
    w = _math(nt, "MULTIPLY", edge, L["wear_amt"], (-700, -300))
    br = _math(nt, "SUBTRACT", mid, 0.5, (-700, -150))
    w = _math(nt, "ADD", w, _math(nt, "MULTIPLY", br, 1.4, (-550, -150)), (-550, -300))
    w = _math(nt, "SUBTRACT", w, 0.5, (-400, -300))
    wear = _math(nt, "MULTIPLY", w, 4.0, (-250, -300), clamp=True)
    # albedo variation
    var = _math(nt, "ADD", _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", big, 0.5), L["var"] * 1.4), 1.0, (-700, 400))
    var = _math(nt, "ADD", var, _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", fine, 0.5), L["var"]), (-550, 400))
    base = _n(nt, "ShaderNodeRGB", (-700, 600))
    base.outputs[0].default_value = (*L["base"], 1)
    basec = _n(nt, "ShaderNodeMix", (-400, 500), data_type="RGBA", blend_type="MULTIPLY")
    basec.inputs["Factor"].default_value = 1.0
    nt.links.new(base.outputs[0], basec.inputs[6])
    cv = _n(nt, "ShaderNodeCombineColor", (-550, 550))
    for i in range(3):
        nt.links.new(var, cv.inputs[i])
    nt.links.new(cv.outputs[0], basec.inputs[7])
    col = basec.outputs[2]
    if "figure" in L:
        fcol, fsc = L["figure"]
        wv = _n(nt, "ShaderNodeTexWave", (-400, 900), wave_type="BANDS", bands_direction="Z")
        wv.inputs["Scale"].default_value = fsc
        wv.inputs["Distortion"].default_value = 11.0
        wv.inputs["Detail"].default_value = 4.0
        nt.links.new(tc.outputs["Object"], wv.inputs["Vector"])
        fm = _n(nt, "ShaderNodeMix", (-200, 900), data_type="RGBA")
        nt.links.new(_math(nt, "MULTIPLY", _math(nt, "POWER", wv.outputs["Fac"], 3.0), 0.6, clamp=True), fm.inputs["Factor"])
        fc = _n(nt, "ShaderNodeRGB", (-400, 1100)); fc.outputs[0].default_value = (*fcol, 1)
        nt.links.new(col, fm.inputs[6]); nt.links.new(fc.outputs[0], fm.inputs[7])
        col = fm.outputs[2]
    if "mottle" in L:
        mn = _n(nt, "ShaderNodeTexNoise", (-600, 1200))
        mn.inputs["Scale"].default_value = 28.0
        mn.inputs["Detail"].default_value = 6.0
        mn.inputs["Distortion"].default_value = 1.5
        nt.links.new(tc.outputs["Object"], mn.inputs["Vector"])
        ramp = _n(nt, "ShaderNodeValToRGB", (-350, 1200))
        cols = L["mottle"]
        el = ramp.color_ramp.elements
        while len(el) < len(cols):
            el.new(0.5)
        for i, c in enumerate(cols):
            el[i].position = 0.3 + 0.4 * i / (len(cols) - 1)
            el[i].color = (*c, 1)
        nt.links.new(mn.outputs["Fac"], ramp.inputs["Fac"])
        col = ramp.outputs["Color"]
    if "tarnish" in L:
        tn = _n(nt, "ShaderNodeRGB", (-400, 750))
        tn.outputs[0].default_value = (*L["tarnish"], 1)
        tm = _n(nt, "ShaderNodeMix", (-200, 650), data_type="RGBA")
        nt.links.new(_math(nt, "MULTIPLY", _math(nt, "SUBTRACT", big, 0.45), 1.6, clamp=True), tm.inputs["Factor"])
        nt.links.new(col, tm.inputs[6]); nt.links.new(tn.outputs[0], tm.inputs[7])
        col = tm.outputs[2]
    wc = _n(nt, "ShaderNodeRGB", (-400, 300))
    wc.outputs[0].default_value = (*L["wear"], 1)
    wm = _n(nt, "ShaderNodeMix", (0, 400), data_type="RGBA")
    nt.links.new(wear, wm.inputs["Factor"]); nt.links.new(col, wm.inputs[6]); nt.links.new(wc.outputs[0], wm.inputs[7])
    # cavity: darken + dust in crevices
    cav = _math(nt, "ADD", _math(nt, "MULTIPLY", ao, 0.55), 0.45, (0, 150))
    am = _n(nt, "ShaderNodeMix", (200, 400), data_type="RGBA", blend_type="MULTIPLY")
    am.inputs["Factor"].default_value = 1.0
    nt.links.new(wm.outputs[2], am.inputs[6])
    cc = _n(nt, "ShaderNodeCombineColor", (0, 250))
    for i in range(3):
        nt.links.new(cav, cc.inputs[i])
    nt.links.new(cc.outputs[0], am.inputs[7])
    dust = _n(nt, "ShaderNodeMix", (400, 400), data_type="RGBA")
    dcol = _n(nt, "ShaderNodeRGB", (200, 600)); dcol.outputs[0].default_value = (0.11, 0.1, 0.085, 1)
    dfac = _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", 1.0, ao), _math(nt, "MULTIPLY", big, 0.55), (200, 150), clamp=True)
    nt.links.new(dfac, dust.inputs["Factor"]); nt.links.new(am.outputs[2], dust.inputs[6]); nt.links.new(dcol.outputs[0], dust.inputs[7])
    col_out = _n(nt, "NodeReroute", (700, 400), name="OUT_COL")
    nt.links.new(dust.outputs[2], col_out.inputs[0])
    # roughness / metallic
    r0, r1 = L["rough"]
    rr = _n(nt, "ShaderNodeMapRange", (0, -100))
    nt.links.new(wear, rr.inputs["Value"])
    rr.inputs[3].default_value = r0; rr.inputs[4].default_value = r1
    rough = _math(nt, "ADD", rr.outputs[0], _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", mid, 0.5), 0.22), (200, -100))
    rough = _math(nt, "ADD", rough, _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", 1.0, ao), 0.15), (350, -100), clamp=True)
    r_out = _n(nt, "NodeReroute", (700, -100), name="OUT_R")
    nt.links.new(rough, r_out.inputs[0])
    m0, m1 = L["metal"]
    mr = _n(nt, "ShaderNodeMapRange", (0, -300))
    nt.links.new(wear, mr.inputs["Value"])
    mr.inputs[3].default_value = m0; mr.inputs[4].default_value = m1
    m_out = _n(nt, "NodeReroute", (700, -300), name="OUT_M")
    nt.links.new(mr.outputs[0], m_out.inputs[0])
    # micro surface (bump)
    bscale, bstr, btype = L["bump"]
    if btype == "stipple":
        v = _n(nt, "ShaderNodeTexVoronoi", (-400, -600), feature="F1")
        v.inputs["Scale"].default_value = bscale
        nt.links.new(tc.outputs["Object"], v.inputs["Vector"])
        h = v.outputs["Distance"]
    elif btype == "cord":
        # twisted cord: diagonal waves in object space + fibre noise
        wv = _n(nt, "ShaderNodeTexWave", (-400, -600), wave_type="BANDS", bands_direction="DIAGONAL")
        wv.inputs["Scale"].default_value = bscale
        wv.inputs["Distortion"].default_value = 1.5
        nt.links.new(tc.outputs["Object"], wv.inputs["Vector"])
        h = _math(nt, "ADD", wv.outputs["Fac"], _math(nt, "MULTIPLY", fine, 0.5))
    elif btype == "brushed":
        mp = _n(nt, "ShaderNodeMapping", (-600, -600))
        mp.inputs["Scale"].default_value = (40.0, 40.0, 0.6)
        nt.links.new(tc.outputs["Object"], mp.inputs[0])
        nz = _n(nt, "ShaderNodeTexNoise", (-400, -600))
        nz.inputs["Scale"].default_value = bscale
        nt.links.new(mp.outputs[0], nz.inputs["Vector"])
        h = nz.outputs["Fac"]
    elif btype == "checker":
        w1 = _n(nt, "ShaderNodeTexWave", (-400, -600), wave_type="BANDS", bands_direction="DIAGONAL", wave_profile="TRI")
        w1.inputs["Scale"].default_value = bscale
        nt.links.new(tc.outputs["Object"], w1.inputs["Vector"])
        mp2 = _n(nt, "ShaderNodeMapping", (-600, -800))
        mp2.inputs["Scale"].default_value = (-1.0, 1.0, 1.0)
        nt.links.new(tc.outputs["Object"], mp2.inputs[0])
        w2 = _n(nt, "ShaderNodeTexWave", (-400, -800), wave_type="BANDS", bands_direction="DIAGONAL", wave_profile="TRI")
        w2.inputs["Scale"].default_value = bscale
        nt.links.new(mp2.outputs[0], w2.inputs["Vector"])
        h = _math(nt, "MINIMUM", w1.outputs["Fac"], w2.outputs["Fac"])
    elif btype == "grain":
        mp3 = _n(nt, "ShaderNodeMapping", (-600, -600))
        mp3.inputs["Scale"].default_value = (30.0, 30.0, 1.0)
        nt.links.new(tc.outputs["Object"], mp3.inputs[0])
        nz3 = _n(nt, "ShaderNodeTexNoise", (-400, -600))
        nz3.inputs["Scale"].default_value = bscale
        nt.links.new(mp3.outputs[0], nz3.inputs["Vector"])
        h = nz3.outputs["Fac"]
    elif btype == "engrave":
        vn = _n(nt, "ShaderNodeTexVoronoi", (-400, -600), feature="DISTANCE_TO_EDGE")
        vn.inputs["Scale"].default_value = bscale
        dist = _n(nt, "ShaderNodeTexNoise", (-600, -600))
        dist.inputs["Scale"].default_value = 60.0
        nt.links.new(tc.outputs["Object"], dist.inputs["Vector"])
        vs = _n(nt, "ShaderNodeVectorMath", (-450, -750), operation="SCALE")
        vs.inputs["Scale"].default_value = 0.004
        nt.links.new(dist.outputs["Color"], vs.inputs[0])
        va = _n(nt, "ShaderNodeVectorMath", (-420, -700), operation="ADD")
        nt.links.new(tc.outputs["Object"], va.inputs[0]); nt.links.new(vs.outputs[0], va.inputs[1])
        nt.links.new(va.outputs[0], vn.inputs["Vector"])
        h = _math(nt, "MINIMUM", _math(nt, "MULTIPLY", vn.outputs["Distance"], 25.0), 1.0)
    else:
        h = fine
    bump = _n(nt, "ShaderNodeBump", (900, -500))
    bump.inputs["Strength"].default_value = bstr
    bump.inputs["Distance"].default_value = 0.0008
    nt.links.new(h, bump.inputs["Height"])
    nt.links.new(bump.outputs[0], bsdf.inputs["Normal"])
    nt.links.new(col_out.outputs[0], bsdf.inputs["Base Color"])
    nt.links.new(r_out.outputs[0], bsdf.inputs["Roughness"])
    nt.links.new(m_out.outputs[0], bsdf.inputs["Metallic"])
    return m

def _mask_material(name="__MASK__", radius=0.0006):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = _n(nt, "ShaderNodeOutputMaterial", (800, 0))
    em = _n(nt, "ShaderNodeEmission", (600, 0))
    nt.links.new(em.outputs[0], out.inputs[0])
    bev = _n(nt, "ShaderNodeBevel", (0, 0), samples=8)
    bev.inputs["Radius"].default_value = radius
    geo = _n(nt, "ShaderNodeNewGeometry", (0, 200))
    dot = _n(nt, "ShaderNodeVectorMath", (200, 100), operation="DOT_PRODUCT")
    nt.links.new(geo.outputs["True Normal"], bev.inputs["Normal"])
    nt.links.new(bev.outputs[0], dot.inputs[0]); nt.links.new(geo.outputs["True Normal"], dot.inputs[1])
    e = _math(nt, "MULTIPLY", _math(nt, "SUBTRACT", 1.0, dot.outputs["Value"]), 9.0, (350, 100), clamp=True)
    ao = _n(nt, "ShaderNodeAmbientOcclusion", (200, -150), samples=12, only_local=True)
    ao.inputs["Distance"].default_value = 0.008
    cc = _n(nt, "ShaderNodeCombineColor", (450, 0))
    nt.links.new(e, cc.inputs[0]); nt.links.new(ao.outputs["AO"], cc.inputs[1])
    nt.links.new(cc.outputs[0], em.inputs[0])
    return m

def _setup_cycles(samples):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.samples = samples
    sc.cycles.use_denoising = False
    sc.render.bake.margin = 6
    sc.render.bake.use_clear = True

def _select_only(ob):
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob

def unwrap(ob, margin=0.004):
    _select_only(ob)
    if not ob.data.uv_layers:
        ob.data.uv_layers.new(name="UVMap")
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(55), island_margin=margin, area_weight=0.0, scale_to_bounds=False)
    bpy.ops.object.mode_set(mode='OBJECT')

def _img(name, size, color):
    im = bpy.data.images.get(name)
    if im:
        bpy.data.images.remove(im)
    im = bpy.data.images.new(name, size, size, alpha=False, float_buffer=False)
    im.colorspace_settings.name = 'sRGB' if color else 'Non-Color'
    return im

def _bake_emit_into(ob, img, out_node_name):
    """Route OUT_* of every material into an emission and bake into img."""
    saved = []
    for m in ob.data.materials:
        nt = m.node_tree
        out = next(n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL')
        old = out.inputs[0].links[0].from_socket
        em = nt.nodes.new("ShaderNodeEmission")
        nt.links.new(nt.nodes[out_node_name].outputs[0], em.inputs[0])
        nt.links.new(em.outputs[0], out.inputs[0])
        t = nt.nodes.new("ShaderNodeTexImage"); t.image = img
        nt.nodes.active = t
        saved.append((nt, out, old, em, t))
    bpy.ops.object.bake(type='EMIT')
    for nt, out, old, em, t in saved:
        nt.links.new(old, out.inputs[0])
        nt.nodes.remove(em); nt.nodes.remove(t)

def bake_object(ob, looks, size, outdir, prefix):
    """looks: {material name: look name}. Replaces ob's materials with one baked PBR material."""
    _setup_cycles(8)
    unwrap(ob)
    _select_only(ob)
    # pass 1: edge + AO mask
    mask = _img(prefix + "_mask", size, False)
    mm = _mask_material()
    orig = list(ob.data.materials)
    for i in range(len(ob.data.materials)):
        ob.data.materials[i] = mm
    t = mm.node_tree.nodes.new("ShaderNodeTexImage"); t.image = mask; mm.node_tree.nodes.active = t
    bpy.ops.object.bake(type='EMIT')
    mm.node_tree.nodes.remove(t)
    # pass 2: looks, each material its own copy
    for i, m in enumerate(orig):
        lm = m.copy()
        build_look(lm, looks.get(m.name, "parkerized"), mask)
        ob.data.materials[i] = lm
    _setup_cycles(1)
    imgs = {}
    for ch, nm, color in (("col", "OUT_COL", True), ("rough", "OUT_R", False), ("metal", "OUT_M", False)):
        im = _img(prefix + "_" + ch, size, color)
        _bake_emit_into(ob, im, nm)
        imgs[ch] = im
    nrm = _img(prefix + "_normal", size, False)
    for m in ob.data.materials:
        tt = m.node_tree.nodes.new("ShaderNodeTexImage"); tt.image = nrm; m.node_tree.nodes.active = tt
    bpy.context.scene.cycles.samples = 4
    bpy.ops.object.bake(type='NORMAL', normal_space='TANGENT')
    # combine metallic/roughness into one glTF texture (G = rough, B = metal)
    px = np.empty(size * size * 4, dtype=np.float32)
    imgs["rough"].pixels.foreach_get(px); rough = px.reshape(-1, 4)[:, 0].copy()
    imgs["metal"].pixels.foreach_get(px); metal = px.reshape(-1, 4)[:, 0].copy()
    mr = _img(prefix + "_mr", size, False)
    arr = np.ones((size * size, 4), dtype=np.float32)
    arr[:, 1] = rough; arr[:, 2] = metal
    mr.pixels.foreach_set(arr.ravel())
    os.makedirs(outdir, exist_ok=True)
    final = {"col": imgs["col"], "mr": mr, "normal": nrm}
    for k, im in final.items():
        im.filepath_raw = os.path.join(outdir, "%s_%s.png" % (prefix, k))
        im.file_format = 'PNG'
        im.save()
    # final single material
    fm = bpy.data.materials.new(prefix + "_PBR")
    fm.use_nodes = True
    nt = fm.node_tree
    b = nt.nodes["Principled BSDF"]
    tc = nt.nodes.new("ShaderNodeTexImage"); tc.image = final["col"]
    nt.links.new(tc.outputs[0], b.inputs["Base Color"])
    tm = nt.nodes.new("ShaderNodeTexImage"); tm.image = final["mr"]
    sp = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(tm.outputs[0], sp.inputs[0])
    nt.links.new(sp.outputs[1], b.inputs["Roughness"]); nt.links.new(sp.outputs[2], b.inputs["Metallic"])
    tn = nt.nodes.new("ShaderNodeTexImage"); tn.image = final["normal"]
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tn.outputs[0], nm.inputs["Color"]); nt.links.new(nm.outputs[0], b.inputs["Normal"])
    ob.data.materials.clear()
    ob.data.materials.append(fm)
    for p in ob.data.polygons:
        p.material_index = 0
    for im in (imgs["rough"], imgs["metal"], mask):
        bpy.data.images.remove(im)
    return fm
