package app.bim;

import app.editor.bim.RoomPresets;
import app.editor.chrome.StyledBox;
import app.project.ProjectDocumentSession;
import app.project.SceneFileDialogs;
import app.ui.DraftInput.SizeInput;
import app.ui.EditorStyles;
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
    final style = new LayoutStyle {padding = new Insets(paddingX, 5.0, paddingX, 5.0), childGap = 4.0};
    return style;
  }

  public static function selectStyle(width:Float):LayoutStyle {
    final style = new LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(28.0)};
    return style;
  }

  public static function dividerV(tokens:ThemeTokens):View {
    return new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0), tokens.border);
  }

  public static function dividerH(tokens:ThemeTokens):View {
    return new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border);
  }

  static function primaryBarStyle(tokens:ThemeTokens):LayoutStyle {
    final style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(38.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4.0,
      padding = new Insets(8.0, 4.0, 8.0, 4.0),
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
    final style = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      rowGap = 4.0,
      padding = new Insets(8.0, 5.0, 8.0, 5.0),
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
    final btn = new Button(label, toolbarIconStyle(label == "" ? 6.0 : 7.0), onClick, null, ButtonVariant.Navigation,
      pressed, [EditorStyles.ToolbarButton], icon, trailingIcon, null, null, null, null,
      haxeon.ui.Length.px(trailingIcon != null ? 12.0 : 14.0), hint);
    return new Tooltip(btn, new Text(hint), placement: TooltipPlacement.Below);
  }

  static function sizeField(key:String, label:String, placeholder:String, size:SizeInput, style:LayoutStyle,
      tokens:ThemeTokens):Array<Keyed> {
    final result = [new Keyed(key, new TextField(size.text, value -> size.text = value, style, label,
      placeholder:))];
    final note = size.note();
    if (note != "") {
      result.push(new Keyed(key + "-note", new Text(note, null,
        size.mm() < 0 ? tokens.danger : tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    }
    return result;
  }

  /** Why `tool` cannot work on this level yet, or null. */
  public static function missing(state:ArchitectureSession, tool:String):Null<String> {
    final level = state.plan.levels[state.floorIndex];
    final walls = level.walls.length > 0, rooms = level.spaces.length;
    final onlyPolygons = rooms == 0 && level.polygons.length > 0;
    return switch tool {
      case "Stair": state.floorIndex + 1 < state.plan.levels.length ? null : "Stairs need a level above this one.";
      case "Polygon": null;
      case "Partition": rooms > 0 ? null : onlyPolygons ? "Partition works on rectangular rooms."
        : "Draw a room first. Partition splits one in two.";
      case "Merge": rooms > 1 ? null : "Merge needs two adjacent rooms on this level.";
      case "Extend": rooms > 0 ? null : onlyPolygons ? "Extend works on rectangular rooms."
        : "Draw a room first. Extend adds to its edge.";
      case "Door", "Window": walls || level.polygons.length > 0 ? null : "Draw a room or wall to place this in.";
      case "Balcony", "Terrace": walls ? null : "Draw a room first. This attaches to its exterior wall.";
      case "Cabinets": level.walls.exists(w -> w.independent()) ? null
        : "Draw a wall with the Wall tool first. Cabinets need a standalone wall.";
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
    final grow = new LayoutStyle();
    grow.width = LayoutAxis.grow();
    final items = [new Keyed("reason", new Text(reason, grow, tokens.textSecondary,
      TextStyleOverride.paragraph(TextWrap.Word)))];
    if (state.tool == "Stair")
      items.push(new Keyed("add", new Button("Duplicate level above", null, () -> state.addLevelAbove())));
    // Beside the button, a narrow pane would leave the reason a word or two per line.
    return offersLevel && !state.widePlan ? new Column(items, style) : new Row(items, style);
  }

  public static function planRibbonHeader(state:ArchitectureSession,
      tabs:Array<app.editor.chrome.RibbonBar.RibbonTab>,
      tokens:ThemeTokens):View {
    final style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(28.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      padding = new Insets(8.0, 2.0, 8.0, 2.0),
      background = tokens.surface
    };
    return new Row([
      new Keyed("tabs", app.editor.chrome.RibbonBar.tabsView(state.ribbon, tabs, () -> {})),
      new Keyed("simple", toolbarButton(state.simpleMode ? "All tools" : "Simple", null, "Toggle simple BIM toolbar",
        () -> state.toggleSimpleMode())),
      new Keyed("collapse", app.editor.chrome.RibbonBar.collapseButton(state.ribbon, () -> {}))
    ], style);
  }

  /** The plan's tools. Simple mode keeps those for a plain house, and moves Remove to the Structure tab. */
  public static function planRibbon(state:ArchitectureSession):Array<app.editor.chrome.RibbonBar.RibbonTab> {
    function item(id:String, label:String, icon:IconName, hint:String):app.editor.chrome.RibbonBar.RibbonItem {
      final reason = missing(state, id);
      return {id: "plan-" + id,
        label: label,
        icon: icon,
        active: state.tool == id,
        hint: reason == null ? hint : hint + ". " + reason,
        onClick: () -> {
          state.closePopovers();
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
      elements.push(item("Cabinets", "Cabinets", IconName.Grid,
        "Click a standalone wall to place base cabinets, or to change the ones it has"));
    }
    final roof = item("Roof", "Roof", IconName.Building, "Add or edit a roof");
    final stair = item("Stair", "Stair", IconName.Hierarchy, "Place a stair");
    final remove = item("Remove", "Remove", IconName.Trash, "Click elements to delete them, or remove the level");
    final tabs:Array<app.editor.chrome.RibbonBar.RibbonTab> = [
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
  public static function contextControls(state:ArchitectureSession, session:ProjectDocumentSession,
      level:bimkit.core.Storey, files:Null<SceneFileDialogs>, tokens:ThemeTokens):Array<Keyed> {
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
    return new Keyed("finish", new Button("Done", null, () -> state.setTool("Select")));

  static function guideControls(state:ArchitectureSession, level:bimkit.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final guides = state.guides;
    controls.push(new Keyed("guideMode", new Select<String>([
      for (mode in ["Vertical", "Horizontal", "Remove"]) new SelectOption<String>(mode, mode, mode)
    ], guides.mode, mode -> {
      guides.mode = mode;
      state.reportPreviewError("");
    }, selectStyle(120), accessibilityLabel: "Guide orientation or removal")));
    if (guides.mode != "Remove") {
      controls.push(new Keyed("guideLabel", new Text("Offset (mm)")));
      controls.push(new Keyed("guideOffset", new TextField(guides.offset, v -> {
        guides.offset = v;
        state.reportPreviewError("");
      }, selectStyle(88), "Signed guide offset in mm or metres")));
    }
    controls.push(new Keyed("guideClear", new Button("Clear floor", null, () -> {
      guides.clear(level.id);
      state.reportPreviewError("");
    })));
    controls.push(new Keyed("guideDone", new Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  static function wallEditControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final walls = state.wallTools;
    controls.push(new Keyed("wallOperation", new Select<String>([
      for (mode in WallTools.modes) new SelectOption<String>(mode, mode, mode)
    ], walls.mode, mode -> {
      walls.clear();
      walls.mode = mode;
      state.reportPreviewError("");
    }, selectStyle(116), accessibilityLabel: "Wall operation")));
    if (walls.mode == "Offset") {
      controls.push(new Keyed("distanceLabel", new Text("Offset (mm)")));
      controls.push(new Keyed("offsetDistance", new TextField(walls.distance, value -> {
        walls.distance = value;
        walls.preview = null;
        state.reportPreviewError("");
      }, selectStyle(88), "Wall centreline distance")));
    }
    controls.push(new Keyed("resetWall", new Button("Reset", null, () -> {
      walls.clear();
      state.reportPreviewError("");
    })));
    controls.push(new Keyed("finishWall", new Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  static function transformControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final group = state.groupEdit;
    final count = group.ids.length;
    function changed():Void state.reportPreviewError("");
    controls.push(new Keyed("groupCount", new Text(count + " selected")));
    controls.push(new Keyed("groupMode", new Select<String>([
      new SelectOption<String>("move", "Move", "move"), new SelectOption<String>("copy", "Copy", "copy"),
      new SelectOption<String>("array", "Array", "array")
    ], group.array ? "array" : group.copy ? "copy" : "move", v -> {
      group.mode(state, v);
      changed();
    },
      selectStyle(90), accessibilityLabel: "Move, copy or array")));
    if (group.array) {
      controls.push(new Keyed("arrayLabel", new Text("Total")));
      controls.push(new Keyed("arrayCount", new TextField(group.quantity, v -> {
        group.quantity = v;
        changed();
      },
        selectStyle(56), "Total including original")));
      controls.push(new Keyed("arrayStep", new Text("Step")));
    }
    if (!group.array) {
      controls.push(new Keyed("reflection", new Select<String>([
        new SelectOption<String>("none", "No mirror", "none"), new SelectOption<String>("x", "Mirror left/right", "x"),
        new SelectOption<String>("y", "Mirror up/down", "y")
      ], group.mirror == "" ? "none" : group.mirror, v -> {
        group.mirror = v == "none" ? "" : v;
        changed();
      },
        selectStyle(154), accessibilityLabel: "Mirror about selection centre")));
    }
    if (!group.array) {
      controls.push(new Keyed("rotation", new Select<String>([
        for (i in 0...4) new SelectOption<String>('${i}', i == 0 ? "Rotate" : (90 * i) + "°", '${i}')
      ], '${group.turns}', v -> {
        group.turns = Int.parse(v).unwrapOr(0);
        changed();
      },
        selectStyle(94), accessibilityLabel: "Rotate counterclockwise about selection centre")));
    }
    if (!group.array && count > 1) {
      controls.push(new Keyed("alignGroup", new Select<String>([
        new SelectOption<String>("none", "Align", "none"),
        new SelectOption<String>("left", "Left", "left"),
        new SelectOption<String>("centreX", "Centre X", "centreX"),
        new SelectOption<String>("right", "Right", "right"),
        new SelectOption<String>("top", "Top", "top"),
        new SelectOption<String>("centreY", "Centre Y", "centreY"),
        new SelectOption<String>("bottom", "Bottom", "bottom")
      ].concat(count >= 3 ? [
        new SelectOption<String>("gapX", "Equal gaps X", "gapX"),
        new SelectOption<String>("gapY", "Equal gaps Y", "gapY")
      ] : []), group.alignment == "" ? "none" : group.alignment, v -> {
        group.alignment = v == "none" ? "" : v;
        changed();
      }, selectStyle(134), accessibilityLabel: "Align or distribute selection")));
    }
    controls.push(new Keyed("offsetX", new Text("ΔX")));
    controls.push(new Keyed("groupX", new TextField(group.dx, v -> {
      group.resetDistance();
      group.dx = v;
      changed();
    }, selectStyle(84), "X offset in mm", onSubmit: _ -> group.apply(state))));
    controls.push(new Keyed("offsetY", new Text("ΔY")));
    controls.push(new Keyed("groupY", new TextField(group.dy, v -> {
      group.resetDistance();
      group.dy = v;
      changed();
    }, selectStyle(84), "Y offset in mm", onSubmit: _ -> group.apply(state))));
    controls.push(new Keyed("unit", new Text("mm")));
    controls.push(new Keyed("resetGroup", new Button("Clear", null, () -> {
      state.groupEdit = new TransformSelection();
      changed();
    })));
    controls.push(new Keyed("cancelGroup", new Button("Cancel", null, () -> state.setTool("Select"))));
    controls.push(new Keyed("applyGroup",
      new Button("Apply", null, () -> group.apply(state), count > 0, ButtonVariant.Primary)));
    return controls;
  }

  /** The quick edits of the selected element: a door flips its hinge and swing. */
  static function selectionControls(state:ArchitectureSession, session:ProjectDocumentSession,
      level:bimkit.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (!session.scene.selectedId.startsWith("hxon:")) return controls;
    final id = ArchitectureGeometry.sourceId(session.scene.selectedId);
    final door = state.plan.door(id);
    if (door != null && door.operation != "sliding" && level.walls.exists(w -> w.openings.exists(o -> o.id == id))) {
      if (door.operation == "single") {
        controls.push(new Keyed("hinge", new Button("Flip hinge", null, () -> {
          state.create(archkit.Authoring.flipDoor(state.plan, id, true));
        })));
      }
      controls.push(new Keyed("swing", new Button("Flip swing", null, () -> {
        state.create(archkit.Authoring.flipDoor(state.plan, id, false));
      })));
    }
    return controls;
  }

  static function bearingControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    controls.push(new Keyed("bearingMode", new Select<String>([
      new SelectOption<String>("no", "Exclude", "no"),
      new SelectOption<String>("yes", "Include", "yes"),
      new SelectOption<String>("auto", "Reset", "auto")
    ], state.bearingMode, value -> state.bearingMode = value, accessibilityLabel: "Wall support")));
    controls.push(new Keyed("legend", new Text("Solid · bearing     Dashed · excluded")));
    controls.push(new Keyed("done", new Button("Done", null, () -> state.setTool("Select"))));
    return controls;
  }

  static function placeControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final site = state.plan.building.terrain;
    if (site != null) {
      final pose = site.placement;
      controls.push(new Keyed("pose", new Text("Place building · " + pose.degrees + "°")));
      controls.push(new Keyed("turn", new Button("Rotate 90°", null, () -> {
        final next = pose.degrees + 90;
        state.create(archkit.Survey.place(state.plan, angle: next > 180 ? next - 360 : next));
      })));
      controls.push(new Keyed("resetXY",
        new Button("Reset position", null, () -> state.create(archkit.Survey.place(state.plan, 0, 0, 0)))));
    }
    controls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Terrain"))));
    return controls;
  }

  static function terrainControls(state:ArchitectureSession, session:ProjectDocumentSession,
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

  static function surveyCheckControls(state:ArchitectureSession, controlData:archkit.SurveyImport,
      report:archkit.SurveyCheck):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final choices = [for (i in 0...report.samples.length) new SelectOption<String>('${i}',
      report.samples[i].label + " · " + archkit.SurveyCheck.difference(report.samples[i].delta), '${i}')];
    choices.unshift(new SelectOption<String>("-1", "All controls", "-1"));
    controls.push(new Keyed("stats", new Text(report.summary())));
    controls.push(new Keyed("selectControl", new Select<String>(choices, '${state.controlIndex}', v -> {
      final index = Int.parse(v).unwrapOr(-1);
      if (index < 0) state.showControls(controlData);
      else state.locateControl(index);
    }, selectStyle(182.0), accessibilityLabel: "Locate control")));
    controls.push(new Keyed("reviewControls", new Button("Review", null, () -> {
      state.showControls(null);
      state.surveyReview = controlData;
    })));
    controls.push(new Keyed("clearControls", new Button("Done", null, () -> state.showControls(null))));
    return controls;
  }

  static function drainageControls(state:ArchitectureSession, drain:archkit.DrainageEdit):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final count = drain.ids.length;
    final outlets = drain.index < 0;
    controls.push(new Keyed("drainTitle",
      new Text((outlets ? "Outlets" : "Channel " + (drain.index + 1)) + " · " + count)));
    if (!outlets) {
      controls.push(new Keyed("drainBack",
        new Button("Back", null, () -> state.previewDrainage(drain.back()), count > 0)));
    }
    controls.push(new Keyed("drainClear",
      new Button(outlets ? "Clear" : "Restart", null, () -> state.previewDrainage(drain.clear()), count > 0)));
    if (drain.existing) {
      controls.push(new Keyed("drainRemove",
        new Button("Remove", null, () -> state.applyDrainage(true))));
    }
    controls.push(new Keyed("drainCancel", new Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(new Keyed("drainApply", new Button("Apply", null, () -> state.applyDrainage(),
      outlets || count >= 2, ButtonVariant.Primary)));
    return controls;
  }

  static function platformEdgeControls(state:ArchitectureSession, shape:terrainkit.GradeFootprint):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final pick = state.pickedEdge;
    if (pick < 0 || pick >= shape.edges.length) {
      controls.push(new Keyed("pickEdge",
        new Text("Click a platform or exclusion edge")));
    }
    else {
      final owner = shape.owners[pick];
      final fallback = state.activeEdge();
      controls.push(new Keyed("edgeOwner", new Text(owner == 0 ? "Platform" : "Exclusion " + owner)));
      controls.push(new Keyed("edgeScope", new Select<String>([
        new SelectOption<String>("single", "This edge", "single"),
        new SelectOption<String>("all", "Whole ring", "all")
      ], state.wholeRing ? "all" : "single",
        value -> state.wholeRing = value == "all", selectStyle(120.0), accessibilityLabel: "Edge scope")));
      var mixed = false;
      if (state.wholeRing) {
        for (i in 0...shape.edges.length) {
          if (shape.owners[i] == owner && shape.treatments[i] != shape.treatments[pick]) mixed = true;
        }
      }
      final modes = [
        new SelectOption<String>("auto", "Default (" + fallback + ")", ""),
        new SelectOption<String>("vertical", "Vertical", "vertical"),
        new SelectOption<String>("batter", "Batter", "batter"),
        new SelectOption<String>("retained", "Retained", "retained")
      ];
      if (mixed) modes.push(new SelectOption<String>("mixed", "Mixed", "mixed", false));
      controls.push(new Keyed("edgeMode", new Select<String>(modes, mixed ? "mixed" : shape.treatments[pick],
        value -> {
          state.create(archkit.Survey.setPlatformEdge(state.plan, pick, value, state.wholeRing, state.platformId));
        },
          selectStyle(183.0), accessibilityLabel: "Edge treatment")));
    }
    controls.push(new Keyed("finishEdges", new Button("Done", null, () -> state.beginSurveyPath(-2))));
    return controls;
  }

  /** Tracing a boundary, breakline, property line, platform or exclusion. */
  static function surveyPathControls(state:ArchitectureSession, site:terrainkit.Terrain,
      shape:Null<terrainkit.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final ring = state.ringIndex;
    final index = state.lineIndex;
    final count = ring >= 0 ? state.ringDraft.length : state.lineDraft.length;
    final name = state.editingExclusion ? "Survey hole " + (index + 1) : state.editingParcel
      ? "Property line" : ring == 0 ? "Platform" : ring > 0 ? "Exclusion " + ring : index == -1
      ? "Boundary" : "Breakline " + (index + 1);
    if (state.addingPlatform) {
      controls.push(new Keyed("padName",
        new TextField(state.platformName, value -> state.platformName = value,
        selectStyle(128.0), "Platform name", placeholder: "Name")));
      controls.push(new Keyed("padZLabel", new Text("Z (mm)")));
      controls.push(new Keyed("padZ",
        new TextField(state.platformLevel, value -> state.platformLevel = value,
        selectStyle(80.0), "Southwest grade in mm", placeholder: "Z")));
    } else {
      controls.push(new Keyed("trace", new Text(name + " · " + count + " points")));
    }
    // Keep the plan at the same height when placing the first property corner.
    if (state.editingParcel || state.editingExclusion || count > 0) {
      controls.push(new Keyed("back", new Button("Back", null, () -> {
        if (ring >= 0) state.ringDraft = state.ringDraft.slice(0, count - 1);
        else state.lineDraft = state.lineDraft.slice(0, count - 1);
        state.reportPreviewError("");
      }, count > 0)));
      controls.push(new Keyed("restart", new Button("Restart", null, () -> {
        state.ringDraft = [];
        state.lineDraft = [];
        state.reportPreviewError("");
      }, count > 0)));
    }
    if (state.editingParcel && site.boundary.length > 0) {
      controls.push(new Keyed("copySurvey", new Button("Use survey outline", null, () -> {
        state.ringDraft = archkit.Survey.propertyOutline(site);
        state.reportPreviewError("");
      })));
    }
    if (state.editingExclusion ? index < site.exclusions.length : state.editingParcel ? site.parcel != null
      : !(ring == 0 && state.platformId != "") && (ring >= 0 ? shape != null && ring < shape.rings.length && (ring
      > 0 || shape.rings.length == 1) : index == -1 ? site.boundary.length > 0 : index < site.breaklines.length)) {
      controls.push(new Keyed("removePath", new Button((ring == 0
        && !state.editingParcel) ? "Rectangle" : "Remove", null, () -> state.saveSurveyPath(true))));
    }
    controls.push(new Keyed("cancelPath", new Button("Cancel", null, () -> state.beginSurveyPath(-2))));
    controls.push(new Keyed("applyPath", new Button("Apply", null, () -> state.saveSurveyPath(),
      count >= (state.editingExclusion || index < 0 ? 3 : 2), ButtonVariant.Primary)));
    return controls;
  }

  static function siteControls(state:ArchitectureSession, session:ProjectDocumentSession, files:Null<SceneFileDialogs>,
      site:Null<terrainkit.Terrain>, shape:Null<terrainkit.GradeFootprint>):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (site == null) {
      controls.push(new Keyed("flat", new Button("New flat site", null, () -> {
        if (state.create(archkit.Survey.flat(state.plan))) state.fit();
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
          if (session.architecture != state || state.plan != before || state.tool != "Terrain") {
            state.reportPreviewError("Project changed. Choose the survey again.");
            return;
          }
          try {
            switch archkit.SurveyImport.read(before, FileAccess.readText(path), path, checkOnly) {
              case Err(problem): state.reportPreviewError(problem);
              case Ok(imported):
                imported.refresh();
                state.surveyReview = imported;
            }
          } catch (e:Exception) state.reportPreviewError("Survey import failed: " + '${e}');
        });
    }
    if (files != null) {
      controls.push(new Keyed("import",
        new Button(site == null ? "Import survey" : (state.plan.binding.value.terrain[0].importDXF.length > 0
        || state.plan.binding.value.terrain[0].importLandXML.length > 0) ? "Reimport survey" : "Replace survey", null,
        () -> chooseSurvey(false))));
    }
    if (files != null && site != null)
      controls.push(new Keyed("controls", new Button("Check controls", null, () -> chooseSurvey(true))));
    if (site != null) {
      if (state.drainageIssue >= 0 && state.plan.building.drainageIssues[state.drainageIssue].volumes.length > 0) {
        controls.push(new Keyed("channelSection",
          new Button("Show section", null, state.showChannelSection)));
      }
      final picked = site.points.find(p -> p.id == state.surveyPoint);
      final settings = state.plan.binding.value.terrain[0];
      final targets = [new SelectOption<String>("", "Site", "")];
      if (settings.gradeSite && settings.boundedGrade) {
        for (pad in settings.platform) {
          final id = pad.header.id ?? "";
          targets.push(new SelectOption<String>(id, pad.header.labels[0], id));
        }
      }
      for (point in site.points) targets.push(new SelectOption<String>(point.id, point.label, point.id));
      controls.push(new Keyed("surveyTarget", new Select<String>(targets,
        picked == null ? state.platformId : picked.id, id -> {
          state.platformId = settings.platform.exists(p -> p.header.id == id) ? id : "";
          state.surveyPoint = state.platformId == "" ? id : "";
        }, selectStyle(132.0), accessibilityLabel: "Site, platform or survey point")));
      controls.push(new Keyed("placeBuilding", new Button("Place building", null, () -> {
        state.showFloor(0);
        state.setTool("Place");
        state.fit();
      })));
      final paths = [
        new SelectOption<String>("points", "Survey lines", "points"),
        new SelectOption<String>("parcel", site.parcel == null ? "Draw property" : "Edit property", "parcel"),
        new SelectOption<String>("-1", site.boundary.length == 0 ? "Set survey limit" : "Edit survey limit", "-1"),
        new SelectOption<String>("new", "Add breakline", "new"),
        new SelectOption<String>("hole", "Add survey hole", "hole" + site.exclusions.length)
      ];
      for (i in 0...site.exclusions.length)
        paths.push(new SelectOption<String>("hole" + i, "Edit survey hole " + (i + 1), "hole" + i));
      if (settings.showRunoff) {
        final channels = archkit.DrainageEdit.channels(state.plan);
        paths.push(new SelectOption<String>("outlets", "Pick outlets", "outlets"));
        paths.push(new SelectOption<String>("channel", "Draw channel", "channel" + channels.length));
        for (i in 0...channels.length)
          paths.push(new SelectOption<String>("channel" + i, "Edit channel " + (i + 1), "channel" + i));
      }
      for (i in 0...site.breaklines.length) {
        paths.push(new SelectOption<String>('${i}', "Edit breakline " + (i + 1),
          '${i}'));
      }
      if (settings.gradeSite && settings.boundedGrade) {
        paths.push(new SelectOption<String>("platform", "Add platform", "platform"));
        paths.push(new SelectOption<String>("r0", shape == null ? "Draw platform" : "Edit platform", "r0"));
        if (shape != null) {
          paths.push(new SelectOption<String>("edges", "Edge treatments", "edges"));
          paths.push(new SelectOption<String>("add", "Add exclusion", "r" + shape.rings.length));
          for (i in 1...shape.rings.length) {
            paths.push(new SelectOption<String>("r" + i, "Edit exclusion " + i,
              "r" + i));
          }
        }
      }
      controls.push(new Keyed("paths", new Select<String>(paths, "points", value -> {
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
        controls.push(new Keyed("deletePad",
          new Button("Remove platform", null, () -> {
            state.create(archkit.Survey.remove(state.plan, state.platformId));
          })));
      }
      else if (picked != null) {
        controls.push(new Keyed("deletePoint",
          new Button("Remove point", null, () -> {
            if (state.create(archkit.Survey.remove(state.plan, picked.id))) state.surveyPoint = "";
          })));
      }
      else {
        controls.push(new Keyed("deleteSite", new Button("Remove site", null, () -> {
          if (state.create(archkit.Survey.remove(state.plan, site.id))) state.fit();
        })));
      }
    }
    controls.push(finish(state));
    return controls;
  }

  static function roofControls(state:ArchitectureSession, session:ProjectDocumentSession,
      level:bimkit.core.Storey):Array<Keyed> {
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
      final slope = archkit.RoofEdit.pitchFor(kind, pitch);
      if (editor.create(archkit.RoofEdit.save(editor.plan, levelId, kind, axis, slope, thickness, overhang))) {
        for (saved in editor.plan.building.roofs) {
          if (saved.spec.level == levelId) {
            _ = session.scene.select("hxon:" + saved.spec.id);
            break;
          }
        }
      }
    }
    final forms = [
      new SelectOption<String>("flat", "Flat", "flat"),
      new SelectOption<String>("mono", "Mono", "mono"),
      new SelectOption<String>("gable", "Gable", "gable"),
      new SelectOption<String>("hip", "Hip", "hip")
    ];
    if (current == null) forms.unshift(new SelectOption<String>("add", "Add roof", ""));
    controls.push(new Keyed("roofType", new Select<String>(forms, form, kind -> {
      if (kind != "") saveRoof(state, kind, ridge);
    }, picker, accessibilityLabel: "Roof form")));
    if (current != null) {
      final roofId = current.spec.id;
      if (form == "mono"
        || form == "gable") {
        controls.push(new Keyed("ridge", new Button("Ridge " + ridge.toUpperCase(),
          null, () -> saveRoof(state, form, ridge == "x" ? "y" : "x"),
          accessibilityLabel: "Turn roof ridge, now along " + ridge.toUpperCase())));
      }
      controls.push(new Keyed("inspectRoof", new Button("Edit", null, () -> {
        _ = session.scene.select("hxon:" + roofId);
      }, accessibilityLabel: "Edit roof")));
      final picked = ArchitectureGeometry.sourceId(session.scene.selectedId);
      {
        final framed = current.spec.cassettePattern != "";
        final kinds = framed ? ["Skylight", "Chimney"] : ["Skylight", "Chimney", "Vent", "Pipe"];
        if (!framed && form != "flat") kinds.insert(1, "Dormer");
        final choices = [new SelectOption<String>("add", state.roofPlacement == "" ? "+ Opening" : "Cancel", "")];
        for (kind in kinds) choices.push(new SelectOption<String>(kind, kind, kind));
        controls.push(new Keyed("placeOpening", new Select<String>(choices, state.roofPlacement,
          kind -> state.roofPlacement = kind, selectStyle(128.0), accessibilityLabel: "Place roof opening")));
      }
      if (current.spec.penetrations.exists(p -> p.id == picked)) {
        controls.push(new Keyed("removePenetration", new Button("Remove opening", null, () -> {
          if (state.create(archkit.RoofEdit.removePenetration(state.plan, picked))) {
            _ =
              session.scene.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.dormers.exists(d -> d.id == picked)) {
        controls.push(new Keyed("removeDormer", new Button("Remove dormer", null, () -> {
          if (state.create(archkit.RoofEdit.removeDormer(state.plan, picked))) {
            _ =
              session.scene.select("hxon:" + roofId);
          }
        })));
      }
      else if (current.spec.skylights.exists(s -> s.id == picked)) {
        controls.push(new Keyed("removeSkylight", new Button("Remove light", null, () -> {
          if (state.create(archkit.RoofEdit.removeSkylight(state.plan, picked))) {
            _ =
              session.scene.select("hxon:" + roofId);
          }
        })));
      }
      else {
        controls.push(new Keyed("deleteRoof", new Button("Delete", null, () -> {
          _ = state.create(archkit.RoofEdit.remove(state.plan, roofId));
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
    controls.push(new Keyed("layout", new Select<String>([for (i in 0...layouts.length)
      new SelectOption<String>(layouts[i], names[i], layouts[i])], state.stairLayout, value -> {
        state.stairLayout = value;
        if (value == "straight" && state.stairStyle.startsWith("wind")) state.stairStyle = "solid";
      }, picker, accessibilityLabel: "Stair layout")));
    final construction = selectStyle(156.0);
    final styles = [
      new SelectOption<String>("solid", "Solid", "solid"),
      new SelectOption<String>("rails", "Rails", "rails"),
      new SelectOption<String>("open", "Open + rails", "open")
    ];
    if (state.stairLayout != "straight") {
      styles.push(new SelectOption<String>("wind", "Winders", "wind"));
      styles.push(new SelectOption<String>("wind-open", "Winders + rails", "wind-open"));
    }
    controls.push(new Keyed("stairStyle", new Select<String>(styles, state.stairStyle,
      value -> state.stairStyle = value, construction, accessibilityLabel: "Stair construction")));
    for (item in sizeField("stairWidth", "Stair width in mm or metres", "Width", state.stairWidthInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(new Keyed("stairRisers", new TextField(state.stairRisers, value -> state.stairRisers = value,
      field, "Riser count (blank for automatic)", placeholder: "Auto")));
    for (item in sizeField("stairHeadroom", "Headroom in mm or metres", "Clear", state.stairHeadroomInput, field,
      tokens)) {
      controls.push(item);
    }
    controls.push(finish(state));
    return controls;
  }

  static function columnControls(state:ArchitectureSession, level:bimkit.core.Storey, tokens:ThemeTokens):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final floors = selectStyle(128.0);
    final field = selectStyle(76.0);
    final tops = [for (l in state.plan.levels) if (l.elevation >= level.elevation)
      new SelectOption<String>(l.id, "To " + l.label, l.id)];
    controls.push(new Keyed("columnTop", new Select<String>(tops, state.topStorey(),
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
    for (spec in archkit.OpeningSpec.choices(state.plan, door)) {
      final id = spec.typeId;
      if (current == id) found = true;
      final name = spec.name + (id == "" ? "" : " #" + id);
      options.push(new SelectOption<String>(id == "" ? ":individual" : id,
        name + " · " + spec.width + "×" + spec.height + (door ? "" : " sill " + spec.sill), id));
    }
    if (!found) options.push(new SelectOption<String>(":missing", "Missing type #" + current, current));
    controls.push(new Keyed("place-" + state.tool, new Select<String>(options, current,
      id -> state.chooseOpening(door, id), selectStyle(230.0), accessibilityLabel: state.tool + " type in mm")));
    controls.push(new Keyed("quantityLabel", new Text("Qty")));
    controls.push(new Keyed("quantity", new TextField(state.openingQuantity,
      value -> state.openingQuantity = value, selectStyle(46.0), "Opening count, 2 or more for equal spacing",
      placeholder: "1")));
    controls.push(finish(state));
    return controls;
  }

  /** The names differ from those of the Inspector, which shows the selected wall's run beside this strip. */
  static function cabinetControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    final cabinets = CabinetToolState.shared;
    controls.push(new Keyed("cabinetCountLabel", new Text("Count")));
    controls.push(new Keyed("cabinetCount", new TextField(cabinets.countText, value -> cabinets.countText = value,
      selectStyle(46.0), "Number of cabinets to place", placeholder: "3")));
    controls.push(new Keyed("cabinetSide", new Select<String>([
      new SelectOption<String>("positive", "Positive side", "positive"),
      new SelectOption<String>("negative", "Negative side", "negative")
    ], cabinets.side, value -> cabinets.side = value, selectStyle(130.0),
      accessibilityLabel: "Side of the wall for cabinets")));
    controls.push(finish(state));
    return controls;
  }

  static function promoteControls(state:ArchitectureSession):Array<Keyed> {
    final controls:Array<Keyed> = [];
    controls.push(new Keyed("roomName", new TextField(state.roomName, value -> state.roomName = value,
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
      new SelectOption<String>(a.header.id ?? "", a.header.labels[0], a.header.id ?? "")];
    if (choices.length > 0) {
      controls.push(new Keyed("assembly", new Select<String>(choices, state.wallAssembly,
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
        controls.push(new Keyed("preset-" + preset.use, toolbarButton(preset.name, null, about,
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
      controls.push(new Keyed("corners", new Text(corners + (corners == 1 ? " corner" : " corners"))));
      controls.push(new Keyed("closePolygon",
        new Button("Close polygon", null, () -> state.closePolygon(), corners >= 3, ButtonVariant.Primary)));
    }
    controls.push(finish(state));
    return controls;
  }

  static function removeControls(state:ArchitectureSession, level:bimkit.core.Storey):Array<Keyed> {
    final controls:Array<Keyed> = [];
    if (state.plan.levels.length <= 1) return controls;
    controls.push(new Keyed("delete", new Button("Remove level", null, () -> {
      state.create(archkit.Authoring.remove(state.plan, level.id));
    })));
    controls.push(finish(state));
    return controls;
  }

  /** Two dashes as wide together as the solid swatch, for the ground that the section draws dashed. */
  static function dashedSwatch(ink:haxeon.ui.Color):View {
    final style = new LayoutStyle {direction = LayoutDirection.LeftToRight, childGap = 4};
    return new Row([for (i in 0...2)
      new Keyed("dash" + i, new StyledBox(LayoutAxis.fixed(6), LayoutAxis.fixed(3), ink, 1))], style);
  }

  /** The Cut / fill toggle and, while it is on, the legend of the terrain comparison. */
  public static function terrainKey(state:ArchitectureSession, controls:Array<Keyed>, tokens:ThemeTokens,
      section:Bool):Void {
    final work = (state.drainEdit?.preview ?? state.plan).building.earthworks;
    if (work == null) return;
    controls.push(new Keyed("compareTerrain", toolbarButton("Cut / fill", null,
      "Compare surveyed ground with the displayed terrain stage",
      () -> state.compareTerrain = !state.compareTerrain, state.compareTerrain)));
    if (!state.compareTerrain) return;
    function item(id:String, text:String, ink:haxeon.ui.Color, line:Bool = false, dashed:Bool = false):Void {
      final style = new LayoutStyle {childAlignY = LayoutAlignmentY.Center, childGap = 5};
      final swatch:View = dashed ? dashedSwatch(ink)
        : new StyledBox(LayoutAxis.fixed(line ? 16 : 10), LayoutAxis.fixed(line ? 3 : 10), ink, 2);
      controls.push(new Keyed(id, new Row([
        new Keyed("swatch", swatch),
        new Keyed("text", new Text(text, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(12.0))))
      ], style)));
    }
    function volume(amount:Float):String return amount.roundTo(3) + " m³";
    if (section) {
      item("existing", "Existing", TerrainComparison.existing(), true, true);
      item("proposed", work.label(), TerrainComparison.proposed(), true);
    } else {
      controls.push(new Keyed("stage",
        new Text(work.label(), null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    }
    item("cut", "Cut " + volume(work.cutM3), TerrainComparison.cut(1));
    item("fill", "Fill " + volume(work.fillM3), TerrainComparison.fill(1));
  }

  public static function railingControls(rows:Array<Keyed>, state:ArchitectureSession, selected:Null<bimkit.core.Stair>,
      picker:LayoutStyle, bar:LayoutStyle, tokens:ThemeTokens):Void {
    final railing = selected?.spec?.railing;
    if ((state.tool == "Stair" && state.stairStyle != "solid" && state.stairStyle != "wind")
      || (selected != null && (selected.spec.railHeight > 0 || selected.spec.railing.autoGuard))) {
      final controls:Array<Keyed> = [];
      final stairId = selected == null ? "" : selected.spec.id;
      function menu(field:String, title:String, values:Array<String>, names:Array<String>, current:String,
          change:(String) -> Void):Void {
        controls.push(new Keyed(field, new Select<String>([for (i in 0...values.length)
          new SelectOption<String>(values[i], names[i], values[i])], current, value -> {
            if (stairId == "") change(value);
            else state.create(archkit.Authoring.stairOption(state.plan, stairId, field, Text(value)));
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
      controls.push(new Keyed("guard", new Button(guard ? "Guard on" : "Guard off", null, () -> {
        if (selected == null) state.stairGuard = !guard;
        else state.create(archkit.Authoring.stairOption(state.plan, selected.spec.id, "autoGuard", Boolean(!guard)));
      })));
      rows.push(new Keyed("railOptions", new Row(controls, bar)));
      rows.push(new Keyed("rail-divider", dividerH(tokens)));
    }
  }
}
