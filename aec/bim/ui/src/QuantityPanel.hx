package materia.bim.ui;

import app.core.ui.StudioPanel;
import app.core.project.BackgroundExport;
import app.core.project.SceneFileDialogs;
import app.core.ui.SceneSurface;
import materia.arch.OpeningSchedule;
import materia.arch.OpeningSchedule.OpeningQuery;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.QuantityState;
import materia.arch.RoomSchedule;
import materia.arch.RoomSchedule.RoomLine;
import materia.arch.RoomSchedule.RoomQuery;
import materia.arch.Schedules;
import materia.bim.core.QuantitySchedule.QuantityOption;
import materia.bim.core.QuantitySchedule.QuantityRow;
import materia.bim.core.QuantitySchedule.QuantitySummary;
import materia.bim.ui.BimCapabilities.CabinetUiContributor;
import materia.building.BuildingCostState;
import materia.project.FileAccess;
import std.Exception;
import std.fs.Path;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

private typedef ScheduleHeaderState = {
  final activeId:String;
  final named:Null<materia.arch.BuildingSheetInput.ScheduleInput>;
  final cuts:Null<OpeningSchedule>;
  final pending:Bool;
}

private typedef RoomsSectionSpec = {
  final rooms:RoomSchedule;
  final checks:materia.arch.RoomNumbering;
  final columns:Null<Array<String>>;
  final pending:Bool;
}

class QuantityPanel {
  final state = QuantityState();
  final costs = BuildingCostState();
  /** The mode of the cabinet list. It cannot be saved as a schedule, so it has no filters or name. */
  static inline final CABINETS = "cabinets";
  /** Optional desktop command ID that previews & verifies nested cabinetry CNC sheets in 3D. */
  static inline final PREVIEW_MILLWORK_CNC = "aec.preview-millwork-cnc";
  /** Starts the key of a layer that has no library material. */
  static inline final LAYER = "layer:";

  public function new() {}

  public function close(scene:SceneSurface):Void {
    state.close();
    highlight(scene);
  }

  public function refresh(plan:Plan, scene:SceneSurface):Void {
    state.refresh(plan);
    costs.refresh(plan);
    highlight(scene);
  }

  function highlight(scene:SceneSurface):Void {
    if (state.openingId != "") {
      scene.highlightObjects(["hxon:" + state.openingId]);
      return;
    }
    if (state.roomId != "") {
      scene.highlightObjects(state.roomElements());
      return;
    }
    final row = state.selected;
    scene.highlightObjects(row == null ? null : state.materialElements(row));
  }

  function commit(editor:ArchitectureSession, scene:SceneSurface, change:Result<Plan, String>, inserted:Bool):Void {
    final before = editor.plan;
    if (!editor.create(change)) {
      state.status = editor.message;
      return;
    }
    if (inserted) {
      for (item in editor.plan.binding.value.schedule) {
        final id = item.header.id ?? "";
        if (before.binding.document.byId(id) == null) {
          state.choose(editor.plan, id);
          break;
        }
      }
    } else {
      state.choose(editor.plan, state.active);
    }
    highlight(scene);
  }

  /** Writes the schedule the panel shows. The editor stays usable while a worker does it. */
  function exportCsv(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    if (files == null || editor.sheets.exporting) return;
    final dialogs = files;
    final plan = editor.plan;
    final openings = state.openings;
    final rooms = state.rooms;
    final materials = state.summary;
    final cabinets = state.mode == CABINETS;
    final named = Schedules.find(plan, state.active);
    final columns = if (named == null)(if (rooms != null) state.roomColumns() else null) else Schedules.columns(named);
    final filename = if (cabinets) "Cabinet cut list.csv" else if (openings != null)
      (if (openings.query.type == "doors") "Doors.csv" else "Windows.csv") else if (rooms == null) "Quantities.csv"
      else if (state.roomFinishes) "Room finishes.csv" else "Rooms.csv";
    dialogs.chooseExport("Export schedule", filename, (path, error) -> {
      if (editor.sheets.exporting) return;
      if (error != null) state.status = error;
      else if (path != null) {
        if (editor.plan != plan || openings != state.openings || rooms != state.rooms || materials != state.summary
          || editor.draft != editor.accepted) {
          state.status = "Schedule changed. Export again.";
          return;
        }
        state.status = "";
        final source = editor.accepted;
        final extensions = plan.extensions;
        final cabinetry = BimCapabilities.cabinets(editor.workbenches);
        editor.sheets.export(dialogs, "Exporting schedule…", () -> cabinets
          ? saveCabinets(cabinetry, source, extensions, path) : saveSchedule(openings, rooms, materials, columns, path),
          result -> state.status = switch result {
            case Ok(): BackgroundExport.saved(path, editor.plan != plan);
            case Err(reason): reason;
          });
      }
    });
  }

  /** Runs on the worker. The cut list reads the building itself, so the worker loads its own from the source. */
  static function saveCabinets(cabinetry:Null<CabinetUiContributor>, source:String,
      extensions:Array<materia.arch.BuildingExtension>, path:String):Result<Void, String> {
    if (cabinetry == null) return Err("Cabinet schedules need the cabinetry workbench");
    final plan = ArchitectureDocumentOps.loadPlan(source, null, extensions)?;
    return QuantityExport.save(path, cabinetry.cutList(plan.building));
  }

