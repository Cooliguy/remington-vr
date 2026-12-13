# Bowie-style combat knife + hard sheath. Run after mk.py.
# Knife space (= Godot): origin = centre of the grip, blade towards -Z, edge down (-Y), spine up (+Y).
# The sheath shares the knife's space, so a sheathed knife has the same transform as its sheath.
import math

def build_knife(coll_name="CombatKnife"):
    C = reset_collection(coll_name)
    BLADE = mat("Knife_BlackCoat", (0.022, 0.022, 0.025), 0.55, 0.36)
    EDGE = mat("Knife_Edge", (0.45, 0.46, 0.47), 1.0, 0.22)
    STEEL = mat("Knife_Steel", (0.03, 0.03, 0.032), 0.8, 0.4)
    OLIVE = mat("Knife_Olive", (0.13, 0.15, 0.075), 0.0, 0.85)
    WRAP = mat("Knife_Wrap", (0.012, 0.012, 0.012), 0.0, 0.7)
    POLY = mat("Knife_Polymer", (0.014, 0.014, 0.015), 0.0, 0.55)
    STRAP = mat("Knife_Strap", (0.11, 0.125, 0.07), 0.0, 0.9)
    DARK = mat("Knife_Recess", (0.004, 0.004, 0.004), 0.0, 0.9)
    kp = []

    Z0, ZT = -0.058, -0.245            # blade base, tip
    def top(z):
        if z > -0.175:
            return 0.016
        t = (-0.175 - z) / (ZT * -1 - 0.175)
        return 0.016 - 0.0145 * (t ** 0.8)
    def bot(z):
        if z > -0.165:
            return -0.022
        t = min(1.0, (-0.165 - z) / (-0.165 - ZT))
        return -0.022 + 0.0235 * (t ** 1.7)
    secs, edge_secs = [], []
    N = 44
    for i in range(N + 1):
        u = i / N
        z = Z0 + (ZT + 0.0015 - Z0) * u
        tp, bt = top(z), bot(z)
        th = 0.0056 * (1.0 - 0.6 * u)
        sharp = min(1.0, max(0.0, (Z0 - 0.012 - z) / 0.012))   # ricasso stays flat
        ef = 1.0 - 0.9 * sharp
        yg = bt + (tp - bt) * (0.55 * sharp)
        secs.append([(th * ef / 2, bt, z), (th / 2, yg, z), (th / 2, tp, z), (-th / 2, tp, z), (-th / 2, yg, z), (-th * ef / 2, bt, z)])
    kp.append(finish(loft("blade", secs, BLADE, C), 0.0))
    # bright honed edge strip (just along the cutting edge)
    es = []
    for i in range(N + 1):
        u = i / N
        z = Z0 - 0.014 + (ZT + 0.002 - (Z0 - 0.014)) * u
        bt = bot(z)
        th = 0.0056 * (1.0 - 0.6 * (z - Z0) / (ZT - Z0))
        w = th * 0.1 + 0.0003
        es.append([(w, bt - 0.0002, z), (w * 2.6, bt + 0.0022, z), (-w * 2.6, bt + 0.0022, z), (-w, bt - 0.0002, z)])
    kp.append(finish(loft("edge", es, EDGE, C), 0.0))
    # fuller groove (both sides)
    for s in (-1, 1):
        kp.append(box("fuller", (0.0007, 0.0034, 0.085), (s * 0.0025, 0.0068, -0.125), DARK, C))
    # sawtooth spine
    for k in range(9):
        z0 = -0.07 - k * 0.0095
        kp.append(finish(extrude("tooth", [(z0, top(z0) - 0.001), (z0 - 0.0075, top(z0) - 0.001), (z0 - 0.0062, top(z0) + 0.0066)],
                                 -0.0024, 0.0024, BLADE, C), 0.0002))
    # crossguard + blade collar
    # crossguard: lofted top to bottom, rounded quillon ends, lower quillon sweeps forward
    gsec = []
    NG = 18
    for i in range(NG + 1):
        u = i / NG
        y = 0.032 - 0.077 * u
        endk = min(1.0, min(u, 1 - u) / 0.12)
        endk = 0.55 + 0.45 * math.sqrt(endk)
        fw = -0.006 * max(0.0, (u - 0.62) / 0.38) ** 1.6
        gsec.append([(x, y, z) for x, _, z in [(p[0], 0, p[2]) for p in
                     hsec(0, -0.0538 + fw, 0.0078 * endk, 0.0042 * endk, 0.0042 * endk, y, 20, 0.5)]])
    kp.append(finish(loft("guard", gsec, STEEL, C), 0.0))
    kp.append(finish(box("collar", (0.009, 0.042, 0.006), (0, -0.003, -0.0605), STEEL, C), 0.001))
    # handle core (olive) with a slight swell
    hs = []
    for i in range(13):
        u = i / 12
        z = -0.05 + 0.108 * u
        rx = 0.0122 + 0.0016 * math.sin(math.pi * u)
        ry = 0.0152 + 0.0022 * math.sin(math.pi * u)
        hs.append([(math.cos(a) * rx, math.sin(a) * ry - 0.002, z) for a in [2 * math.pi * k / 20 for k in range(20)]])
    kp.append(finish(loft("handle", hs, OLIVE, C), 0.0))
    # cross-wrap: two opposite sets of helical cords -> diamond pattern
    for d in (1, -1):
        for k in range(4):
            secs = []
            for i in range(41):
                u = i / 40
                z = -0.047 + 0.1 * u
                a = 2 * math.pi * k / 4 + d * 2 * math.pi * 1.25 * u
                rx = (0.0122 + 0.0016 * math.sin(math.pi * u)) * 1.04
                ry = (0.0152 + 0.0022 * math.sin(math.pi * u)) * 1.04
                cx, cy = math.cos(a) * rx, math.sin(a) * ry - 0.002
                nx, ny = math.cos(a), math.sin(a)
                w = 0.0019
                secs.append([(cx - nx * 0.0012, cy - ny * 0.0012, z - w), (cx + nx * 0.0009, cy + ny * 0.0009, z - w * 0.6),
                             (cx + nx * 0.0009, cy + ny * 0.0009, z + w * 0.6), (cx - nx * 0.0012, cy - ny * 0.0012, z + w)])
            kp.append(finish(loft("wrap", secs, WRAP, C), 0.0))
    for z in (-0.028, 0.03):
        kp.append(finish(cyl_x("screw", 0.0034, -0.0148, 0.0148, -0.002, z, STEEL, C, 12), 0.0004))
    # pommel with lanyard hole
    ps = []
    prof = [(0.056, 1.04), (0.062, 1.08), (0.078, 1.0), (0.086, 0.82), (0.088, 0.6)]
    for z, k in prof:
        ps.append([(math.cos(a) * 0.0122 * k, math.sin(a) * 0.0152 * k - 0.002, z) for a in [2 * math.pi * j / 20 for j in range(20)]])
    kp.append(finish(loft("pommel", ps, POLY, C), 0.0))
    kp.append(cyl_x("lanyard", 0.0032, -0.0135, 0.0135, -0.002, 0.075, DARK, C, 12))
    knife = join("Knife", kp, C)
    set_origin(knife, (0, 0, 0))

    # ---------------------------------------------------------------- sheath
    sp = []
    ss = []
    M = 30
    for i in range(M + 1):
        u = i / M
        z = -0.046 + (-0.262 + 0.046) * u
        bz = max(z, ZT + 0.004)
        tp = (top(bz) if z < Z0 else 0.016) + 0.011
        bt = (bot(bz) if z < Z0 else -0.022) - 0.0075
        if u > 0.93:
            f = (u - 0.93) / 0.07
            tp, bt = tp - (tp - (tp + bt) / 2) * f * 0.85, bt + ((tp + bt) / 2 - bt) * f * 0.85
        rx = 0.0105 * (1.0 - 0.25 * u)
        cy = (tp + bt) / 2
        hy = (tp - bt) / 2
        sec = []
        for j in range(16):
            a = 2 * math.pi * j / 16
            ca, sa = math.cos(a), math.sin(a)
            # rounded-rectangle-ish section
            sec.append((rx * (abs(ca) ** 0.6) * (1 if ca >= 0 else -1), cy + hy * (abs(sa) ** 0.35) * (1 if sa >= 0 else -1), z))
        ss.append(sec)
    sp.append(finish(loft("sheath_body", ss, POLY, C), 0.0))
    ms = [rsec(0, -0.0015, 0.0128, 0.0318, z, 24, 0.3) for z in (-0.0442, -0.046)]
    ms += [rsec(0, -0.0015, 0.0135, 0.0325, z, 24, 0.3) for z in (-0.048, -0.06)]
    ms += [rsec(0, -0.0015, 0.0122, 0.031, -0.066, 24, 0.3)]
    sp.append(finish(loft("sheath_mouth", ms, POLY, C), 0.0))
    sp.append(finish(rivet_ring := box("sheath_strap", (0.028, 0.016, 0.0035), (0, 0.022, -0.052), STRAP, C), 0.0012))
    sp.append(cyl_x("snap", 0.0045, 0.0139, 0.0156, 0.022, -0.052, STEEL, C, 14))
    for s in (-1, 1):
        for k in range(3):
            sp.append(box("sheath_slot", (0.0012, 0.0045, 0.03), (s * 0.0098 * (1 - 0.15 * k), -0.002, -0.1 - k * 0.045), DARK, C))
    sp.append(finish(box("belt_clip", (0.004, 0.034, 0.07), (-0.0125, 0.0, -0.09), POLY, C), 0.0012))
    sheath = join("Sheath", sp, C)
    set_origin(sheath, (0, 0, 0))
    return C, {"Knife": knife, "Sheath": sheath}
