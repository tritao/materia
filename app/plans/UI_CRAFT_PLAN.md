# UI Craft Plan: World-Class Visual & Ergonomic Polish

Scope: systematic, evidence-backed visual and ergonomic polish across Materia's
Haxeon UI primitives, shared chrome, 3D/2D viewport HUD, and vertical workbenches
(CAD, BIM, Machine/CNC, Robotics, Start & Settings), backed by headless GPU
visual regression (`app/tools/visual-gallery.py`) and automated `UiAudit` rules.

Complements the functional usability plans (`USABILITY_BASICS.md`, `USABILITY_CAD.md`,
`USABILITY_BIM.md`, `USABILITY_MACHINE.md`, `USABILITY_CODE.md`, `USABILITY_PRINT_VISION.md`).

## Method: 4-Layer Systematic Loop

Every UI improvement follows the same four layers so fixes compound across
screens and never regress:

1. **Layer 1 — Design System Primitives (`--lab` + Haxeon UI)**
   Fix spacing, typography, elevation, and high-leverage controls once at the
   primitive layer before touching individual workbenches. Capture `--lab`
   headlessly in light + dark + 2× scale as a visual golden gallery.
2. **Layer 2 — Automated Aesthetic & Ergonomic Rules (`UiAudit` + Lint)**
   Encode visual craft criteria as automated checks so regressions fail CI
   before reaching review.
3. **Layer 3 — Workbench Audit Rubric (36 Light + 36 Dark Journeys)**
   Evaluate every domain in `app/build/usability-visual/index.html` against a
   fixed 6-point rubric:
   - **Canvas dominance**: 2D/3D model owns ≥60% of the window; chrome stays quiet.
   - **Visual hierarchy**: at most 1 primary CTA per panel; clear separation
     between docked panels, floating HUD, and popovers.
   - **Noise reduction**: remove repeated helper copy (`Schema default`, columns
     of `"None"` boxes, duplicate status badges).
   - **Control affordance**: inline units, scrubbable numbers, keycap shortcut
     badges, crisp hover/active/disabled states.
   - **Light/dark parity**: chrome, 3D backdrop, workplane grid, ViewCube,
     annotations, and thumbnails equal in quality across both themes.
   - **Responsive grace**: `1600×1000`, `1024×720`, `900×720`, and `600×500`
     stay clean with zero awkward wrapping or overflow.
4. **Layer 4 — Visual Regression Lock (`--baseline` + `export-docs`)**
   Before each wave, save the previous capture as `--baseline`. After the wave,
   run:
   ```sh
   env -u DISPLAY -u WAYLAND_DISPLAY python3 app/tools/visual-gallery.py run \
     --video --both-themes --burn-captions --strict \
     --baseline app/build/usability-visual-prev \
     --export-docs docs/shots.json
   ```
   Review Before/After split sliders across all 36 journeys, confirm 0 unintended
   regressions, and refresh curated manual screenshots and looping clips automatically.

## Waves (Prioritized by Screens Improved × Visual Impact / Effort)

| Wave | Focus | Key Targets | Status |
|---|---|---|---|
| **W0** | Headless visual pipeline, dark 3D viewport & manual embeds | `HeadlessUiHost`, `VisualRecorder`, hierarchical `visual-gallery.py`, dark 3D backdrop + light grid + dark ViewCube, `docs/shots.json` | **Done** |
| **W1** | Automated craft rules in `UiAudit` & Component Lab capture | WCAG AA `LowContrast` rule (36/36 light + dark strict pass), `WrappedFormLabel` desktop form-label wrap rule + synthetic test + cramped label fixes, `--lab-capture=<DIR>` headless Component Lab light/dark/2× golden gallery | **Done** |
| **W2** | High-leverage Inspector & Settings primitives | Inline-unit numeric fields (`300 mm`) + horizontal drag-scrubbing, compact inline `X/Y/Z` & `W/H/D` vector rows with R/G/B axis pips, quiet blue modified-dot + ghost `IconButton` utility icons, tinted section headers, quiet `Schema default` suppression, `<kbd>` keycap shortcut badges (`Ctrl` + `D`) & quiet `Add shortcut…` in Settings › Shortcuts | **Done** |
| **W3** | Tool-palette decluttering (CAD Sketch & Part Tools) | Unified floating Sketch HUD toolbar pill (`surfaceRaised`, flat `ToolbarButton` pills, vertical hairline group dividers, full width clear of ViewCube); `PART TOOLS` divider + `FEATURES` / `SKETCHES & DATUMS` / `FACE TOOLS` sections | **Done** |
| **W4** | Start page & empty-state polish | Unlocked 17 shipped ADR-006 machine PBR thumbnails in `StartExamplePreview.hx`; calm actionable empty-state card (`Open examples`, `Command palette`) in `InspectorPanel.hx` and empty-scene hint in `HierarchyPanel.hx` | **Done** |
| **W5** | Unified 4-corner Viewport HUD & contextual hints | Immutable `ViewportPalette.fromTokens(tokens)`; `ViewportOrientationCubeWidget` in `topRight` HUD slot of `EditorToolbar.layers` with hover & click; docked contextual `ViewportShortcutStrip` along the bottom edge of the 3D viewport adapting live to Sketch, Mate, Move, Simulate, and Design modes | **Done** |