  /** Runs on the worker. A schedule holds its rows and no plan, and a changed query makes a new one. */
  static function saveSchedule(openings:Null<OpeningSchedule>, rooms:Null<RoomSchedule>,
      materials:Null<QuantitySummary>, columns:Null<Array<String>>, path:String):Result<Void, String> {
    if (openings != null)
      return QuantityExport.save(path, openings.csv(OpeningSchedule.displayColumns(openings.query, columns)));
    if (rooms != null) return QuantityExport.save(path, rooms.csv(columns ?? RoomSchedule.columns()));
    return materials == null ? Err("Schedule unavailable") : QuantityExport.write(materials, path, columns);
  }

  /** The cost comparison prices one study with its own supplier rates, so other buildings do not offer it. */
  static function isCostStudy(plan:Plan):Bool {
    final name = plan.label.toLowerCase();
    return ["pataias", "casa pátio", "casa patio"].exists(study -> name.contains(study));
  }

  /**
   * What each material is called, by its key. A layer without a library material takes the name of its assembly too,
   * since most assemblies have a "Core". No two materials share a name.
   */
  static function materialNames(plan:Plan, materials:Array<QuantityOption>):Map<String, String> {
    final names:Map<String, String> = [];
    final used:Map<String, Bool> = [];
    for (item in materials) {
      var name = item.label;
      if (item.id.startsWith(LAYER)) {
        final owner = layerOwner(plan, item.id.removePrefix(LAYER));
        if (owner != "" && owner != name) name += " · " + owner;
      }
      final base = name;
      var copy = 2;
      while (used.exists(name)) name = base + " · " + copy++;
      used.set(name, true);
      names.set(item.id, name);
    }
    return names;
  }

  /** The assembly that lists the layer, or the element a generated layer such as a roof's fascia is named after. */
  static function layerOwner(plan:Plan, id:String):String {
    for (assembly in plan.binding.value.assembly) {
      if (assembly.layer.exists(layer -> layer.header.id == id)) return assembly.header.labels[0];
    }
    var end = id.endIndex();
    final start = id.startIndex();
    while (start.isBefore(end)) {
      end = id.indexBefore(end);
      if (!start.isBefore(end)) break;
      final mark = id.codePointAt(end);
      if (mark != "/".code && mark != "-".code && mark != ":".code) continue;
      final block = plan.binding.document.byId(id.slice(start, end));
      if (block != null && block.labels.length > 0) return block.labels[0];
    }
    return "";
  }

  static function hasCabinets(plan:Plan):Bool
    return plan.building.storeys.exists(storey -> storey.walls.exists(wall -> wall.hasCabinets()));

  static function counted(count:Int, thing:String):String return count + " " + thing + (count == 1 ? "" : "s");

  /** The runs of base cabinets, and the panels to cut for all of them. */
  static function cabinetRows(editor:ArchitectureSession, scene:SceneSurface, rows:Array<Keyed>,
      text:(String, String) -> Void):Void {
    final cabinetry = BimCapabilities.cabinets(editor.workbenches);
    if (cabinetry == null) {
      text("empty", "Cabinet schedules need the cabinetry workbench.");
      return;
    }
    final sizes:Array<PanelCount> = [];
    final boards:Array<BoardArea> = [];
    final runs:Array<Keyed> = [];
    var cabinets = 0;
    var panels = 0;
    for (storey in editor.plan.building.storeys) {
      for (wall in storey.walls) {
        for (run in wall.allCabinetRuns()) {
          final parts = cabinetry.cutPanels(storey, wall, run);
          final slotCount = run.slotCount();
          cabinets += slotCount;
          panels += parts.length;
          final name = if (run.label != "") run.label else if (run.isWallRun()) "Wall run" else "Base run";
          runs.push(Keyed("run:" + run.id, rowButton(name + "  #" + run.id + "  ·  " + storey.label + "  ·  "
            + counted(slotCount, "cabinet") + "  ·  " + counted(parts.length, "panel"), () -> {
              editor.setTool("Select");
              editor.selectFloor(storey.id);
              _ = scene.select("hxon:" + wall.id);
            })));
          for (part in parts) {
            final names = part.label.split(" / ");
            final label = names[names.length - 1] + "   ·   " + number(part.length) + " × " + number(part.width) + " × "
              + number(part.thickness) + " mm";
            final size = sizes.find(s -> s.label == label);
            if (size == null) sizes.push(PanelCount(label, 1));
            else size.count++;
            final stock = (part.material == "back" ? "Back board" : "Carcass board") + "   ·   "
              + number(part.thickness) + " mm";
            final area = part.length * part.width / 1e6;
            final board = boards.find(b -> b.label == stock);
            if (board == null) boards.push(BoardArea(stock, area));
            else board.m2 += area;
          }
        }
      }
    }
    if (runs.length == 0) {
      text("empty", "No cabinets in this building.");
      return;
    }
    text("cabinetTotal", "Cabinets   ·   " + counted(cabinets, "cabinet") + " in " + counted(runs.length, "run")
      + "   ·   " + counted(panels, "panel"));
    text("cabinetHint", "Select a run to show its wall on plan.");
    for (run in runs) rows.push(run);
    rows.push(Keyed("boards", StudioPanel.sectionBar("Board area, without waste")));
    for (board in boards) text("board:" + board.label, board.label + "   ·   " + number(board.m2) + " m²");
    rows.push(Keyed("cutList", StudioPanel.sectionBar("Panels to cut")));
    for (size in sizes) text("panel:" + size.label, size.count + " ×   " + size.label);
  }

