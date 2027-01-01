package tests;

import app.EditorApp;
import app.core.project.BackgroundExport;
import haxeon.platform.event.EventPump;
import haxeon.ui.FontCollection;
import materia.arch.OpeningSchedule;
import materia.arch.Plan;
import materia.arch.QuantityExport;
import materia.arch.RoomSchedule;
import materia.arch.SheetExport;
import materia.bim.core.QuantitySchedule;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.QuantityPanel;
import materia.bim.ui.SheetInspector;
import materia.building.BuildingCostState;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.delivery.HousingTakeoff;
import materia.cabinetry.BaseCabinets;
import materia.cabinetry.ui.CabinetryBimCapability;
import materia.cad.ui.CadFeatureEditing;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.Svg;
import materia.framing.SteelFraming;
import materia.framing.authoring.FramingAuthoring;
import materia.framing.ui.FramingBimCapability;
import materia.framing.ui.FramingInspector;
import materia.project.scene.RepositoryFiles;
import materia.spatial.Vec2;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.time.Instant;

/**
 * The exports that run on a worker thread: each goes through the real event queue, and its file has what the same export
 * gives on this thread. The system's file chooser needs a window, so the tests start where it has answered.
 */
@:access(materia.bim.ui.SheetInspector) @:access(materia.framing.ui.FramingInspector) @:access(materia.bim
  .ui.QuantityPanel)
