# AnimKit

The import, pose evaluation and CPU skinning implementation now lives in
[Haxeon animation](../haxeon/packages/animation/README.md). This package keeps the SceneKit `SkinnedModel` adapter; the application owns its character assets.

AnimKit imports glTF 2.0 characters and props and poses them with
[ozz-animation](https://github.com/guillaumeblanc/ozz-animation). It is the
animation layer HumanKit builds on: one skeleton drives the
visible mesh, and later the collision proxy, landmarks, and attachments too.

The package has three parts:

- `native/`: a CMake compatibility entry point for Haxeon’s `animkit_core` library.
  It parses glTF with cgltf, decodes PNG/JPEG textures with stb_image, builds
  ozz skeletons and clips, and skins meshes on the CPU.
- Haxeon’s `haxeon.animation`: shared Haxe wrappers. `AnimationAsset` loads a file,
  `AnimationInstance` blends up to four clip layers, solves up to four
  two-bone inverse kinematics chains on top (`setIk`: an end joint reaches a
  scene-space target with its middle joint pointing along a pole direction),
  and reads the deformed streams. `ClipPlayer` plays one clip at a time with
  crossfades and a playback rate.
- `haxe/animkit/scene`: `SkinnedModel`, which presents an instance in a
  SceneKit scene and republishes its geometry after each evaluation.

```haxe
import haxeon.animation.AnimationAsset;
import haxeon.animation.AnimationInstance;
import haxeon.animation.ClipPlayer;
import materia.anim.scene.SkinnedModel;

var asset = AnimationAsset.load("sim/anim/assets/kenney/character-soldier.glb");
var instance = new AnimationInstance(asset);
var model = new SkinnedModel(scene, instance);
var player = new ClipPlayer(instance);
player.playNamed("walk");

// Each frame:
player.advance(seconds);
model.update();
```

## Import model

- **Every node is a joint.** Each node in the glTF default scene becomes an ozz
  joint named after the node. Skinned meshes, rigid meshes parented to bones,
  and animated props therefore share one pose, and joint names match the
  source file for later rig mapping.
- **Rigid meshes.** A mesh without skin weights follows its own node.
- **Scene space.** glTF is +Y up with models facing +Z. AnimKit outputs
  SceneKit space: +Z up, +X forward, metres. glTF +X, +Y, and +Z map to scene
  +Y, +Z, and +X. The conversion is applied to the joint palette, so source
  data and clips stay untouched.
- **Clips.** Each glTF animation becomes an ozz clip. Linear keys are kept.
  Step keys become hold keys. Cubic-spline keys keep their values but drop
  tangents. ozz quantizes keys, so sampled poses agree with the source to well
  under a millimetre.
- **Materials.** Metallic-roughness factors, alpha mode, double-sidedness, and
  the base color texture on `TEXCOORD_0` are imported. External images are
  resolved beside the file.
- **Not yet supported.** Morph targets and morph-weight channels are skipped
  with a warning, as are non-triangle primitives, other texture slots,
  `KHR_texture_transform`, and KTX2/WebP images. Each asset reports what it
  skipped in `warnings`.

Skinning runs on the CPU. SceneKit has no joint or weight vertex streams yet,
so each frame republishes positions and normals with `setGeometryData`. That
is cheap for a few low-poly characters. GPU skinning is the next step once
profiling asks for it.

## Build and test

```sh
cmake -S haxeon/packages/animation/native -B animkit/tests/build/native -GNinja -DCMAKE_BUILD_TYPE=Debug
cmake --build animkit/tests/build/native
ctest --test-dir animkit/tests/build/native -L animkit --output-on-failure
./haxeon/scripts/haxeon run --project animkit/tests/haxeon.toml
```

The native test builds a small skinned glTF in memory. It checks rigid and
skinned deformation, looping, clamping, step keys, layer blending, the axis
conversion, and error handling. The Haxe test drives the bundled CC0 Kenney
soldier through a real scene.

After changing Haxeon’s `packages/animation/native/include/animkit.h`, regenerate its committed FFI interface:

```sh
haxeon/packages/animation/native/tools/update-haxeon-hxi.sh
```

## Editor preview

The reference editor can show an animated character walking a circle around
the origin. The preview is runtime-only and is not saved with the document:

```sh
./app/run-built.sh --character=sim/anim/assets/kenney/character-soldier.glb
./app/run-built.sh --character=sim/anim/assets/quaternius/worker.glb --character-clip=Interact
./app/run-built.sh --character=sim/anim/assets/quaternius/worker.glb \
  --character-hold=sim/anim/assets/props/wrench.glb
```

Clips whose names contain "walk" move along the circle; other clips play in
place. Clip names also match the action after Blender's `Armature|` prefix,
ignoring case. Humanoid characters are presented through HumanKit, which
`--character-hold` uses to put a prop in the right hand.

## Assets

All bundled assets are CC0; each folder has a `License.txt`.

- `assets/kenney/`: Kenney's Mini Arena soldier, a small non-humanoid rig.
- `assets/quaternius/`: Quaternius's construction worker, with 85 joints and
  24 clips.
- `assets/props/`: CreativeTrio's wrench, used as a held prop.

## Animation viewer

`sim/anim/viewer` is a small standalone window (not the Materia editor) that plays an animated glTF: a clip list, a 3D view
with orbit (left-drag), pan (right-drag) and zoom (wheel), and a timeline with play/pause, frame steps and loop.

    ./haxeon/scripts/haxeon build --project sim/anim/viewer/haxeon.toml
    sim/anim/viewer/run.sh sim/anim/assets/quaternius/worker-ual.glb [--clip=NAME]

The 3D view uses `SceneViewport` with Haxeon's shared studio lighting (`haxeon.editor.ViewportLook`), SceneKit's orbit
camera, and light workplane grid lines for its dark backdrop.
