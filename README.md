# Materia

Materia is an experimental native application stack for building interactive
3D, CAD, simulation, and editor software. It combines a Haxeon-managed
application layer with NativeKit platform services and a retained UIKit UI.
SceneKit, SimKit, and CadKit provide the domain layers above that foundation.

The repository is an active integration workspace. The reference application
under `app/` is the smallest complete desktop host and is the best place to
start.

## Repository layout

| Directory | Purpose |
| --- | --- |
| [`app/`](app) | Reference editor shell and Component Lab host |
| [`haxeon/`](haxeon) | Haxe-compatible compiler, HashLink runtime, and project CLI |
| [`haxeon/vendor/nativekit/`](haxeon/vendor/nativekit) | Windows, surfaces, input, GPU, and native runtime services |
| [`haxeon/packages/ui/`](haxeon/packages/ui) | Retained UI layout, text, rendering, styles, and Haxe widgets |
| [`cad/`](cad) | Headless CAD kernel, documents, sheet metal, scene and UI: the `materia-cad*` packages |
| [`core/`](core) | Core kits: `materia-collision`, `materia-component`, `materia-drawing`, `materia-kinematics`, `materia-material`, `materia-project`, `materia-scene`, `materia-spatial`, `materia-supply` |
| [`aec/`](aec) | AEC kits: `materia-arch`, `materia-bim`, `materia-cabinetry`, `codes-pt`, `materia-framing`, `materia-terrain` |
| [`robotics/`](robotics) | Robotics kits: `automationkit`, `motionkit`, `processkit`, `robotkit`, `sensorkit`, `trajectorykit`, `visionkit` |
| [`sim/`](sim) | Simulation kits: `animkit`, `humankit`, `simkit` |
| [`manufacturing/`](manufacturing) | Manufacturing kits: `materia-cam`, `materia-cnc`, `materia-gear`, `machinekit`, `materia-fabrication`, `pcbkit`, `materia-stock`, `materia-toolpath` |
| [`machines/`](machines) | Complete machine definitions |
| [`docs/`](docs) | Concepts, manual, tutorials, API reference generator, and docs site |
| [`tools/`](tools) | Verification scripts, wire codegen, supplier tooling, and checks |

NativeKit is pinned by Haxeon under `haxeon/vendor/nativekit`; its managed
platform and GPU APIs live in `haxeon/packages/platform` and
`haxeon/packages/gpu`. Materia uses that checkout for all native builds.

The other native components are kept as sibling projects so they can be built and
tested independently. Their focused instructions live in each package's
README.

## Quick start

Materia uses Git submodules for the compiler, runtime, and native dependencies.
Clone them recursively:

```sh
git clone --recurse-submodules https://github.com/tritao/materia.git
cd materia
```

Install the pinned Haxeon development tools and check the host environment:

```sh
./haxeon/scripts/bootstrap-tools.sh
./haxeon/scripts/haxeon doctor
```

The reference app requires Git, a C/C++ toolchain, CMake, and the native
dependencies used by NativeKit UI. Build it with:

```sh
./haxeon/scripts/haxeon build --project app/haxeon.toml
```

That is a development build: quick to rebuild, but it compiles the whole editor
each time it starts. For a copy to use, install or demonstrate, make a release
build, which compiles ahead of time. It takes much longer to build, and starts
in about a second instead of six:

```sh
./haxeon/scripts/haxeon build --build-mode release --project app/haxeon.toml
```

Build output is written below `app/build/` and is intentionally ignored by
Git. Both kinds of build go to the same place, so the editor below runs
whichever was built last.

## Run the reference editor

```sh
./app/run-built.sh
```

To retain an event trail while diagnosing an app crash, add `--record`. Materia
prints the JSONL file path at startup. Native input events and semantic actions
(commands, selection, Inspector edits, and drag completion or cancellation) are
appended immediately. A managed failure adds its error, stack trace, and available
editor state. Use `--record=PATH` to choose the file explicitly:

```sh
./app/run-built.sh --project=./manufacturing/machine/examples/materia.project.hxon --record
./app/run-built.sh --project=./manufacturing/machine/examples/materia.project.hxon --record=/tmp/materia-actions.jsonl
```

This launches the existing build without checking the native and Haxe build
graph. Rebuild with the command above after source changes. To open a CAD
project, pass `--project=PATH` to the same launcher.

For an interactive watch loop with in-process Haxe code updates, run:

```sh
./haxeon/scripts/haxeon run --watch --project app/haxeon.toml -- \
  --project=cad/examples/modeling/materia.project.hxon
```

Haxeon watches the app and its dependency sources, builds after source edits,
and leaves the running app open when a build fails. Because `app.desktop.Main` declares
the live host entry points (`start`, `tick`, `saveState`, `restoreState`,
`close`), compatible function edits patch the running module between event pump
steps, while structural changes reload the module and transfer the open
document, selection, and workspace. Native or manifest changes still restart the
process, and passing `--restart` forces a full rebuild-and-relaunch loop.
Structural reload starts a new undo history and resets the running simulation
and viewport camera; compatible function patches keep those in-memory states.

The host supports a headless workspace snapshot and deterministic diagnostics:

```sh
./haxeon/scripts/haxeon run --project app/haxeon.toml -- --snapshot
./haxeon/scripts/haxeon run --project app/haxeon.toml -- \
  --capture-dir=build/captures/default --frames=3
```

Open the reusable UIKit Component Lab with `--lab`, or capture one story:

```sh
./haxeon/scripts/haxeon run --project app/haxeon.toml -- --lab
./haxeon/scripts/haxeon run --project app/haxeon.toml -- \
  --story=text-field/editing --capture-dir=build/captures/text-field --frames=3
```

See [`app/README.md`](app/README.md) for the editor model, capture artifacts,
and host integration details.

## Development

Use the package README files for focused native build and test commands:

- [NativeKit](haxeon/vendor/nativekit/README.md) and [UIKit](haxeon/packages/ui/README.md) for platform and UI work;
- [SceneKit](core/scene/README.md) and [SimKit](sim/sim/README.md) for scene and simulation work;
- [CadKit](cad/README.md) for the headless CAD core;
- [AnimKit](sim/anim/README.md) for glTF characters and skeletal animation;
- [HumanKit](sim/human/README.md) for humanoid rigs, landmarks, and held props;
- [Haxeon](haxeon/README.md) for compiler, runtime, and project-tool development.

When changing a submodule, publish its commit before updating the corresponding
submodule pointer in Materia so fresh recursive clones remain buildable.

## License

Materia is licensed under the [Apache License 2.0](LICENSE); see also
[NOTICE](NOTICE). Documentation in [`docs/`](docs) is licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Submodules and
vendored dependencies keep their own licenses. See
[CONTRIBUTING.md](CONTRIBUTING.md) for how contributions are licensed and
signed off.