class AsyncExportTests {
  static inline final LIMIT_SECONDS = 300.0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception(message);
  }

  public static function main():Int {
    try {
      run();
      println("Async exports: worker files match direct ones, and refusals and later edits are reported");
      return 0;
    } catch (failure:Exception) {
      println('Async exports failed: $failure');
      return 1;
    }
  }

  static function run():Void {
    final temp = TempDir.create("materia-exports-").unwrap();
    defer temp.dispose();
    final folder = temp.path;
    TestEventRuntime.withEvents(events -> {
      queue(events);
      sheets(events, folder);
      ifc(events, folder);
      framing(events, folder);
      schedules(events, folder);
      costs(events, folder);
      flatPatterns(events, folder);
      return true;
    });
    laterEdits(folder);
  }

  static function source(relative:String):String return Files.readText(TestPaths.of(relative)).unwrap();

  static function text(path:String):String return Files.readText(path).unwrap();

  /** Polls as the editor does until the export has reported. */
  static function finish(events:EventPump, exports:BackgroundExport):Void {
    final started = Instant.now();
    while (exports.running) {
      check(started.elapsed() < LIMIT_SECONDS, "the export did not finish");
      if (!events.poll()) events.wait(1);
    }
  }

  /** Runs `work` as the panels do and polls until its result arrives. */
  static function through(events:EventPump, escaping work:() -> Result<Void, String>):Result<Void, String> {
    final exports = BackgroundExport();
    final results:Array<Result<Void, String>> = [];
    exports.run(events, "Exporting…", work, result -> {
      check(!exports.running, "an export has ended when it reports its result");
      results.push(result);
    });
    check(exports.running && exports.label == "Exporting…", "a started export shows its label");
    finish(events, exports);
    check(results.length == 1 && !exports.running && exports.label == "", "an export reports once");
    return results[0];
  }

  static function written(events:EventPump, what:String, escaping work:() -> Result<Void, String>):Void
    switch through(events, work) {
      case Ok():
      case Err(reason): throw Exception('$what: $reason');
    }

  static function refused(events:EventPump, path:String, reason:String, escaping work:() -> Result<Void, String>):Void {
    switch through(events, work) {
      case Ok(): throw Exception('$path was accepted');
      case Err(given): check(given.contains(reason), '$path was refused with "$given"');
    }
    check(Files.metadata(path).isErr(), 'a refused export writes nothing to $path');
  }

  /** One export at a time, and a thrown error ends the export instead of leaving it running. */
  static function queue(events:EventPump):Void {
    switch through(events, () -> throw Exception("disk gone")) {
      case Err(reason): check(reason == "disk gone", 'a thrown error is the result, not "$reason"');
      case Ok(): throw Exception("a thrown error counted as success");
    }
    final exports = BackgroundExport();
    final order:Array<String> = [];
    exports.run(events, "First", () -> Ok(), _ -> order.push("first"));
    exports.run(events, "Second", () -> Ok(), result -> order.push(result.isErr() ? "refused" : "second"));
    check(order.join(" ") == "refused" && exports.label == "First", "a second export is refused while one runs");
    finish(events, exports);
    check(order.join(" ") == "refused first", "the refused export does not end the running one");
  }

  static function sheets(events:EventPump, folder:Path):Void {
    final house = source("aec/arch/examples/house.hxon");
    final plan = Plan.load(house).unwrap();
    final pages = plan.binding.value.sheet;
    check(pages.length > 1, "the house has a drawing set");
    final single = folder.join("sheet.pdf").toString();
    final all = folder.join("set.pdf").toString();
    for (id in [pages[0].header.id, null]) {
      final path = id == null ? all : single;
      final direct = path + ".direct.pdf";
      written(events, "PDF", () -> SheetInspector.savePdf(house, FramingAuthoring.extensions(), id, path));
      SheetExport.pdf(plan, id, direct).unwrap();
      samePdf(path, direct);
    }
    check(Files.read(all).unwrap().length > Files.read(single).unwrap().length, "the set has more than one sheet");
    final other = folder.join("sheet.txt").toString();
    refused(events, other, "Choose a filename ending in .pdf",
      () -> SheetInspector.savePdf(house, FramingAuthoring.extensions(), null, other));
    final broken = folder.join("broken.pdf").toString();
    refused(events, broken, "Cannot export PDF",
      () -> SheetInspector.savePdf("Building {", FramingAuthoring.extensions(), null, broken));

    // Sheet DXF R12 export matches SheetExport.dxfText and refuses invalid paths/sources cleanly.
    final firstId = pages[0].header.id ?? "";
    final dxfPath = folder.join("sheet.dxf").toString();
    written(events, "DXF", () -> SheetInspector.saveDxf(house, FramingAuthoring.extensions(), firstId, dxfPath));
    final dxfText = text(dxfPath);
    check(dxfText == SheetExport.dxfText(plan, firstId).unwrap(), "worker DXF matches direct SheetExport.dxfText");
    check(dxfText.contains("AC1009") && dxfText.contains("ENTITIES") && dxfText.contains("0\nEOF\n"),
      "worker DXF is valid R12");
    final badDxf = folder.join("sheet-bad.txt").toString();
    refused(events, badDxf, "Choose a filename ending in .dxf",
      () -> SheetInspector.saveDxf(house, FramingAuthoring.extensions(), firstId, badDxf));
    final missingSheetDxf = folder.join("missing-sheet.dxf").toString();
    refused(events, missingSheetDxf, "Unknown sheet",
      () -> SheetInspector.saveDxf(house, FramingAuthoring.extensions(), "missing", missingSheetDxf));
    final brokenDxf = folder.join("broken.dxf").toString();
    refused(events, brokenDxf, "Cannot export DXF",
      () -> SheetInspector.saveDxf("Building {", FramingAuthoring.extensions(), firstId, brokenDxf));
  }

  /** The renderer stamps each file with its time and an ID made from it. Everything else must be equal. */
  static function samePdf(path:String, direct:String):Void {
    final a = Files.read(path).unwrap();
    final b = Files.read(direct).unwrap();
    check(a.length > 1000 && a.getString(0, 5) == "%PDF-", '$path is a PDF');
    check(a.length == b.length, '$path has ${a.length} bytes, not ${b.length}');
    var different = 0;
    for (i in 0...a.length) {
      if (a.get(i) != b.get(i)) different++;
    }
    check(different <= 100, '$path differs from the direct export in $different bytes');
  }

  static function ifc(events:EventPump, folder:Path):Void {
    final plain = source("aec/arch/examples/apartment.hxon");
    sameIfc(events, plain, folder.join("apartment.ifc").toString(), false);

    // Pure-data Wasm-safe Fast IFC4 export writes valid IFC4 STEP and rejects bad paths/sources cleanly.
    final quickPath = folder.join("apartment-quick.ifc").toString();
    written(events, "Fast IFC4", () -> SheetInspector.saveQuickIfc(plain, FramingAuthoring.extensions(), quickPath));
    final quickText = text(quickPath);
    check(quickText.startsWith("ISO-10303-21;") && quickText.contains("FILE_SCHEMA(('IFC4'))")
      && quickText.contains("IFCWALL(") && quickText.contains("IFCBUILDINGSTOREY("),
      "saveQuickIfc writes a valid pure-data IFC4 STEP file");
    final badQuickPath = folder.join("apartment-quick.txt").toString();
    refused(events, badQuickPath, "Choose a filename ending in .ifc",
      () -> SheetInspector.saveQuickIfc(plain, FramingAuthoring.extensions(), badQuickPath));
    final brokenQuickPath = folder.join("broken-quick.ifc").toString();
    refused(events, brokenQuickPath, "Cannot export IFC",
      () -> SheetInspector.saveQuickIfc("Building {", FramingAuthoring.extensions(), brokenQuickPath));

    final framed = source("aec/framing/examples/automatic-walls.hxon");
    check(BuildingIfc.hasFraming(materia.framing.authoring.FramingPipeline.load(framed).unwrap().building),
      "the framing example has steel framing");
    final without = folder.join("plain.ifc").toString();
    final with = folder.join("framed.ifc").toString();
    sameIfc(events, framed, without, false);
    sameIfc(events, framed, with, true);
    check(text(with).contains("IFCMEMBER(") && !text(without).contains("IFCMEMBER("),
      "only the framed file has the steel members");
  }

  static function sameIfc(events:EventPump, source:String, path:String, framed:Bool):Void {
    written(events, "IFC",
      () -> SheetInspector.saveIfc(source, FramingAuthoring.extensions(), path, framed, FramingBimCapability()));
    final content = text(path);
    check(content.startsWith("ISO-10303-21;"), '$path is an IFC file');
    final nameAt = content.find("FILE_NAME(");
    final name = nameAt == null ? "" : content.slice(nameAt);
    final time = name.split("'")[3];
    final live = LiveModel(materia.framing.authoring.FramingPipeline.load(source).unwrap().building);
    defer live.close();
    final lines = content.split("\n");
    final direct = BuildingIfc.encode(live, timestamp: time, withFraming: framed).split("\n");
    check(lines.length == direct.length, '$path has ${lines.length} lines, not ${direct.length}');
    for (i in 0...lines.length) {
      check(withoutLoadGuid(lines[i]) == withoutLoadGuid(direct[i]),
        '$path has "${lines[i]}" where the direct export has "${direct[i]}"');
    }
  }

  /**
   * The line without a GUID that each loading of a building makes anew: those of types, property sets and relations come
   * from the model document's random ID. Elements keep theirs, so it stays in the comparison.
   */
  static function withoutLoadGuid(line:String):String {
    final open = line.splitOnce("('");
    if (open == null) return line;
    final kind = open.before.splitOnce("=")?.after ?? open.before;
    if (!kind.startsWith("IFCREL") && (switch kind {
      case "IFCPROPERTYSET" | "IFCDOORTYPE" | "IFCWINDOWTYPE": false;
      default: true;
    })) {
      return line;
    }
    final close = open.after.splitOnce("'");
    return close == null ? line : open.before + "'" + close.after;
  }

  static function framing(events:EventPump, folder:Path):Void {
    final house = source("aec/framing/examples/automatic-walls.hxon");
    final building = materia.framing.authoring.FramingPipeline.load(house).unwrap().building;
    final cuts = folder.join("cuts.csv").toString();
    final machining = folder.join("machining.csv").toString();
    written(events, "Framing cut list",
      () -> FramingInspector.saveCsv(house, cuts, loaded -> SteelFraming.cutList(loaded)));
    written(events, "Framing machining",
      () -> FramingInspector.saveCsv(house, machining, loaded -> SteelFraming.machiningSchedule(loaded)));
    check(text(cuts) == SteelFraming.cutList(building) && text(cuts).split("\n").length > 2,
      "the cut list is the building's");
    check(text(machining) == SteelFraming.machiningSchedule(building), "the machining schedule is the building's");
  }

  static function schedules(events:EventPump, folder:Path):Void {
    final house = source("aec/arch/examples/house.hxon");
    final plan = Plan.load(house).unwrap();
    final materials = QuantitySchedule(plan.building).summarize();
    final rooms = RoomSchedule(plan, RoomQuery());
    final doors = OpeningSchedule(plan, OpeningQuery("doors"));
    check(materials.rows.length > 0 && rooms.count > 0 && doors.count > 0, "the house fills every schedule");
    final path = folder.join("schedule.csv").toString();
    written(events, "Quantities", () -> QuantityPanel.saveSchedule(null, null, materials, null, path));
    check(text(path) == QuantityExport.csv(materials), "the quantities match");
    written(events, "Rooms", () -> QuantityPanel.saveSchedule(null, rooms, null, null, path));
    check(text(path) == rooms.csv(RoomSchedule.columns()), "the rooms match");
    written(events, "Named rooms", () -> QuantityPanel.saveSchedule(null, rooms, null, ["name", "usable"], path));
    check(text(path) == rooms.csv(["name", "usable"]), "a named schedule keeps its columns");
    written(events, "Doors", () -> QuantityPanel.saveSchedule(doors, null, null, null, path));
    check(text(path) == doors.csv(OpeningSchedule.columns("doors")), "the doors match");

    final kitchen = source("aec/cabinetry/examples/kitchen.hxon");
    written(events, "Cabinets",
      () -> QuantityPanel.saveCabinets(CabinetryBimCapability(), kitchen, FramingAuthoring.extensions(), path));
    final cuts = BaseCabinets.cutList(Plan.load(kitchen).unwrap().building);
    check(text(path) == cuts && cuts.split("\n").length > 2, "the cabinet cut list matches");

    final other = folder.join("schedule.txt").toString();
    refused(events, other, "Choose a CSV filename",
      () -> QuantityPanel.saveSchedule(null, null, materials, null, other));
  }

  static function costs(events:EventPump, folder:Path):Void {
    final plan =
      materia.framing.authoring.FramingPipeline
      .loadFile(RepositoryFiles.resolve("aec/framing/examples/housing-t2.hxon"))
      .unwrap();
    final measures = HousingTakeoff.read(plan).unwrap();
    final cost = HousingCost(measures, HousingPrices.parse(HousingPrices.defaults()).unwrap());
    final layout = measures.panels ?? throw Exception("The study has no roof panels");
    final path = folder.join("costs.csv").toString();
    final cuts = folder.join("panels.csv").toString();
    written(events, "Costs", () -> BuildingCostState.saveCsv(cost, measures, false, path));
    written(events, "Roof panels", () -> BuildingCostState.saveCsv(cost, measures, true, cuts));
    check(text(path) == cost.csv(measures), "the cost comparison matches");
    check(text(cuts) == layout.csv() && layout.pieceCount() > 0, "the roof panel cuts match");
  }

  static function flatPatterns(events:EventPump, folder:Path):Void {
    final corners = [Vec2(0, 0), Vec2(60, 0), Vec2(60, 40), Vec2(0, 40)];
    final entities = [for (i in 0...corners.length)
      DrawingEntity.Curve(DrawingLayer.Outline, Segment.line(corners[i], corners[(i + 1) % corners.length]))];
    entities.push(DrawingEntity.Curve(DrawingLayer.Outline, Segment.arc(Vec2(30, 20), 5, 0, 2 * Math.PI)));
    entities.push(DrawingEntity.Label(DrawingLayer.Text, Vec2(5, 5), 2.5, "B1 UP 90 deg"));
    final drawing = Drawing2D(entities);
    final dxf = folder.join("flat.dxf").toString();
    final svg = folder.join("flat.svg").toString();
    written(events, "DXF", () -> CadFeatureEditing.saveDrawing(drawing, dxf, false));
    written(events, "SVG", () -> CadFeatureEditing.saveDrawing(drawing, svg, true));
    check(text(dxf) == Dxf.write(drawing) && text(svg) == Svg.write(drawing), "the flat patterns match");
    final missing = folder.join("missing").join("flat.dxf").toString();
    refused(events, missing, "Could not write", () -> CadFeatureEditing.saveDrawing(drawing, missing, false));
  }

  /** A building edited while its export ran: the file is saved, and the report says what it does not have. */
  static function laterEdits(folder:Path):Void {
    check(BackgroundExport.saved("a.csv", false) == "Saved a.csv", "an unchanged source needs no warning");
    check(BackgroundExport.saved("a.csv", true) == "Saved a.csv. It does not have your later changes.",
      "a changed source is reported");
    final fonts = FontCollection.create();
    fonts.add(TestPaths.font());
    final editor = EditorApp(fonts, folder.join("workspace.json").toString(), null, {demo: true});
    defer editor.dispose();
    final copy = folder.join("house.hxon").toString();
    Files.writeText(copy, source("aec/arch/examples/house.hxon")).unwrap();
    editor.documents.requestOpenPath(copy);
    final editing:ArchitectureSession = editor.session.extensions.get(ArchitectureSession.DOC_KEY)
      ?? throw Exception("No building");
    final exported = editing.plan;
    SheetInspector.finish(editing, exported, "house.pdf", [], Ok());
    check(editing.sheets.exported == "Saved house.pdf", "an unchanged building needs no warning");
    editing.sheets.add(editing, false);
    check(editing.plan != exported, "adding a sheet changes the building");
    SheetInspector.finish(editing, exported, "house.pdf", [], Ok());
    check(editing.sheets.exported == "Saved house.pdf. It does not have your later changes.",
      'the later edit is reported, not "${editing.sheets.exported}"');
  }
}
