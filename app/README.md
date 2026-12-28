# Reference editor shell

Project-owned inspector controls and selection handlers use the [project UI extension protocol](docs/project-ui-extension.md).

This is the app-side integration example for the shared Haxeon UI widgets and
SceneKit. `src/Main.hx` composes:

- a persisted `DockWorkspaceModel` with Hierarchy, Perspective, Inspector,
  Console, and Telemetry panels;
- `TreeView`, the SceneKit perspective viewport, `PropertyInspector`, and `PlotView` panel content;
- one `CommandRegistry` shared by the toolbar, context menu, and command
  palette;
- right-click viewport context actions plus keyboard shortcuts for save, frame,
  and palette;
- a file-backed docking snapshot in the user's configuration directory,
  `~/.config/Materia/workspace.json` on Linux (override it with
  `REFERENCE_EDITOR_WORKSPACE`).

The editor starts with an empty scene in a perspective view. Use `--demo` to
load the two starter boxes, the BIM example, and sample telemetry.
Click an object in the viewport or hierarchy to select it; the yellow outline
tracks selection. A completed viewport click selects the hit part directly; repeated
clicks keep that part selected. Select an assembly in the tree to select its members.
Picking in 3D also highlights the corresponding Hierarchy row,
opens its ancestor groups and scrolls it into view without moving keyboard focus.
An active tree search is preserved, with the selected row included so it remains
reachable. Redraws preserve scroll position and manual branch expansion.
Generated assemblies are organized by their authored subassemblies. Each part
occurrence appears once under its owner; rigid bodies and moving joints do not
reparent parts. Assemblies show their part count and have an inspector with
Frame, Hide/Show, and Isolate actions. A part row acts on that occurrence only.
Double-click an assembly or part to frame it. Joint controls remain in **Machine**.
Older exports without ownership metadata appear under their root assembly until
regenerated. Saved visibility from the former body/Parts hierarchy is preserved
as individual part visibility; **Show all** clears it.

Edit Name, Position X/Y (metres), Width, Height, Colour
(`#RRGGBB`), or Visible in the inspector.
Use the eye at the right of a Hierarchy row, or press **Space** while that tree
row has keyboard focus, to show or hide it. Hidden rows stay selectable and use
muted labels; an open eye on a muted row means its own visibility is enabled but
an object or parent mask is hiding it. A dash in an open group eye indicates
that some descendants are hidden. Group changes include filtered-out and
collapsed descendants, preserving each child's own Visible setting and nested
group state. The search field and other text inputs keep their normal Space behavior.

The viewport toolbar's **Visibility** button opens the same hierarchy as a
checkbox popup. It stays open while toggling components and has its own expansion
and scroll state, independent of the scene tree's search and selection. Mixed
checkboxes indicate partially visible groups. Expand an assembly to control its
children; showing a hidden parent preserves child settings. **Show all** and
**Isolate selected** are also available in the popup. Escape or an outside click
closes it. Visibility controls remain available during simulation.

Right-click any scene-tree row for **Copy reference** or **Copy name**. A reference
contains the scene, source project/document and variant when available, readable
ownership path and exact occurrence/group/feature key. Copy name omits visibility
and count decorations. Both actions work during playback and in read-only projects.

Right-click an object or group for **Isolate selected** or **Show all**. Isolation
preserves hidden descendants when the selected row is a group; Show all clears
all visibility masks and enables every object's Visible setting. These actions
are undoable and saved with ordinary scenes and generated project overrides.
Visibility affects rendering and picking, independently of collision or simulation.
Click empty viewport space or the Scene root to clear object selection.

The focused visibility regression suite includes routed mouse/keyboard controls,
nested and filtered groups, undo, and scene/generated-project save/open:

```sh
./haxeon/scripts/haxeon run --project=app/tests/haxeon.visibility.json
```

Scene-row hover keeps geometry and labels retained; isolate glyphs repaint in place,
and informational hints wait for a pause. The hover regression reports timings and
checks that sweeping between rows reuses the submitted UI without layout:

```sh
./haxeon/scripts/haxeon run --project=app/tests -- --only SceneTreeHoverTests
# Exercise the complete editor with an existing generated scene:
./haxeon/scripts/haxeon run --project=app/tests -- --only SceneTreeHoverTests -- --artifact=/path/to/scene.mtrg
```

Perspective rendering uses the displayed viewport dimensions for the camera,
overlays and pointer input. The GPU texture is capped at 2048 pixels per axis;
that resolution limit does not change the camera aspect ratio. Window and dock
resizes refresh the image even when the capped texture dimensions stay the same.
The focused resize/input regression covers wide, tall and fractional layouts,
selection, hover, dragging and cursor-anchored zoom:

```sh
./haxeon/scripts/haxeon run --project=app/tests/haxeon.viewport-coordinates.json
```

Studio lighting uses a directional key with restrained fill and a darker lower
hemisphere so recess walls read distinctly. The perspective viewport adds subtle
screen-space ambient occlusion within 25 mm and broadens highlights with a
studio roughness floor. The Soft preset reduces occlusion and softens highlights
further. These are display settings; authored part materials are unchanged.
Collision and near-distance indicators use an RGB tint below selection and hover.
They retain each surface's material, opacity, alpha mask and textures, including
cosmetic thread meshes. Clearing an indicator restores the original colour.

Occlusion affects indirect light on opaque geometry, preserves transparent
backgrounds, and ignores blended/masked surfaces as occluders. It uses visible
depth, so hidden surfaces and subpixel recesses cannot contribute.

CAD display defaults to **Feature edges**. The viewport's edge-display button cycles
through **All edges**, **Shaded**, and **Feature edges**. Feature display suppresses
an edge only when both sides of its tessellated boundary have matching surface
normals (within one degree); uncertain, open, sharp and non-manifold boundaries
stay visible. All edges restores every original edge ID for inspection. The
setting changes the display only, including newly published CAD geometry, and
does not edit the document, CAD shape or simulation geometry.

The focused regression covers smooth splits, sharp/open boundaries, a cylinder's
periodic seam and end rims, restored selection IDs and scene revision isolation:

```sh
./haxeon/scripts/haxeon run --project=app/tests/haxeon.feature-edges.json
```

## Working with HXON documents

Use **Open** to load a design. **Ctrl+T** creates a tab, **Ctrl+Tab** switches
tabs and **Ctrl+W** closes one when more than one is open. Closing a modified
document asks whether to save its changes. Closing the window checks inactive
tabs too.

- [Buildings](../aec/ARCHKIT.md) open in the 2D plan and 3D viewport. The Code panel
  edits the same document. If an edit is invalid, the last accepted building
  stays visible and Save leaves the file untouched.
- [MachineKit assemblies](../manufacturing/machinekit/tests/authoring/motor-mount.hxon) open
  for inspection. Select occurrences or hide groups in the hierarchy. The
  recipe owns placements and the editor keeps the source read-only.
- Parts use the dedicated `.part.hxon` extension and the feature timeline below.

Opening a `.project.hxon` generator project through **Open** asks for approval before
running project code. Only approve projects whose code and dependencies you
trust. A changed scene or manifest requires a fresh review. Launching with
`--project` is an explicit request to run the selected project. See [ProjectKit](../core/projectkit/authoring/README.md) for the manifest format and migration instructions.

## Creating a design project

On the desktop Start page, select **Building**, **Assembly** or **Part** under **New project from template**. Choose a project name and folder. For example, saving a part project as `Workshop.project.hxon` also creates `Workshop.part.hxon` in the same folder and opens it for editing. Both filenames must be available.

| Template | Startup design | File suffix |
| --- | --- | --- |
| Building | Empty ground floor with exterior and partition wall types | `.building.hxon` |
| Assembly | Motor fixed to a mounting plate (read-only 3D view) | `.assembly.hxon` |
| Part | Pivot lug with a sketch and extrusion | `.part.hxon` |

To start with an existing HXON design, choose **New project...** and select the file. Save the project in the design's folder or a parent folder. For example, choose `parts/lug.part.hxon` and save `Workshop.project.hxon` beside the `parts` folder. Materia adds the `.project.hxon` suffix if needed and refuses to replace an existing file.

The project opens with that design as its startup document. The original file stays in place. Use **Documents → Link existing…** to link other designs under the project folder.

## Publishing and inserting a CAD family

