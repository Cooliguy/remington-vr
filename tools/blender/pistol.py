# M1911-style .45 ACP pistol (5" Government pattern), proportions from a side photo
# (216 mm overall, 18 deg grip angle). Gun space: muzzle -Z, bore at y = 0, +X = right side.
# Parts: Frame (origin 0), Slide (origin 0, racks along +Z), Hammer (origin = hammer pin, cocked
# pose; the game rotates it forward when it falls), PMag (origin = top of the seated magazine,
# slides out along the grip rake), PMagRound (top round, same origin as PMag),
# Round9 / Round9Spent (.45 ACP, centred, bullet towards -Z; node names kept for the game code).
GRIP_RAKE = math.radians(18.0)
T18 = math.tan(GRIP_RAKE)
SLIDE_FRONT, SLIDE_REAR = -0.128, 0.0605
SLIDE_TOP, SLIDE_BOT = 0.0125, -0.0125
MAG_TOP = (0.0, -0.017, 0.024)          # seated mag top centre (gun space)
HAMMER_PIN = (0.0, -0.0135, 0.066)

def _grip_front(y):
    return 0.011 + (-0.0545 - y) * T18

def _grip_back(y):
    return 0.0606 + (-0.0545 - y) * T18

def _rake_pt(c, along, across):
    """(z, y) point: `along` down the grip axis, `across` towards the back of the grip."""
    ax = (math.sin(GRIP_RAKE), -math.cos(GRIP_RAKE))
    pp = (math.cos(GRIP_RAKE), math.sin(GRIP_RAKE))
    return (c[0] + ax[0] * along + pp[0] * across, c[1] + ax[1] * along + pp[1] * across)

