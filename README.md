# Remington VR

Ragdoll playground for **Meta Quest 1** (works on Quest 2/3/Pro too) built in Godot 4.8:
Beyond-Sandbox-style physics hands, ragdoll test dummies, blood physics and a fully manual
Remington 700.

## Install once, then it updates itself

1. Download **RemingtonVR.apk** from the [latest release](https://github.com/Cooliguy/remington-vr/releases/latest).
2. Sideload it once (SideQuest or `adb install RemingtonVR.apk`).
3. Done. Every time the game starts it checks this repo's latest release and downloads the
   newest patch (`game.pck`) by itself. The wrist menu shows which patch you're on.

Only engine-level changes (new Godot version, Android permissions) need a new APK — that's rare
and will be called out in the release notes.

## Controls

| | |
|---|---|
| Left stick | walk |
| Right stick | snap turn |
| Grip | grab (anything: rifle grip, fore-end, bolt handle, rounds, dummies by any limb, crates) |
| Grip, pointing at something up to 5 m away | far grab: a blue dot marks the target, squeeze and it flies into your hand |
| Trigger | fire (while holding the pistol grip) |
| Wrist menu | turn the back of your left hand towards your face, poke buttons with your right index finger |

Fingers have physics (Beyond-Sandbox style): every finger joint is a spring that chases your controller
input, collides with the world both ways (rests on surfaces, bends back when you press your hand onto a
table, wraps around what you hold), wobbles when you swing your hand and flicks light objects it hits.
Throws use the peak of your recent hand speed, so they carry.

Dummies are active ragdolls: they balance, keep standing when you grab an arm (only that limb goes soft),
cower when you aim a gun at them or swing a fist at them, flinch when hit, look at you, and flail when
you lift or drag them. Big hits stun them (floppy) and they get back up.

### Reloading the Remington 700
1. Hold the pistol grip with one hand.
2. With the other hand grab the **bolt handle**, lift it up, pull it back (spent case flies out).
3. Grab loose rounds and push them into the open action, one by one (4 in the magazine + 1 in the chamber).
4. Grab the bolt again: push it forward (feeds a round), push the handle down (locks).
5. Pull the trigger. Repeat from 2.

### Attachments (scope, suppressor, bipod, laser)
- **Apply:** hold one near its spot on the rifle (scope → top rail, suppressor → muzzle,
  bipod → under the fore-end, laser → right side of the fore-end), lined up with the barrel. It snaps on.
- **Adjust:** grab it while it's on the rifle and slide it along its rail. Press the trigger while
  holding it to change mode: scope zoom 3x/6x/12x, laser on/off, bipod legs down/up.
- **Remove:** while holding it, pull it ~11 cm away from the rifle.
- Wrist menu → SPAWN ATTACHMENTS gives you a fresh set.

### Gore
Rifle hits cut off arms, legs and heads at the joints; yank a limb hard to rip it off. Stumps show
flesh and bone and spurt blood in pulses; headshots throw out chunks. CLEAN BLOOD removes blood and chunks.

### M4
Hold the pistol grip: trigger fires, **A** drops the mag, **B** switches SAFE / SEMI / AUTO. Pull the
charging handle back and let go to chamber a round. Push loose 5.56 rounds into a loose mag's top to load it.
Field strip in the real order: mag out, pull the rear takedown pin (left side), swing the upper open, slide
the bolt carrier and then the charging handle out the back. Reassemble in reverse. Barrels (10.5", 14.5",
20") screw off the receiver (one turn), flash hiders / suppressors screw onto the barrel (two turns,
clockwise seen from the muzzle tightens). Optics slide onto the top rail, trigger flips the lock lever.

### Knife
It sits in the sheath on your chest. Thrust tip-first into a dummy to stab (it sticks; pull back to rip it
out), swing edge-first fast to slash (fast slashes take off hands, forearms, feet and heads), throw it
tip-first and it sticks. Let go of it near your chest and it slides back into the sheath.

A small yellow dot shows what a squeeze of the grip would grab right now.

### The crew
**Len** smokes (hand to mouth, smoke puffs), coughs now and then, has a joint behind each ear, leaves
floating around him, and bleeds green. **Thepa** is his Roblox avatar. Both are full dummies (ragdoll,
gore, cowering); spawn more from the wrist menu.

## How patching works

- `boot/` is the only code inside the APK that never changes: it downloads
  `releases/latest/download/manifest.json`, compares versions, downloads + SHA-256-verifies
  `game.pck`, mounts it with `ProjectSettings.load_resource_pack`, then starts `game/main.tscn`.
  Offline → uses the last downloaded patch.
- `.github/workflows/build.yml` runs on every push to `main`: self-test → export `game.pck` →
  export APK → publish release `build-N`.

## Adding things

Each gun / prop / ragdoll lives in its own folder under `game/` and gets one entry in
`game/content/spawnables.gd` (and a wrist-menu button in `game/core/wrist_menu.gd`).
Rules for patch-safe code: no `class_name` (use `preload`), no autoloads.

## Signing

The APK is signed with a standard Android debug key in `android_signing/`. To use a private
key instead, add repo secrets `ANDROID_KEYSTORE_B64` (base64 keystore, alias `remingtonvr`) and
`ANDROID_KEYSTORE_PASS`. Switching keys means uninstalling the app once.

## Tests

`godot --headless --path . res://game/main.tscn -- --selftest` drives fake controllers through
grabbing, bolt cycling, loading, firing, punching and dragging and prints PASS/FAIL.

## Tools

- `tools/convert_remington.py` — Remington700.blend → glTF (needs `pip install bpy`)
- `tools/gen_assets.py` — procedural blood/floor textures and sound effects

## Credits

Sounds: Free Firearm Sound Library (CC0) and Oculus Audio Pack 01 (CC BY 4.0). Details in [CREDITS.md](CREDITS.md).
