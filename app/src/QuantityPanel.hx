package app;

import archkit.OpeningSchedule;
import archkit.OpeningSchedule.OpeningQuery;
import archkit.Plan;
import archkit.RoomSchedule;
import archkit.RoomSchedule.RoomLine;
import archkit.RoomSchedule.RoomQuery;
import archkit.Schedules;
import bimkit.core.QuantitySchedule.QuantityOption;
import bimkit.core.QuantitySchedule.QuantityRow;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

class QuantityPanel {
  final state = new QuantityState();
  final costs = new HousingCostState();

  public function new() {}

  public function close(scene:EditorScene):Void {
    state.close();
    highlight(scene);
  }

  public function refresh(plan:Plan, scene:EditorScene):Void {
    state.refresh(plan);
    costs.refresh(plan);
    highlight(scene);
  }

  function highlight(scene:EditorScene):Void {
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

  function commit(editor:ArchitectureSession, scene:EditorScene, change:Result<Plan, String>, inserted:Bool):Void {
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
    } else state.choose(editor.plan, state.active);
    highlight(scene);
  }

  function exportCsv(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    if (files == null) return;
    final cuts = state.openings;
    final rooms = state.rooms;
    final result = state.summary;
    final named = Schedules.find(editor.plan, state.active);
    final columns = named == null ? null : Schedules.columns(named);
    final filename = cuts != null ? (cuts.query.type == "doors" ? "Doors.csv" : "Windows.csv")
      : rooms == null ? "Quantities.csv" : "Rooms.csv";
    files.chooseExport("Export schedule", filename, (path, error) -> {
      if (error != null) state.status = error;
      else if (path != null) {
        if (cuts != state.openings || rooms != state.rooms || result != state.summary
          || editor.draft != editor.accepted) {
          state.status = "Schedule changed. Export again.";
          return;
        }
        final spatial = state.rooms;
        final materials = state.summary;
        final openings = state.openings;
        final saved = openings != null ? archkit.QuantityExport.save(path,
          openings.csv(columns ?? OpeningSchedule.columns(openings.query.type)))
          : spatial != null ? archkit.QuantityExport.save(path, spatial.csv(columns ?? RoomSchedule.columns()))
          : materials != null ? archkit.QuantityExport.write(materials, path, columns) : Err("Schedule unavailable");
        state.status = switch saved {
          case Ok(): "Saved " + path;
          case Err(reason): reason;
        }
      }
    });
  }

  /** The cost comparison prices one study with its own supplier rates, so other buildings do not offer it. */
  static function isCostStudy(plan:Plan):Bool {
    final name = plan.label.toLowerCase();
    return ["pataias", "casa pátio", "casa patio"].exists(study -> name.contains(study));
  }

  static function number(v:Float):String return '${Math.fround(v * 1000) / 1000}';

