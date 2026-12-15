# Glock-style 9mm striker pistol. Gun space: muzzle -Z, bore at y = 0.
# Parts: Frame (polymer, origin 0), Slide (origin 0, racks along +Z), PMag (origin = top of the
# seated magazine, slides out along the grip rake), PMagRound (top round, same origin as PMag),
# Round9 / Round9Spent (centred, bullet towards -Z).
GRIP_RAKE = math.radians(21.0)
SLIDE_FRONT, SLIDE_REAR = -0.1, 0.082
MAG_TOP = (0.0, -0.013, 0.036)          # seated mag top centre (gun space)

def _grip_cz(y):
    # grip centre line leans back as it goes down
    return 0.043 + (-0.024 - y) * math.tan(GRIP_RAKE)

def build_pistol(coll_name="Pistol"):
    C = reset_collection(coll_name)
    POLY = mat("PST_Poly", (0.03, 0.03, 0.032), 0.0, 0.6)
    STIP = mat("PST_Stipple", (0.028, 0.028, 0.03), 0.0, 0.85)
    SLIDEM = mat("PST_Slide", (0.06, 0.06, 0.065), 0.85, 0.35)
    METAL = mat("PST_Metal", (0.2, 0.2, 0.21), 1.0, 0.3)
    DARK = mat("PST_Recess", (0.005, 0.005, 0.005), 0.0, 0.9)
    BRASS = mat("PST_Brass", (0.8, 0.6, 0.25), 1.0, 0.3)
    COPPER = mat("PST_Copper", (0.75, 0.4, 0.25), 1.0, 0.35)
    SIGHT = mat("PST_Sight", (0.9, 0.9, 0.85), 0.0, 0.5)

    # ============================================================ SLIDE
    sl = []
    def slide_sec(z):
        f = min(1.0, (z - SLIDE_FRONT) / 0.012)          # nose chamfer
        r = min(1.0, (SLIDE_REAR - z) / 0.006)           # rear chamfer
        k = 0.82 + 0.18 * min(f, r)
        top = 0.0195 - 0.003 * (1 - min(f, r))
        return _osec(top, -0.0085, 0.0124 * k, z, 0.22, 0.2, 28)
    zs = [SLIDE_FRONT + (SLIDE_REAR - SLIDE_FRONT) * i / 30 for i in range(31)]
    sl.append(finish(loft("slide", [slide_sec(z) for z in zs], SLIDEM, C), 0.0005, 2, 40))
    # rear + front cocking serrations (cut into the sides)
    for s in (-1, 1):
        for k in range(8):
            sl.append(box("serr", (0.0012, 0.02, 0.0018), (s * 0.0121, 0.006, 0.049 + k * 0.0036), DARK, C))
        for k in range(5):
            sl.append(box("serr_f", (0.0012, 0.016, 0.0018), (s * 0.0121, 0.007, -0.08 + k * 0.0036), DARK, C))
    # ejection port + the barrel hood showing through it
    sl.append(box("port", (0.0135, 0.0012, 0.03), (0.0015, 0.0192, 0.006), DARK, C))
    sl.append(finish(box("hood", (0.0115, 0.0016, 0.027), (0.0015, 0.0186, 0.006), METAL, C), 0.0003))
    # muzzle: barrel crown in the slide nose
    sl.append(finish(lathe("crown", [(SLIDE_FRONT - 0.0008, 0.0), (SLIDE_FRONT - 0.0008, 0.0058)], METAL, C, 20, cy=0.0), 0.0))
    sl.append(lathe("bore", [(SLIDE_FRONT - 0.0009, 0.0), (SLIDE_FRONT - 0.0009, 0.0046)], DARK, C, 16, cy=0.0))
    # sights: front post with a white dot, rear U-notch with dots
    sl.append(finish(box("front_sight", (0.0034, 0.0055, 0.0045), (0, 0.0215, -0.092), SLIDEM, C), 0.0004))
    sl.append(box("fs_dot", (0.0016, 0.0016, 0.0004), (0, 0.0225, -0.0942), SIGHT, C))
    for s in (-1, 1):
        sl.append(finish(box("rear_ear", (0.0042, 0.006, 0.006), (s * 0.0042, 0.0218, 0.074), SLIDEM, C), 0.0004))
        sl.append(box("rs_dot", (0.0014, 0.0014, 0.0004), (s * 0.0042, 0.0228, 0.0772), SIGHT, C))
    sl.append(finish(box("rear_base", (0.0126, 0.0022, 0.007), (0, 0.0195, 0.074), SLIDEM, C), 0.0003))
    slide = join("Slide", sl, C)

    # ============================================================ FRAME
    fr = []
    # dust cover + rail under the slide, blending into the trigger-guard / grip area
    def frame_sec(z):
        bot = interp([(-0.098, -0.0195), (-0.06, -0.022), (-0.035, -0.024), (0.0, -0.026), (0.03, -0.026), (0.06, -0.024), (0.079, -0.016)], z)
        return _osec(-0.0072, bot, interp([(-0.098, 0.0108), (-0.05, 0.0118), (0.079, 0.0118)], z), z, 0.3, 0.32, 26)
    fr.append(finish(loft("frame_top", [frame_sec(-0.098 + 0.177 * i / 22) for i in range(23)], POLY, C), 0.0))
    # accessory rail slots under the dust cover
    for k in range(3):
        fr.append(box("rail_slot", (0.016, 0.002, 0.0035), (0, -0.0215, -0.083 + k * 0.01), DARK, C))
    # beavertail over the web of the hand
    fr.append(finish(loft("beaver", [_osec(-0.009, -0.021 + 0.004 * t, 0.0105 - 0.002 * t, 0.079 + 0.011 * t, 0.5, 0.5, 26) for t in (0.0, 0.5, 1.0)], POLY, C), 0.0))
    # grip: raked, finger grooves up front, stippled side panels
    gs = []
    NG = 20
    for i in range(NG + 1):
        u = i / NG
        y = -0.022 - 0.103 * u
        groove = 0.0018 * max(0.0, math.sin(u * math.pi * 3.0 + 0.4)) if 0.12 < u < 0.88 else 0.0
        k = 1.0 if u < 0.92 else 1.0 - (u - 0.92) / 0.08 * 0.08
        gs.append(hsec(0, _grip_cz(y), 0.0146 * k, (0.0165 + groove) * k, 0.0175 * k, y, 30, 0.32))
    fr.append(finish(loft("grip", gs, POLY, C), 0.0))
    for s in (-1, 1):
        # stipple panel = a thin pad on the grip side (rotated loft along y)
        panel = []
        for i in range(9):
            u = 0.1 + 0.76 * i / 8
            y = -0.022 - 0.103 * u
            cz = _grip_cz(y)
            panel.append([(s * (0.0139 + 0.0011 * max(0.0, math.cos(a)) ** 0.5), y, cz + 0.0112 * math.sin(a))
                          for a in [2 * math.pi * j / 12 for j in range(12)]])
        fr.append(finish(loft("stipple", panel, STIP, C), 0.0))
    # mag well mouth at the bottom of the grip
    yb = -0.1255
    fr.append(box("well_mouth", (0.02, 0.001, 0.026), (0, yb + 0.0001, _grip_cz(yb)), DARK, C))
    # trigger guard (squared Glock shape, swept) + trigger with its safety blade
    tg = [(0.0, -0.0225, -0.047), (0.0, -0.034, -0.047), (0.0, -0.0425, -0.043), (0.0, -0.0462, -0.033),
          (0.0, -0.0468, -0.018), (0.0, -0.0465, -0.004), (0.0, -0.0445, 0.009), (0.0, -0.0405, 0.019), (0.0, -0.035, 0.027),
          (0.0, -0.031, 0.033)]
    fr.append(finish(_sweep("guard", tg, [(0.0058, 0.0029)] * len(tg), POLY, C, 12, 0.32), 0.0))
    tp = [(0.0, -0.022 - 0.017 * s, -0.012 + 0.0055 * s * s) for s in [i / 7 for i in range(8)]]
    fr.append(finish(_sweep("trigger", tp, [(0.0042, 0.0028 * (1 - 0.25 * i / 7)) for i in range(8)], POLY, C, 10, 0.4), 0.0))
    fr.append(box("trigger_safety", (0.0012, 0.009, 0.0022), (0, -0.032, -0.0105), DARK, C))
    # slide stop + takedown lever + mag catch
    fr.append(finish(box("slide_stop", (0.0016, 0.0032, 0.014), (-0.0126, -0.0085, 0.012), METAL, C), 0.0003))
    for s in (-1, 1):
        fr.append(finish(box("takedown", (0.0012, 0.0035, 0.006), (s * 0.0123, -0.0115, -0.022), METAL, C), 0.0003))
    fr.append(finish(box("mag_catch", (0.0018, 0.006, 0.006), (-0.0138, -0.03, 0.026), POLY, C), 0.0006))
    frame = join("Frame", fr, C)

    # ============================================================ MAGAZINE (origin at the seated top)
    mg = []
    ax = Vector((0.0, -math.cos(GRIP_RAKE), math.sin(GRIP_RAKE)))
    top = Vector(MAG_TOP)
    def mag_pts(d, hx, hz, e=0.25, n=24):
        c = top + ax * d
        # sections perpendicular to the mag axis: x across, "fore-aft" in the rake plane
        fa = Vector((0.0, math.sin(GRIP_RAKE), math.cos(GRIP_RAKE)))
        out = []
        for j in range(n):
            a = 2 * math.pi * j / n
            p = c + Vector((hx * _se(math.cos(a), e), 0, 0)) + fa * (hz * _se(math.sin(a), e))
            out.append((p.x, p.y, p.z))
        return out
    body = [mag_pts(d, 0.0108, 0.0148) for d in (0.0, 0.004, 0.05, 0.1, 0.112)]
    mg.append(finish(loft("pmag_body", body, METAL, C), 0.0004, 2, 40))
    mg.append(finish(loft("pmag_plate", [mag_pts(0.112, 0.0122, 0.0172, 0.3), mag_pts(0.119, 0.0124, 0.0175, 0.3), mag_pts(0.121, 0.0112, 0.0162, 0.3)], POLY, C), 0.0004))
    mg.append(box("pmag_window", (0.0004, 0.06, 0.004), (0.0109, -0.06, _grip_cz(-0.06) + 0.004), DARK, C))
    pmag = join("PMag", mg, C)
    set_origin(pmag, MAG_TOP)
    # top round in the feed lips
    def round9(name, spent, at=(0, 0, 0)):
        p = []
        x0, y0, z0 = at
        L = 0.029 if not spent else 0.019
        zc = z0 + (0.0 if spent else 0.005)
        p.append(finish(lathe("case", [(zc + 0.0095, 0.0), (zc + 0.0095, 0.0049), (zc + 0.0085, 0.0049), (zc + 0.0082, 0.0044),
                                       (zc - 0.0095, 0.0048)], BRASS, C, 18, cx=x0, cy=y0, caps=False), 0.0))
        if not spent:
            p.append(finish(lathe("bullet", [(zc - 0.0095, 0.0047), (zc - 0.012, 0.0046), (zc - 0.0165, 0.0032), (zc - 0.0185, 0.0)],
                                  COPPER, C, 18, cx=x0, cy=y0), 0.0))
        return join(name, p, C)
    tr = round9("PMagRound", False, (0.0, MAG_TOP[1] - 0.0045, MAG_TOP[2] - 0.006))
    set_origin(tr, MAG_TOP)
    r1 = round9("Round9", False)
    r2 = round9("Round9Spent", True)
    return C, {"Frame": frame, "Slide": slide, "PMag": pmag, "PMagRound": tr, "Round9": r1, "Round9Spent": r2}