  static function number(v:Float):String return '${v.roundTo(3)}';

  /** A button that picks a row. In a narrow pane its text takes more lines instead of running past the edge. */
  static function rowButton(label:String, pick:() -> Void):Button {
    final style = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()};
    return Button(label, style, pick,
      labelView: Text(label, LayoutStyle {width = LayoutAxis.grow()}, null,
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  static function quantities(row:QuantityRow, columns:Null<Array<String>>):String {
    final mass = if (row.complete) number(row.knownKg)
      + " kg" else if (row.material == "") "Unlinked" else "Unknown density";
    if (columns != null) {
      final values:Array<String> = [];
      for (column in columns) {
        switch column {
          case "length": values.push(number(row.lengthM) + " m");
          case "skirting": values.push(number(row.skirtingM) + " m skirting");
          case "raftEdge": values.push(number(row.raftEdgeM) + " m raft edge");
          case "area": values.push(number(row.netLayerM2) + " m² net");
          case "projected": if (row.roofProjectedM2 > 0) values.push(number(row.roofProjectedM2) + " m² plan");
          case "surface": if (row.roofSurfaceM2 > 0) values.push(number(row.roofSurfaceM2) + " m² surface");
          case "volume": values.push(number(row.volumeM3) + " m³");
          case "mass": values.push(mass);
          default:
        }
      }
      return values.join(" · ");
    }
    return (row.skirtingM > 0 ? number(row.skirtingM) + " m skirting   ·   " : "")
      + (row.raftEdgeM > 0 ? number(row.raftEdgeM) + " m raft edge   ·   " : "") + number(row.netLayerM2) + " m²   ·   "
      + number(row.volumeM3) + " m³   ·   " + mass;
  }

  static function stackStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 7};
  }

