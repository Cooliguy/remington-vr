"""Generates procedural textures and sounds for the game (run from repo root)."""
import os, math, wave, random
import numpy as np
from PIL import Image, ImageFilter

random.seed(7); np.random.seed(7)
TEX = 'game/textures'; SND = 'game/audio'
os.makedirs(TEX, exist_ok=True); os.makedirs(SND, exist_ok=True)

def save(img, name):
    img.save(os.path.join(TEX, name))

# ---------- blood splats (white-ish alpha masks are tinted by material, but we bake colour for variety)
def splat(seed, size=256, droplets=True):
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    c = size / 2
    a = np.zeros((size, size), np.float32)
    # main blob with noisy radius
    ang = np.arctan2(yy - c, xx - c); r = np.hypot(xx - c, yy - c)
    rad = size * 0.22
    k = np.zeros_like(ang)
    for f in range(2, 9):
        k += rng.uniform(0.02, 0.09) * np.sin(f * ang + rng.uniform(0, 6.28))
    a = np.maximum(a, np.clip((rad * (1 + k) - r) / 3.0, 0, 1))
    # streaks
    for _ in range(rng.integers(4, 9)):
        t = rng.uniform(0, 6.28); L = rng.uniform(0.25, 0.47) * size; w = rng.uniform(2, 7)
        dx, dy = math.cos(t), math.sin(t)
        px, py = xx - c, yy - c
        along = px * dx + py * dy; perp = np.abs(-px * dy + py * dx)
        taper = w * (1 - np.clip(along / L, 0, 1))
        m = (along > 0) & (along < L) & (perp < taper)
        a = np.maximum(a, m.astype(np.float32))
        # end droplet
        ex, ey = c + dx * L, c + dy * L; dr = rng.uniform(2, 6)
        a = np.maximum(a, np.clip((dr - np.hypot(xx - ex, yy - ey)) / 1.5, 0, 1))
    if droplets:
        for _ in range(rng.integers(10, 25)):
            t = rng.uniform(0, 6.28); d = rng.uniform(0.3, 0.48) * size
            ex, ey = c + math.cos(t) * d, c + math.sin(t) * d; dr = rng.uniform(1.5, 5)
            a = np.maximum(a, np.clip((dr - np.hypot(xx - ex, yy - ey)) / 1.2, 0, 1))
    img = Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(0.8))
    a = np.asarray(img).astype(np.float32) / 255
    # colour: darker in thick centre, brighter edges; slight variation
    noise = np.asarray(Image.fromarray((rng.random((size // 8, size // 8)) * 255).astype(np.uint8)).resize((size, size), Image.BICUBIC)).astype(np.float32) / 255
    dist = np.clip(r / (size * 0.5), 0, 1)
    R = 0.36 + 0.22 * dist + 0.08 * noise
    G = 0.015 + 0.02 * noise
    B = 0.02 + 0.02 * noise
    rgba = np.dstack([R, G, B, np.clip(a * 1.05, 0, 1)])
    return Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), 'RGBA')

for i in range(4):
    save(splat(100 + i), f'blood_splat_{i}.png')

# drip / small splat
def dot(seed, size=64):
    rng = np.random.default_rng(seed)
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32); c = size / 2
    ang = np.arctan2(yy - c, xx - c); r = np.hypot(xx - c, yy - c)
    k = sum(rng.uniform(0.03, 0.1) * np.sin(f * ang + rng.uniform(0, 6.28)) for f in range(2, 6))
    a = np.clip((size * 0.3 * (1 + k) - r) / 2, 0, 1)
    rgba = np.dstack([0.42 + 0.1 * r / size, np.full_like(a, 0.02), np.full_like(a, 0.03), a])
    return Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), 'RGBA')
save(dot(5), 'blood_drop.png')

