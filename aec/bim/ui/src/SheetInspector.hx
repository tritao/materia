package materia.bim.ui;

import app.core.project.SceneFileDialogs;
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
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.arch.BuildingExtension;
import materia.arch.Plan;
import materia.arch.SheetEdit;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.bim.IfcExporter;
import materia.bim.IfcExporter.IfcExportOptions;
import materia.bim.geometry.LiveModel;
import materia.bim.ui.BimCapabilities.BuildingIfcContributor;
import materia.drawing.ui.SheetToolController.SheetAnnotationTool;
import std.Exception;
import std.fs.Files;
import std.time.DateTime;

private typedef SheetExportDialog = {
  final formatName:String;
  final dialogTitle:String;
  final suggestedFile:String;
  final requiredSuffix:String;
  final progressLabel:String;
}

class SheetInspector {
  /** Shared chooser, stale-draft guard, and off-thread dispatch for PDF, DXF, and batch ZIP sheet exports. */
  static function runSheetExport(editor:ArchitectureSession, files:Null<SceneFileDialogs>, dialog:SheetExportDialog,
      work:(source:String, extensions:Array<BuildingExtension>, path:String,
    sourcePath:Null<String>) -> Result<Void, String>):Void {
    final settings = editor.sheets;
    if (settings.exporting) return;
    settings.exported = "";
    if (files == null) {
      editor.reportSheetStatus('${dialog.formatName} export requires a file chooser');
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
    dialogs.chooseExport(dialog.dialogTitle, dialog.suggestedFile, (path, error) -> {
      if (settings.exporting) return;
      if (error != null) editor.reportSheetStatus(error);
      else if (path != null) {
        if (editor.plan != plan || editor.draft != editor.accepted || settings.edited(plan)) {
          editor.reportSheetStatus("The drawing changed. Start export again.");
          return;
        }
        if (!path.toLowerCase().endsWith(dialog.requiredSuffix)) {
          editor.reportSheetStatus('Choose a ${dialog.formatName} filename');
          return;
        }
        editor.reportSheetStatus("");
        final source = editor.accepted;
        final sourcePath = editor.sourcePath;
        final extensions = plan.extensions;
        settings.export(dialogs, dialog.progressLabel, () -> work(source, extensions, path, sourcePath),
          result -> finish(editor, plan, path, [], result));
      }
    });
  }

  /** Writes the active sheet or the whole set. The editor stays usable while a worker does it. */
  static function exportPdf(editor:ArchitectureSession, files:Null<SceneFileDialogs>, all:Bool):Void {
    final id = all ? null : editor.sheets.active;
    runSheetExport(editor, files, {
      formatName: "PDF",
      dialogTitle: "Export PDF",
      suggestedFile: all ? "Drawing set.pdf" : "Sheet.pdf",
      requiredSuffix: ".pdf",
      progressLabel: "Exporting PDF…"
    }, (source, extensions, path, sourcePath) -> savePdf(source, extensions, id, path, sourcePath));
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function savePdf(source:String, extensions:Array<BuildingExtension>, id:Null<String>, path:String,
      ?sourcePath:String):Result<Void, String> {
    try {
      return switch ArchitectureDocumentOps.loadPlan(source, sourcePath, extensions) {
        case Ok(plan): SheetExport.pdf(plan, id, path);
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
    runSheetExport(editor, files, {
      formatName: "DXF",
      dialogTitle: "Export DXF",
      suggestedFile: suggested,
      requiredSuffix: ".dxf",
      progressLabel: "Exporting DXF…"
    }, (source, extensions, path, sourcePath) -> saveDxf(source, extensions, id, path, sourcePath));
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function saveDxf(source:String, extensions:Array<BuildingExtension>, id:String, path:String,
      ?sourcePath:String):Result<Void, String> {
    try {
      return switch ArchitectureDocumentOps.loadPlan(source, sourcePath, extensions) {
        case Ok(plan): SheetExport.dxf(plan, id, path);
        case Err(reason): Err("Cannot export DXF: " + reason);
      };
    } catch (error:Exception) {
      return Err("Cannot export DXF: " + error.message);
    }
  }

  /** Writes one named PDF per sheet into a single ZIP archive via `SheetExport.review`. */
  static function exportBatchZip(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    final selection = editor.sheets.batchSheetIds(editor.plan);
    runSheetExport(editor, files, {
      formatName: "ZIP",
      dialogTitle: "Export batch PDF ZIP",
      suggestedFile: "Drawing set.zip",
      requiredSuffix: ".zip",
      progressLabel: "Exporting batch ZIP…"
    }, (source, extensions, path, sourcePath) -> saveBatchZip(source, extensions, selection, path, sourcePath));
  }

  /** Runs on the worker, writing a batch PDF ZIP archive for `selection`. */
  static function saveBatchZip(source:String, extensions:Array<BuildingExtension>, selection:Array<String>, path:String,
      ?sourcePath:String):Result<Void, String> {
    try {
      return switch ArchitectureDocumentOps.loadPlan(source, sourcePath, extensions) {
        case Ok(plan): SheetExport.review(plan, null, selection).write(path);
        case Err(reason): Err("Cannot export batch ZIP: " + reason);
      };
    } catch (error:Exception) {
      return Err("Cannot export batch ZIP: " + error.message);
    }
  }

  /** Shared chooser, stale-draft guard, and off-thread dispatch for pure-data and OCCT IFC exports. */
  static function runIfcExport(editor:ArchitectureSession, files:Null<SceneFileDialogs>,
      options:{dialogTitle:String, progressLabel:String, framed:Bool},
      work:(source:String, extensions:Array<BuildingExtension>, path:String,
    sourcePath:Null<String>) -> Result<Void, String>):Void {
    final settings = editor.sheets;
    if (settings.exporting) return;
    settings.exported = "";
    if (files == null) {
      editor.reportSheetStatus("IFC export requires a file chooser");
      return;
    }
    if (editor.draft != editor.accepted) {
      editor.reportSheetStatus("Apply or revert the HXON draft before exporting");
      return;
    }
    final dialogs = files;
    final plan = editor.plan;
    dialogs.chooseExport(options.dialogTitle, "Building.ifc", (path, error) -> {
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
        final extensions = plan.extensions;
        settings.export(dialogs, options.progressLabel, () -> work(source, extensions, path, sourcePath),
          result -> finish(editor, plan, path,
          leftOut(plan, options.framed, BimCapabilities.ifcEncoder(editor.workbenches)), result));
      }
    });
  }

  /** Instant pure-data, Wasm-safe architectural IFC4 export (no OCCT solid compilation). */
  static function exportQuickIfc(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    runIfcExport(editor, files, {
      dialogTitle: "Export Fast IFC4",
      progressLabel: "Exporting Fast IFC4…",
      framed: false
    }, (source, extensions, path, sourcePath) -> saveQuickIfc(source, extensions, path, sourcePath));
  }

  /** Writes the building's full OCCT model (with optional steel framing). The editor stays usable while a worker does it. */
  static function exportIfc(editor:ArchitectureSession, files:Null<SceneFileDialogs>):Void {
    final encoder = BimCapabilities.ifcEncoder(editor.workbenches);
    // Without a kit that models the building's solids there is only the architectural file.
    if (encoder == null) return exportQuickIfc(editor, files);
    final framed = editor.sheets.steelFraming && encoder.hasFraming(editor.plan.building);
    runIfcExport(editor, files, {
      dialogTitle: "Export IFC",
      progressLabel: "Exporting IFC…",
      framed: framed
    }, (source, extensions, path, sourcePath) -> saveIfc(source, extensions, path, framed, encoder, sourcePath));
  }

  static function ifcTimestamp():String {
    // IFC times have whole seconds and no zone.
    final iso = DateTime.now().toIso();
    final isoBytes = iso.utf8Bytes();
    return isoBytes.length <= 19 ? iso : iso.slice(iso.startIndex(), isoBytes.textIndex(19));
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

  /** Pure-data, Wasm-safe architectural IFC4 export via `materia.bim.IfcExporter`. */
  static function saveQuickIfc(source:String, extensions:Array<BuildingExtension>, path:String,
      ?sourcePath:String):Result<Void, String> {
    if (!path.toLowerCase().endsWith(".ifc")) return Err("Choose a filename ending in .ifc");
    try {
      final plan = switch ArchitectureDocumentOps.loadPlan(source, sourcePath, extensions) {
        case Ok(loaded): loaded;
        case Err(reason): return Err("Cannot export IFC: " + reason);
      };
      final content = switch IfcExporter.exportBuilding(plan.building, IfcExportOptions(timestamp: ifcTimestamp())) {
        case Ok(ifcText): ifcText;
        case Err(reason): return Err("Cannot export IFC: " + reason);
      };
      return switch Files.writeAtomicText(path, content) {
        case Ok(): Ok();
        case Err(error): Err("Cannot save IFC: " + error.describe());
      };
    } catch (error:Exception) {
      return Err("Cannot export IFC: " + error.message);
    }
  }

  /** Runs on the worker, so it takes only values that no edit changes. */
  static function saveIfc(source:String, extensions:Array<BuildingExtension>, path:String, framed:Bool,
      encoder:BuildingIfcContributor, ?sourcePath:String):Result<Void, String> {
    try {
      final plan = switch ArchitectureDocumentOps.loadPlan(source, sourcePath, extensions) {
        case Ok(loaded): loaded;
        case Err(reason): return Err("Cannot export IFC: " + reason);
      };
      final live = LiveModel(plan.building);
      defer live.close();
      final content = encoder.encode(live, ifcTimestamp(), framed);
      return switch Files.writeAtomicText(path, content) {
        case Ok(): Ok();
        case Err(error): Err("Cannot save IFC: " + error.describe());
      }
    } catch (error:Exception) {
      return Err("Cannot export IFC: " + error.message);
    }
  }

  /** What the building has that its IFC file does not. */
  static function leftOut(plan:Plan, framed:Bool, encoder:Null<BuildingIfcContributor>):Array<String> {
    final building = plan.building;
    final result:Array<String> = [];
    if (!framed && encoder?.hasFraming(building) == true) result.push("steel framing");
    if (building.storeys.exists(s -> s.walls.exists(w -> w.hasCabinets()))) result.push("cabinets");
    if (building.terrain != null) result.push("terrain");
    return result;
  }

  /** Fills a narrow dock and stops growing at `widest`. Fields side by side start from nothing, so they share evenly. */
  static function field(widest:Float):LayoutStyle {
    final s = LayoutStyle {width = LayoutAxis.grow(0, widest, 1, 0), height = LayoutAxis.fixed(30)};
    return s;
  }

  static function barStyle():LayoutStyle {
    return LayoutStyle {width = LayoutAxis.grow(), childGap = 6, rowGap = 6, wrapMode = LayoutWrapMode.Wrap};
  }

  static function pushRow(rows:Array<Keyed>, key:String, children:Array<Keyed>):Void {
    rows.push(Keyed(key, Row(children, barStyle())));
  }

  // A saved file's path has no spaces to break at.
  static function pushNote(rows:Array<Keyed>, key:String, text:String):Void {
    if (text != "") {
      rows.push(Keyed(key,
        Text(text, null, null, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
  }

  static function appendExportNotes(settings:SheetSettings, plan:Plan, encoder:Null<BuildingIfcContributor>,
      rows:Array<Keyed>):Void {
    pushNote(rows, "exported", settings.exporting ? settings.exportLabel : settings.exported);
    if (encoder?.hasFraming(plan.building) == true) {
      rows.push(Keyed("steelFraming",
        Checkbox("Include steel framing", settings.steelFraming, on -> settings.steelFraming = on,
        enabled: !settings.exporting)));
    }
  }

  static function appendSheetForm(editor:ArchitectureSession, settings:SheetSettings, plan:Plan, setButton:Button,
      rows:Array<Keyed>):Void {
    // Two fields that stay on one line, however narrow the dock.
    final pair = LayoutStyle {width = LayoutAxis.grow(0, 260), childGap = 6};
    final edited = settings.edited(plan);
    final submit = (_:String) -> {
      _ = settings.settle(editor);
    };
    final wide = field(260);
    final half = field(127);
    rows.push(Keyed("heading", Text("Drawing sheet")));
    rows.push(Keyed("title",
      TextField(settings.title, s -> settings.title = s, wide, "Sheet title", placeholder: "Title",
      onSubmit: submit)));
    rows.push(Keyed("paper", Row([
      Keyed("number",
        TextField(settings.number, s -> settings.number = s, half, "Sheet number", placeholder: "Number",
        onSubmit: submit)),
      Keyed("size",
        Select<String>([for (p in ["A0", "A1", "A2", "A3", "A4"]) SelectOption<String>(p, p, p)],
        settings.paper, s -> settings.paper = s, half, accessibilityLabel: "Paper size"))
    ], pair)));
    rows.push(Keyed("status",
      TextField(settings.status, s -> settings.status = s, wide, "Status", placeholder: "e.g. For permit",
      onSubmit: submit)));
    rows.push(Keyed("authors", Row([
      Keyed("drawnBy",
        TextField(settings.drawnBy, s -> settings.drawnBy = s, half, "Drawn by", placeholder: "Drawn by",
        onSubmit: submit)),
      Keyed("checkedBy",
        TextField(settings.checkedBy, s -> settings.checkedBy = s, half, "Checked by", placeholder: "Checked by",
        onSubmit: submit))
    ], pair)));
    pushRow(rows, "orientation", [Keyed("turn",
      Button(settings.portrait ? "Portrait" : "Landscape", null, () -> settings.portrait = !settings.portrait)),
      Keyed("apply", Button("Apply", null, () -> {
        _ = settings.settle(editor);
      }, enabled: edited, accessibilityLabel: "Apply sheet changes")),
        Keyed("revert", Button("Revert", null, () -> settings.revert(editor), enabled: edited,
        accessibilityLabel: "Revert sheet changes"))]);
    if (edited) {
      rows.push(Keyed("pending",
        Text("Not applied yet. Switching sheets or exporting a PDF applies these changes.", null, null,
        TextStyleOverride.paragraph(TextWrap.Word))));
    }
    pushRow(rows, "manage", [
      Keyed("set", setButton),
      Keyed("duplicate", Button("Duplicate", null, () -> settings.add(editor, true),
        accessibilityLabel: "Duplicate sheet")),
      Keyed("delete",
        Button("Delete sheet", null, () -> editor.create(SheetEdit.remove(plan, settings.active))))
    ]);
  }

  static function appendRevisionSection(editor:ArchitectureSession, settings:SheetSettings,
      sheet:materia.arch.BuildingSheetInput.SheetInput, rows:Array<Keyed>):Void {
    final pair = LayoutStyle {width = LayoutAxis.grow(0, 260), childGap = 6};
    final half = field(127);
    final wide = field(260);
    rows.push(Keyed("revHeading", Text('Revisions (${sheet.revision.length})')));
    for (i in 0...sheet.revision.length) {
      final rev = sheet.revision[i];
      pushNote(rows, 'rev-$i', '${rev.header.labels[0]} · ${rev.date} · ${rev.description}');
    }
    rows.push(Keyed("revMeta", Row([
      Keyed("revCode",
        TextField(settings.revCode, s -> settings.revCode = s, half, "Revision code", placeholder: "e.g. A")),
      Keyed("revDate",
        TextField(settings.revDate, s -> settings.revDate = s, half, "Date", placeholder: "YYYY-MM-DD"))
    ], pair)));
    rows.push(Keyed("revDesc",
      TextField(settings.revDescription, s -> settings.revDescription = s, wide, "Revision description",
      placeholder: "Description", onSubmit: _ -> {
        _ = settings.stampRevision(editor);
      })));
    pushRow(rows, "revAction", [Keyed("stampRev", Button("Stamp revision", null, () -> {
      _ = settings.stampRevision(editor);
    }))]);
  }

  static function appendReviewSection(settings:SheetSettings, plan:Plan, rows:Array<Keyed>):Void {
    final report = settings.review(plan, false);
    if (report.errors.length == 0 && report.warnings.length == 0) return;
    rows.push(Keyed("reviewHeading", Text("Pre-export review")));
    for (i in 0...report.errors.length) pushNote(rows, 'review-err-$i', "Error · " + report.errors[i]);
    for (i in 0...report.warnings.length) pushNote(rows, 'review-warn-$i', "Warning · " + report.warnings[i]);
  }

  static function appendPlaceViewControls(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      rows:Array<Keyed>):String {
    rows.push(Keyed("viewHeading", Text("Place a view")));
    final options = [for (l in plan.levels) SelectOption<String>(l.id, "Plan / " + l.label, l.id)];
    if (plan.building.roofs.length > 0)
      options.push(SelectOption<String>(Sheets.roofPlanView, "Plan / Roof plan", Sheets.roofPlanView));
    for (s in materia.arch.NamedSection.list(plan))
      options.push(SelectOption<String>(s.id, "Section / " + s.name, s.id));
    for (v in materia.arch.NamedElevation.list(plan))
      options.push(SelectOption<String>(v.id, "Elevation / " + v.name, v.id));
    for (s in plan.binding.value.schedule) {
      final id = s.header.id ?? "";
      options.push(SelectOption<String>(id, "Schedule / " + s.header.labels[0], id));
    }
    options.push(SelectOption<String>(Sheets.registerView, "Table / Drawing register", Sheets.registerView));
    final target = options.exists(o -> o.value == settings.target) ? settings.target : plan.levels[0].id;
    rows.push(Keyed("source",
      Select<String>(options, target, key -> settings.target = key, field(260),
      accessibilityLabel: "View to place")));
    if (Sheets.isTable(plan, target)) {
      rows.push(Keyed("placeTable", Button(target == Sheets.registerView ? "Place drawing register"
        : "Place schedule", null, () -> settings.size(editor, true, target))));
    }
    else {
      pushRow(rows, "scale", [
        Keyed("ratio", Text("1 /")),
        Keyed("scale", TextField(settings.scale, s -> settings.scale = s, field(82), "Scale denominator")),
        Keyed("place", Button("Place", null, () -> settings.size(editor, true, target)))
      ]);
    }
    return target;
  }

  static function appendDraftingToolsSection(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      sheet:materia.arch.BuildingSheetInput.SheetInput, rows:Array<Keyed>):Void {
    final count = sheet.assocDim.length + sheet.detail.length + sheet.sectionCut.length + sheet.sheetBalloon.length;
    if (sheet.viewport.length == 0 && count == 0) return;
    rows.push(Keyed("draftingHeading", Text(count > 0 ? 'Drafting tools ($count)' : "Drafting tools")));
    final buttons:Array<Keyed> = [
      Keyed("tool-select", Button("Select", null, () -> settings.setTool(SheetAnnotationTool.Select), null,
        settings.tool == SheetAnnotationTool.Select ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      Keyed("tool-dim", Button("Snap dim", null, () -> settings.setTool(SheetAnnotationTool.SnappedDim),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.SnappedDim ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      Keyed("tool-section", Button("Section cut", null, () -> settings.setTool(SheetAnnotationTool.SectionCut),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.SectionCut ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      Keyed("tool-detail", Button("Detail", null, () -> settings.setTool(SheetAnnotationTool.Detail),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.Detail ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      Keyed("tool-balloon", Button("Balloon", null, () -> settings.setTool(SheetAnnotationTool.Balloon),
        sheet.viewport.length > 0,
        settings.tool == SheetAnnotationTool.Balloon ? ButtonVariant.Primary : ButtonVariant.Secondary)),
      // The full name does not fit the docked inspector at 900x720.
      Keyed("tool-autotag",
        Tooltip(Button("Auto-tag", null, () -> settings.autoTag(editor), settings.tagViews(plan).length > 0),
        Text("Auto-tag openings & cabinets"), placement: TooltipPlacement.Below))
    ];
    final kind = settings.selectedAnnotationKind;
    if (kind != null) {
      final name = switch kind {
        case AssocDim: "dimension";
        case DetailCallout: "detail";
        case SectionCut: "section cut";
        case Balloon: "balloon";
      };
      buttons.push(Keyed("tool-delete", Button("Delete selected " + name, null, () -> {
        _ = settings.removeSelectedAnnotation(editor);
      })));
    }
    if (count > 0) {
      buttons.push(Keyed("tool-clear", Button('Clear annotations ($count)', null, () -> {
        settings.pendingStart = null;
        _ = editor.create(SheetEdit.clearAnnotations(plan, settings.active));
      })));
    }
    pushRow(rows, "draftingTools", buttons);
    if (settings.tool == SheetAnnotationTool.Balloon) {
      rows.push(Keyed("balloonItem", TextField(settings.balloonItem, s -> settings.balloonItem = s, field(260),
        "Balloon text", placeholder: "Balloon text, or blank for the next number")));
    }
  }

  static function appendViewportControls(editor:ArchitectureSession, settings:SheetSettings, plan:Plan,
      sheet:materia.arch.BuildingSheetInput.SheetInput, target:String, rows:Array<Keyed>):Void {
    if (sheet.viewport.length == 0) return;
    rows.push(Keyed("viewportHeading", Text("Selected viewport")));
    final items = [SelectOption<String>("none", "Select a viewport", "")];
    var tableSelected = false;
    var registerSelected = false;
    for (v in sheet.viewport) {
      final isRegister = v.view == Sheets.registerView;
      final schedule = isRegister ? null : materia.arch.Schedules.find(plan, v.view);
      if (v.header.id == settings.selected) {
        registerSelected = isRegister;
        tableSelected = isRegister || schedule != null;
      }
      final label = if (isRegister) "Table / Drawing register" else if (schedule == null) v.header.labels[0] + "   1:"
        + v.scale else "Schedule / " + schedule.header.labels[0];
      items.push(SelectOption<String>(v.header.id ?? "", label, v.header.id ?? ""));
    }
    rows.push(Keyed("viewports", Select<String>(items, settings.selected, key -> settings.select(plan, key),
      field(260), accessibilityLabel: "Viewport on sheet")));
    if (tableSelected) {
      rows.push(Keyed("removeTable",
        Button(registerSelected ? "Remove drawing register" : "Remove schedule", null,
        () -> editor.create(SheetEdit.remove(plan, settings.selected)))));
    }
    else if (settings.selected != "") {
      pushRow(rows, "edit", [
        Keyed("rescale", Button("Set scale", null, () -> settings.size(editor, false, target))),
        Keyed("remove",
          Button("Remove view", null, () -> editor.create(SheetEdit.remove(plan, settings.selected))))
      ]);
    }
    final selected = sheet.viewport.find(v -> v.header.id == settings.selected);
    if (selected != null && plan.levels.exists(l -> l.id == selected.view)) {
      pushRow(rows, "planDims", [
        Keyed("dimensions",
          Button(selected.dimensions ? "Hide dimension chains" : "Show dimension chains", null,
          () -> editor.create(SheetEdit.dimensions(plan, settings.selected, !selected.dimensions)))),
        Keyed("pinnedDims",
          Button(selected.pinnedDimensions ? "Hide pinned wall dims" : "Show pinned wall dims", null,
          () -> editor.create(SheetEdit.pinnedDimensions(plan, settings.selected, !selected.pinnedDimensions))))
      ]);
    }
    rows.push(Keyed("snap",
      Button(settings.snap ? "Snap on" : "Snap off", null, () -> settings.snap = !settings.snap)));
  }

  public static function build(editor:ArchitectureSession, files:Null<SceneFileDialogs>):View {
    final settings = editor.sheets;
    final plan = editor.plan;
    final sheet = settings.current(plan);
    final rows:Array<Keyed> = [];
    // The card on an empty sheet has a button with the same text, so this one names its place.
    final setButton = Button("Create drawing set", null, () -> settings.addSet(editor),
      accessibilityLabel: "Create drawing set from the Inspector");
    final stack = LayoutStyle {width = LayoutAxis.stretch(), padding = Insets(10, 10, 10, 10), childGap = 9};
    final quickIfc = Keyed("quick-ifc",
      Button("Fast IFC4", null, () -> exportQuickIfc(editor, files), enabled: !settings.exporting));
    final ifc = Keyed("ifc",
      Button("Export IFC", null, () -> exportIfc(editor, files), enabled: !settings.exporting));
    if (sheet == null) {
      pushRow(rows, "start", [
        Keyed("new", Button("New sheet", null, () -> settings.add(editor, false))),
        Keyed("set", setButton)
      ]);
      pushNote(rows, "message", editor.message);
      appendExportNotes(settings, plan, BimCapabilities.ifcEncoder(editor.workbenches), rows);
      pushRow(rows, "export", [quickIfc, ifc]);
      return Column(rows, stack);
    }
    appendSheetForm(editor, settings, plan, setButton, rows);
    appendRevisionSection(editor, settings, sheet, rows);
    final target = appendPlaceViewControls(editor, settings, plan, rows);
    // Above the viewport and export controls, so a refusal shows beside its cause in a short window.
    pushNote(rows, "message", editor.message);
    appendDraftingToolsSection(editor, settings, plan, sheet, rows);
    appendViewportControls(editor, settings, plan, sheet, target, rows);
    appendReviewSection(settings, plan, rows);
    appendExportNotes(settings, plan, BimCapabilities.ifcEncoder(editor.workbenches), rows);
    pushRow(rows, "pdf", [
      Keyed("single",
        Button("Sheet PDF", null, () -> exportPdf(editor, files, false), enabled: !settings.exporting)),
      Keyed("all", Button("Set PDF", null, () -> exportPdf(editor, files, true), enabled: !settings.exporting)),
      Keyed("batch",
        Button("Batch ZIP", null, () -> exportBatchZip(editor, files), enabled: !settings.exporting)),
      Keyed("dxf", Button("Sheet DXF", null, () -> exportDxf(editor, files), enabled: !settings.exporting)),
      quickIfc,
      ifc
    ]);
    final viewport = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return ScrollView(Column(rows, stack), viewport);
  }
}
