
# ---- runner: build the double barrel in this Blender with the same procedural looks (no bake)
C, parts = build_shotgun("DoubleBarrel")
LK = {"SG_Walnut": "walnut", "SG_WalnutCheck": "walnut_check", "SG_CaseHard": "casehard", "SG_Blued": "blued",
      "SG_Recess": "recess", "SG_Brass": "brass", "SG_Hull": "hull_red"}
mask = bpy.data.images.get("SG_NoMask") or bpy.data.images.new("SG_NoMask", 8, 8)
mask.pixels = [0.0, 1.0, 0.0, 1.0] * 64
done = set()
for ob in parts.values():
    if not ob.data.uv_layers:
        ob.data.uv_layers.new(name="UVMap")
    for sl in ob.material_slots:
        m = sl.material
        if m and m.name in LK and m.name not in done:
            build_look(m, LK[m.name], mask)
            done.add(m.name)
parts["Shell12"].location = G(0.06, 0.0, 0.2)
parts["Shell12Spent"].location = G(0.09, 0.0, 0.2)
tris = sum(sum(len(p.vertices) - 2 for p in ob.data.polygons) for ob in parts.values())
result = {"objects": list(parts.keys()), "tris": tris, "materials": sorted(done)}