# bullet hole
def hole(size=64):
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32); c = size / 2
    r = np.hypot(xx - c, yy - c) / (size / 2)
    rng = np.random.default_rng(3); ang = np.arctan2(yy - c, xx - c)
    k = 0.1 * np.sin(5 * ang + 1) + 0.07 * np.sin(9 * ang + 2)
    core = np.clip((0.22 - r) / 0.03, 0, 1)
    ring = np.clip((0.55 * (1 + k) - r) / 0.15, 0, 1) * 0.55
    a = np.maximum(core, ring)
    v = 0.05 + 0.18 * (1 - core) * r
    rgba = np.dstack([v, v * 0.95, v * 0.9, a])
    return Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), 'RGBA')
save(hole(), 'bullet_hole.png')

# muzzle flash
def flash(size=128):
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32); c = size / 2
    ang = np.arctan2(yy - c, xx - c); r = np.hypot(xx - c, yy - c) / c
    spikes = 0.55 + 0.45 * np.abs(np.cos(ang * 3)) ** 6
    a = np.clip(1 - r / spikes, 0, 1) ** 1.6
    rgba = np.dstack([np.ones_like(a), 0.75 + 0.25 * a, 0.35 + 0.6 * a ** 2, a])
    return Image.fromarray((np.clip(rgba, 0, 1) * 255).astype(np.uint8), 'RGBA')
save(flash(), 'muzzle_flash.png')

