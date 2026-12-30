---
title: Settings
description: The Editor Settings dialog, rebinding shortcuts, and where the editor keeps settings, recent files and the panel layout.
status: draft
---

# Settings

Open **Editor Settings** with Ctrl+, or from **More**. The dialog has two
tabs, **General** and **Shortcuts**, and a **Close** button. Changes apply and
are saved as soon as you make them; there is no OK or Cancel.

## General

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-settings-general.webp" width="1020" height="808" alt="The Editor Settings General tab in light mode" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-settings-general-dark.webp" width="1020" height="808" alt="The Editor Settings General tab in dark mode" loading="lazy">
<figcaption>Editor Settings › General, with category tree and instant search filter.</figcaption>
</figure>

The left side is a tree of categories, the right side the selected category's
settings. **Filter Settings** narrows both to settings whose name or path
matches; **Advanced Settings** shows settings marked advanced (Materia has none
yet). Settings that need a restart are marked with
`*` (none do yet).

| Category | Setting | Default | What it does |
|---|---|---|---|
| Interface › Start Page | Show at Startup | On | Open the Start page when the editor starts without a file to open. Same as the checkbox on the Start page. |
| Interface › Theme | Color Scheme | Light | Light or Dark. **Toggle dark theme** changes it too. `--dark` overrides it for one run. |
| Editors › 3D | Anti-Aliasing Samples | 4 | Samples per pixel for edges in the 3D view, 1 to 16; 1 turns anti-aliasing off. Off, 2x and 4x in the viewport's **View** menu change it too. `--msaa` overrides it for one run. |
| Editors › 3D | Lighting | Studio | Studio, Soft or Contrast. |
| Editors › 3D | Show Cosmetic Threads | On | Draw nominal threads on named bore and shank faces. |
| Editors › 3D › Grid | Show Grid | On | The floor grid; same as **Grid** in the viewport. |
| Editors › 3D › Grid | Snap to Grid | Off | Round dragged and placed objects to the grid spacing; same as **Snap**. |
| Editors › 3D › Grid | Spacing | 0.2 m | Grid line spacing and snapping step, 0.01 to 10 m. The viewport's **View** button shows it, and its menu offers 0.1, 0.2 and 0.5 m. |
| Editors › 3D › Annotations | Collision details, Sensors, Sensor readings, Link frames, Show annotations through geometry | Off | Extra inspection aids in the 3D view; same as the items in the **View** menu. |
| Editors › 3D › Simulation | Show Viewport Overlays | On | Show the enabled annotations and, while a simulation runs, a mission's route, costmap, sensed obstacles and odometry. |
| Editors › 3D › Collision | Show Collisions | On | While editing, tint colliding objects red and near ones amber, and join their closest points. |
| Editors › 3D › Collision | Near Distance | 10 mm | How close two objects must be to count as near, 0 to 1000 mm. |
| Machine › Printer | Moonraker Address | empty | `host` or `host:port` (port 7125 unless given) of the Klipper printer that the Printer commands and the CNC panel's **REAL PRINTER** section talk to. |
| Machine › Printer | Klipper Config File | empty | The `printer.cfg` that **Printer: Install Klipper config…** uploads. |

The anti-aliasing default is the viewport's standard sample count, 4; a
graphics card that cannot do it uses as many as it supports. The definitions
are in `app/src/AppSettings.hx`.

The toolbar and viewport buttons for the grid, snapping, lighting, collisions,
cosmetic threads, overlays and theme change these same settings, so what you
choose there is remembered too.

## Shortcuts

<figure class="manual-figure">
<img class="manual-shot shot-light" src="/screens/manual-settings-shortcuts.webp" width="1020" height="808" alt="The Editor Settings Shortcuts tab in light mode" loading="lazy">
<img class="manual-shot shot-dark" src="/screens/manual-settings-shortcuts-dark.webp" width="1020" height="808" alt="The Editor Settings Shortcuts tab in dark mode" loading="lazy">
<figcaption>Editor Settings › Shortcuts, listing every command by category with inline rebinding.</figcaption>
</figure>

The **Shortcuts** tab lists every command, grouped by the first part of its ID
(Editor, Scene, Sim, Workspace, Assembly, Printer, Start, Console), with its
current shortcuts. **Filter by name or shortcut** narrows the list.

- **Rebind**: click a command's shortcut button, then press the new key chord.
  Modifier keys alone keep it waiting; Escape cancels.
- **Conflicts**: a chord another command already uses is moved to this one,
  and the tab says which command lost it.
- **Reset** (the arrow icon) restores the command's default shortcut, and warns
  if another command now has the same chord.
- **Remove** (the cross icon) leaves the command without a shortcut.

Menus, the command palette and button tooltips show the new shortcut at once. The
toolbar's Play and Pause follow **Simulation: Play / Pause**, not **Simulation:
Play**.

Only shortcuts that differ from the defaults are saved. The default for every
command is in [Commands and shortcuts](commands.md). Keys handled by a panel
rather than a command, such as the viewport's fly keys, cannot be rebound.

## Where settings are stored

| What | File |
|---|---|
| Settings, changed shortcuts, recent files | `settings.json` |
| Design layout of the dock | `workspace.json` |

Both are in your configuration directory, wherever the editor is started:
`$XDG_CONFIG_HOME/Materia/` (else `~/.config/Materia/`) on Linux,
`~/Library/Application Support/Materia/` on macOS and `%APPDATA%\Materia\` on
Windows. Set `REFERENCE_EDITOR_WORKSPACE` to another path to move the layout
file, and `settings.json` moves with it, into the same directory.

`settings.json` holds only values that differ from their defaults, under
`values` keyed by setting path (for example `editors/3d/grid/spacing`), plus a
`state` object with `recent` (the last ten files opened or saved), `shortcuts` (for
example `{"editor.save": ["ctrl+s"]}`) and `sceneCard` (where the card in the 3D view
rests, and whether it is folded). It is rewritten in one
step on every change. A value that no longer fits its setting falls back to the
default, values for settings this build does not know are kept, and a damaged
file only resets these conveniences. Delete the file to return to every
default.

If there is no `settings.json` but an older `preferences.json` exists beside the
layout file, the editor imports its Start page choice, anti-aliasing and recent
files once and leaves the old file in place.

The layout file holds only the Design layout; the Simulate layout lasts for
the session. `--reset-workspace` or **Reset workspace** returns to the default
layout.

Documents never hold settings, and settings never hold document content. The
caches under `~/.cache/materia` are separate again; see
[Starting the editor](start-and-projects.md#files-you-will-see).

## See also

- [The workspace](workspace.md)
- [Commands and shortcuts](commands.md)
- [NativeKit and UIKit](../concepts/platform/nativekit-and-ui.md)

## Open questions

- **The README does not cover this dialog.** `app/README.md` does not mention the
  Editor Settings dialog, the Shortcuts tab or the printer settings.
