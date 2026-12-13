# M4 carbine as separate, game-ready parts. Run after mk.py (same namespace).
# Every part's origin is its mount anchor in gun space (see docs in game/weapons/m4/m4.gd).
import math

def build_m4(coll_name="M4"):
    C = reset_collection(coll_name)
    ANOD = mat("M4_Anodized", (0.022, 0.023, 0.025), 0.2, 0.5)
    POLY = mat("M4_Polymer", (0.018, 0.018, 0.019), 0.0, 0.66)
    STEEL = mat("M4_Parkerized", (0.04, 0.041, 0.042), 0.75, 0.48)
    NITRIDE = mat("M4_BCG", (0.035, 0.035, 0.036), 0.85, 0.32)
    DARK = mat("M4_Recess", (0.006, 0.006, 0.006), 0.0, 0.85)
    RUBBER = mat("M4_Rubber", (0.02, 0.02, 0.02), 0.0, 0.85)
    MAGM = mat("M4_Magazine", (0.07, 0.072, 0.075), 0.45, 0.5)
    FOLLOW = mat("M4_Follower", (0.05, 0.07, 0.04), 0.0, 0.6)
    BRASS = mat("M4_Brass", (0.78, 0.55, 0.22), 1.0, 0.28)
    COPPER = mat("M4_Copper", (0.72, 0.38, 0.22), 1.0, 0.3)
    parts = {}

    # ---------------------------------------------------------------- lower receiver group
    lo = []
    lo.append(finish(extrude("lower_body", [(0.0, -0.016), (0.172, -0.016), (0.172, 0.016), (0.192, 0.016), (0.192, -0.036),
        (0.16, -0.04), (0.092, -0.04), (0.09, -0.078), (0.094, -0.086), (0.004, -0.086), (0.008, -0.078), (0.006, -0.03),
        (0.0, -0.026)], -0.013, 0.013, ANOD, C), 0.0009))
    lo.append(finish(box("magwell_flare", (0.03, 0.006, 0.092), (0, -0.083, 0.049), ANOD, C), 0.0009))
    # trigger guard
    lo.append(finish(box("tg_front", (0.008, 0.02, 0.005), (0, -0.05, 0.097), ANOD, C)))
    lo.append(finish(box("tg_bottom", (0.008, 0.004, 0.058), (0, -0.059, 0.124), ANOD, C)))
    # A2 pistol grip: lofted horizontal slices, raked back, with the finger swell on the front strap
    gs = []
    NY = 16
    for i in range(NY + 1):
        u = i / NY
        y = -0.03 - 0.104 * u
        cz = 0.163 + 0.036 * u
        nub = 0.0045 * math.exp(-((u - 0.52) / 0.11) ** 2)
        k = 1.0 if u < 0.9 else 1.0 - (u - 0.9) / 0.1 * 0.22
        gs.append(hsec(0, cz, 0.0138 * k, (0.0165 + nub) * k, 0.0175 * k, y, 24, 0.42))
    lo.append(finish(loft("grip", gs, POLY, C), 0.0))
    lo.append(finish(box("grip_bottom", (0.022, 0.003, 0.026), (0, -0.1345, 0.2), POLY, C), 0.0012))
    # buffer tube, castle nut, end plate
    lo.append(finish(lathe("buffer_tube", [(0.192, 0.0145), (0.41, 0.0145)], ANOD, C, 24), 0.0006))
    lo.append(finish(lathe("castle_nut", [(0.193, 0.0175), (0.203, 0.0175)], STEEL, C, 10), 0.0006))
    lo.append(box("end_plate", (0.03, 0.04, 0.003), (0, -0.002, 0.1915), STEEL, C))
    # collapsible stock: lofted rounded sections, cheek line, deep toe at the butt
    TOP = [(0.235, 0.0135), (0.3, 0.0185), (0.44, 0.0095), (0.452, 0.006)]
    BOT = [(0.235, -0.0185), (0.3, -0.028), (0.395, -0.033), (0.42, -0.07), (0.436, -0.098), (0.452, -0.1)]
    ss = []
    for i in range(29):
        z = 0.235 + (0.452 - 0.235) * i / 28
        tp, bt = interp(TOP, z), interp(BOT, z)
        hx = 0.0185 if z < 0.4 else 0.0185 - (z - 0.4) * 0.06
        ss.append(rsec(0, (tp + bt) / 2, hx, (tp - bt) / 2, z, 24, 0.32))
    lo.append(finish(loft("stock", ss, POLY, C), 0.0))
    for s_ in (-1, 1):
        for k in range(5):
            lo.append(finish(box("stock_vent", (0.0025, 0.006, 0.017), (0.0178 * s_, 0.0, 0.262 + k * 0.026), DARK, C), 0.0006))
    lo.append(finish(lathe("stock_collar", [(0.236, 0.0158), (0.25, 0.0158)], POLY, C, 20), 0.0006))
    lo.append(finish(box("stock_lever", (0.011, 0.008, 0.045), (0, -0.0315, 0.29), POLY, C)))
    bps = [rsec(0, -0.047, 0.0175, 0.057, 0.4505, 24, 0.35), rsec(0, -0.047, 0.0185, 0.059, 0.453, 24, 0.35),
           rsec(0, -0.047, 0.0185, 0.059, 0.459, 24, 0.35), rsec(0, -0.047, 0.016, 0.056, 0.461, 24, 0.35)]
    lo.append(finish(loft("butt_pad", bps, RUBBER, C), 0.0))
    for k in range(9):
        lo.append(box("butt_groove", (0.03, 0.0016, 0.002), (0, -0.0 - 0.012 * k, 0.4615), DARK, C))
    # receiver pin bosses, trigger/hammer pins, mag-catch fence, magwell lip
    for z_, y_ in ((0.008, -0.02), (0.18, -0.012)):
        lo.append(finish(cyl_x("pin_boss", 0.0068, -0.0138, 0.0138, y_, z_, ANOD, C, 18), 0.0005))
    for z_ in (0.11, 0.135):
        lo.append(cyl_x("fcg_pin", 0.0022, -0.0136, 0.0136, -0.028, z_, STEEL, C, 10))
    for z_ in (0.062, 0.088):
        lo.append(finish(box("mag_fence", (0.003, 0.012, 0.003), (0.0145, -0.03, z_), ANOD, C), 0.0006))
    lo.append(finish(box("magwell_lip", (0.034, 0.005, 0.097), (0, -0.0885, 0.049), ANOD, C), 0.0012))
    lo.append(finish(box("bc_guard", (0.004, 0.006, 0.02), (-0.0145, -0.012, 0.104), ANOD, C), 0.0005))
    lo.append(cyl_x("sling_loop", 0.004, -0.012, 0.012, -0.035, 0.425, STEEL, C, 8))
    # controls (non-moving decoration)
    lo.append(cyl_x("mag_release", 0.0045, 0.013, 0.0165, -0.03, 0.075, STEEL, C, 12))
    lo.append(finish(box("bolt_catch", (0.003, 0.016, 0.008), (-0.0145, -0.022, 0.104), STEEL, C)))
    lo.append(cyl_x("front_pivot_pin", 0.0035, -0.0135, 0.0135, -0.02, 0.008, STEEL, C, 10))
    lower = join("Lower", lo, C)
    set_origin(lower, (0, 0, 0))
    parts["Lower"] = lower

    trig = finish(extrude("Trigger", [(0.103, -0.026), (0.111, -0.026), (0.113, -0.048), (0.108, -0.058), (0.104, -0.05)],
        -0.003, 0.003, STEEL, C), 0.0006)
    set_origin(trig, (0, -0.026, 0.107))
    parts["Trigger"] = trig
    sel = join("Selector", [finish(cyl_x("sel_hub", 0.005, -0.0165, -0.0135, -0.024, 0.132, STEEL, C, 12)),
        finish(box("sel_lever", (0.003, 0.004, 0.02), (-0.0165, -0.024, 0.124), STEEL, C))], C)
    set_origin(sel, (-0.015, -0.024, 0.132))
    parts["Selector"] = sel
    pin = join("RearPin", [finish(cyl_x("pin_shaft", 0.0028, -0.0135, 0.0135, -0.012, 0.18, STEEL, C, 10)),
        finish(cyl_x("pin_head", 0.0042, -0.0155, -0.0135, -0.012, 0.18, STEEL, C, 12))], C)
    set_origin(pin, (0, -0.012, 0.18))
    parts["RearPin"] = pin

    # ---------------------------------------------------------------- upper receiver
    up = []
    up.append(finish(extrude("upper_body", [(0.0, 0.016), (0.0, -0.016), (0.178, -0.016), (0.178, 0.016)], -0.014, 0.014, ANOD, C), 0.001))
    up.append(finish(box("rail_base", (0.022, 0.008, 0.178), (0, 0.02, 0.089), ANOD, C), 0.0006))
    for k in range(17):
        up.append(finish(box("rail_tooth", (0.021, 0.0045, 0.0053), (0, 0.0262, 0.006 + k * 0.01), ANOD, C), 0.0004))
    up.append(box("eject_port", (0.002, 0.014, 0.058), (0.0139, 0.002, 0.092), DARK, C))
    up.append(finish(box("dust_cover", (0.0015, 0.016, 0.062), (0.0152, 0.002, 0.092), ANOD, C), 0.0003))
    fa = lathe("forward_assist", [(0.13, 0.0072), (0.168, 0.0072), (0.17, 0.0055), (0.176, 0.0055)], ANOD, C, 14, cx=0.0175, cy=0.006)
    up.append(finish(fa, 0.0005))
    up.append(finish(box("deflector", (0.008, 0.012, 0.016), (0.017, 0.008, 0.128), ANOD, C)))
    up.append(cyl_z("dc_hinge", 0.0016, 0.06, 0.124, 0.0148, -0.0135, STEEL, C, 8))
    for z_ in (0.07, 0.115):
        up.append(box("dc_rib", (0.0008, 0.012, 0.0025), (0.0161, 0.002, z_), ANOD, C))
    up.append(finish(box("upper_ledge", (0.031, 0.003, 0.178), (0, -0.0145, 0.089), ANOD, C), 0.0006))
    up.append(finish(lathe("receiver_collar", [(0.0, 0.017), (-0.006, 0.017)], ANOD, C, 20), 0.0005))
    # rear flip sight
    up.append(finish(box("rs_base", (0.024, 0.008, 0.028), (0, 0.032, 0.16), ANOD, C), 0.0006))
    for s in (-1, 1):
        up.append(finish(box("rs_ear", (0.004, 0.022, 0.012), (0.009 * s, 0.045, 0.163), ANOD, C), 0.0005))
    up.append(finish(box("rs_aperture", (0.014, 0.014, 0.004), (0, 0.047, 0.163), STEEL, C), 0.0004))
    up.append(box("rs_hole", (0.004, 0.004, 0.006), (0, 0.048, 0.163), DARK, C))
    upper = join("Upper", up, C)
    set_origin(upper, (0, 0, 0))
    parts["Upper"] = upper

    # ---------------------------------------------------------------- barrels (rear end = anchor)
    def barrel(name, L, fsb, hg_end):
        bp = []
        prof = [(0.0, 0.0035), (0.0, 0.0125), (-0.012, 0.0125), (-0.012, 0.0095), (fsb + 0.03, 0.0095), (fsb + 0.03, 0.0088),
                (-L + 0.014, 0.0085), (-L + 0.014, 0.0072)]
        for t in range(6):
            zz = -L + 0.012 - t * 0.0019
            prof += [(zz, 0.0072), (zz - 0.0006, 0.0066), (zz - 0.0013, 0.0072)]
        prof += [(-L + 0.0005, 0.0072), (-L, 0.0068), (-L, 0.0034), (-L + 0.002, 0.0028)]
        bp.append(finish(lathe(name + "_tube", prof, STEEL, C, 20, caps=False), 0.0))
        bp.append(finish(lathe(name + "_delta", [(-0.004, 0.026), (-0.008, 0.0305), (-0.02, 0.0305), (-0.022, 0.027)], ANOD, C, 24), 0.0005))
        def ribs(i, a):
            return 1.0 if i % 2 == 0 else 0.93
        bp.append(finish(lathe(name + "_handguard", [(-0.022, 0.0265), (-0.026, 0.0275), (hg_end + 0.004, 0.0275), (hg_end, 0.0265)], POLY, C, 36, radial=ribs), 0.0008))
        bp.append(finish(lathe(name + "_hgcap", [(hg_end, 0.0275), (hg_end - 0.007, 0.0275)], STEEL, C, 20), 0.0005))
        # front sight base (A-frame) + gas block ring + bayonet lug
        bp.append(finish(lathe(name + "_gasblock", [(fsb + 0.012, 0.0135), (fsb - 0.012, 0.0135)], STEEL, C, 18), 0.0006))
        f = fsb
        bp.append(finish(extrude(name + "_fsb", [(f + 0.012, 0.010), (f + 0.014, 0.02), (f + 0.005, 0.05), (f - 0.007, 0.05),
            (f - 0.016, 0.02), (f - 0.014, 0.010)], -0.006, 0.006, STEEL, C), 0.0007))
        bp.append(box(name + "_fsb_window", (0.013, 0.018, 0.009), (0, 0.03, f - 0.001), DARK, C))
        for s in (-1, 1):
            bp.append(finish(box(name + "_ear", (0.003, 0.014, 0.008), (0.0055 * s, 0.056, f - 0.001), STEEL, C), 0.0004))
        bp.append(box(name + "_post", (0.0022, 0.012, 0.0022), (0, 0.054, f - 0.001), STEEL, C))
        bp.append(finish(box(name + "_lug", (0.006, 0.01, 0.022), (0, -0.016, f - 0.006), STEEL, C), 0.0005))
        bp.append(cyl_x(name + "_swivel", 0.006, -0.0015, 0.0015, -0.024, f + 0.004, STEEL, C, 10))
        ob = join(name, bp, C)
        set_origin(ob, (0, 0, 0))
        return ob
    parts["Barrel_10"] = barrel("Barrel_10", 0.267, -0.19, -0.168)
    parts["Barrel_14"] = barrel("Barrel_14", 0.368, -0.19, -0.168)
    parts["Barrel_20"] = barrel("Barrel_20", 0.508, -0.33, -0.305)

    # A2 birdcage flash hider (rear = anchor)
    fh = [finish(lathe("fh_body", [(0.0, 0.0105), (-0.012, 0.0105), (-0.014, 0.0112), (-0.057, 0.0112), (-0.057, 0.006)], STEEL, C, 16), 0.0004)]
    for a in (60, 90, 120, 0, 180):
        rad = math.radians(a)
        fh.append(box("fh_slot", (0.004, 0.004, 0.03), (math.cos(rad) * 0.011, math.sin(rad) * 0.011, -0.038), DARK, C))
    flash = join("FlashHider", fh, C)
    set_origin(flash, (0, 0, 0))
    parts["FlashHider"] = flash

    # ---------------------------------------------------------------- BCG + charging handle
    bcg = join("BCG", [
        finish(lathe("carrier", [(0.03, 0.0123), (0.205, 0.0123), (0.205, 0.006)], NITRIDE, C, 20), 0.0005),
        finish(box("gas_key", (0.008, 0.008, 0.05), (0, 0.016, 0.065), NITRIDE, C), 0.0004),
        finish(lathe("bolt", [(0.03, 0.0065), (0.012, 0.0065), (0.012, 0.004)], NITRIDE, C, 12), 0.0003),
        box("carrier_cut", (0.002, 0.008, 0.04), (0.0124, 0.0, 0.1), DARK, C),
    ], C)
    set_origin(bcg, (0, 0, 0.12))
    parts["BCG"] = bcg
    ch = join("ChargingHandle", [
        finish(box("ch_shaft", (0.008, 0.005, 0.17), (0, 0.0175, 0.1), ANOD, C), 0.0004),
        finish(extrude("ch_t", [(0.182, 0.013), (0.202, 0.013), (0.202, 0.023), (0.182, 0.023)], -0.026, 0.026, ANOD, C), 0.001),
        finish(box("ch_latch", (0.012, 0.008, 0.014), (-0.024, 0.018, 0.194), ANOD, C), 0.0005),
    ], C)
    set_origin(ch, (0, 0.018, 0.19))
    parts["ChargingHandle"] = ch

    # ---------------------------------------------------------------- magazine (top centre = anchor)
    mg = [finish(extrude("mag_body", [(0.012, -0.014), (0.086, -0.014), (0.086, -0.03), (0.082, -0.11), (0.058, -0.196),
        (-0.016, -0.196), (0.002, -0.11), (0.012, -0.03)], -0.0112, 0.0112, MAGM, C), 0.0016, 3)]
    mg.append(finish(extrude("mag_floor", [(0.062, -0.194), (-0.02, -0.194), (-0.023, -0.205), (0.064, -0.205)], -0.0128, 0.0128, POLY, C), 0.0012))
    for s in (-1, 1):
        for k in range(3):
            mg.append(box("mag_rib", (0.0015, 0.06, 0.004), (0.0113 * s, -0.08 - k * 0.0, 0.025 + k * 0.022), MAGM, C))
    for s_ in (-1, 1):
        mg.append(finish(box("feed_lip", (0.004, 0.006, 0.05), (0.0085 * s_, -0.012, 0.038), MAGM, C), 0.0006))
    mg.append(finish(box("follower", (0.017, 0.004, 0.064), (0, -0.017, 0.05), FOLLOW, C), 0.0008))
    mg.append(finish(box("mag_spine", (0.012, 0.004, 0.004), (0, -0.07, 0.0885), MAGM, C), 0.0006))
    mag = join("Magazine", mg, C)
    set_origin(mag, (0, -0.014, 0.05))
    parts["Magazine"] = mag
    def rprof(z0):
        return ([(z0 + 0.028, 0.0047), (z0 - 0.008, 0.0047), (z0 - 0.012, 0.003), (z0 - 0.017, 0.003)],
                [(z0 - 0.017, 0.0029), (z0 - 0.022, 0.0026), (z0 - 0.028, 0.001), (z0 - 0.029, 0.0002)])
    c1, b1 = rprof(0.05)
    mr = join("MagRound", [finish(lathe("mr_case", c1, BRASS, C, 12, cy=-0.0105), 0.0002),
                           finish(lathe("mr_bullet", b1, COPPER, C, 12, cy=-0.0105), 0.0)], C)
    set_origin(mr, (0, -0.0105, 0.05))
    parts["MagRound"] = mr

    # loose 5.56 round (centre = anchor, tip towards -Z)
    rd = join("Round556", [
        finish(lathe("r_case", [(0.028, 0.0047), (-0.008, 0.0047), (-0.012, 0.003), (-0.017, 0.003)], BRASS, C, 14), 0.0002),
        finish(lathe("r_bullet", [(-0.017, 0.0029), (-0.022, 0.0026), (-0.028, 0.001), (-0.029, 0.0002)], COPPER, C, 14), 0.0),
        finish(lathe("r_rim", [(0.028, 0.0048), (0.026, 0.0048)], BRASS, C, 14), 0.0),
    ], C)
    set_origin(rd, (0, 0, 0))
    parts["Round556"] = rd
    return C, parts
