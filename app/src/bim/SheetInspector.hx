package app.bim;

import app.drawing.SheetToolController.SheetAnnotationTool;
import app.project.SceneFileDialogs;
import archkit.Plan;
import archkit.SheetEdit;
import archkit.SheetExport;
import archkit.Sheets;
import bimkit.geometry.LiveModel;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Checkbox;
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
  /** Shared chooser, stale-draft guard, and off-thread dispatch for PDF, DXF, and batch ZIP sheet exports. */
  static function runSheetExport(editor:ArchitectureSession, files:Null<SceneFileDialogs>, formatName:String,
      dialogTitle:String, suggestedFile:String, requiredSuffix:String, progressLabel:String,
      work:(source:String, path:String, sourcePath:Null<String>) -> Result<Void, String>):Void {
    final settings = editor.sheets;
    if (settings.exporting) return;
    settings.exported = "";
    if (files == null) {
      editor.reportSheetStatus('$formatName export requires the desktop file chooser');
      return;
    }
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXON draft before exporting");
      return;
    }
    // The file must show what the form shows.
    if (!settings.settle(editor)) return;
    final dialogs = files;
    final plan = editor.plan;
    dialogs.chooseExport(dialogTitle, suggestedFile, (path, error) -> {
      if (settings.exporting) return;
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        if (editor.plan != plan || editor.draft != editor.accepted || settings.edited(plan)) {
          editor.reportSheetStatus("The drawing changed. Start export again.");
          return;
        }
        if (!path.toLowerCase().endsWith(requiredSuffix)) {
          editor.reportSheetStatus('Choose a $formatName filename');
          return;
        }
        editor.reportSheetStatus("");
        final source = editor.accepted;
        final sourcePath = editor.sourcePath;
        settings.export(dialogs, progressLabel, () -> work(source, path, sourcePath),
          result -> finish(editor, plan, path, [], result));
      }
    });
  }

  /** Writes the active sheet or the whole set. The editor stays usable while a worker does it. */
  static function exportPdf(editor:ArchitectureSession, files:Null<SceneFileDialogs>, all:Bool):Void {
    final id = all ? null : editor.sheets.active;
    runSheetExport(editor, files, "PDF", "Export PDF", all ? "Drawing set.pdf" : "Sheet.pdf", ".pdf",
      "Exporting PDF…", (source, path, sourcePath) -> savePdf(source, id, path, sourcePath));
  }

  static function loadPlanForExport(source:String, sourcePath:Null<String>):Result<Plan, String> {
    final ext = framingkit.authoring.FramingAuthoring.extension();
    if (sourcePath == null || sourcePath.trim() == "") return Plan.load(source, ext);
    return Plan.loadWithImports(source,
      target -> Files.readText(std.fs.Path.of(target)).mapErr(e -> '$e'), sourcePath.replace("\\", "/"), ext);
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function savePdf(source:String, id:Null<String>, path:String, ?sourcePath:String):Result<Void, String> {
    final ext = framingkit.authoring.FramingAuthoring.extension();
    try {
      return switch loadPlanForExport(source, sourcePath) {
        case Ok(plan): SheetExport.pdf(plan, id, path, ext);
        case Err(reason): Err("Cannot export PDF: " + reason);
      };
    } catch (error:Exception) {
      return Err("Cannot export PDF: " + error.message);
    }
  }

  /** Writes the active sheet as AutoCAD R12 DXF. The editor stays usable while a worker does it. */
  static function exportDxf(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    final id = editor.sheets.active;
    final sheet = editor.sheets.current(editor.plan);
    final suggested = sheet == null ? "Sheet.dxf" : '${sheet.number}.dxf';
    runSheetExport(editor, files, "DXF", "Export DXF", suggested, ".dxf", "Exporting DXF…",
      (source, path, sourcePath) -> saveDxf(source, id, path, sourcePath));
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function saveDxf(source:String, id:String, path:String, ?sourcePath:String):Result<Void, String> {
    final ext = framingkit.authoring.FramingAuthoring.extension();
    try {
      return switch loadPlanForExport(source, sourcePath) {
        case Ok(plan): SheetExport.dxf(plan, id, path, ext);
        case Err(reason): Err("Cannot export DXF: " + reason);
      };
    } catch (error:Exception) {
      return Err("Cannot export DXF: " + error.message);
    }
  }

  /** Writes one named PDF per sheet into a single ZIP archive via `SheetExport.review`. */
  static function exportBatchZip(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    final selection = editor.sheets.batchSheetIds(editor.plan);
    runSheetExport(editor, files, "ZIP", "Export batch PDF ZIP", "Drawing set.zip", ".zip", "Exporting batch ZIP…",
      (source, path, sourcePath) -> saveBatchZip(source, selection, path, sourcePath));
  }

  /** Runs on the worker, writing a batch PDF ZIP archive for `selection`. */
  static function saveBatchZip(source:String, selection:Array<String>, path:String,
      ?sourcePath:String):Result<Void, String> {
    final ext = framingkit.authoring.FramingAuthoring.extension();
    try {
      return switch loadPlanForExport(source, sourcePath) {
        case Ok(plan): SheetExport.review(plan, null, selection, ext).write(path);
        case Err(reason): Err("Cannot export batch ZIP: " + reason);
      };
    } catch (error:Exception) {
      return Err("Cannot export batch ZIP: " + error.message);
    }
  }

  /** Writes the building's model, whatever sheets it has. The editor stays usable while a worker does it. */
  static function exportIfc(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    final settings = editor.sheets;
    if (settings.exporting) return;
    settings.exported = "";
    if (files == null) {
      editor.reportSheetStatus("IFC export requires the desktop file chooser");
      return;
    }
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXON draft before exporting");
      return;
    }
    final dialogs = files;
    final plan = editor.plan;
    final framed = settings.steelFraming && BuildingIfc.hasFraming(plan.building);
    dialogs.chooseExport("Export IFC", "Building.ifc", (path, error) -> {
      if (settings.exporting) return;
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        // An edit in progress previews its shape in the same model.
        if (editor.plan != plan || editor.draft != editor.accepted || editor.live.building != plan.building) {
          editor.reportSheetStatus("The building changed. Start export again.");
          return;
        }
        if (!path.toLowerCase().endsWith(".ifc")) {
          editor.reportSheetStatus("Choose an IFC filename");
          return;
        }
        editor.reportSheetStatus("");
        final source = editor.accepted;
        final sourcePath = editor.sourcePath;
        settings.export(dialogs, "Exporting IFC…", () -> saveIfc(source, path, framed, sourcePath),
          result -> finish(editor, plan, path, leftOut(plan, framed), result));
      }
    });
  }

  /** Reports a finished export of `plan`. `missing` is what the building has that its IFC file does not. */
  static function finish(editor:ArchitectureSession, plan:Plan, path:String, missing:Array<String>,
      result:Result<Void, String>):Void {
    switch result {
      case Ok():
        var text = "Saved " + path;
        if (missing.length > 0) text += ". The IFC file leaves out " + missing.join(", ") + ".";
        if (editor.plan != plan) text += (missing.length > 0 ? "" : ".") + " It does not have your later changes.";
        editor.sheets.exported = text;
        // Another tool shows only the session's status.
        if (editor.tool != "Sheet" && editor.message == "") editor.reportSheetStatus(text);
      case Err(reason): editor.reportSheetStatus(reason);
    }
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function saveIfc(source:String, path:String, framed:Bool, ?sourcePath:String):Result<Void, String> {
    try {
      final plan = switch loadPlanForExport(source, sourcePath) {
        case Ok(loaded): loaded;
        case Err(reason): return Err("Cannot export IFC: " + reason);
      };
      final live = new LiveModel(plan.building);
      defer live.close();
      // IFC times have whole seconds and no zone.
      final iso = DateTime.now().toIso();
      final isoBytes = iso.utf8Bytes();
      final time = isoBytes.length <= 19 ? iso : iso.slice(iso.startIndex(), isoBytes.textIndex(19));
      final content = BuildingIfc.encode(live, timestamp: time, withFraming: framed);
      return switch Files.writeAtomicText(path, content) {
        case Ok(): Ok();
        case Err(error): Err("Cannot save IFC: " + error.describe());
      }
    } catch (error:Exception) {
      return Err("Cannot export IFC: " + error.message);
    }
  }

  /** What the building has that its IFC file does not. */
  static function leftOut(plan:Plan, framed:Bool):Array<String> {
    final building = plan.building;
    final result:Array<String> = [];
    if (!framed && BuildingIfc.hasFraming(building)) result.push("steel framing");
    if (building.storeys.exists(s -> s.walls.exists(w -> w.cabinetRun != null))) result.push("cabinets");
    if (building.terrain != null) result.push("terrain");
    return result;
  }

  /** Fills a narrow dock and stops growing at `widest`. Fields side by side start from nothing, so they share evenly. */
  static function field(widest:Float):LayoutStyle {
    final s = new LayoutStyle {width = LayoutAxis.grow(0, widest, 1, 0), height = LayoutAxis.fixed(30)};
    return s;
  }

  static function barStyle():LayoutStyle {
    return new LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
  }

  static function pushRow(rows:Array<Keyed>, key:String, children:Array<Keyed>):Void {
    rows.push(new Keyed(key, new Row(children, barStyle())));
  }

  // A saved file's path has no spaces to break at.
  static function pushNote(rows:Array<Keyed>, key:String, text:String):Void {
    if (text != "") {
      rows.push(new Keyed(key,
        new Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
  }

  static function appendExportNotes(settings:SheetSettings, plan:Plan, rows:Array<Keyed>):Void {
    pushNote(rows, "exported", settings.exporting ? settings.exportLabel : settings.exported);
    if (BuildingIfc.hasFraming(plan.building)) {
      rows.push(new Keyed("steelFraming",
        new Checkbox("Include steel framing", settings.steelFraming, on -> settings.steelFraming = on,
        enabled: !settings.exporting)));
    }
  }

  static function appendSheetForm(editor:ArchitectureSession, settings:SheetSettings, plan:Plan, setButton:Button,
      rows:Array<Keyed>):Void {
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
    rows.push(new Keyed("status",
      new TextField(settings.status, s -> settings.status = s, wide, "Status", placeholder: "e.g. For permit",
      onSubmit: submit)));
    rows.push(new Keyed("authors", new Row([
      new Keyed("drawnBy",
        new TextField(settings.drawnBy, s -> settings.drawnBy = s, half, "Drawn by", placeholder: "Drawn by",
        onSubmit: submit)),
      new Keyed("checkedBy",
        new TextField(settings.checkedBy, s -> settings.checkedBy = s, half, "Checked by", placeholder: "Checked by",
        onSubmit: submit))
    ], pair)));
    pushRow(rows, "orientation", [new Keyed("turn",
      new Button(settings.portrait ? "Portrait" : "Landscape", null, () -> settings.portrait = !settings.portrait)),
      new Keyed("apply", new Button("Apply", null, () -> {
        _ = settings.settle(editor);
      }, enabled: edited, accessibilityLabel: "Apply sheet changes")),
        new Keyed("revert", new Button("Revert", null, () -> settings.revert(editor), enabled: edited,
        accessibilityLabel: "Revert sheet changes"))]);
    if (edited) {
      rows.push(new Keyed("pending",
        new Text("Not applied yet. Switching sheets or exporting a PDF applies these changes.", null, null,
        TextStyleOverride.paragraph(TextWrap.Word))));
    }
    pushRow(rows, "manage", [
      new Keyed("set", setButton),
      new Keyed("duplicate", new Button("Duplicate", null, () -> settings.add(editor, true),
        accessibilityLabel: "Duplicate sheet")),
      new Keyed("delete",
        new Button("Delete sheet", null, () -> editor.create(SheetEdit.remove(plan, settings.active))))
    ]);
  }

  static function appendRevisionSection(editor:ArchitectureSession, settings:SheetSettings,
      sheet:archkit.BuildingInput.SheetInput, rows:Array<Keyed>):Void {
    final pair = new LayoutStyle {width = LayoutAxis.grow(0, 260), childGap = 6};
    final half = field(127);
    final wide = field(260);
    rows.push(new Keyed("revHeading", new Text('Revisions (${sheet.revision.length})')));
    for (i in 0...sheet.revision.length) {
      final rev = sheet.revision[i];
      pushNote(rows, 'rev-$i', '${rev.header.labels[0]} · ${rev.date} · ${rev.description}');
    }
    rows.push(new Keyed("revMeta", new Row([
      new Keyed("revCode",
        new TextField(settings.revCode, s -> settings.revCode = s, half, "Revision code", placeholder: "e.g. A")),
      new Keyed("revDate",
        new TextField(settings.revDate, s -> settings.revDate = s, half, "Date", placeholder: "YYYY-MM-DD"))
    ], pair)));
    rows.push(new Keyed("revDesc",
      new TextField(settings.revDescription, s -> settings.revDescription = s, wide, "Revision description",
      placeholder: "Description", onSubmit: _ -> {
        _ = settings.stampRevision(editor);
      })));
    pushRow(rows, "revAction", [new Keyed("stampRev", new Button("Stamp revision", null, () -> {
      _ = settings.stampRevision(editor);
    }))]);
  }

  static function appendReviewSection(settings:SheetSettings, plan:Plan, rows:Array<Keyed>):Void {
    final report = settings.review(plan, false);
    if (report.errors.length == 0 && report.warnings.length == 0) return;
    rows.push(new Keyed("reviewHeading", new Text("Pre-export review")));
    for (i in 0...report.errors.length) pushNote(rows, 'review-err-$i', "Error · " + report.errors[i]);
    for (i in 0...report.warnings.length) pushNote(rows, 'review-warn-$i', "Warning · " + report.warnings[i]);
  }

  static function appendPlaceViewControls(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      rows:Array<Keyed>):String {
    rows.push(new Keyed("viewHeading", new Text("Place a view")));
    final options = [for (l in plan.levels) new SelectOption<String>(l.id, "Plan / " + l.label, l.id)];
    if (plan.building.roofs.length > 0)
      options.push(new SelectOption<String>(Sheets.roofPlanView, "Plan / Roof plan", Sheets.roofPlanView));
    for (s in archkit.NamedSection.list(plan))
      options.push(new SelectOption<String>(s.id, "Section / " + s.name, s.id));
    for (v in archkit.NamedElevation.list(plan))
      options.push(new SelectOption<String>(v.id, "Elevation / " + v.name, v.id));
    for (s in plan.binding.value.schedule) {
      final id = s.header.id ?? "";
      options.push(new SelectOption<String>(id, "Schedule / " + s.header.labels[0], id));
    }
    options.push(new SelectOption<String>(Sheets.registerView, "Table / Drawing register", Sheets.registerView));
    final target = options.exists(o -> o.value == settings.target) ? settings.target : plan.levels[0].id;
    rows.push(new Keyed("source",
      new Select<String>(options, target, key -> settings.target = key, field(260),
      accessibilityLabel: "View to place")));
    if (Sheets.isTable(plan, target)) {
      rows.push(new Keyed("placeTable", new Button(target == Sheets.registerView ? "Place drawing register"
        : "Place schedule", null, () -> settings.size(editor, true, target))));
    }
    else {
      pushRow(rows, "scale", [
        new Keyed("ratio", new Text("1 /")),
        new Keyed("scale", new TextField(settings.scale, s -> settings.scale = s, field(82), "Scale denominator")),
        new Keyed("place", new Button("Place", null, () -> settings.size(editor, true, target)))
      ]);
    }
    return target;
  }

  static function appendDraftingToolsSection(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      sheet:archkit.BuildingInput.SheetInput, rows:Array<Keyed>):Void {
    final count = sheet.assocDim.length + sheet.detail.length + sheet.sectionCut.length;
    if (sheet.viewport.length == 0 && count == 0) return;
    rows.push(new Keyed("draftingHeading", new Text(count > 0 ? 'Drafting tools ($count)' : "Drafting tools")));
    final buttons:Array<Keyed> = [
      new Keyed("tool-select", new Button("Select", null, () -> settings.setTool(SheetAnnotationTool.Select), null,
        settings.tool == SheetAnnotationTool.Select ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("tool-dim", new Button("Snap dim", null, () -> settings.setTool(SheetAnnotationTool.SnappedDim),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.SnappedDim ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      new Keyed("tool-detail", new Button("Detail", null, () -> settings.setTool(SheetAnnotationTool.Detail),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.Detail ? ButtonVariant.Primary : ButtonVariant.Secondary))
    ];
    if (count > 0) {
      buttons.push(new Keyed("tool-clear", new Button('Clear annotations ($count)', null, () -> {
        settings.pendingDimStart = null;
        _ = editor.create(SheetEdit.clearAnnotations(plan, settings.active));
      })));
    }
    pushRow(rows, "draftingTools", buttons);
  }

  static function appendViewportControls(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      sheet:archkit.BuildingInput.SheetInput, target:String, rows:Array<Keyed>):Void {
    if (sheet.viewport.length == 0) return;
    rows.push(new Keyed("viewportHeading", new Text("Selected viewport")));
    final items = [new SelectOption<String>("none", "Select a viewport", "")];
    var tableSelected = false;
    var registerSelected = false;
    for (v in sheet.viewport) {
      final isRegister = v.view == Sheets.registerView;
      final schedule = isRegister ? null : archkit.Schedules.find(plan, v.view);
      if (v.header.id == settings.selected) {
        registerSelected = isRegister;
        tableSelected = isRegister || schedule != null;
      }
      final label = isRegister ? "Table / Drawing register"
        : schedule == null ? v.header.labels[0] + "   1:" + v.scale : "Schedule / " + schedule.header.labels[0];
      items.push(new SelectOption<String>(v.header.id ?? "", label, v.header.id ?? ""));
    }
    rows.push(new Keyed("viewports", new Select<String>(items, settings.selected, key -> settings.select(plan, key),
      field(260), accessibilityLabel: "Viewport on sheet")));
    if (tableSelected) {
      rows.push(new Keyed("removeTable",
        new Button(registerSelected ? "Remove drawing register" : "Remove schedule", null,
        () -> editor.create(SheetEdit.remove(plan, settings.selected)))));
    }
    else if (settings.selected != "") {
      pushRow(rows, "edit", [
        new Keyed("rescale", new Button("Set scale", null, () -> settings.size(editor, false, target))),
        new Keyed("remove",
          new Button("Remove view", null, () -> editor.create(SheetEdit.remove(plan, settings.selected))))
      ]);
    }
    final selected = sheet.viewport.find(v -> v.header.id == settings.selected);
    if (selected != null && plan.levels.exists(l -> l.id == selected.view)) {
      pushRow(rows, "planDims", [
        new Keyed("dimensions",
          new Button(selected.dimensions ? "Hide dimension chains" : "Show dimension chains", null,
          () -> editor.create(SheetEdit.dimensions(plan, settings.selected, !selected.dimensions)))),
        new Keyed("pinnedDims",
          new Button(selected.pinnedDimensions ? "Hide pinned wall dims" : "Show pinned wall dims", null,
          () -> editor.create(SheetEdit.pinnedDimensions(plan, settings.selected, !selected.pinnedDimensions))))
      ]);
    }
    rows.push(new Keyed("snap",
      new Button(settings.snap ? "Snap on" : "Snap off", null, () -> settings.snap = !settings.snap)));
  }

  public static function build(editor:ArchitectureSession, files:Null<SceneFileDialogs>):View {
    final settings = editor.sheets;
    final plan = editor.plan;
    final sheet = settings.current(plan);
    final rows:Array<Keyed> = [];
    // The card on an empty sheet has a button with the same text, so this one names its place.
    final setButton = new Button("Create drawing set", null, () -> settings.addSet(editor),
      accessibilityLabel: "Create drawing set from the Inspector");
    final stack = new LayoutStyle {width = LayoutAxis.stretch(), padding = new Insets(10, 10, 10, 10), childGap = 9};
    final ifc = new Keyed("ifc",
      new Button("Export IFC", null, () -> exportIfc(editor, files), enabled: !settings.exporting));
    if (sheet == null) {
      pushRow(rows, "start", [
        new Keyed("new", new Button("New sheet", null, () -> settings.add(editor, false))),
        new Keyed("set", setButton)
      ]);
      pushNote(rows, "message", editor.message);
      appendExportNotes(settings, plan, rows);
      pushRow(rows, "export", [ifc]);
      return new Column(rows, stack);
    }
    appendSheetForm(editor, settings, plan, setButton, rows);
    appendRevisionSection(editor, settings, sheet, rows);
    final target = appendPlaceViewControls(editor, settings, plan, rows);
    // Above the viewport and export controls, so a refusal shows beside its cause in a short window.
    pushNote(rows, "message", editor.message);
    appendDraftingToolsSection(editor, settings, plan, sheet, rows);
    appendViewportControls(editor, settings, plan, sheet, target, rows);
    appendReviewSection(settings, plan, rows);
    appendExportNotes(settings, plan, rows);
    pushRow(rows, "pdf", [
      new Keyed("single",
        new Button("Sheet PDF", null, () -> exportPdf(editor, files, false), enabled: !settings.exporting)),
      new Keyed("all", new Button("Set PDF", null, () -> exportPdf(editor, files, true), enabled: !settings.exporting)),
      new Keyed("batch",
        new Button("Batch ZIP", null, () -> exportBatchZip(editor, files), enabled: !settings.exporting)),
      new Keyed("dxf", new Button("Sheet DXF", null, () -> exportDxf(editor, files), enabled: !settings.exporting)),
      ifc
    ]);
    final viewport = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return new ScrollView(new Column(rows, stack), viewport);
  }
}