  /** A button that picks a row. In a narrow pane its text takes more lines instead of running past the edge. */
  static function rowButton(label:String, pick:Void->Void):Button {
    final style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit()};
    return new Button(label, style, pick,
      labelView: new Text(label, new LayoutStyle {width = LayoutAxis.grow()}, null,
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  static function quantities(row:QuantityRow, columns:Null<Array<String>>):String {
    final mass = row.complete ? number(row.knownKg) + " kg" : row.material == "" ? "Unlinked" : "Unknown density";
    if (columns != null) {
      final values:Array<String> = [];
      for (column in columns) switch column {
        case "length": values.push(number(row.lengthM) + " m");
        case "area": values.push(number(row.netLayerM2) + " m² net");
        case "projected": if (row.roofProjectedM2 > 0) values.push(number(row.roofProjectedM2) + " m² plan");
        case "surface": if (row.roofSurfaceM2 > 0) values.push(number(row.roofSurfaceM2) + " m² surface");
        case "volume": values.push(number(row.volumeM3) + " m³");
        case "mass": values.push(mass);
        default:
      }
      return values.join(" · ");
    }
    return (row.lengthM > 0 ? number(row.lengthM) + " m   ·   " : "") + number(row.netLayerM2) + " m²   ·   "
      + number(row.volumeM3) + " m³   ·   " + mass;
  }

  public function build(editor:ArchitectureSession, scene:EditorScene, files:Null<SceneFileDialogs>):View {
    final data = state.schedule;
    final q = state.query;
    final result = state.summary;
    final cuts = state.openings;
    final rooms = state.rooms;
    if (cuts == null && rooms == null && (data == null || result == null)) return new Text("No quantities");
    final rows:Array<Keyed> = [];
    final stack = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(10, 10, 10, 10), childGap = 7};
    final bar = new LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
    function line(id:String, children:Array<Keyed>):Void rows.push(new Keyed(id, new Row(children, bar)));
    function text(id:String, label:String):Void
      rows.push(new Keyed(id, new Text(label, null, null, TextStyleOverride.paragraph(TextWrap.Word))));
    function filter(label:String, options:Array<QuantityOption>, active:String, choose:String->Void):Keyed {
      final style = new LayoutStyle {width = LayoutAxis.grow(100, 195, 1, 0), height = LayoutAxis.fixed(30)};
      final choices = [new SelectOption<String>("all", "All " + label, "")];
      var found = active == "";
      for (o in options) {
        if (o.id == active) found = true;
        choices.push(new SelectOption<String>("id:" + o.id, o.label, o.id));
      }
      if (!found) choices.push(new SelectOption<String>("missing", "Missing · " + active, active));
      return new Keyed(label, new Select<String>(choices, active, id -> {
        choose(id);
        highlight(scene);
      }, style, accessibilityLabel: label));
    }
    final pending = editor.draft != editor.accepted;
    if (costs.active) {
      final current = costs.current, baseline = costs.baseline;
      line("costTools", [
        new Keyed("back", new Button("Schedules", null, () -> costs.active = false)),
        new Keyed("plan", new Button("Back to plan", null, () -> editor.setTool("Select"))),
        new Keyed("rates",
          new Button("Load rates", null, () -> costs.load(editor, files, false), files != null && !pending))
      ]);
      line("costFiles", [
        new Keyed("openBase",
          new Button("Load baseline", null, () -> costs.load(editor, files, true), files != null && !pending)),
        new Keyed("template", new Button("Save rate template", null, () -> costs.saveTemplate(files), files != null))
      ]);
      text("priceName", costs.priceName + " · EUR gross");
      text("scope", "Casa Pátio study only. Fixed allowances stay constant. Both designs use the same rates.");
      if (pending) text("pending", "Showing the last accepted building. Apply edits to compare.");
      if (costs.message != "") text("costStatus", costs.message);
      if (current != null && baseline != null) {
        final before = new archkit.HousingCost(baseline, current.prices);
        line("compareTools", [new Keyed("pin", new Button("Replace baseline", null, () -> {
          costs.baseline = current.measures;
          costs.baselineName = "Session baseline";
          costs.message = "Current design pinned for this session.";
        }, !pending && baseline != current.measures)),
          new Keyed("export",
          new Button("Export costs", null, () -> costs.exportCosts(editor, files), files != null && !pending))]);
        final layout = current.measures.panels;
        if (layout != null) {
          text("product", layout.product.material + " · " + layout.pieces.length + " panels · " + number(layout.ordered)
            + " m² ordered");
          line("panelTools", [new Keyed("cuts", new Button("Export roof panel cuts", null,
            () -> costs.exportCosts(editor, files, true), files != null && !pending))]);
        }
        text("comparison", costs.baselineName + " → current · change");
        function comparison(key:String, name:String, a:Float, b:Float):Void {
          final delta = number(b - a);
          text("cost:" + key, name + "   " + number(a) + " → " + number(b) + "   (" + (b > a ? "+" : "") + delta + ")");
        }
        comparison("hours", "Estimated unpaid hours", before.hours, current.hours);
        for (key in archkit.HousingCost.summary)
          comparison(key, key.replace("_", " "), before.get(key), current.get(key));
        text("quantities", "Measured quantities");
        final keys = baseline.keys.copy();
        for (key in current.measures.keys) if (!keys.contains(key)) keys.push(key);
        for (key in keys) comparison(key, key.replace("_", " "), baseline.get(key), current.measures.get(key));
        text("details", "Cost lines · 02 and 03 are alternative assembly options");
        for (item in current.prices.rows)
          comparison(item.id, item.group + " · " + item.label + (item.measure == "fixed" ? " (fixed)" : ""),
            item.amount(baseline), item.amount(current.measures));
      }
      final size = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
      return new ScrollView(new Column(rows, stack), size);
    }
    if (isCostStudy(editor.plan)) line("pricing",
      [new Keyed("costs", new Button("Compare costs · Pataias", null, () -> {
        costs.active = true;
        costs.refresh(editor.plan);
      }, !pending))]);
    line("actions", [new Keyed("plan", new Button("Back to plan", null, () -> editor.setTool("Select"))),
      new Keyed("reset", new Button("Reset", null, () -> {
        state.reset();
        highlight(scene);
      }, accessibilityLabel: "Reset schedule filters")),
        new Keyed("csv", new Button("Export CSV", null, () -> exportCsv(editor, files),
        files != null && !pending && (cuts != null ? cuts.count > 0 : rooms != null ? rooms.count > 0 : result != null
        && result.rows.length > 0)))]);
    final plan = editor.plan;
    final activeId = state.active;
    final named = Schedules.find(plan, activeId);
    final columns = named == null ? null : Schedules.columns(named);
    final entries = [
      new SelectOption<String>("custom", "Custom materials", ""),
      new SelectOption<String>("rooms", "Custom rooms", ":rooms"),
      new SelectOption<String>("doors", "Custom doors", ":doors"),
      new SelectOption<String>("windows", "Custom windows", ":windows")
    ];
    for (item in plan.binding.value.schedule) {
      final id = item.header.id ?? "";
      entries.push(new SelectOption<String>(id, item.header.labels[0], id));
    }
    // Wide enough that a narrow panel gives the list and the name a line each.
    final box = new LayoutStyle {width = LayoutAxis.grow(150, 220, 1, 0), height = LayoutAxis.fixed(30)};
    line("schedule", [new Keyed("picker",
      new Select<String>(entries, activeId == "" && state.mode != "materials" ? ":" + state.mode : activeId, id -> {
        state.choose(editor.plan, id);
        highlight(scene);
      }, box, accessibilityLabel: "Schedule")),
        new Keyed("title-" + state.mode + activeId, new TextField(state.title, v -> {
      state.title = v;
      state.confirming = false;
    }, box, "Schedule name", placeholder: "Schedule name"))]);
    final controls = [new Keyed("save", new Button(named == null ? "Create" : "Update", null, () -> {
      final change = cuts != null ? Schedules.saveOpenings(editor.plan, activeId, state.title, cuts.query)
        : state.roomMode ? Schedules.saveRooms(editor.plan, activeId, state.title, state.roomQuery)
        : activeId == "" ? Schedules.create(editor.plan, state.title, state.query)
        : Schedules.update(editor.plan, activeId, state.title, state.query);
      commit(editor, scene, change, activeId == "");
    }, !pending && state.title.trim() != "" && (named == null || state.modified())))];
    if (named != null) {
      controls.push(new Keyed("copy", new Button("Duplicate", null,
        () -> commit(editor, scene, Schedules.duplicate(editor.plan, activeId), true), !pending && !state.modified(),
        accessibilityLabel: "Duplicate schedule")));
      controls.push(new Keyed("delete", new Button(state.confirming ? "Confirm delete" : "Delete", null, () -> {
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
      if (state.confirming) controls.push(new Keyed("keep", new Button("Cancel", null, () -> state.confirming = false,
        accessibilityLabel: "Cancel deleting schedule")));
      else if (state.modified()) controls.push(new Keyed("cancel", new Button("Revert", null, () -> {
        state.choose(editor.plan, activeId);
        highlight(scene);
      })));
    }
    line("manage", controls);
    final earth = editor.plan.building.earthworks;
    if (earth != null && cuts == null && rooms == null) {
      function volume(m3:Float):String return Math.fround(m3 * 1000) / 1000 + " m³";
      final stages = earth.stages;
      final balance = earth.balanceM3();
      final summary = (balance >= 0 ? " · Surplus " : " · Deficit ") + volume(Math.abs(balance));
      if (stages == null) text("earth",
        "Whole site · Cut " + volume(earth.cutM3) + " · Fill " + volume(earth.fillM3) + summary);
      else {
        text("earth",
          "Whole site · Excavated " + volume(stages.excavationM3) + " · Placed " + volume(stages.placedM3()) + summary);
        text("digArea", "Excavation footprint · " + Math.fround(earth.excavationAreaM2 * 1000) / 1000
          + " m² including working clearance");
        text("dig", "Grading cut " + volume(stages.gradingCutM3) + " · Additional dig " + volume(stages.extraCutM3()));
        text("placement",
          "Formation fill " + volume(stages.formationFillM3) + " · Backfill " + volume(stages.backfillM3)
          + " · Buried concrete " + volume(stages.foundationM3));
      }
      if (earth.channelM3 > 0) text("channelCut",
        "Channel cut · " + volume(earth.channelM3) + " removed from finished grade · included in balance");
      if (earth.wallLength > 0) text("retaining",
        "Retaining walls · " + Math.fround(earth.wallLength * 1000) / 1000 + " m · "
        + Math.fround(earth.wallM2 * 1000) / 1000 + " m² face · " + volume(earth.wallM3) + " stem");
      if (earth.wallBaseM3 > 0) text("retainingBase", "Wall bases · " + volume(earth.wallBaseM3) + " concrete · "
        + volume(earth.wallBaseCutM3) + " excavation");
      if (earth.platformOutsideM2 > 0) text("outsidePad",
        Math.fround(earth.platformOutsideM2 * 1000) / 1000 + " m² of platform outside the survey excluded.");
      if (earth.outsideM2 > 0) text("excluded",
        Math.fround(earth.outsideM2 * 1000) / 1000 + " m² of excavation outside the survey excluded.");
    }
    if (pending) text("pending", "Showing the last accepted building. Apply edits to export.");
    // A saved file's path has no spaces to break at.
    if (state.status != "") rows.push(new Keyed("status",
      new Text(state.status, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    final checks = state.checks;
    if (cuts != null) {
      final query = cuts.query;
      final levels = [for (l in plan.levels) new QuantityOption(l.id, l.label)];
      final grouping = [
        new SelectOption<String>("storey", "By storey", "storey"),
        new SelectOption<String>("type", "By type", "type"),
        new SelectOption<String>("size", "By size", "size"),
        new SelectOption<String>("none", "Ungrouped", "none")
      ];
      line("openingFilters", [
        filter("storeys", levels, query.level,
          v -> state.applyOpenings(new OpeningQuery(query.type, v, query.groupBy))),
        new Keyed("grouping", new Select<String>(grouping, query.groupBy,
          v -> state.applyOpenings(new OpeningQuery(query.type, query.level, v)), box, accessibilityLabel: "Grouping"))
      ]);
      final keys = columns ?? OpeningSchedule.columns(query.type);
      if (cuts.count == 0) text("empty", "No " + query.type + " match this storey.");
      else {
        text("openingTotal",
          cuts.count + " " + query.type + "   ·   " + OpeningSchedule.cell(cuts.total, "area") + " m² opening area");
        text("openingHint", "Select an opening to highlight it in 3D or locate it on plan.");
        var group = 0;
        for (row in cuts.lines) {
          if (row.id == "") {
            text("openingGroup" + group++,
              row.name + (keys.contains("area") ? "   ·   " + OpeningSchedule.cell(row, "area") + " m²" : ""));
            continue;
          }
          final active = state.openingId == row.id;
          final label = (keys.contains("tag") ? row.tag + "  ·  " : "") + row.name + "  #" + row.id
            + (keys.contains("storey") ? "  ·  " + row.storey : "");
          rows.push(new Keyed("opening:" + row.id, rowButton((active ? "Clear  ·  " : "") + label, () -> {
            state.openingId = state.openingId == row.id ? "" : row.id;
            highlight(scene);
          })));
          final values:Array<String> = [];
          for (key in keys) {
            if (key == "tag" || key == "name" || key == "storey") continue;
            final value = OpeningSchedule.cell(row, key);
            if (value != "") values.push(switch key {
              case "width", "height", "sill": key + " " + value + " mm";
              case "wall": "wall #" + value;
              case "area": value + " m²";
              case "operation": value;
              default: key + " " + value;
            });
          }
          if (values.length > 0) text("openingValues:" + row.id, values.join(" · "));
          if (active) rows.push(new Keyed("locate:" + row.id, new Button("Show in plan", null, () -> {
            editor.setTool("Select");
            editor.selectFloor(row.level);
            _ = scene.select("hxon:" + row.id);
          })));
        }
      }
    } else if (rooms != null && checks != null) {
      final query = state.roomQuery;
      final levels = [for (l in plan.levels) new QuantityOption(l.id, l.label)];
      final uses = [for (use in rooms.uses) new QuantityOption(use, use)];
      line("roomFilters", [
        filter("storeys", levels, query.level, v -> state.applyRooms(new RoomQuery(v, query.use, query.groupBy))),
        filter("uses", uses, query.use, v -> state.applyRooms(new RoomQuery(query.level, v, query.groupBy)))
      ]);
      final grouping = [
        new SelectOption<String>("storey", "By storey", "storey"),
        new SelectOption<String>("use", "By use", "use"),
        new SelectOption<String>("none", "Ungrouped", "none")
      ];
      final review = state.reviewing;
      line("group", [new Keyed("grouping", new Select<String>(grouping, query.groupBy,
        v -> state.applyRooms(new RoomQuery(query.level, query.use, v)), box, accessibilityLabel: "Grouping")),
        new Keyed("review", new Button(review ? "Back to rooms" : "Check rooms (" + checks.count + ")", null, () -> {
          state.selectRoom("");
          state.reviewing = !review;
          highlight(scene);
        }, !state.editingRoom && checks.count > 0))]);
      final keys = columns ?? RoomSchedule.columns();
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
            default:
          }
        }
        return values.join(" · ");
      }
      if (rooms.count == 0) text("empty", "No rooms match these filters.");
      else {
        if (review) {
          text("reviewHint",
            "Select a flagged room to locate or edit it. Existing numbers and expressions stay in place.");
          if (checks.proposed > 0) {
            text("preview", "Preview for the current filters · " + checks.proposed + " missing");
            rows.push(new Keyed("assign", new Button("Apply proposed numbers", null, () -> {
              if (state.checks != checks || !state.reviewing) return;
              if (!editor.create(checks.apply(editor.plan))) state.status = editor.message;
              else state.status = "Assigned " + checks.proposed + " room numbers.";
            }, !pending && !state.editingRoom)));
          }
        } else {
          text("roomTotal", "Rooms (" + rooms.count + ")   " + measures(rooms.total));
          text("hint", "Select a room to locate it on its storey and in 3D.");
        }
        var group = 0;
        for (row in rooms.lines) {
          if (row.id == "") {
            if (!review) text("subtotal" + group++, row.name + "   " + measures(row));
            continue;
          }
          final issue = checks.check(row.id);
          if (review && issue == null) continue;
          final active = state.roomId == row.id;
          final labels = review ? [row.storey, row.name, "#" + row.id] : [for (k in keys) if ([
            "number",
            "name",
            "storey",
            "use"
          ].contains(k)) RoomSchedule.cell(row, k)];
          rows.push(new Keyed("room:" + row.id,
            rowButton((active ? "Clear  ·  " : "") + labels.join(" · "), () -> {
              state.selectRoom(state.roomId == row.id ? "" : row.id);
              highlight(scene);
            })));
          if (review && issue != null)
            text("issue:" + row.id, issue.problem + (issue.proposal == "" ? "" : "   →   " + issue.proposal));
          else {
            final values = measures(row);
            if (values != "") text("roomValues:" + row.id, values);
          }
          if (!active) continue;
          if (!state.editingRoom) {
            for (level in plan.levels) if (level.id == row.level)
              rows.push(new Keyed("locator:" + row.id, new RoomLocator(level, row.id)));
            rows.push(new Keyed("edit:" + row.id, new Button("Edit room", null, () -> state.editRoom(row), !pending)));
            continue;
          }
          text("fields", "Room number and name");
          line("identity:" + row.id, [
            new Keyed("number", new TextField(state.roomNumber, v -> state.roomNumber = v, box, "Room number",
              placeholder: "#" + row.id)),
            new Keyed("name",
              new TextField(state.roomName, v -> state.roomName = v, box, "Room name", placeholder: "Name"))
          ]);
          text("useLabel", "Room use");
          line("details:" + row.id, [new Keyed("use",
            new TextField(state.roomUse, v -> state.roomUse = v, box, "Room use", placeholder: "Use")),
            new Keyed("apply", new Button("Apply", null, () -> {
              if (!editor.create(archkit.RoomDetails.edit(plan, row.id, state.roomName, state.roomNumber,
                state.roomUse)))
                state.status = editor.message;
              else state.selectRoom(state.roomId);
            }, !pending && state.roomName.trim() != "" && state.roomUse.trim() != ""
              && (state.roomName.trim() != row.name || state.roomNumber.trim() != plan.roomNumber(row.id)
              || state.roomUse.trim() != row.use))),
              new Keyed("cancel", new Button("Cancel", null, () -> state.selectRoom(row.id)))]);
        }
      }
    } else if (data != null && result != null) {
      final categories = data.categories.copy();
      final types = [for (category in categories) new QuantityOption('${category}', '${category}')];
      line("location", [filter("storeys", data.levels.copy(), q.level, state.setLevel),
        filter("types", types, q.category == null ? "" : '${q.category}', v -> {
          final category = categories.find(c -> '${c}' == v);
          state.setCategory(category);
        })]);
      line("construction", [
        filter("assemblies", data.assemblies.copy(), q.assembly, state.setAssembly),
        filter("materials", data.materials.copy(), q.material, state.setMaterial)
      ]);
      final total = result.total;
      if (result.rows.length == 0) text("empty", "No elements match these filters.");
      else {
        text("title", "Material quantities   ·   " + total.elements.length
          + (total.elements.length == 1 ? " element" : " elements"));
        text("total", number(total.netLayerM2) + " m²   ·   " + number(total.volumeM3) + " m³   ·   "
          + number(total.knownKg) + (total.complete ? " kg" : " kg known (partial)"));
        if (total.lengthM > 0) text("skirting", "Skirting   ·   " + number(total.lengthM) + " m");
        if (total.roofProjectedM2 > 0) text("roof", "Roof layers   ·   " + number(total.roofProjectedM2)
          + " m² projected   ·   " + number(total.roofSurfaceM2) + " m² surface");
        text("basis", "Net layer area uses projected roof area. Select a material to highlight its elements.");
        for (row in result.rows) {
          final active = state.selected?.key == row.key;
          final label = (active ? "Clear  ·  " : "") + row.name + (row.material == "" ? " · " + row.key : "")
            + (columns == null || columns.contains("elements") ? " (" + row.elements.length + ")" : "");
          rows.push(new Keyed(row.key, rowButton(label, () -> {
            state.toggle(row);
            highlight(scene);
          })));
          final values = quantities(row, columns);
          if (values != "") text("values:" + row.key, values);
        }
      }
    }
    final viewport = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
