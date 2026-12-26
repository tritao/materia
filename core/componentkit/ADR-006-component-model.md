# ADR 006 — One component model

**Status** — Direction accepted, 2026-12-26. Nothing here is implemented. The [prototype](#prototype-gate) must pass before any migration starts. Extends [ADR 001](ADR-001-component-authoring.md) and [ADR 002](ADR-002-project-and-feature-authoring.md). Once the prototype passes, it replaces the `ComponentType` rule in [ADR 003](ADR-003-component-providers.md) and, for migrated projects, the generated overlay in [ADR 004](ADR-004-assembly-architecture.md). Code references describe `ec263111c`.

## Context

The consolidation gave every component family one path for declaration and editing. This record settles where that path ends: whether recipes stay a permanent concept, and which language defines what.

Two halves of a common model already exist. [ComponentContract](src/ComponentContract.hx) and [TypeFamily](src/TypeFamily.hx) serve both [openings](../../aec/archkit/src/OpeningTypes.hx) and mechanical recipes. A CadKit [Definition](../cadkit/haxe/src/cadkit/parametric/Definition.hx) already evaluates code, a feature graph or an assembly member. Only a MachineKit [ComponentType](../../manufacturing/machinekit/haxe/src/machinekit/component/ComponentType.hx) joins the two, and it also carries material, part number and purchasing policy. The cost shows in four places:

- [ProjectPartFamily](../../manufacturing/machinekit/authoring/src/ProjectPartFamily.hx) must wrap a CAD part in a private `ComponentType` and `MachineComponent`. The part needs a material and receives a part number, exposes literal lengths only, takes its connectors from the host, and reaches CadKit as a finished solid without its features.
- A [supplier STEP part](../../manufacturing/machinekit/haxe/src/machinekit/component/SupplierCadComponent.hx) is code-only. [MachineAssemblyCodec](../../manufacturing/machinekit/haxe/src/machinekit/assembly/MachineAssemblyCodec.hx) reports an error for code-only members because they have no rebuild recipe.
- A recipe creates a single part. HXON has no way to place a coded assembly such as a gantry.
- Types are declared twice. Eight hand-written schemas (2,206 lines) describe HXON, five packages generate Haxeon from schemas, and recipes declare their parameters again in code.

## Decision

1. **There is one kind of component.** Code, a drawn part, an imported file and an assembly are ways to implement it. An occurrence is placed, connected, edited and saved the same way for all of them. "Recipe" becomes an internal term, then disappears.
2. **A component is two pure functions producing plain data.** `describe(inputs, host?)` yields dynamic choices, bounds and visibility hints (auto-derived from the declaration by default); `build(inputs, host?)` yields a **blueprint**. Only the host turns a blueprint into geometry.
3. **Haxeon defines kinds of things. HXON records designs made from them.** Every HXON-authored component (`.part.hxon`, pinned-asset part, or `.assembly.hxon`) declares its own exported inputs, ports and facets in the component file itself, not in `.project.hxon`.
4. **Haxeon structs are the single source of component and facet contracts.** Extensible component schemas are derived from structs (or self-declared in HXON components); the ~6–8 core document file formats (`.project.hxon`, `.part.hxon`, `.assembly.hxon`, `.building.hxon`) remain schema-first (`.schema.hxon`) so file formats stay decoupled from internal struct refactors.

### Blueprint

| Part | Contents |
| --- | --- |
| Inputs | Authored parameters set by the designer, plus declared host inputs (such as a wall opening) and pre-resolved DAG measurement inputs |
| Body | A feature graph (`FeatureGraph`), placed child components (`SubAssembly`), or an asset pinned by hash (`PinnedAsset`) |
| Ports | Named, typed connection points whose anchor is either a kernel-free `DatumFrame(pose)` or a `TopologyAnchor(featureRef, selector)` resolved to a 3D frame by CadKit |
| Facets | Typed domain data such as a motor rating, material or purchasing rule |
| Findings | Errors and warnings tied to an input |

A blueprint contains no callbacks, native handles or solids. Building one does not need the CAD kernel, so port existence/compatibility, checks, facets and inspection update before geometry does, and hosts without native CAD can still read it. `DatumFrame` ports have concrete poses pre-kernel; `TopologyAnchor` ports resolve their 3D frames in CadKit through [ADR 002](ADR-002-project-and-feature-authoring.md)'s `TopologyReference`. Its canonical hash shows which occurrences a generator change affects. Today only an integer version records that, and a person has to remember to change it.

Host inputs keep the distinction in ADR 001. An authored window type stays independent of its solids, and the wall depth is a host input that the host supplies for each occurrence. Measurements (such as sizing a counterweight from a mass) are declared inputs resolved upstream in the assembly DAG before `build()` runs, keeping `build()` strictly single-pass, synchronous and sandbox-friendly.

An imported STEP or mesh asset is represented as a `.part.hxon` document whose body is a hash-pinned `import` (`PinnedAssetFeature`) paired with authored `port` and `facet` blocks, unifying drawn parts and imported assets under one document loader.

This is feasible for existing recipes. A text scan of the 282 `record()` bodies in MachineKit found one that evaluates geometry while recording and none that read files, the clock or random numbers.

### Declaring a component

A struct is the component. Its fields are the parameters. This is a sketch, not settled syntax:

```haxe
struct Servo implements Component {
  @range(50W, 5kW)  final power:Power = 400W;
  @range(6mm, 60mm) final shaft:Length = 14mm;
  final sealing:Sealing = IP65;    // an enum supplies its choices
  final frame:Row<ServoFrame>;     // a catalog supplies its rows

  function build(out:Builder):Void {
    final body = out.box(frame.face, frame.face, frame.length);
    out.body(body);
    out.port("flange", FlangeMount(frame.holes), body.face(Front));
    out.facet(MotorRating(power, frame.torque));
    out.require(shaft <= frame.maxShaft, "shaft", "Too large for this frame");
  }
}
```

A scratch test, not committed, derived the HXON schema, defaults, bounds, choices, type inheritance and typed values from one annotated struct, with `ComponentContract` unchanged. `typeInfo` rejects classes, so an annotated class is not an option. About half of the choice parameters in MachineKit compute their options from catalogs or other inputs, which is handled by overriding `describe(partialInputs, host?)` while keeping simple components boilerplate-free.

### Two languages, one owner each

| Work | Language |
| --- | --- |
| Drawing a part, placing components, mates, values, simple formulas and patterns | HXON, normally written by the editor |
| Loops, catalog lookups, sizing, new engineering rules | Haxeon |

HXON stays separate from Haxeon because the editor must rewrite a design safely, and a design must open without running code, even when a package is missing. HXON gains no loops, user functions or type declarations. An assembly may expose its own inputs and promote child ports, which makes it usable as a component.

Assemblies use a **fixed HXON grammar** (`use`, `variant`, `component`, mates, joints, patterns) rather than injecting per-component block kinds into the assembly schema. Adding a component never mutates the assembly grammar, and a design referencing a missing package parses, opens, inspects and saves intact with its authored inputs and mates preserved.

- Each component has one source, either HXON or Haxeon. A user of the component cannot tell which.
- A coded component is edited only through its inputs. Its features are read-only in the editor.
- Conversion is explicit and one-way. A drawn part that outgrows HXON moves to Haxeon and its HXON is retired. Detaching a coded part creates a new part with a new identity, as in ADR 002.
- HXON pins a component's identity and version. It never restates its parameters.

To place a design, change one of its inputs. If formulas and patterns can update the rest, use HXON. If the rest needs sizing, catalog choices or checks, use Haxeon.

### Generated machines

A coded machine becomes one occurrence in an HXON assembly, with the user's additions beside it. Migrated projects then need no saved overlay and no reconciliation, which also removes the ambiguous reset described in ADR 001. This depends on stable port and feature names.

| Design | Direction |
| --- | --- |
| [XYZ stage](../../manufacturing/machinekit/examples/xyz-stage/XyzStage.hx) | HXON. It is one gantry with chosen settings. |
| [Gantry welder](../../manufacturing/machinekit/examples/gantry-welder/GantryWelder.hx) | Split. The gantry stays code. Table, fixtures, services and hoses move to HXON. |
| Flexspline hobber | Haxeon. Its [layout](../../machines/flexspline-hobber/machine/hobber/HobberSkeleton.hx) is calculated, and HXON would keep only the results. |

### Ownership

| Owner | Responsibility |
| --- | --- |
| ComponentKit | Inputs, blueprints, ports, facets, type inheritance, overrides and package resolution. No native geometry, MachineKit or editor dependency. |
| CadKit | Feature graphs and turning them into geometry |
| ProjectKit | Assembly structure, documents and the lock file |
| MachineKit, ArchKit | Port and facet types, engineering rules and component libraries |
| Editor | One inspector, one insertion flow and one undo history |

`ComponentType` splits. Identity, version and parameters move to the neutral declaration. Material, part number and purchasing become MachineKit facets. `RecipeContract`, `ComponentValues` and the `MachineComponent` base class retire when their last caller migrates. `ComponentContract`, `TypeFamily` and a registry selected by each host remain.

## What this requires

From Haxeon, as general features with no `component` keyword, macros or class reflection:

| Feature | State |
| --- | --- |
| Compile-time iteration over struct fields | Named as a [later direction](../../haxeon/docs/design/TEXT_FORMATTING.md). `typeInfo` is enough for the prototype. |
| Static interface members | [Planned](../../haxeon/docs/design/LANGUAGE_ROADMAP.md) |
| Physical quantity types with unit literals, shared with HXON | No plan found. Recipe documents currently know length and angle units only. |
| Sandboxed Wasm packages | [Studied](../../haxeon/docs/design/EMBEDDING.md), not built |

From HXON: package references with a lock file, connections for hoses and cables, exposed ports, and items that appear only in the parts list.

## Consequences

- Facets must be data. A torque curve becomes a table or a formula.
- Generators that depend on a measurement (such as sizing a counterweight from a volume or mass) declare it as an input resolved upstream in the assembly DAG, keeping `build()` strictly single-pass.
- Core file-format schemas remain hand-authored `.schema.hxon` contracts; component and facet schemas are exported from structs, so each component package needs versioned migrations when changing its struct fields.
- Renaming a port or feature is a breaking change to the component.
- Native and Wasm builds must use the same math library, or their hashes can differ.
- About 240 MachineKit recipes need migrating. Most already record CadKit features, so an adapter can carry them.

## Prototype gate

Take four components through one inspector, insertion flow, save and reopen:

1. A coded servo with a catalog choice (`describe`) and a MachineKit facet
2. A drawn CAD lug (`.part.hxon`) with self-declared exported parameters and both `DatumFrame` and `TopologyAnchor` named ports
3. A supplier STEP bearing (`.part.hxon` backed by hash-pinned `PinnedAssetFeature`) with authored ports and optional facet
4. A window that receives its wall as a declared host input

The gate passes when none of the four needs its own path in the inspector, assembly or codec, the lug, bearing and window build without MachineKit, an assembly with a missing package opens and saves cleanly, and a changed generator is detected from its blueprint hash. If one needs a special path, revise this model before migrating anything.

## Order of work

1. Run the prototype. Roadmap steps 8 and 9 continue unchanged. Treat `ProjectPartFamily` and the `.project.hxon` `family` block as temporary adapters: do not extend them, and remove them when the lug passes.
2. After the prototype gate passes, consolidate package boundaries in one structural pass: unify the pure-data core (`componentkit` + `projectkit` + `projectkit.authoring`), fold 1–3 file AEC micro-kits, retire `machinekit/authoring` and redundant `*.geometry` bridges, and split `machinekit` into a pure-data core plus component library packages.
3. Make coded assemblies placeable from HXON, then convert the XYZ stage.
4. Add connections and parts-list items to HXON, then split the gantry welder.
5. Try parameter structs on three different recipes, then migrate the rest through the adapter.
6. Decide how supplier code runs before accepting any. Launchers currently supply no external recipe registry, and a recipe hosted by a project draws nothing in the editor. The preferred route is a separate process or Wasm sandbox that returns blueprints.

## Alternatives considered

- **Keep `ComponentType` as the shared interface.** It works for mechanical recipes, but gives every other component mechanical policy, as `ProjectPartFamily` shows.
- **Haxeon only.** The editor would have to rewrite arbitrary code, and opening a design would run it.
- **HXON only.** It would grow loops, functions and catalogs, and become a second programming language.
- **Return solids instead of data.** This is simpler for generators, but needs the CAD kernel for every inspection and gives supplier code access to it.
- **Rewrite the existing machines in HXON.** Of 42 assembly classes scanned in the machines and examples, 31 contain loops. Some are simple grids that a pattern could replace. Where layout is calculated, HXON would keep only the results.

## Reconsider if

- Blueprints for large assemblies cost more to build and hash than they save.
- Real facets cannot be expressed as data or formulas.
- Generators need host measurements often enough that evaluation is no longer a single pass.
