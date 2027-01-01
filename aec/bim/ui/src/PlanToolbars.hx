package materia.bim.ui;

import haxeon.ui.widgets.layout.Box;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.EditorStyles;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/**
 * The toolbars of the 2D plan: its ribbon, the strip with the active tool's controls, the note on why a tool cannot
 * work yet, and the bar styles and buttons that the other building views share.
 */
class PlanToolbars {
  static function toolbarIconStyle(paddingX:Float = 6.0):LayoutStyle {
    final style = LayoutStyle {padding = Insets(paddingX, 5.0, paddingX, 5.0), childGap = 4.0};
    return style;
  }

  public static function selectStyle(width:Float):LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(28.0)};
    return style;
  }

  public static function dividerV(tokens:ThemeTokens):View {
    return Box(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0), tokens.border);
  }

  public static function dividerH(tokens:ThemeTokens):View {
    return Box(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border);
  }

  static function primaryBarStyle(tokens:ThemeTokens):LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(38.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4.0,
      padding = Insets(8.0, 4.0, 8.0, 4.0),
      background = tokens.surfaceRaised
    };
    return style;
  }

  /** A primary bar that adds rows in a narrow pane instead of cutting its buttons off. */
  public static function drawingBarStyle(tokens:ThemeTokens):LayoutStyle {
    final style = primaryBarStyle(tokens);
    style.height = LayoutAxis.fit(38.0);
    style.wrapMode = LayoutWrapMode.Wrap;
    style.rowGap = 4.0;
    return style;
  }

  public static function contextBarStyle(tokens:ThemeTokens):LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      rowGap = 4.0,
      padding = Insets(8.0, 5.0, 8.0, 5.0),
      background = tokens.surfaceRaised
    };
    return style;
  }

  public static function toolbarButton(label:String,
      icon:Null<IconName>,
      hint:String,
      onClick:() -> Void,
      ?pressed:Bool,
      ?trailingIcon:IconName):View {
    final btn = Button(label, toolbarIconStyle(label == "" ? 6.0 : 7.0), onClick, null, ButtonVariant.Navigation,
      pressed, [EditorStyles.ToolbarButton], icon, trailingIcon, null, null, null, null,
      haxeon.ui.Length.px(trailingIcon != null ? 12.0 : 14.0), hint);
    return Tooltip(btn, Text(hint), placement: TooltipPlacement.Below);
  }

  /** Why `tool` cannot work on this level yet, or null. */
  public static function missing(state:ArchitectureSession, tool:String):Null<String> {
    final level = state.plan.levels[state.floorIndex];
    final walls = level.walls.length > 0;
    final rooms = level.spaces.length;
    final onlyPolygons = rooms == 0 && level.polygons.length > 0;
    return switch tool {
      case "Stair": state.floorIndex + 1 < state.plan.levels.length ? null : "Stairs need a level above this one.";
      case "Polygon": null;
      case "Partition": if (rooms > 0) null else if (onlyPolygons) "Partition works on rectangular rooms."
        else "Draw a room first. Partition splits one in two.";
      case "Merge": rooms > 1 ? null : "Merge needs two adjacent rooms on this level.";
      case "Extend": if (rooms > 0) null else if (onlyPolygons) "Extend works on rectangular rooms."
        else "Draw a room first. Extend adds to its edge.";
      case "Door", "Window": walls || level.polygons.length > 0 ? null : "Draw a room or wall to place this in.";
      case "Balcony", "Terrace": walls ? null : "Draw a room first. This attaches to its exterior wall.";
      case "Cabinets": if (level.walls.exists(w -> w.independent())) null
        else if (walls) "Cabinets need a standalone wall. These belong to rooms, so draw one with the Wall tool."
        else "Draw a wall with the Wall tool first. Cabinets need a standalone wall.";
      case "Split", "Join": walls ? null : "Draw a wall first.";
      case "Promote": walls ? null : "Draw walls that enclose an area first.";
      case "Beam": state.plan.building.columns.count(c -> c.crosses(level)) > 1 ? null
        : "Beams span two columns. Place two on this level first.";
      case "Bearing": state.floorIndex == 0 ? null : "Bearing walls are edited on the lowest level.";
      default: null;
    };
  }

  public static function toolNote(state:ArchitectureSession, reason:String, tokens:ThemeTokens):View {
    final style = contextBarStyle(tokens);
    style.wrapMode = LayoutWrapMode.NoWrap;
    final offersLevel = state.tool == "Stair";
    final grow = LayoutStyle();
    grow.width = LayoutAxis.grow();
    final items = [Keyed("reason", Text(reason, grow, tokens.textSecondary,
      TextStyleOverride.paragraph(TextWrap.Word)))];
    if (state.tool == "Stair")
      items.push(Keyed("add", Button("Duplicate level above", null, () -> state.addLevelAbove())));
    // Beside the button, a narrow pane would leave the reason a word or two per line.
    return offersLevel && !state.widePlan ? Column(items, style) : Row(items, style);
  }

  public static function planRibbonHeader(state:ArchitectureSession,
      tabs:Array<app.core.editor.chrome.RibbonBar.RibbonTab>,
      tokens:ThemeTokens):View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(28.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      padding = Insets(8.0, 2.0, 8.0, 2.0),
      background = tokens.surface
    };
    return Row([
      Keyed("tabs", app.core.editor.chrome.RibbonBar.tabsView(state.ribbon, tabs, () -> {})),
      Keyed("simple", toolbarButton(state.simpleMode ? "All tools" : "Simple", null, "Toggle simple BIM toolbar",
        () -> state.toggleSimpleMode())),
      Keyed("collapse", app.core.editor.chrome.RibbonBar.collapseButton(state.ribbon, () -> {}))
    ], style);
  }

  /** The plan's tools. Simple mode keeps those for a plain house, and moves Remove to the Structure tab. */
  public static function planRibbon(state:ArchitectureSession):Array<app.core.editor.chrome.RibbonBar.RibbonTab> {
    function item(id:String, label:String, icon:IconName, hint:String):app.core.editor.chrome.RibbonBar.RibbonItem {
      final reason = missing(state, id);
      return {id: "plan-" + id,
        label: label,
        icon: icon,
        active: state.tool == id,
        hint: reason == null ? hint : hint + ". " + reason,
        onClick: () -> {
          state.closePopovers();
          if (id == "Service") {
            if (state.tool != id) state.serviceTool.clear();
            // The new route has to show, in the plan and in 3D.
            if (!state.servicesVisible) state.toggleServices();
          }
          state.setTool(id);
        }
      };
    }
    final simple = state.simpleMode;
    final spaces = [
      item("Room", "Room", IconName.WindowMaximize, "Drag to draw a room · Esc returns to Select"),
      item("Partition", "Partition", IconName.Sliders, "Split a room with a partition"),
      item("Merge", "Merge", IconName.Plus, "Merge adjacent rooms")
    ];
    if (!simple) {
      spaces.insert(1, item("Polygon", "Polygon", IconName.WindowRestore,
        "Click the corners of a room · Enter closes it · Backspace removes the last corner"));
    }
    final elements = [
      item("Wall", "Wall", IconName.Plus,
        "Click to draw walls · Type a length and press Enter · Shift locks the axis · Esc finishes"),
      item("Door", "Door", IconName.Building, "Place a door"),
      item("Window", "Window", IconName.Cube, "Place a window")
    ];
    if (!simple) {
      if (BimCapabilities.cabinets(state.workbenches) != null) {
        elements.push(item("Cabinets", "Cabinets", IconName.Grid,
          "Click a standalone wall to place base cabinets, or to change the ones it has"));
      }
      elements.push(item("Service", "Services", IconName.Activity,
        "Click to draw pipes, ducts and cables · Enter finishes the route · Backspace removes the last point"));
    }
    final roof = item("Roof", "Roof", IconName.Building, "Add or edit a roof");
    final stair = item("Stair", "Stair", IconName.Hierarchy, "Place a stair");
    final remove = item("Remove", "Remove", IconName.Trash, "Click elements to delete them, or remove the level");
    final tabs:Array<app.core.editor.chrome.RibbonBar.RibbonTab> = [
      {
        id: "model",
        label: "Model",
        groups: [
          {
            id: "select",
            items: [item("Select", "Select", IconName.ArrowUp,
              "Select and edit elements · Delete removes the selected one")]
          },
          {
            id: "spaces",
            items: spaces
          },
          {
            id: "elements",
            items: elements
          }
        ]
      },
      {
        id: "structure",
        label: "Structure",
        groups: [
          {
            id: "frame",
            items: simple ? [roof, stair, remove] : [
              item("Bearing", "Bearing", IconName.ArrowDown, "View foundations and edit support along a wall"),
              item("Column", "Column", IconName.Cube, "Place a column"),
              item("Beam", "Beam", IconName.Sliders, "Span a beam between columns"),
              item("Balcony", "Balcony", IconName.Building, "Click an exterior wall to place a balcony"),
              item("Terrace", "Terrace", IconName.Sun, "Click an exterior wall to place a terrace"),
              roof,
              stair,
              item("Terrain", "Terrain", IconName.Radar, "Import or edit site terrain")
            ]
          }
        ]
      }
    ];
    if (!simple) {
      tabs.push({
        id: "modify",
        label: "Modify",
        groups: [
          {
            id: "edit",
            items: [
              item("Transform", "Transform", IconName.Copy,
                "Move, copy or mirror rooms and standalone walls · R rotates · Enter applies · Esc cancels"),
              item("Walls", "Walls", IconName.Sliders, "Edit wall baselines"),
              item("Guides", "Guides", IconName.Grid, "Place construction guides on this floor"),
              item("Extend", "Extend", IconName.ArrowRight, "Extend a room"),
              item("Split", "Split", IconName.Sliders, "Split a wall"),
              item("Join", "Join", IconName.Magnet, "Join walls"),
              item("Promote", "Promote", IconName.Building, "Promote enclosed walls to a room"),
              remove
            ]
          }
        ]
      });
    }
    tabs.push({
      id: "views",
      label: "Views",
      groups: [
        {
          id: "drawings",
          items: [
            item("Section", "Section", IconName.Sliders, "Create or view a section cut"),
            item("Elevation", "Elevation", IconName.Building, "View building elevations"),
            item("Sheet", "Sheets", IconName.NewFile, "View or edit drawing sheets"),
            item("Quantities", "Quantities", IconName.Activity, "Inspect schedules and quantities")
          ]
        }
      ]
    });
    return tabs;
  }

  /** The second strip of the plan: the controls of the active tool or selection, empty when it has none. */
  public static function contextControls(state:ArchitectureSession, session:DocumentSessionSurface,
      level:materia.bim.core.Storey, files:Null<SceneFileDialogs>, tokens:ThemeTokens):Array<Keyed> {
    return switch state.tool {
      case "Guides": guideControls(state, level);
      case "Walls": wallEditControls(state);
      case "Transform": transformControls(state);
      case "Select": selectionControls(state, session, level);
      case "Bearing": bearingControls(state);
      case "Place": PlanSiteToolbar.placeControls(state);
      case "Terrain": PlanSiteToolbar.terrainControls(state, session, files);
      case "Roof": PlanElementToolbar.roofControls(state, session, level);
      case "Beam": PlanElementToolbar.beamControls(state, tokens);
      case "Stair": PlanElementToolbar.stairControls(state, tokens);
      case "Column": PlanElementToolbar.columnControls(state, level, tokens);
      case "Door", "Window": PlanElementToolbar.openingControls(state);
      case "Cabinets": PlanElementToolbar.cabinetControls(state);
      case "Service": PlanElementToolbar.serviceControls(state);
      case "Promote": PlanElementToolbar.promoteControls(state);
      case "Wall": PlanElementToolbar.wallControls(state, tokens);
      case "Room", "Extend": PlanElementToolbar.roomControls(state, tokens);
      case "Polygon": PlanElementToolbar.polygonControls(state);
      case "Partition", "Merge": [finish(state)];
      case "Remove": PlanElementToolbar.removeControls(state, level);
      default: [];
    };
  }

  internal static function finish(state:ArchitectureSession):Keyed
    return Keyed("finish", Button("Done", null, () -> state.setTool("Select")));

  static function guideControls(state:ArchitectureSession, level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final guides = state.guides;
    controls.push(Keyed("guideMode", Select<String>([
      for (mode in ["Vertical", "Horizontal", "Remove"]) SelectOption<String>(mode, mode, mode)
    ], guides.mode, mode -> {
      guides.mode = mode;
      state.reportPreviewError("");
    }, selectStyle(120), accessibilityLabel: "Guide orientation or removal")));
    if (guides.mode != "Remove") {
      controls.push(Keyed("guideLabel", Text("Offset (mm)")));
      controls.push(Keyed("guideOffset", TextField(guides.offset, v -> {
        guides.offset = v;
        state.reportPreviewError("");
      }, selectStyle(88), "Signed guide offset in mm or metres")));
    }
    controls.push(Keyed("guideClear", Button("Clear floor", null, () -> {
      guides.clear(level.id);
      state.reportPreviewError("");
    })));
    controls.push(Keyed("guideDone", Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  static function wallEditControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final walls = state.wallTools;
    controls.push(Keyed("wallOperation", Select<String>([
      for (mode in WallTools.modes) SelectOption<String>(mode, mode, mode)
    ], walls.mode, mode -> {
      walls.clear();
      walls.mode = mode;
      state.reportPreviewError("");
    }, selectStyle(116), accessibilityLabel: "Wall operation")));
    if (walls.mode == "Offset") {
      controls.push(Keyed("distanceLabel", Text("Offset (mm)")));
      controls.push(Keyed("offsetDistance", TextField(walls.distance, value -> {
        walls.distance = value;
        walls.preview = null;
        state.reportPreviewError("");
      }, selectStyle(88), "Wall centreline distance")));
    }
    controls.push(Keyed("resetWall", Button("Reset", null, () -> {
      walls.clear();
      state.reportPreviewError("");
    })));
    controls.push(Keyed("finishWall", Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  static function transformControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final group = state.groupEdit;
    final count = group.ids.length;
    function changed():Void state.reportPreviewError("");
    controls.push(Keyed("groupCount", Text(count + " selected")));
    controls.push(Keyed("groupMode", Select<String>([
      SelectOption<String>("move", "Move", "move"), SelectOption<String>("copy", "Copy", "copy"),
      SelectOption<String>("array", "Array", "array")
    ], if (group.array) "array" else if (group.copy) "copy" else "move", v -> {
      group.mode(state, v);
      changed();
    },
      selectStyle(90), accessibilityLabel: "Move, copy or array")));
    if (group.array) {
      controls.push(Keyed("arrayLabel", Text("Total")));
      controls.push(Keyed("arrayCount", TextField(group.quantity, v -> {
        group.quantity = v;
        changed();
      },
        selectStyle(56), "Total including original")));
      controls.push(Keyed("arrayStep", Text("Step")));
    }
    if (!group.array) {
      controls.push(Keyed("reflection", Select<String>([
        SelectOption<String>("none", "No mirror", "none"), SelectOption<String>("x", "Mirror left/right", "x"),
        SelectOption<String>("y", "Mirror up/down", "y")
      ], group.mirror == "" ? "none" : group.mirror, v -> {
        group.mirror = v == "none" ? "" : v;
        changed();
      },
        selectStyle(154), accessibilityLabel: "Mirror about selection centre")));
    }
    if (!group.array) {
      controls.push(Keyed("rotation", Select<String>([
        for (i in 0...4) SelectOption<String>('${i}', i == 0 ? "Rotate" : (90 * i) + "°", '${i}')
      ], '${group.turns}', v -> {
        group.turns = Int.parse(v).unwrapOr(0);
        changed();
      },
        selectStyle(94), accessibilityLabel: "Rotate counterclockwise about selection centre")));
    }
    if (!group.array && count > 1) {
      controls.push(Keyed("alignGroup", Select<String>([
        SelectOption<String>("none", "Align", "none"),
        SelectOption<String>("left", "Left", "left"),
        SelectOption<String>("centreX", "Centre X", "centreX"),
        SelectOption<String>("right", "Right", "right"),
        SelectOption<String>("top", "Top", "top"),
        SelectOption<String>("centreY", "Centre Y", "centreY"),
        SelectOption<String>("bottom", "Bottom", "bottom")
      ].concat(count >= 3 ? [
        SelectOption<String>("gapX", "Equal gaps X", "gapX"),
        SelectOption<String>("gapY", "Equal gaps Y", "gapY")
      ] : []), group.alignment == "" ? "none" : group.alignment, v -> {
        group.alignment = v == "none" ? "" : v;
        changed();
      }, selectStyle(134), accessibilityLabel: "Align or distribute selection")));
    }
    controls.push(Keyed("offsetX", Text("ΔX")));
    controls.push(Keyed("groupX", TextField(group.dx, v -> {
      group.resetDistance();
      group.dx = v;
      changed();
    }, selectStyle(84), "X offset in mm", onSubmit: _ -> group.apply(state))));
    controls.push(Keyed("offsetY", Text("ΔY")));
    controls.push(Keyed("groupY", TextField(group.dy, v -> {
      group.resetDistance();
      group.dy = v;
      changed();
    }, selectStyle(84), "Y offset in mm", onSubmit: _ -> group.apply(state))));
    controls.push(Keyed("unit", Text("mm")));
    controls.push(Keyed("resetGroup", Button("Clear", null, () -> {
      state.groupEdit = TransformSelection();
      changed();
    })));
    controls.push(Keyed("cancelGroup", Button("Cancel", null, () -> state.setTool("Select"))));
    controls.push(Keyed("applyGroup",
      Button("Apply", null, () -> group.apply(state), count > 0, ButtonVariant.Primary)));
    return controls;
  }

  /** The quick edits of the selected element: a door flips its hinge and swing. */
  static function selectionControls(state:ArchitectureSession, session:DocumentSessionSurface,
      level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (!session.sceneSurface.selectedId.startsWith("hxon:")) return controls;
    final id = ArchitectureGeometry.sourceId(session.sceneSurface.selectedId);
    final door = state.plan.door(id);
    if (door != null && door.operation != "sliding" && level.walls.exists(w -> w.openings.exists(o -> o.id == id))) {
      if (door.operation == "single") {
        controls.push(Keyed("hinge", Button("Flip hinge", null, () -> {
          state.create(materia.arch.Authoring.flipDoor(state.plan, id, true));
        })));
      }
      controls.push(Keyed("swing", Button("Flip swing", null, () -> {
        state.create(materia.arch.Authoring.flipDoor(state.plan, id, false));
      })));
    }
    pushRemove(controls, state);
    return controls;
  }

  /** Adds the button that removes the selected service run, service point or cabinets, when there is one. */
  internal static function pushRemove(controls:Array<Keyed>, state:ArchitectureSession):Void {
    final part = ArchitectureDocumentOps.removablePart(state.plan, state.currentScene().selectedId);
    if (part == null) return;
    final label = switch part.kind {
      case "serviceRun": "Remove run";
      case "servicePoint": "Remove point";
      default: "Remove cabinets";
    };
    controls.push(Keyed("removePart", Button(label, null, () -> ArchitectureDocumentOps.removePart(state, part))));
  }

  static function bearingControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    controls.push(Keyed("bearingMode", Select<String>([
      SelectOption<String>("no", "Exclude", "no"),
      SelectOption<String>("yes", "Include", "yes"),
      SelectOption<String>("auto", "Reset", "auto")
    ], state.bearingMode, value -> state.bearingMode = value, accessibilityLabel: "Wall support")));
    controls.push(Keyed("legend", Text("Solid · bearing     Dashed · excluded")));
    controls.push(Keyed("done", Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  /** Two dashes as wide together as the solid swatch, for the ground that the section draws dashed. */
  static function dashedSwatch(ink:haxeon.ui.Color):View {
    final style = LayoutStyle {direction = LayoutDirection.LeftToRight, childGap = 4};
    return Row([for (i in 0...2)
      Keyed("dash" + i, Box(LayoutAxis.fixed(6), LayoutAxis.fixed(3), ink, 1))], style);
  }

  /** The Cut / fill toggle and, while it is on, the legend of the terrain comparison. */
  public static function terrainKey(state:ArchitectureSession, controls:Array<Keyed>, tokens:ThemeTokens,
      section:Bool):Void {
    final work = (state.drainEdit?.preview ?? state.plan).building.earthworks;
    if (work == null) return;
    controls.push(Keyed("compareTerrain", toolbarButton("Cut / fill", null,
      "Compare surveyed ground with the displayed terrain stage",
      () -> state.compareTerrain = !state.compareTerrain, state.compareTerrain)));
    if (!state.compareTerrain) return;
    function item(id:String, text:String, ink:haxeon.ui.Color, line:Bool = false, dashed:Bool = false):Void {
      final style = LayoutStyle {childAlignY = LayoutAlignmentY.Center, childGap = 5};
      final swatch:View = dashed ? dashedSwatch(ink)
        : Box(LayoutAxis.fixed(line ? 16 : 10), LayoutAxis.fixed(line ? 3 : 10), ink, 2);
      controls.push(Keyed(id, Row([
        Keyed("swatch", swatch),
        Keyed("text", Text(text, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(12.0))))
      ], style)));
    }
    function volume(amount:Float):String return amount.roundTo(3) + " m³";
    if (section) {
      item("existing", "Existing", TerrainComparison.existing(), true, true);
      item("proposed", work.label(), TerrainComparison.proposed(), true);
    } else {
      controls.push(Keyed("stage",
        Text(work.label(), null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    }
    item("cut", "Cut " + volume(work.cutM3), TerrainComparison.cut(1));
    item("fill", "Fill " + volume(work.fillM3), TerrainComparison.fill(1));
  }

  public static function railingControls(rows:Array<Keyed>, state:ArchitectureSession,
      selected:Null<materia.bim.core.Stair>,
      picker:LayoutStyle, bar:LayoutStyle, tokens:ThemeTokens):Void {
    final railing = selected?.spec?.railing;
    if ((state.tool == "Stair" && state.stairStyle != "solid" && state.stairStyle != "wind")
      || (selected != null && (selected.spec.railHeight > 0 || selected.spec.railing.autoGuard))) {
      final controls:Array<Keyed> = [];
      final stairId = selected == null ? "" : selected.spec.id;
      function menu(field:String, title:String, values:Array<String>, names:Array<String>, current:String,
          change:(String) -> Void):Void {
        controls.push(Keyed(field, Select<String>([for (i in 0...values.length)
          SelectOption<String>(values[i], names[i], values[i])], current, value -> {
            if (stairId == "") change(value);
            else state.create(materia.arch.Authoring.stairOption(state.plan, stairId, field, Text(value)));
          }, picker, accessibilityLabel: title)));
      }
      menu("railSides", "Uphill rail sides", ["both", "left", "right", "none"], [
        "Both sides",
        "Left",
        "Right",
        "No rails"
      ],
        railing?.railSides ?? state.stairSides, v -> state.stairSides = v);
      menu("infill", "Railing infill", ["balusters", "horizontal", "glass", "none"], [
        "Balusters",
        "Horizontal",
        "Glass",
        "Open"
      ],
        railing?.infill ?? state.stairInfill, v -> state.stairInfill = v);
      menu("railMaterial", "Rail finish", ["steel", "timber", "aluminium", "match"], [
        "Steel",
        "Timber",
        "Aluminium",
        "Match stair"
      ],
        railing?.railMaterial ?? state.stairFinish, v -> state.stairFinish = v);
      final guard = railing?.autoGuard ?? state.stairGuard;
      controls.push(Keyed("guard", Button(guard ? "Guard on" : "Guard off", null, () -> {
        if (selected == null) state.stairGuard = !guard;
        else state.create(materia.arch.Authoring.stairOption(state.plan, selected.spec.id, "autoGuard",
          Boolean(!guard)));
      })));
      rows.push(Keyed("railOptions", Row(controls, bar)));
      rows.push(Keyed("rail-divider", dividerH(tokens)));
    }
  }
}