def build_pistol(coll_name="Pistol"):
    C = reset_collection(coll_name)
    STEEL = mat("PST_Steel", (0.02, 0.02, 0.022), 0.8, 0.4)
    BRIGHT = mat("PST_Bright", (0.55, 0.55, 0.56), 1.0, 0.25)
    DARK = mat("PST_Recess", (0.005, 0.005, 0.005), 0.0, 0.9)
    WOOD = mat("PST_Wood", (0.24, 0.085, 0.032), 0.0, 0.4)
    CHECK = mat("PST_Check", (0.2, 0.068, 0.026), 0.0, 0.6)
    BRASS = mat("PST_Brass", (0.8, 0.6, 0.25), 1.0, 0.3)
    COPPER = mat("PST_Copper", (0.75, 0.4, 0.25), 1.0, 0.35)

    # ============================================================ SLIDE
    sl = []
    def slide_bot(z):
        # full-depth nose (it wraps the recoil-spring tunnel), sweeping up to the frame line
        return interp([(SLIDE_FRONT, -0.0235), (-0.097, -0.0235), (-0.09, -0.0205), (-0.084, -0.016),
                       (-0.077, SLIDE_BOT), (SLIDE_REAR, SLIDE_BOT)], z)
    def slide_sec(z):
        f = min(1.0, (z - SLIDE_FRONT) / 0.004)
        r = min(1.0, (SLIDE_REAR - z) / 0.003)
        k = 0.93 + 0.07 * min(f, r)
        return _osec(SLIDE_TOP * (0.96 + 0.04 * min(f, r)), slide_bot(z), 0.0115 * k, z, 0.32, 0.14, 32)
    zs = sorted(set([SLIDE_FRONT, SLIDE_FRONT + 0.002, SLIDE_FRONT + 0.004]
                    + [-0.1 + i * 0.0035 for i in range(10)]
                    + [-0.065 + (SLIDE_REAR - 0.003 + 0.065) * i / 24 for i in range(25)]
                    + [SLIDE_REAR - 0.0015, SLIDE_REAR]))
    slide_body = finish(loft("slide", [slide_sec(z) for z in zs], STEEL, C), 0.0004, 2, 40)
    # ejection port: a real cut through the right side, so the chamber shows through it
    cutter = box("port_cutter", (0.022, 0.011, 0.031), (0.009, 0.004, -0.004), DARK, C)
    cutter.hide_render = True
    cutter.display_type = 'WIRE'
    bo = slide_body.modifiers.new("Port", "BOOLEAN")
    bo.operation = 'DIFFERENCE'
    bo.solver = 'EXACT'
    bo.object = cutter
    bo.material_mode = 'TRANSFER'
    slide_body.modifiers.move(len(slide_body.modifiers) - 1, 0)
    sl.append(slide_body)
    # rear cocking serrations, both sides
    for s in (-1, 1):
        for k in range(14):
            sl.append(box("serr", (0.0012, 0.0145, 0.0009), (s * 0.0113, -0.0018, 0.019 + k * 0.0022), DARK, C))
    # ejection port (right side) with the barrel hood showing through, extractor behind it
    # slide-stop notch on the left
    sl.append(box("stop_notch", (0.0012, 0.004, 0.006), (-0.0114, -0.0106, 0.011), DARK, C))
    # muzzle: barrel bushing, crown, bore; recoil spring plug under it
    sl.append(finish(lathe("bushing", [(SLIDE_FRONT + 0.001, 0.0088), (SLIDE_FRONT - 0.0012, 0.0088),
                                       (SLIDE_FRONT - 0.0012, 0.0066)], STEEL, C, 28, cy=0.0, caps=False), 0.0002))
    sl.append(finish(lathe("plug", [(SLIDE_FRONT + 0.001, 0.0058), (SLIDE_FRONT - 0.0009, 0.0058),
                                    (SLIDE_FRONT - 0.0012, 0.0045), (SLIDE_FRONT - 0.0012, 0.0)], STEEL, C, 24, cy=-0.0168), 0.0))
    sl.append(lathe("plug_hole", [(SLIDE_FRONT - 0.0013, 0.0), (SLIDE_FRONT - 0.0013, 0.0022)], DARK, C, 12, cy=-0.0168))
    # GI sights: thin front blade, small rear notch sight
    sl.append(finish(extrude("front_sight", [(-0.1215, SLIDE_TOP - 0.0005), (-0.1195, SLIDE_TOP + 0.0042),
                                             (-0.1155, SLIDE_TOP + 0.0042), (-0.113, SLIDE_TOP - 0.0005)], -0.0013, 0.0013, STEEL, C), 0.0002))
    for s in (-1, 1):
        sl.append(finish(box("rear_ear", (0.0036, 0.0036, 0.0055), (s * 0.0031, SLIDE_TOP + 0.0016, 0.046), STEEL, C), 0.0003))
    sl.append(finish(box("rear_base", (0.0098, 0.0012, 0.0075), (0, SLIDE_TOP - 0.0001, 0.046), STEEL, C), 0.0002))
    slide = join("Slide", sl, C)
    bpy.data.objects.remove(cutter, do_unlink=True)

    # ============================================================ FRAME
    fr = []
    # receiver: rails + dust cover, rounded nose, deepening over the trigger
    def frame_sec(z):
        bot = interp([(-0.094, -0.0135), (-0.0915, -0.019), (-0.087, -0.0235), (-0.08, -0.0248),
                      (-0.034, -0.0252), (-0.02, -0.0262), (0.0, -0.0285), (0.064, -0.0285)], z)
        return _osec(SLIDE_BOT - 0.0002, bot, 0.0104, z, 0.12, 0.3, 26)
    fzs = [-0.094 + 0.003 * i for i in range(4)] + [-0.08 + 0.144 * i / 22 for i in range(23)]
    fr.append(finish(loft("receiver", [frame_sec(z) for z in fzs], STEEL, C), 0.0003))
    fr.append(finish(lathe("barrel", [(0.0055, 0.0), (0.0055, 0.0066), (SLIDE_FRONT - 0.0022, 0.0066),
                                      (SLIDE_FRONT - 0.0026, 0.0061)], BRIGHT, C, 28, cy=0.0, caps=False), 0.0))
    fr.append(lathe("bore", [(SLIDE_FRONT - 0.0027, 0.0), (SLIDE_FRONT - 0.0027, 0.0058)], DARK, C, 24, cy=0.0))
    fr.append(finish(box("hood", (0.0105, 0.003, 0.024), (0, 0.0055, -0.007), BRIGHT, C), 0.0006))
    # grip frame: raked, front strap + mainspring housing
    gs = []
    NG = 18
    for i in range(NG + 1):
        u = i / NG
        y = -0.026 - 0.094 * u
        fz, bz = _grip_front(y), _grip_back(y)
        cz = (fz + bz) * 0.5
        hz = (bz - fz) * 0.5
        gs.append(hsec(0, cz, 0.0097, hz, hz, y, 28, 0.22))
    yb = -0.12
    gs.append(hsec(0, (_grip_front(yb) + _grip_back(yb)) * 0.5 + 0.0005, 0.0093, (_grip_back(yb) - _grip_front(yb)) * 0.5 - 0.0012,
                   (_grip_back(yb) - _grip_front(yb)) * 0.5 - 0.0012, yb - 0.0008, 28, 0.22))
    fr.append(finish(loft("grip", gs, STEEL, C), 0.0003))
    # mainspring housing serrations on the back strap
    for k in range(16):
        y = -0.068 - k * 0.0028
        fr.append(box("msh_serr", (0.012, 0.0009, 0.0012), (0, y, _grip_back(y) + 0.00015), DARK, C))
    # magazine well mouth (dark) at the bottom
    fr.append(box("well", (0.0128, 0.0008, 0.034), (0, yb - 0.0006, (_grip_front(yb) + _grip_back(yb)) * 0.5), DARK, C))
    # lanyard loop
    lc = (0.0, yb - 0.0032, _grip_back(yb) - 0.003)
    loop = [(0.0, lc[1] + 0.0028 * math.cos(a), lc[2] + 0.0028 * math.sin(a))
            for a in [math.radians(40 + 280 * i / 12) for i in range(13)]]
    fr.append(finish(_sweep("lanyard", loop, [(0.0009, 0.0009)] * len(loop), STEEL, C, 8, 0.9), 0.0))
    # trigger guard: round GI shape, swept
    tg = [(0.0, -0.025, -0.0305), (0.0, -0.034, -0.0318), (0.0, -0.0425, -0.0305), (0.0, -0.0488, -0.0262),
          (0.0, -0.0528, -0.019), (0.0, -0.0545, -0.009), (0.0, -0.0545, 0.0), (0.0, -0.0532, 0.007), (0.0, -0.051, 0.0125)]
    fr.append(finish(_sweep("guard", tg, [(0.0047, 0.0024)] * len(tg), STEEL, C, 12, 0.35), 0.0))
    # long flat trigger with vertical serrations
    fr.append(finish(extrude("trigger", [(-0.0062, -0.0268), (-0.0071, -0.043), (-0.0058, -0.0452), (-0.0018, -0.0452),
                                         (-0.0006, -0.0285), (-0.001, -0.0262)], -0.0036, 0.0036, STEEL, C), 0.0003))
    for k in range(5):
        fr.append(box("trig_serr", (0.0062, 0.0007, 0.0005), (0, -0.031 - k * 0.0028, -0.0068 + 0.0005 * k * 0.2), DARK, C))
    # slide stop (left): lever along the frame, thumb pad up at the rear, pin poking out right
    fr.append(finish(extrude("slide_stop", [(-0.0205, -0.0158), (-0.0185, -0.0188), (0.004, -0.0196), (0.0105, -0.0196),
                                            (0.0148, -0.0168), (0.0152, -0.0112), (0.0085, -0.0109), (-0.0175, -0.0138)],
                             -0.0129, -0.0103, STEEL, C), 0.0004))
    fr.append(finish(cyl_x("stop_pin", 0.0021, 0.0104, 0.0112, -0.0172, -0.019, STEEL, C), 0.0002))
    # thumb safety (left) and its plunger tube
    fr.append(finish(extrude("thumb_safety", [(0.039, -0.0142), (0.041, -0.0172), (0.051, -0.0176), (0.0565, -0.0225),
                                              (0.0635, -0.0215), (0.0645, -0.0135), (0.052, -0.0122)],
                             -0.0126, -0.0103, STEEL, C), 0.0004))
    fr.append(finish(cyl_x("plunger", 0.0016, -0.0112, -0.0102, -0.0163, 0.031, STEEL, C), 0.0002))
    # magazine catch button (left, behind the guard)
    fr.append(finish(cyl_x("mag_catch", 0.0042, -0.0113, -0.0096, -0.0575, 0.0155, STEEL, C, 20), 0.0004))
    for k in range(3):
        fr.append(box("catch_chk", (0.0003, 0.0058, 0.0006), (-0.01135, -0.0575, 0.0137 + k * 0.0018), DARK, C))
    # pins: hammer pin, sear pin, mainspring housing pin
    for (py, pz) in ((HAMMER_PIN[1], HAMMER_PIN[2]), (-0.0185, 0.059), (-0.112, 0.0815)):
        fr.append(finish(cyl_x("pin", 0.0014, -0.0108, 0.0108, py, pz, BRIGHT, C, 12), 0.0))
    # grip safety: tang over the web of the hand + the strip down the back strap
    tang = [(0.0, -0.0215, 0.059), (0.0, -0.025, 0.069), (0.0, -0.0295, 0.078), (0.0, -0.033, 0.0845), (0.0, -0.0338, 0.0885)]
    fr.append(finish(_sweep("tang", tang, [(0.0088, 0.0055), (0.0086, 0.0052), (0.0083, 0.0046), (0.0078, 0.0036), (0.0068, 0.0022)],
                            STEEL, C, 14, 0.35), 0.0))
    gsp = [(0.0, y, _grip_back(y) + 0.0012) for y in (-0.03, -0.042, -0.054, -0.064)]
    fr.append(finish(_sweep("grip_safety", gsp, [(0.0082, 0.0028), (0.0084, 0.0026), (0.0084, 0.0022), (0.0078, 0.0012)],
                            STEEL, C, 14, 0.35), 0.0))
    # walnut panels: checkered body, smooth double diamonds round the screws
    for s in (-1, 1):
        rings = []
        NP = 14
        for i in range(NP + 1):
            u = i / NP
            y = -0.03 - 0.086 * u
            fz, bz = _grip_front(y) + 0.0042, _grip_back(y) - 0.0048
            cz, hz = (fz + bz) * 0.5, (bz - fz) * 0.5
            end = min(1.0, u / 0.06, (1 - u) / 0.06)
            th = 0.0039 * (0.35 + 0.65 * end ** 0.5)
            ring = []
            for j in range(16):
                a = 2 * math.pi * j / 16
                bulge = max(0.0, math.sin(a)) ** 0.45
                ring.append((s * (0.0094 + th * bulge), y, cz + hz * _se(math.cos(a), 0.3) * (0.92 + 0.08 * end)))
            rings.append(ring)
        fr.append(finish(loft("panel", rings, CHECK, C), 0.0))
        for yy in (-0.0395, -0.105):
            c = ((_grip_front(yy) + _grip_back(yy)) * 0.5 + 0.0003, yy)
            dia = [_rake_pt(c, -0.0105, 0.0), _rake_pt(c, 0.0, 0.0074), _rake_pt(c, 0.0105, 0.0), _rake_pt(c, 0.0, -0.0074)]
            x0, x1 = (0.0126, 0.01355) if s > 0 else (-0.01355, -0.0126)
            fr.append(finish(extrude("diamond", dia, x0, x1, WOOD, C), 0.0003, 2, 30))
            sx = s * 0.0137
            fr.append(finish(cyl_x("screw", 0.0028, sx - 0.0006, sx + 0.0006, c[1], c[0], STEEL, C, 16), 0.0003))
            fr.append(box("slot", (0.0012, 0.0006, 0.0046), (sx + s * 0.0004, c[1], c[0]), DARK, C))
    frame = join("Frame", fr, C)

    # ============================================================ HAMMER (cocked, origin = pin)
    hm = [finish(extrude("hammer", [(0.0607, -0.0165), (0.0602, -0.0085), (0.0625, -0.002), (0.067, 0.004),
                                    (0.0735, 0.0088), (0.0782, 0.0094), (0.0786, 0.006), (0.0745, 0.0015),
                                    (0.071, -0.0055), (0.0705, -0.0155), (0.066, -0.0195)],
                         -0.0034, 0.0034, STEEL, C), 0.0004)]
    for k in range(4):
        hm.append(box("spur_chk", (0.0066, 0.0006, 0.0009), (0, 0.0072 + 0.0005 * k, 0.0738 + 0.0013 * k), DARK, C))
    hm.append(box("hammer_hole", (0.007, 0.0028, 0.0028), (0, -0.007, 0.0665), DARK, C))
    hammer = join("Hammer", hm, C)
    set_origin(hammer, HAMMER_PIN)

    # ============================================================ MAGAZINE (single stack, 7 rds)
    mg = []
    ax = Vector((0.0, -math.cos(GRIP_RAKE), math.sin(GRIP_RAKE)))
    top = Vector(MAG_TOP)
    def mag_pts(d, hx, hz, e=0.3, n=24):
        c = top + ax * d
        fa = Vector((0.0, math.sin(GRIP_RAKE), math.cos(GRIP_RAKE)))
        out = []
        for j in range(n):
            a = 2 * math.pi * j / n
            p = c + Vector((hx * _se(math.cos(a), e), 0, 0)) + fa * (hz * _se(math.sin(a), e))
            out.append((p.x, p.y, p.z))
        return out
    mg.append(finish(loft("mag_body", [mag_pts(d, 0.0064, 0.0165) for d in (0.0, 0.003, 0.05, 0.1, 0.105)], STEEL, C), 0.0003, 2, 40))
    mg.append(finish(loft("mag_base", [mag_pts(0.104, 0.0071, 0.0182, 0.2), mag_pts(0.1095, 0.0072, 0.0184, 0.2),
                                       mag_pts(0.111, 0.0066, 0.0177, 0.2)], STEEL, C), 0.0003))
    wit = []
    for k in range(5):
        p = top + ax * (0.03 + 0.013 * k) + Vector((0.0, 0.0, 0.003))
        mg.append(box("witness", (0.0132, 0.003, 0.003), (0.0, p.y, p.z), DARK, C))
        w = finish(cyl_x("PMagWit%d" % k, 0.0013, -0.00675, 0.00675, p.y, p.z, BRASS, C, 12), 0.0)
        w = join("PMagWit%d" % k, [w], C)
        set_origin(w, MAG_TOP)
        wit.append(w)
    pmag = join("PMag", mg, C)
    set_origin(pmag, MAG_TOP)

    def round45(name, spent, at=(0, 0, 0)):
        p = []
        x0, y0, z0 = at
        zc = z0 + (0.0 if spent else 0.0048)
        p.append(finish(lathe("case", [(zc + 0.0114, 0.0), (zc + 0.0114, 0.006), (zc + 0.0102, 0.006), (zc + 0.0098, 0.0052),
                                       (zc + 0.0091, 0.0052), (zc + 0.0086, 0.006), (zc - 0.0114, 0.006)], BRASS, C, 20,
                              cx=x0, cy=y0, caps=False), 0.0))
        p.append(lathe("primer", [(zc + 0.01145, 0.0), (zc + 0.01145, 0.0022)], BRIGHT, C, 12, cx=x0, cy=y0))
        if not spent:
            p.append(finish(lathe("bullet", [(zc - 0.0114, 0.0057), (zc - 0.0138, 0.0057), (zc - 0.0172, 0.0049),
                                             (zc - 0.0196, 0.0031), (zc - 0.0208, 0.0012), (zc - 0.021, 0.0)],
                                  COPPER, C, 20, cx=x0, cy=y0), 0.0))
        else:
            p.append(lathe("mouth", [(zc - 0.01135, 0.0), (zc - 0.01135, 0.0054)], DARK, C, 16, cx=x0, cy=y0))
        return join(name, p, C)
    tr = round45("PMagRound", False, (0.0, MAG_TOP[1] - 0.0062, MAG_TOP[2] - 0.0035))
    set_origin(tr, MAG_TOP)
    r1 = round45("Round9", False)
    r2 = round45("Round9Spent", True)
    out = {"Frame": frame, "Slide": slide, "Hammer": hammer, "PMag": pmag, "PMagRound": tr, "Round9": r1, "Round9Spent": r2}
    for w in wit:
        out[w.name] = w
    return C, out
