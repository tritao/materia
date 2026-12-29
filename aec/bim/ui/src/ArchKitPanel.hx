package materia.bim.ui;

import app.core.editor.viewport.ViewportOverlayCard;
import haxeon.ui.hxon.HxonSchemaInspector;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.SceneSurface;
import materia.building.BuildingWarnings.BuildingWarning;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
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
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import std.collections.ReadonlyArray;
import haxeon.ui.widgets.text.TextField;
import std.Exception;

private typedef PlanBarStyles = {
  final tokens:ThemeTokens;
  final picker:LayoutStyle;
  final floors:LayoutStyle;
  final contextBar:LayoutStyle;
}

class ArchKitPanel {
  /** The plan pane width from which the view, level and labelled level buttons fit on one row. */
  static inline final WIDE_PLAN = 460.0;

  static final DOCUMENT_VIEWS:ReadonlyArray<{final id:String, final label:String}> = [
    {id: "Plan", label: "Plan"},
    {id: "Section", label: "Section"},
    {id: "Elevation", label: "Elevation"},
    {id: "Sheet", label: "Sheet"},
    {id: "Quantities", label: "Quantities"},
    {id: "Verify", label: "Verify"}
  ];

  public static function isDocumentView(tool:String):Bool {
    return tool == "Section" || tool == "Elevation" || tool == "Sheet" || tool == "Quantities" || tool == "Verify";
  }

