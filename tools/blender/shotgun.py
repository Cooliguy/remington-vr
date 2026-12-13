# Side-by-side 12 ga double barrel (references: figured walnut, colour case-hardened boxlock, blued
# barrels, splinter forend, top lever, double triggers). Gun space: muzzle -Z, up +Y.
# Parts: Stock (origin 0), Barrels (origin = hinge pin, breaks open about +X), TopLever (origin =
# lever pivot, swings about +Y), Shell12 / Shell12Spent (centred, crimp towards -Z).
HINGE = (0.0, -0.022, -0.058)
BORE_X = 0.0108
BARREL_LEN = 0.66

def build_shotgun(coll_name="DoubleBarrel"):
    C = reset_collection(coll_name)
    WAL = mat("SG_Walnut", (0.24, 0.1, 0.045), 0.0, 0.45)
    WALC = mat("SG_WalnutCheck", (0.2, 0.085, 0.04), 0.0, 0.6)
    CASE = mat("SG_CaseHard", (0.3, 0.28, 0.3), 0.9, 0.3)
    BLUE = mat("SG_Blued", (0.02, 0.025, 0.04), 0.9, 0.22)
    DARK = mat("SG_Recess", (0.005, 0.005, 0.005), 0.0, 0.9)
    BRASS = mat("SG_Brass", (0.8, 0.6, 0.25), 1.0, 0.3)
    HULL = mat("SG_Hull", (0.55, 0.04, 0.03), 0.0, 0.45)
    hx, hy, hz = HINGE

    # ---------------- stock: receiver + stock + guard + triggers (gun space, origin 0)
    sp = []
    # action body (case hardened): boxy with rounded bottom, standing breech up to the rib
    sp.append(finish(extrude("action", [(0.0, 0.013), (0.0, -0.036), (0.012, -0.044), (0.07, -0.044), (0.095, -0.03),
                                        (0.095, 0.002), (0.05, 0.012), (0.012, 0.016)], -0.0215, 0.0215, CASE, C), 0.002, 3))
    # action bar under the barrels (the barrels' lumps sit on it), ending at the hinge knuckle
    sp.append(finish(extrude("bar", [(hz - 0.012, -0.03), (hz - 0.004, -0.04), (0.0, -0.044), (0.0, -0.016), (hz, -0.014)], -0.019, 0.019, CASE, C), 0.0015, 3))
    sp.append(finish(cyl_x("knuckle", 0.012, -0.019, 0.019, hy, hz, CASE, C, 20), 0.001))
    # fences: domed shoulders around each barrel's breech
    for s in (-1, 1):
        sp.append(finish(lathe("fence", [(0.0, 0.0), (0.0, 0.013), (0.006, 0.013), (0.012, 0.009), (0.015, 0.0)], CASE, C, 18, cx=s * BORE_X, cy=0.0), 0.0))
    # top tang + safety slide
    sp.append(finish(box("tang", (0.016, 0.005, 0.034), (0, 0.0075, 0.108), CASE, C), 0.0012))
    sp.append(finish(box("safety", (0.008, 0.004, 0.01), (0, 0.011, 0.104), BLUE, C), 0.0008))
    # trigger guard (blued) + two triggers
    gp = []
    for i in range(14):
        a = math.pi * i / 13
        gp.append((0.084 - 0.03 * math.cos(a), -0.044 - 0.02 * max(0.0, math.sin(a)) ** 0.8))
    inner = [(z, y + 0.006) for z, y in reversed(gp[1:-1])]
    guard = extrude("guard", gp + [(0.15, -0.046), (0.15, -0.042)] + [(0.11, -0.044)] + inner + [(0.06, -0.044)], -0.004, 0.004, BLUE, C)
    sp.append(finish(guard, 0.0008))
    for z0 in (0.072, 0.093):
        sp.append(finish(extrude("trigger", [(z0, -0.042), (z0 + 0.005, -0.042), (z0 + 0.007, -0.06), (z0 + 0.004, -0.068), (z0 + 0.001, -0.066), (z0 + 0.002, -0.052)], -0.0025, 0.0025, CASE, C), 0.0006))
    sp.append(finish(box("trig_slot", (0.01, 0.003, 0.03), (0, -0.0445, 0.084), DARK, C), 0.0))
    # stock: straight English grip, comb, deep heel to toe
    TOP = [(0.09, 0.004), (0.12, -0.002), (0.17, -0.018), (0.21, -0.026), (0.45, -0.05)]
    BOT = [(0.09, -0.036), (0.15, -0.044), (0.2, -0.056), (0.27, -0.085), (0.45, -0.168)]
    WID = [(0.09, 0.0205), (0.13, 0.016), (0.2, 0.019), (0.45, 0.021)]
    secs = []
    for i in range(31):
        z = 0.09 + (0.45 - 0.09) * i / 30
        tp, bt = interp(TOP, z), interp(BOT, z)
        secs.append(rsec(0, (tp + bt) / 2, interp(WID, z), (tp - bt) / 2, z, 24, 0.5))
    sp.append(finish(loft("stock", secs, WAL, C), 0.0))
    # checkered wrist panels
    for s in (-1, 1):
        cs = []
        for i in range(6):
            z = 0.1 + 0.07 * i / 5
            tp, bt = interp(TOP, z), interp(BOT, z)
            hw = interp(WID, z) + 0.0006
            cs.append([(s * hw * 0.98, (tp + bt) / 2 + (tp - bt) * 0.42 * k / 4, z) for k in (-4, -2, 0, 2, 4)])
        # thin slabs lying on the wrist sides
        sp.append(finish(box("wrist_check", (0.0012, 0.02, 0.06), (s * 0.0165, -0.022, 0.135), WALC, C), 0.0))
    sp.append(finish(extrude("buttplate", [(0.449, -0.049), (0.455, -0.049), (0.455, -0.169), (0.449, -0.168)], -0.0205, 0.0205, BLUE, C), 0.001))
    stock = join("Stock", sp, C)

    # ---------------- barrels (+ rib, lumps, extractor, forend): built in gun space, origin -> hinge
    bp = []
    for s in (-1, 1):
        prof = [(0.0, 0.0093), (0.0, 0.0118), (-0.05, 0.0118), (-0.12, 0.0112), (-BARREL_LEN + 0.02, 0.0104),
                (-BARREL_LEN + 0.004, 0.0106), (-BARREL_LEN, 0.0103), (-BARREL_LEN, 0.0093), (-BARREL_LEN + 0.004, 0.0093)]
        bp.append(finish(lathe("tube", prof, BLUE, C, 28, cx=s * BORE_X, cy=0.0, caps=False), 0.0))
        bp.append(lathe("bore", [(-BARREL_LEN + 0.004, 0.0093), (-0.004, 0.0093)], DARK, C, 20, cx=s * BORE_X, cy=0.0, caps=False))
    bp.append(finish(box("rib_top", (0.009, 0.006, BARREL_LEN - 0.01), (0, 0.0105, -BARREL_LEN / 2), BLUE, C), 0.0008))
    bp.append(finish(box("rib_bot", (0.01, 0.006, BARREL_LEN - 0.32), (0, -0.0105, -0.16 - (BARREL_LEN - 0.32) / 2), BLUE, C), 0.0008))
    bp.append(cyl_z("bead", 0.0018, -BARREL_LEN + 0.012, -BARREL_LEN + 0.016, 0.0, 0.0145, BRASS, C, 10))
    bp.append(finish(extrude("lumps", [(hz + 0.01, -0.012), (-0.002, -0.012), (-0.002, -0.026), (hz + 0.02, -0.03), (hz + 0.012, -0.022)], -0.012, 0.012, BLUE, C), 0.001))
    bp.append(finish(extrude("extractor", [(-0.0005, 0.0115), (-0.0005, 0.004), (-0.004, 0.004), (-0.004, 0.0115)], -0.005, 0.005, CASE, C), 0.0004))
    # splinter forend + its iron
    fs = []
    for i in range(13):
        z = -0.075 - 0.215 * i / 12
        hw = 0.0175 - 0.004 * (i / 12) ** 2
        fs.append(rsec(0, -0.024 + 0.0035 * (i / 12), hw, 0.0105, z, 22, 0.55))
    bp.append(finish(loft("forend", fs, WAL, C), 0.0))
    for s in (-1, 1):
        bp.append(finish(box("forend_check", (0.001, 0.014, 0.11), (s * 0.0172, -0.025, -0.17), WALC, C), 0.0))
    bp.append(finish(box("forend_iron", (0.026, 0.004, 0.04), (0, -0.0355, -0.09), CASE, C), 0.0012))
    barrels = join("Barrels", bp, C)
    set_origin(barrels, HINGE)

    # ---------------- top lever: pivot on the tang, swings right (about +Y) to open
    lp = [finish(box("lever_hub", (0.013, 0.005, 0.013), (0, 0, 0), CASE, C), 0.002)]
    lp.append(finish(extrude("lever_arm", [(0.0, 0.003), (0.0, -0.003), (0.045, -0.002), (0.05, 0.0), (0.045, 0.004)], -0.006, 0.006, CASE, C), 0.0008))
    lp.append(finish(box("lever_thumb", (0.013, 0.004, 0.012), (0.004, 0.002, 0.044), CASE, C), 0.0008))
    lever = join("TopLever", lp, C)
    lever.location = G(0, 0.017, 0.03)

    # ---------------- shells (centred, crimp end towards -Z)
    def shell(name, spent):
        sp2 = []
        L = 0.07
        z0, z1 = -L / 2, L / 2
        hull_end = z0 if not spent else z0 + 0.006
        sp2.append(finish(lathe("hull", [(hull_end, 0.0) if not spent else (hull_end, 0.0095), (hull_end, 0.0102), (z1 - 0.016, 0.0102)], HULL, C, 20, caps=not spent), 0.0))
        if not spent:
            sp2.append(lathe("crimp", [(z0 - 0.0005, 0.0), (z0 - 0.0005, 0.007), (z0, 0.0102)], HULL, C, 8))
        sp2.append(finish(lathe("head", [(z1 - 0.016, 0.0104), (z1 - 0.002, 0.0104), (z1 - 0.002, 0.0112), (z1, 0.0112), (z1, 0.0)], BRASS, C, 20), 0.0003))
        sp2.append(lathe("primer", [(z1 + 0.0002, 0.0), (z1 + 0.0002, 0.0028)], BRASS, C, 10))
        ob = join(name, sp2, C)
        return ob
    s1 = shell("Shell12", False)
    s2 = shell("Shell12Spent", True)
    return C, {"Stock": stock, "Barrels": barrels, "TopLever": lever, "Shell12": s1, "Shell12Spent": s2}