# floor / wall grid (prototype look)
def grid(size, base, line, major, cells=8, noise_amt=10):
    img = np.zeros((size, size, 3), np.float32) + base
    n = np.asarray(Image.fromarray((np.random.rand(size // 4, size // 4) * 255).astype(np.uint8)).resize((size, size), Image.BICUBIC)).astype(np.float32)
    img += ((n / 255) - 0.5)[..., None] * noise_amt
    step = size // cells
    for i in range(0, size, step):
        w = 3 if i == 0 else 1
        col = major if i == 0 else line
        img[:, i:i + w] = col; img[i:i + w, :] = col
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))
grid(512, 128, 104, 70).save(os.path.join(TEX, 'floor_grid.png'))
grid(512, 150, 132, 112, cells=4, noise_amt=14).save(os.path.join(TEX, 'wall_grid.png'))

# crate wood
def wood(size=256):
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    g = np.sin(xx * 0.09 + np.sin(yy * 0.03) * 3) * 0.5 + 0.5
    base = np.dstack([150 + 40 * g, 105 + 30 * g, 60 + 20 * g])
    for e in (0, size - 18):
        base[:, e:e + 18] *= 0.75; base[e:e + 18, :] *= 0.75
    return Image.fromarray(np.clip(base, 0, 255).astype(np.uint8))
wood().save(os.path.join(TEX, 'crate.png'))

# ---------- sounds
SR = 44100
def wav(name, x):
    x = np.clip(x / (np.max(np.abs(x)) + 1e-9) * 0.9, -1, 1)
    with wave.open(os.path.join(SND, name), 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32767).astype(np.int16).tobytes())

def env(n, attack, decay):
    t = np.arange(n) / SR
    return np.minimum(t / max(attack, 1e-4), 1) * np.exp(-t / decay)

def lowpass(x, a):
    y = np.zeros_like(x); s = 0.0
    for i, v in enumerate(x):
        s += a * (v - s); y[i] = s
    return y

def shot():
    n = int(SR * 1.6); t = np.arange(n) / SR
    crack = np.random.randn(n) * env(n, 0.0005, 0.012)
    boom = lowpass(np.random.randn(n), 0.05) * env(n, 0.002, 0.18) * 4
    thump = np.sin(2 * np.pi * 55 * t * np.exp(-t * 3)) * env(n, 0.001, 0.12) * 0.8
    tail = lowpass(np.random.randn(n), 0.02) * env(n, 0.05, 0.6) * 1.5
    return crack + boom + thump + tail
wav('shot.wav', shot())

def click(freq, dur=0.06, noise=0.6, decay=0.01, second=None):
    n = int(SR * dur); t = np.arange(n) / SR
    x = (np.sin(2 * np.pi * freq * t) * 0.6 + np.random.randn(n) * noise) * env(n, 0.0003, decay)
    if second:
        off = int(SR * second); y = np.zeros(n)
        y[off:] = x[: n - off] * 0.7; x = x + y
    return x
wav('dry.wav', click(2400, 0.08, 0.4, 0.006))
wav('bolt_up.wav', click(1300, 0.12, 0.8, 0.02, 0.03))
wav('bolt_back.wav', np.concatenate([lowpass(np.random.randn(int(SR * 0.09)), 0.3) * 0.5, click(900, 0.1, 0.9, 0.015)]))
wav('bolt_fwd.wav', np.concatenate([lowpass(np.random.randn(int(SR * 0.07)), 0.3) * 0.5, click(1100, 0.12, 0.9, 0.02, 0.04)]))
wav('load.wav', click(3000, 0.08, 0.5, 0.012, 0.025))

def tink():
    n = int(SR * 0.5); t = np.arange(n) / SR
    return sum(np.sin(2 * np.pi * f * t) * a for f, a in ((3100, 1), (5200, 0.5), (7400, 0.3))) * env(n, 0.0002, 0.06)
wav('case.wav', tink())

def flesh():
    n = int(SR * 0.35); t = np.arange(n) / SR
    thud = np.sin(2 * np.pi * 90 * t) * env(n, 0.001, 0.05)
    squish = lowpass(np.random.randn(n), 0.15) * env(n, 0.002, 0.08) * 2
    return thud + squish
wav('hit_flesh.wav', flesh())

def splatter():
    n = int(SR * 0.25)
    return lowpass(np.random.randn(n), 0.25) * env(n, 0.002, 0.04)
wav('splat.wav', splatter())

def punch():
    n = int(SR * 0.3); t = np.arange(n) / SR
    return np.sin(2 * np.pi * 70 * t) * env(n, 0.001, 0.06) * 1.5 + lowpass(np.random.randn(n), 0.2) * env(n, 0.0005, 0.03)
wav('punch.wav', punch())

def ricochet():
    n = int(SR * 0.4); t = np.arange(n) / SR
    f = 2600 * np.exp(-t * 2.2)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * env(n, 0.002, 0.15) * 0.5 + np.random.randn(n) * env(n, 0.0005, 0.01)
wav('impact.wav', ricochet())
print('assets ok')

# --- added: suppressed shot + gore crunch
def shot_suppressed():
    n = int(SR * 0.6); t = np.arange(n) / SR
    thump = lowpass(np.random.randn(n), 0.08) * env(n, 0.001, 0.05) * 3
    click_ = np.random.randn(n) * env(n, 0.0003, 0.004) * 0.6
    mech = np.sin(2 * np.pi * 1800 * t) * env(n, 0.0005, 0.01) * 0.3
    return thump + click_ + mech
wav('shot_suppressed.wav', shot_suppressed())

def crunch():
    n = int(SR * 0.45); t = np.arange(n) / SR
    snaps = np.zeros(n)
    for k in range(7):
        o = int(SR * np.random.uniform(0, 0.12)); L = int(SR * 0.02)
        snaps[o:o + L] += np.random.randn(L) * np.exp(-np.arange(L) / (SR * 0.004))
    wet = lowpass(np.random.randn(n), 0.12) * env(n, 0.003, 0.12) * 2.5
    return snaps * 1.2 + wet + np.sin(2 * np.pi * 75 * t) * env(n, 0.001, 0.06)
wav('crunch.wav', crunch())

def gush():
    n = int(SR * 0.5)
    return lowpass(np.random.randn(n), 0.2) * env(n, 0.02, 0.15)
wav('gush.wav', gush())
print('extra sounds ok')