  static function growStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
  }

  static function flexSpacer():Keyed {
    return Keyed("spacer", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0)));
  }

  static function displayRowStyle():LayoutStyle {
    return LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0
    };
  }

  static function displayRow(key:String, label:String, controlKey:String, control:View,
      tokens:ThemeTokens):Keyed {
    return Keyed(key + "-row", Row([
      Keyed(key + "-label",
        Text(label, null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(12.0)))),
      Keyed(key + "-space", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      Keyed(controlKey, control)
    ], displayRowStyle()));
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
    return RootModifier()
      .on(UiEventKind.PointerDown, _ -> state.closePopovers(), UiEventPhase.Capture)
      .on(UiEventKind.PointerDown, settle, UiEventPhase.Capture)
      .on(UiEventKind.Blur, settle, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, drop, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, remove);
  }

  /** Code undoes its own typing only while that text is unapplied. Otherwise the project's history has the key. */
  static function codeKeys(session:DocumentSessionSurface, state:ArchitectureSession):RootModifier {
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
    return RootModifier()
      .on(UiEventKind.KeyDown, route, UiEventPhase.Capture)
      .on(UiEventKind.KeyRepeat, route, UiEventPhase.Capture);
  }

  static function codePanel(session:DocumentSessionSurface, state:ArchitectureSession, tokens:ThemeTokens):View {
    final rows:Array<Keyed> = [];
    final externalNotice = session.externalChangeNotice;
    if (externalNotice != null) {
      rows.push(Keyed("external-change", Row([Keyed("notice", Text(externalNotice, null, tokens.warning,
        TextStyleOverride.text(haxeon.ui.Length.px(11.0)))),
        Keyed("reload", Button("Reload from disk", null, () -> {
          _ = session.reloadFromDisk();
        }, true, ButtonVariant.Secondary)),
          Keyed("dismiss", Button("Dismiss", null, () -> {
        session.dismissExternalChangeNotice();
      }, true, ButtonVariant.Secondary))], PlanToolbars.contextBarStyle(tokens))));
    }
    if (state.draftError != "" && session.path != null) {
      rows.push(Keyed("save-valid", Row([Keyed("save", Button("Save last valid version", null,
        () -> state.saveLastValid()))], PlanToolbars.contextBarStyle(tokens))));
    }
    rows.push(Keyed("code", HxonCodePanel(session, state)));
    return codeKeys(session, state).modify(Column(rows, growStyle()));
  }

  static function viewSwitcher(state:ArchitectureSession):Keyed {
    final current = isDocumentView(state.tool) ? state.tool : "Plan";
    return Keyed("view-mode", Select<String>([for (v in DOCUMENT_VIEWS)
      SelectOption<String>(v.id, v.label, v.id)], current, choice -> {
        state.closePopovers();
        state.setTool(choice == "Plan" ? "Select" : choice);
      }, PlanToolbars.selectStyle(108.0), accessibilityLabel: "Document view"));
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
    return RootModifier()
      .on(UiEventKind.KeyDown, closeFirst, UiEventPhase.Capture)
      .on(UiEventKind.KeyDown, leave);
  }

  /** Cancels the terrain edit in progress, as Escape in the plan does, or else returns to Select. */
  public static function leaveTool(state:ArchitectureSession):Void {
    if (state.controlData != null) state.showControls(null);
    else if (state.drainEdit != null || state.editingEdges || state.lineIndex != -2 || state.ringIndex >= 0)
      state.beginSurveyPath(-2);
    else state.setTool("Select");
  }

  static function noBuilding():View {
    final actions = LayoutStyle {
      width = LayoutAxis.grow(),
      wrapMode = LayoutWrapMode.Wrap,
      childGap = 6.0,
      rowGap = 6.0
    };
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = Insets(12.0, 12.0, 12.0, 12.0)
    };
    return Column([
      Keyed("help", Text("No building is open. Choose Empty, House or Apartment on the Start page, "
        + "or open an .hxon building.", null, null, TextStyleOverride.paragraph(TextWrap.Word))),
      Keyed("actions", Row([
        Keyed("new", CommandButton("start.show", displayLabel: "Go to Start page")),
        Keyed("open", CommandButton("editor.open", displayLabel: "Open building"))
      ], actions))
    ], style);
  }

  static function displayToggle(key:String, label:String, buttonKey:String, shown:Bool, onToggle:() -> Void,
      tokens:ThemeTokens):Keyed {
    final value = shown ? "Shown" : "Hidden";
    return displayRow(key, label, buttonKey, Button(value, null, onToggle, null, ButtonVariant.Secondary,
      accessibilityLabel: label + ": " + value), tokens);
  }

  static function displayPopover(state:ArchitectureSession,
      session:DocumentSessionSurface,
      level:materia.bim.core.Storey,
      selectedStair:Null<materia.bim.core.Stair>,
      tokens:ThemeTokens):View {
    final headingStyle = TextStyleOverride.text(haxeon.ui.Length.px(11.0), haxeon.ui.Length.px(0.8));
    final rows:Array<Keyed> = [
      displayRow("measure", "Dimensions", "measure-btn",
        Button(state.clearFaces ? "Clear faces" : "Centrelines", null,
        () -> state.clearFaces = !state.clearFaces, null, ButtonVariant.Secondary), tokens)
    ];

    final selectedId = ArchitectureGeometry.sourceId(session.sceneSurface.selectedId);
    final tagOptions = [
      SelectOption<String>("on", "Tags on", "on"),
      SelectOption<String>("off", "Tags off", "off"),
      SelectOption<String>("number", "Renumber floor", "number")
    ];
    if (level.walls.exists(w -> w.openings.exists(o -> o.id == selectedId)) && state.plan.marks.moved(selectedId))
      tagOptions.push(SelectOption<String>("reset", "Reset tag", "reset"));
    rows.push(displayRow("tags", "Opening tags", "tags-select", Select<String>(tagOptions,
      state.showTags ? "on" : "off", choice -> {
        switch choice {
          case "number": state.create(materia.arch.OpeningMarks.renumber(state.plan, level.id));
          case "reset": state.create(materia.arch.OpeningMarks.move(state.plan, selectedId, 0, 0));
          default: state.showTags = choice == "on";
        }
      }, PlanToolbars.selectStyle(118.0), accessibilityLabel: "Opening tags"), tokens));

    rows.push(displayToggle("constraints", "Constraints", "constraints-btn", state.showConstraints,
      () -> state.showConstraints = !state.showConstraints, tokens));

    rows.push(displayRow("dim-unit", "Dimension unit", "dim-unit-select", Select<String>([
      SelectOption<String>("mm", "mm", "mm"),
      SelectOption<String>("cm", "cm", "cm"),
      SelectOption<String>("m", "m", "m")
    ], state.plan.dimensions.unit, unit -> {
      _ = state.create(materia.arch.DimensionFormat.setUnit(state.plan, unit));
    }, PlanToolbars.selectStyle(118.0), accessibilityLabel: "Dimension unit"), tokens));

    rows.push(displayToggle("north-arrow", "North arrow", "north-arrow-btn", state.showNorthArrow,
      () -> state.showNorthArrow = !state.showNorthArrow, tokens));

    rows.push(displayToggle("scale-bar", "Scale bar", "scale-bar-btn", state.showScaleBar,
      () -> state.showScaleBar = !state.showScaleBar, tokens));

    rows.push(displayToggle("elev-markers", "Elevation marks", "elev-markers-btn", state.showElevationMarkers,
      () -> state.showElevationMarkers = !state.showElevationMarkers, tokens));

    rows.push(displayToggle("pinned-dims", "Pinned wall dims", "pinned-dims-btn", state.showPinnedDimensions,
      () -> state.showPinnedDimensions = !state.showPinnedDimensions, tokens));

    rows.push(displayToggle("plan-notes", "Plan notes", "plan-notes-btn", state.showPlanNotes,
      () -> state.showPlanNotes = !state.showPlanNotes, tokens));

    if (state.plan.levels.length > 1) {
      final references = [SelectOption<String>("off", "Off", "")];
      for (l in state.plan.levels) {
        if (l.id != level.id)
          references.push(SelectOption<String>("ref-" + l.id, l.label, l.id));
      }
      rows.push(displayRow("underlay", "Underlay", "underlay-select",
        Select<String>(references, state.referenceId, id -> state.setReference(id),
        PlanToolbars.selectStyle(118.0), accessibilityLabel: "Reference level"), tokens));
    }

    if (state.tool == "Stair" || selectedStair != null) {
      rows.push(displayToggle("stair-inset", "Stair 3D", "stair-inset-btn", state.stairInset,
        () -> state.stairInset = !state.stairInset, tokens));
    }

    final listStyle = LayoutStyle {width = LayoutAxis.grow(), childGap = 8.0};
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit(0.0, 300.0)};
    final card = ViewportOverlayCard.card([
      Keyed("title", Text("PLAN DISPLAY", null, tokens.textSecondary, headingStyle)),
      Keyed("list", ScrollView(Column(rows, listStyle), viewport, label: "Plan display options",
        containScroll: true))
    ], tokens, LayoutAxis.grow(0.0, 236.0, 1.0, 0.0), Insets(10.0, 8.0, 10.0, 10.0), 8.0);
    return ViewportOverlayCard.cornerLayer("plan-display-popover", card, LayoutAlignmentX.End,
      LayoutDistribution.Start);
  }

  static function sheetPlanView(state:ArchitectureSession, tokens:ThemeTokens, picker:LayoutStyle):View {
    final sheets = state.sheets;
    final current = sheets.current(state.plan);
    final topControls:Array<Keyed> = [
      viewSwitcher(state),
      Keyed("div-1", PlanToolbars.dividerV(tokens)),
      Keyed("newSheet",
        PlanToolbars.toolbarButton("New", IconName.Plus, "New drawing sheet", () -> sheets.add(state, false)))
    ];
    if (current == null) {
      return Column([
        Keyed("toolbar", Row(topControls, PlanToolbars.drawingBarStyle(tokens))),
        Keyed("divider", PlanToolbars.dividerH(tokens)),
        Keyed("help", Text("Choose New to create a sheet."))
      ], growStyle());
    }
    final id = current.header.id ?? "";
    final list = [for (s in state.plan.binding.value.sheet)
      SelectOption<String>(s.header.id ?? "", s.number, s.header.id ?? "")];
    // A select keeps the user's choice, so a refused change mounts a new one that names the sheet still shown.
    topControls.push(Keyed("sheets-" + sheets.refusals, Select<String>(list, id, key -> {
      _ = sheets.show(state, key);
    }, picker, accessibilityLabel: "Drawing sheet")));
    topControls.push(flexSpacer());
    topControls.push(Keyed("fitSheet", PlanToolbars.toolbarButton("Fit", IconName.Inspect, "Fit sheet to view",
      () -> state.sheetCamera.fit())));
    return Column([
      Keyed("toolbar", Row(topControls, PlanToolbars.drawingBarStyle(tokens))),
      Keyed("divider", PlanToolbars.dividerH(tokens)),
      Keyed("sheet-" + id, SheetView(state, id))
    ], growStyle());
  }

  static function elevationPlanView(state:ArchitectureSession, session:DocumentSessionSurface, tokens:ThemeTokens,
      floors:LayoutStyle, contextBar:LayoutStyle):View {
    final view = state.elevation;
    final sides:Array<materia.bim.core.Boundary.Face> = [South, East, North, West];
    final topControls:Array<Keyed> = [
      viewSwitcher(state),
      Keyed("div-1", PlanToolbars.dividerV(tokens)),
      Keyed("side", Select<materia.bim.core.Boundary.Face>([for (side in sides)
        SelectOption<materia.bim.core.Boundary.Face>(materia.arch.NamedElevation.title(side),
        materia.arch.NamedElevation.title(side), side)], view.side, side -> view.orient(side),
        PlanToolbars.selectStyle(96.0), accessibilityLabel: "View from")),
      flexSpacer(),
      Keyed("fitElevation",
        PlanToolbars.toolbarButton("Fit", IconName.Inspect, "Fit elevation", () -> view.camera.fit())),
      Keyed("viewGrid",
        PlanToolbars.toolbarButton("", IconName.Grid, view.camera.grid ? "Hide grid" : "Show grid",
        () -> view.camera.grid = !view.camera.grid, view.camera.grid))
    ];
    final choices = [SelectOption<String>("new", "New elevation", "")];
    for (v in materia.arch.NamedElevation.list(state.plan))
      choices.push(SelectOption<String>("view-" + v.id, v.name, v.id));
    final library:Array<Keyed> = [
      Keyed("elevations", Select<String>(choices, view.active ?? "",
        id -> view.open(materia.arch.NamedElevation.find(state.plan, id)), floors,
        accessibilityLabel: "Saved elevations")),
      Keyed("elevationName", TextField(view.name, value -> view.name = value,
        floors, "Elevation name", placeholder: "Elevation name")),
      Keyed("saveElevation", Button(view.active == null ? "Save" : "Update", null, () -> view.save(state),
        accessibilityLabel: view.active == null ? "Save elevation" : "Update elevation"))
    ];
    if (view.active != null) {
      library.push(Keyed("removeElevation", Button("Delete", null, () -> view.remove(state),
        accessibilityLabel: "Delete elevation")));
    }
    return Column([
      Keyed("toolbar", Row(topControls, PlanToolbars.drawingBarStyle(tokens))),
      Keyed("divider", PlanToolbars.dividerH(tokens)),
      Keyed("library", Row(library, contextBar)),
      Keyed("divider-2", PlanToolbars.dividerH(tokens)),
      Keyed("elevationView", OrthographicView(state, session.sceneSurface))
    ], growStyle());
  }

  static function sectionPlanView(state:ArchitectureSession, session:DocumentSessionSurface, tokens:ThemeTokens,
      picker:LayoutStyle, floors:LayoutStyle, contextBar:LayoutStyle):View {
    final cut = state.section;
    final topControls = sectionTopControls(state, cut, tokens);
    final library = sectionLibraryControls(state, cut, tokens, picker, floors);
    return Column([
      Keyed("toolbar", Row(topControls, PlanToolbars.drawingBarStyle(tokens))),
      Keyed("divider", PlanToolbars.dividerH(tokens)),
      Keyed("library", Row(library, contextBar)),
      Keyed("divider-2", PlanToolbars.dividerH(tokens)),
      cut.picking ? Keyed("drawing", FloorPlanView(state, session.sceneSurface))
        : Keyed("sectionView", OrthographicView(state, session.sceneSurface))
    ], growStyle());
  }

  static function sectionTopControls(state:ArchitectureSession, cut:SectionSettings,
      tokens:ThemeTokens):Array<Keyed> {
    final topControls:Array<Keyed> = [
      viewSwitcher(state),
      Keyed("div-1", PlanToolbars.dividerV(tokens)),
      Keyed("axis",
        PlanToolbars.toolbarButton(cut.alongX ? "X–Z" : "Y–Z", null, "Switch section axis", () -> cut.turn())),
      Keyed("offset", TextField(cut.input, text -> cut.input = text, PlanToolbars.selectStyle(82.0),
        cut.alongX ? "Y offset in mm" : "X offset in mm", placeholder: "Offset")),
      Keyed("show", PlanToolbars.toolbarButton("Show", null, "Apply section offset", () -> cut.apply())),
      Keyed("pick",
        PlanToolbars.toolbarButton("Pick", IconName.Inspect, "Pick section cut on plan", () -> cut.picking = true,
        cut.picking)),
      flexSpacer()
    ];
    if (!cut.picking) {
      topControls.push(Keyed("previous", PlanToolbars.toolbarButton("−100", null, "Step section −100 mm",
        () -> cut.show(cut.offset - 100))));
      topControls.push(Keyed("next", PlanToolbars.toolbarButton("+100", null, "Step section +100 mm",
        () -> cut.show(cut.offset + 100))));
      topControls.push(Keyed("fitCut", PlanToolbars.toolbarButton("Fit", IconName.Inspect, "Fit section",
        () -> cut.camera.fit())));
      topControls.push(Keyed("cutGrid", PlanToolbars.toolbarButton("", IconName.Grid,
        cut.camera.grid ? "Hide grid" : "Show grid", () -> cut.camera.grid = !cut.camera.grid, cut.camera.grid)));
    } else {
      topControls.push(Keyed("fit",
        PlanToolbars.toolbarButton("Fit", IconName.Inspect, "Fit plan", () -> state.fit())));
    }
    return topControls;
  }

  static function sectionLibraryControls(state:ArchitectureSession, cut:SectionSettings, tokens:ThemeTokens,
      picker:LayoutStyle, floors:LayoutStyle):Array<Keyed> {
    final choices = [SelectOption<String>("new", "New section", "")];
    for (s in materia.arch.NamedSection.list(state.plan))
      choices.push(SelectOption<String>("cut-" + s.id, s.name, s.id));
    final library:Array<Keyed> = [Keyed("sections", Select<String>(choices, cut.active ?? "", id -> {
      final saved = materia.arch.NamedSection.find(state.plan, id);
      if (saved == null) cut.detach();
      else cut.open(saved);
    }, picker, accessibilityLabel: "Saved sections"))];
    if (!cut.picking) {
      library.push(Keyed("sectionName", TextField(cut.name, value -> cut.name = value,
        floors, "Section name", placeholder: "Section name")));
      library.push(Keyed("saveSection", Button(cut.active == null ? "Save" : "Update", null,
        () -> cut.save(state), accessibilityLabel: cut.active == null ? "Save section" : "Update section")));
      if (cut.active != null) {
        library.push(Keyed("removeSection", Button("Delete", null, () -> cut.remove(state),
          accessibilityLabel: "Delete section")));
      }
      PlanToolbars.terrainKey(state, library, tokens, true);
    }
    return library;
  }

  static function floorPlanTopControls(state:ArchitectureSession, level:materia.bim.core.Storey,
      warnings:Array<BuildingWarning>, tokens:ThemeTokens, floors:LayoutStyle):Array<Keyed> {
    final camera = state.camera;
    final choicesByLevel = [for (l in state.plan.levels)
      SelectOption<String>(l.id, l.label + " · " + (l.elevation / 1000) + " m", l.id)];
    final topControls:Array<Keyed> = [
      viewSwitcher(state),
      Keyed("div-1", PlanToolbars.dividerV(tokens)),
      Keyed("level", Select<String>(choicesByLevel, level.id, id -> state.selectFloor(id), floors,
        accessibilityLabel: "Active level")),
      Keyed("add-level", PlanToolbars.toolbarButton(state.widePlan ? "Add level" : "", IconName.Plus, "Add level",
        () -> state.addStorey(false))),
      Keyed("dup-level",
        PlanToolbars.toolbarButton(state.widePlan ? "Duplicate" : "", IconName.Copy, "Duplicate level",
        () -> state.addStorey(true))),
      flexSpacer(),
      Keyed("fit", PlanToolbars.toolbarButton("Fit", IconName.Inspect, "Fit plan to view", () -> state.fit())),
      Keyed("grid", PlanToolbars.toolbarButton("", IconName.Grid, camera.grid ? "Hide grid" : "Show grid",
        () -> camera.grid = !camera.grid, camera.grid)),
      Keyed("snap", PlanToolbars.toolbarButton("", IconName.Magnet, camera.snap
        ? "Turn off all snapping: 100 mm grid, points, walls and guides"
        : "Turn on snapping: 100 mm grid, points, walls and guides",
        () -> camera.snap = !camera.snap, camera.snap)),
      Keyed("display", PlanToolbars.toolbarButton("Display", IconName.Sliders, "Plan display options",
        () -> state.toggleDisplayMenu(), state.displayMenuOpen, IconName.ChevronDown))
    ];
    if (warnings.length > 0) {
      final count = PlanChecksPopover.count(warnings.length);
      topControls.push(Keyed("checks",
        PlanToolbars.toolbarButton(count, IconName.AlertTriangle, "Building checks: " + count,
        () -> state.toggleChecks(), state.checksOpen)));
    }
    return topControls;
  }

  static function floorPlanView(state:ArchitectureSession, session:DocumentSessionSurface,
      files:Null<SceneFileDialogs>, level:materia.bim.core.Storey, styles:PlanBarStyles):View {
    final tokens = styles.tokens;
    final picker = styles.picker;
    final floors = styles.floors;
    final contextBar = styles.contextBar;
    final warnings = state.allWarnings();
    final topControls = floorPlanTopControls(state, level, warnings, tokens, floors);
    final contextControls = PlanToolbars.contextControls(state, session, level, files, tokens);
    final selectedStair = state.tool == "Select" && session.sceneSurface.selectedId.startsWith("hxon:")
      ? state.plan.building.stairs.find(s -> s.spec.id
      == ArchitectureGeometry.sourceId(session.sceneSurface.selectedId))
      : null;

    // The bar fills the pane, so its width does not depend on the labels. The next frame builds the change.
    final measure = RootModifier().onResolved(bounds -> {
      final wide = bounds.width >= WIDE_PLAN;
      if (wide != state.widePlan) state.widePlan = wide;
    });
    final rows:Array<Keyed> = [
      Keyed("toolbar", measure.modify(Row(topControls, PlanToolbars.drawingBarStyle(tokens)))),
      Keyed("divider", PlanToolbars.dividerH(tokens))
    ];
    final planRibbonTabs = PlanToolbars.planRibbon(state);
    if (!state.simpleMode) {
      for (tab in state.workbenches.collectRibbonTabs(state.workbenchContext(files)))
        planRibbonTabs.push(tab);
    }
    rows.push(Keyed("plan-ribbon-tabs", PlanToolbars.planRibbonHeader(state, planRibbonTabs, tokens)));
    if (!state.ribbon.collapsed) {
      rows.push(Keyed("plan-ribbon-div", PlanToolbars.dividerH(tokens)));
      rows.push(Keyed("plan-ribbon-tools",
        app.core.editor.chrome.RibbonBar.toolStrip(state.ribbon, planRibbonTabs, tokens,
        () -> {})));
    }
    rows.push(Keyed("plan-ribbon-end", PlanToolbars.dividerH(tokens)));
    if (state.tool == "Terrain") PlanToolbars.terrainKey(state, contextControls, tokens, false);
    final reason = PlanToolbars.missing(state, state.tool);
    if (reason != null) {
      rows.push(Keyed("tool-note", PlanToolbars.toolNote(state, reason, tokens)));
      rows.push(Keyed("tool-note-divider", PlanToolbars.dividerH(tokens)));
    }
    if (contextControls.length > 0) {
      rows.push(Keyed("actions", Row(contextControls, contextBar)));
      rows.push(Keyed("actions-divider", PlanToolbars.dividerH(tokens)));
    }
    PlanToolbars.railingControls(rows, state, selectedStair, picker, contextBar, tokens);

    final layers:Array<StackChild> = [
      StackChild("drawing", planKeys(state).modify(SizedBox(FloorPlanView(state, session.sceneSurface),
        LayoutAxis.grow(), LayoutAxis.grow())), 0.0, 0.0, 0, LayoutAxis.grow(), LayoutAxis.grow())
    ];
    if (state.displayMenuOpen) {
      layers.push(StackChild("display-popover", displayPopover(state, session, level, selectedStair, tokens),
        0.0, 0.0, 2, LayoutAxis.grow(), LayoutAxis.grow(), false));
    }
    if (state.checksOpen && warnings.length > 0) {
      layers.push(StackChild("checks-popover", PlanChecksPopover.build(state, warnings, tokens),
        0.0, 0.0, 2, LayoutAxis.grow(), LayoutAxis.grow(), false));
    }
    rows.push(Keyed("canvas", SizedBox(Stack(layers), LayoutAxis.grow(), LayoutAxis.grow())));
    return escapeKeys(state).modify(Column(rows, growStyle()));
  }

  public static function plan(session:DocumentSessionSurface, ?files:SceneFileDialogs, ?themeTokens:ThemeTokens,
      ?commands:CommandRegistry):View {
    final owner = session.documentOwner;
    if (!(owner is ArchitectureSession)) return noBuilding();
    final state:ArchitectureSession = owner;
    final tokens = themeTokens ?? Theme.light().tokens;
    if (state.tool == "Quantities") {
      return Column([
        Keyed("toolbar", Row([viewSwitcher(state)], PlanToolbars.drawingBarStyle(tokens))),
        Keyed("divider", PlanToolbars.dividerH(tokens)),
        Keyed("quantities", SizedBox(state.quantities.build(state, session.sceneSurface, files, commands),
          LayoutAxis.grow(), LayoutAxis.grow()))
      ], growStyle());
    }
    if (state.tool == "Verify") {
      return Column([
        Keyed("toolbar", Row([viewSwitcher(state)], PlanToolbars.drawingBarStyle(tokens))),
        Keyed("divider", PlanToolbars.dividerH(tokens)),
        Keyed("verify", SizedBox(BuildingPanel.build(state.buildingState, state, tokens,
          session.path), LayoutAxis.grow(), LayoutAxis.grow()))
      ], growStyle());
    }
    final review = state.surveyReview;
    if (review != null && state.tool == "Terrain") return SurveyReviewPanel.build(state, review, tokens, growStyle());
    final level = state.plan.levels[state.floorIndex];
    final picker = PlanToolbars.selectStyle(112.0);
    final floors = PlanToolbars.selectStyle(128.0);
    final contextBar = PlanToolbars.contextBarStyle(tokens);
    if (state.tool == "Sheet") return sheetPlanView(state, tokens, picker);
    if (state.tool == "Elevation") return elevationPlanView(state, session, tokens, floors, contextBar);
    if (state.tool == "Section") return sectionPlanView(state, session, tokens, picker, floors, contextBar);
    return floorPlanView(state, session, files, level, {
      tokens: tokens,
      picker: picker,
      floors: floors,
      contextBar: contextBar
    });
  }

  /** A small raised card that shows one measurement under its label. */
  public static function metricCard(label:String, value:String, tokens:ThemeTokens):View {
    final box = LayoutStyle {
    // Wide enough for a word of the label, so that a wrapping row moves the card down before the word would break.
    width = LayoutAxis.grow(76.0),
      direction = LayoutDirection.TopToBottom,
      childGap = 2.0,
      padding = Insets(8.0, 6.0, 8.0, 6.0),
      background = tokens.surfaceRaised,
      radius = haxeon.ui.CornerRadii.all(6.0)};
    return Column([
      Keyed("label",
        Text(label, null, tokens.textSecondary, TextStyleOverride.text(haxeon.ui.Length.px(11.0)))),
      Keyed("value", Text(value, null, tokens.textPrimary, TextStyleOverride.text(haxeon.ui.Length.px(13.0))))
    ], box);
  }

  static function inspectorHeader(state:ArchitectureSession, scene:SceneSurface, title:String,
      workbenches:Array<app.core.workbench.Workbench>, openCode:Null<() -> Void>, tokens:ThemeTokens):Keyed {
    final headerItems:Array<Keyed> = [
      Keyed("title", SizedBox(haxeon.ui.widgets.text.MiddleEllipsisText(title, false,
        TextStyleOverride.combine(TextStyleOverride.text(haxeon.ui.Length.px(12.0)),
        TextStyleOverride.foreground(tokens.textPrimary))), LayoutAxis.grow(48.0, 0.0, 1.0, 0.0), LayoutAxis.fit())),
      Keyed("assemblies", PlanToolbars.toolbarButton("", IconName.Hierarchy, "Assemblies",
        () -> state.assemblies.show(state.plan, scene.selectedId))),
      Keyed("types", PlanToolbars.toolbarButton("", IconName.FolderOpen, "Opening types",
        () -> state.openingLibrary.show(state.plan, scene.selectedId)))
    ];
    if (scene.selectedId.startsWith("hxon:") || state.localRoom != "") {
      headerItems.push(Keyed("delete",
        PlanToolbars.toolbarButton("", IconName.Trash, "Delete selected element", () -> {
          if (state.tool != "Select") state.setTool("Select");
          state.deleteSelected();
        })));
    }
    for (bench in workbenches) {
      final about = bench.descriptor();
      headerItems.push(Keyed("workbench-" + about.id, PlanToolbars.toolbarButton(about.title, null,
        about.title + " workbench", () -> bench.setActive(!bench.active()), bench.active())));
    }
    if (openCode != null && !state.simpleMode) {
      headerItems.push(Keyed("code",
        PlanToolbars.toolbarButton("", IconName.Terminal, "Open HXON code", openCode)));
    }
    return Keyed("header", Row(headerItems, PlanToolbars.drawingBarStyle(tokens)));
  }

  static function buildingKpiRow(state:ArchitectureSession, level:materia.bim.core.Storey, tokens:ThemeTokens):Keyed {
    var levelUsable = 0.0;
    for (polygon in level.polygons) levelUsable += polygon.usableM2;
    for (room in level.spaces) levelUsable += state.plan.roomMeasure(level, room).areaM2;
    function fmtArea(v:Float):String return (v.roundTo(1)) + " m²";
    final kpiStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      wrapMode = LayoutWrapMode.Wrap,
      childGap = 6.0,
      rowGap = 6.0
    };
    return Keyed("kpi", Row([
      Keyed("usable", metricCard(level.label + " usable", fmtArea(levelUsable), tokens)),
      Keyed("gross", metricCard("Gross", fmtArea(level.areaM2()), tokens)),
      Keyed("total", metricCard("Building", fmtArea(state.plan.usableAreaM2()), tokens))
    ], kpiStyle));
  }

  public static function build(session:DocumentSessionSurface, source:Bool, ?openCode:() -> Void,
      ?files:SceneFileDialogs, ?themeTokens:ThemeTokens):View {
    final owner = session.documentOwner;
    if (!(owner is ArchitectureSession)) return noBuilding();
    final state:ArchitectureSession = owner;
    if (source) return codePanel(session, state, themeTokens ?? Theme.light().tokens);
    if (state.openingLibrary.open) return state.openingLibrary.build(state, session.sceneSurface);
    if (state.assemblies.open) return state.assemblies.build(state, session.sceneSurface);
    final tokens = themeTokens ?? Theme.light().tokens;
    final scene = session.sceneSurface;
    final selected = scene.sceneObject(scene.selectedId);
    final title = selected == null ? "Building" : selected.label;
    final workbenches = state.simpleMode ? []
      : state.workbenches.forDomain(Architecture).filter(bench -> bench.descriptor().id != "bim");

    final rows:Array<Keyed> = [
      inspectorHeader(state, scene, title, workbenches, openCode, tokens),
      Keyed("divider", PlanToolbars.dividerH(tokens))
    ];

    final context = state.workbenchContext(files);
    for (bench in workbenches) {
      final bars = bench.ribbonControls(context);
      for (i in 0...bars.length) {
        final key = bench.descriptor().id + "-actions-" + i;
        rows.push(Keyed(key, Row(bars[i], PlanToolbars.contextBarStyle(tokens))));
        rows.push(Keyed(key + "-divider", PlanToolbars.dividerH(tokens)));
      }
    }

    final bodyWrap = LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = Insets(10.0, 8.0, 10.0, 10.0),
      childGap = 8.0
    };
    final bodyRows:Array<Keyed> = [];

    if (state.message != "" || state.pending) {
      final report = state.message != "" ? state.message : "Checking changes…";
      bodyRows.push(Keyed("status", Text(report, null,
        state.message != "" ? tokens.danger : tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.Word))));
    }
    if (state.draftError != "" && state.status != "") {
      bodyRows.push(Keyed("action-status", Text(state.status, null, tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.Word))));
    }

    final level = state.plan.levels[state.floorIndex];
    if (selected == null && (level.spaces.length > 0 || level.polygons.length > 0))
      bodyRows.push(buildingKpiRow(state, level, tokens));

    final sourceLink = ArchitectureInspector.sourceLinkView(state, scene.selectedId, tokens, openCode);
    if (sourceLink != null) bodyRows.push(Keyed("source-link", sourceLink));

    bodyRows.push(Keyed("inspector",
      HxonSchemaInspector.render(sections: ArchitectureInspector.sections(state, scene.selectedId),
      options: {label: "HXON properties", labelWidth: 112.0})));
    rows.push(Keyed("body", Column(bodyRows, bodyWrap)));
    return Column(rows, growStyle());
  }
}
