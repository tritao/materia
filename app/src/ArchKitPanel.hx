package app;

import app.DraftInput.SizeInput;
import app.editor.PlanChecksPopover;
import app.editor.RoomPresets;
import app.editor.StyledBox;
import app.editor.ViewportOverlayCard;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.theme.Theme;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.FileAccess;
import std.Exception;

class ArchKitPanel {
  /** The plan pane width from which the view, level and labelled level buttons fit on one row. */
  static inline final WIDE_PLAN = 460.0;

  static final DOCUMENT_VIEWS:Array<{id:String, label:String}> = [
    {id: "Plan", label: "Plan"},
    {id: "Section", label: "Section"},
    {id: "Elevation", label: "Elevation"},
    {id: "Sheet", label: "Sheet"},
    {id: "Quantities", label: "Quantities"}
  ];

  static function isDocumentView(tool:String):Bool {
    return tool == "Section" || tool == "Elevation" || tool == "Sheet" || tool == "Quantities";
  }

  static function toolbarIconStyle(paddingX:Float = 6.0):LayoutStyle {
    var style = new LayoutStyle {padding = new Insets(paddingX, 5.0, paddingX, 5.0), childGap = 4.0};
    return style;
  }

  static function selectStyle(width:Float):LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.fixed(width), height = LayoutAxis.fixed(28.0)};
    return style;
  }

  static function dividerV(tokens:ThemeTokens):View {
    return new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0), tokens.border);
  }

  static function dividerH(tokens:ThemeTokens):View {
    return new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0), tokens.border);
  }

  /** The plan drops an open dimension on any press or loss of focus, so its typed value is settled first. */
  static function planKeys(state:ArchitectureSession):RootModifier {
    function settle(event:UiEvent):Void if (!state.settleDimension()) event.stopPropagation();
    function drop(event:UiEvent):Void {
      if (event.key != UiKey.Escape || state.typedDimension == null) return;
      state.typedDimension = null;
      state.reportPreviewError("");
    }
    function remove(event:UiEvent):Void {
      // Num Lock and Caps Lock are modifiers too, and do not matter here.
      final held = event.modifiers.remove(UiModifier.NumLock | UiModifier.CapsLock);
      if (event.key != UiKey.Delete || event.defaultPrevented || !held.isEmpty()) return;
      state.deleteSelected();
      event.preventDefault();
      event.stopPropagation();
    }
    return new RootModifier()
      .on(UiEventKind.PointerDown, _ -> state.closePopovers(), UiEventPhase.Capture)
      .on(UiEventKind.PointerDown, settle, UiEventPhase.Capture)
      .on(UiEventKind.Blur, settle, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, drop, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, remove);
  }

  /** Code undoes its own typing only while that text is unapplied. Otherwise the project's history has the key. */
  static function codeKeys(session:ProjectDocumentSession, state:ArchitectureSession):RootModifier {
    function route(event:UiEvent):Void {
      final command = event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super);
      if (!command || state.draft != state.accepted) return;
      // Unhandled here, Ctrl+Z and Ctrl+Shift+Z reach the Undo and Redo commands.
      if (event.key == UiKey.Z) event.stopPropagation();
      else if (event.key == UiKey.Y) {
        try _ = session.document.redo() catch (error:Exception) state.reportPreviewError(error.message);
        event.preventDefault();
        event.stopPropagation();
      }
    }
    return new RootModifier()
      .on(UiEventKind.KeyDown, route, UiEventPhase.Capture)
      .on(UiEventKind.KeyRepeat, route, UiEventPhase.Capture);
  }

  static function codePanel(session:ProjectDocumentSession, state:ArchitectureSession, tokens:ThemeTokens):View {
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final rows:Array<Keyed> = [];
    if (state.draftError != "" && session.path != null)
      rows.push(new Keyed("save-valid", new Row([new Keyed("save", new Button("Save last valid version", null,
        () -> state.saveLastValid()))], contextBarStyle(tokens))));
    rows.push(new Keyed("code", new HxonCodePanel(session, state)));
    return codeKeys(session, state).modify(new Column(rows, style));
  }

  static function primaryBarStyle(tokens:ThemeTokens):LayoutStyle {
    var style = new LayoutStyle {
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

  static function contextBarStyle(tokens:ThemeTokens):LayoutStyle {
    var style = new LayoutStyle {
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

  static function toolbarButton(label:String,
      icon:Null<IconName>,
      hint:String,
      onClick:Void->Void,
      ?pressed:Bool,
      ?trailingIcon:IconName):View {
    var btn = new Button(label, toolbarIconStyle(label == "" ? 6.0 : 7.0), onClick, null, ButtonVariant.Navigation,
      pressed, [EditorStyles.ToolbarButton], icon, trailingIcon, null, null, null, null,
      haxeon.ui.Length.px(trailingIcon != null ? 12.0 : 14.0), hint);
    return new Tooltip(btn, new Text(hint), placement: TooltipPlacement.Below);
  }

  static function viewSwitcher(state:ArchitectureSession):Keyed {
    var current = isDocumentView(state.tool) ? state.tool : "Plan";
    return new Keyed("view-mode", new Select<String>([for (v in DOCUMENT_VIEWS)
      new SelectOption<String>(v.id, v.label, v.id)], current, choice -> {
        state.closePopovers();
        state.setTool(choice == "Plan" ? "Select" : choice);
      }, selectStyle(108.0), accessibilityLabel: "Document view"));
  }

  /** A primary bar that adds rows in a narrow pane instead of cutting its buttons off. */
  static function drawingBarStyle(tokens:ThemeTokens):LayoutStyle {
    var style = primaryBarStyle(tokens);
    style.height = LayoutAxis.fit(38.0);
    style.wrapMode = LayoutWrapMode.Wrap;
    style.rowGap = 4.0;
    return style;
  }

  /**
   * Escape closes the display options or the building's warnings before it reaches the tool behind them. What neither
   * the plan nor the focused control uses leaves the tool, so a ribbon button or a field can have the focus.
   */
  static function escapeKeys(state:ArchitectureSession):RootModifier {
    function closeFirst(event:UiEvent):Void {
      if (event.key != UiKey.Escape || !(state.displayMenuOpen || state.checksOpen)) return;
      state.closePopovers();
      event.preventDefault();
      event.stopPropagation();
    }
    function leave(event:UiEvent):Void {
      if (event.key != UiKey.Escape || event.defaultPrevented || state.tool == "Select") return;
      leaveTool(state);
      event.preventDefault();
      event.stopPropagation();
    }
    return new RootModifier()
      .on(UiEventKind.KeyDown, closeFirst, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, leave);
  }

  /** Cancels the terrain edit in progress, as Escape in the plan does, or else returns to Select. */
  static function leaveTool(state:ArchitectureSession):Void {
    if (state.controlData != null) state.showControls(null);
    else if (state.drainEdit != null || state.editingEdges || state.lineIndex != -2 || state.ringIndex >= 0)
      state.beginSurveyPath(-2);
    else state.setTool("Select");
  }

  static function sizeField(key:String, label:String, placeholder:String, size:SizeInput, style:LayoutStyle,
      tokens:ThemeTokens):Array<Keyed> {
    final result = [new Keyed(key, new TextField(size.text, value -> size.text = value, style, label,
      placeholder:))];
    final note = size.note();
    if (note != "") result.push(new Keyed(key + "-note", new Text(note, null,
      size.mm() < 0 ? tokens.danger : tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    return result;
  }

  /** Why `tool` cannot work on this level yet, or null. */
  static function missing(state:ArchitectureSession, tool:String):Null<String> {
    final level = state.plan.levels[state.floorIndex];
    final walls = level.walls.length > 0, rooms = level.spaces.length;
    final onlyPolygons = rooms == 0 && level.polygons.length > 0;
    return switch tool {
      case "Stair": state.floorIndex + 1 < state.plan.levels.length ? null : "Stairs need a level above this one.";
      case "Polygon": rooms == 0 && !walls ? null
        : "Polygon rooms need a level without rectangular rooms or walls.";
      case "Partition": rooms > 0 ? null : onlyPolygons ? "Partition works on rectangular rooms."
        : "Draw a room first. Partition splits one in two.";
      case "Merge": rooms > 1 ? null : "Merge needs two adjacent rooms on this level.";
      case "Extend": rooms > 0 ? null : onlyPolygons ? "Extend works on rectangular rooms."
        : "Draw a room first. Extend adds to its edge.";
      case "Door", "Window": walls || level.polygons.length > 0 ? null : "Draw a room or wall to place this in.";
      case "Balcony", "Terrace": walls ? null : "Draw a room first. This attaches to its exterior wall.";
      case "Split", "Join": walls ? null : "Draw a wall first.";
      case "Promote": walls ? null : "Draw walls that enclose an area first.";
      case "Beam": state.plan.building.columns.filter(c -> c.crosses(level)).length > 1 ? null
        : "Beams span two columns. Place two on this level first.";
      case "Bearing": state.floorIndex == 0 ? null : "Bearing walls are edited on the lowest level.";
      default: null;
    };
  }

  static function toolNote(state:ArchitectureSession, reason:String, tokens:ThemeTokens):View {
    final style = contextBarStyle(tokens);
    style.wrapMode = LayoutWrapMode.NoWrap;
    final offersLevel = state.tool == "Stair" || state.tool == "Polygon";
    final grow = new LayoutStyle();
    grow.width = LayoutAxis.grow();
    final items = [new Keyed("reason", new Text(reason, grow, tokens.textSecondary,
      TextStyleOverride.paragraph(TextWrap.Word)))];
    if (state.tool == "Stair")
      items.push(new Keyed("add", new Button("Duplicate level above", null, () -> state.addLevelAbove())));
    else if (state.tool == "Polygon")
      items.push(new Keyed("add", new Button("Add empty level", null, () -> state.addStorey(false))));
    // Beside the button, a narrow pane would leave the reason a word or two per line.
    return offersLevel && !state.widePlan ? new Column(items, style) : new Row(items, style);
  }

  static function noBuilding():View {
    final actions = new LayoutStyle {
      width = LayoutAxis.grow(),
      wrapMode = LayoutWrapMode.Wrap,
      childGap = 6.0,
      rowGap = 6.0
    };
    final style = new LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = new Insets(12.0, 12.0, 12.0, 12.0)
    };
    return new Column([
      new Keyed("help", new Text("No building is open. Choose Empty, House or Apartment on the Start page, "
        + "or open an .hxon building.", null, null, TextStyleOverride.paragraph(TextWrap.Word))),
      new Keyed("actions", new Row([
        new Keyed("new", new CommandButton("start.show", displayLabel: "Go to Start page")),
        new Keyed("open", new CommandButton("editor.open", displayLabel: "Open building"))
      ], actions))
    ], style);
  }

  static function planRibbonHeader(state:ArchitectureSession,
      tabs:Array<app.editor.RibbonBar.RibbonTab>,
      tokens:ThemeTokens):View {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(28.0),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      padding = new Insets(8.0, 2.0, 8.0, 2.0),
      background = tokens.surface
    };
    return new Row([
      new Keyed("tabs", app.editor.RibbonBar.tabsView(state.ribbon, tabs, () -> {})),
      new Keyed("simple", toolbarButton(state.simpleMode ? "All tools" : "Simple", null, "Toggle simple BIM toolbar",
        () -> state.toggleSimpleMode())),
      new Keyed("collapse", app.editor.RibbonBar.collapseButton(state.ribbon, () -> {}))
    ], style);
  }

  /** The plan's tools. Simple mode keeps those for a plain house, and moves Remove to the Structure tab. */
  static function planRibbon(state:ArchitectureSession):Array<app.editor.RibbonBar.RibbonTab> {
    function item(id:String, label:String, icon:IconName, hint:String):app.editor.RibbonBar.RibbonItem {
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
    if (!simple) spaces.insert(1, item("Polygon", "Polygon", IconName.WindowRestore,
      "Click the corners of a room · Enter closes it · Backspace removes the last corner"));
    final roof = item("Roof", "Roof", IconName.Building, "Add or edit a roof");
    final stair = item("Stair", "Stair", IconName.Hierarchy, "Place a stair");
    final remove = item("Remove", "Remove", IconName.Trash, "Click elements to delete them, or remove the level");
    final tabs:Array<app.editor.RibbonBar.RibbonTab> = [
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
            items: [
              item("Wall", "Wall", IconName.Plus,
                "Click to draw walls · Type a length and press Enter · Shift locks the axis · Esc finishes"),
              item("Door", "Door", IconName.Building, "Place a door"),
              item("Window", "Window", IconName.Cube, "Place a window")
            ]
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
    if (!simple) tabs.push({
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

  static function displayPopover(state:ArchitectureSession,
      session:ProjectDocumentSession,
      level:bimkit.core.Storey,
      selectedStair:Null<bimkit.core.Stair>,
      tokens:ThemeTokens):View {
    var headingStyle = TextStyleOverride.text(haxeon.ui.Length.px(11.0), haxeon.ui.Length.px(0.8));
    var rows:Array<Keyed> = [
      new Keyed("title", new Text("PLAN DISPLAY", null, tokens.textSecondary, headingStyle))
    ];

    // Measurement mode (Centrelines vs Clear faces)
    var rowStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    };

    rows.push(new Keyed("measure-row", new Row([
      new Keyed("measure-label",
        new Text("Dimensions", null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
      new Keyed("measure-space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("measure-btn", new Button(state.clearFaces ? "Clear faces" : "Centrelines", null,
        () -> state.clearFaces = !state.clearFaces, null, ButtonVariant.Secondary))
    ], rowStyle)));

    // Opening tags & renumbering
    final selectedId = ArchitectureGeometry.sourceId(session.scene.selectedId);
    final tagOptions = [
      new SelectOption<String>("on", "Tags on", "on"),
      new SelectOption<String>("off", "Tags off", "off"),
      new SelectOption<String>("number", "Renumber floor", "number")
    ];
    if (level.walls.exists(w -> w.openings.exists(o -> o.id == selectedId)) && state.plan.marks.moved(selectedId))
      tagOptions.push(new SelectOption<String>("reset", "Reset tag", "reset"));
    rows.push(new Keyed("tags-row", new Row([new Keyed("tags-label",
      new Text("Opening tags", null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
      new Keyed("tags-space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("tags-select", new Select<String>(tagOptions, state.showTags ? "on" : "off", choice -> {
        switch choice {
          case "number": state.create(archkit.OpeningMarks.renumber(state.plan, level.id));
          case "reset": state.create(archkit.OpeningMarks.move(state.plan, selectedId, 0, 0));
          default: state.showTags = choice == "on";
        }
      }, selectStyle(118.0), accessibilityLabel: "Opening tags"))], rowStyle)));

    rows.push(new Keyed("constraints-row", new Row([
      new Keyed("constraints-label",
        new Text("Constraints", null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
      new Keyed("constraints-space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("constraints-btn", new Button(state.showConstraints ? "Shown" : "Hidden", null,
        () -> state.showConstraints = !state.showConstraints, null, ButtonVariant.Secondary))
    ], rowStyle)));

    // Reference level underlay
    if (state.plan.levels.length > 1) {
      final references = [new SelectOption<String>("off", "Off", "")];
      for (l in state.plan.levels) if (l.id != level.id)
        references.push(new SelectOption<String>("ref-" + l.id, l.label, l.id));
      rows.push(new Keyed("underlay-row", new Row([
        new Keyed("underlay-label",
          new Text("Underlay", null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
        new Keyed("underlay-space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        new Keyed("underlay-select", new Select<String>(references, state.referenceId, id -> state.setReference(id),
          selectStyle(118.0), accessibilityLabel: "Reference level"))
      ], rowStyle)));
    }

    // Stair 3D inset toggle when relevant
    if (state.tool == "Stair" || selectedStair != null) {
      rows.push(new Keyed("stair-inset-row", new Row([
        new Keyed("stair-inset-label",
          new Text("Stair 3D", null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
        new Keyed("stair-inset-space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        new Keyed("stair-inset-btn", new Button(state.stairInset ? "Shown" : "Hidden", null,
          () -> state.stairInset = !state.stairInset, null, ButtonVariant.Secondary))
      ], rowStyle)));
    }

    var card = ViewportOverlayCard.card(rows, tokens, LayoutAxis.grow(0.0, 236.0, 1.0, 0.0),
      new Insets(10.0, 8.0, 10.0, 10.0), 8.0);
    return ViewportOverlayCard.cornerLayer("plan-display-popover", card, LayoutAlignmentX.End,
      LayoutDistribution.Start);
  }

  static function terrainKey(state:ArchitectureSession, controls:Array<Keyed>, tokens:ThemeTokens, section:Bool):Void {
    final work = (state.drainEdit?.preview ?? state.plan).building.earthworks;
    if (work == null) return;
    controls.push(new Keyed("compareTerrain", toolbarButton("Cut / fill", null,
      "Compare surveyed ground with the displayed terrain stage",
      () -> state.compareTerrain = !state.compareTerrain, state.compareTerrain)));
    if (!state.compareTerrain) return;
    function item(id:String, text:String, ink:haxeon.ui.Color, line:Bool = false):Void {
      final style = new LayoutStyle {childAlignY = LayoutAlignmentY.Center, childGap = 5};
      controls.push(new Keyed(id, new Row([
        new Keyed("swatch", new StyledBox(LayoutAxis.fixed(line ? 16 : 10), LayoutAxis.fixed(line ? 3 : 10), ink, 2)),
        new Keyed("text", new Text(text, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(12.0))))
      ], style)));
    }
    function volume(amount:Float):String return Math.fround(amount * 1000) / 1000 + " m³";
    if (section) {
      item("existing", "Existing", TerrainComparison.existing(), true);
      item("proposed", work.label(), TerrainComparison.proposed(), true);
    } else controls.push(new Keyed("stage",
      new Text(work.label(), null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))));
    item("cut", "Cut " + volume(work.cutM3), TerrainComparison.cut(1));
    item("fill", "Fill " + volume(work.fillM3), TerrainComparison.fill(1));
  }

  static function surveyPreview(state:ArchitectureSession, data:archkit.SurveyImport, tokens:ThemeTokens,
      style:LayoutStyle):View {
    final rows:Array<Keyed> = [];
    function row(key:String, cells:Array<Keyed>):Void {
      rows.push(new Keyed(key, new Row(cells, contextBarStyle(tokens))));
    }
    function label(id:String, text:String):Keyed return new Keyed(id,
      new Text(text, null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0))));
    function menu(id:String, title:String, options:Array<String>, names:Array<String>, value:String, width:Float,
        change:String->Void):Keyed {
      final choices = [for (i in 0...options.length) new SelectOption<String>(options[i], names[i], options[i])];
      return new Keyed(id, new Select<String>(choices, value, v -> {
        change(v);
        data.refresh();
      }, selectStyle(width), accessibilityLabel: title));
    }
    final fresh = data.before.building.terrain == null;
    final stale = state.plan != data.before;
    final actions = [
      new Keyed("title", new Text(data.controlsOnly ? "Check controls" : "Review survey")),
      new Keyed("gap", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1))),
      new Keyed("cancel", new Button("Cancel", null, () -> state.surveyReview = null))
    ];
    final report = data.check;
    if (!stale && report != null) actions.push(new Keyed("show",
      new Button("Show in plan", null, () -> state.showControls(data), null, ButtonVariant.Primary)));
    final candidate = data.candidate;
    if (!stale && candidate != null) actions.push(new Keyed("apply",
      new Button(fresh ? "Import" : "Replace survey", null, () -> {
        if (state.plan != data.before || data.candidate != candidate) return;
        if (state.create(Ok(candidate))) {
          state.surveyReview = null;
          state.surveyPoint = "";
          state.fit();
        } else data.error = state.message;
      }, null, ButtonVariant.Primary)));
    final header = new Row(actions, contextBarStyle(tokens));
    if (stale || data.error != "") rows.push(new Keyed("problem",
      new Text(stale ? "Project changed. Cancel and reopen the survey." : data.error,
      null, tokens.danger, TextStyleOverride.paragraph(TextWrap.Word))));
    for (i in 0...data.warnings.length) rows.push(new Keyed("warning" + i,
      new Text(data.warnings[i], null, tokens.danger, TextStyleOverride.paragraph(TextWrap.Word))));
    rows.push(new Keyed("divider", dividerH(tokens)));
    final settings = [
      label("format", data.format + " · " + data.rows.length + " points"),
      label("unit", "Units"),
      menu("units", "Source units", ["m", "mm", "cm", "ft"], ["Metres", "Millimetres", "Centimetres", "Feet"],
        data.units, 128, v -> data.units = v)
    ];
    if (data.controlsOnly) settings.push(label("mode", "Read only"));
    else if (data.faces.length == 0) settings.push(menu("duplicates", "Duplicate IDs or positions", ["stop", "skip"],
      ["Reject duplicates", "Keep first"], data.skipDuplicates ? "skip" : "stop", 162,
      v -> data.skipDuplicates = v == "skip"));
    else settings.push(label("faces", (data.faces.length / 3).toInt() + " supplied triangles"));
    row("settings", settings);
    if (data.surfaces.length > 0) {
      final names = [for (s in data.surfaces) s.name == "" ? "Unnamed surface" : s.name];
      final keys = [for (i in 0...names.length) '${i}'];
      final selected = data.surface;
      var index = -1;
      if (selected != null) for (i in 0...data.surfaces.length) if (data.surfaces[i].name == selected.name) index = i;
      if (index < 0) {
        names.unshift("Choose surface");
        keys.unshift("-1");
      }
      row("surface", [label("file", data.file), menu("surface", "LandXML surface", keys, names, '${index}', 205, v -> {
        final i = Int.parse(v).unwrapOr(-1);
        if (i >= 0) data.chooseSurface(data.surfaces[i].name);
      })]);
      for (i in 0...data.surfaces.length) {
        final s = data.surfaces[i];
        row("surface" + i, [
          label("name", (i == index ? "✓ " : "") + (s.name == "" ? "Unnamed surface" : s.name)),
          label("count", s.count + " points"),
          label("range", "Z " + s.range + " " + data.units)
        ]);
      }
    }
    final drawing = data.drawing;
    if (drawing != null) {
      row("source", [label("file", drawing.file), label("note", "Layer mappings are saved in HXON")]);
      for (i in 0...drawing.layers.length) {
        final item = drawing.layers[i];
        final counts = item.points + " points · " + item.lines + " lines";
        row("layer" + i, [menu("role", item.name, archkit.DxfSurvey.roles,
          ["Ignore", "Points", "Boundary", "Breaklines", "Contours"], item.role, 136, v -> {
            item.role = v;
            data.anchor = "";
            data.axis = "";
          }), label("name", item.name), label("count", counts)]);
      }
    }
    if (data.format == "Table") {
      final fields = ["Point ID", "Easting", "Northing", "Elevation", "Code"];
      final controls:Array<Keyed> = [];
      for (i in 0...5) {
        final optional = i == 0 || i == 4;
        final ids = [for (j in 0...data.columns.length) '${j}'];
        final names = data.columns.copy();
        if (optional) {
          ids.unshift("-1");
          names.unshift(i == 0 ? "Row ID" : "None");
        }
        final pick = menu("column", fields[i], ids, names, '${data.mapping[i]}', 112, v -> {
          data.mapping[i] = Int.parse(v).unwrapOr(-1);
          data.anchor = "";
          data.axis = "";
        });
        controls.push(new Keyed("field" + i, new Column([label("title", fields[i]), pick])));
      }
      row("mapping", controls);
      if (!data.controlsOnly && data.mapping[0] < 0) row("warning",
        [label("ids", "Row IDs depend on file order. Use a stable ID column for replacement.")]);
    }
    final placement:Array<Keyed> = [];
    if (fresh) {
      final names = [for (i in 0...data.rows.length) data.mapping[0] < 0
        ? "P" + (i + 1) : data.rows[i][data.mapping[0]]];
      placement.push(label("origin", "Local zero"));
      placement.push(menu("anchor", "Point at project origin", [""].concat(names), ["Auto centre"].concat(names),
        data.anchor, 140, v -> {
          data.anchor = v;
          data.axis = "";
        }));
      if (data.anchor != "") {
        final others = [for (name in names) if (name != data.anchor) name];
        placement.push(label("direction", "Local X"));
        placement.push(menu("axis", "Point along local X", [""].concat(others), ["Grid east"].concat(others), data.axis,
          120, v -> data.axis = v));
      }
      placement.push(label("system", "Grid"));
      placement.push(menu("crs", "Coordinate system", ["", "EPSG:3763"], ["Local grid", "Portugal TM06 · 3763"],
        data.crs, 194, v -> data.crs = v));
    } else placement.push(label("frame",
      "Keep project origin and datum · " + (data.crs == "" ? "Local grid" : data.crs)));
    row("placement", placement);
    row("note", [label("note", "Coordinates must already use this grid. No reprojection is applied.")]);
    final site = candidate == null ? null : candidate.building.terrain;
    if (report != null) {
      row("summary", [new Keyed("stats", new Text(report.summary()))]);
      row("sign", [label("text", "Δ = existing terrain − control · Uncovered points excluded")]);
      for (i in 0...report.samples.length) {
        final point = report.samples[i];
        final z = point.surface;
        row("check" + i, [
          label("name", point.label),
          label("measured", "Control " + point.measured / 1000 + " m"),
          label("surface", z == null ? "—" : "Terrain " + Math.fround(z * 10) / 10000 + " m"),
          new Keyed("delta", new Text(archkit.SurveyCheck.difference(point.delta), null,
            i == report.worst && (report.maximum ?? 0) > 0 ? tokens.danger : tokens.textPrimary))
        ]);
      }
    } else if (site != null) {
      row("summary", [new Keyed("changes", new Text(data.status))]);
      row("frame", [
        new Keyed("east", metricCard("Origin east", site.frame.easting / 1000 + " m", tokens)),
        new Keyed("north", metricCard("Origin north", site.frame.northing / 1000 + " m", tokens)),
        new Keyed("datum", metricCard("Building datum", site.frame.datum / 1000 + " m", tokens))
      ]);
      function sample(key:String, values:Array<String>, heading:Bool):Void {
        final cells:Array<Keyed> = [];
        for (i in 0...values.length) {
          final cell = new LayoutStyle();
          cell.width = LayoutAxis.grow();
          cells.push(new Keyed("col" + i, new Text(values[i], cell, heading ? tokens.textSecondary : tokens.textPrimary,
            TextStyleOverride.text(haxeon.ui.Length.px(heading ? 12.0 : 13.0)))));
        }
        row(key, cells);
      }
      sample("sample", ["Point ID", "East (m)", "North (m)", "Elevation (m)", "Code"], true);
      for (i in 0...site.points.length.min(4)) {
        final p = site.points[i];
        sample("point" + i, [
          p.label,
          '${p.easting/1000}',
          '${p.northing/1000}',
          '${p.elevation/1000}',
          candidate == null ? "" : candidate.binding.value.terrain[0].surveyPoint[i].code
        ], false);
      }
    } else for (i in 0...data.rows.length.min(3)) row("raw" + i, [label("raw", data.rows[i].join("   "))]);
    final viewport = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return new Column([
      new Keyed("actions", header),
      new Keyed("review",
        new haxeon.ui.widgets.scroll.ScrollView(new Column(rows), viewport))
    ], style);
  }

  public static function plan(session:ProjectDocumentSession, ?files:SceneFileDialogs, ?themeTokens:ThemeTokens):View {
    final maybeState = session.architecture;
    if (maybeState == null) return noBuilding();
    final state:ArchitectureSession = maybeState;
    final tokens = themeTokens ?? Theme.light().tokens;
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    if (state.tool == "Quantities") return new Column([
      new Keyed("toolbar", new Row([viewSwitcher(state)], drawingBarStyle(tokens))),
      new Keyed("divider", dividerH(tokens)),
      new Keyed("quantities", new SizedBox(state.quantities.build(state, session.scene, files), LayoutAxis.grow(),
        LayoutAxis.grow()))
    ], style);
    final review = state.surveyReview;
    if (review != null && state.tool == "Terrain") return surveyPreview(state, review, tokens, style);
    final camera = state.camera;
    final level = state.plan.levels[state.floorIndex];
    final picker = selectStyle(112.0);
    final floors = selectStyle(128.0);
    final contextBar = contextBarStyle(tokens);

    // Non-plan document views (Sheet, Elevation, Section) share the same 38px top bar language.
    if (state.tool == "Sheet") {
      final sheets = state.sheets;
      final current = sheets.current(state.plan);
      final topControls:Array<Keyed> = [
        viewSwitcher(state),
        new Keyed("div-1", dividerV(tokens)),
        new Keyed("newSheet", toolbarButton("New", IconName.Plus, "New drawing sheet", () -> sheets.add(state, false)))
      ];
      if (current == null) {
        return new Column([
          new Keyed("toolbar", new Row(topControls, drawingBarStyle(tokens))),
          new Keyed("divider", dividerH(tokens)),
          new Keyed("help", new Text("Choose New to create a sheet."))
        ], style);
      }
      final id = current.header.id ?? "";
      final list = [for (s in state.plan.binding.value.sheet)
        new SelectOption<String>(s.header.id ?? "", s.number, s.header.id ?? "")];
      // A select keeps the user's choice, so a refused change mounts a new one that names the sheet still shown.
      topControls.push(new Keyed("sheets-" + sheets.refusals, new Select<String>(list, id, key -> {
        _ = sheets.show(state, key);
      }, picker, accessibilityLabel: "Drawing sheet")));
      topControls.push(new Keyed("spacer", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))));
      topControls.push(new Keyed("fitSheet", toolbarButton("Fit", IconName.Inspect, "Fit sheet to view",
        () -> state.sheetCamera.fit())));
      return new Column([
        new Keyed("toolbar", new Row(topControls, drawingBarStyle(tokens))),
        new Keyed("divider", dividerH(tokens)),
        new Keyed("sheet-" + id, new SheetView(state, id))
      ], style);
    }

    if (state.tool == "Elevation") {
      final view = state.elevation;
      final sides:Array<bimkit.core.Boundary.Face> = [South, East, North, West];
      final topControls:Array<Keyed> = [
        viewSwitcher(state),
        new Keyed("div-1", dividerV(tokens)),
        new Keyed("side", new Select<bimkit.core.Boundary.Face>([for (side in sides)
          new SelectOption<bimkit.core.Boundary.Face>(archkit.NamedElevation.title(side),
          archkit.NamedElevation.title(side), side)], view.side, side -> view.orient(side), selectStyle(96.0),
          accessibilityLabel: "View from")),
        new Keyed("spacer", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        new Keyed("fitElevation", toolbarButton("Fit", IconName.Inspect, "Fit elevation", () -> view.camera.fit())),
        new Keyed("viewGrid", toolbarButton("", IconName.Grid, view.camera.grid ? "Hide grid" : "Show grid",
          () -> view.camera.grid = !view.camera.grid, view.camera.grid))
      ];
      final choices = [new SelectOption<String>("new", "New elevation", "")];
      for (v in archkit.NamedElevation.list(state.plan))
        choices.push(new SelectOption<String>("view-" + v.id, v.name, v.id));
      final library:Array<Keyed> = [
        new Keyed("elevations", new Select<String>(choices, view.active ?? "",
          id -> view.open(archkit.NamedElevation.find(state.plan, id)), floors,
          accessibilityLabel: "Saved elevations")),
        new Keyed("elevationName", new TextField(view.name, value -> view.name = value,
          floors, "Elevation name", placeholder: "Elevation name")),
        new Keyed("saveElevation", new Button(view.active == null ? "Save" : "Update", null, () -> view.save(state),
          accessibilityLabel: view.active == null ? "Save elevation" : "Update elevation"))
      ];
      if (view.active != null)
        library.push(new Keyed("removeElevation", new Button("Delete", null, () -> view.remove(state),
          accessibilityLabel: "Delete elevation")));
      return new Column([
        new Keyed("toolbar", new Row(topControls, drawingBarStyle(tokens))),
        new Keyed("divider", dividerH(tokens)),
        new Keyed("library", new Row(library, contextBar)),
        new Keyed("divider-2", dividerH(tokens)),
        new Keyed("elevationView", new OrthographicView(state, session.scene))
      ], style);
    }

    if (state.tool == "Section") {
      final cut = state.section;
      final size = selectStyle(82.0);
      final topControls:Array<Keyed> = [
        viewSwitcher(state),
        new Keyed("div-1", dividerV(tokens)),
        new Keyed("axis", toolbarButton(cut.alongX ? "X–Z" : "Y–Z", null, "Switch section axis", () -> cut.turn())),
        new Keyed("offset", new TextField(cut.input, text -> cut.input = text, size,
          cut.alongX ? "Y offset in mm" : "X offset in mm", placeholder: "Offset")),
        new Keyed("show", toolbarButton("Show", null, "Apply section offset", () -> cut.apply())),
        new Keyed("pick", toolbarButton("Pick", IconName.Inspect, "Pick section cut on plan", () -> cut.picking = true,
          cut.picking)),
        new Keyed("spacer", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0)))
      ];
      if (!cut.picking) {
        topControls.push(new Keyed("previous", toolbarButton("−100", null, "Step section −100 mm",
          () -> cut.show(cut.offset - 100))));
        topControls.push(new Keyed("next", toolbarButton("+100", null, "Step section +100 mm",
          () -> cut.show(cut.offset + 100))));
        topControls.push(new Keyed("fitCut", toolbarButton("Fit", IconName.Inspect, "Fit section",
          () -> cut.camera.fit())));
        topControls.push(new Keyed("cutGrid", toolbarButton("", IconName.Grid,
          cut.camera.grid ? "Hide grid" : "Show grid", () -> cut.camera.grid = !cut.camera.grid, cut.camera.grid)));
      } else {
        topControls.push(new Keyed("fit", toolbarButton("Fit", IconName.Inspect, "Fit plan", () -> state.fit())));
      }
      final choices = [new SelectOption<String>("new", "New section", "")];
      for (s in archkit.NamedSection.list(state.plan))
        choices.push(new SelectOption<String>("cut-" + s.id, s.name, s.id));
      final library:Array<Keyed> = [new Keyed("sections", new Select<String>(choices, cut.active ?? "", id -> {
        final saved = archkit.NamedSection.find(state.plan, id);
        if (saved == null) cut.detach();
        else cut.open(saved);
      }, picker, accessibilityLabel: "Saved sections"))];
      if (!cut.picking) {
        library.push(new Keyed("sectionName", new TextField(cut.name, value -> cut.name = value,
          floors, "Section name", placeholder: "Section name")));
        library.push(new Keyed("saveSection", new Button(cut.active == null ? "Save" : "Update", null,
          () -> cut.save(state), accessibilityLabel: cut.active == null ? "Save section" : "Update section")));
        if (cut.active != null)
          library.push(new Keyed("removeSection", new Button("Delete", null, () -> cut.remove(state),
            accessibilityLabel: "Delete section")));
        terrainKey(state, library, tokens, true);
      }
      return new Column([
        new Keyed("toolbar", new Row(topControls, drawingBarStyle(tokens))),
        new Keyed("divider", dividerH(tokens)),
        new Keyed("library", new Row(library, contextBar)),
        new Keyed("divider-2", dividerH(tokens)),
        cut.picking ? new Keyed("drawing", new FloorPlanView(state, session.scene))
          : new Keyed("sectionView", new OrthographicView(state, session.scene))
      ], style);
    }

    // Standard 2D Plan view: single 38px primary toolbar aligned with the 3D viewport toolbar.
    final choicesByLevel = [for (l in state.plan.levels)
      new SelectOption<String>(l.id, l.label + " · " + (l.elevation / 1000) + " m", l.id)];
    final topControls:Array<Keyed> = [
      viewSwitcher(state),
      new Keyed("div-1", dividerV(tokens)),
      new Keyed("level", new Select<String>(choicesByLevel, level.id, id -> state.selectFloor(id), floors,
        accessibilityLabel: "Active level")),
      new Keyed("add-level", toolbarButton(state.widePlan ? "Add level" : "", IconName.Plus, "Add level",
        () -> state.addStorey(false))),
      new Keyed("dup-level", toolbarButton(state.widePlan ? "Duplicate" : "", IconName.Copy, "Duplicate level",
        () -> state.addStorey(true))),
      new Keyed("spacer", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("fit", toolbarButton("Fit", IconName.Inspect, "Fit plan to view", () -> state.fit())),
      new Keyed("grid", toolbarButton("", IconName.Grid, camera.grid ? "Hide grid" : "Show grid",
        () -> camera.grid = !camera.grid, camera.grid)),
      new Keyed("snap", toolbarButton("", IconName.Magnet, camera.snap
        ? "Turn off all snapping: 100 mm grid, points, walls and guides"
        : "Turn on snapping: 100 mm grid, points, walls and guides",
        () -> camera.snap = !camera.snap, camera.snap)),
      new Keyed("display", toolbarButton("Display", IconName.Sliders, "Plan display options",
        () -> state.toggleDisplayMenu(), state.displayMenuOpen, IconName.ChevronDown))
    ];
    final warnings = state.allWarnings();
    if (warnings.length > 0) {
      final count = PlanChecksPopover.count(warnings.length);
      topControls.push(new Keyed("checks", toolbarButton(count, IconName.AlertTriangle, "Building checks: " + count,
        () -> state.toggleChecks(), state.checksOpen)));
    }

    // Contextual second strip — only rendered when the active tool or selection has specific controls.
    final contextControls:Array<Keyed> = [];
    if (state.tool == "Guides") {
      final guides = state.guides;
      contextControls.push(new Keyed("guideMode", new Select<String>([
        for (mode in ["Vertical", "Horizontal", "Remove"]) new SelectOption<String>(mode, mode, mode)
      ], guides.mode, mode -> {
        guides.mode = mode;
        state.reportPreviewError("");
      }, selectStyle(120), accessibilityLabel: "Guide orientation or removal")));
      if (guides.mode != "Remove") {
        contextControls.push(new Keyed("guideLabel", new Text("Offset (mm)")));
        contextControls.push(new Keyed("guideOffset", new TextField(guides.offset, v -> {
          guides.offset = v;
          state.reportPreviewError("");
        }, selectStyle(88), "Signed guide offset in mm or metres")));
      }
      contextControls.push(new Keyed("guideClear", new Button("Clear floor", null, () -> {
        guides.clear(level.id);
        state.reportPreviewError("");
      })));
      contextControls.push(new Keyed("guideDone", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Walls") {
      final walls = state.wallTools;
      contextControls.push(new Keyed("wallOperation", new Select<String>([
        for (mode in WallTools.modes) new SelectOption<String>(mode, mode, mode)
      ], walls.mode, mode -> {
        walls.clear();
        walls.mode = mode;
        state.reportPreviewError("");
      }, selectStyle(116), accessibilityLabel: "Wall operation")));
      if (walls.mode == "Offset") {
        contextControls.push(new Keyed("distanceLabel", new Text("Offset (mm)")));
        contextControls.push(new Keyed("offsetDistance", new TextField(walls.distance, value -> {
          walls.distance = value;
          walls.preview = null;
          state.reportPreviewError("");
        }, selectStyle(88), "Wall centreline distance")));
      }
      contextControls.push(new Keyed("resetWall", new Button("Reset", null, () -> {
        walls.clear();
        state.reportPreviewError("");
      })));
      contextControls.push(new Keyed("finishWall", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Transform") {
      final group = state.groupEdit;
      final count = group.ids.length;
      function changed():Void state.reportPreviewError("");
      contextControls.push(new Keyed("groupCount", new Text(count + " selected")));
      contextControls.push(new Keyed("groupMode", new Select<String>([
        new SelectOption<String>("move", "Move", "move"), new SelectOption<String>("copy", "Copy", "copy"),
        new SelectOption<String>("array", "Array", "array")
      ], group.array ? "array" : group.copy ? "copy" : "move", v -> {
        group.mode(state, v);
        changed();
      },
        selectStyle(90), accessibilityLabel: "Move, copy or array")));
      if (group.array) {
        contextControls.push(new Keyed("arrayLabel", new Text("Total")));
        contextControls.push(new Keyed("arrayCount", new TextField(group.quantity, v -> {
          group.quantity = v;
          changed();
        },
          selectStyle(56), "Total including original")));
        contextControls.push(new Keyed("arrayStep", new Text("Step")));
      }
      if (!group.array) contextControls.push(new Keyed("reflection", new Select<String>([
        new SelectOption<String>("none", "No mirror", "none"), new SelectOption<String>("x", "Mirror left/right", "x"),
        new SelectOption<String>("y", "Mirror up/down", "y")
      ], group.mirror == "" ? "none" : group.mirror, v -> {
        group.mirror = v == "none" ? "" : v;
        changed();
      },
        selectStyle(154), accessibilityLabel: "Mirror about selection centre")));
      if (!group.array) contextControls.push(new Keyed("rotation", new Select<String>([
        for (i in 0...4) new SelectOption<String>('${i}', i == 0 ? "Rotate" : (90 * i) + "°", '${i}')
      ], '${group.turns}', v -> {
        group.turns = Int.parse(v).unwrapOr(0);
        changed();
      },
        selectStyle(94), accessibilityLabel: "Rotate counterclockwise about selection centre")));
      if (!group.array && count > 1) contextControls.push(new Keyed("alignGroup", new Select<String>([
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
      contextControls.push(new Keyed("offsetX", new Text("ΔX")));
      contextControls.push(new Keyed("groupX", new TextField(group.dx, v -> {
        group.resetDistance();
        group.dx = v;
        changed();
      }, selectStyle(84), "X offset in mm", onSubmit: _ -> group.apply(state))));
      contextControls.push(new Keyed("offsetY", new Text("ΔY")));
      contextControls.push(new Keyed("groupY", new TextField(group.dy, v -> {
        group.resetDistance();
        group.dy = v;
        changed();
      }, selectStyle(84), "Y offset in mm", onSubmit: _ -> group.apply(state))));
      contextControls.push(new Keyed("unit", new Text("mm")));
      contextControls.push(new Keyed("resetGroup", new Button("Clear", null, () -> {
        state.groupEdit = new TransformSelection();
        changed();
      })));
      contextControls.push(new Keyed("cancelGroup", new Button("Cancel", null, () -> state.setTool("Select"))));
      contextControls.push(new Keyed("applyGroup",
        new Button("Apply", null, () -> group.apply(state), count > 0, ButtonVariant.Primary)));
    } else if (state.tool == "Select" && session.scene.selectedId.startsWith("hxon:")) {
      final id = ArchitectureGeometry.sourceId(session.scene.selectedId);
      final door = state.plan.door(id);
      if (door != null && door.operation != "sliding" && level.walls.exists(w -> w.openings.exists(o -> o.id == id))) {
        if (door.operation == "single") contextControls.push(new Keyed("hinge", new Button("Flip hinge", null, () -> {
          state.create(archkit.Authoring.flipDoor(state.plan, id, true));
        })));
        contextControls.push(new Keyed("swing", new Button("Flip swing", null, () -> {
          state.create(archkit.Authoring.flipDoor(state.plan, id, false));
        })));
      }
    } else if (state.tool == "Bearing") {
      contextControls.push(new Keyed("bearingMode", new Select<String>([
        new SelectOption<String>("no", "Exclude", "no"),
        new SelectOption<String>("yes", "Include", "yes"),
        new SelectOption<String>("auto", "Reset", "auto")
      ], state.bearingMode, value -> state.bearingMode = value, accessibilityLabel: "Wall support")));
      contextControls.push(new Keyed("legend", new Text("Solid · bearing     Dashed · excluded")));
      contextControls.push(new Keyed("done", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Place") {
      final site = state.plan.building.terrain;
      if (site != null) {
        final pose = site.placement;
        contextControls.push(new Keyed("pose", new Text("Place building · " + pose.degrees + "°")));
        contextControls.push(new Keyed("turn", new Button("Rotate 90°", null, () -> {
          final next = pose.degrees + 90;
          state.create(archkit.Survey.place(state.plan, angle: next > 180 ? next - 360 : next));
        })));
        contextControls.push(new Keyed("resetXY",
          new Button("Reset position", null, () -> state.create(archkit.Survey.place(state.plan, 0, 0, 0)))));
      }
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Terrain"))));
    } else if (state.tool == "Terrain") {
      final site = state.plan.building.terrain;
      final shape = state.addingPlatform ? null : state.activeOutline();
      final ring = state.ringIndex;
      final drain = state.drainEdit;
      final controlData = state.controlData;
      final report = controlData?.check;
      if (controlData != null && report != null) {
        final choices = [for (i in 0...report.samples.length) new SelectOption<String>('${i}',
          report.samples[i].label + " · " + archkit.SurveyCheck.difference(report.samples[i].delta), '${i}')];
        choices.unshift(new SelectOption<String>("-1", "All controls", "-1"));
        contextControls.push(new Keyed("stats", new Text(report.summary())));
        contextControls.push(new Keyed("selectControl", new Select<String>(choices, '${state.controlIndex}', v -> {
          final index = Int.parse(v).unwrapOr(-1);
          if (index < 0) state.showControls(controlData);
          else state.locateControl(index);
        }, selectStyle(182.0), accessibilityLabel: "Locate control")));
        contextControls.push(new Keyed("reviewControls", new Button("Review", null, () -> {
          state.showControls(null);
          state.surveyReview = controlData;
        })));
        contextControls.push(new Keyed("clearControls", new Button("Done", null, () -> state.showControls(null))));
      } else if (drain != null) {
        final count = drain.ids.length;
        final outlets = drain.index < 0;
        contextControls.push(new Keyed("drainTitle",
          new Text((outlets ? "Outlets" : "Channel " + (drain.index + 1)) + " · " + count)));
        if (!outlets) contextControls.push(new Keyed("drainBack",
          new Button("Back", null, () -> state.previewDrainage(drain.back()), count > 0)));
        contextControls.push(new Keyed("drainClear",
          new Button(outlets ? "Clear" : "Restart", null, () -> state.previewDrainage(drain.clear()), count > 0)));
        if (drain.existing) contextControls.push(new Keyed("drainRemove",
          new Button("Remove", null, () -> state.applyDrainage(true))));
        contextControls.push(new Keyed("drainCancel", new Button("Cancel", null, () -> state.beginSurveyPath(-2))));
        contextControls.push(new Keyed("drainApply", new Button("Apply", null, () -> state.applyDrainage(),
          outlets || count >= 2, ButtonVariant.Primary)));
      } else if (shape != null && state.editingEdges) {
        final pick = state.pickedEdge;
        if (pick < 0 || pick >= shape.edges.length) contextControls.push(new Keyed("pickEdge",
          new Text("Click a platform or exclusion edge")));
        else {
          final owner = shape.owners[pick];
          final fallback = state.activeEdge();
          contextControls.push(new Keyed("edgeOwner", new Text(owner == 0 ? "Platform" : "Exclusion " + owner)));
          contextControls.push(new Keyed("edgeScope", new Select<String>([
            new SelectOption<String>("single", "This edge", "single"),
            new SelectOption<String>("all", "Whole ring", "all")
          ], state.wholeRing ? "all" : "single",
            value -> state.wholeRing = value == "all", selectStyle(120.0), accessibilityLabel: "Edge scope")));
          var mixed = false;
          if (state.wholeRing) for (i in 0...shape.edges.length)
            if (shape.owners[i] == owner && shape.treatments[i] != shape.treatments[pick]) mixed = true;
          final modes = [
            new SelectOption<String>("auto", "Default (" + fallback + ")", ""),
            new SelectOption<String>("vertical", "Vertical", "vertical"),
            new SelectOption<String>("batter", "Batter", "batter"),
            new SelectOption<String>("retained", "Retained", "retained")
          ];
          if (mixed) modes.push(new SelectOption<String>("mixed", "Mixed", "mixed", false));
          contextControls.push(new Keyed("edgeMode", new Select<String>(modes, mixed ? "mixed" : shape.treatments[pick],
            value -> {
              state.create(archkit.Survey.setPlatformEdge(state.plan, pick, value, state.wholeRing, state.platformId));
            },
              selectStyle(183.0), accessibilityLabel: "Edge treatment")));
        }
        contextControls.push(new Keyed("finishEdges", new Button("Done", null, () -> state.beginSurveyPath(-2))));
      } else if (site != null && (state.lineIndex != -2 || ring >= 0)) {
        final index = state.lineIndex;
        final count = ring >= 0 ? state.ringDraft.length : state.lineDraft.length;
        final name = state.editingExclusion ? "Survey hole " + (index + 1) : state.editingParcel
          ? "Property line" : ring == 0 ? "Platform" : ring > 0 ? "Exclusion " + ring : index == -1
          ? "Boundary" : "Breakline " + (index + 1);
        if (state.addingPlatform) {
          contextControls.push(new Keyed("padName",
            new TextField(state.platformName, value -> state.platformName = value,
            selectStyle(128.0), "Platform name", placeholder: "Name")));
          contextControls.push(new Keyed("padZLabel", new Text("Z (mm)")));
          contextControls.push(new Keyed("padZ",
            new TextField(state.platformLevel, value -> state.platformLevel = value,
            selectStyle(80.0), "Southwest grade in mm", placeholder: "Z")));
        } else contextControls.push(new Keyed("trace", new Text(name + " · " + count + " points")));
        // Keep the plan at the same height when placing the first property corner.
        if (state.editingParcel || state.editingExclusion || count > 0) {
          contextControls.push(new Keyed("back", new Button("Back", null, () -> {
            if (ring >= 0) state.ringDraft = state.ringDraft.slice(0, count - 1);
            else state.lineDraft = state.lineDraft.slice(0, count - 1);
            state.reportPreviewError("");
          }, count > 0)));
          contextControls.push(new Keyed("restart", new Button("Restart", null, () -> {
            state.ringDraft = [];
            state.lineDraft = [];
            state.reportPreviewError("");
          }, count > 0)));
        }
        if (state.editingParcel && site.boundary.length > 0)
          contextControls.push(new Keyed("copySurvey", new Button("Use survey outline", null, () -> {
            state.ringDraft = archkit.Survey.propertyOutline(site);
            state.reportPreviewError("");
          })));
        if (state.editingExclusion ? index < site.exclusions.length : state.editingParcel ? site.parcel != null
          : !(ring == 0 && state.platformId != "") && (ring >= 0 ? shape != null && ring < shape.rings.length && (ring
          > 0 || shape.rings.length == 1) : index == -1 ? site.boundary.length > 0 : index < site.breaklines.length))
          contextControls.push(new Keyed("removePath", new Button(ring == 0
            && !state.editingParcel ? "Rectangle" : "Remove", null, () -> state.saveSurveyPath(true))));
        contextControls.push(new Keyed("cancelPath", new Button("Cancel", null, () -> state.beginSurveyPath(-2))));
        contextControls.push(new Keyed("applyPath", new Button("Apply", null, () -> state.saveSurveyPath(),
          count >= (state.editingExclusion || index < 0 ? 3 : 2), ButtonVariant.Primary)));
      } else {
        if (site == null) contextControls.push(new Keyed("flat", new Button("New flat site", null, () -> {
          if (state.create(archkit.Survey.flat(state.plan))) state.fit();
        })));
        function chooseSurvey(controls:Bool):Void {
          if (files == null) return;
          final before = state.plan;
          files?.chooseImport(controls ? "Control points · CSV, TXT or XYZ" : "Survey · CSV, TXT, XYZ, DXF or LandXML",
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
                switch archkit.SurveyImport.read(before, FileAccess.readText(path), path, controls) {
                  case Err(problem): state.reportPreviewError(problem);
                  case Ok(imported):
                    imported.refresh();
                    state.surveyReview = imported;
                }
              } catch (e:Exception) state.reportPreviewError("Survey import failed: " + '${e}');
            });
        }
        if (files != null) contextControls.push(new Keyed("import",
          new Button(site == null ? "Import survey" : (state.plan.binding.value.terrain[0].importDXF.length > 0
          || state.plan.binding.value.terrain[0].importLandXML.length > 0) ? "Reimport survey" : "Replace survey", null,
          () -> chooseSurvey(false))));
        if (files != null && site != null)
          contextControls.push(new Keyed("controls", new Button("Check controls", null, () -> chooseSurvey(true))));
        if (site != null) {
          if (state.drainageIssue >= 0 && state.plan.building.drainageIssues[state.drainageIssue].volumes.length > 0)
            contextControls.push(new Keyed("channelSection",
              new Button("Show section", null, state.showChannelSection)));
          final picked = site.points.find(p -> p.id == state.surveyPoint);
          final settings = state.plan.binding.value.terrain[0];
          final targets = [new SelectOption<String>("", "Site", "")];
          if (settings.gradeSite && settings.boundedGrade) for (pad in settings.platform) {
            final id = pad.header.id ?? "";
            targets.push(new SelectOption<String>(id, pad.header.labels[0], id));
          }
          for (point in site.points) targets.push(new SelectOption<String>(point.id, point.label, point.id));
          contextControls.push(new Keyed("surveyTarget", new Select<String>(targets,
            picked == null ? state.platformId : picked.id, id -> {
              state.platformId = settings.platform.exists(p -> p.header.id == id) ? id : "";
              state.surveyPoint = state.platformId == "" ? id : "";
            }, selectStyle(132.0), accessibilityLabel: "Site, platform or survey point")));
          contextControls.push(new Keyed("placeBuilding", new Button("Place building", null, () -> {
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
          for (i in 0...site.breaklines.length) paths.push(new SelectOption<String>('${i}', "Edit breakline " + (i + 1),
            '${i}'));
          if (settings.gradeSite && settings.boundedGrade) {
            paths.push(new SelectOption<String>("platform", "Add platform", "platform"));
            paths.push(new SelectOption<String>("r0", shape == null ? "Draw platform" : "Edit platform", "r0"));
            if (shape != null) {
              paths.push(new SelectOption<String>("edges", "Edge treatments", "edges"));
              paths.push(new SelectOption<String>("add", "Add exclusion", "r" + shape.rings.length));
              for (i in 1...shape.rings.length) paths.push(new SelectOption<String>("r" + i, "Edit exclusion " + i,
                "r" + i));
            }
          }
          contextControls.push(new Keyed("paths", new Select<String>(paths, "points", value -> {
            if (value == "outlets") state.beginDrainage(-1);
            else if (value.startsWith("channel")) state.beginDrainage(Int.parse(value.substr(7)).unwrapOr(0));
            else if (value.startsWith("hole")) state.beginSurveyPath(Int.parse(value.substr(4)).unwrapOr(0), true);
            else if (value == "parcel") state.beginParcel();
            else if (value == "platform") state.beginPlatform();
            else if (value == "edges") {
              state.beginSurveyPath(-2);
              state.editingEdges = true;
            } else if (value.startsWith("r")) state.beginRing(Int.parse(value.substr(1)).unwrapOr(0));
            else state.beginSurveyPath(value == "new" ? site.breaklines.length : (Int.parse(value).unwrapOr(-2)));
          }, selectStyle(147.0), accessibilityLabel: "Edit survey lines")));
          if (state.platformId != "") contextControls.push(new Keyed("deletePad",
            new Button("Remove platform", null, () -> {
              state.create(archkit.Survey.remove(state.plan, state.platformId));
            })));
          else if (picked != null) contextControls.push(new Keyed("deletePoint",
            new Button("Remove point", null, () -> {
              if (state.create(archkit.Survey.remove(state.plan, picked.id))) state.surveyPoint = "";
            })));
          else contextControls.push(new Keyed("deleteSite", new Button("Remove site", null, () -> {
            if (state.create(archkit.Survey.remove(state.plan, site.id))) state.fit();
          })));
        }
        contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
      }
    } else if (state.tool == "Roof") {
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
          for (saved in editor.plan.building.roofs) if (saved.spec.level == levelId) {
            _ = session.scene.select("hxon:" + saved.spec.id);
            break;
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
      contextControls.push(new Keyed("roofType", new Select<String>(forms, form, kind -> {
        if (kind != "") saveRoof(state, kind, ridge);
      }, picker, accessibilityLabel: "Roof form")));
      if (current != null) {
        final roofId = current.spec.id;
        if (form == "mono"
          || form == "gable") contextControls.push(new Keyed("ridge", new Button("Ridge " + ridge.toUpperCase(),
          null, () -> saveRoof(state, form, ridge == "x" ? "y" : "x"),
          accessibilityLabel: "Turn roof ridge, now along " + ridge.toUpperCase())));
        contextControls.push(new Keyed("inspectRoof", new Button("Edit", null, () -> {
          _ = session.scene.select("hxon:" + roofId);
        }, accessibilityLabel: "Edit roof")));
        final picked = ArchitectureGeometry.sourceId(session.scene.selectedId);
        {
          final framed = current.spec.cassettePattern != "";
          final kinds = framed ? ["Skylight", "Chimney"] : ["Skylight", "Chimney", "Vent", "Pipe"];
          if (!framed && form != "flat") kinds.insert(1, "Dormer");
          final choices = [new SelectOption<String>("add", state.roofPlacement == "" ? "+ Opening" : "Cancel", "")];
          for (kind in kinds) choices.push(new SelectOption<String>(kind, kind, kind));
          contextControls.push(new Keyed("placeOpening", new Select<String>(choices, state.roofPlacement,
            kind -> state.roofPlacement = kind, selectStyle(128.0), accessibilityLabel: "Place roof opening")));
        }
        if (current.spec.penetrations.exists(p -> p.id == picked))
          contextControls.push(new Keyed("removePenetration", new Button("Remove opening", null, () -> {
            if (state.create(archkit.RoofEdit.removePenetration(state.plan, picked))) _ =
              session.scene.select("hxon:" + roofId);
          })));
        else if (current.spec.dormers.exists(d -> d.id == picked))
          contextControls.push(new Keyed("removeDormer", new Button("Remove dormer", null, () -> {
            if (state.create(archkit.RoofEdit.removeDormer(state.plan, picked))) _ =
              session.scene.select("hxon:" + roofId);
          })));
        else if (current.spec.skylights.exists(s -> s.id == picked))
          contextControls.push(new Keyed("removeSkylight", new Button("Remove light", null, () -> {
            if (state.create(archkit.RoofEdit.removeSkylight(state.plan, picked))) _ =
              session.scene.select("hxon:" + roofId);
          })));
        else contextControls.push(new Keyed("deleteRoof", new Button("Delete", null, () -> {
          _ = state.create(archkit.RoofEdit.remove(state.plan, roofId));
        }, accessibilityLabel: "Delete roof")));
      }
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Beam") {
      final field = selectStyle(88.0);
      for (item in sizeField("beamWidth", "Beam width in mm or metres", "Width", state.beamWidthInput, field, tokens))
        contextControls.push(item);
      for (item in sizeField("beamDepth", "Beam depth in mm or metres", "Depth", state.beamDepthInput, field, tokens))
        contextControls.push(item);
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Stair") {
      final field = selectStyle(60.0);
      final layouts = ["straight", "l-left", "l-right", "u-left", "u-right"];
      final names = ["Straight", "L left", "L right", "U left", "U right"];
      contextControls.push(new Keyed("layout", new Select<String>([for (i in 0...layouts.length)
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
      contextControls.push(new Keyed("stairStyle", new Select<String>(styles, state.stairStyle,
        value -> state.stairStyle = value, construction, accessibilityLabel: "Stair construction")));
      for (item in sizeField("stairWidth", "Stair width in mm or metres", "Width", state.stairWidthInput, field,
        tokens))
        contextControls.push(item);
      contextControls.push(new Keyed("stairRisers", new TextField(state.stairRisers, value -> state.stairRisers = value,
        field, "Riser count (blank for automatic)", placeholder: "Auto")));
      for (item in sizeField("stairHeadroom", "Headroom in mm or metres", "Clear", state.stairHeadroomInput, field,
        tokens))
        contextControls.push(item);
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Column") {
      final field = selectStyle(76.0);
      final tops = [for (l in state.plan.levels) if (l.elevation >= level.elevation)
        new SelectOption<String>(l.id, "To " + l.label, l.id)];
      contextControls.push(new Keyed("columnTop", new Select<String>(tops, state.topStorey(),
        id -> state.columnTop = id, floors, accessibilityLabel: "Top storey (inclusive)")));
      for (item in sizeField("columnWidth", "Column width in mm or metres", "Width", state.columnWidthInput, field,
        tokens))
        contextControls.push(item);
      for (item in sizeField("columnDepth", "Column depth in mm or metres", "Depth", state.columnDepthInput, field,
        tokens))
        contextControls.push(item);
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Door" || state.tool == "Window") {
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
      contextControls.push(new Keyed("place-" + state.tool, new Select<String>(options, current,
        id -> state.chooseOpening(door, id), selectStyle(230.0), accessibilityLabel: state.tool + " type in mm")));
      contextControls.push(new Keyed("quantityLabel", new Text("Qty")));
      contextControls.push(new Keyed("quantity", new TextField(state.openingQuantity,
        value -> state.openingQuantity = value, selectStyle(46.0), "Opening count, 2 or more for equal spacing",
        placeholder: "1")));
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Promote") {
      contextControls.push(new Keyed("roomName", new TextField(state.roomName, value -> state.roomName = value,
        selectStyle(180.0), "Room name", placeholder: "Room name")));
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Wall") {
      for (item in sizeField("length", "Wall length in mm or metres", "Length mm", state.wallLengthInput,
        selectStyle(100.0), tokens))
        contextControls.push(item);
      final choices = [for (a in state.plan.binding.value.assembly)
        new SelectOption<String>(a.header.id ?? "", a.header.labels[0], a.header.id ?? "")];
      if (choices.length > 0) contextControls.push(new Keyed("assembly", new Select<String>(choices, state.wallAssembly,
        id -> state.wallAssembly = id, picker, accessibilityLabel: "Wall assembly")));
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Room" || state.tool == "Extend") {
      if (state.tool == "Room") for (preset in RoomPresets.ALL) {
        final about = preset.custom() ? "Custom room: draw or type any size"
          : preset.name + " preset: click for " + preset.width + " × " + preset.depth + " mm, or drag any size";
        contextControls.push(new Keyed("preset-" + preset.use, toolbarButton(preset.name, null, about,
          () -> state.chooseRoomPreset(preset), state.roomPreset.use == preset.use)));
      }
      final field = selectStyle(90.0);
      for (item in sizeField("width", "Width in mm or metres", "Width mm", state.roomWidthInput, field, tokens))
        contextControls.push(item);
      for (item in sizeField("depth", "Depth in mm or metres", "Depth mm", state.roomDepthInput, field, tokens))
        contextControls.push(item);
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Polygon") {
      // A level that cannot take a polygon says so above, and has no outline to count or close.
      if (missing(state, state.tool) == null) {
        final corners = state.polygonDraft.length;
        contextControls.push(new Keyed("corners", new Text(corners + (corners == 1 ? " corner" : " corners"))));
        contextControls.push(new Keyed("closePolygon",
          new Button("Close polygon", null, () -> state.closePolygon(), corners >= 3, ButtonVariant.Primary)));
      }
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Partition" || state.tool == "Merge") {
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    } else if (state.tool == "Remove" && state.plan.levels.length > 1) {
      contextControls.push(new Keyed("delete", new Button("Remove level", null, () -> {
        state.create(archkit.Authoring.remove(state.plan, level.id));
      })));
      contextControls.push(new Keyed("finish", new Button("Done", null, () -> state.setTool("Select"))));
    }

    final selectedStair = state.tool == "Select" && session.scene.selectedId.startsWith("hxon:")
      ? state.plan.building.stairs.find(s -> s.spec.id == ArchitectureGeometry.sourceId(session.scene.selectedId))
      : null;

    // The bar fills the pane, so its width does not depend on the labels. The next frame builds the change.
    final measure = new RootModifier().onResolved(bounds -> {
      final wide = bounds.width >= WIDE_PLAN;
      if (wide != state.widePlan) state.widePlan = wide;
    });
    final rows:Array<Keyed> = [
      new Keyed("toolbar", measure.modify(new Row(topControls, drawingBarStyle(tokens)))),
      new Keyed("divider", dividerH(tokens))
    ];
    final planRibbonTabs = planRibbon(state);
    if (!state.simpleMode) for (tab in state.workbenches.collectRibbonTabs(state.workbenchContext(files)))
      planRibbonTabs.push(tab);
    rows.push(new Keyed("plan-ribbon-tabs", planRibbonHeader(state, planRibbonTabs, tokens)));
    if (!state.ribbon.collapsed) {
      rows.push(new Keyed("plan-ribbon-div", dividerH(tokens)));
      rows.push(new Keyed("plan-ribbon-tools", app.editor.RibbonBar.toolStrip(state.ribbon, planRibbonTabs, tokens,
        () -> {})));
    }
    rows.push(new Keyed("plan-ribbon-end", dividerH(tokens)));
    if (state.tool == "Terrain") terrainKey(state, contextControls, tokens, false);
    final reason = missing(state, state.tool);
    if (reason != null) {
      rows.push(new Keyed("tool-note", toolNote(state, reason, tokens)));
      rows.push(new Keyed("tool-note-divider", dividerH(tokens)));
    }
    if (contextControls.length > 0) {
      rows.push(new Keyed("actions", new Row(contextControls, contextBar)));
      rows.push(new Keyed("actions-divider", dividerH(tokens)));
    }
    railingControls(rows, state, selectedStair, picker, contextBar, tokens);

    final layers:Array<StackChild> = [
      new StackChild("drawing", planKeys(state).modify(new SizedBox(new FloorPlanView(state, session.scene),
        LayoutAxis.grow(), LayoutAxis.grow())), 0.0, 0.0, 0, LayoutAxis.grow(), LayoutAxis.grow())
    ];
    if (state.displayMenuOpen) {
      layers.push(new StackChild("display-popover", displayPopover(state, session, level, selectedStair, tokens),
        0.0, 0.0, 2, LayoutAxis.grow(), LayoutAxis.grow(), false));
    }
    if (state.checksOpen && warnings.length > 0) {
      layers.push(new StackChild("checks-popover", PlanChecksPopover.build(state, warnings, tokens),
        0.0, 0.0, 2, LayoutAxis.grow(), LayoutAxis.grow(), false));
    }
    rows.push(new Keyed("canvas", new SizedBox(new Stack(layers), LayoutAxis.grow(), LayoutAxis.grow())));
    return escapeKeys(state).modify(new Column(rows, style));
  }

  static function railingControls(rows:Array<Keyed>, state:ArchitectureSession, selected:Null<bimkit.core.Stair>,
      picker:LayoutStyle, bar:LayoutStyle, tokens:ThemeTokens):Void {
    final railing = selected == null ? null : selected.spec.railing;
    if ((state.tool == "Stair" && state.stairStyle != "solid" && state.stairStyle != "wind")
      || (selected != null && (selected.spec.railHeight > 0 || selected.spec.railing.autoGuard))) {
      final controls:Array<Keyed> = [];
      final stairId = selected == null ? "" : selected.spec.id;
      function menu(field:String, title:String, values:Array<String>, names:Array<String>, current:String,
          change:String->Void):Void {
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

  static function metricCard(label:String, value:String, tokens:ThemeTokens):View {
    var box = new LayoutStyle();
    // Wide enough for a word of the label, so that a wrapping row moves the card down before the word would break.
    box.width = LayoutAxis.grow(76.0);
    box.direction = LayoutDirection.TopToBottom;
    box.childGap = 2.0;
    box.padding = new Insets(8.0, 6.0, 8.0, 6.0);
    box.background = tokens.surfaceRaised;
    box.radius = haxeon.ui.CornerRadii.all(6.0);
    return new Column([
      new Keyed("label",
        new Text(label, null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(11.0)))),
      new Keyed("value", new Text(value, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(13.0))))
    ], box);
  }

  public static function build(session:ProjectDocumentSession, source:Bool, ?openCode:Void->Void,
      ?files:SceneFileDialogs, ?themeTokens:ThemeTokens):View {
    final maybeState = session.architecture;
    if (maybeState == null) return noBuilding();
    final state:ArchitectureSession = maybeState;
    if (source) return codePanel(session, state, themeTokens ?? Theme.light().tokens);
    if (state.openingLibrary.open) return state.openingLibrary.build(state, session.scene);
    if (state.assemblies.open) return state.assemblies.build(state, session.scene);
    final tokens = themeTokens ?? Theme.light().tokens;
    final scene = session.scene;
    final selected = scene.object(scene.selectedId);
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};

    // 38px header bar aligned with the 2D Plan and 3D Viewport toolbars. The title takes the room the buttons leave.
    final title = selected == null ? "Building" : selected.label;
    final headerItems:Array<Keyed> = [
      new Keyed("title", new SizedBox(new haxeon.ui.widgets.text.MiddleEllipsisText(title, false,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.0)),
        TextStyleOverride.foreground(tokens.textPrimary))), LayoutAxis.grow(48.0, 0.0, 1.0, 0.0), LayoutAxis.fit())),
      new Keyed("assemblies", toolbarButton("", IconName.Hierarchy, "Assemblies",
        () -> state.assemblies.show(state.plan, scene.selectedId))),
      new Keyed("types", toolbarButton("", IconName.FolderOpen, "Opening types",
        () -> state.openingLibrary.show(state.plan, scene.selectedId)))
    ];
    if (scene.selectedId.startsWith("hxon:") || state.code.localRoom != "")
      headerItems.push(new Keyed("delete", toolbarButton("", IconName.Trash, "Delete selected element", () -> {
        if (state.tool != "Select") state.setTool("Select");
        state.deleteSelected();
      })));
    // Simple mode leaves out the workbenches, with the controls of one that is on, and Code. All tools shows them again.
    final workbenches = state.simpleMode ? [] : state.workbenches.forDomain(Architecture);
    for (bench in workbenches) {
      final about = bench.descriptor();
      headerItems.push(new Keyed("workbench-" + about.id, toolbarButton(about.title, null,
        about.title + " workbench", () -> bench.setActive(!bench.active()), bench.active())));
    }
    if (openCode != null && !state.simpleMode)
      headerItems.push(new Keyed("code", toolbarButton("", IconName.Terminal, "Open HXON code", openCode)));

    final rows:Array<Keyed> = [
      new Keyed("header", new Row(headerItems, drawingBarStyle(tokens))),
      new Keyed("divider", dividerH(tokens))
    ];

    final context = state.workbenchContext(files);
    for (bench in workbenches) {
      final bars = bench.ribbonControls(context);
      for (i in 0...bars.length) {
        final key = bench.descriptor().id + "-actions-" + i;
        rows.push(new Keyed(key, new Row(bars[i], contextBarStyle(tokens))));
        rows.push(new Keyed(key + "-divider", dividerH(tokens)));
      }
    }

    final bodyWrap = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = new Insets(10.0, 8.0, 10.0, 10.0),
      childGap = 8.0
    };
    final bodyRows:Array<Keyed> = [];

    if (state.message != "" || state.pending) {
      final report = state.message != "" ? state.message : "Checking changes…";
      bodyRows.push(new Keyed("status", new Text(report, null,
        state.message != "" ? tokens.danger : tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.Word))));
    }
    // The draft's error comes first; the refusal of the last action still needs its own line.
    if (state.draftError != "" && state.status != "")
      bodyRows.push(new Keyed("action-status", new Text(state.status, null, tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.Word))));

    // Compact KPI readout strip for building-level measurements instead of disabled text boxes.
    final level = state.plan.levels[state.floorIndex];
    if (selected == null && (level.spaces.length > 0 || level.polygons.length > 0)) {
      var levelUsable = 0.0;
      for (polygon in level.polygons) levelUsable += polygon.usableM2;
      for (room in level.spaces) levelUsable += state.plan.roomMeasure(level, room).areaM2;
      inline function fmtArea(v:Float):String return (Math.round(v * 10.0) / 10.0) + " m²";
      final kpiStyle = new LayoutStyle {
        width = LayoutAxis.grow(),
        direction = LayoutDirection.LeftToRight,
        wrapMode = LayoutWrapMode.Wrap,
        childGap = 6.0,
        rowGap = 6.0
      };
      bodyRows.push(new Keyed("kpi", new Row([
        new Keyed("usable", metricCard(level.label + " usable", fmtArea(levelUsable), tokens)),
        new Keyed("gross", metricCard("Gross", fmtArea(level.areaM2()), tokens)),
        new Keyed("total", metricCard("Building", fmtArea(state.plan.usableAreaM2()), tokens))
      ], kpiStyle)));
    }

    final propStyle = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    bodyRows.push(new Keyed("inspector",
      new PropertyInspector(null, propStyle, sections: ArchitectureInspector.sections(state, scene.selectedId),
      label: "HXON properties", labelWidth: 112)));
    rows.push(new Keyed("body", new Column(bodyRows, bodyWrap)));
    return new Column(rows, style);
  }
}
