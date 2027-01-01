---
title: The 3D viewport
description: Move the camera, select and hover parts, drag objects and joints, pick faces for mates, and change what the 3D view shows.
status: draft
---

# The 3D viewport

The **3D** panel shows the open scene. It has a toolbar along its top, a
view-angle button in the top-left corner of the picture, and, for projects with
assembly views, variants or a mission, a
[scene controls card](simulate.md#the-scene-controls-card) that you can drag to any
corner.

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-cad-part-viewport.webp" width="1600" height="1000" alt="A parametric CAD part in the 3D viewport with ViewCube, feature edges and 3D dimensions" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-cad-part-viewport-dark.webp" width="1600" height="1000" alt="A parametric CAD part in the 3D viewport (dark theme) with ViewCube, feature edges and 3D dimensions" loading="lazy">
<figcaption>A CAD part in the 3D viewport with the orientation ViewCube, live 3D dimensions, feature timeline and Inspector.</figcaption>
</figure>

## Move the camera

| To | Do |
|---|---|
| Orbit | Middle-drag, or Alt+left-drag |
| Pan | Shift+middle-drag, or Shift+Alt+left-drag |
| Zoom | Mouse wheel |
| Fly | Hold the right button and move the mouse to look; W, A, S, D move, E goes up, Q goes down, Shift moves four times faster |
| Stop flying | Release the right button, or press Escape |
| Frame the selection | F, or **Frame** |
| Fit everything visible | Home, or **Fit** |
| Return to the default camera | **Reset** in the viewport toolbar |

Orbiting turns around the surface under the cursor when the drag starts, and a
small ring marks that point; a drag that starts over empty space keeps the
previous centre. The wheel zooms towards the surface under the cursor. Flying
also stops when the window loses focus. A right click that does not move opens
the [context menu](#the-context-menu) instead.

**View angles.** The button in the top-left corner of the picture names the
current view. Click it for **Default perspective**, **Top view**, **Front
view** and **Right view**.

## Select and hover

- **Click** a part to select it. Selection in the 3D view and the Hierarchy are
  the same: the row is highlighted, its groups open and the tree scrolls to it.
- On a CAD part, the click also selects the face or edge under the cursor; the
  Inspector names it ("Selected face 3").
- **Click empty space** to clear the selection.
- **Hover** highlights the part, or the face of a CAD or generated part, under
  the cursor. While a simulation runs, hover and selection follow the simulated
  positions.
- **Space** shows or hides the selection, like the eye in the Hierarchy. A
  hidden part stays selected, so pressing Space again shows it. In the 3D view
  this works only while no simulation exists; the Hierarchy's eyes and the
  **Visibility** popup work at any time.

Hidden parts are not drawn and cannot be clicked. Visibility affects only the
view; collision and simulation ignore it.

## The context menu

Right-click without moving the mouse to select what is under the cursor and open
a menu for it. Moving the mouse or pressing a fly key while the button is held
flies the camera instead, and no menu opens.

The menu has, from the top:

- **Frame selected** and **Fit all**;
- **Show / hide**, **Isolate selected** and **Show all**;
- **Duplicate**, **Delete** and **Add hole on selected face**;

followed by the four **Mate faces** commands and **Make the mates a joint**.
Commands that do not apply are greyed, and shortcuts are shown beside the items
that have one. Escape or a click outside closes it. To add objects use **Add** in
the Hierarchy; grid and overlay options are in the viewport toolbar.

In a part document (`.part.hxon`) the right click leaves the selection as it is.
The menu does not open while you edit a sketch or pick a face for a mate.

## Move things

Moving is possible only while no simulation exists and the document is not
owned by a setup script.

**Scene objects.** Left-drag an object to move it in its horizontal plane. The
point you grabbed stays under the cursor, positions snap to the grid when
**Snap** is on, and releasing makes one undo step. Escape cancels the drag.

With an object selected, the arrow keys nudge it by 0.1 m and Shift+arrow by
1 m; each nudge is its own undo step. Delete removes it, and Ctrl+Z brings it
back.

**Joints of a generated machine.** Left-drag a part of an assembly to move it
along its joints. The viewport toolbar says what is being dragged, or why the
part does not follow. For exact positions use the [Machine panel](workspace.md#machine).

**Sketches.** While a sketch is being edited, left-drag on the sketch plane to
draw a rectangle, or drag an existing sketch point to move it; its constraints
are kept. Escape cancels the current drag. See
[CAD documents](../concepts/modelling/cad-documents.md).

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-cad-sketch-hud.webp" width="1292" height="740" alt="Active sketch editing in the 3D viewport with the constraint status pill, tool strip and ViewCube" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-cad-sketch-hud-dark.webp" width="1292" height="740" alt="Active sketch editing in the 3D viewport (dark theme) with the constraint status pill, tool strip and ViewCube" loading="lazy">
<figcaption>Sketch editing HUD in the 3D viewport showing live constraint status, sketch tools and driven dimensions.</figcaption>
</figure>

## Add a mate between two faces

1. Run one of **Mate faces: Planar**, **Coaxial**, **Parallel** or
   **Perpendicular** from the context menu or the command palette (Ctrl+K).
2. Click a face of an assembly part. The viewport toolbar prompts for each
   step.
3. Click a face of another part. Flat and round faces can be mated.

Escape cancels the pick. The status bar then reports whether the mates are
satisfied. See [Assemblies and mates](../concepts/modelling/assemblies-and-mates.md).

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-cad-assembly.webp" width="1600" height="1000" alt="A mated multi-part CAD assembly in light mode showing the floating Assembly bar, exploded view and Inspector" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-cad-assembly-dark.webp" width="1600" height="1000" alt="A mated multi-part CAD assembly in dark mode showing the floating Assembly bar, exploded view and Inspector" loading="lazy">
<figcaption>A mated multi-part assembly exploded to 50%, with the floating Assembly quick bar and Inspector cards.</figcaption>
</figure>

## The viewport toolbar

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-viewport-visibility.webp" width="960" height="680" alt="The 3D viewport toolbar with the Component visibility popover open" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-viewport-visibility-dark.webp" width="960" height="680" alt="The 3D viewport toolbar with the Component visibility popover open in dark mode" loading="lazy">
<figcaption>The viewport toolbar with the Component visibility popover open for isolating or hiding parts.</figcaption>
</figure>

From left to right (when there is no room for labels, hover over a button to see
its name and shortcut):

- **Frame**, **Fit**, **Reset**: the camera actions above.
- **Camera** (Simulate only): opens the inspection camera. See
  [Simulating](simulate.md#the-inspection-camera).
- **Ortho**: switch between perspective and orthographic projection.
- **Grid**: show or hide the floor grid.
- **Snap**: snap dragged and placed objects to the grid.
- **View** (labelled with the grid spacing, for example "View · 0.2 m"): a menu
  with three headings. **Grid** has spacing 0.1, 0.2 and 0.5 m. **Lighting** has
  Studio, Soft and Contrast. **Display** has anti-aliasing Off, 2x and 4x (options
  the graphics card cannot do are greyed);
  **Toggle collisions**; **Cosmetic Threads**;
  **Pipes and cables**, the service routes of a building; and **Viewport overlays** with the
  annotations it controls: **Sensors**, **Sensor readings**, **Link frames**,
  **Collision details** and **Show annotations through geometry**. Check marks
  show what is on.
- **Visibility**: a checkbox tree of every component. It stays open while you
  tick boxes, has its own expansion and scrolling, and offers **Show all** and
  **Isolate selected**. A mixed box means a partly visible group. Escape or a
  click outside closes it. It works during simulation too.
- **The CAD display button**: cycles **Feature edges**, **All edges** and
  **Shaded**. Feature edges hides edges between smoothly joined faces. This
  changes the display only.
- **A status message**: what a drag or mate pick is doing, or else a summary of
  collisions.

Machines with an enclosure scenario, such as the flexspline hobber, add a row
below the toolbar with **Scenario**: Idle / doors, Cutting, or Load / cut / unload.
Pause a running simulation to change it; changing it resets the run.

## Collisions and section views

**Collisions.** While **Toggle collisions** is on (the default), objects that
intersect are tinted red and objects closer than the near distance (10 mm by
default) amber, with a line between their closest points. The toolbar
summarises what it found. The tint never changes the parts' materials. See
[The collision model](../concepts/modelling/collision.md) and
[Settings](settings.md).

**Section views.** **Inspect** beside an axis in the Machine panel frames its
moving part and cuts away the near half of the model. **Flip side** reverses
the cut and **Close section** returns to the view and camera you had before. A section
changes only the view and picking, not the document.

## Simulation overlays

While a simulation runs, the viewport draws a mission's route, costmap, sensed
obstacles and odometry, and the LiDAR rays of the sensor you are inspecting, or
of every sensor when **Sensor readings** is on. **Viewport overlays** (in the
**View** menu and **More**) hides them all.

## See also

- [SceneKit rendering](../concepts/platform/rendering.md)
- [Frames and transforms](../concepts/foundations/frames.md)
- [The workspace](workspace.md)
- [Commands and shortcuts](commands.md)
