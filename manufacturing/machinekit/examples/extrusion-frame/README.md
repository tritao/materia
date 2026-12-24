# Aluminium extrusion library

This example opens a 15-part Type-I slot-5 U-frame: three cut profiles, two
brackets, four slot nuts, four screws and two end caps. Accessories attach through
named assembly connectors. Select a component in Materia's Inspector to edit its
recipe; the project reconciles the saved recipe document when rebuilding.

```sh
./haxeon/scripts/haxeon build --project app/haxeon.toml
./app/run-built.sh --project=./manufacturing/machinekit/examples/extrusion-frame/materia.project.hxon
```

The Start page also lists **Aluminium extrusion frame** under **CAD & design**.
The example is a fixed layout, not a frame constraint solver: independent profile,
station, or accessory changes can require corresponding changes to other parts.

## Graphical browser

Open **Hierarchy → Add → CAD → Extrusion library…**, or run **Extrusion library…**
from the command palette. The docked browser provides search, series and part-type
filters, and a shaded preview of the generated geometry. Choose a result, enter
its cut length in millimetres, then use **Insert part**. **Repeat last** repeats
the last successful insertion, including its length, even after changing filters.
Accessories do not require a length.

Inserted parts are independent authored scene objects. Select a profile to edit
**Extrusion → Cut length** in the Inspector. Insertion, repeat and length edits
use the editor's Undo/Redo history; Save/Open preserves the CAD recipes. Place
parts with the existing viewport tools.

### Mounting nuts and brackets

Choose a slot nut or angle bracket, then **Mount to slot…**. Use the currently
selected profile, or choose **Pick profile slot in viewport** and click a side
face or slot. The picker works on both authored library profiles and generated
project profiles with extrusion recipes. Esc cancels picking.

The face, slot and **Distance from start (mm)** controls refine the location.
Double-width brackets select two adjacent slots and centre between them. The
local section preview shows the generated fit without changing the document.
**Confirm fixed slot mate** inserts the accessory and its mate as one undo step;
**Cancel / choose another part** leaves the document unchanged.

Mates retain the parent profile, face, slot and absolute distance from its cut
start in the accessory's recipe graph. They use the existing `AssemblyModel`
fixed-joint solver and survive Save/Open. Mounted accessories follow profile
movement and keep their distance when a profile is lengthened. A cut that would
strand an authored accessory past an end is rejected. A changed generated source
that invalidates a mate is reported in the accessory's **Mount status**.

The accessory Inspector exposes **Distance from start** and **Detach from slot**.
Detaching preserves its current world pose and restores free movement; Undo
reattaches it. Detach accessories before deleting their parent profile. The
slot-mount workflow accepts matching series, open faces and sufficient adjacent
slots; it rejects incompatible series and end overhang. For an end cap, choose **Mount to end…**, select **Start end** or **Finish end**,
or pick the cut face in the viewport. Only the cap matching the target section
can mount. Finish caps follow cut-length changes, and both ends orient their
pegs into the stock. End caps share the same preview, undo, save and detach
workflow; their end selector replaces the slot and distance controls.

Run the browser and persistence checks with:

```sh
./haxeon/scripts/haxeon run --project app/tests/extrusion-library.json
```

## Rectangular frame builder

In the library, choose **Build rectangular frame…**. Select a series and enter
outside width, outside depth and post height in mm. The builder uses a fully open
single-cell section and requires each dimension to be at least six grid units,
leaving space for the corner hardware. **Create new frame project…** uses the
normal unsaved-document prompt and asks where to save the generated `.mtrg`.
It opens that artifact as a new project; save the editor document as `.materia`
to retain later additions and assembly changes. Keep the `.mtrg` beside it.

