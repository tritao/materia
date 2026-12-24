package app;

import archkit.Plan;
import archkit.SheetEdit;
import archkit.SheetExport;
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
import std.Exception;
import std.fs.Files;
import std.time.DateTime;

class SheetInspector {
  static function exportPdf(editor:ArchitectureSession, files:Null<SceneFileDialogs>, all:Bool):Void {
    editor.sheets.exported = "";
    if (files == null) {
      editor.reportSheetStatus("PDF export requires the desktop file chooser");
      return;
    }
    final id = all ? null : editor.sheets.active;
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXON draft before exporting");
      return;
    }
    // The file must show what the form shows.
    if (!editor.sheets.settle(editor)) return;
    final plan = editor.plan;
    files.chooseExport("Export PDF", all ? "Drawing set.pdf" : "Sheet.pdf", (path, error) -> {
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        if (editor.plan != plan || editor.sheets.edited(plan)) {
          editor.reportSheetStatus("The drawing changed. Start export again.");
          return;
        }
        switch SheetExport.pdf(plan, id, path) {
          case Ok():
            editor.reportSheetStatus("");
            editor.sheets.exported = "Saved " + path;
          case Err(reason): editor.reportSheetStatus(reason);
        }
      }
    });
  }

  /** Writes the building's model, whatever sheets it has. */
  static function exportIfc(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    editor.sheets.exported = "";
    if (files == null) {
      editor.reportSheetStatus("IFC export requires the desktop file chooser");
      return;
    }
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXON draft before exporting");
      return;
    }
    final plan = editor.plan;
    files.chooseExport("Export IFC", "Building.ifc", (path, error) -> {
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        // An edit in progress previews its shape in the same model.
        if (editor.plan != plan || editor.draft != editor.accepted || editor.live.building != plan.building) {
          editor.reportSheetStatus("The building changed. Start export again.");
          return;
        }
        switch saveIfc(editor, path) {
          case Ok():
            editor.reportSheetStatus("");
            final missing = leftOut(plan);
            editor.sheets.exported = "Saved " + path
              + (missing.length == 0 ? "" : ". The IFC file leaves out " + missing.join(", ") + ".");
          case Err(reason): editor.reportSheetStatus(reason);
        }
      }
    });
  }

  static function saveIfc(editor:ArchitectureSession, path:String):Result<Void, String> {
    if (!path.toLowerCase().endsWith(".ifc")) return Err("Choose an IFC filename");
    var content = "";
    try {
      content = dated(BuildingIfc.encode(editor.live), DateTime.now());
    } catch (error:Exception) {
      return Err("Cannot export IFC: " + error.message);
    }
    return switch Files.writeAtomicText(path, content) {
      case Ok(): Ok();
      case Err(error): Err("Cannot save IFC: " + error.describe());
    }
  }

  /**
   * The IFC text with the time of export in its header and owner history. `BuildingIfc` takes no time, so it writes the
   * start of 1970 in both. IFC times have whole seconds and no zone.
   */
  static function dated(content:String, time:DateTime):String {
    function once(text:String, from:String, to:String):String {
      final at = text.indexOf(from);
      if (at < 0) throw new Exception("The IFC text has no export time to set");
      return text.substr(0, at) + to + text.substr(at + from.length);
    }
    final header = once(content, "'1970-01-01T00:00:00'", "'" + time.toIso().substr(0, 19) + "'");
    return once(header, ",.ADDED.,$,$,$,0);", ",.ADDED.,$,$,$," + Math.floor(time.unixSeconds()) + ");");
  }

  /** What the building has that its IFC file does not. */
  static function leftOut(plan:Plan):Array<String> {
    final building = plan.building;
    final result:Array<String> = [];
    if (building.storeys.exists(s -> s.walls.exists(w -> w.cabinetRun != null))) result.push("cabinets");
    if (building.terrain != null) result.push("terrain");
    return result;
  }

  /** Fills a narrow dock and stops growing at `widest`. Fields side by side start from nothing, so they share evenly. */
  static function field(widest:Float):LayoutStyle {
    final s = new LayoutStyle {width = LayoutAxis.grow(0, widest, 1, 0), height = LayoutAxis.fixed(30)};
    return s;
  }

  public static function build(editor:ArchitectureSession, files:Null<SceneFileDialogs>):View {
    final settings = editor.sheets;
    final plan = editor.plan;
    final sheet = settings.current(plan);
    final rows:Array<Keyed> = [];
    // The card on an empty sheet has a button with the same text, so this one names its place.
    final set = new Button("Create drawing set", null, () -> settings.addSet(editor),
      accessibilityLabel: "Create drawing set from the Inspector");
    final stack = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(10, 10, 10, 10), childGap = 9};
    final bar = new LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
    function row(key:String, children:Array<Keyed>):Void rows.push(new Keyed(key, new Row(children, bar)));
    function report():Void {
      final status = editor.message != "" ? editor.message : settings.exported;
      // A saved file's path has no spaces to break at.
      if (status != "") rows.push(new Keyed("message",
        new Text(status, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final ifc = new Keyed("ifc", new Button("Export IFC", null, () -> exportIfc(editor, files)));
    if (sheet == null) {
      row("start", [
        new Keyed("new", new Button("New sheet", null, () -> settings.add(editor, false))),
        new Keyed("set", set),
        ifc
      ]);
      report();
      return new Column(rows, stack);
    }
    // Two fields that stay on one line, however narrow the dock.
    final pair = new LayoutStyle {width = LayoutAxis.grow(0, 260), childGap = 6};
    final edited = settings.edited(plan);
    final submit = (_:String) -> {
      _ = settings.settle(editor);
    };
    final wide = field(260);
    final half = field(127);
    rows.push(new Keyed("heading", new Text("Drawing sheet")));
    rows.push(new Keyed("title",
      new TextField(settings.title, s -> settings.title = s, wide, "Sheet title", placeholder: "Title",
      onSubmit: submit)));
    rows.push(new Keyed("paper", new Row([
      new Keyed("number",
        new TextField(settings.number, s -> settings.number = s, half, "Sheet number", placeholder: "Number",
        onSubmit: submit)),
      new Keyed("size",
        new Select<String>([for (p in ["A0", "A1", "A2", "A3", "A4"]) new SelectOption<String>(p, p, p)],
        settings.paper, s -> settings.paper = s, half, accessibilityLabel: "Paper size"))
    ], pair)));
    row("orientation", [new Keyed("turn",
      new Button(settings.portrait ? "Portrait" : "Landscape", null, () -> settings.portrait = !settings.portrait)),
      new Keyed("apply", new Button("Apply", null, () -> {
        _ = settings.settle(editor);
      }, enabled: edited, accessibilityLabel: "Apply sheet changes")),
        new Keyed("revert", new Button("Revert", null, () -> settings.revert(editor), enabled: edited,
        accessibilityLabel: "Revert sheet changes"))]);
    if (edited) rows.push(new Keyed("pending",
      new Text("Not applied yet. Switching sheets or exporting a PDF applies these changes.", null, null,
      TextStyleOverride.paragraph(TextWrap.Word))));
    row("manage", [
      new Keyed("set", set),
      new Keyed("duplicate", new Button("Duplicate", null, () -> settings.add(editor, true),
        accessibilityLabel: "Duplicate sheet")),
      new Keyed("delete",
        new Button("Delete sheet", null, () -> editor.create(SheetEdit.remove(plan, settings.active))))
    ]);
    rows.push(new Keyed("viewHeading", new Text("Place a view")));
    final options = [for (l in plan.levels) new SelectOption<String>(l.id, "Plan / " + l.label, l.id)];
    for (s in archkit.NamedSection.list(plan)) options.push(new SelectOption<String>(s.id, "Section / " + s.name,
      s.id));
    for (v in archkit.NamedElevation.list(plan)) options.push(new SelectOption<String>(v.id, "Elevation / " + v.name,
      v.id));
    for (s in plan.binding.value.schedule) {
      final id = s.header.id ?? "";
      options.push(new SelectOption<String>(id, "Schedule / " + s.header.labels[0], id));
    }
    final target = options.exists(o -> o.value == settings.target) ? settings.target : plan.levels[0].id;
    rows.push(new Keyed("source",
      new Select<String>(options, target, key -> settings.target = key, wide, accessibilityLabel: "View to place")));
    if (archkit.Schedules.find(plan, target) != null)
      rows.push(new Keyed("placeTable", new Button("Place schedule", null, () -> settings.size(editor, true, target))));
    else row("scale", [
      new Keyed("ratio", new Text("1 /")),
      new Keyed("scale", new TextField(settings.scale, s -> settings.scale = s, field(82), "Scale denominator")),
      new Keyed("place", new Button("Place", null, () -> settings.size(editor, true, target)))
    ]);
    // Above the viewport and export controls, so a refusal shows beside its cause in a short window.
    report();
    if (sheet.viewport.length > 0) {
      rows.push(new Keyed("viewportHeading", new Text("Selected viewport")));
      final items = [new SelectOption<String>("none", "Select a viewport", "")];
      var tableSelected = false;
      for (v in sheet.viewport) {
        final schedule = archkit.Schedules.find(plan, v.view);
        if (v.header.id == settings.selected) tableSelected = schedule != null;
        final label = schedule == null
          ? v.header.labels[0] + "   1:" + v.scale : "Schedule / " + schedule.header.labels[0];
        items.push(new SelectOption<String>(v.header.id ?? "", label, v.header.id ?? ""));
      }
      rows.push(new Keyed("viewports", new Select<String>(items, settings.selected,
        key -> settings.select(plan, key), wide, accessibilityLabel: "Viewport on sheet")));
      if (tableSelected) rows.push(new Keyed("removeTable", new Button("Remove schedule", null,
        () -> editor.create(SheetEdit.remove(plan, settings.selected)))));
      else if (settings.selected != "") row("edit", [
        new Keyed("rescale", new Button("Set scale", null, () -> settings.size(editor, false, target))),
        new Keyed("remove",
          new Button("Remove view", null, () -> editor.create(SheetEdit.remove(plan, settings.selected))))
      ]);
      final selected = sheet.viewport.find(v -> v.header.id == settings.selected);
      if (selected != null && plan.levels.exists(l -> l.id == selected.view)) {
        rows.push(new Keyed("dimensions",
          new Button(selected.dimensions ? "Hide dimension chains" : "Show dimension chains",
          null, () -> editor.create(SheetEdit.dimensions(plan, settings.selected, !selected.dimensions)))));
      }
      rows.push(new Keyed("snap",
        new Button(settings.snap ? "Snap on" : "Snap off", null, () -> settings.snap = !settings.snap)));
    }
    row("pdf", [
      new Keyed("single", new Button("Sheet PDF", null, () -> exportPdf(editor, files, false))),
      new Keyed("all", new Button("Set PDF", null, () -> exportPdf(editor, files, true))),
      ifc
    ]);
    final viewport = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
