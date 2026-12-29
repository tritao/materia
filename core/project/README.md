# Materia project formats

For document projects and generator manifests, see the [project authoring package](authoring/README.md) and its [mixed HXON example](../../examples.project.hxon).

ProjectKit contains portable data types and codecs shared by Materia's kits. It
has no native code and depends on MaterialKit and SpatialKit. The public namespaces are
`materia.project` for scene artifacts, materials, and appearances;
`materia.assembly` for assembly definitions, records, frames, and codecs; and
`materia.units` for length units and SI conversion. Keep project evaluation and
other engineering runtime behavior in separate packages so ProjectKit remains a portable
base layer. Presentation evaluation is pure display derivation and has no native dependencies.

`materia.project.SceneArtifact` is the shared writer and reader for generated
viewport geometry. A project generator writes the artifact to a file; Materia
loads and validates that file after the generator exits. The current `MTRG`
version 42 contains a metres-per-coordinate scale and independent mesh parts.
Each part has a stable ID, display name, color, vertex and normal streams,
triangle indices, CAD face ranges, and persistent edge identities. It can also
carry rigid instance poses, named connector frames, and fixed, revolute,
continuous, or prismatic joints. Readers reject unsupported versions, duplicate
IDs, invalid units, malformed buffers, and out-of-range indices. Earlier
versions are rejected. The current format can also carry a versioned assembly definition
and a separate kinematic state alongside the pose record. The current format adds
validated moving-belt routes and independent-axis playback metadata, including
an optional streamed virtual-device deployment.

The artifact is derived output. The project's source code and manifest remain
authoritative. CadKit authors CAD occurrences and mates; ProjectKit stores their
portable assembly record; Materia evaluates tree-joint coordinates into preview
poses. Generated project documents can persist an `AssemblyStateRecord` override
separately from the source assembly definition.

## Assembly authoring contracts

Structural and recipe assemblies both use an `assembly` root and `.assembly.hxon`.
[`AssemblyContract`](src/materia/hxon/AssemblyContract.hx) picks the compiler from
the content, never from the file name, before anything compiles or generates.

| Contract | Recognized blocks | Version |
| --- | --- | --- |
| `projectkit.structure` | `param`, `component`, `group`, `occurrence`, `mate`, `joint`, `coupling`, `state` | 13, or omitted |
| `machinekit.recipe` | `recipe`, `linkedPart`, `placement`, `fixedMate`, `faceMate`, `coaxialMate` | 1, required |

A recipe can use a structural keyword as its alias when the instance's literal
`type` identifies the matching recipe type block. A `components` root is always a recipe. A new document with no recognized blocks
should say which it is, for example `contract = "projectkit.structure"`. Without
that field, only `version = 13` identifies it. Mixed blocks, a field that
contradicts the blocks, unknown values and other versions are rejected with the
source line. A failure in the chosen compiler is final.

The desktop project view builds recipe assemblies only. A valid structural
assembly has no solids there, so opening, reopening or refreshing it reports that
and leaves the file and the open document alone. `HxonDocumentSession` edits
structural assemblies and refuses recipes.

## Kinematic definitions

`AssemblyDefinition` is the versioned kinematic model alongside the legacy
`AssemblyRecord`. It stores reusable component definitions with definition
connectors, separate occurrences, typed fixed/revolute/continuous/prismatic
joints, explicit unit axes, optional limits, and a `tree` or `closure` role.
`AssemblyDefinitionCodec` validates and encodes this schema independently from
the binary scene artifact version. `AssemblyStateRecord` stores joint
coordinates and root placements separately from the definition. Scene artifact
version 42 can carry both payloads; geometry part IDs identify component
definitions so repeated occurrences can share one geometry payload.

Assembly schema version 12 includes a reusable `assemblies` table and explicit joint
jerk ceilings with provenance. Regenerate artifacts from previous versions. An occurrence selects a
subassembly by setting `assembly` and `definition` to its table ID. Each entry
can expose connectors from its members, including connectors passed through a
deeper subassembly. `AssemblyDefinitionFlattener` prefixes nested IDs with the
occurrence path and resolves exposed connectors before solving or simulation.
Saved root poses may name a subassembly occurrence; flattening carries those
poses to its leaf roots. Definitions and states use generated JSON wire codecs.
The older human-readable JSON form, keyed by field name with a `schemaVersion`,
is no longer read; decoding it fails with an error that says so.

The legacy assembly record codec remains because scene artifacts still carry a
legacy `assembly` record beside the definition, and the editor's tree view is
built from it.

Run the direct ProjectKit suite with
`./haxeon/scripts/haxeon run --project=core/project/tests/haxeon.toml` from the
repository root. It exercises units, assembly codecs and frames, scene artifact
versions, and materials without loading a downstream kit or any native library.
Keep it passing when changing the portable assembly or scene records consumed by
other kits.

For read-only validation, `AssemblyDefinitionFlattener.flattenView` borrows an
already-flat definition and expands nested definitions. `flatten` continues to
return an independent editable copy. Neither validation path mutates its source.

`AssemblyDefinitionFlattener.sourceOf(source, path)` maps a flattened occurrence path back to
its owning assembly, local occurrence and unprefixed definition. Count repeated source parts by
`(assembly, definition)`; flat definition IDs differ for every use of a subassembly. Pass the
original nested definition, because flattened output no longer records its sources. Missing
paths, subassembly occurrences and `groupPath` folders have no source part and return null.