The fixed-joint frame has 12 cut profiles, 16 corner brackets, 32 matching nuts,
32 metric socket screws and 8 end caps. Rails butt against the posts. Lower
brackets sit above their rails; upper brackets sit below them. Dimensions cover
the stock envelope; cap plates add 2 mm at both ends of the posts. Screw lengths
are chosen from common metric lengths to fit the generic bracket/nut stack.
The geometry and hardware are approximate and do not certify load capacity.
An open rectangular frame can be edited as a whole. Use **Edit current extrusion
frame…** in the command palette, or reopen the frame builder. It loads the current
profile, width, depth and height as the proposal. **Load current frame dimensions**
resets a draft proposal to the current design. **Apply to current frame** rebuilds
all members and hardware in one project undo step, retaining stable member IDs,
object names, finishes, authored parts and valid slot/end attachments. Selecting
a generated frame part also exposes **Frame width**, **Frame depth** and
**Post height** in the Inspector; these edit the whole frame rather than an
isolated member. Compatible
accessories keep their absolute stations; finish caps follow the new post ends.
The preview lists incompatible attachments, and applying is blocked until they
are repositioned or detached. Profile changes preserve the frame's world origin
and rotation; generic caps with matching series and section dimensions can remain
attached when changing between equivalent generic and supplier sections.

Undo/redo restores the whole design, and Save/Open retains the edited parameters
and regenerates the edited geometry. The original `.mtrg` stays unchanged; keep it
with the `.materia` document as its source reference. Earlier frame-builder
artifacts without parameter metadata are recognized from their stable assembly
and member identities. **Create new frame project…** remains available to create
a separate design. The frame's extrusion recipes remain mounting targets for
additional nuts, brackets and caps.

Scripts can use `new ExtrusionFrameBuilder(profile, width, depth, height).build()`
for a serializable `MachineAssembly`, or `.artifact()` for the editor scene.

## Motedis real-product catalog

Choose **Motedis product catalog…** in the library or command palette to browse
the supplier's actual product listings: profiles, hardware, bearings, shafts,
motors, belts, couplings and other machine-building parts. Search names, SKUs,
article numbers and structured attributes, or filter by supplier category.
Product details preserve the official SKU, article number, MPN, factual
properties, product page and CAD/drawing links. The snapshot covers products
listed in Motedis's public CAD/technical database; it does not claim to cover
shop products without a technical listing. Prices and stock stay on the shop.

After downloading and unpacking an official model, **Import STEP for this
product…** embeds both the chosen STEP and a product-identity snapshot in one
undoable scene edit. Save/reopen retains both. The Inspector shows the SKU,
article number, product link and whether CAD correspondence is verified.
User-selected STEP correspondence and mounting interfaces are explicitly
unverified. The two exact native profile matches have a separate insertion
action and retain the nominal-section verification described below. A generic
part is never relabeled as a supplier CAD model.

Project BOM CSV includes supplier, SKU, article number and product URL columns.
Imported supplier STEP parts contribute real purchasing identities. Native cut
profiles keep their configuration identifiers and expose the purchasing SKU
separately. Unspecified product material is left blank rather than guessed.
See the [catalog import workflow](../../tools/motedis/README.md) for source,
coverage-audit and offline-reproduction details.

## Cut list and BOM exports

Open **Cut list & BOM…** in the library. The live summary groups extrusion
profiles by section and cut length, with quantity and total length in mm.
**Export cut list CSV…** writes these rows and a total. **Export project BOM
CSV…** groups all itemized parts by part number, with description, quantity,
material and a total physical component count. Each export has its own file
chooser and writes only the chosen file. CSV uses quoted text fields and CRLF
records, including correct escaping of commas, quotes and multiline text.

The report reads current authored extrusion recipes and present generated
MachineKit occurrences, so cut-length edits, additions, deletions and undo are
reflected at export time. Objects without component recipes are counted and
reported as excluded; the exporter does not infer hardware from mesh shapes.
The cut list reports finished lengths, separately from the stock cutting plan below.
A default 400 × 300 × 300 frame has 12 cuts totaling 3680 mm
and a 100-part BOM. `ExtrusionSchedule` exposes the same aggregation and CSV
format for scripts and assemblies.