Open a saved project part in millimetres with a material. In the Inspector, expand **Publish family**, select the literal lengths that assembly users can override and optionally add the **Base face connector at origin**. Choose **Publish**. Materia saves the [family declaration](../core/projectkit/authoring/README.md#part-families) in the project file. Formulas stay in the part. The fixed connector named `base` faces down the local Z axis.

Open a recipe assembly in that project, select the assembly root and choose **Insert family…** in the Inspector. The new occurrence starts at the origin. Repeated insertions can overlap until you move them. The first insertion adds the recipe declaration and a shared type when needed. Later insertions reuse the first type with literal values. Undo removes the entire insertion in one step. Save the assembly to keep it.

**Insert part…** still creates a plain link. Saving changes to a part refreshes its dependent assemblies. Published inputs are fixed in the Inspector. To change the declaration, edit the project source and reopen it. Hosts with explicit recipe lists manage their own approvals.

## Using a project part in an assembly

Open [linked-parts.project.hxon](../linked-parts.project.hxon) to see two instances of one pivot lug, spaced 100 mm apart. The [assembly source](examples/lug-pair.assembly.hxon) refers to the part by its project link ID. Select **Insert part…** in the Inspector and choose **Pivot lug** to add a third occurrence. A translucent orange preview of the part appears at the assembly origin. It hides while you pick a mating cylinder. Drag the arrows and yaw ring to position it. Snapping and typed coordinates work during a drag. Release to keep that adjustment in the preview, or press Escape to discard the current drag. Choose **Place part** to insert and select the occurrence at that pose in one undoable edit. Choose **Cancel placement** or press Escape with the viewport focused between drags to discard the preview.

During insertion or a placement handle drag, the viewport marks interfering parts in red. The Inspector names the parts involved and flags incomplete checks. Surface contact is fine. Shared volume above the allowed tolerance is a warning, and you can still place the part. This checks sampled poses against the other assembly occurrences, including hidden ones. When dragging a linked part that other parts follow, pause briefly to see their solved positions. The check includes overlaps within the moving group and between moving and stationary parts. Continuing the drag clears that result until you pause again. Use **Check interference** for a full check of the committed assembly.


During an axis drag, press **G** for a one-time alignment or **P** to keep a face mate. Point at a flat outer face and optionally type the clearance in millimetres. A pending mate hides its axis arrow. Release it in the Inspector to keep the current position and free the axis. Release X and Y mates before changing yaw. A Z mate allows rotation.

To line up a bore or shaft, choose **Mate cylinder…** and select a cylinder on the new part by diameter and local centre (in millimetres). Click a cylindrical wall on an existing part. The preview rotates and moves onto the cylinder axis, including tilted bores. Press Escape to cancel just the pick. **Release concentric mate** preserves the solved position and orientation and frees the transverse axes and yaw.

Drag the remaining arrow to slide along the bore. Its label tells you which world coordinate controls travel. On a tilted bore marked Z, entering 10 sets the part origin to Z = 10 mm and adjusts X and Y to keep the cylinders aligned. A face mate can fix the travel coordinate if the rotated part has a compatible flat outer face. Release any face mate driving a transverse coordinate before aligning the cylinders.

Before choosing **Place part**, use **Enter from** to reverse the insertion direction and **Twist (°)** to rotate around the bore. Enter a signed **Axial offset (mm)** to lock travel, then choose the **Parent end** and **Child end** to measure between. Zero locks the selected ends together. If a face mate already controls travel, release it before setting an offset. **Free travel** keeps the current position. **Free twist** returns to the twist determined by the original placement.

These controls update the preview. **Cancel placement** discards all the changes. **Place part** commits the occurrence and all pending mates in one undo step.

To add a part from another file, first use **Documents → Link existing…** to make it available in the project.

In HXON, each occurrence points at a project document. Its optional placement points at the occurrence.

```hcl
linkedPart "Left lug" #c1 { document = "b1" }
placement #d1 { member = "c1" x = -50mm }
```

Look up `b1` in the project manifest. Give each occurrence and placement its own ID. Renaming a link keeps its references intact. Remove all occurrences before unlinking the part.

Saving a part in Materia refreshes its occurrences in open assemblies with no pending edits. If an assembly has pending edits, Materia retries the refresh when a save, undo or redo returns the assembly to its saved state. A successful refresh starts a new history for that tab. If a pattern draft is open, apply or cancel it first and save. Unsaved edits stay in the part tab. If a rebuild fails or the assembly or its manifest changed on disk, the assembly keeps its previous geometry and displays a warning in the inspector. A save checks the last known text of the design and each variant layer. Use **Save As** to recover a local edit if only the active file changed. If a base changed, reopen the variant before editing. Linked assemblies save to their original paths only. Reopen the project to load external changes. Closed assemblies read the latest saved parts when opened.

Select an unmounted linked part in the assembly viewport. Drag a red X, green Y or blue Z arrow to translate along a world axis. Drag the purple ring to rotate about the part’s placement origin around world Z. Free dragging previews the selected part in 0.1 mm or 0.1 degree increments. Orbit to reveal axes or a ring viewed edge-on.

- Press **G** during an axis drag to align opposing outer faces. Point at a flat outer face perpendicular to the drag axis. Materia finds the moving part’s opposite outer face and aligns the two planes. Leave the gap empty for flush alignment or type a nonnegative clearance in millimetres. Press **G** again to return to ordinary placement. Releasing without a compatible face cancels the edit. The other axes stay fixed, so the faces may be offset sideways. Saving records the resulting placement without a persistent constraint.
- Press **P** during an axis drag to keep the alignment as a face mate. Pick the same kind of face and optionally type a gap. The mate owns that axis, so its arrow disappears. Select the driven part and use **Release** in the inspector to restore a free coordinate at the current position.
- Hold **Ctrl** during an axis drag and point at another visible component. A teal marker identifies the surface point, nearby edge, or projected bounding-box centre under the pointer. The moving part’s origin takes that point’s coordinate on the dragged axis. The other coordinates stay fixed. This saves a placement without adding a persistent mate.
- Enable **Snap** to align coordinates to the viewport grid and yaw to 15° increments. Hold Shift during a drag for 1 mm or 15° snapping. Hold Alt after starting a drag to bypass snapping.
- Outside gap mode, type an absolute coordinate in millimetres or a yaw in degrees. For example, typing `-62.75` on X places the origin at −62.75 mm. Typed values override snapping. Backspace clears one character at a time and returns to pointer control when empty.
- Press Enter or release to commit one undoable edit. Escape cancels. Releasing with an incomplete number cancels the edit.

Select a directly linked part to see which motions its mates leave free relative to its parents. X, Y and Z indicate translations. RX, RY and RZ indicate rotations. A concentric mate can leave a slide or turn along its bore. A declared joint gets a separate motion label. The count excludes joint motion and ignores collisions and limits. A rotation can still invalidate a required flat support. **Direct edits** lists the placement controls, with formula-driven coordinates marked HXON.

To retarget an existing face mate, select its child and choose **Pick parent face**. Pick a flat outer face with the indicated axis and side. The gap stays unchanged. An incompatible face leaves the picker active for another try. Escape cancels the pick, and Undo restores the previous parent.

Expression-driven axes have no drag control. A first edit adds a placement block if needed. Save writes the original assembly HXON file and preserves comments and unrelated fields. MachineKit recipe members remain read-only. Fixed mates and purchase BOM lines apply only to MachineKit recipe members.

### Mounting one linked part on another

Select the part to mount and choose its **Linked part parent** in the inspector. The part stays where you placed it. Moving or turning the parent now carries the part with it. Choose **Parent · World** to detach at the current position and orientation. Each change is one undo step.

In HXON, an optional `parent` on a placement makes its distances and angles local to that part. Here the tool sits 20 mm along the carriage’s X axis and turns 30 degrees around its local Z axis.

```hxon
linkedPart "Carriage" #c1 { document = "b1" }
linkedPart "Tool" #c3 { document = "b2" }
placement #d9 { member = "c3" parent = "c1" x = 20mm yaw = 30deg }
```

Both parts must be active direct links in the same assembly. You can chain mounts, including on a sliding or rotating parent. The arrows follow the parent’s solved X, Y and Z axes. The ring turns the mounted part about an axis parallel to the parent’s Z axis through the mounted part’s placement origin. Hold **Ctrl** to project a snap target onto the dragged axis. Type an absolute local value during a drag, or use the inspector to edit X, Y and Z in millimetres and roll, pitch and yaw in degrees. Each formula-driven field stays protected. Each committed edit takes one undo step.

Detach the part before using world placement or **G** and **P** face alignment. Release conflicting face and concentric mates before mounting a part, and use **Seed axes** for its patterns. Detach followers before removing or suppressing their parent.

### Patterning a linked part

Open [pattern-lugs.project.hxon](../pattern-lugs.project.hxon) to see a row and a ring of pivot lugs. The [assembly source](examples/pattern-lugs.assembly.hxon) declares each pattern from a `linkedPart` seed.

```hxon
linearPattern "Row" #f1 { seed = "c1" count = 5 dx = 45mm suppress = [2] }
circularPattern "Ring" #f2 { seed = "c2" count = 4 angle = 90deg centerY = 140mm }
```

- `count` includes the seed and runs from 1 to 100. The seed is unchanged.
- Copies are numbered from slot 1 and identified as `f1/1`, `f1/3` and so on. `suppress` omits slots without renumbering the others. Changing `count` or the step keeps the IDs of the slots that remain.
- **World axes** is the default when `space` is omitted. A step along X stays parallel to world X when the seed turns.
- **Seed axes** (`space = "seed"`) measures steps, axes and centres in the seed’s local frame. Copies move rigidly with the seed. For example, a 50 mm step along local X turns with the part when you rotate it.
- A linear pattern steps each slot by `dx`, `dy` and `dz` in millimetres.
- A circular pattern turns each slot by `angle` from the one before, about the selected `axis` (`"x"`, `"y"` or `"z"`, default `"z"`) through `centerX`, `centerY` and `centerZ`. Positive angles turn anticlockwise seen from the positive axis. Copies turn with the ring. An angle that would put a copy back on the seed is refused.
- Copies follow the seed's solved position, including its face and concentric mates. Pause briefly during a drag to preview the copies and check for interference.
- Each copy is selected, listed and checked for interference separately, under a group named after the pattern. Like the seed, copies are linked parts, so they add no purchase BOM lines.

Only directly linked parts can be seeds, so recipe members such as screws cannot be patterned. A pattern cannot be a seed. Copies cannot be edited, placed or mated independently. New patterns on a sliding or rotating joint default to **Seed axes**. Before adding a joint to an existing seed, switch all its patterns to **Seed axes** and check the preview. Changing the coordinate frame can move the copies. Remove a seed's patterns in HXON before removing the seed.

#### Editing patterns in the inspector

Select a linked part and choose **Add linear pattern** or **Add circular pattern**. To edit a pattern, select its seed, one of its copies or its group in the hierarchy, then choose **Edit pattern**. Choose **Pattern space**, set the count, step or axis, centre and angle, and suppress or restore individual slots. A group stays in the hierarchy when all of its copies are suppressed.

Orange outlines show where the copies will go while you type. **Apply pattern** writes the changed fields as one undo step. **Cancel pattern** discards them. Selecting something else or changing the assembly, including undo and redo, also discards them.

- The outlines are the seed's bounding box in each slot. The solid copies do not move until Apply.
- The preview checks only the pattern's own rules. Other errors are reported on Apply.
- A field set by a formula is shown read-only and kept as written. A formula `suppress` list cannot be toggled.
- Lowering the count drops the suppression of slots that no longer exist.
- The inspector does not rename or delete patterns or change a seed. Edit HXON for those.

### Linking a whole assembly

Open [nested-parts.project.hxon](../nested-parts.project.hxon) to see two rows of lugs. [Its root assembly](examples/lug-rows.assembly.hxon) places the [lug pair](examples/lug-pair.assembly.hxon) twice by project link ID.

```hxon
linkedAssembly "Front row" #e1 { document = "c1" }
placement #d1 { member = "e1" y = -40mm }
```

Each part has a path. For example, `e1/c1` is part `c1` of the assembly placed by `e1`, and deeper links add segments. Placements compose from the outside in. Selecting a part selects it under its top-level `linkedAssembly`. Saving the open assembly writes only its own file, and saving a linked assembly rebuilds the open assemblies that use it.

Select a linked part to see **Quantity in assembly** in the inspector. It counts every active occurrence of the same project part, including direct placements, pattern copies and nested parts.

- A linked assembly may contain only `linkedPart`, `linkedAssembly` and `placement` blocks. Mates, joints and generated hardware are refused.
- Mates, joints and drag handles do not apply to a linked assembly or the parts inside it. Place it with the inspector or in HXON, or edit the linked file.
- At most 16 path segments and 1000 nested occurrences. Cycles, missing links and empty linked assemblies are refused, and the previous assembly stays open.
- As with a `linkedPart`, the parts add no purchase lines.

#### Inspecting relations

Select an occurrence with a mate or pattern in the 3D view or Hierarchy. **Relations** in the Inspector shows the parts it **Depends on** and the parts it is **Used by**. Select a counterpart to follow the relationship. A pattern with several active copies opens its group in the Hierarchy. Suppressed copies are omitted.

The list uses the accepted assembly. Its order has no effect on placement. A prismatic or revolute joint appears with its concentric mate. **May affect** counts direct dependents, then any others reached through them. Each occurrence is counted once across all axes, so a change along one axis can move fewer parts. Navigation leaves the design and undo history unchanged.

#### Suppressing, replacing and removing linked parts

Open [lug-options.project.hxon](../lug-options.project.hxon). Select **Middle lug (suppressed)** in the hierarchy and choose **Restore part**. The middle lug reappears at its saved placement. Select **Right lug** and change **Reference** to **Pivot lug** to remove the extra drill hole from that occurrence. Undo twice to return to the original arrangement.

- **Suppress part** writes `suppressed = true` on a top-level `linkedPart`. The ID, placement and project link stay in the assembly. The part leaves the viewport, interference checks and quantities, including in assemblies that link this one. **Restore part** writes `false`. A formula driving suppression is editable in HXON.
- Keep at least one active occurrence. Remove or redirect a dependent mate or pattern before suppressing its endpoint or seed. To omit just one pattern copy, edit its slot in the pattern.
- **Reference** appears when the project offers another part. It changes the selected occurrence's document and keeps its ID, label and authored relationships. Check **Relations** for dependents. Replacing a pattern seed also changes its copies. The editor rebuilds the proposed assembly and refuses an invalid part or an unsatisfied mate. Check the resulting fit before saving.
- **Remove part** deletes the selected occurrence and its placement from the assembly. It leaves the part file and its project link intact. You can also remove a suppressed occurrence from its hierarchy row. Resolve any mates, patterns or formulas that still need the occurrence or its placement first. The assembly must keep at least one active occurrence.
- Restore a suppressed part before replacing it. For a nested part, open the assembly that defines it. Each successful change takes one undo step. Only **Save** writes the assembly file.

#### Editing links in the inspector

Open an assembly from its project, for example `nested-parts.project.hxon`.

- **Insert assembly** adds a `linkedAssembly` for another assembly document in the project, at the origin. It may cover parts that are already there until you move it.
- Select a nested part, or its group in the hierarchy, to edit the top-level link that places it. **Reference** points the link at another assembly and keeps its placement.
- **X**, **Y**, **Z** (mm) and **Roll**, **Pitch**, **Yaw** (°) write its `placement`. Press Enter to apply.

Each change is one undo step, and only Save writes it to the file. Inserting, replacing or removing a link reads the saved versions of all documents the assembly still references. Saved changes to other links can appear at the same time. Cycles, missing or unsupported documents and a changed project manifest are refused with the reason, and the assembly stays as it was. If several links name one broken document, repair that file or edit HXON before repointing the links.

Use HXON to remove or rename a linked assembly. Linked assemblies have no drag handle. Values written as HXON formulas are read-only. Deeper links are edited in their own file. Only documents already in the project can be linked. All assembly documents are listed, including ones that will be refused. If the assembly has unsaved changes, Materia postpones a linked file refresh until the assembly returns to its saved state.

### Checking interference

In an open assembly, choose **Check interference** in the inspector or the command palette. It measures the volume that each pair of parts shares at the current positions, including hidden parts. Select a result to highlight the pair.

- A pair is reported when it shares more than 0.001 mm³. Touching faces are clear.
- Parts generated by a MachineKit recipe keep MachineKit's allowances. For example, a screw may share volume with the part it is mated to. An engagement that no mate declares is reported, such as a screw mated to a plate that threads into a motor behind it. Linked parts have no allowances.
- **Incomplete check** means a part had no solid or an intersection failed. Those pairs are not clear.

The result is advisory. It is not saved or added to undo history, and any edit, undo, redo, reload or placement drag discards it. Run the check again afterwards. It does not check motion between positions or clearances. The editor waits while it runs, which can take a while for large assemblies.

### Editing a component in an assembly

Open the design project, select a directly authored recipe occurrence and choose **Edit component** in the inspector. Edit a value and press Enter to stage it. The scene keeps its accepted geometry until **Apply** rebuilds the assembly. One undo restores the entire edit. **Cancel** discards the draft. Changing the selection ends the draft, so apply any changes you want to keep first.

An override belongs to the selected occurrence. Clear **Override** for a field and apply to restore its inherited value. Formula-controlled fields are read-only. Save writes the accepted HXON revision to the assembly file.

Hosts can pass a `recipeRegistry` to `ReferenceEditorApp` or `ProjectDocumentSession`. The selection applies to HXON recipes across that host’s tabs. If a family is missing, add it to the host registry and reopen the project. The editor never installs providers from a document. See the [supplier example](tests/provider-fixture/src/Shim.hx).

### Placing motor mounting screws

In a recipe assembly opened from a design project, select a motor plate that is mated to its motor. The inspector shows **Socket head cap screw**. Choose a free seat and a length, then choose **Place screw**. The size is the motor flange's thread. Lengths are the ISO 4762 preferred lengths that pass the [motor mount checks](../manufacturing/machinekit/authoring/README.md#motor-mount-validation): minimum engagement, remaining tip clearance and threaded length.

Each placement adds one screw occurrence and its fixed mate to the HXON source, as one undoable edit. It declares the screw recipe if the file has none, and reuses a screw type with the same size, length and property class (12.9). A type whose values are formulas is reused only on a plate that already uses it. Other source text, formulas and comments stay as written. The screw joins the purchase BOM once. **Save** writes the assembly and refuses if the file changed on disk.

Limitations:

- Screws go only into the motor bolt holes (`bolt1`, `bolt2`, …) of a motor plate on a tapped motor. A drilled flange takes [through bolts](#placing-through-bolts-on-a-drilled-motor-flange). Profile rail holes and other parts are not supported.
- No picking of holes or connectors in the viewport, and no thread is inferred from geometry.
- One screw at a time, with no property class choice. To remove or change a saved screw, undo or edit the HXON.
- Assemblies opened outside a design project, and generated scenes, do not offer the action.

### Placing through bolts on a drilled motor flange

Select a motor plate that is mated to a motor with a drilled flange, such as a Leadshine servo. The inspector shows **Through bolt and nut**. Choose a free seat, then choose **Place bolt stack**. [servo-mount.hxon](../manufacturing/machinekit/tests/authoring/servo-mount.hxon) works as the entry document of a design project.

The stack is an ISO 4762 screw (12.9) with its head on the plate, an ISO 7089 washer under the head, a second washer behind the flange and an ISO 4032 nut. There is nothing to choose:

- **Size** is the screw the flange names, otherwise the largest whose medium clearance hole fits the flange hole. A 6.5 mm hole therefore takes M5.
- **Length** is the shortest ISO 4762 preferred length that passes the plate, flange, both washers and the nut with two pitches to spare, without the unthreaded shank reaching the nut. `JointFasteners` selects it.

One placement adds the four parts and their fixed mates as one undoable edit, and each joins the purchase BOM once. Recipe declarations and types are reused or added as for screws. The washers seat on the plate's `bolt1`… and `nutSeat1`… connectors. A later edit that leaves the screw too short is refused. Undo the stack first.

The inspector explains why placement failed in these cases.

- The flange does not state its hole diameter or thickness, or declares both a thread and a hole.
- The hole is too small for the screw the flange names (the 5.1 mm holes of the drilled NEMA 23 steppers against M5).
- No compatible length, washer or nut is available.
- The plate edge is too close to a hole for the washer, or the hole already holds hardware.

Run **Check interference** for overlaps. Automatic selection checks geometric fit only. It does not verify tool access, clearance behind the flange, preload or nut strength compatibility. Washers and nuts cannot be chosen, and a stack is removed by undo or by editing the HXON.

### Making a concentric mate a prismatic joint

In a linked assembly opened from a design project, a concentric mate with a **Twist** and no **Offset** leaves its part one motion: sliding along the hole. Select the part and choose **Make Prismatic joint** (command `assembly.convert-to-joint`). Nothing moves. The editor adds one declaration to the HXON source, as one undoable edit:

```hxon
prismaticJoint #e2 { mate = "e1" }
```

The concentric mate stays. It still places the part, follows geometry changes and defines the axis. The inspector's **Position** field adds `position = 12mm`: the distance along the hole line from where the source places the part, positive toward the positive travel coordinate. Undo, redo and **Save** work as for other source edits. The published assembly has a prismatic joint from the mate's parent to the part.

Limits:

- A concentric mate that can only turn converts to a [revolute joint](#making-a-concentric-mate-a-revolute-joint) instead. Face mates and fully constrained parts are not offered.
- The part's placement is now the joint's zero, so it cannot be dragged or typed. Its travel coordinate keeps its value or formula. That coordinate is a world position: moving the parent along the hole does not carry the part with it.
- Face and concentric mates cannot use the jointed part as their parent, and a face mate must not drive its travel coordinate.
- See [joint limits, removal and dragging](#joint-limits-removal-and-dragging).

### Making a concentric mate a revolute joint

A concentric mate with an axial **Offset** and no **Twist** lets the part turn in the hole without sliding. Select the part and choose **Make Revolute joint** (the same `assembly.convert-to-joint` command). Nothing moves. The editor adds a single HXON declaration.

```hxon
revoluteJoint #e2 { mate = "e1" }
```

The inspector's **Angle** field sets the turn about the hole line from the orientation the source gives the part, counterclockwise when looking back along the positive travel coordinate. The line may be tilted and need not pass through the part's origin. The published assembly has a revolute joint from the mate's parent to the part. Undo, redo and **Save** work as for other source edits.

- The part's placement and the mate define the joint's zero, so the placement cannot be dragged or typed.
- Face and concentric mates cannot use the jointed part as their parent.
- See [joint limits, removal and dragging](#joint-limits-removal-and-dragging).

### Joint limits, removal and dragging

Use millimetres for slide limits and degrees for rotation limits.

    prismaticJoint #e2 { mate = "e1" position = 10mm lower = 0mm upper = 40mm }
    revoluteJoint #e3 { mate = "e4" lower = -90deg upper = 90deg }

Edit them in the inspector's **Lower limit** and **Upper limit** fields. Clear a field to remove that limit. The lower limit must be below the upper one, and the current coordinate must lie between them. An edit that breaks either rule is refused, so setting a limit never moves a part. The published assembly joint carries the limits. A bounded revolute joint keeps accumulated turns (400° stays 400°).

Select the jointed part and drag the orange arrow along its line, or the orange ring around it. The part previews during the drag and stops at the limits. Release writes the coordinate as one undoable edit and **Escape** cancels. Type a number during the drag and press **Enter** for an exact value; a value outside the limits is not accepted. With grid snapping on, slides snap to the grid spacing and turns to 15°. An edit or undo during a drag drops it.

**Remove joint, keep pose** deletes the declaration and keeps the mate. It writes the position into the part's travel coordinate, or the turned orientation into its roll, pitch and yaw. When an expression drives a value that would have to change, the removal is refused. **Remove joint and reset to zero** returns the part to where the mate alone puts it and leaves the placement as written. Removal also drops the joint's limits, including any limit formulas.

- A coordinate written as an expression has no drag handle and its joint cannot be removed from the inspector. Edit it in HXON.
- During a slide or turn, the viewport marks interference in red and the inspector reports overlapping parts or incomplete checks. Mounted parts and seed-space pattern copies follow the jointed part. These warnings sample individual poses and allow you to continue through an overlap. The authored joint limits still stop the handle.
- There is no handle when its line is seen end-on (slide) or its ring edge-on (turn). Joint drags have no face or edge snapping.

### Persistent face mates

Inside an assembly, this constraint keeps the bottom of linked occurrence `c1` 2.5 mm above the top of `c2` when either part changes.

```hxon
faceMate #f1 {
  parent = "c2"
  child = "c1"
  axis = "z"
  side = "max"
  gap = 2.5mm
}
```

Select the driven occurrence to edit its mates in the inspector. Each mate shows its HXON ID and solved position. Choose a parent, axis or parent face to rebuild immediately. Enter a nonnegative gap in millimetres and press **Enter** to apply it. Each successful change is one undo step. Changing axes preserves the solved position on the old axis. Coordinates driven by another mate or a formula are unavailable. Edit formula-backed mate fields in HXON.

If an edit fails, the inspector reports the conflict and keeps the previous assembly. For a missing support, choose a side with a flat outer face. For a cycle, change the parent or release a mate in the reported chain.

The parent side is the minimum or maximum outer plane (`min` or `max`) along a world axis. The child supplies the opposite plane. The solver finds these planes again from the current CAD geometry on every rebuild. It rejects missing flat supports, negative gaps, duplicate drivers and cycles along an axis. Omit the driven coordinate from the child's `placement` block. Other axes remain independent. This constrains plane separation only. It does not check lateral overlap or collisions with other components.

### Concentric mates

In the assembly inspector choose **Concentric mate**. Pick the cylindrical wall of the parent hole or shaft, then a cylinder on the linked part to move. The part turns through the smaller angle needed to align the centre lines. Opposite directions already count as aligned. By default the mate leaves twist unconstrained. It does not check the fit.

HXON stores both persistent CAD face names in a `coaxialMate` block. Its `axis` is the world coordinate with the largest component along the parent centre line at creation. For example, when a bore tilts 30° from Z toward X, moving the child 10 mm in Z also moves it about 5.77 mm in X. For a compatible flat support, a face mate can drive the independent coordinate instead. If the bore later turns perpendicular to the stored axis, release and recreate the mate before changing the angle.

The `placement` angles are applied as roll about X, pitch about Y, then yaw about Z. **Release concentric mate** records the solved orientation and transverse coordinates while preserving any axial mate. An expression that would need rewriting prevents release. Missing or ambiguous faces, conflicting drivers and dependency cycles stop regeneration.

#### Setting insertion depth

Select the moving part. **Enter from** chooses the side of the bore using the travel axis sign. For example, on a tilted Z bore, **+Z** means the end with the higher Z coordinate. Switching to **−Z** turns the moving part end-for-end about its transverse reference, preserving the twist angle. With travel free, the part origin keeps its travel coordinate. Set **Axial offset (mm)** and press **Enter** to position it relative to the selected ends.

By default, the parent **Entry** is the opening on the selected side and the child **Leading** end is the tip facing into the bore. Zero brings these ends together. Positive values leave a gap and negative values insert the tip. Use parent **Exit** to measure from the opposite opening, or child **Trailing** to measure to the back of the selected cylinder. The solver measures the trimmed cylindrical faces along the bore and recomputes their limits after resizing. Changing the reference ends can make the solids overlap even with a positive offset. The mate does not check for collisions.

For example, these fields inside a `coaxialMate` place the tip 4 mm beyond the opposite opening when inserting from the negative side.

```hxon
entrySide = "negative"
parentEnd = "exit"
childEnd = "leading"
offset = -4mm
```

Omitting the three choices gives `"positive"`, `"entry"` and `"leading"`. An offset replaces the child's literal travel coordinate. A face mate or expression already driving travel must be released or edited first. **Free travel** removes the offset and restores a literal coordinate at the current position. It keeps concentric alignment, insertion choices and any twist lock.

#### Locking twist

Select the moving part, enter a signed angle in **Twist (°)** and press **Enter**. The angle follows the parent as it rotates. The bore centre lines remain coincident and the existing travel coordinate stays independent. Choose **Free twist** to return to the orientation derived from the original placement. **Release concentric mate** instead preserves the current pose and removes the entire constraint.

In HXON, add `twist = 30deg` to the `coaxialMate` block. An omitted field leaves twist free. An explicit `0deg` aligns the two reference directions. Each reference is the part's local X direction projected perpendicular to its bore, with local Y used when X runs along the bore. Positive angles follow the right-hand rule about the bore direction pointing toward the positive travel coordinate. For a Z bore, a parent yaw of 30° and a twist of −90° give the upright child a yaw of −60°. Edit expressions such as `twist = 360deg / 6` in HXON.

## Browsing a design project

Choose **Open** and select [examples.project.hxon](../examples.project.hxon), or launch the built editor from the repository root.

```sh
./app/run-built.sh --project="$PWD/examples.project.hxon"
```

The example opens Riverside. The **Documents** dock lists the linked buildings, assemblies and parts. Select **Motor mount** or **Pivot lug** to open each in its own tab. Selecting Riverside again returns to the same building, with its draft and undo history intact. To reopen a closed Documents dock, reopen the manifest.

The startup design is marked **(startup)**. Select another design and click **Set as startup** in the Documents dock to open it first next time. This immediately saves the project manifest. Open tabs and unsaved design edits stay in place. If the manifest changed on disk, reopen it before trying again.

Use the controls below the linked designs to edit the manifest.

- **New document…** creates a building, assembly or part from the same templates as the Start page. Enter a name such as `Bracket`, review the suggested filename and click **Create and open**. Materia saves the design beside the manifest, links it and opens it in a new tab. Your startup document stays the same. Choose a different name if that file already exists.
- **Link existing…** links an existing design inside the project folder. Browse for a file or enter a relative path, give it a display name and click **Add link**. Materia detects buildings, assemblies and parts from their HXON blocks.
- **Rename link** changes the selected display name while keeping its ID, file path and contents.
- **Remove link** asks for confirmation and keeps the file and open tab. Choose another startup design first if needed. The unlinked tab becomes independent. Switch to a linked tab or reopen the manifest to return to the project.

These changes save immediately. Each linked file must have valid HXON syntax and the declared kind. You can remove a broken link through the ProjectKit API if you have the manifest source.

Opening a document project checks every link and runs no generator. Each design keeps its own file and save operation. Assemblies currently open read-only. Reopen the manifest after changing its document list.

## Editing a part in HXON

Use **Open** to choose a `.part.hxon` file. To try the [pivot lug](../core/cadkit/examples/lug.part.hxon)
from the repository root with a built editor, run the following command.

```sh
./app/run-built.sh --project="$PWD/core/cadkit/examples/lug.part.hxon"
```

Double-click **60** in the viewport, type **75** and press **Enter** to regenerate
the part. **Escape** cancels the edit instead.
To change several dimensions together, choose **Edit sketch** first. **Enter** then
previews each new value over the original solid, and **Escape** only stops typing.
Use **Apply** above the sketch to regenerate the part, or **Cancel** to discard
the entire draft. Saving with unapplied changes asks whether to apply or discard them.
Finish the draft before switching sketches or editing the inspector. Viewport
numbers use the part’s length unit. The inspector shows
accepted lengths in millimetres, angles in degrees and marks formulas with **(fx)**. Change those
formulas in the source.

**Ctrl+Z** and **Ctrl+Shift+Z** undo and redo draft steps while editing. After
Apply, the entire edit is one project undo step. **Save As** writes a
`.part.hxon` copy, preserving comments, formulas and solver seeds. **Save** updates
the open file, including the example if you opened it directly.

### Inspecting part history

The strip below the viewport lists HXON features in evaluation order. Hover over
a number for its name and operation. Click it to inspect its dimensions, then
click it again to see all available dimensions. Selecting a constrained sketch
also makes it the active sketch at the end of history.

Drag the slider or use the arrows to preview the result of each step. For
example, step 2 of the [two-sketch lug](../core/cadkit/examples/two-sketch-lug.part.hxon)
shows the body before drilling. Earlier steps are read-only. Choose **End** to
restore the declared output and resume editing. Moving the marker leaves the
file and undo history unchanged. Finish any sketch draft to show the strip.

At **End**, click a numbered feature to show its actions in the hierarchy.
**Suppress** writes `active = false` on its HXON block. **Restore** enables it
again. A pause icon marks a suppressed step. Suppressing a finishing operation
such as a pad or pocket reveals its base solid and preserves the output reference.
Suppress dependent features first. Formula-driven activation stays under HXON control.

Drag a numbered feature onto the position it should occupy. A check marks a
reachable position. A circled cross marks a blocked one. Release outside the
numbered buttons to cancel. **Earlier** and **Later** move one position at a time.
Try dragging **Drill pattern** from position 3 to position 1, then undo once.

A move stays within one body and respects geometry inputs, HXON formulas and
implicit outputs. The editor checks every feature crossed and regenerates the
part on drop. These edits require persistent feature IDs. Each accepted move
is one undo step and persists with **Save**.

See the [CAD authoring roadmap](plans/CAD_AUTHORING.md) for the modelling milestones.

### Finding a feature from a face

Click a face in the viewport to select its operation in the timeline and
inspect its dimensions. Selecting a timeline operation highlights the faces
it contributed to the displayed solid. For example, on the two-sketch lug,
clicking the drilled wall selects **Drilled lug**. Selecting the **Drill**
tool also highlights that wall. A feature with no surviving faces may have
nothing to highlight. Roll back to see its earlier result.

Only a viewport pick provides a specific face for **Sketch on face**. Changing
the timeline selection clears that attachment target. Click empty space or
click the selected step again to clear the highlight. Select the part in the
hierarchy to highlight the whole object.

### Editing a feature in context

At **End**, double-click a face to edit its extrusion, pad, pocket, hole,
fillet, chamfer, revolve, sweep, loft, boolean, shell or draft. You can also double-click these operations or a constrained sketch
in the strip, or select a step and choose **Edit feature**. The viewport shows the
operation at that point in the model. A face sketch shows its supporting
solid. Edit sketches with the usual sketch tools.

For a **Loft**, choose two or more earlier profiles in traversal order.
Use **Add section** to append an unused profile. Selecting an existing section
swaps its position with the current one. Use **−** beside any section to
remove it. At least two sections must remain. **Smooth** interpolates the
sections and **Ruled** connects adjacent profiles with straight spans.
Try the [three-section reducer](../core/cadkit/examples/transition.part.hxon).

### Sweeping a section along a path

Try the [bent tube](../core/cadkit/examples/bent-tube.part.hxon). Select the
**Centreline** step to see the guide over the tube. Change **Bend** or
**Outlet** in the inspector. Roll back to step 2 to inspect just the path.
At the end of the timeline, choose **Edit feature** on that step to open
the shared sketch editor.

1. Prepare a closed section at the start of the intended guide. A plane
   perpendicular to the first segment gives a square cut at the end.
   A section with two concentric circles produces a hollow tube.
2. Choose **Path XY**, **Path XZ** or **Path YZ** in the part hierarchy.
   Draw one connected chain with two open ends. Construction geometry
   can constrain the path without becoming part of it.
3. Join straight runs with tangent circular arcs. A sharp corner can be
   saved as sketch geometry, but Sweep requires a smooth transition.
   Choose **Apply** to save the guide.
4. Choose **Sweep**, check the section and guide, then **Apply**. The
   selected open path is preferred as the guide. It cannot serve as a
   section for a sweep, loft or revolve.

A closed guide profile also works, as in the
[swept ring](../core/cadkit/examples/swept-ring.part.hxon). To follow one
straight or circular edge, select that edge on the current solid and
choose **Sweep edge**. The sweep creates a separate solid.

The [tube elbow](../core/cadkit/examples/tube-elbow.part.hxon) uses two sweeps
along the same quarter-circle edge. A Boolean cut removes the bore.
Change **Bend radius** to move both profiles and the guide together.
**Wall** changes the bore while keeping the outside diameter fixed.
The two sweep features retain separate references to the same edge.
If both references break, repair the outer and inner bend separately.
The original file remains unchanged until the full elbow rebuilds and
you apply and save the repair.

### Extrusion depths

For extrusions, type a depth in the hierarchy. Bare numbers use the part's
length unit. **Reverse direction** is available for one-sided standalone
extrusions with a literal direction flag. Pads and pockets follow the face
normal. Change driving formulas in HXON.

Depth changes regenerate a trial part. If regeneration fails, the last valid
preview stays visible. The error icon identifies the failing feature and
triangles mark affected operations. Correct the input and choose **Apply**
to commit one undo step, or **Cancel** to restore the finished part. Finish
the draft before saving or moving the history marker.

### Drilling a hole

At **End**, click the intended centre on a flat face and choose **Hole**.
Try the [stepped plate](../core/cadkit/examples/stepped-plate.part.hxon). You can
drill the large flat surface below the boss or the bottom of the recess.
New picks use the same named support as **Sketch on face**.

The initial preview uses a 5 mm plain through hole. Adjust **X** and **Y**
relative to the original face centre in its local workplane. Trimming
the face later leaves that origin in place. Bare lengths use the part
unit. You can also type units such as `0.25 in`.

- Choose **Through all** or **Blind**. Blind depth is measured from the face.
- **Counterbore** adds a larger, flat-bottomed recess. Set its diameter and depth.
- **Countersink** adds a conical opening. Set its outer diameter and included
  angle. Bare angles are in degrees.

**Apply** adds one HXON hole step. **Cancel** discards the preview. Double-click
a drilled wall or its timeline step to edit it again. Formula-driven values
are read-only here. Invalid cuts keep the last valid preview visible.

### Revolving a profile and combining solids

Open the [turning blank](../core/cadkit/examples/turning-blank.part.hxon) and
choose **End**. The square blank is the current output. The file also has a
sleeve section in the XZ plane and a cylindrical tool.

1. Choose **Revolve**. Select **Sleeve section** and the **Z** axis. Leave
   the origin at zero. Type `270` for a three-quarter sleeve. **Apply** makes
   that sleeve the new part output.
2. Choose **Boolean**. Pick the revolve as **Target** and **Bore** as **Tool**.
   **Cut** enlarges the bore. **Fuse** joins the tool to the sleeve.
   **Intersect** keeps their shared volume. The preview updates as you switch.
3. Choose **Apply** to commit one feature or **Cancel** to return to the
   sleeve. Select either feature in the timeline and choose **Edit feature**
   to change the inputs and rebuild its dependents.

Revolve accepts sketches and closed profiles. Check the suggested axis and
origin before applying. Choose X, Y or Z and position the axis with the three
origin coordinates. Bare lengths use the part unit. A signed angle controls
the direction, up to one full turn. Existing custom vectors survive unrelated
edits. Author arbitrary axis directions and formulas in HXON.

Boolean inputs must be distinct solids. The editor lists earlier active
features with persistent IDs and names the selected inputs in the hierarchy.
Only a valid solid preview can be applied. **Cut** also requires material
removal. HXON stores the three operations as `cut`, `fuse` and `common`.

### Patterning and mirroring solids

Select a solid at **End** and choose **Linear pattern**, **Circular pattern**
or **Mirror**. Each creates a single timeline feature. The source picker
lists earlier active solids with persistent IDs. Use **Edit feature** to
change the source or placement. Suppressing the operation reveals the source.

- **Linear pattern** centres the row on the source. Three instances at
  20 mm spacing place copies at −20, 0 and +20 mm along the chosen direction.
- **Circular pattern** adds a radial offset to each instance. For a bolt
  circle, start with a tool centred on the world axis. Set the radius, start
  angle and signed span. Full circles use equal spacing without repeating
  the first instance. Partial arcs include both endpoints. **Keep orientation**
  moves each copy without rotating it.
- **Mirror** uses an XY, XZ or YZ plane and a signed offset along its normal.
  Choose **Reflected only**, **Keep both** or **Fuse**.

The instance count is the total number of copies. Patterns group the copies
into one result. To repeat a cut, pattern a separate tool solid and choose
that pattern as the tool for **Boolean → Cut**. Selecting a finished part
as the source repeats the entire part.

Try the [bolt circle](../core/cadkit/examples/bolt-circle.part.hxon). Select step
3, choose **Edit feature**, change **Instances** from 6 to 8, then **Apply**.
The preview shows the drills. Applying the change rebuilds the drilled flange.

### Tapering a wall and opening a shell

At **End**, click a planar face of the displayed solid. The hierarchy
offers **Draft** and **Shell**. Both use a persistent face name. Choose
**Apply** for one undoable edit or **Cancel** to restore the part.

- **Draft** tilts the selected wall. Choose a pull direction parallel to
  the wall. The **Neutral plane offset** is a signed distance from the
  world origin along that direction. The line where the plane cuts the
  wall stays fixed. A positive angle removes material on the positive
  side of the plane. A negative angle adds material there. Use a nonzero
  angle smaller than 90° in magnitude.
- **Shell** removes the selected face and offsets the remaining walls.
  Enter a negative thickness to build inward and preserve the outer
  dimensions. A positive thickness builds outward.

Try the [drafted tray](../core/cadkit/examples/drafted-tray.part.hxon). Select the
taper in the timeline and choose **Edit feature**. Change the angle from
8° to 12° and apply. The opening follows the top face. To move it, select
the shell and choose **Replace face**. Both tools currently take one planar
face on a single solid. Complex offsets and tapers can fail if walls collide.

### Finishing an edge

At **End**, click a straight or circular edge. **Ctrl+click** adds or removes
edges on the same solid. The highlighted edges share one **Fillet** radius or
**Chamfer** distance. The preview starts at 1 mm. Choose **Edit edges** to
see the input solid, click edges to toggle them, then choose **Preview edges**.
You can also reopen the feature from the timeline to change its selection.
**Apply** records one undoable edit. **Cancel** restores the committed part.

HXON stores each member of a multi-edge selection in an `edge` block with its
own ID, topology name and curve type. For example, on a block named `#b1`,

```hxon
fillet "Front corners" #b2 {
  source = "b1"
  radius = 2mm
  expected_count = 2
  edge #e0 { edge_geometry = "line" edge_name = "E(hxon-b1:box.-x|hxon-b1:box.-y)" }
  edge #e1 { edge_geometry = "line" edge_name = "E(hxon-b1:box.+x|hxon-b1:box.-y)" }
}
```

The features creating the edges need persistent IDs. Use **Replace edge**
on a specific member to repair it while keeping the other members. Missing,
ambiguous and duplicate picks stop regeneration. Single picks may still use
`edge_name` directly on the feature. Geometric queries remain available in
HXON for selections that should follow a rule as the part changes.

### Drawing on a constrained sketch

Open the [two-sketch lug](../core/cadkit/examples/two-sketch-lug.part.hxon).
Choose **Outline** or **Drill pattern** under **Active sketch** in the hierarchy.
Choose **Edit sketch** to open the common sketch toolbar. The selected sketch
stays active until you apply or cancel. With **Select** active, double-click a
dimension to edit it, including a dimension on a newly drawn profile.

- **Line** (**L**) starts a chain. Click each corner, then click the starting
  point to close it. To set a length, move the pointer in the desired direction,
  type the length and press **Enter**. **Tab** switches between length and
  angle. During a chain, **A** starts a tangent arc and **L** resumes straight
  segments. An open chain stays editable if Apply
  fails. Choose **Line** again and snap to an endpoint to continue it.
- **Arc** takes a center, a start point and an end point. Move the pointer
  around the center in the intended direction. You can type the radius after
  choosing the center and the sweep in degrees after choosing the start.
  Use **Enter** to accept each number. A clockwise sweep is stored as a
  negative angle between construction radii.
- **Circle** takes two clicks, first the center and then a point on the rim.
- **Rectangle** takes two opposite corners in the selected sketch plane.
- **Guide** adds a dashed construction line. Its points can drive profiles
  without adding a contour to the extrusion.
- **Move** lets you drag a point or a dashed guide. Driving dimensions and
  curve attachments stay in effect. Hold **Shift** when starting a drag on
  fixed points to reposition them while keeping their fixed constraints.
  A guide pulls both endpoints, so a locked endpoint can act as a pivot.
- **Trim** (**T**) removes the section you click between crossings. Without
  a crossing it removes the whole curve. A circle needs at least two crossings
  to leave an arc. Use sketch undo to restore a cut.
- **Extend** (**E**) lengthens the end you click toward the next intersection.
  Both tools attach new endpoints to the intersecting curves.
- **Fillet** (**F**) rounds a corner shared by exactly two lines. The initial
  cut runs a quarter of the shorter line. Double-click the radius to adjust it.
  The original corner stays on both extended lines so its dimensions still
  drive the profile.
- **Chamfer** (**K**) cuts a straight bevel across a two-line corner. Each
  setback has its own editable distance from the original corner.
- **Mirror** (**M**) reflects a selection across a line. Select the curves
  first, press **M**, then click the axis. A guide works as an axis. Symmetry
  constraints link the points and equal radii keep mirrored holes in sync.
- **Offset** (**I**) copies a connected chain. Click a curve, then click where
  the new edge should pass. The second click sets the side and distance.
  The copy is independent. Use **Escape** after the first click to start over.
- **Split** (**B**) divides a line or arc at an interior point. Both pieces
  share the new point. Lines stay collinear and arcs share a center and radius.
- **Linear pattern** repeats the selection along a step. Click the start
  of a step, type the total (default 3), then click its end. The construction
  line carries the horizontal and vertical spacing dimensions.
- **Circular pattern** repeats the selection evenly around a full turn.
  Click the center, type the total (default 4), then press **Enter**. Snap to an existing
  point to use it as the pivot.
- Both patterns count the original in the total. The interactive range is
  2 through 256. Select geometry before choosing the tool. The copies remain
  linked through constraints after reopening.
- **Remove contour** previews a whole closed contour or one guide in red. Review the
  counts and choose **Confirm removal** or press **Enter**. Shared points survive.
  Dependencies, ambiguous junctions and the last contour can block deletion.
- **Escape** cancels the current gesture or pending removal. **Cancel** discards
  the whole draft.

Releasing a drag updates the sketch over the original solid. **Apply** regenerates
the solid once for the entire draft. If a move would replace a coordinate formula
or the saved sketch cannot reproduce the preview, the draft stays open for repair.
Drawing a profile and removing it before Apply leaves the source and project
history unchanged.

Hold **Ctrl** during a drawing click to bypass snapping. Guide endpoints, rectangle
corners and circle centers reuse existing points or acquire midpoint and
point-on-curve constraints. Alignment helps place a point without binding it.
A rim click on an existing point drives the circle through it. Other rim clicks
set an editable radius. A rectangle with both opposite corners attached follows
those anchors instead of adding width and height dimensions.

### Editing a saved pattern

Open the sketch and expand its pattern in the **Sketch** panel. Change **Total**
and press **Enter**. Increasing the count adds copies at the end. Decreasing
it keeps the first instances and their IDs. If another curve or constraint
uses a copy that would be removed, the editor refuses the change. Review the
message under **Solver**. In **References blocking removal**, click a reference
to select the dependent curve or constraint and check which instance it uses.

Typing a valid count or step previews the copies in the viewport. Red curves
show which copies would disappear. Press Enter to edit the sketch or leave
the field to discard the preview. The solid updates when you apply the sketch.

- For a linear pattern, edit the X or Y step in sketch units.
- For a circular pattern, edit the angle between neighbors in degrees. A
  full turn stays evenly spaced when you change the count. A custom angle
  stays fixed. To move the pivot, select a point in the sketch and choose
  **Use selected point as center**.
- To change the size of every repeated hole, edit the original radius.

Click a member to highlight its pattern. The individual curve or point stays
selected for editing. In the corresponding **Sketch** panel section, choose
one of the following actions.

- **Select all** selects the original and every copy in the pattern.
- **Dissolve** keeps the curves where they are and releases the pattern links.
  Other constraints still apply. For example, changing the original radius
  will no longer resize the other holes through the pattern.
- **Delete pattern** keeps the original and removes the copies. If a separate
  constraint or curve uses a copy, the editor blocks the deletion and names
  the dependency under **Solver**.

Both removal actions clean up unused guides and centers created by the
pattern. Existing geometry, shared guides and older helpers with unknown
ownership stay in the sketch.

Use sketch undo to reverse one change. **Apply** regenerates the part.
Older HXON files containing only individual translation and rotation
constraints keep those links. Group controls require a saved `pattern` block.

### Dimensions, construction geometry and copies

Choose **Dimension** (**D**), click a curve or a pair of items, then click
empty space or press **Enter**. Use **M** or **Tab** before placing the
dimension to cycle through the options for that selection.

| Selection | Measurements |
|---|---|
| Line | Length |
| Two points | Aligned, horizontal or vertical distance |
| Point and line | Signed offset |
| Two lines | Angle |
| Circle | Radius or diameter |
| Arc | Radius, diameter or arc length |

Double-click a driving label to change it. When existing constraints already
determine a measurement, its label appears in parentheses. These reference
dimensions follow the geometry and are read-only.

Select curves and press **X** to switch between profile and construction
geometry. Construction curves remain available for snapping and constraints
but do not form the solid. Switching just one edge of a closed profile can
leave it open. Undo the switch or close the profile before applying.

For a small circle, drag a selection box around the entire curve. Clicking
near its center selects the point. **Ctrl+C** copies the selected geometry and the constraints that refer only
to that selection, excluding fixed anchors. **Ctrl+V** creates independent
geometry with new IDs, offset by five sketch units along each axis per paste.
The clipboard lasts for the current sketch draft. Use **Move** to position
the copy before applying.

### Sketching on a solid face

Open the [two-sketch lug](../core/cadkit/examples/two-sketch-lug.part.hxon), click the
flat top of the solid and choose **Sketch on face** in the hierarchy. The new
sketch starts empty. Draw a closed profile, then choose **Apply**. The sketch
appears under **Active sketch**. **Cancel** discards the entire draft, and
undo after Apply removes the sketch in one step.

The sketch normal points out of the solid. Changing the body height moves a
sketch on its top face. A saved sketch by itself leaves the solid unchanged.

### How sketches and holes stay attached

New picks save the supporting solid's ID, the selected face's CadKit name
(`face_name`) and its orientation (`face_axis`). The supporting solid and the
features creating the face need persistent block IDs. Labels can change.
The workplane follows the original face centre projected onto the current
surface. A later off-centre cut can change the remaining area without shifting
the sketch or hole.

For example, the plate top in the stepped example is `hxon-b1:box.+z` even
though the current solid is `b5`. Treat the name as opaque. A missing,
ambiguous or reversed support stops regeneration.

### Repairing named references

To change an intact pick, select its feature at the end of the timeline
and choose **Replace** for the face, edge or projection. If an upstream
edit breaks named picks, the timeline marks the failed features in red.
The hierarchy lists each unresolved pick whose input can be evaluated.
Downstream picks are checked again as their inputs become available.

1. Choose a pick in the hierarchy. The viewport shows the supporting solid
   with the proposed upstream edit.
2. Select a planar face or an edge of the original curve type. Choose
   **Preview replacement**. If other picks still need work, the viewport
   shows the repaired feature when possible, or keeps the supporting solid.
3. Choose **Pick again** to revise the latest pick or select the next
   unresolved pick. The editor keeps earlier replacements in a trial copy.
4. Once the full model rebuilds, **Apply** commits all replacements and
   the upstream edit as one undo step. **Cancel** discards the entire trial.

If a saved part fails to open because of a missing, ambiguous or incompatible
literal named pick, Materia opens in **Recovery** when a supporting solid
can still be evaluated. Only the support is visible at first. Saving is
blocked until you apply a complete repair. Cancel or undo returns to the
original recovery view. Save explicitly to write a repaired file.

Malformed HXON, references driven by formulas and missing producers without
a usable support still require a source edit.

Existing files with `face_axis` and no `face_name` retain their geometric
selection and current-face centre. Use `face_position` for a geometric
query only. Combining it with `face_name` is an error.

### Adding a pad or cutting a pocket

Open the [face sketch lug](../core/cadkit/examples/face-sketch-lug.part.hxon) and
select **Boss profile** in the hierarchy. Set **Depth** (for example, `5 mm`
or `0.5 cm`). **Pad** adds material outwards from the supporting face.
**Pocket** removes material inwards. Click **Undo** to try the other operation.

The buttons appear for a saved face sketch on the current solid. To build
another feature, select a face on the result and create a sketch there.
Change **Amount** in the new feature's inspector section to adjust its depth,
or edit the original sketch to change its profile. A pad must join the body
and a pocket must remove material without removing the entire body.

### Following an edge from an earlier feature

To create a reference, open the [two-sketch lug](../core/cadkit/examples/two-sketch-lug.part.hxon).
Choose **Drill pattern**, **Edit sketch**, then **Project edge**. Hover over the
top left edge of the body and click the highlighted line. The selected edge
appears as construction geometry on the sketch plane. You can now dimension
to its endpoints. Undo removes the pick from the draft. **Apply** writes the
selector together with the other sketch edits.

Choose **Project face** to bring in a whole boundary. In the same example,
hover over the flat top of the body to highlight the outer profile and the
pin hole. Click to create five linked construction curves. The mounting hole
is a later cut, so it is absent from the source face. The picker skips edges
already linked from that face. One undo removes only the curves just added.

Each edge follows its own saved selector. A new hole added to the source face
later needs another pick. If any new boundary edge cannot be projected or
identified uniquely, the whole pick is rejected.

The picker shows the most recent active solid with an explicit ID before the
sketch. It supports lines and circular edges that project to lines, arcs or
circles. If the editor cannot identify the edge uniquely, it leaves the draft
unchanged. Orbit the model to separate overlapping edges.

Open the [projected-edge lug](../core/cadkit/examples/projected-edge-lug.part.hxon).
Change **Reach** from 60 to 70 mm in the inspector. The mounting hole follows
the left edge and stays 14 mm from it. Choose **Drill pattern** under **Active
sketch** to see the construction line. Edit **Inset** to change the offset.

A `projectEdge` block selects the edge. For a named pick, select the sketch
in the timeline and choose **Replace projection**. For a geometric query,
edit the block in source. The sketch can constrain other geometry to the
projection. Applying a change to the projection itself is blocked.

### Constraining a profile

Choose **Fully define** in the **Solver** section to add constraints to the
entire sketch in one undoable step. For example, paste a hole, move it into
position and use **Fully define** to dimension its center. Check the remaining
degrees of freedom before applying. The solver can stop with some freedom
left, and existing redundant constraints can still appear in the report.

Choose **Select** and Shift-click to select multiple points or curves. In the
**Sketch** panel, choose **Parallel** for opposite edges or **Equal** for two
sides of a square. **Coincident** joins two points or holds a point on a curve.
**Auto** makes a line horizontal or vertical according to its current direction.
**Collinear** aligns two lines and **Concentric** gives circles or arcs the
same center. For **Symmetric**, select two points and a line to mirror across
that line, or select a third point as the center of symmetry.

The solver shows the remaining degrees of freedom. Click a symbol or a row in
the constraint list to select the relationship. **Show** selects constraints
involved in a conflict or redundancy. **Resolve** tries a repair that preserves
the constraints already present in the HXON file. **Remove redundant** also
protects those constraints. Undo reverses a repair within the draft.

Coordinates are projected onto the original sketch plane, which can sit behind
the visible face.
The sketch's downstream features determine the result. For example, a circle
inside the lug outline creates a hole, and a circle in the drill pattern adds
another cutter.
Use source edits for other topology changes.

## Machine travel controls

Opening an assembly with movable joints opens the **Machine** tab beside Inspector.
Use a bounded axis slider or enter a position and press **Set** or Enter. **Min**
and **Max** move to the authored travel stops; **Initial** restores that joint's
initial coordinate. Distances display in millimetres and angles in degrees,
independently of the assembly's source units. Rotary joints have a dial and an
endless horizontal scrubber linked to numeric entry. The dial chooses the nearest
orientation on click and accumulates turns while dragged through zero. Drag the
scrubber horizontally to rotate by any number of turns; hold Shift on either
control for one-tenth sensitivity. Continuous rotary controls display orientation
from 0° up to 360° (360° wraps to 0°), while joint coordinates retain accumulated
turns. Numeric entry normalizes angles such as 450° to 90° and chooses the nearest
equivalent orientation. Bounded rotary joints retain their authored travel limits. Press Enter
or Apply for an exact angle, and Reset to restore the initial angle. Edits update the complete assembly and support Undo/Redo. Slider drags
preview live and record one undo step on mouse release; cancellation restores
the starting position without adding history. Coordinate edits reuse the compiled
assembly topology, while keeping each preview configuration independent.

**Inspect** beside an axis frames its moving part and opens a section through it.
The section cuts away the near half of the view to expose internal movement.
**Flip side** reverses the cut; **Close section** restores the complete model.
Inspection affects the view and picking only; it does not alter geometry, joint
limits, visibility settings or Undo history.

Coupled screw/pulley joints and closure-dependent joints follow their driving axes.
Manual editing is disabled while simulation or a script owns the machine. These
are design-position controls, not live machine commands or a collision interlock.

```sh
./haxeon/scripts/haxeon run --project=app/tests/haxeon.machine-control.json
```

## Mission monitor

In Simulate, projects with an authored mission open the Mission sidebar tab. It shows
startup, step progress, loop count, completion, and failures, including progress while
paused. Select a step to inspect its target part and connector. The list follows the
current step until you scroll away; **Follow current step** resumes following. Use the
shared Play/Pause, Step, Reset, and Stop controls to run the simulation. Mission steps
are read-only here.

## Project configurations and views

Project variants select complete generated scenes independently of runtime missions.
Use **Configuration** and **Study** in the viewport card. These selectors are separate from the Mission panel and never create a
mission or playback status for a plain machine. Open the source `.project.hxon`;
a prebuilt `.mtrg` contains only the selected geometry and cannot regenerate another
configuration. Source selection is locked while simulation is running or paused.

If a generated assembly opens with **Joint editing paused**, the viewport shows
the generator’s pose. Saving keeps your connectors, mates, joints, initial
positions and dependent-joint choices. Restore the missing component or face
in the generator and reopen the scene to recover the saved configuration.
If the same problem occurs during refresh, the editor keeps the previous scene.

Inside the project block, declare each variant alongside its entrypoint.

```hcl
defaultVariant = "small"

variant "small" {
  label = "Small"
  entrypoint = "small"
  summary = "Small machine"
}

variant "spindle" {
  label = "Spindle drive"
  entrypoint = "spindle-drive"
  kind = "study"
  summary = "Motor study"
}
```

IDs must be unique, entrypoints must exist, and `defaultVariant` must name a variant.
Kinds are `configuration` (the default) and `study`. Only one scene variant is installed
at a time: selecting a study does not imply that it inherits the selected machine
configuration. Empty inactive selectors make that distinction visible.

The project controller builds replacements in the background with Cancel. Failure,
cancellation, document changes and simulation locks preserve the installed scene
and selection. Saved `.materia` documents store the project record as version 2,
with `variantId` when a variant is selected; version 1 records are refused. Portable
artifact metadata also retains the selected variant.

The robot welder's seam presets and the reference arms are `configuration` variants.
Runtime mission steps stay in Mission. A manifest with a `jobs` list, or a document
with a `jobId`, is refused. Projects without variants keep their `defaultEntrypoint`.


## Workers in scene documents

Use **+ → Worker** (under **People** in the Hierarchy **+** menu) to place a worker in the scene. Select it to
edit its asset, floor position, yaw, job, and safety zones in the Inspector.
**Add step**, **Remove step**, and **Move step up/down** edit the ordered job;
each step exposes its action and relevant object, hand, point, or duration
fields. Object fields list IDs already in the scene. Picked parts need a
dynamic collision body. Assign scene boxes as zones to show occupancy in
Telemetry. Press Play to run the worker beside the document's robots;
Telemetry shows its current step, failure, zones, and minimum robot
separation. The job and zones are saved in the `.materia` document.

Open [`examples/worker-rack-to-table.materia`](examples/worker-rack-to-table.materia)
for a complete floor, rack, table, part, robot, and worker. From a built app,
`./app/run-built.sh --worker-demo=rack-to-table` opens this document and starts
the simulation with the arm joint cycling. The demo opens an untitled copy, so
Save asks for a new filename. Workers are scene objects; a `humans` list in a
document's sensors section is not read.

The example's arm cycle is a document `robotMotions` track. Version 1 tracks
name a robot and joint, use increasing `{time, position}` keys starting at zero,
and interpolate linearly in simulation time. A non-looping track holds its last
position; a looping track must end where it starts.

A project can ship such tracks itself: its manifest's `robotMotions` names a JSON file with a `tracks`
list (keyed by assembly joint id, positions relative to the generated initial pose) and an optional
`grips` list of `{time, link, action}` vacuum commands, `grip` or `release`, which repeat with the
looping motion. The manifest's `dynamicParts` lists parts to simulate as free dynamic bodies rather
than bolting them to the assembly. A `grip` holds the free object touching the named link, and a
`release` lets it go. Track positions for a prismatic joint are in metres. A joint's
`overtravel` (assembly joint limits) is how far it can pass its limits before meeting its end stop:
the simulation puts the stops there and faults only beyond them. A joint whose assembly gives none
gets 1 mm or 1 degree, so one parked on its limit does not fault on numerical noise.

A project whose assembly is a machine can give it a CNC job in the manifest's `cnc` block:
`{"program": "<file>.ngc", "workOffset": [x, y, z], "axes": ["x", "y", "z"], "loop": true}`. The
program is LinuxCNC G-code; `axes` names the prismatic joints that are the machine's X, Y and Z
(their assembly coordinates are machine coordinates, and their limits need velocity and
acceleration); `workOffset` is G54 in machine coordinates, in the assembly's unit. The simulation
compiles the program with CncKit and streams it to the machine through MotionKit
(`CncProgramPlayer`); a compile or travel error fails the simulation build.

Space in the viewport or Scene tree toggles the selection's visibility using the eye button's
undoable operation;
a hidden part or group stays selected so a second press shows it again. Holding Space does not
repeat the toggle, and typing in a text field does not change visibility.

The hobber viewport's **Scenario** strip uses compact choices and a dropdown in narrow panes.
Hover or focus a choice for playback instructions; choosing the current scenario leaves the
run intact. Scenario changes stay disabled during playback. Layout and keyboard coverage:

```sh
./haxeon/scripts/haxeon run --project=app/tests -- --only HobberScenarioTests
```

The hobber's CNC pane shows cycle metrics and inspection qualification before profile and
lead charts. Charts stack in narrow panes and sit side by side from 760 logical pixels.
Sampling, coverage, assessment warnings, load assumptions and run details expand independently.
The raw-sample table previews the first tooth on both flanks in pages of 24 rows; **Copy all
samples as CSV** includes every inspected tooth, both trace families, positions in mm and raw
and filtered deviations in µm. Opening details does not rerun stock removal or inspection.

- The hierarchy's Add menu groups primitive, CAD, feature, and import commands.
  Search filters objects by name or type and includes matching CAD features.
  Duplicate (`Ctrl+D`) and Delete sit beside Add; double-click a tree row to frame
  it. F2 or the object context menu opens Rename; the context menu also offers
  Duplicate, Delete, and Frame. Generated objects also offer **Reset name**.
  The tree, Rename dialog, inspector and search use the same object name. A project
  supplies the generated name; a saved name override follows the stable object ID
  across rebuilds. Reset name removes that override and restores the current source
  name. Internal IDs appear in tree tooltips and never change when an object is renamed.
  Edits support undo/redo and mark the document as unsaved.
- Create and duplicate select the new object; duplicates retain appearance and
  visibility with a small XY offset. Delete selects a neighbour or the Scene root.
  Undo restores the previous objects, order, and selection; redo retains object IDs.
- Left-drag an object to move it in XY. The initial grab point is preserved, movement
  previews live, and release creates one undo step. Escape cancels the active drag.
- Saving commits an active drag before writing. New, Open, and Close cancel it before
  continuing through the normal unsaved-change confirmation.
- Viewport controls expose Frame, Grid, Snap, and 0.1, 0.2, and 0.5 m spacing.
  The perspective view also exposes Reset and lighting presets.
- Arrow keys nudge by 0.1 m; Shift+Arrow nudges by 1 m. Each nudge is independently undoable.
- Positive finite dimension edits rebuild geometry and picking bounds together;
  framing, duplication, undo/redo, and scene persistence use the edited size and colour.
- The Perspective tab renders extruded SceneKit geometry through the GPU.
  Visibility, object colours, depth, and the yellow selection highlight stay
  synchronized with the inspector.
- Middle-drag or Alt+left-drag orbits; add Shift to pan. The wheel zooms toward the cursor. On a touchpad, two-finger
  scrolling orbits, Shift+scroll pans and Ctrl+scroll zooms. Orbit starts at the surface under the cursor
  and holds that pivot through the drag without recentering the view. Empty-space
  drags retain the previous pivot. Frame selected
  fits the full 3D bounds and Reset view restores the default camera.
- Perspective clicks use a camera ray against the boxes' 3D bounds. Left-dragging a
  selected box moves it on its current Z plane with snapping and one undo step.
- Undo (`Ctrl+Z`) and Redo (`Ctrl+Shift+Z`) are available in the toolbar and palette.
- The toolbar has two tiers: file, history, document name, and More above; the mode switcher,
  transport, and Frame below. The lower tier is tinted while a simulation is active.
  The transport group drives the shared simulation through `sim.*` commands
  (`editor/SimulationCommands`): Play/Pause (`F5`), Step (`F10`), Reset (`Shift+F5`), and
  Stop, which discards the running simulation and returns to the editor pose. Labels show when the
  toolbar has room, every button has a hover explanation with its shortcut, and a state chip
  (Design, Paused, or Running) sits beside them. Play and Step
  build or rebuild pending configuration first; the Sensors panel buttons call the same commands.
- A Start tab opens beside the 3D view on a plain launch, with new-file shortcuts, recent files,
  and the bundled examples listed in `editor/ExampleCatalog`. Examples have task category filters
  and search across their titles and variant descriptions. Related welding, cobot and mill examples
  appear under family headings on the same page. Every variant has its own card: click anywhere
  on it to open the example directly. Search shows only matching variants, and card rows adapt to
  the dock pane width. The three most recent existing files stay above the catalogue. `--snapshot --example=ID[,ID...]`
  opens the same examples headlessly, in order, for checks (`--example-settle=SECONDS` lets a
  running simulation step between them). Project examples build on a worker thread: the Start page shows a spinner, the current
  phase and elapsed time with a Cancel button, the rest of the editor stays responsive, and later
  opens reuse the cached build. "Show this page at startup" and the recent-file list are
  stored in `settings.json` beside the workspace layout.
  Start is a transient panel: it opens at launch (when enabled) or from **Show Start page**, and is never
  saved in a mode's layout or the workspace file, so switching modes or restarting does not bring it back.
- The Console is a read-only text area over a 1000-line log: select with the mouse, copy with
  `Ctrl+C`, scroll with the wheel, or use **Copy all** (`console.copy-all`). It follows new output
  until you scroll away from the end.
- Design (`Ctrl+1`) and Simulate (`Ctrl+2`) modes switch dock layout only; the document,
  selection, and undo history are shared. Each mode remembers its layout for the session,
  Reset workspace restores the active mode's default, and only the Design layout is saved to
  disk. Play or Step enters Simulate, and Design returns to the mode it came from.
- New (`Ctrl+N`) starts a fresh scene; in demo mode it restores the starter objects.
- Open (`Ctrl+O`), Save (`Ctrl+S`), and Save As (`Ctrl+Shift+S`) use native file
  dialogs. The toolbar uses its available width for the full document path (or
  generated source path) and `*` for unsaved changes. Paths that do not fit are
  shortened from the left, preserving the filename; hover or focus reveals the
  complete path in an overlay only while the inline label is truncated.
- New, Open, and window close use the native Save / Don't Save / Cancel dialog
  when edits are unsaved. Browser builds and unavailable native dialogs use the
  in-app prompt.
  Cancelling a chooser or a failed save keeps the current document open.
- Docking preferences remain separate and save automatically. The command
  palette also exposes Save workspace.

Project loading builds each entrypoint as a haxeon program of its own: a generator project in the cache directory
whose entry calls the entrypoint's function, with the project's package as a path dependency. `haxeon run
--launch-plan` builds it (haxeon decides what is stale, native libraries included) and says how to run it; the editor
runs it in a child process. Deterministic entrypoints opt into geometry caching with `cache = true`: the output is kept
under the launch plan's identity (module, executable and libraries) and the recipe document's hash.
The data files a generator reads (supplier CAD, tables) need no declaration: the run notes every file it reads
through the standard library and the runner keeps that list with the output, regenerating when any of them changed.
Recipe edits always execute the generator with the new document.
Caches live in the user's cache directory (`~/.cache/materia` on Linux): `generators` (generator projects and their
builds) and `memo` (the cache store: cached outputs and their read lists share it with the kernel operation cache,
under one size cap).
Compiler workers use Haxeon's existing idle timeout and resident limits. Cancelling an
open closes its helper connection, cancels that compiler transaction, and preserves the
previous published bytecode. Unsupported hosts and `HAXEON_COMPILER_SERVER=0` use the
one-shot driver.

Desktop opens emit a `project-open-profile` JSON line after the first successful frame
render. It reports Open-to-frame time, the generator build, generation, artifact
decoding, geometry/physics preparation, scene installation, and first rendering. Physics
preparation is also measured within the geometry phase. The frame endpoint is CPU render
completion, not monitor scan-out. Capture a real desktop open with:
`./app/run-built.sh --project=/absolute/path/materia.project.hxon --capture-dir=/tmp/materia-open --frames=3`.
A cold generator build is included when its cache is empty.

Hashing uses Haxeon's shared C SHA-256 kernel on native and both browser Wasm
backends; cache identity hashes the complete content.

Artifact decoding borrows mesh streams from the immutable snapshot through
`SceneArtifact.decodeView`. Read-only assembly validation uses `flattenView`,
avoiding JSON round-trip copies of already-flat definitions. Editable callers
retain the independent-copy `decode` and `flatten` APIs. Native and browser decoder
measurements are documented in [the decoding benchmark](../core/projectkit/tests/decoding/README.md).

Derived preparation is cached separately in `materia/prepared-scenes`. Each `.mtrp`
entry contains packed vertex streams, original bounds, mass properties, and collision
hulls. Bounds and physics values are stored as binary float64, preserving exact values.
Its identity includes the source artifact SHA-256, format/preparation settings, and
the compiled application build identity. The compiler emits the identity beside the
module as `.build-id`; loading never scans application source files.
Native geometry handles and editable state are
created anew for every open. Entries have a checksum, bounded decoding, and atomic
publication; missing, stale, or corrupt entries are regenerated from the artifact.
Preparation caching also applies to editable generators without caching their execution:
new artifact bytes select a different entry. Removing `prepared-scenes` is safe.
Bump `PreparedProjectCache.VERSION` when changing its format or preparation conventions.

Native and browser opening share `ProjectArtifactLoader`: it accepts `.mtrg` bytes
and an optional `PreparedSceneStore`, decodes the artifact, obtains portable prepared
data, and creates fresh runtime geometry. `ProjectScenePreparation` owns the shared
geometry/physics calculations. `ProjectSourceLoader` selects an explicit prebuilt
`.mtrg` source or the native project generator; compilation and manifest policy remain
outside materialization. The document installs a completed result after loading succeeds.
A saved project can reference a prebuilt artifact without executing source code.

Assembly loading publishes a `cadkit.modeling.CompiledAssembly`: immutable topology,
lookup tables and compiled kinematics. The artifact loader transfers its freshly
decoded definition into that model; scene installation and configuration edits reuse
it through `AssemblyState.fromModel`. Each state owns its joint values, root poses
and evaluated pose buffers. Authored topology changes create a new model. Existing
`new AssemblyState(editableDefinition)` callers keep independent snapshot semantics.
The shared definition's nested records and arrays must remain read-only, matching
`kinematicskit.KinematicModel`'s ownership contract.


In the browser, use **Open**, **Open folder...** on the Start page, drop files or a folder
onto the viewport, or call `await window.materia.openFiles(files)` with an array of
File objects or of `{path, data}` with a Blob, ArrayBuffer or Uint8Array. All the files are
stored before one opens: `DocumentSet` picks the one that uses the others, so a building
variant finds its base and overlays, and the rest are listed under Recent files.
Documents are kept in `/files`, under the names of their folders. A file replaces an
earlier one with the same name there. An imported artifact is retained under `/files/artifacts/<content hash>/<name>`;
prepared data lives under `/cache/materia/prepared-scenes`. The virtual filesystem
mirrors both to the origin private file system (OPFS), so a reload can reuse them.
Unavailable storage still permits loading. Cache entries are disposable; corrupt
entries are rebuilt, and a different application build selects a new cache key.
Native cache policy instead uses the user's filesystem cache directory.

Browser opening consumes prebuilt artifacts; source compilation and recipe
regeneration still require the native toolchain. Artifact metadata is retained,
but manifest-only supplements cannot be inferred from artifact bytes.

Browser artifact opens reuse validated cached data on the editor thread. Cache
misses run artifact decoding and geometry/physics preparation in a reusable
dedicated Web Worker. Its small Wasm guest has private memory and no
native-library, rendering, or storage imports. A versioned job protocol transfers
binary buffers; `PreparedSceneCodec` is shared by worker results and disk caches.
The page owns persistence, and the editor validates completed data before creating
runtime geometry and installing the scene. Cancellation terminates busy work and
preserves the previous scene; the next request recreates the worker. Successful
jobs reuse it. The cache identity includes both editor and preparation builds.
No pthreads or shared Wasm memory are required. Transfers between JavaScript
contexts move ownership, while staging between the editor and worker Wasm memories
still requires copies. This removes the long preparation pause from the UI; final
materialization and installation remain on the editor thread.
Browser profiles end at CPU render completion, as native profiles do.

Check both browser backends by building with `MATERIA_WEB_TARGET=wasm-gc` or
`MATERIA_WEB_TARGET=wasm32`, then running
`app/web/test.sh --artifact /path/to/fixture.mtrg`. This checks actual rendering,
warm-cache reuse, File > Open, OPFS persistence after reload, corrupt-cache repair,
and failed replacement preserving the current scene. Measurements and native fixture
instructions are in [the project loading checks](tests/PROJECT_LOADING.md).

The application and robotd CMake aggregates declare their required libraries with
`native.cmake.libraries`; build completion is checked against those real files,
without synthetic `.hdll` markers.

Run the loading/cache integration checks with
`./haxeon/scripts/haxeon run --project=app/tests -- --only ProjectLoadingTests`.
Add `--gantry` to compare first and repeat loads of all three Gantry variants.

`EditorScene` provides the scene API and UIKit `EditorDocument` history.
`model/SceneModel` owns authored records and structural changes;
`model/SceneReconciler` stages atomic updates across those records, CAD sessions,
and SceneKit nodes. `editor/ScenePresentation` owns SceneKit state, materials,
face hover, and publication.
`editor/ScenePropertyProvider` builds generic inspector descriptors, while each
workbench contributes its own `ObjectKindProvider`s (creation defaults, CAD
sessions, kind-specific properties, typed Inspector action buttons, menu entries,
and hover support) into `editor/ObjectKindRegistry`. `model/SelectionModel` owns
object, feature, face, and edge selection with a separate revision. See
[docs/EXTENSIONS.md](../docs/EXTENSIONS.md) for the full headless and editor
extension architecture.

A **Stock simulation** object (Add ▸ Machining) cuts a machining program from a
block of stock with StockKit and shows the result in place of a box. The app has
no CAM workspace yet, so the program is a built-in CamKit demo sized to the
block: an island pocket and four drilled holes, written to G-code and compiled
back with CncKit so every surface maps to a real G-code line. Its inspector has
a timeline (moves cut), colouring by operation or by deviation from the
finished part (leftover yellow, gouge red), rapids through stock, shank
contact, the deepest gouge, and the operation and G-code line of the last
surface clicked in the viewport. The timeline and colouring are view state and
do not enter undo history. `StockSimulationSession` holds the simulation;
`editor/StockSimulationKind` supplies its properties. `EditorSceneTree` caches child lists
by content revision. Inspector bindings retain object identity so undo works
after changing selection. `ProjectDocumentSession` owns the document path and
atomic file publication; `SceneDocumentController` coordinates file commands
and unsaved-change prompts. Opening a script-owned or generated project file
asks before running its registered code. Stale generated-project edits appear
in the console with a discard command. Script override refreshes reconcile
records into the retained scene, preserving viewport and panel state.
`EditorPerspectiveViewport` composites SceneKit's
renderer directly into the GPU surface and passes single-edit change sets to
its incremental render path. `editor/TelemetryPanel` owns the retained plot.
`editor/HierarchyPanel`, `editor/InspectorPanel`, and `editor/SensorPanel`
build the dock content; `editor/SceneObjectCommands`,
`editor/SceneViewCommands`, and `editor/EditorDocumentCommands` register the
editor's own actions. The built-in workbenches (`workbench/BuiltinWorkbenches`)
register the rest for each document, whether they are on or off, from `editor/CadCommands`,
`editor/SketchCommands`, `editor/AssemblyCommands`, `editor/MachiningCommands`,
and `editor/SimulationCommands`; those reach the editor only through
`WorkbenchHost`. `Main` composes these modules and the desktop host.
The orbit camera lives in `scenekit`; `app/PerspectiveCamera` retains the
existing import names for callers.

The Sensors workspace tab edits RobotKit sensor definitions without exposing
runtime or hardware handles. It supports adding/removing LiDAR and IMU sensors,
selection, identity, update rate, LiDAR ray/range and angular coverage settings,
deterministic noise, link selection, and explicit shared or independent frame
mounts. Sensor changes
participate in document undo/redo and are saved atomically with the scene.
Apply/Rebuild validates and constructs a replacement RobotKit/SimKit runtime
before retiring the current one; a failed rebuild leaves the running
configuration intact. Reset restores the applied physics state without copying
unapplied editor values into it. Applying settings to physical hardware is
never automatic.

Sensor documents retain an independent model for every configured logical
robot. One application-owned simulation compiles all of those models, imports
collision-enabled scene objects as bodies, and attaches `SimulatedRobot`
adapters to the shared `RobotWorld`. Attached robots not owned by that
simulation are treated as remote and read-only. Rebuild replaces all simulated
robots and environment bodies together; pending edits never mutate active
physics, and any validation or construction failure preserves the active world.
Each robot record includes its stable identity, model name, links, joints,
limits, optional actuator, frames, sensors, and explicit world pose. Pending
state covers robot physics edits and collision-environment changes. Names,
colour, visibility, and selection do not require a physics rebuild.

Generated projects with an assembly add its occurrence links to the same
simulation, even when the document has no configured sensor robot. Link mass
and inertia come from each part's generated volume and material density. A
rebuild starts from the saved assembly joint coordinates; simulated part poses
appear in the viewport after stepping or while running, and Stop or Reset
returns to the editor pose. Joint editing in the Inspector is disabled while
simulation is active. Joint couplings use MuJoCo equality constraints and
deterministic enforcement. MuJoCo also compiles loop closures as equality
constraints; the Test backend rejects them, with the reason in the status bar and Console.

Generated parts default to collision enabled. Assembly-owned parts attach one
bounded convex hull to each link. MuJoCo uses the hull for contact; the Test
backend uses an oriented box around the hull, including its offset from the
link origin. A flat or degenerate part gets a box with at least 0.5 mm
thickness and a warning in the Sensors panel, under **Simulation**.
Loose generated parts still use scene boxes. A single hull fills bores and U-shaped openings; multiple
hulls per link, possibly generated with CoACD, are a separate future decision.
Turning collision off on one part removes its link contact on Rebuild.
Collision and mass overrides remain sparse project field edits; the saved
file schema is unchanged.

Scene rectangles persist an extrusion depth plus independent collision-enabled,
dynamic-body, and mass settings. Visibility affects rendering only. Application
runs default to the bundled MuJoCo backend, while the sensor panel can select
the Test backend used by automated checks; changing backend remains pending until
Rebuild. The perspective viewport shows the machine without sensor or link markers
by default. The visible Sensors panel reveals the inspected sensor's mount and
orientation, plus available LiDAR readings. Viewport options independently enable
all Sensors, Sensor readings, Link frames, and Collision details. Amber proximity
and red collision closest-point markers appear only for selected parts or when
Collision details is enabled; the collision query and toolbar summary are retained.
Show annotations through geometry reveals otherwise occluded inspection aids. Viewport overlays is the master
visibility switch. Authored mounts are inspectable before Play, without fabricated
readings; live inspection follows measured robot poses. These aids do not change
machine geometry or document state. Regression coverage:
`./haxeon/scripts/haxeon run --project=app/tests -- --only ViewportAnnotationsTests`.
New/Open stops and detaches the previous document's simulated
robots but leaves independently attached remote robots untouched.

## Script-owned setups

Materia setup scripts are ordinary compiled Haxe classes registered in
`SetupScriptRegistry`; they reuse `RobotModel`, `SensorConfiguration`, and the
existing simulation APIs. They are not interpreted and are **not sandboxed**:
registered code runs in the Materia process with the process's normal file,
network, and environment permissions. Evaluation returns configuration data
only—robot topology and poses, stable sensor/frame IDs and mounts, environment
objects, timestep, noise values, and backend. Runtime handles and running
behaviors remain application-owned; behavior code continues to issue commands
through the existing world while simulation is active.
Scripts remain responsible for cleaning up any temporary resources they create
during evaluation. Materia owns and disposes only the configuration placed in
the output object, including partially produced output when evaluation fails.

Open the bundled two-robot example with:

```sh
../haxeon/scripts/haxeon run --project haxeon.toml -- \
  --setup-script=materia.examples.two-robot
```

The Sensors panel identifies each selected value as `script` or `override`, reloads the registered
script transactionally, and optionally records stable-ID typed overrides. Overrides cover sensor
acquisition and mounts, robot poses, environment physics/geometry, timestep, and backend. Script
fields are otherwise read-only. Reload or validation failure leaves the active
simulation untouched; successful evaluation becomes pending configuration and
only Apply/Rebuild restarts physics. Undo/redo affects overrides, never script
source. Script-owned scene files persist the script reference, configuration
version, override-contract version, override mode, and overrides—not a competing copy of the evaluated
robots or environment. Renamed or removed IDs are reported as stale overrides.
They can be removed explicitly, while all override changes and reversions remain undoable.
Older numeric rate overrides migrate to the current typed contract when opened;
unsupported future contracts are rejected before replacing the document.
New files also store a versioned package ID, package version, SHA-256 source digest,
and SHA-256 digest of the canonical evaluated configuration. Opening a file with
different compiled script content rejects the replacement and leaves the current
project open. Legacy files acquire these identities when saved. After editing the
bundled example source, regenerate its committed source manifest with
`python3 app/tools/check-script-identity.py --write`; the scripted test command
checks that the manifest matches the source.

The same registry and validation/rebuild path has a headless entry point:

```sh
./haxeon/scripts/haxeon run --project app/scripted/haxeon.toml -- \
  materia.examples.two-robot
```

CI should use the authoritative wrapper. Its project places native output in
`app/build/scripted`, the shared ignored application build area, so jobs can cache that
directory and reuse the native dependency build:

```sh
app/scripted/test.sh
```

Scene files are UTF-8 JSON with `format: "materia.scene"`, `version: 1`, and an
`objects` array plus an optional `sensors` robot configuration. Each rectangle stores its stable string `id`, `label`, `type`,
`x/y/z`, `width/height/depth`, collision and dynamics settings, `red/green/blue`,
and `visible` fields. Selection, camera,
undo history, native handles, and docking preferences are not serialized.
The loader validates field types, unique IDs, finite coordinates, positive
dimensions, and color ranges before replacing the scene. Unsupported versions
and malformed files leave the current scene and history intact. Files are
written atomically, and history retains the saved state as an undo boundary.
Older files without physics fields remain compatible through validated defaults.

Run the scene editing, document, and CAD plate regression checks from the repository root:

```sh
./haxeon/scripts/haxeon run --project app/tests/haxeon.toml
```

Run just the document workflow checks, including native prompt responses and fallback:

```sh
./haxeon/scripts/haxeon run --project app/tests/haxeon.scene-document.json
```

The scripted regression opens and saves the two-robot setup, checks typed overrides,
steps MuJoCo, and replays both robots' sensor frames from MCAP. To also validate
that recording with an independent Python MCAP reader, run:

```sh
app/tests/scripted-mcap-independent.sh
```

The scripted inspector layout and override → Apply → Run → Pause → Reset interaction
are checked headlessly by `app/tests/scripted-inspector/haxeon.json`. To capture the
1320×900 desktop view on an isolated display, run:

```sh
app/tests/scripted-inspector-visual.sh
```

Depth precision is checked on real views. In the editor, "Copy view state"
copies the perspective viewport's camera, size and presentation cursor as JSON;
`app/tests/performance/haxeon.toml -- --depth-capture --state=FILE --out=DIR` replays it and
writes the depth image, a per-pixel map of the depth-buffer step in pixel
footprints, and a summary, failing when the step at the focus exceeds the
camera's target, or when lines crowd the frame. The checked-in views in `app/tests/depth-precision/` run with:

```sh
app/tests/depth-precision.sh
```

`Main` is a complete desktop host. It initializes NativeKit, creates a resizable
window and GPU surface, routes typed native input into the shared `UiContext`,
and renders from the surface's request-driven frame callback. The main thread
drains the event queue and waits between frames, while resize, scale, surface
loss, shutdown, and callback failures are handled explicitly. Embedders can
still create `ReferenceEditorApp` directly and call `view()`/`submit(frame)`
from another host.

Run the editor with:

```sh
../haxeon/scripts/haxeon run --project haxeon.toml
```

Use `--snapshot` after `--` for the headless workspace JSON path, or
`--reset-workspace` to discard the persisted panel arrangement before startup.
Add `--project=/absolute/path/to/materia.project.hxon --simulate` to a snapshot
run to load a generated assembly, rebuild and start MuJoCo, and print its
running state and generated-part count alongside the workspace snapshot.
Use `--perspective` to activate the GPU viewport tab at launch, including for
deterministic frame captures.

Workspace layout changes are saved by a background worker after 150 ms without
another change. It keeps the latest snapshot when changes arrive quickly and
flushes pending changes before the editor closes. Explicit Save waits for its
workspace snapshot to reach storage. The worker writes a temporary file and
renames it over the workspace file so an interrupted write cannot leave a
partial layout.

Perspective diagnostics report render dimensions, GPU composition mode, CPU
transfer bytes, and render latency in `app-state.json`. SceneKit renders into a
shared GPU image that UIKit composites directly, without an RGBA readback. The
interactive camera uses middle-drag orbit, Shift+middle-drag pan, and cursor-centered wheel zoom.
Orbit chooses the visible surface under the cursor on press, preserving its screen
position and the current zoom. The pivot stays fixed for the drag and its ring is
drawn at that surface point. A drag starting in empty space retains the previous
pivot; framing, fitting, standard views and Reset view restore the camera target as
the fallback pivot.
Alt+left-drag (with Shift for pan) is available without a middle button. Left input selects and edits.
On a touchpad, two-finger scrolling orbits around the surface under the cursor as a middle drag does, Shift+scroll pans
and Ctrl+scroll zooms toward the cursor; a mouse wheel, or a scroll the platform cannot attribute to a device, zooms.
A pause of a quarter second starts a new gesture with a new pivot. Desktops that move windows with Alt+drag (Cinnamon,
Xfce, older KDE) take that gesture before Materia sees it; the touchpad gestures do not depend on it.
Hold the right mouse button for mouse-look and WASD flight; Q/E move down/up and Shift increases speed.
Release the right button or press Escape to stop flying. Movement also stops when the window loses focus.
Press F to frame the selection and set its center as the orbit pivot; Home or the Fit button fits all visible objects.
Frame selected will fit the selected rectangle (or the whole scene when selection
is empty), while Reset view restores the documented default camera.

The editor has explicit design and simulation presentation modes. Apply/Rebuild
enters simulation mode; both running and paused simulations render and pick the
latest physics poses in perspective. Geometry editing is disabled until
Stop discards the simulation; the Design action only switches the layout.
Reset restores the applied poses, while Save always writes the unchanged design poses.

To connect the editor to a running headless robot process, pass its TCP
endpoint. The editor keeps its own NativeKit event loop and uses RobotKit's
typed client over loopback:

```sh
../haxeon/scripts/haxeon run --project haxeon.toml -- \
  --robot=127.0.0.1:17890
```

For a deterministic diagnostic run, render a bounded number of frames and
capture the visual, structural, application, event, and performance state:

```sh
../haxeon/scripts/haxeon run --project haxeon.toml -- \
  --capture-dir=build/captures/default --frames=3
```

The 3D viewport smooths geometry edges with multisampling, four samples per
pixel by default or as many as the GPU supports. Choose Off, 2x or 4x in the
viewport options menu; the choice is saved in `settings.json`. For a run that
should not touch the saved choice, such as a capture, pass `--msaa=SAMPLES`
(`--msaa=1` turns it off). The `sampleCount` in `app-state.json` is the count the
last render used.

The capture directory contains `frame.png`, `ui-tree.txt`, `layout.json`,
`app-state.json`, `frame-metrics.json`, and `events.jsonl`. Paths are resolved
from the app project directory. Native PNG capture currently uses ImageMagick's
`import`; if it is unavailable or cannot access the desktop session, the other
artifacts are still written along with `screenshot-error.txt`.

`frame-timeline.jsonl` records the duration and UI submit/render timing for every
captured frame.

The built-in worker demo uses one MuJoCo session for a rack, a dynamic part,
a walking worker, an assembly table, and a cycling robot arm. For a headless
result after ten simulated seconds, run from the repository root:

```sh
./app/run-built.sh --snapshot --worker-demo=rack-to-table --worker-demo-step=1000
```

The output reports the job, part position, current zone, and robot separation.
Omit `--snapshot` to view it in the editor. The headless capture command is in
`sim/humankit/sim/tests/README.md`; screenshots are generated under that test's
ignored build directory.

To judge a worker's pose by eye instead of by its numbers, capture frames of the rack-to-table
demo at chosen moments (headless, software GL) and lay them out on a contact sheet:

```sh
python3 app/tools/capture-worker-frames.py --seconds 1.3,2,5 --crop 1130,380,1850,680 --out /tmp/worker
```

Moments are wall-clock seconds after launch, frames are 2560x1600, and `--crop` takes a pixel box so the
worker fills each tile. Build the app first. The contact sheet needs Pillow.

For a bounded HashLink CPU/allocation/GC capture with process RSS sampled at
100 ms intervals, run from the repository root:

```sh
python3 app/tools/profile-editor.py --frames 240
python3 app/tools/profile-editor.py --no-profile --frames 240
python3 app/tools/profile-editor.py --no-profile --idle-seconds 10
python3 app/tools/profile-editor.py --no-profile --scenario tab-inspector --cycles 20
```

The output directory contains `editor.hlpc`, `editor.perfetto.json`,
`memory.jsonl`, `frame-timeline.jsonl`, `profiler.log`, and `launch.log`.
Open `editor.hlpc` with `haxeon/scripts/hlprof-live report` or view the
Perfetto file as a timeline. Profiling adds frame overhead, so compare timings
across profiled runs rather than treating them as normal frame rates. Pass editor
options after `--`, for example `-- --perspective`.

The idle mode stops its isolated editor process after the requested interval;
it reports RSS and CPU changes over the final five seconds. Captured frames also
record view, tree/style, native layout, reconciliation, custom paint, and native
render durations, along with per-frame style resolutions, cache hits and misses,
and changed-node counts.

The timed desktop capture keeps normal event-driven frame scheduling. The
`tab-inspector` scenario runs without a display server: it submits the real
editor UI, clicks Hierarchy and Sensors through `UiContext`, edits the inspector
field, and checks the committed name `Profile box`. It records each action and
submit in `actions.jsonl` and `frame-timeline.jsonl`. These headless timings
include UI tree construction and native layout, but no window or GPU rendering.

The command prints per-action frame and tree/style medians, node counts, and
style-cache misses.

To benchmark camera orbit through the complete desktop editor frame path on the
flexspline hobber (requires a display and the pinned release HashLink runtime):

```sh
export CADKIT_OCCT_DIR=/path/to/occt-release
python3 app/tools/benchmark-orbit.py --output=/absolute/path/to/orbit-run
```

For a short orbit of the editable housing example, add
`--project=framingkit/examples/housing-t2-m3.hxd --warmup=22 --frames=60`.
Run once to populate the scene cache, then compare warm opens on the same machine.
On a shared development machine, optionally add
`--launcher="$MATERIA_HEAVY_RUN --slots 4 --need 4G --label viewport --"`
to queue the editor build/run with other sessions.
The runner sets `MATERIA_ROOT` to this checkout for supplier CAD resolution
(Haxeon launches the app with `app/` as its working directory), and keeps
temporary project-generation files inside the output directory.
Compiler workers use a one-second idle timeout for these bounded runs so they
release their retained build memory and inherited queue handles promptly.
The benchmark uses an isolated default workspace at 1320×900, 4× MSAA, 60 warmup
frames, a full 360-frame orbit at one degree per frame, and eight trailing frames
to drain asynchronous GPU queries. `--msaa=1|2|4` overrides the sample count.
The `--orbit-benchmark` editor flag routes captured middle-button drags through
`UiContext` after each rendered frame, using the normal navigation handlers.
Captured camera drags suspend hover picking; ordinary hover resumes on release.
Its dedicated pointer ID prevents physical mouse motion from changing the scripted
arc; the report checks one degree per frame and constant pitch.
It preserves normal UI submission, scene presentation, lighting and geometry.
Per-frame CSV and summary JSON print to stdout; `orbit-frames.jsonl` and
`orbit-summary.json` retain CPU/GPU milliseconds, draw calls, submitted triangles
(including AO and edge triangles), and resource upload bytes. CPU phase splits
come from the desktop host and SceneKit, with routed input time also recorded;
GPU timestamps cover the scene passes. Each row pairs the camera input from
the preceding frame's completion callback with the current view setup. The report
matches queued scene work between consecutive host frame starts, including work
that begins after CPU submission. The summary's `presentation` section counts
frames with GPU image IDs, changes of image ID, and bytes read back. A failed
image or a scene pixel readback during the measured orbit fails the report.
Older traces without these counters leave image changes and byte totals unknown.
The `pacing` section splits each frame's own interval at the point where the render
thread has submitted the scene (`sceneEndMs`, then `afterSceneMs`: UI drawing, the
toolkit's composition and the wait for the compositor). Add these within a frame;
medians of overlapping phases elsewhere in the summary do not add up to an interval.
`repeatedToolkitFrames` counts GTK frames that ran no callback and showed the old
image again. Where the compositor reports presentation times, `presentedIntervalCounts`
gives how many frames stayed on screen for one refresh, two, and so on; the mean
cadence lies between those steps. Otherwise both presentation values are null.
The upload counter covers geometry/image resource updates, not per-draw uniform state.
View setup and SceneKit plan preparation are timed separately from native executor
preparation/submission. These are nested CPU phases within custom paint, not additive
to the total frame CPU time.
FPS uses frame start cadence, including host scheduling. Loading and warmup are
excluded. Missing scene renders or GPU results fail the report instead of showing
zero. Leave the editor's window focused: when another window takes the focus the editor
cancels the drag, as it does a real one, and the report fails and says so. On X11, keep
the display awake (`xset dpms force on` if needed): power saving can throttle the frame
clock below 1 fps. The runner records `display-timeline.jsonl` and rejects measured
windows that overlap DPMS Off, Standby or Suspend. Unsupported display-state queries are
recorded as unavailable. It does not change power settings.
Use `--report-only` with the same frame/warmup settings to regenerate a report.
Check report aggregation and failure handling without a display with
`python3 app/tools/test-benchmark-orbit.py`.

Use `--project=/absolute/path/to/materia.project.hxon` on the runner to repeat
the same orbit on another machine (for example `bench-mill/materia.bench.project.hxon`
or `machine-tending/materia.project.hxon` under `manufacturing/machinekit/examples`). Prime each
project's cache before comparing warm opens. The summary also includes median/p95
GPU time and draw/triangle work per pass. Native scene captures write a sibling
`scene-timeline.jsonl.inventory.tsv` with the latest node names, geometry/material
IDs, base triangle and stroke counts, and hidden/culled flags. Inventory export
runs only when the scene snapshot changes and precedes scene timing.

Surface display LOD uses cached index buffers over the original vertices. Only
untextured opaque meshes with at least 8,192 triangles, constant vertex colour and
no feature strokes qualify. The largest projected instance controls each existing
instance group: its simplification metric must project to at most 0.05 target
pixels. The metric includes position and normals (normal weight 0.5); it is a
meshoptimizer error estimate, not a strict Hausdorff bound. A conservative
perspective/AABB scale also handles reflected and nonuniform instance transforms.
Sections, selection, hover, source-face overlays and read-only inspection retain
full detail. Picking and AO always use original geometry. Geometry revisions
rebuild the LOD cache; camera frames select an index buffer without LOD uploads.
Existing visibility/culling changes can still update instance buffers.
The capture reports `lodDrawCalls` and `lodTrianglesSaved` separately. LOD creation
is paid once on first geometry preparation, outside the warmed orbit window.
Use `--frame-object=project:machine/hob` for a close-zoom comparison using the
editor's existing frame-object command; omit it for the standard whole-machine path.

The benchmark builds the app and runs it from its launch plan (`launch-plan.json` in the
output). `--launch-plan=PLAN` runs a build planned earlier
(`haxeon run --project app --launch-plan PLAN`) instead: for paired native renderer
variants, build each variant and plan it, then benchmark each plan. The benchmark records
the plan's `identity` and the renderer library the plan loads (its path and SHA-256).
Use the same app, project, workspace dimensions and renderer build flags for both
variants; keep the baseline build and its source commit alongside the capture artifacts.
Frame, GPU and orbit-input times are on the platform clock; display power samples are
placed on it with the clock reading in `frame-metrics.json`.

UIKit's reusable Component Lab can be opened through the same desktop host:

```sh
../haxeon/scripts/haxeon run --project haxeon.toml -- --lab
../haxeon/scripts/haxeon run --project haxeon.toml -- \
  --story=text-field/editing --capture-dir=build/captures/text-field --frames=3
```

Applications can supply their own `ComponentStoryRegistry`; the built-in lab
catalog is used when no registry is provided.

The project metadata lives in `haxeon.toml`; the UI showcase compiler command
is the reference for supplying the shared UI and FFI source roots when building
this app against the repository checkout.

## Judging a job by eye

`python3 app/tools/worker-event-sheet.py --out /tmp/events --crop 700,300,1700,1000` runs the rack-to-table job headless with a trace
(`--snapshot --worker-demo=rack-to-table --worker-demo-step=N --worker-demo-trace`), reads when each action began, and captures a frame a moment
after each with its name on the tile, in a contact sheet. `--asset sim/animkit/assets/quaternius-ual/ual-work.glb --surface 0.6` makes a temporary variant
with the library character and lower tops (the example is put back afterwards). `capture-worker-frames.py` takes frames at moments you choose.

## The worker gallery

`./app/run-built.sh --worker-demo=gallery` (or *Worker gallery* on the Start page) opens `app/examples/worker-gallery.materia`: six workers side by side, 6 m apart, each
with a rack, a table and a part, running a short document job in the one simulation. The lanes are the cases the worker is built for: the bundled
worker at table height (the rack-to-table demo as it was); the library character bending over 0.8 m deep tops; crouching to a bench at 0.6 m; kneeling to
a shelf at 0.35 m; using the left hand and turning right round to a table behind it; and using both hands for a long part and then pressing a panel. The file is written
by `app/tools/make-worker-gallery.py` (`--check` says whether it is up to date); `--snapshot --worker-demo=gallery --worker-demo-step=N` runs it headless and prints each
worker's result and the tick it finished at, and `WorkerGalleryTests` holds all six to finishing with the part on its table.

Browser Start pages use the same example catalog as desktop. Only a small index
loads at startup; selecting an example acquires hash-verified prebuilt project or
scene files and required animation assets. Downloads support cancellation and retry,
and OPFS retains both source artifacts and prepared scenes for later opens. The
native build publishes the downloadable files; see [browser examples](web/README.md#examples-and-local-storage)
for hosting, bundle reuse and checks.

## Inspection camera

In Simulate mode, the 3D toolbar's **Camera** button opens an independent
inspection view below the right-hand Sensors/CNC tabs. The camera pane and
button are hidden in Design; returning to Simulate restores its layout.
Drag its tab into another dock group; the workspace remembers its placement
for the Simulate session. **Picture in picture** moves that same view
into the main viewport, and **Dock** returns it to a pane. `--inspection-camera`
requests the pane when Simulate mode is entered (with `--simulate`, at launch).

Scene-authored presets choose a target, framing and camera-local hidden parts.
The camera follows target translation while keeping its orientation steady when
the part rotates. Use the mouse wheel over the inspection image or the zoom
buttons. Orbit and pan use the regular 3D viewport gestures; Reset restores the
preset at the target’s current position. Navigation stays independent of the
main view and cannot select or edit parts. Zoom changes the lens rather than
moving into the geometry; wheel
events stay within the inspection view, including at its zoom limits.
Both views show the same live simulation and stock; inspecting does not change
selection, document visibility or history. Scenes without presets can inspect
the selected part.

Generated scenes supply an `AssemblyPresentation` beside the engineering
assembly and state. Its named views use typed occurrence selectors, framing,
visibility rules and section planes. The main viewport, inspection dock and
picture in picture share these controls, each with its own session cursor.
**Reset view** restores the generated default. The **Explode** slider and procedure
**Previous / Next / Restart** controls change display poses only. Movements show
Checked, Illustrative, Stale or Failed evidence; a failed withdrawal stays visible.
Simulation disables presentation motion. Authored views, offsets and procedures are saved
in the document; navigation and procedure progress are session state.

Select an assembly part and choose **Edit explode offset**, then drag the orange
handle along its offset direction. Release to save one undoable edit; **Cancel
offset edit** or Escape discards the preview. The handle follows the stored
direction, or the parent Z direction for a new offset. Simulation disables editing.


## Unified hobber scene

`machines/flexspline-hobber/hobber.scene.json` opens one enclosed
machine with a detailed tool and cup. The viewport's Play scenario controls
select Idle / doors, Cutting (default), or Load / cut / unload. Pause before
changing scenarios; selecting another resets the runtime and stock without
changing the document. Play drives the selected scenario through measured guard
feedback. Full-cycle transfers require open/unlocked doors and standstill; the
actual cut requires closed/locked feedback. Faults never restart a cycle.

The assembly view list provides enclosed, transparent and cutaway views.
Physical bodies, switches and guard-lock logic remain installed. Each viewport
keeps its own view and section state.
A CNC job may carry `machining.mission: {id, label}`. This names a finite,
single-program machining task executed by the existing CNC player. Its Mission
view follows the player's real state, including feed hold, failure and completion;
it does not create robot steps or a second executor. Named machining missions
require `loop: false` (or omitted). Existing unlabelled CNC demos remain compatible.
`machining.kinematicPreview: true` explicitly opts a packaging model into ideal
motion with authored positive axis velocity and acceleration limits. Travel and
stock/tool geometry checks still apply; motor-load plan checks and drive-error
allowances do not. The Mission view displays this mode. Omitting the flag retains
the existing drive-qualified CNC behavior.