  static function barStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
  }

  static function boxStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(150, 220, 1, 0), height = LayoutAxis.fixed(30)};
  }

  static function viewportStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
  }

  static function pushLine(rows:Array<Keyed>, id:String, children:Array<Keyed>):Void {
    rows.push(Keyed(id, Row(children, barStyle())));
  }

  static function pushText(rows:Array<Keyed>, id:String, label:String):Void {
    rows.push(Keyed(id, Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
  }

  function filterSelect(scene:SceneSurface, label:String, options:Array<QuantityOption>, active:String,
      choose:(String) -> Void):Keyed {
    final style = LayoutStyle {width = LayoutAxis.grow(100, 195, 1, 0), height = LayoutAxis.fixed(30)};
    final choices = [SelectOption<String>("all", "All " + label, "")];
    var found = active == "";
    for (o in options) {
      if (o.id == active) found = true;
      choices.push(SelectOption<String>("id:" + o.id, o.label, o.id));
    }
    if (!found) {
      choices.push(SelectOption<String>("missing",
        active.startsWith(LAYER) ? "Missing layer" : "Missing · " + active, active));
    }
    return Keyed(label, Select<String>(choices, active, id -> {
      choose(id);
      highlight(scene);
    }, style, accessibilityLabel: label));
  }

  function saveCostTemplate(files:Null<SceneFileDialogs>):Void {
    if (files == null) return;
    files.chooseExport("Save default prices", "pataias-pt.tsv", (path, error) -> {
      if (error != null) costs.message = error;
      else if (path != null) {
        costs.message = switch BuildingCostState.saveTemplate(path) {
          case Ok(msg): msg;
          case Err(msg): msg;
        };
      }
    });
  }

  function loadCostFile(editor:ArchitectureSession, files:Null<SceneFileDialogs>, design:Bool):Void {
    if (files == null) return;
    final snapshot = costs.current;
    files.chooseImport(design ? "Comparison baseline · HXON" : "Pataias prices · TSV", (path, error) -> {
      if (error != null) {
        costs.message = error;
        return;
      }
      if (path == null) return;
      if (!costs.active || editor.tool != "Quantities" || costs.current != snapshot || editor.draft != editor.accepted)
        {
        costs.message = "Model changed. Choose the file again.";
        return;
      }
      try {
        final source = FileAccess.readText(path);
        final name = Path.of(path).name();
        if (design) costs.loadBaselineSource(source, name);
        else costs.loadPricesSource(source, name);
      } catch (e:Exception) costs.message = "Cannot load file · " + '${e}';
    });
  }

  function exportCosts(editor:ArchitectureSession, files:Null<SceneFileDialogs>, panels:Bool = false):Void {
    final snapshot = costs.current;
    final base = costs.baseline;
    if (files == null || snapshot == null || base == null || editor.sheets.exporting) return;
    if (panels && snapshot.measures.panels == null) return;
    final dialogs = files;
    final plan = editor.plan;
    dialogs.chooseExport(panels ? "Export roof panel cuts" : "Export cost comparison",
      panels ? "Roof-panels.csv" : "Costs.csv", (path, error) -> {
        if (editor.sheets.exporting) return;
        if (error != null) costs.message = error;
        else if (path != null) {
          if (!costs.active || editor.tool != "Quantities" || costs.current != snapshot || base != costs.baseline
            || editor.draft != editor.accepted) {
            costs.message = "Comparison changed. Export again.";
            return;
          }
          costs.message = "";
          editor.sheets.export(dialogs, panels ? "Exporting roof panel cuts…" : "Exporting costs…",
            () -> BuildingCostState.saveCsv(snapshot, base, panels, path), result -> costs.message = switch result {
              case Ok(): BackgroundExport.saved(path, editor.plan != plan);
              case Err(reason): reason;
            });
        }
      });
  }

  function buildCostsView(editor:ArchitectureSession, files:Null<SceneFileDialogs>, pending:Bool,
      exporting:Bool):View {
    final rows:Array<Keyed> = [];
    final current = costs.current;
    final baseline = costs.baseline;
    pushLine(rows, "costTools", [
      Keyed("back", Button("Schedules", null, () -> costs.active = false)),
      Keyed("plan", Button("Back to plan", null, () -> editor.setTool("Select"))),
      Keyed("rates",
        Button("Load rates", null, () -> loadCostFile(editor, files, false), files != null && !pending))
    ]);
    pushLine(rows, "costFiles", [
      Keyed("openBase",
        Button("Load baseline", null, () -> loadCostFile(editor, files, true), files != null && !pending)),
      Keyed("template", Button("Save rate template", null, () -> saveCostTemplate(files), files != null))
    ]);
    pushText(rows, "priceName", costs.priceName + " · EUR gross");
    pushText(rows, "scope", "Casa Pátio study only. Fixed allowances stay constant. Both designs use the same rates.");
    if (pending) pushText(rows, "pending", "Showing the last accepted building. Apply edits to compare.");
    if (exporting) pushText(rows, "exporting", editor.sheets.exportLabel);
    if (costs.message != "") pushText(rows, "costStatus", costs.message);
    if (current != null && baseline != null) {
      final before = materia.building.HousingCost(baseline, current.prices);
      pushLine(rows, "compareTools", [
        Keyed("pin", Button("Replace baseline", null,
          () -> costs.pinCurrentAsBaseline(), !pending && baseline != current.measures)),
        Keyed("export",
          Button("Export costs", null, () -> exportCosts(editor, files),
          files != null && !pending && !exporting))
      ]);
      final layout = current.measures.panels;
      if (layout != null) {
        pushText(rows, "product", layout.material() + " · " + layout.pieceCount() + " panels · "
          + number(layout.orderedM2()) + " m² ordered");
        pushLine(rows, "panelTools", [Keyed("cuts", Button("Export roof panel cuts", null,
          () -> exportCosts(editor, files, true), files != null && !pending && !exporting))]);
      }
      pushText(rows, "comparison", costs.baselineName + " → current · change");
      function comparison(key:String, name:String, a:Float, b:Float):Void {
        final delta = number(b - a);
        pushText(rows, "cost:" + key, name + "   " + number(a) + " → " + number(b) + "   ("
          + (b > a ? "+" : "") + delta + ")");
      }
      comparison("hours", "Estimated unpaid hours", before.hours, current.hours);
      for (key in materia.building.HousingCost.summary)
        comparison(key, key.replace("_", " "), before.get(key), current.get(key));
      rows.push(Keyed("quantities", StudioPanel.sectionBar("Measured quantities")));
      final keys = baseline.keys.copy();
      for (key in current.measures.keys) {
        if (!keys.contains(key)) keys.push(key);
      }
      for (key in keys) comparison(key, key.replace("_", " "), baseline.get(key), current.measures.get(key));
      pushText(rows, "details", "Cost lines · 02 and 03 are alternative assembly options");
      for (item in current.prices.rows) {
        comparison(item.id, item.group + " · " + item.label + (item.measure == "fixed" ? " (fixed)" : ""),
          item.amount(baseline), item.amount(current.measures));
      }
    }
    return ScrollView(Column(rows, stackStyle()), viewportStyle());
  }

  function appendScheduleManagement(editor:ArchitectureSession, scene:SceneSurface, rows:Array<Keyed>, picker:Keyed,
      header:ScheduleHeaderState):Void {
    final activeId = header.activeId;
    final named = header.named;
    final cuts = header.cuts;
    final pending = header.pending;
    pushLine(rows, "schedule", [picker, Keyed("title-" + state.mode + activeId, TextField(state.title, v -> {
      state.title = v;
      state.confirming = false;
    }, boxStyle(), "Schedule name", placeholder: "Schedule name"))]);
    final controls = [Keyed("save", Button(named == null ? "Create" : "Update", null, () -> {
      final change = if (cuts != null) Schedules.saveOpenings(editor.plan, activeId, state.title,
        cuts.query) else if (state.roomMode) Schedules.saveRooms(editor.plan, activeId, state.title, state.roomQuery,
        state.roomFinishes) else if (activeId == "") Schedules.create(editor.plan, state.title,
        state.query) else Schedules.update(editor.plan, activeId, state.title, state.query);
      commit(editor, scene, change, activeId == "");
    }, !pending && state.title.trim() != "" && (named == null || state.modified())))];
    if (named != null) {
      controls.push(Keyed("copy", Button("Duplicate", null,
        () -> commit(editor, scene, Schedules.duplicate(editor.plan, activeId), true), !pending && !state.modified(),
        accessibilityLabel: "Duplicate schedule")));
      controls.push(Keyed("delete", Button(state.confirming ? "Confirm delete" : "Delete", null, () -> {
        if (!state.confirming) {
          state.confirming = true;
          return;
        }
        final mode = state.mode;
        commit(editor, scene, Schedules.remove(editor.plan, activeId), false);
        // The list stays with the kind of rows it showed.
        if (Schedules.find(editor.plan, activeId) == null && mode != "materials") {
          state.choose(editor.plan, ":" + mode);
          highlight(scene);
        }
      }, !pending, accessibilityLabel: state.confirming ? "Confirm delete schedule" : "Delete schedule")));
      if (state.confirming) {
        controls.push(Keyed("keep", Button("Cancel", null, () -> state.confirming = false,
          accessibilityLabel: "Cancel deleting schedule")));
      }
      else if (state.modified()) {
        controls.push(Keyed("cancel", Button("Revert", null, () -> {
          state.choose(editor.plan, activeId);
          highlight(scene);
        })));
      }
    }
    pushLine(rows, "manage", controls);
  }

  static function appendEarthworksSummary(plan:Plan, rows:Array<Keyed>):Void {
    final earth = plan.building.earthworks;
    if (earth == null) return;
    function volume(m3:Float):String return m3.roundTo(3) + " m³";
    final lines:Array<Keyed> = [];
    final stages = earth.stages;
    final balance = earth.balanceM3();
    final summary = (balance >= 0 ? " · Surplus " : " · Deficit ") + volume(Math.abs(balance));
    if (stages == null) {
      pushText(lines, "earth",
        "Whole site · Cut " + volume(earth.cutM3) + " · Fill " + volume(earth.fillM3) + summary);
    }
    else {
      pushText(lines, "earth",
        "Whole site · Excavated " + volume(stages.excavationM3) + " · Placed " + volume(stages.placedM3()) + summary);
      pushText(lines, "digArea", "Excavation footprint · " + earth.excavationAreaM2.roundTo(3)
        + " m² including working clearance");
      pushText(lines, "dig", "Grading cut " + volume(stages.gradingCutM3) + " · Additional dig "
        + volume(stages.extraCutM3()));
      pushText(lines, "placement", "Formation fill " + volume(stages.formationFillM3) + " · Backfill "
        + volume(stages.backfillM3) + " · Buried concrete " + volume(stages.foundationM3));
    }
    if (earth.channelM3 > 0) {
      pushText(lines, "channelCut",
        "Channel cut · " + volume(earth.channelM3) + " removed from finished grade · included in balance");
    }
    if (earth.wallLength > 0) {
      pushText(lines, "retaining",
        "Retaining walls · " + earth.wallLength.roundTo(3) + " m · "
        + earth.wallM2.roundTo(3) + " m² face · " + volume(earth.wallM3) + " stem");
    }
    if (earth.wallBaseM3 > 0) {
      pushText(lines, "retainingBase", "Wall bases · " + volume(earth.wallBaseM3)
        + " concrete · " + volume(earth.wallBaseCutM3) + " excavation");
    }
    if (earth.platformOutsideM2 > 0) {
      pushText(lines, "outsidePad",
        earth.platformOutsideM2.roundTo(3) + " m² of platform outside the survey excluded.");
    }
    if (earth.outsideM2 > 0) {
      pushText(lines, "excluded",
        earth.outsideM2.roundTo(3) + " m² of excavation outside the survey excluded.");
    }
    rows.push(Keyed("earthworks", StudioPanel.card(lines)));
  }

  function appendOpeningsSection(editor:ArchitectureSession, scene:SceneSurface, plan:Plan, cuts:OpeningSchedule,
      columns:Null<Array<String>>, rows:Array<Keyed>):Void {
    final query = cuts.query;
    final levels = [for (l in plan.levels) QuantityOption(l.id, l.label)];
    final grouping = [
      SelectOption<String>("storey", "By storey", "storey"),
      SelectOption<String>("type", "By type", "type"),
      SelectOption<String>("size", "By size", "size"),
      SelectOption<String>("summary", "Summary", "summary"),
      SelectOption<String>("none", "Ungrouped", "none")
    ];
    pushLine(rows, "openingFilters", [
      filterSelect(scene, "storeys", levels, query.level,
        v -> state.applyOpenings(OpeningQuery(query.type, v, query.groupBy))),
      Keyed("grouping", Select<String>(grouping, query.groupBy,
        v -> state.applyOpenings(OpeningQuery(query.type, query.level, v)), boxStyle(),
        accessibilityLabel: "Grouping"))
    ]);
    final keys = OpeningSchedule.displayColumns(query, columns);
    if (cuts.count == 0) {
      pushText(rows, "empty", "No " + query.type + " match this storey.");
      return;
    }
    pushText(rows, "openingTotal",
      cuts.count + " " + query.type + "   ·   " + OpeningSchedule.cell(cuts.total, "area") + " m² opening area");
    if (query.groupBy != "summary")
      pushText(rows, "openingHint", "Select an opening to highlight it in 3D or locate it on plan.");
    var group = 0;
    for (row in cuts.lines) {
      if (row.id == "") {
        if (row.references != "") {
          final summaryValues:Array<String> = [];
          for (key in keys) {
            if (key == "quantity" || key == "name" || key == "tag") continue;
            final value = OpeningSchedule.cell(row, key);
            if (value != "") {
              summaryValues.push(switch key {
                case "width", "height", "sill": key + " " + value + " mm";
                case "area": value + " m²";
                default: value;
              });
            }
          }
          final head = row.quantity + " × " + row.name + (row.tag == "" ? "" : "  ·  " + row.tag);
          pushText(rows, "openingSummary" + group++,
            summaryValues.length == 0 ? head : head + "  ·  " + summaryValues.join(" · "));
          continue;
        }
        pushText(rows, "openingGroup" + group++,
          row.name + (keys.contains("area") ? "   ·   " + OpeningSchedule.cell(row, "area") + " m²" : ""));
        continue;
      }
      final active = state.openingId == row.id;
      final label = (keys.contains("tag") ? row.tag + "  ·  " : "") + row.name + "  #" + row.id
        + (keys.contains("storey") ? "  ·  " + row.storey : "");
      rows.push(Keyed("opening:" + row.id, rowButton((active ? "Clear  ·  " : "") + label, () -> {
        state.openingId = state.openingId == row.id ? "" : row.id;
        highlight(scene);
      })));
      final values:Array<String> = [];
      for (key in keys) {
        if (key == "tag" || key == "name" || key == "storey") continue;
        final value = OpeningSchedule.cell(row, key);
        if (value != "") {
          values.push(switch key {
            case "width", "height", "sill": key + " " + value + " mm";
            case "wall": "wall #" + value;
            case "area": value + " m²";
            case "operation": value;
            default: key + " " + value;
          });
        }
      }
      if (values.length > 0) pushText(rows, "openingValues:" + row.id, values.join(" · "));
      if (active) {
        rows.push(Keyed("locate:" + row.id, Button("Show in plan", null, () -> {
          editor.setTool("Select");
          editor.selectFloor(row.level);
          _ = scene.select("hxon:" + row.id);
        })));
      }
    }
  }

  function appendRoomsSection(editor:ArchitectureSession, scene:SceneSurface, plan:Plan, spec:RoomsSectionSpec,
      rows:Array<Keyed>):Void {
    final rooms = spec.rooms;
    final checks = spec.checks;
    final columns = spec.columns;
    final pending = spec.pending;
    final query = state.roomQuery;
    final levels = [for (l in plan.levels) QuantityOption(l.id, l.label)];
    final uses = [for (use in rooms.uses) QuantityOption(use, use)];
    pushLine(rows, "roomFilters", [
      filterSelect(scene, "storeys", levels, query.level,
        v -> state.applyRooms(RoomQuery(v, query.use, query.groupBy))),
      filterSelect(scene, "uses", uses, query.use,
        v -> state.applyRooms(RoomQuery(query.level, v, query.groupBy)))
    ]);
    final grouping = [
      SelectOption<String>("storey", "By storey", "storey"),
      SelectOption<String>("use", "By use", "use"),
      SelectOption<String>("none", "Ungrouped", "none")
    ];
    final review = state.reviewing;
    final box = boxStyle();
    final groupControls:Array<Keyed> = [Keyed("grouping", Select<String>(grouping, query.groupBy,
      v -> state.applyRooms(RoomQuery(query.level, query.use, v)), box, accessibilityLabel: "Grouping")),
      Keyed("review", Button(review ? "Back to rooms" : "Check rooms (" + checks.count + ")", null, () -> {
        state.selectRoom("");
        state.reviewing = !review;
        highlight(scene);
      }, !state.editingRoom && checks.count > 0))];
    if (columns == null) {
      groupControls.push(Keyed("finishesMode",
        Button(state.roomFinishes ? "Area columns" : "Finish schedule", null,
        () -> state.roomFinishes = !state.roomFinishes)));
    }
    pushLine(rows, "group", groupControls);
    final keys = columns ?? state.roomColumns();
    function measures(row:RoomLine):String {
      final values:Array<String> = [];
      for (key in keys) {
        final value = RoomSchedule.cell(row, key);
        if (value == "") continue;
        switch key {
          case "gross": values.push(value + " m² gross");
          case "usable": values.push(value + " m² usable");
          case "perimeter": values.push(value + " m inside");
          case "height": values.push(value + " m clear");
          case "volume": values.push(value + " m³ nominal");
          case "floorFinish": values.push("Floor: " + value);
          case "wallFinish": values.push("Wall: " + value);
          case "wallArea": values.push(value + " m² wall");
          case "skirting": values.push("Skirting: " + value);
          case "ceiling": values.push("Ceiling: " + value);
          default:
        }
      }
      return values.join(" · ");
    }
    if (rooms.count == 0) {
      pushText(rows, "empty",
        plan.levels.exists(l -> l.spaces.length > 0 || l.polygons.length > 0) ? "No rooms match these filters."
        : "No rooms in this building yet.");
      return;
    }
    if (review) {
      pushText(rows, "reviewHint",
        "Select a flagged room to locate or edit it. Existing numbers and expressions stay in place.");
      if (checks.proposed > 0) {
        pushText(rows, "preview", "Preview for the current filters · " + checks.proposed + " missing");
        rows.push(Keyed("assign", Button("Apply proposed numbers", null, () -> {
          if (state.checks != checks || !state.reviewing) return;
          if (!editor.create(checks.apply(editor.plan))) state.status = editor.message;
          else state.status = "Assigned " + checks.proposed + " room numbers.";
        }, !pending && !state.editingRoom)));
      }
    } else {
      pushText(rows, "roomTotal", "Rooms (" + rooms.count + ")   " + measures(rooms.total));
      pushText(rows, "hint", "Select a room to locate it on its storey and in 3D.");
    }
    var group = 0;
    for (row in rooms.lines) {
      if (row.id == "") {
        if (!review) pushText(rows, "subtotal" + group++, row.name + "   " + measures(row));
        continue;
      }
      final issue = checks.check(row.id);
      if (review && issue == null) continue;
      final active = state.roomId == row.id;
      final labels = review ? [row.storey, row.name, "#" + row.id] : [for (k in keys) if ((switch k {
        case "number" | "name" | "storey" | "use": true;
        default: false;
      })) RoomSchedule.cell(row, k)];
      rows.push(Keyed("room:" + row.id,
        rowButton((active ? "Clear  ·  " : "") + labels.join(" · "), () -> {
          state.selectRoom(state.roomId == row.id ? "" : row.id);
          highlight(scene);
        })));
      if (review && issue != null) {
        pushText(rows, "issue:" + row.id, issue.problem + (issue.proposal == "" ? "" : "   →   " + issue.proposal));
      }
      else {
        final values = measures(row);
        if (values != "") pushText(rows, "roomValues:" + row.id, values);
      }
      if (!active) continue;
      if (!state.editingRoom) {
        for (level in plan.levels) {
          if (level.id == row.level)
            rows.push(Keyed("locator:" + row.id, RoomLocator(level, row.id)));
        }
        rows.push(Keyed("edit:" + row.id, Button("Edit room", null, () -> state.editRoom(row), !pending)));
        continue;
      }
      pushText(rows, "fields", "Room number and name");
      pushLine(rows, "identity:" + row.id, [
        Keyed("number", TextField(state.roomNumber, v -> state.roomNumber = v, box, "Room number",
          placeholder: "#" + row.id)),
        Keyed("name",
          TextField(state.roomName, v -> state.roomName = v, box, "Room name", placeholder: "Name"))
      ]);
      pushText(rows, "useLabel", "Room use");
      pushLine(rows, "details:" + row.id,
        [Keyed("use", TextField(state.roomUse, v -> state.roomUse = v, box, "Room use", placeholder: "Use")),
        Keyed("apply", Button("Apply", null, () -> {
          if (!editor.create(materia.arch.RoomDetails.edit(plan, row.id, state.roomName, state.roomNumber,
            state.roomUse))) {
            state.status = editor.message;
          }
          else {
            state.selectRoom(state.roomId);
          }
        }, !pending && state.roomName.trim() != "" && state.roomUse.trim() != ""
          && (state.roomName.trim() != row.name || state.roomNumber.trim() != plan.roomNumber(row.id)
          || state.roomUse.trim() != row.use))),
          Keyed("cancel", Button("Cancel", null, () -> state.selectRoom(row.id)))]);
    }
  }

  function appendMaterialsSection(scene:SceneSurface, plan:Plan, data:materia.bim.core.QuantitySchedule,
      result:QuantitySummary, columns:Null<Array<String>>, fitted:Bool, rows:Array<Keyed>):Void {
    final q = state.query;
    final categories = data.categories.copy();
    final types = [for (category in categories) QuantityOption('${category}', '${category}')];
    pushLine(rows, "location", [filterSelect(scene, "storeys", data.levels.copy(), q.level, state.setLevel),
      filterSelect(scene, "types", types, q.category == null ? "" : '${q.category}', v -> {
        final category = categories.find(c -> '${c}' == v);
        state.setCategory(category);
      })]);
    final names = materialNames(plan, data.materials);
    final materials = [for (item in data.materials) QuantityOption(item.id, names.get(item.id) ?? item.label)];
    pushLine(rows, "construction", [
      filterSelect(scene, "assemblies", data.assemblies.copy(), q.assembly, state.setAssembly),
      filterSelect(scene, "materials", materials, q.material, state.setMaterial)
    ]);
    if (fitted) pushText(rows, "cabinets", "Cabinets are counted apart. Choose Custom cabinets in the schedule list.");
    final total = result.total;
    if (result.rows.length == 0) {
      pushText(rows, "empty", "No elements match these filters.");
      return;
    }
    rows.push(Keyed("title", StudioPanel.sectionBar("Material quantities   ·   " + total.elements.length
      + (total.elements.length == 1 ? " element" : " elements"))));
    pushText(rows, "total", number(total.netLayerM2) + " m²   ·   " + number(total.volumeM3) + " m³   ·   "
      + number(total.knownKg) + (total.complete ? " kg" : " kg known (partial)"));
    if (total.skirtingM > 0) pushText(rows, "skirting", "Skirting   ·   " + number(total.skirtingM) + " m");
    if (total.raftEdgeM > 0) pushText(rows, "raftEdge", "Raft edge layers   ·   " + number(total.raftEdgeM) + " m");
    if (total.roofProjectedM2 > 0) {
      pushText(rows, "roof", "Roof layers   ·   " + number(total.roofProjectedM2)
        + " m² projected   ·   " + number(total.roofSurfaceM2) + " m² surface");
    }
    pushText(rows, "basis", "Net layer area uses projected roof area. Select a material to highlight its elements.");
    for (row in result.rows) {
      final active = state.selected?.key == row.key;
      final label = (active ? "Clear  ·  " : "") + (names.get(row.key) ?? row.name)
        + (columns == null || columns.contains("elements") ? " (" + row.elements.length + ")" : "");
      rows.push(Keyed(row.key, rowButton(label, () -> {
        state.toggle(row);
        highlight(scene);
      })));
      final values = quantities(row, columns);
      if (values != "") pushText(rows, "values:" + row.key, values);
    }
  }

  public function build(editor:ArchitectureSession, scene:SceneSurface, files:Null<SceneFileDialogs>,
      ?commands:CommandRegistry):View {
    final data = state.schedule;
    final result = state.summary;
    final cuts = state.openings;
    final rooms = state.rooms;
    if (cuts == null && rooms == null && (data == null || result == null)) return Text("No quantities");
    final pending = editor.draft != editor.accepted;
    final exporting = editor.sheets.exporting;
    if (costs.active) return buildCostsView(editor, files, pending, exporting);

    final rows:Array<Keyed> = [];
    final plan = editor.plan;
    if (isCostStudy(plan)) {
      pushLine(rows, "pricing", [Keyed("costs", Button("Compare costs · Pataias", null,
        () -> {
          costs.active = true;
          costs.domains = BimCapabilities.domains(editor.workbenches);
          costs.refresh(editor.plan);
        }, !pending))]);
    }
    final cabinets = state.mode == CABINETS;
    final fitted = hasCabinets(plan) && BimCapabilities.cabinets(editor.workbenches) != null;
    final previewCommand = cabinets ? commands?.get(PREVIEW_MILLWORK_CNC) : null;
    final previewRunning = previewCommand?.isChecked() == true;
    final previewEnabled = previewCommand != null && fitted && !pending && !previewRunning
      && previewCommand.isEnabled();
    final actions = [Keyed("plan", Button("Back to plan", null, () -> editor.setTool("Select")))];
    if (!cabinets) {
      actions.push(Keyed("reset", Button("Reset", null, () -> {
        state.reset();
        highlight(scene);
      }, accessibilityLabel: "Reset schedule filters")));
    }
    actions.push(Keyed("csv", Button("Export CSV", null, () -> exportCsv(editor, files),
      files != null && !pending && !exporting
      && (if (cabinets) fitted else if (cuts != null) cuts.count > 0 else if (rooms != null) rooms.count > 0 else result
      != null && result.rows.length > 0))));
    if (previewCommand != null) {
      actions.push(Keyed("previewCnc", Button(previewRunning ? "Verifying 3D CNC…" : "Preview & Verify 3D CNC", null,
        () -> {
          state.status = "";
          _ = commands?.execute(PREVIEW_MILLWORK_CNC);
        }, previewEnabled, ButtonVariant.Primary)));
    }
    pushLine(rows, "actions", actions);
    final activeId = state.active;
    final named = Schedules.find(plan, activeId);
    final columns = named == null ? null : Schedules.columns(named);
    final entries = [
      SelectOption<String>("custom", "Custom materials", ""),
      SelectOption<String>("rooms", "Custom rooms", ":rooms"),
      SelectOption<String>("room-finishes", "Custom room finishes", ":room-finishes"),
      SelectOption<String>("doors", "Custom doors", ":doors"),
      SelectOption<String>("windows", "Custom windows", ":windows")
    ];
    // The list stays open when an undo takes the last run away.
    if (fitted || cabinets) entries.push(SelectOption<String>(CABINETS, "Custom cabinets", ":" + CABINETS));
    for (item in plan.binding.value.schedule) {
      final id = item.header.id ?? "";
      entries.push(SelectOption<String>(id, item.header.labels[0], id));
    }
    final customValue = state.mode == "rooms" && state.roomFinishes ? ":room-finishes" : ":" + state.mode;
    final picker = Keyed("picker",
      Select<String>(entries, activeId == "" && state.mode != "materials" ? customValue : activeId, id -> {
        state.choose(editor.plan, id);
        highlight(scene);
      }, boxStyle(), accessibilityLabel: "Schedule"));
    // A saved file's path has no spaces to break at.
    function report():Void {
      if (exporting) pushText(rows, "exporting", editor.sheets.exportLabel);
      if (previewRunning) pushText(rows, "verifyingCnc", "Verifying 3D millwork CNC sheets…");
      if (state.status != "") {
        rows.push(Keyed("status",
          Text(state.status, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
      }
    }
    if (cabinets) {
      pushLine(rows, "schedule", [picker]);
      if (pending) pushText(rows, "pending", "Showing the last accepted building. Apply edits to export.");
      report();
      cabinetRows(editor, scene, rows, (id, label) -> pushText(rows, id, label));
      return ScrollView(Column(rows, stackStyle()), viewportStyle());
    }
    appendScheduleManagement(editor, scene, rows, picker, {
      activeId: activeId,
      named: named,
      cuts: cuts,
      pending: pending
    });
    if (cuts == null && rooms == null) appendEarthworksSummary(plan, rows);
    if (pending) pushText(rows, "pending", "Showing the last accepted building. Apply edits to export.");
    report();
    final checks = state.checks;
    if (cuts != null) appendOpeningsSection(editor, scene, plan, cuts, columns, rows);
    else if (rooms != null && checks != null)
      appendRoomsSection(editor, scene, plan, {rooms: rooms, checks: checks, columns: columns, pending: pending}, rows);
    else if (data != null && result != null)
      appendMaterialsSection(scene, plan, data, result, columns, fitted, rows);
    return ScrollView(Column(rows, stackStyle()), viewportStyle());
  }
}

private class PanelCount {

  public function new(public final label:String, public var count:Int) {}
}

private class BoardArea {

  public function new(public final label:String, public var m2:Float) {}
}