## Verified supplier hardware

Four real Motedis products have checksum-pinned mounting workflows:

| SKU | Article | Part | Source STEP in the official archive |
| --- | --- | --- | --- |
| 732 | S5IBR2020 | 20×20 I5 bracket | `Motedis_S5IBR2020.stp` |
| 4225 | S5ISMONM4G | Guided spring-ball I5 M4 nut | `Motedis_S5ISMONM4G.stp` |
| 155 | PTS5I20x20 | 20×20 I5 end cap | `Motedis_PTS5I20x20.stp` |
| 568 | PTS5I20x40 | 20×40 I5 end cap | `Motedis_PTS5I20x40.stp` |

Download the official CAD archive from the product entry, extract its STEP,
then choose **Import verified mounting CAD…**. A different product or revision is
rejected. The original solid remains self-contained in the saved project, in
its source coordinate system; no supplier CAD binary is bundled with Materia.
The ordinary **Import STEP for this product…** remains available for other CAD
revisions, with an explicit unverified status.

Select the imported part and run **Mount selected extrusion accessory…**.
Choose a profile or pick a slot/end, preview the actual source solid, and confirm.
This attaches the existing object with one fixed mate and one undo entry. It
supports parent movement, slot-distance edits, detach, undo/redo and save/reopen.
Finish caps follow cut-length edits. The source mounting frame maps the bracket's
screw-window centre or nut's screw axis onto the chosen slot station. Caps seat
their rim on the cut plane, with pins pointing inward. The 20×40 source cap is
centered and rotated into the library's 20-wide, 40-high convention. Its 6 mm pins
and the square cap's 5 mm pin set minimum insertion lengths. Source cap locating
tabs require open profile faces. BOM export retains the real SKU and article.

The [source manifest](../../tools/extrusion/supplier-hardware.json) pins the CAD
archive, STEP and dimensioned drawing, and records the source frame convention.
The bracket source has 18 mm legs, an 18 mm width, 3 mm walls, and nominal M4
clearance windows. Independent checks cover both windows and every slot on both
verified supplier profiles. The nut's source pilot bore is on its declared screw
axis; the nominal shoulder seats against the profile lip. Source end-clearance
bounds include the nut's asymmetric length about that axis. Both cap sizes are
checked on both cut ends, including section centering and seating-plane height.

The undeformed source solids have these measured nominal overlaps:

| Part | Overlap with profile (mm³) | Interpretation |
| --- | ---: | --- |
| Bracket | 0.02111184 | Locating-lug source discrepancy |
| Nut | 0.85883289 | Confined to the spring ball; nut body clears |
| 20×20 cap | 2.68911724 | Undeformed pin/tab press features |
| 20×40 cap | 7.21112047 | Undeformed pins/tab press features |

These measurements are retained in the source manifest and independent report.
The implementation does not deform or simplify the source solid. Verification
covers nominal geometry and mounting references; physical fit, spring preload,
manufacturing tolerances, material, screw engagement and load capacity remain
unverified. Generic profiles and hardware retain their approximation status.

Reproduce source and geometry checks from the repository root. Native checks
require the normal CadKit/OCCT build prerequisites; point `CADKIT_OCCT_DIR` at
your pinned OCCT install, or `MATERIA_CACHE_DIR` at the shared build cache if
it is outside the default checkout-relative location:

```sh
python3 manufacturing/machinekit/tools/extrusion/fetch_supplier_hardware.py --download
./haxeon/scripts/haxeon run --project manufacturing/machinekit/tests/extrusion/hardware-verification.json
./haxeon/scripts/haxeon run --project app/tests/haxeon.toml -- --only SupplierHardwareEditorTests
```

The focused source-dependent editor gate verifies checksum rejection, immutable
source geometry, fit previews, mounting, purchasing identity, history, saved
projects and the actual confirmation control. Source data and measured reports
stay under ignored `build/extrusion-supplier-research/`.

