# Remington VR — Ragdoll Playground (Design)

Date: 2026-12-13 · Owner: Cooliguy · Headset: Meta Quest 1

## Intent
A VR physics sandbox for Cooliguy's own Quest 1: a ragdoll playground with satisfying
blood physics, built around the Remington 700 model made earlier (`Documents\Remington700`
on his PC). It is meant to grow: he will keep asking for new guns, props and things, and
each one must reach the headset **without re-sideloading**.

## Goals
- Sideload one APK once; every later patch downloads automatically on launch.
- Ragdoll human test dummies that react physically to bullets, punches, grabs and falls.
- "Cool" blood: spray from wounds, droplets under gravity, splats that stick, drips, impact splashes.
- Physics hands like Beyond Sandbox / Boneworks: hands are solid bodies driven by forces.
- Remington 700 with fully manual handling: loose rounds, bolt lift/pull/push/lock, rounds pressed in one by one.
- Easy to extend: every gun / prop / ragdoll is a self-contained add-on.

## Non-goals (for now)
- Performance tuning for Quest 1 (user: "a problem for future me"). Keep code structured so it can be optimized later, but don't trade features for frame rate yet.
- Multiplayer, enemies with AI, story, menus beyond the wrist menu, Meta store release.
- Fluid simulation (blood is particles + decals, not flowing liquid).

## Anti-goals
- Having to sideload again for normal patches.
- Hands that pass through walls/objects or snap rigidly to controllers.
- A gun that reloads with a button press.

## Approaches considered
| | Approach | Trade-off | Verdict |
|---|---|---|---|
| A | **Godot 4 native APK + self-patching content packs** | Best Quest 1 performance, real APK, patches carry code + assets; engine-level changes need a rare re-sideload; more setup | **Chosen** |
| B | WebXR page in Quest Browser | Instant updates, fastest to start; Quest 1 browser is old and slow, not an APK | Rejected (user asked for an APK) |
| C | Unity APK | Every patch needs a sideload | Rejected (anti-goal) |

## How it's built (decided)
- **Engine:** Godot 4 (latest stable), OpenXR + Godot OpenXR Vendors plugin (Meta loader), Compatibility renderer, Jolt physics.
- **Self-patching:** the APK contains only a tiny **Bootstrap** scene. On launch it fetches
  `manifest.json` from the GitHub repo's public release/pages URL → compares `version` with the
  cached one in `user://` → downloads `game.pck` if newer (verify SHA-256) → `ProjectSettings.load_resource_pack()`
  → changes to the main scene. Offline or download failure → load the last cached pack; if none,
  load the pack bundled in the APK. Version shown on the wrist menu.
- **Hosting & builds:** a public GitHub repo under the Cooliguy account. GitHub Actions builds the
  `game.pck` + manifest on every push to `main` and publishes them; it builds the APK on demand
  (signed with one fixed keystore stored as a repo secret, so the APK never needs reinstalling for signature reasons).
- **Assets:** Remington 700 converted from the existing .blend/FBX to glTF (.glb) in Blender, keeping
  the Bolt / Trigger / Floorplate / Round parts and their pivots, plus the baked PBR textures.

## Game design (agreed)
**Map — Test Warehouse:** big grey room, ramps, crates, a wall, a bench with the rifle and a box of loose rounds.
Plain so blood reads clearly.

**Player:** smooth locomotion (left stick) + snap turn (right stick), teleport off by default.

**Physics hands:** each hand is a rigid body pulled to the controller pose with a PD/spring force
(linear + angular). Stops at surfaces, catches up when the real hand returns; if it drifts too far
(>~0.6 m) it fades and resyncs. Heavy objects lag and sag one-handed and steady with two hands.
Hand velocity transfers to whatever it hits (punches knock dummies over, cause blood on hard hits).
Grabbing creates a joint at the exact contact point (grab a wrist → the body hangs from it).

**Hands look:** faceted low-poly block hands — own palm, multi-segment fingers, separate thumb,
knuckles, stepped shading, naturally curved. Fingers curl with grip/trigger analog values and stop
on the held object's surface.

**Ragdolls — human test dummies:** ~15-body ragdoll (head, neck, chest, belly, pelvis, upper/lower arms,
hands, upper/lower legs, feet) with joint limits. Spawned from the wrist menu, grabbable by any part.
Bullet hits apply an impulse on the hit bone; damage per body part; "dead" = fully limp; before
that they stand limp-ish (no AI, just passive).

**Blood:** on bullet hit → spray of droplet particles along the exit direction, droplets fall with
gravity and leave decal splats where they land (floor, walls, dummies, hands). Wound decal + timed drip
emitter at each hole. Hard impacts (falls, punches, thrown into walls) → splash proportional to impact speed.
Decal pool capped; wrist menu "Clean up" clears all.

**Remington 700 (manual):**
- Holds 4 in the internal magazine + 1 in the chamber; rounds are separate physics objects in a box.
- Bolt handle is grabbed with the physics hand: lift (~62° rotation) → pull back (~88 mm) → spent case
  or unfired round ejects as a physics object → push a round into the open action (snap zone accepts it
  when close) → push forward → lower to lock. Fires only when locked with a round chambered. Trigger by
  index finger.
- Two-hand hold (grip + fore-end). Recoil impulse goes into the physics hands; one-handed kicks hard.
- Working scope (render-to-texture zoom).
- Bullets are fast raycasts with travel and drop, hitting ragdoll bones and props.

**Wrist menu (left wrist):** spawn dummy, spawn round box, clean up blood, reset scene, version number.

**Add-on structure:** each gun / prop / ragdoll lives in its own folder (`addons_content/<name>/`) with a
scene + a small definition resource; the spawn menu lists whatever is there. New requests from Cooliguy =
new folder + patch.

## Constraints
- Quest 1 (Snapdragon 835, Android, OpenXR on Meta runtime). Developer mode + sideloading already familiar to user.
- Patches can't change the engine or the Android manifest — those need a new APK (rare).
- Repo must be public (or releases public) so the headset can download without login.

## Left to the builder
Exact Godot version, joint/spring tuning values, particle counts, folder layout, CI details, decal technique.

## Needs from Cooliguy before building
- Create an empty **public** GitHub repo (my suggested name: `remington-vr`) and let me add it to this session with push access.
- Allow access to `Documents\Remington700` on his PC so the model can be converted.