## Wave Details

### W1 — Automated Craft Rules (`UiAudit`) & Component Lab Capture

- **Contrast check (`LowContrast`)**: Resolve effective background color by
  walking ancestors from each `LayoutVisualKind.Text` node, compute WCAG 2.1
  contrast ratio against `node.textStyle.color`, and flag `< 4.5` for normal
  text (`< 3.0` for large/bold text or disabled controls). Run on both light and
  dark themes.
- **Form label wrap check (`WrappedFormLabel`)**: Flag short Inspector/form
  field labels (e.g. `Hole diameter (m)`) whose laid-out height exceeds 1.6×
  line height at desktop width (`≥1280 px`), catching cramped label columns
  automatically.
- **Hardcoded color lint**: Flag raw `Color.rgba(...)` in `app/src/chrome/`,
  `cad/ui/src/SketchPanel.hx`, and panel views outside theme tokens or
  explicit semantic 3D/2D overlay palettes.
- **Component Lab visual golden**: Add `--lab-capture=<DIR>` using
  `HeadlessUiHost` to dump every `--lab` story in light + dark + 2× scale into
  an HTML gallery for primitive review.

### W2 — Inspector & Settings Primitives

- **Scrubbable inline-unit numeric input**: Drag horizontally on the numeric
  field (Shift = 0.1× fine, Ctrl = snap), display unit suffix muted inside the
  right edge of the input (`mm`, `m`, `°`, `%`) instead of repeating `(mm)` in
  every label.
- **Inline `X / Y / Z` vector row**: Render Transform Position / Rotation / Size
  as compact 3-column rows with subtle R/G/B left accent pips, cutting vertical
  Inspector height by ~40% on scenes and CAD parts.
- **Quiet default indicators**: Replace repeated `Schema default` captions under
  untouched BIM fields with a clean blue modified-dot + hover reset icon on
  changed fields only.
- **Shortcuts keycap badges**: Replace full-width `"None"` buttons in
  `Editor Settings › Shortcuts` with subtle ghost `"Add…"` triggers on hover and
  crisp `<kbd>`-style keycap pills (`Ctrl` + `S`) for bound commands.

### W3 — CAD Sketch & Part Tools Decluttering

- **Sketch HUD bar**: Replace the 3-row 16-pill text wall over the 3D canvas
  with a single-row grouped icon bar (`Select | Draw | Modify | Pattern | Constrain`),
  showing tool name + single-key shortcut on hover and keeping the 3D sketch
  canvas unobstructed even at `900×720`.
- **Part Tools**: Group `PART TOOLS` into compact collapsible icon-grid sections
  (`Create`, `Modify`, `Datums`) with clear disabled-state tooltips.

### W4 — Start Page PBR Thumbnails & Empty States

- **Example PBR thumbnails**: Batch-render consistent light/dark shaded
  thumbnails for all 33 bundled Start page examples via `HeadlessSceneRenderer`
  (matching the Recent Files PBR card style already verified in
  `codeTabsAndMaterials`).
- **Actionable empty states**: Give empty Inspector, empty Scene, and empty
  Console subtle centered/quiet hints with direct quick actions (`+ Add part`,
  `Open example`, `Ctrl+K Command palette`).

### W5 — Unified 4-Corner Viewport HUD & ViewCube Widget

- **Rule**: Canvas custom-paint overlays (`ViewportOverlays`,
  `ViewportSketchOverlay`, `ViewportHandleGizmo`) draw **only** world-projected
  or pointer-anchored graphics — never fixed screen-corner chrome.
- **ViewCube as UI widget**: Mount `ViewportOrientationCube` in the `topRight`
  slot of `EditorToolbar.layers` with real bounds and semantics so `UiAudit`
  enforces non-overlap against every future viewport overlay automatically.
- **Contextual viewport footer**: Consolidate scattered interaction hints into a
  single low-contrast shortcut strip along the bottom edge of the active 2D/3D
  viewport, updating live for Sketch, Mate, Move, and Simulate states.