## Stock cutting and purchasing

The **Stock cutting plan** in **Cut list & BOM…** accepts available bar lengths
(comma separated, in mm), saw kerf, and the minimum useful remainder. The same
bar sizes apply to each profile independently; different sections never share
stock. Optional inventory uses `profile:length:quantity`, separated by semicolons,
for example `I5-1x1:800:2;I5-1x1:1200:1`. Use the exact profile IDs in the cut list.

The plan uses matching offcuts first, then greedily chooses the best-filled
stock size that fits the longest pending cut. It is deterministic, but does not
guarantee the mathematically optimal purchase. It shows the bars to buy, each
bar's cut sequence, kerf loss, scrap, and reusable remainders. A separating cut
consumes the full kerf; a piece exactly equal to the remaining bar requires no
cut. End trimming and machining allowances are not included. Impossible cuts
are rejected rather than silently overfilling stock.

**Export stock cutting plan CSV…** recalculates from the current project and
writes every bar and cutting sequence. The on-screen preview shows at most 100
bars. Planning inputs remain in the browser for the current application session;
they are not saved in the project. Entering offcuts or exporting a plan does not
consume inventory. `ExtrusionStockPlan` provides the same geometry-free planner
and purchasing summary for scripts.

## Library API

The reusable implementation lives in `machinekit.extrusion`:

- `ExtrusionCatalog` separates functional dimensions and provenance from geometry.
- `ExtrusionProfile` implements `StructuralProfile`, so it also works with
  `FrameAssembly`, cut lists and `ProfileMember`.
- `ExtrusionMember` adds a cut length, BOM identity, end frames and slot connectors
  to a serializable component recipe.
- `ExtrusionAccessory.nut()`, `.bracket()` and `.cap()` create compatible components.
- `ExtrusionLibrary` provides search, document insertion, repeat insertion and
  length changes with undo/redo. Materia exposes these through its docked
  graphical browser.
- `ExtrusionMount` validates slot fits, produces mounting frames and adds standard
  fixed assembly joints. Face and slot indices in this API are zero-based; the
  browser displays slot numbers starting at one.

There are six series: `I5`, `I6`, `I8`, `B6`, `B8` and `B10`. Each has six grid
sizes (`1x1`, `1x2`, `1x3`, `1x4`, `2x2`, `2x4`) and four additional single-cell
closed-face variants. There are 157 selectable configurations: 60 generic profiles, two nominal
supplier CAD profiles, 62 matching generic caps, 21 slot nuts and 12 brackets.

```haxe
var rail = new ExtrusionMember("I5-1x2", 500, 0.25);
var nut = ExtrusionAccessory.nut("I5", "M4");
var bracket = ExtrusionAccessory.bracket("I5", 1);
var cap = ExtrusionAccessory.cap("I5-1x2");
var matches = ExtrusionLibrary.search("40x80 slot 8", "I8", "profile");

var library = new ExtrusionLibrary(document);
var instance = library.insert("profile:I5-1x2", 500);
library.repeat();
library.changeLength(instance, 600);
document.undo();
```

The section is centred on XY and runs from `z=0` to the cut length. Faces are
`0 = +X`, `1 = +Y`, `2 = -X`, `3 = -Y`. Slots are numbered along the mounting
frame's local +X. Its +Y points out of the face and +Z follows stock length.
`slot-face-index` connectors sit at `station * length`, with station in `[0,1]`.
For arbitrary additional mounting positions, use `section.slotFrame(face, index,
distance)` and `MachineAssembly.addMemberConnector()`.

Nut and bracket `mount` frames are the identity. Cap `mount` uses CadKit's axial
frame convention: mate a cap to a member's `start` or `cap-end` connector. The
plain `end` connector remains available for other axial attachments. A bracket's
`cross-mount` seats the perpendicular rail; `screw-i` and `cross-screw-i` give
head seating frames. Double-width brackets centre between two adjacent slots;
add a corresponding member connector at that midpoint.

