# Spawn gun: compact sci-fi tool pistol. White polymer shell over a dark frame, emitter barrel with
# cooling rings, glowing side strips + emitter ring (separate "Glow" node so the game can make it
# emissive), a small angled screen on top. Gun space: muzzle -Z, up +Y, grip centre near origin.

def build_spawngun(coll_name="SpawnGun"):
    C = reset_collection(coll_name)
    WHITE = mat("SPG_White", (0.7, 0.72, 0.74), 0.0, 0.45)
    FRAME = mat("SPG_Frame", (0.03, 0.03, 0.032), 0.3, 0.5)
    GRIPM = mat("SPG_Grip", (0.03, 0.03, 0.031), 0.0, 0.7)
    METAL = mat("SPG_Metal", (0.05, 0.05, 0.055), 0.8, 0.35)
    GLOWM = mat("SPG_Glow", (0.2, 0.8, 1.0), 0.0, 0.3)
    parts = {}
    sp = []
    # ---- upper shell: one loft, nose tapers into the emitter, rear rounds off over the hand
    TOP = [(-0.135, 0.022), (-0.1, 0.03), (0.0, 0.031), (0.04, 0.028), (0.055, 0.02)]
    BOT = [(-0.135, 0.0), (-0.1, -0.006), (0.0, -0.006), (0.04, -0.004), (0.055, 0.004)]
    HXT = [(-0.135, 0.011), (-0.1, 0.0165), (0.0, 0.0175), (0.04, 0.016), (0.055, 0.009)]
    secs = []
    for i in range(25):
        z = -0.135 + 0.19 * i / 24
        secs.append(_osec(interp(TOP, z), interp(BOT, z), interp(HXT, z), z, 0.45, 0.35, 32))
    sp.append(finish(loft("shell", secs, WHITE, C), 0.0))
    # dark frame rail under the shell (the shell sits on it)
    fs = [rsec(0, -0.009, 0.0135, 0.006, z, 20, 0.35) for z in (-0.12, -0.1, 0.03, 0.045)]
    sp.append(finish(loft("frame", fs, FRAME, C), 0.0006))
    # ---- emitter barrel: stepped lathe + cooling rings, recessed glowing core
    prof = [(-0.13, 0.0), (-0.13, 0.0105), (-0.15, 0.0105), (-0.152, 0.0118), (-0.16, 0.0118), (-0.162, 0.0105),
            (-0.168, 0.0105), (-0.17, 0.0118), (-0.178, 0.0118), (-0.18, 0.0105), (-0.19, 0.0098), (-0.192, 0.0084),
            (-0.188, 0.0072), (-0.188, 0.0)]
    sp.append(finish(lathe("emitter", prof, METAL, C, 28, cy=0.012), 0.0003))
    # ---- grip: raked, finger swell, dark polymer
    gs = []
    for i in range(15):
        u = i / 14
        y = -0.004 - 0.098 * u
        cz = 0.012 + 0.03 * u
        nub = 0.0035 * math.exp(-((u - 0.5) / 0.12) ** 2)
        k = 1.0 if u < 0.88 else 1.0 - (u - 0.88) / 0.12 * 0.2
        gs.append(hsec(0, cz, 0.0135 * k, (0.016 + nub) * k, 0.018 * k, y, 24, 0.45))
    sp.append(finish(loft("grip", gs, GRIPM, C), 0.0))
    # ---- trigger guard (swept) + trigger
    tg = [(0.0, -0.011, -0.05), (0.0, -0.022, -0.05), (0.0, -0.031, -0.044), (0.0, -0.035, -0.032),
          (0.0, -0.035, -0.016), (0.0, -0.033, -0.004), (0.0, -0.026, 0.002), (0.0, -0.016, 0.004)]
    sp.append(finish(_sweep("guard", tg, [(0.005, 0.0022)] * len(tg), FRAME, C, 12, 0.45), 0.0))
    tp = [(0.0, -0.011 - 0.018 * s, -0.026 + 0.006 * s * s) for s in [i / 7 for i in range(8)]]
    sp.append(finish(_sweep("trigger", tp, [(0.0032, 0.0022 * (1 - 0.3 * i / 7)) for i in range(8)], METAL, C, 10, 0.5), 0.0))
    # ---- angled status screen on top (dark glass bezel)
    sp.append(finish(box("screen_bezel", (0.022, 0.004, 0.034), (0, 0.0325, -0.01), FRAME, C), 0.001))
    # ---- side vents
    for s in (-1, 1):
        for k in range(4):
            sp.append(box("vent", (0.002, 0.008, 0.0035), (s * 0.0172, 0.016, -0.085 + k * 0.007), FRAME, C))
    body = join("SpawnGun", sp, C)
    parts["SpawnGun"] = body
    # ---- glow: side strips (lofted ON the shell side), emitter core disc, screen face
    gl = []
    for s in (-1, 1):
        st = []
        for i in range(9):
            z = -0.06 + 0.09 * i / 8
            st.append(rsec(s * (interp(HXT, z) - 0.0002), 0.006, 0.0009, 0.0016, z, 12, 0.4))
        gl.append(finish(loft("strip", st, GLOWM, C), 0.0))
    gl.append(lathe("core", [(-0.1885, 0.0), (-0.1885, 0.0068)], GLOWM, C, 24, cy=0.012))
    gl.append(box("screen", (0.017, 0.001, 0.027), (0, 0.0347, -0.01), GLOWM, C))
    glow = join("Glow", gl, C)
    parts["Glow"] = glow
    return C, parts