`SceneArtifact.decode` returns independent mesh buffers. `decodeView` validates the
same format while borrowing mesh streams from its input; those views retain the
input storage, which callers must keep immutable. The project loader uses this
path for its immutable artifact snapshot. Scalar and text reads avoid temporary
byte buffers in both paths. See [decoding benchmarks](tests/decoding/README.md) for
native allocation measurements and the Chrome runner.

Vertical records travel in `extensions`, keyed by ID, and the codec stores them
without reading them. Each owner publishes a `SceneArtifactExtensionValidator`;
whoever loads an artifact passes the validators of the owners it serves, and
without them those records are not checked. A part marked `comparisonTarget`
(schema 55) is reference geometry, never rendered or simulated as a body.

Screwdriving (schema 56) is owned by
`materia.process.screwdriving.ScrewdrivingArtifact`: the screwdriver on its robot
tool, screw supplies, thread engagement and entry search on the mission, and each
fastening on its `screw` step. Suction tools carry their seal model and cup
contacts in the `materia.process.SuctionArtifact` tool extension. The core only
knows these tools and steps by their `kind`.

Schema 57 moves the last process records out of the core. A machining job is the
`materia.process.machining` extension (`materia.toolpath.machining.MachiningArtifact`)
and a print job `materia.process.printing`
(`materia.toolpath.printing.PrintingArtifact`, its program framed as raw UTF-8).
Welding is owned by `materia.process.WeldingArtifact`: the welder in the
`materia.process.torch` extension of its `torch` tool and the seam in the
`materia.process.welding` extension of each `weld` step. A generator attaches a
machining job with `MachiningArtifact.attach`, which also marks its target parts
as comparison targets.

A hot-wire job is the `materia.process.wire-cutting` extension, owned by
`materia.toolpath.foam.WireCuttingArtifact` in `materia-toolpath`. Its Mach3 source has four explicitly linear
axis letters, a declared voltage/power S mapping, configured G4 P units and
four-axis G54–G59 offsets. Installed guide origins, physical CAD guide seats,
spring occurrences, nominal rest lengths, wire R(T), supply ratings, independent
foam heat-transfer coefficients, kerf calibration and assumption flags travel with
the job. Validation rejects competing manufacturing, mission, sheet, axis or
digital programs, missing stock/controller references, inconsistent wire offsets
and a power binding that disagrees with wire resistance.

Scene artifact schema 42 includes optional project runtime settings: a selected job,
dynamic occurrence IDs and joint motion tracks. Native publishers resolve these
from source manifests so downloaded artifacts open independently of source files.
Only the current schema is accepted. Project settings
validate occurrence/joint references, duplicate IDs and bounded motion keyframes.

Machine motion uses typed wire records for axis and digital programs and per-hull
contact settings. Hydraulic actuator data uses wire field 28; motor brakes retain
field 27. These records are part of assembly schema 10 and scene schema 42.
The optional press controller record names its owned ram, depth and backgauge axes,
measured top and finger switches, and program steps in millimetres. Position tolerances,
request deadlines and simulated unloading limits are explicit saved values; the loader
validates references, controller ownership and ordered clamp/depth travel before execution.

## Assembly presentation

`materia.presentation.AssemblyPresentation` schema 1 stores views, typed occurrence
selectors, section planes, staged display offsets and assembly, disassembly or service
procedures separately from engineering definitions and state. Scene artifact version 42
carries an optional validated `presentation` payload beside `assemblyDefinition`.
Earlier artifact versions are rejected and must be regenerated.

`PresentationCodec` validates references against the flattened assembly. Unknown
selectors, duplicate view or step IDs, invalid stages, non-finite values and checked
motions without fingerprints fail at the boundary. Authored procedures can only carry
illustrative movement evidence. Generated and authored entries use the same codec.

`PresentationEvaluator.evaluate` takes solved poses and a session cursor and returns
independent display poses, visibility, world section planes, highlights, joint overrides,
a camera specification and an evidence badge. It never edits its inputs. Callers apply
joint overrides to an isolated preview solve; they must not write them to engineering
state. The current geometry fingerprint is supplied by the geometry owner. Changing it
marks cached checks Stale, including failed checks. Simulation playback suppresses
explode offsets and procedure motions. `reset` reconstructs the default cursor.

The cursor's step is the number of completed steps. The active movement interpolates
along its recorded path using `progress` in 0..1; completed removals are hidden.
`Disassembled` starts with the procedure's affected parts removed. Every evaluation
folds from the beginning, so Previous and Restart need no undo history. Nested scope
frames are recovered from solved internal roots; callers may supply explicit scope
poses alongside leaf poses. `Procedures.reverse` emits an independent explicit reverse
procedure and requires initial values for every joint it restores.

The direct suite includes presentation codec and artifact round trips, strict validation,
staged and nested composition under parent rotation, section and visibility rules,
procedure determinism, reset, engineering input isolation and evidence invalidation.
Viewer integration and producer migrations are tracked separately in
[the assembly presentation plan](../../app/plans/ASSEMBLY_PRESENTATION.md).

The editor now consumes this record in the main viewport, the inspection dock and
picture-in-picture, each with its own `PresentationController` cursor. View rules,
section planes and final display poses are shared by rendering and picking. The
hobber emits its close-up and enclosure views through this mechanism; supplier axis
previews use a generated default view. Removed camera fields are rejected on load.

`PresentationEdits.AuthoredPresentation` stores only authored views, offsets and
procedures in the generated project's `.materia` record. The source's generated
entries are merged and validated again on reopen. Save current view duplicates a
generated view into an authored entry; section edits are undoable view edits. Reopen
uses the generated default view and never restores a session cursor.
