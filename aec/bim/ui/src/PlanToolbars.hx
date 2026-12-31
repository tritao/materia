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
import materia.project.FileAccess;
import std.Exception;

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

  static function sizeField(key:String, label:String, placeholder:String, size:SizeInput, style:LayoutStyle,
      tokens:ThemeTokens):Array<Keyed> {
    final result = [Keyed(key, TextField(size.text, value -> size.text = value, style, label,
      placeholder:))];
    final note = size.note();
    if (note != "") {
      result.push(Keyed(key + "-note", Text(note, null,
        size.mm() < 0 ? tokens.danger : tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    }
    return result;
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
      case "Place": placeControls(state);
      case "Terrain": terrainControls(state, session, files);
      case "Roof": roofControls(state, session, level);
      case "Beam": beamControls(state, tokens);
      case "Stair": stairControls(state, tokens);
      case "Column": columnControls(state, level, tokens);
      case "Door", "Window": openingControls(state);
      case "Cabinets": cabinetControls(state);
      case "Service": serviceControls(state);
      case "Promote": promoteControls(state);
      case "Wall": wallControls(state, tokens);
      case "Room", "Extend": roomControls(state, tokens);
      case "Polygon": polygonControls(state);
      case "Partition", "Merge": [finish(state)];
      case "Remove": removeControls(state, level);
      default: [];
    };
  }

  static function finish(state:ArchitectureSession):Keyed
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
  static function pushRemove(controls:Array<Keyed>, state:ArchitectureSession):Void {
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

  static function placeControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final site = state.plan.building.terrain;
    if (site != null) {
      final pose = site.placement;
      controls.push(Keyed("pose", Text("Place building · " + pose.degrees + "°")));
      controls.push(Keyed("turn", Button("Rotate 90°", null, () -> {
        final next = pose.degrees + 90;
        state.create(materia.arch.Survey.place(state.plan, angle: next > 180 ? next - 360 : next));
      })));
      controls.push(Keyed("resetXY",
        Button("Reset position", null, () -> state.create(materia.arch.Survey.place(state.plan, 0, 0, 0)))));
    }
    controls.push(Keyed("finish", Button("Done", null, () -> state.setTool("Terrain"))));
    return controls;
  }

  static function terrainControls(state:ArchitectureSession, session:DocumentSessionSurface,
      files:Null<SceneFileDialogs>):Array<Keyed> {
    final site = state.plan.building.terrain;
    final shape = state.addingPlatform ? null : state.activeOutline();
    final drain = state.drainEdit;
    final controlData = state.controlData;
    final report = controlData?.check;
    if (controlData != null && report != null) return surveyCheckControls(state, controlData, report);
    if (drain != null) return drainageControls(state, drain);
    if (shape != null && state.editingEdges) return platformEdgeControls(state, shape);
    if (site != null && (state.lineIndex != -2 || state.ringIndex >= 0)) return surveyPathControls(state, site, shape);
    return siteControls(state, session, files, site, shape);
  }

  static function surveyCheckControls(state:ArchitectureSession, controlData:materia.arch.SurveyImport,
      report:materia.arch.SurveyCheck):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final choices = [for (i in 0...report.samples.length) SelectOption<String>('${i}',
      report.samples[i].label + " · " + materia.arch.SurveyCheck.difference(report.samples[i].delta), '${i}')];
    choices.unshift(SelectOption<String>("-1", "All controls", "-1"));
    controls.push(Keyed("stats", Text(report.summary())));
    controls.push(Keyed("selectControl", Select<String>(choices, '${state.controlIndex}', v -> {
      final index = Int.parse(v).unwrapOr(-1);
      if (index < 0) state.showControls(controlData);
      else state.locateControl(index);
    }, selectStyle(182.0), accessibilityLabel: "Locate control")));
    controls.push(Keyed("reviewControls", Button("Review", null, () -> {
      state.showControls(null);
      state.surveyReview = controlData;
    })));
    controls.push(Keyed("clearControls", Button("Done", null, () -> state.showControls(null))));
    return controls;
  }

  static function drainageControls(state:ArchitectureSession, drain:materia.arch.DrainageEdit):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final count = drain.ids.length;
    final outlets = drain.index < 0;
    controls.push(Keyed("drainTitle",
      Text((outlets ? "Outlets" : "Channel " + (drain.index + 1)) + " · " + count)));
    if (!outlets) {
      controls.push(Keyed("drainBack",
        Button("Back", null, () -> state.previewDrainage(drain.back()), count > 0)));
    }
    controls.push(Keyed("drainClear",
      Button(outlets ? "Clear" : "Restart", null, () -> state.previewDrainage(drain.clear()), count > 0)));
    if (drain.existing) {
      controls.push(Keyed("drainRemove",
        Button("Remove", null, () -> state.applyDrainage(true))));
    }
    controls.push(Keyed("drainCancel", Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(Keyed("drainApply", Button("Apply", null, () -> state.applyDrainage(),
      outlets || count >= 2, ButtonVariant.Primary)));
    return controls;
  }

  static function platformEdgeControls(state:ArchitectureSession, shape:materia.terrain.GradeFootprint):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final pick = state.pickedEdge;
    if (pick < 0 || pick >= shape.edges.length) {
      controls.push(Keyed("pickEdge",
        Text("Click a platform or exclusion edge")));
    }
    else {
      final owner = shape.owners[pick];
      final fallback = state.activeEdge();
      controls.push(Keyed("edgeOwner", Text(owner == 0 ? "Platform" : "Exclusion " + owner)));
      controls.push(Keyed("edgeScope", Select<String>([
        SelectOption<String>("single", "This edge", "single"),
        SelectOption<String>("all", "Whole ring", "all")
      ], state.wholeRing ? "all" : "single",
        value -> state.wholeRing = value == "all", selectStyle(120.0), accessibilityLabel: "Edge scope")));
      var mixed = false;
      if (state.wholeRing) {
        for (i in 0...shape.edges.length) {
          if (shape.owners[i] == owner && shape.treatments[i] != shape.treatments[pick]) mixed = true;
        }
      }
      final modes = [
        SelectOption<String>("auto", "Default (" + fallback + ")", ""),
        SelectOption<String>("vertical", "Vertical", "vertical"),
        SelectOption<String>("batter", "Batter", "batter"),
        SelectOption<String>("retained", "Retained", "retained")
      ];
      if (mixed) modes.push(SelectOption<String>("mixed", "Mixed", "mixed", false));
      controls.push(Keyed("edgeMode", Select<String>(modes, mixed ? "mixed" : shape.treatments[pick],
        value -> {
          state.create(materia.arch.Survey.setPlatformEdge(state.plan, pick, value, state.wholeRing, state.platformId));
        },
          selectStyle(183.0), accessibilityLabel: "Edge treatment")));
    }
    controls.push(Keyed("finishEdges", Button("Done", null, () -> state.beginSurveyPath(-2))));
    return controls;
  }

  /** Tracing a boundary, breakline, property line, platform or exclusion. */
  static function surveyPathControls(state:ArchitectureSession, site:materia.terrain.Terrain,
      shape:Null<materia.terrain.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final ring = state.ringIndex;
    final index = state.lineIndex;
    final count = ring >= 0 ? state.ringDraft.length : state.lineDraft.length;
    final name = if (state.editingExclusion) "Survey hole " + (index + 1) else if (state.editingParcel) "Property line"
      else if (ring == 0) "Platform" else if (ring > 0) "Exclusion "
      + ring else if (index == -1) "Boundary" else "Breakline " + (index + 1);
    if (state.addingPlatform) {
      controls.push(Keyed("padName",
        TextField(state.platformName, value -> state.platformName = value,
        selectStyle(128.0), "Platform name", placeholder: "Name")));
      controls.push(Keyed("padZLabel", Text("Z (mm)")));
      controls.push(Keyed("padZ",
        TextField(state.platformLevel, value -> state.platformLevel = value,
        selectStyle(80.0), "Southwest grade in mm", placeholder: "Z")));
    } else {
      controls.push(Keyed("trace", Text(name + " · " + count + " points")));
    }
    // Keep the plan at the same height when placing the first property corner.
    if (state.editingParcel || state.editingExclusion || count > 0) {
      controls.push(Keyed("back", Button("Back", null, () -> {
        if (ring >= 0) state.ringDraft = state.ringDraft.slice(0, count - 1);
        else state.lineDraft = state.lineDraft.slice(0, count - 1);
        state.reportPreviewError("");
      }, count > 0)));
      controls.push(Keyed("restart", Button("Restart", null, () -> {
        state.ringDraft = [];
        state.lineDraft = [];
        state.reportPreviewError("");
      }, count > 0)));
    }
    if (state.editingParcel && site.boundary.length > 0) {
      controls.push(Keyed("copySurvey", Button("Use survey outline", null, () -> {
        state.ringDraft = materia.arch.Survey.propertyOutline(site);
        state.reportPreviewError("");
      })));
    }
    if (if (state.editingExclusion) index < site.exclusions.length else if (state.editingParcel) site.parcel != null
    else !(ring == 0 && state.platformId != "") && (if (ring >= 0) shape != null && ring < shape.rings.length && (ring
      > 0 || shape.rings.length == 1) else if (index == -1) site.boundary.length > 0 else index
      < site.breaklines.length)) {
      controls.push(Keyed("removePath", Button((ring == 0
        && !state.editingParcel) ? "Rectangle" : "Remove", null, () -> state.saveSurveyPath(true))));
    }
    controls.push(Keyed("cancelPath", Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(Keyed("applyPath", Button("Apply", null, () -> state.saveSurveyPath(),
      count >= (state.editingExclusion || index < 0 ? 3 : 2), ButtonVariant.Primary)));
    return controls;
  }

  static function siteControls(state:ArchitectureSession, session:DocumentSessionSurface, files:Null<SceneFileDialogs>,
      site:Null<materia.terrain.Terrain>, shape:Null<materia.terrain.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (site == null) {
      controls.push(Keyed("flat", Button("New flat site", null, () -> {
        if (state.create(materia.arch.Survey.flat(state.plan))) state.fit();
      })));
    }
    function chooseSurvey(checkOnly:Bool):Void {
      if (files == null) return;
      final before = state.plan;
      files?.chooseImport(checkOnly ? "Control points · CSV, TXT or XYZ" : "Survey · CSV, TXT, XYZ, DXF or LandXML",
        (path, error) -> {
          if (error != null) {
            state.reportPreviewError(error);
            return;
          }
          if (path == null) return;
          if (session.documentOwner != state || state.plan != before || state.tool != "Terrain") {
            state.reportPreviewError("Project changed. Choose the survey again.");
            return;
          }
          try {
            switch materia.arch.SurveyImport.read(before, FileAccess.readText(path), path, checkOnly) {
              case Err(problem): state.reportPreviewError(problem);
              case Ok(imported):
                imported.refresh();
                state.surveyReview = imported;
            }
          } catch (e:Exception) state.reportPreviewError("Survey import failed: " + '${e}');
        });
    }
    if (files != null) {
      controls.push(Keyed("import",
        Button(if (site == null) "Import survey" else if (state.plan.binding.value.terrain[0].importDXF.length > 0
        || state.plan.binding.value.terrain[0].importLandXML.length > 0) "Reimport survey" else "Replace survey", null,
        () -> chooseSurvey(false))));
    }
    if (files != null && site != null)
      controls.push(Keyed("controls", Button("Check controls", null, () -> chooseSurvey(true))));
    if (site != null) {
      if (state.drainageIssue >= 0 && state.plan.building.drainageIssues[state.drainageIssue].volumes.length > 0) {
        controls.push(Keyed("channelSection",
          Button("Show section", null, state.showChannelSection)));
      }
      final picked = site.points.find(p -> p.id == state.surveyPoint);
      final settings = state.plan.binding.value.terrain[0];
      final targets = [SelectOption<String>("", "Site", "")];
      if (settings.gradeSite && settings.boundedGrade) {
        for (pad in settings.platform) {
          final id = pad.header.id ?? "";
          targets.push(SelectOption<String>(id, pad.header.labels[0], id));
        }
      }
      for (point in site.points) targets.push(SelectOption<String>(point.id, point.label, point.id));
      controls.push(Keyed("surveyTarget", Select<String>(targets,
        picked == null ? state.platformId : picked.id, id -> {
          state.platformId = settings.platform.exists(p -> p.header.id == id) ? id : "";
          state.surveyPoint = state.platformId == "" ? id : "";
        }, selectStyle(132.0), accessibilityLabel: "Site, platform or survey point")));
      controls.push(Keyed("placeBuilding", Button("Place building", null, () -> {
        state.showFloor(0);
        state.setTool("Place");
        state.fit();
      })));
      final paths = [
        SelectOption<String>("points", "Survey lines", "points"),
        SelectOption<String>("parcel", site.parcel == null ? "Draw property" : "Edit property", "parcel"),
        SelectOption<String>("-1", site.boundary.length == 0 ? "Set survey limit" : "Edit survey limit", "-1"),
        SelectOption<String>("new", "Add breakline", "new"),
        SelectOption<String>("hole", "Add survey hole", "hole" + site.exclusions.length)
      ];
      for (i in 0...site.exclusions.length)
        paths.push(SelectOption<String>("hole" + i, "Edit survey hole " + (i + 1), "hole" + i));
      if (settings.showRunoff) {
        final channels = materia.arch.DrainageEdit.channels(state.plan);
        paths.push(SelectOption<String>("outlets", "Pick outlets", "outlets"));
        paths.push(SelectOption<String>("channel", "Draw channel", "channel" + channels.length));
        for (i in 0...channels.length)
          paths.push(SelectOption<String>("channel" + i, "Edit channel " + (i + 1), "channel" + i));
      }
      for (i in 0...site.breaklines.length) {
        paths.push(SelectOption<String>('${i}', "Edit breakline " + (i + 1),
          '${i}'));
      }
      if (settings.gradeSite && settings.boundedGrade) {
        paths.push(SelectOption<String>("platform", "Add platform", "platform"));
        paths.push(SelectOption<String>("r0", shape == null ? "Draw platform" : "Edit platform", "r0"));
        if (shape != null) {
          paths.push(SelectOption<String>("edges", "Edge treatments", "edges"));
          paths.push(SelectOption<String>("add", "Add exclusion", "r" + shape.rings.length));
          for (i in 1...shape.rings.length) {
            paths.push(SelectOption<String>("r" + i, "Edit exclusion " + i,
              "r" + i));
          }
        }
      }
      controls.push(Keyed("paths", Select<String>(paths, "points", value -> {
        if (value == "outlets") state.beginDrainage(-1);
        else if (value.startsWith("channel")) state.beginDrainage(Int.parse(value.removePrefix("channel")).unwrapOr(0));
        else if (value.startsWith("hole")) {
          state.beginSurveyPath(Int.parse(value.removePrefix("hole")).unwrapOr(0),
            true);
        }
        else if (value == "parcel") state.beginParcel();
        else if (value == "platform") state.beginPlatform();
        else if (value == "edges") {
          state.beginSurveyPath(-2);
          state.editingEdges = true;
        } else if (value.startsWith("r")) state.beginRing(Int.parse(value.removePrefix("r")).unwrapOr(0));
        else state.beginSurveyPath(value == "new" ? site.breaklines.length : (Int.parse(value).unwrapOr(-2)));
      }, selectStyle(147.0), accessibilityLabel: "Edit survey lines")));
      if (state.platformId != "") {
        controls.push(Keyed("deletePad",
          Button("Remove platform", null, () -> {
            state.create(materia.arch.Survey.remove(state.plan, state.platformId));
          })));
      }
      else if (picked != null) {
        controls.push(Keyed("deletePoint",
          Button("Remove point", null, () -> {
            if (state.create(materia.arch.Survey.remove(state.plan, picked.id))) state.surveyPoint = "";
          })));
      }
      else {
        controls.push(Keyed("deleteSite", Button("Remove site", null, () -> {
          if (state.create(materia.arch.Survey.remove(state.plan, site.id))) state.fit();
        })));
      }
    }
    controls.push(finish(state));
    return controls;
  }

  static function roofControls(state:ArchitectureSession, session:DocumentSessionSurface,
      level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = selectStyle(112.0);
    final current = state.plan.building.roofs.find(r -> r.spec.level == level.id);
    final form = current == null ? "" : current.spec.form;
    final ridge = current == null ? "x" : current.spec.ridge;
    final levelId = level.id;
    final pitch = current == null ? 0 : current.spec.pitch;
    final thickness = current == null ? 200 : current.spec.thickness;
    final overhang = current == null ? 400 : current.spec.overhang;
    function saveRoof(editor:ArchitectureSession, kind:String, axis:String):Void {
      final slope = materia.arch.RoofEdit.pitchFor(kind, pitch);
      if (editor.create(materia.arch.RoofEdit.save(editor.plan, levelId, kind, axis, slope, thickness, overhang))) {
        for (saved in editor.plan.building.roofs) {
          if (saved.spec.level == levelId) {
            _ = session.sceneSurface.select("hxon:" + saved.spec.id);
            break;
          }
        }
      }
    }
    final forms = [
      SelectOption<String>("flat", "Flat", "flat"),
      SelectOption<String>("mono", "Mono", "mono"),
      SelectOption<String>("gable", "Gable", "gable"),
      SelectOption<String>("hip", "Hip", "hip")
    ];
    if (current == null) forms.unshift(SelectOption<String>("add", "Add roof", ""));
    controls.push(Keyed("roofType", Select<String>(forms, form, kind -> {
      if (kind != "") saveRoof(state, kind, ridge);
    }, picker, accessibilityLabel: "Roof form")));
    if (current != null) {
      final roofId = current.spec.id;
      if (form == "mono"
        || form == "gable") {
        controls.push(Keyed("ridge", Button("Ridge " + ridge.toUpperCase(),
          null, () -> saveRoof(state, form, ridge == "x" ? "y" : "x"),
          accessibilityLabel: "Turn roof ridge, now along " + ridge.toUpperCase())));
      }
      controls.push(Keyed("inspectRoof", Button("Edit", null, () -> {
        _ = session.sceneSurface.select("hxon:" + roofId);
      }, accessibilityLabel: "Edit roof")));
      final picked = ArchitectureGeometry.sourceId(session.sceneSurface.selectedId);
      {
        final framed = current.spec.cassettePattern != "";
        final kinds = framed ? ["Skylight", "Chimney"] : ["Skylight", "Chimney", "Vent", "Pipe"];
        if (!framed && form != "flat") kinds.insert(1, "Dormer");
        final choices = [SelectOption<String>("add", state.roofPlacement == "" ? "+ Opening" : "Cancel", "")];
        for (kind in kinds) choices.push(SelectOption<String>(kind, kind, kind));
        controls.push(Keyed("placeOpening", Select<String>(choices, state.roofPlacement,
          kind -> state.roofPlacement = kind, selectStyle(128.0), accessibilityLabel: "Place roof opening")));
      }
      if (current.spec.penetrations.exists(p -> p.id == picked)) {
        controls.push(Keyed("removePenetration", Button("Remove opening", null, () -> {
          if (state.create(materia.arch.RoofEdit.removePenetration(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.dormers.exists(d -> d.id == picked)) {
        controls.push(Keyed("removeDormer", Button("Remove dormer", null, () -> {
          if (state.create(materia.arch.RoofEdit.removeDormer(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.skylights.exists(s -> s.id == picked)) {
        controls.push(Keyed("removeSkylight", Button("Remove light", null, () -> {
          if (state.create(materia.arch.RoofEdit.removeSkylight(state.plan, picked))) {
            _ =
              session.sceneSurface.select("hxon:" + roofId);
          }
        })));
      }
      else {
        controls.push(Keyed("deleteRoof", Button("Delete", null, () -> {
          _ = state.create(materia.arch.RoofEdit.remove(state.plan, roofId));
        }, accessibilityLabel: "Delete roof")));
      }
    }
    controls.push(finish(state));
    return controls;
  }

  static function beamControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final field = selectStyle(88.0);
    for (item in sizeField("beamWidth", "Beam width in mm or metres", "Width", state.beamWidthInput, field, tokens))
      controls.push(item);
    for (item in sizeField("beamDepth", "Beam depth in mm or metres", "Depth", state.beamDepthInput, field, tokens))
      controls.push(item);
    controls.push(finish(state));
    return controls;
  }

  static function stairControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = selectStyle(112.0);
    final field = selectStyle(60.0);
    final layouts = ["straight", "l-left", "l-right", "u-left", "u-right"];
    final names = ["Straight", "L left", "L right", "U left", "U right"];
    controls.push(Keyed("layout", Select<String>([for (i in 0...layouts.length)
      SelectOption<String>(layouts[i], names[i], layouts[i])], state.stairLayout, value -> {
        state.stairLayout = value;
        if (value == "straight" && state.stairStyle.startsWith("wind")) state.stairStyle = "solid";
      }, picker, accessibilityLabel: "Stair layout")));
    final construction = selectStyle(156.0);
    final styles = [
      SelectOption<String>("solid", "Solid", "solid"),
      SelectOption<String>("rails", "Rails", "rails"),
      SelectOption<String>("open", "Open + rails", "open")
    ];
    if (state.stairLayout != "straight") {
      styles.push(SelectOption<String>("wind", "Winders", "wind"));
      styles.push(SelectOption<String>("wind-open", "Winders + rails", "wind-open"));
    }
    controls.push(Keyed("stairStyle", Select<String>(styles, state.stairStyle,
      value -> state.stairStyle = value, construction, accessibilityLabel: "Stair construction")));
    for (item in sizeField("stairWidth", "Stair width in mm or metres", "Width", state.stairWidthInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(Keyed("stairRisers", TextField(state.stairRisers, value -> state.stairRisers = value,
      field, "Riser count (blank for automatic)", placeholder: "Auto")));
    for (item in sizeField("stairHeadroom", "Headroom in mm or metres", "Clear", state.stairHeadroomInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(finish(state));
    return controls;
  }

  static function columnControls(state:ArchitectureSession, level:materia.bim.core.Storey,
      tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final floors = selectStyle(128.0);
    final field = selectStyle(76.0);
    final tops = [for (l in state.plan.levels) if (l.elevation >= level.elevation)
      SelectOption<String>(l.id, "To " + l.label, l.id)];
    controls.push(Keyed("columnTop", Select<String>(tops, state.topStorey(),
      id -> state.columnTop = id, floors, accessibilityLabel: "Top storey (inclusive)")));
    for (item in sizeField("columnWidth", "Column width in mm or metres", "Width", state.columnWidthInput, field,
      tokens)) {
      controls.push(item);
    }
    for (item in sizeField("columnDepth", "Column depth in mm or metres", "Depth", state.columnDepthInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(finish(state));
    return controls;
  }

  static function openingControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final door = state.tool == "Door";
    final current = door ? state.doorType : state.windowType;
    final options:Array<SelectOption<String>> = [];
    var found = false;
    for (spec in materia.arch.OpeningSpec.choices(state.plan, door)) {
      final id = spec.typeId;
      if (current == id) found = true;
      final name = spec.name + (id == "" ? "" : " #" + id);
      options.push(SelectOption<String>(id == "" ? ":individual" : id,
        name + " · " + spec.width + "×" + spec.height + (door ? "" : " sill " + spec.sill), id));
    }
    if (!found) options.push(SelectOption<String>(":missing", "Missing type #" + current, current));
    controls.push(Keyed("place-" + state.tool, Select<String>(options, current,
      id -> state.chooseOpening(door, id), selectStyle(230.0), accessibilityLabel: state.tool + " type in mm")));
    controls.push(Keyed("quantityLabel", Text("Qty")));
    controls.push(Keyed("quantity", TextField(state.openingQuantity,
      value -> state.openingQuantity = value, selectStyle(46.0), "Opening count, 2 or more for equal spacing",
      placeholder: "1")));
    controls.push(finish(state));
    return controls;
  }

  /** The names differ from those of the Inspector, which shows the selected wall's run beside this strip. */
  static function cabinetControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final cabinets = BimCapabilities.cabinets(state.workbenches)?.placementSettings(state);
    if (cabinets == null) return [finish(state)];
    controls.push(Keyed("cabinetCountLabel", Text("Count")));
    controls.push(Keyed("cabinetCount", TextField(cabinets.countText, value -> cabinets.countText = value,
      selectStyle(46.0), "Number of cabinets to place", placeholder: "3")));
    controls.push(Keyed("cabinetSide", Select<String>([
      SelectOption<String>("positive", "Positive side", "positive"),
      SelectOption<String>("negative", "Negative side", "negative")
    ], cabinets.side, value -> cabinets.side = value, selectStyle(130.0),
      accessibilityLabel: "Side of the wall for cabinets")));
    controls.push(Keyed("cabinetFlip", Button("Flip side", null, () -> flipCabinets(state))));
    pushRemove(controls, state);
    controls.push(finish(state));
    return controls;
  }

  /** Flips the run on the selected wall, which is the one just placed, and the side of the next one. */
  static function flipCabinets(state:ArchitectureSession):Void {
    final cabinets = BimCapabilities.cabinets(state.workbenches)?.placementSettings(state);
    if (cabinets == null) return;
    final level = state.plan.levels[state.floorIndex];
    final run = PlanHandles.cabinetHost(level, state.currentScene().selectedId)?.cabinetRun;
    if (run == null) {
      cabinets.side = cabinets.side == "positive" ? "negative" : "positive";
    } else if (state.create(materia.arch.CabinetEdit.flipSide(state.plan, run.id))) {
      cabinets.side = run.positiveSide ? "negative" : "positive";
    }
  }

  static function serviceControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final service = state.serviceTool;
    final points = service.draft(state).length;
    controls.push(Keyed("serviceSystem", Select<String>([
      for (s in ServiceToolState.SYSTEMS) SelectOption<String>(s.id, s.name, s.id)
    ], service.system, value -> service.choose(value), selectStyle(130.0), accessibilityLabel: "Service system")));
    controls.push(Keyed("serviceDiameterLabel", Text("Ø mm")));
    controls.push(Keyed("serviceDiameter", TextField(service.diameterText, value -> service.diameterText = value,
      selectStyle(56.0), "Diameter in mm")));
    controls.push(Keyed("serviceElevationLabel", Text("Height mm")));
    controls.push(Keyed("serviceElevation", TextField(service.elevationText, value -> service.elevationText = value,
      selectStyle(64.0), "Height above the floor in mm")));
    controls.push(Keyed("serviceFinish",
      Button("Finish route", null, () -> service.finish(state), points >= 2, ButtonVariant.Primary)));
    controls.push(Keyed("serviceClear", Button("Clear", null, () -> {
      service.clear();
      state.reportPreviewError("");
    }, points > 0)));
    if (points == 0) pushRemove(controls, state);
    controls.push(finish(state));
    return controls;
  }

  static function promoteControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    controls.push(Keyed("roomName", TextField(state.roomName, value -> state.roomName = value,
      selectStyle(180.0), "Room name", placeholder: "Room name")));
    controls.push(finish(state));
    return controls;
  }

  static function wallControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final picker = selectStyle(112.0);
    for (item in sizeField("length", "Wall length in mm or metres", "Length mm", state.wallLengthInput,
      selectStyle(100.0), tokens)) {
      controls.push(item);
    }
    final choices = [for (a in state.plan.binding.value.assembly)
      SelectOption<String>(a.header.id ?? "", a.header.labels[0], a.header.id ?? "")];
    if (choices.length > 0) {
      controls.push(Keyed("assembly", Select<String>(choices, state.wallAssembly,
        id -> state.wallAssembly = id, picker, accessibilityLabel: "Wall assembly")));
    }
    controls.push(finish(state));
    return controls;
  }

  static function roomControls(state:ArchitectureSession, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (state.tool == "Room") {
      for (preset in RoomPresets.ALL) {
        final about = preset.custom() ? "Custom room: draw or type any size"
          : preset.name + " preset: click for " + preset.width + " × " + preset.depth + " mm, or drag any size";
        controls.push(Keyed("preset-" + preset.use, toolbarButton(preset.name, null, about,
          () -> state.chooseRoomPreset(preset), state.roomPreset.use == preset.use)));
      }
    }
    final field = selectStyle(90.0);
    for (item in sizeField("width", "Width in mm or metres", "Width mm", state.roomWidthInput, field, tokens))
      controls.push(item);
    for (item in sizeField("depth", "Depth in mm or metres", "Depth mm", state.roomDepthInput, field, tokens))
      controls.push(item);
    controls.push(finish(state));
    return controls;
  }

  static function polygonControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    // A level that cannot take a polygon says so above, and has no outline to count or close.
    if (missing(state, state.tool) == null) {
      final corners = state.polygonDraft.length;
      controls.push(Keyed("corners", Text(corners + (corners == 1 ? " corner" : " corners"))));
      controls.push(Keyed("closePolygon",
        Button("Close polygon", null, () -> state.closePolygon(), corners >= 3, ButtonVariant.Primary)));
    }
    controls.push(finish(state));
    return controls;
  }

  static function removeControls(state:ArchitectureSession, level:materia.bim.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (state.plan.levels.length <= 1) return controls;
    controls.push(Keyed("delete", Button("Remove level", null, () -> {
      state.create(materia.arch.Authoring.remove(state.plan, level.id));
    })));
    controls.push(finish(state));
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