`openN` in single-cell designations is a face bit mask, e.g. `I5-1x1-open3`
opens +X and +Y; `open0` closes every face. Each closed face retains a sealed
internal slot chamber. Caps locate on the core bores and therefore also fit
closed-face profiles.

## Accuracy and verification

The functional dimensions were transcribed from the
[reference library's published table](https://gitlab.com/mwtr/freecad-extrusion-library/-/blob/main/README.md).
Generic rows are explicitly `Unverified` / `GenericApproximation`; Type-B
estimates remain estimates.
The geometry implementation is native Haxe/CadKit and ships no supplier CAD files.
The existing generic and MISUMI `TSlotExtrusion` APIs are separate and unchanged.

Generic internal construction uses tapered slot floors and cell bores, with solid
material between cells. Corners are square and Type-B lip slopes are simplified.
For generic rows, section area, mass and stiffness do not represent a supplier profile.
Simulation mass is computed from this approximate geometry; use independently
specified physical properties for engineering calculations. Generic accessories are
functional approximations, not product replicas; checksum-pinned imported hardware
is described above. Nut threads use the existing
fastener catalog's tap-drill diameter, and bracket holes its medium clearance.
Screw shanks therefore overlap the semantic threaded hole envelope by design.

### Nominal supplier CAD sections

Search **Motedis** in the browser to select `MOTEDIS-20x20-I5` or
`MOTEDIS-20x40-I5`. These distinct designations preserve existing generic recipes.
Their geometry reconstructs the complete nominal section boundaries from
[Motedis's CAD database](https://www.motedis.com/en/cad-database), including
circular corner/slot fillets, diagonal webs, bores and the rectangular profile's
central cavity. Lines and circular arcs remain analytic; this is not a sampled
polygon outline. The 20x40 source is rotated 90° into the library's 20-wide,
40-high convention. Both sections are centred on XY and cut along +Z.

Per-row metadata is `Nominal` / `ExactInterface`, scoped to width, height, slot
pitch, section boundaries, bores and section area. The Inspector displays the
source URL, verification date and limits. The pinned CAD section areas are
181.93618017 mm² and 328.82533698 mm² respectively. Normalized source solids and
reconstructed solids are independently compared for volume and symmetric
solid difference at a relative tolerance of 1 ppm. The 20x20 supplier section
is also available in the frame builder. Both retain editable cut lengths,
recipe persistence and compatibility with the existing mounting workflow.

The source CAD does not certify manufacturing tolerances, alloy, density, mass,
stiffness, load capacity or accessory specifications. Caps, nuts and brackets
remain generic functional geometry, including caps listed for a supplier
section. Calculated mass still uses the selected material's density. Verification
of nominal CAD geometry is not certification of a physical product.

The [source manifest](../../tools/extrusion/supplier-sections.json) records
product/CAD URLs, file names, dates, normalization and SHA-256 hashes of both the
ZIP and STEP. No original supplier CAD files are shipped. The generator checks
the hashes and rejects unsupported curves or disconnected wires before emitting
native Haxe section dimensions. From the repository root, reproduce the data and
run the independent source-solid comparison with:

```sh
python3 manufacturing/machinekit/tools/extrusion/extract_supplier_sections.py --download --check
./haxeon/scripts/haxeon run --project manufacturing/machinekit/tests/extrusion/supplier-verification.json
```

Downloaded inputs and the measured verification report stay under
`build/extrusion-supplier-research/`. The normal core suite also checks the pinned
section-area baselines, valid solids, cut-length scaling, accessory clearances,
metadata and recipes without network access.

Run the focused tests with a bootstrapped Haxeon and initialized dependencies:

```sh
./haxeon/scripts/haxeon run --project manufacturing/machinekit/tests/extrusion/haxeon.json
```

Checks cover connected valid solids, cut-length volume scaling, open-slot
connectors, accessory clearance throughout each series, the complete frame,
recipe and assembly round trips, document insertion, repeat, length edits,
undo/redo and invalid inputs. Editor checks also exercise fixed slot mates,
parent following, save/reopen, compatible series and cut-end clearance,
double-width brackets, generated-project CAD origins, confirm/cancel and detach.

## Release validation

Validated on 2026-10-16 for the extrusion-library branch. This is a local review
handoff; it does not publish a branch, create a remote PR or deploy a release.

| Requirement | Implementation | Verification |
| --- | --- | --- |
| Reusable extrusion library | Six series; 62 profile configurations including two supplier sections; 157 searchable profile/hardware configurations | `ExtrusionTests`: catalog counts, geometry, connectors, recipes and document persistence |
| Editor insertion and editing | Browser filters, previews, insertion, repeat and cut-length Inspector | `ExtrusionLibraryTests`: UI actions, validation, independent length edits, undo/redo and saved scenes |
| Assembly mounting | Picked slot/end placement; fixed mates; distance editing; follow parent; detach | Core and editor suites: open/closed faces, series, end clearance, parent movement, cap following and save/reopen |
| Whole rectangular frames | 100 parts, stable member IDs, width/depth/height/profile editing, preserved labels and attachments | Editor suite: validation, tilted root, profile changes, legacy artifacts, repeated history and full project reopen |
| Cut lists and purchasing | Live cut list/BOM with supplier identity; stock lengths, kerf, offcuts, purchases, waste and CSV | Editor suite: live changes, exclusions, CSV fields, impossible fits and deterministic varied material-conservation cases |
| Real Motedis machine catalog | 904 actual products with purchasing identity, categories, attributes and technical links; ordinary STEP import | Cached-source importer `--check` plus editor search/import/BOM/persistence checks |
| Nominal supplier geometry | Two reconstructed sections and four checksum-pinned imported hardware solids | Independent STEP volume/symmetric-difference checks, mounting-window/axis/end checks and source-dependent editor suite |
| Runnable example and application | Editable 15-part example; generated 100-part frame in the native editor | Example entry, application build and native frame capture |

Final gates passed:

- Core extrusion suite: **1,344 checks**.
- Extrusion editor regression suite: **4,196 checks**.
- Source-dependent supplier editor suite: **66 checks**, including the full
  saved-document reopen API, actual mount confirmation controls, and clearing
  document-specific mounting targets and cached source proxies on document replacement.
- Both native section reconstructions match pinned STEP solids within **1 ppm**
  volume and symmetric difference.
- Four hardware source archives/STEP files verified; two listed drawings verified.
  The two cap products list no separate drawing. Independent hardware checks
  cover screw references, nut body clearance, cap centering, both ends, actual
  end clearance and recorded nominal spring/press interference.
- Catalog source reconciliation verifies **904 products**, 905 linked product
  pages, 1 unavailable product, 1,355 product-linked listings, 2 unlinked listings,
  and all 40 declared index pages. The site's 1,958 declared files differ from
  its 1,357 observed file rows; this discrepancy remains in the snapshot.
- Application builds and opens/renders the 100-part frame without document errors.
  The saved-document and generated-project loader paths are tested separately.
- Complete branch diff passes whitespace checks; original supplier CAD, drawings,
  downloaded caches, build output and captures remain outside tracked source.

Coverage limits remain explicit in the UI and documentation: generic sections
and accessories are approximate; supplier verification is nominal geometry and
mounting references, not physical certification. The catalog covers the official
CAD/technical database, including machine dynamics products, rather than shop
items without technical listings. Most products use ordinary user-selected STEP
import; exactly two section recipes and four hardware imports have the additional
pinned verification paths. Stock planning uses a deterministic greedy heuristic,
with session-local planning inputs, and does not guarantee a global optimum or
consume an inventory database. Native verification requires the normal CadKit
and pinned OCCT build prerequisites.
