# Side-by-side 12 ga boxlock double (references: figured walnut English stock, colour case-hardened
# action with fences, blued barrels with a sunken rib, splinter forend, top lever, double triggers).
# Gun space: muzzle -Z, up +Y.
# Parts: Stock (origin 0), Barrels (origin = hinge pin, breaks open about +X), TopLever (origin =
# lever pivot, swings about +Y), Shell12 / Shell12Spent (centred, crimp towards -Z).
#
# Construction rule: every part that touches another shares its cross-section (or is sunk into it),
# so nothing floats: the action and stock come from ONE profile table, the tangs / lever / safety /
# forend iron are lofted on the real surface, and the forend sits inside the hinge knuckle.
HINGE = (0.0, -0.022, -0.058)
BORE_X = 0.0108
BARREL_LEN = 0.66
KNUCKLE_R = 0.022
N_BODY = 36

def _osec(top, bot, hx, z, et, eb, n=N_BODY, cx=0.0):
    """Closed section: separate superellipse exponents for the upper and lower half."""
    ym = (top + bot) * 0.5
    ht, hb = top - ym, ym - bot
    out = []
    for j in range(n):
        a = 2 * math.pi * j / n
        c, s = math.cos(a), math.sin(a)
        if s >= 0:
            out.append((cx + hx * _se(c, et), ym + ht * _se(s, et), z))
        else:
            out.append((cx + hx * _se(c, eb), ym + hb * _se(s, eb), z))
    return out

def _sphere(name, center, radii, m, coll, segs=20, rings=12):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1.0)
    for v in bm.verts:
        v.co = G(center[0] + v.co.x * radii[0], center[1] + v.co.z * radii[1], center[2] + v.co.y * radii[2])
    return _obj(name, bm, m, coll)

def _sweep(name, path, widths, m, coll, n=12, e=0.6):
    """Sweep a rounded rectangle along a gun-space path. widths[i] = (half-width along X, half-thickness)."""
    secs = []
    for i, p in enumerate(path):
        a = Vector(path[max(i - 1, 0)])
        b = Vector(path[min(i + 1, len(path) - 1)])
        t = (b - a).normalized()
        u = Vector((1, 0, 0))
        v = t.cross(u).normalized()
        hw, ht = widths[i]
        sec = []
        for j in range(n):
            ang = 2 * math.pi * j / n
            q = Vector(p) + u * hw * _se(math.cos(ang), e) + v * ht * _se(math.sin(ang), e)
            sec.append((q.x, q.y, q.z))
        secs.append(sec)
    return loft(name, secs, m, coll)

# ---------------------------------------------------------------- one profile for action + stock
# z from the breech face (0) back to the butt (0.45)
A_END = 0.095
TOP = [(0.0, 0.0135), (0.012, 0.0135), (0.028, 0.0112), (0.06, 0.0098), (0.095, 0.0086), (0.115, 0.0035),
       (0.14, -0.003), (0.17, -0.011), (0.2, -0.019), (0.23, -0.0245), (0.45, -0.05)]
BOT = [(0.0, -0.044), (0.068, -0.044), (0.084, -0.0415), (0.095, -0.0385), (0.12, -0.0395), (0.15, -0.0435),
       (0.18, -0.051), (0.22, -0.065), (0.3, -0.098), (0.45, -0.163)]
HX = [(0.0, 0.0215), (0.095, 0.0215), (0.112, 0.0188), (0.135, 0.0162), (0.165, 0.0162), (0.21, 0.019),
      (0.3, 0.0208), (0.45, 0.0205)]
ET = [(0.0, 0.55), (0.02, 0.5), (0.04, 0.3), (0.095, 0.3), (0.125, 0.8), (0.17, 0.8), (0.24, 0.5), (0.45, 0.42)]
EB = [(0.0, 0.42), (0.095, 0.42), (0.125, 0.8), (0.17, 0.8), (0.24, 0.55), (0.45, 0.45)]

def body_sec(z, grow=0.0):
    return _osec(interp(TOP, z) + grow, interp(BOT, z) - grow, interp(HX, z) + grow, z, interp(ET, z), interp(EB, z))

def body_loft(name, z0, z1, steps, m, coll, caps=True):
    return loft(name, [body_sec(z0 + (z1 - z0) * i / steps) for i in range(steps + 1)], m, coll, caps)

def hug(name, z0, z1, steps, side, hx_fn, thick, m, coll, sink=0.0006, e=0.35, cx_fn=None):
    """Thin plate lofted ON the top (side=+1) or bottom (side=-1) surface of the body profile."""
    secs = []
    for i in range(steps + 1):
        z = z0 + (z1 - z0) * i / steps
        t = i / steps
        surf = interp(TOP, z) if side > 0 else interp(BOT, z)
        cy = surf + side * (thick - sink)
        cx = cx_fn(t) if cx_fn else 0.0
        secs.append(rsec(cx, cy, max(hx_fn(t), 0.0006), thick, z, 16, e))
    return loft(name, secs, m, coll)

def bar_top_bot(z):
    dz = z - HINGE[2]
    top, bot = -0.0125, -0.044
    if dz < 0:
        r = math.sqrt(max(KNUCKLE_R ** 2 - dz * dz, 0.0))
        top = min(top, HINGE[1] + r)
        bot = max(bot, HINGE[1] - r)
    return top, bot

def barrel_r(z):
    return interp([(-BARREL_LEN, 0.0109), (-BARREL_LEN + 0.02, 0.0110), (-0.12, 0.0113), (-0.05, 0.0118), (0.0, 0.0118)], z)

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

    # ================================================================ STOCK object (action + wood)
    sp = []
    # --- action bar ending in the rounded hinge knuckle (side profile = circle around the pin)
    zs = [hz - KNUCKLE_R + 0.0004 + (KNUCKLE_R - 0.0004) * (1 - math.cos(math.pi * 0.5 * i / 10)) for i in range(11)]
    zs += [hz + (0.0 - hz) * i / 6 for i in range(1, 7)]
    bar_secs = []
    for z in zs:
        t, b = bar_top_bot(z)
        bar_secs.append(_osec(t, b, 0.0205, z, 0.3, 0.42))
    sp.append(finish(loft("bar", bar_secs, CASE, C), 0.0))
    for s in (-1, 1):   # hinge pin heads
        sp.append(finish(cyl_x("hinge_pin", 0.0042, s * 0.0203, s * 0.0212, hy, hz, CASE, C, 18), 0.0003))
    # --- action body: breech face (z=0) back to the head of the stock, fences at the top front
    sp.append(finish(body_loft("action", 0.0, A_END, 12, CASE, C), 0.0006, 2, 50))
    for s in (-1, 1):
        sp.append(finish(_sphere("fence", (s * 0.0124, 0.0036, 0.0042), (0.0099, 0.0099, 0.0078), CASE, C), 0.0))
    # action side pins
    for s in (-1, 1):
        for zz, yy in ((0.03, -0.03), (0.062, -0.021)):
            sp.append(finish(cyl_x("pin", 0.0022, s * 0.0212, s * 0.0219, yy, zz, CASE, C, 12), 0.0002))
    # --- wood: three lofts sharing sections (head / checkered wrist / butt) + buttplate
    sp.append(finish(body_loft("stock_head", A_END, 0.112, 4, WAL, C, caps=False), 0.0))
    sp.append(finish(body_loft("stock_wrist", 0.112, 0.172, 10, WALC, C, caps=False), 0.0))
    sp.append(finish(body_loft("stock_butt", 0.172, 0.45, 26, WAL, C), 0.0))
    last = body_sec(0.45)
    bp = [[(x, y, 0.4495) for x, y, _ in last], [(x * 1.004, y, 0.4565) for x, y, _ in last]]
    sp.append(finish(loft("buttplate", bp, BLUE, C), 0.0008, 2, 30))
    # --- top strap (over the wood) + safety slide on it
    sp.append(finish(hug("top_tang", A_END - 0.012, 0.152, 14, +1,
                         lambda t: 0.0085 * (1 - t ** 3) + 0.0006, 0.0011, CASE, C), 0.0))
    zsaf = 0.108
    sp.append(finish(hug("safety", zsaf - 0.006, zsaf + 0.006, 4, +1, lambda t: 0.0034, 0.0024, BLUE, C, sink=0.0016, e=0.3), 0.0004))
    # --- trigger plate tang under the wrist
    sp.append(finish(hug("trigger_plate", 0.06, 0.2, 16, -1,
                         lambda t: 0.0068 * (1 - t ** 3) + 0.0006, 0.0011, CASE, C), 0.0))
    # --- trigger guard bow (swept), front sunk into the action, tail running along the plate
    gpath = []
    for i in range(25):
        a = math.pi * i / 24
        gpath.append((0.0, -0.0425 - 0.021 * math.sin(a) ** 0.9, 0.087 - 0.031 * math.cos(a)))
    for z in (0.124, 0.135, 0.148, 0.16):
        gpath.append((0.0, interp(BOT, z) - 0.0012, z))
    gw = [(0.0042, 0.0019)] * len(gpath)
    gw[-1] = (0.0022, 0.0012)
    sp.append(finish(_sweep("guard", gpath, gw, BLUE, C, 12, 0.55), 0.0))
    # --- two curved trigger blades hanging from the action
    for z0, L in ((0.074, 0.019), (0.094, 0.017)):
        tp, tw = [], []
        for i in range(9):
            s = i / 8
            tp.append((0.0, -0.041 - L * s, z0 + 0.007 * s * s - 0.002 * s))
            tw.append((0.0028, 0.0017 * (1 - 0.35 * s)))
        sp.append(finish(_sweep("trigger", tp, tw, CASE, C, 10, 0.5), 0.0))
    stock = join("Stock", sp, C)

    # ================================================================ BARRELS (origin -> hinge)
    bp_ = []
    zr = [-0.002, -0.05, -0.12, -0.3, -0.5, -BARREL_LEN + 0.02, -BARREL_LEN + 0.004]
    for s in (-1, 1):
        prof = [(0.0, 0.0093), (0.0, 0.0118)] + [(z, barrel_r(z)) for z in zr] + \
               [(-BARREL_LEN, barrel_r(-BARREL_LEN)), (-BARREL_LEN, 0.0093), (-BARREL_LEN + 0.004, 0.0093)]
        bp_.append(finish(lathe("tube", prof, BLUE, C, 32, cx=s * BORE_X, cy=0.0, caps=False), 0.0))
        bp_.append(lathe("bore", [(-BARREL_LEN + 0.004, 0.0093), (-0.004, 0.0093)], DARK, C, 20, cx=s * BORE_X, cy=0.0, caps=False))

    def rib_sec(z, up=1.0):
        r = barrel_r(z)
        top = math.sqrt(max(r * r - (BORE_X - 0.0055) ** 2, 0.0)) + 0.0003
        pts = [(-0.0055, top), (0.0, top - 0.0007), (0.0055, top), (0.0008, 0.0016), (-0.0008, 0.0016)]
        return [(x, y * up, z) for x, y in pts]
    zrib = [-0.007 - (BARREL_LEN - 0.012) * i / 16 for i in range(17)]
    bp_.append(finish(loft("rib_top", [rib_sec(z) for z in zrib], BLUE, C), 0.0003, 1, 60))
    bp_.append(finish(loft("extractor", [rib_sec(0.0), rib_sec(-0.007)], CASE, C), 0.0003, 1, 60))
    zrb = [-0.03 - (BARREL_LEN - 0.035) * i / 16 for i in range(17)]
    bp_.append(finish(loft("rib_bot", [list(reversed(rib_sec(z, -1.0))) for z in zrb], BLUE, C), 0.0003, 1, 60))
    tm = rib_sec(-BARREL_LEN + 0.01)[0][1]
    bp_.append(_sphere("bead", (0.0, tm + 0.0009, -BARREL_LEN + 0.01), (0.0017, 0.0017, 0.0017), BRASS, C, 12, 8))
    # lumps under the breech (inside the action bar when shut, show when open)
    bp_.append(finish(extrude("lumps", [(hz + 0.024, -0.009), (-0.003, -0.009), (-0.003, -0.026), (hz + 0.032, -0.03),
                                        (hz + 0.026, -0.02)], -0.009, 0.009, BLUE, C), 0.0008))

    # splinter forend: back end sunk into the knuckle, slim body, rounded tip; checkered middle
    def fe_sec(z, k=1.0):
        t = (z + 0.064) / (-0.29 + 0.064)
        hxf = (0.0186 - 0.003 * t * t) * k
        top = -0.0085
        bot = -0.0305 + 0.0045 * t
        bot = top - (top - bot) * k
        return _osec(top, bot, hxf, z, 0.4, 0.55, 28)
    fa = [fe_sec(-0.064 - 0.046 * i / 4) for i in range(5)]
    fb = [fe_sec(-0.11 - 0.122 * i / 8) for i in range(9)]
    tip = [(-0.282 - 0.008 * (1 - math.cos(math.pi * 0.5 * i / 4)), 1.0 - 0.45 * (i / 4) ** 2) for i in range(1, 5)]
    fc = [fe_sec(-0.232 - 0.05 * i / 5) for i in range(6)] + [fe_sec(z, k) for z, k in tip]
    bp_.append(finish(loft("forend_a", fa, WAL, C, caps=True), 0.0))
    bp_.append(finish(loft("forend_check", fb, WALC, C, caps=False), 0.0))
    bp_.append(finish(loft("forend_c", fc, WAL, C, caps=True), 0.0))
    # forend iron on the underside + latch button at the front
    fi = []
    for i in range(9):
        t = i / 8
        z = -0.062 - 0.05 * t
        bot = min(p[1] for p in fe_sec(z))
        fi.append(rsec(0.0, bot + 0.0007, 0.0105 - 0.004 * t * t, 0.0013, z, 16, 0.3))
    bp_.append(finish(loft("forend_iron", fi, CASE, C), 0.0004))
    zb = -0.245
    bb = min(p[1] for p in fe_sec(zb))
    bp_.append(finish(lathe("latch", [(zb - 0.004, 0.0), (zb - 0.004, 0.0032), (zb + 0.004, 0.0032), (zb + 0.004, 0.0)],
                            BLUE, C, 14, cx=0.0, cy=bb), 0.0003))
    barrels = join("Barrels", bp_, C)
    set_origin(barrels, HINGE)

    # ================================================================ TOP LEVER (pivot on the strap)
    piv_z = 0.036
    secs = []
    for i in range(15):
        t = i / 14
        z = 0.024 + 0.064 * t
        hw = interp([(0.0, 0.0035), (0.08, 0.0072), (0.28, 0.0072), (0.42, 0.0042), (0.62, 0.0042),
                     (0.78, 0.0072), (0.94, 0.0068), (1.0, 0.003)], t)
        cx = 0.0055 * max(0.0, (t - 0.35) / 0.65) ** 1.4
        secs.append(rsec(cx, interp(TOP, z) + 0.0012, hw, 0.0017, z, 18, 0.45))
    lever = join("TopLever", [finish(loft("lever", secs, CASE, C), 0.0003)], C)
    set_origin(lever, (0.0, interp(TOP, piv_z) + 0.0012, piv_z))

    # ================================================================ shells (centred, crimp towards -Z)
    def shell(name, spent):
        sp2 = []
        L = 0.07
        z0, z1 = -L / 2, L / 2
        if spent:
            sp2.append(finish(lathe("hull", [(z0 + 0.004, 0.0094), (z0 + 0.004, 0.0102), (z1 - 0.016, 0.0102)], HULL, C, 24, caps=False), 0.0))
            sp2.append(lathe("hull_in", [(z1 - 0.016, 0.0094), (z0 + 0.004, 0.0094)], DARK, C, 16, caps=False))
        else:
            sp2.append(finish(lathe("hull", [(z0 + 0.0008, 0.0099), (z0 + 0.002, 0.0102), (z1 - 0.016, 0.0102)], HULL, C, 24, caps=False), 0.0))
            sp2.append(lathe("crimp", [(z0 + 0.0008, 0.0099), (z0 + 0.0002, 0.0075), (z0 + 0.0016, 0.003), (z0 + 0.0022, 0.0)], HULL, C, 24,
                             radial=lambda i, a: 1.0 + 0.06 * math.cos(6 * a), caps=False))
        sp2.append(finish(lathe("head", [(z1 - 0.016, 0.0101), (z1 - 0.016, 0.0104), (z1 - 0.002, 0.0104), (z1 - 0.0016, 0.0112),
                                         (z1, 0.0112), (z1, 0.0)], BRASS, C, 24), 0.0002))
        sp2.append(lathe("primer", [(z1 + 0.0002, 0.0), (z1 + 0.0002, 0.0029)], BRASS, C, 12))
        return join(name, sp2, C)
    s1 = shell("Shell12", False)
    s2 = shell("Shell12Spent", True)
    return C, {"Stock": stock, "Barrels": barrels, "TopLever": lever, "Shell12": s1, "Shell12Spent": s2}
