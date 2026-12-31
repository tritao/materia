import app.core.testing.ContextView;
import app.core.testing.TestFonts;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import materia.arch.WindowBlueprint;
import materia.cad.Shape;
import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.ExtrusionFrameBlueprint;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.project.authoring.ComponentAssembly.InsertComponentOptions;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintInspectorPanel;
import materia.sim.blueprint.ui.BlueprintMateTool.PortMarkerRole;
import materia.sim.blueprint.ui.BlueprintMateTool.PortSnapAlignMode;
import materia.sim.blueprint.ui.BlueprintQuantityInput;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

/**
 * `BlueprintAssemblySession` and its panels without the desktop shell, on all four real component kinds (`HxonPart`,
 * `PinnedAsset` STEP, `Code` and `Assembly`): compilation and resolved ports, input edits, `makeUnique`, undo/redo,
 * missing-package recovery, integrity findings, display units, mates, port snapping and the compile caches.
 */
class BlueprintSessionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("BlueprintSessionTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.5):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw Exception('BlueprintSessionTests failed ($message): expected $expected, got $actual');
  }

  static function lugPartSource():String {
    return 'part "Pivot Lug" #aa03 {
  param "reach" #p1 { value = 60mm export = true min = 20 max = 200 description = "Center-to-base reach" }
  param "pin_radius" #p2 { value = 8mm export = true min = 3 max = 16 description = "Pin bore radius" }
  param "thickness" #p3 { value = 12mm export = true min = 4 max = 40 description = "Lug extrusion thickness" }
  param "internal_margin" #p4 { value = 20mm }

  constrained "Outline" #a1 {
    point #10 { x = 0mm y = -20mm }
    point #11 { x = -56mm y = -20mm }
    point #12 { x = -56mm y = 20mm }
    point #13 { x = 0mm y = 20mm }
    point #14 { x = 0mm y = 0mm }
    line #21 { start = "10" end = "11" }
    line #22 { start = "11" end = "12" }
    line #23 { start = "12" end = "13" }
    arc #24 { center = "14" start = "10" end = "13" }
    circle #25 { center = "14" radius = 7mm }
    fixed #31 { point = "10" }
    fixed #32 { point = "13" }
    fixed #33 { point = "14" }
    horizontal #34 { line = "21" }
    horizontal #35 { line = "23" }
    vertical #36 { line = "22" }
    distance "Reach" #41 { start = "10" end = "11" length = param.reach.value }
    radius "Pin" #42 { entity = "25" length = param.pin_radius.value }
  }

  extrude "Body" #b1 { source = "a1" amount = param.thickness.value }

  port "base" #pt1 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = -param.reach.value
    y = 0mm
    z = 0mm
    axis = [-1, 0, 0]
  }

  port "top_face" #pt2 {
    kind = "cadkit.frame"
    anchor = "face"
    feature = #b1
    selector = "max:+z"
  }

  port "pin_axis" #pt3 {
    kind = "cadkit.axis"
    anchor = "axis"
    feature = #b1
    selector = "cylinder:min_radius"
  }

  facet "materialkit.material" #f1 { value = "steel-304" }
}
';
  }

  static function bearingPartSource(sha256:String):String {
    return 'part "608-2RS Bearing" #brg1 {
  import "Bearing Body" #a1 {
    asset = "supplier/bearings/608-2rs.step"
    sha256 = "$sha256"
    format = "step"
  }

  port "inner_bore" #p1 {
    kind = "cadkit.axis"
    anchor = "datum"
    x = 0mm
    y = 0mm
    z = 3.5mm
    axis = [0, 0, 1]
  }

  port "front_face" #p2 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = 0mm
    y = 0mm
    z = 7mm
    axis = [0, 0, 1]
  }

  facet "machinekit.purchasing" #f1 {
    key = "part_number"
    text = "SKF-608-2RS"
  }
}
';
  }

  static function exportTestBearingStep(stepPath:String):String {
    final outer = Shape.cylinder(11.0, 7.0);
    final bore = Shape.cylinder(4.0, 7.0);
    final ring = outer.cut(bore);
    ring.exportStep(stepPath);
    outer.close();
    bore.close();
    ring.close();
    return std.crypto.Sha256.digest(Files.read(stepPath).unwrap()).toHex().toLowerCase();
  }

  static function facetNumber(bp:Blueprint, kind:String, field:String):Null<Float> {
    final facet = bp.facet(kind);
    if (facet == null) return null;
    return switch facet.fields.get(field) {
      case Number(n, _): n;
      default: null;
    };
  }

  static function facetText(bp:Blueprint, kind:String, field:String):Null<String> {
    final facet = bp.facet(kind);
    if (facet == null) return null;
    return switch facet.fields.get(field) {
      case Text(s): s;
      default: null;
    };
  }

  static function requireVolume(session:BlueprintAssemblySession, id:String):Float {
    final comp = session.compiled(id) ?? throw Exception('Missing compiled solid for #$id');
    return comp.part.volume();
  }

  static function requirePort(comp:materia.cad.parametric.BlueprintCompiler.CompiledBlueprint,
      name:String):materia.cad.parametric.BlueprintCompiler.ResolvedPort {
    return comp.port(name) ?? throw Exception('Missing resolved port "$name" on ${comp.componentId}');
  }

  static function renderPanelLabels(session:BlueprintAssemblySession, targetId:String,
      ?onRetry:() -> Void):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestFonts.host());
    final frame = LayoutFrame(420, 1600);
    final root = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.build(session, targetId, ctx, true,
      onRetry)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function hasText(labels:Array<String>, needle:String):Bool {
    for (entry in labels) {
      if (entry.contains(needle)) return true;
    }
    return false;
  }

  static function endToEndAllFourKindsAndStage():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();

    // Write real STEP bearing and both `.part.hxon` files for automatic PartComponent.describe discovery.
    final stepFile = Path.of(dir).join("608-2rs.step").toString();
    final stepSha = exportTestBearingStep(stepFile);
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();
    Files.writeText(Path.of(partsDir).join("bearing-608.part.hxon").toString(), bearingPartSource(stepSha)).unwrap();

    final registry = BlueprintAssemblySession.discoverRegistry([
      ServoBlueprint.descriptor(),
      WindowBlueprint.descriptor(),
      XyzStageBlueprint.descriptor()
    ], partsDir, null, "parts").unwrap();

    check(registry.has("parts/pivot-lug"), "auto-discovered parts/pivot-lug");
    check(registry.has("parts/bearing-608"), "auto-discovered parts/bearing-608");
    check(registry.has(ServoBlueprint.ID), "registered ServoBlueprint");
    check(registry.has(WindowBlueprint.ID), "registered WindowBlueprint");
    check(registry.has(XyzStageBlueprint.ID), "registered XyzStageBlueprint");

    final assetStore = materia.cad.parametric.AssetStore.fromMap(["supplier/bearings/608-2rs.step" => stepFile]);
    defer assetStore.close();

    final initialSource = '// Wave 4 M3 live editor assembly\nassembly "Unified Cell" {\n  length_unit = "mm"\n}\n';
    final session = BlueprintAssemblySession();
    defer session.dispose();

    final opened = session.open(initialSource, registry, assetStore).unwrap();
    check(opened.resolved.length == 0 && !session.canUndo && !session.canRedo, "empty assembly opened cleanly");

    // 1. Insert ALL FOUR component kinds + XyzStageBlueprint (5 component kinds / 6 occurrences with 2 window depths)
    final lugId = session.insertComponent("parts/pivot-lug", "Pivot Lug",
      InsertComponentOptions("lug", "lug", null, null, null, 100.0, 0.0, 0.0)).unwrap();
    check(lugId == "lug", "inserted CAD lug");

    final bearingId = session.insertComponent("parts/bearing-608", "Shaft Bearing",
      InsertComponentOptions("brg", "bearing", null, stepSha, null, 200.0, 0.0, 0.0)).unwrap();
    check(bearingId == "brg", "inserted STEP bearing");

    final servoId = session.insertComponent(ServoBlueprint.ID, "Main Servo",
      InsertComponentOptions("srv", "servo", null, null, null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
      ["power" => Number(400.0, "power")])).unwrap();
    check(servoId == "srv", "inserted coded ServoBlueprint");

    final winThinId = session.insertComponent(WindowBlueprint.ID, "Office Window (Thin Wall)",
      InsertComponentOptions("win_thin", "window", null, null, null, 0.0, 600.0, 0.0, 0.0, 0.0, 0.0,
      ["width" => Number(1200.0, "length"), "height" => Number(1200.0, "length")],
      ["wallDepth" => Number(200.0, "length")])).unwrap();
    check(winThinId == "win_thin", "inserted WindowBlueprint @ 200mm wall");

    final winThickId = session.insertComponent(WindowBlueprint.ID, "Facade Window (Thick Wall)",
      InsertComponentOptions("win_thick", "window", null, null, null, 1500.0, 600.0, 0.0, 0.0, 0.0, 0.0,
      ["width" => Number(1200.0, "length"), "height" => Number(1200.0, "length")],
      ["wallDepth" => Number(300.0, "length")])).unwrap();
    check(winThickId == "win_thick", "inserted WindowBlueprint @ 300mm wall");

    final stageId = session.insertComponent(XyzStageBlueprint.ID, "Gantry XYZ Stage",
      InsertComponentOptions("stage", "xyz_stage", null, null, null, -500.0, 0.0, 0.0)).unwrap();
    check(stageId == "stage", "inserted SubAssembly XyzStageBlueprint");

    check(session.undoCount == 6 && !session.canRedo, "6 insertions recorded as 6 undo steps");

    final eval = session.assembly ?? throw Exception("Missing evaluated assembly");
    check(eval.resolved.length == 6 && eval.unresolved.length == 0 && !eval.hasErrors(), "all 6 occurrences resolved");
    check(session.occurrence("lug")?.sourceKind == ComponentSourceKind.HxonPart, "lug is HxonPart");
    check(session.occurrence("brg")?.sourceKind == ComponentSourceKind.PinnedAsset, "bearing is PinnedAsset");
    check(session.occurrence("srv")?.sourceKind == ComponentSourceKind.Code, "servo is Code");
    check(session.occurrence("win_thin")?.sourceKind == ComponentSourceKind.Code, "window is Code");
    check(session.occurrence("stage")?.sourceKind == ComponentSourceKind.Assembly, "stage is Assembly");

    // 2. Verify uniform inspect() across ALL occurrences
    final lugParams = session.inspect("lug").unwrap();
    check(lugParams.length == 3, "lug has 3 exported params");
    final lugReach = session.inspectParam("lug", "reach").unwrap();
    check(lugReach.source.match(SchemaDefault) && lugReach.control.hints.minimum == 20.0
      && lugReach.control.hints.maximum == 200.0, "lug reach default & bounds");

    final brgParams = session.inspect("brg").unwrap();
    check(brgParams.length == 0, "bearing has 0 exported params");

    final srvPower = session.inspectParam("srv", "power").unwrap();
    check(srvPower.source.match(Authored) && srvPower.canReset && srvPower.control.hints.minimum == 200.0
      && srvPower.control.hints.maximum == 750.0, "servo power authored & dynamic 60mm bounds");

    final winSetback = session.inspectParam("win_thin", "setback").unwrap();
    check(!winSetback.control.visible && !winSetback.control.enabled,
      "window setback hidden when framePosition=centre");

    final stageSeries = session.inspectParam("stage", "servoSeries").unwrap();
    check(stageSeries.control.hints.catalog && stageSeries.control.hints.choices.length == 3,
      "stage starts with 3 catalog servo choices");

    // 3. Verify CadKit B-rep solids + resolved 3D ResolvedPort frames for ALL 6 occurrences!
    final compiledLug = session.compiled("lug") ?? throw Exception("Missing compiled lug");
    final expectedLugVolDefault = (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 12.0;
    near(compiledLug.part.volume(), expectedLugVolDefault, "lug default OCCT volume");
    final lugBase = compiledLug.port("base") ?? throw Exception("Missing lug base port");
    final lugTop = compiledLug.port("top_face") ?? throw Exception("Missing lug top_face port");
    final lugPin = compiledLug.port("pin_axis") ?? throw Exception("Missing lug pin_axis port");
    check(lugBase.pose.isValid() && lugTop.pose.isValid() && lugPin.pose.isValid(), "lug 3D ports valid");
    near(lugBase.frame.x, -60.0, "lug base port X", 0.05);
    near(lugTop.frame.z, 12.0, "lug top_face port Z", 0.05);
    near(lugPin.frame.z, 6.0, "lug pin_axis port Z", 0.05);

    final compiledBrg = session.compiled("brg") ?? throw Exception("Missing compiled bearing");
    near(compiledBrg.part.volume(), Math.PI * (11.0 * 11.0 - 4.0 * 4.0) * 7.0, "bearing STEP OCCT volume");
    final brgBore = compiledBrg.port("inner_bore") ?? throw Exception("Missing bearing inner_bore port");
    final brgFront = compiledBrg.port("front_face") ?? throw Exception("Missing bearing front_face port");
    check(brgBore.pose.isValid() && brgFront.pose.isValid(), "bearing 3D ports valid");
    near(brgBore.frame.z, 3.5, "bearing bore Z", 0.05);
    near(brgFront.frame.z, 7.0, "bearing front Z", 0.05);

    final compiledSrv = session.compiled("srv") ?? throw Exception("Missing compiled servo");
    final srvVolBefore = compiledSrv.part.volume();
    check(srvVolBefore > 100000.0, 'servo compiled solid volume positive ($srvVolBefore)');
    final srvFlange = compiledSrv.port("flange") ?? throw Exception("Missing servo flange port");
    final srvShaft = compiledSrv.port("shaft") ?? throw Exception("Missing servo shaft port");
    check(srvFlange.pose.isValid() && srvShaft.pose.isValid(), "servo 3D ports valid");
    near(srvShaft.frame.z, 30.0, "servo shaft datum Z", 0.05);

    final compiledWinThin = session.compiled("win_thin") ?? throw Exception("Missing compiled thin window");
    final compiledWinThick = session.compiled("win_thick") ?? throw Exception("Missing compiled thick window");
    final winThinVol = compiledWinThin.part.volume();
    final winThickVol = compiledWinThick.part.volume();
    check(winThinVol > 0.0 && winThickVol > winThinVol,
      'thick wall window ($winThickVol) has larger sill/wall-fit solid than thin wall ($winThinVol)');
    check(compiledWinThin.port("opening") != null && compiledWinThin.port("sill_seat") != null
      && compiledWinThin.port("exterior_face") != null, "window 3D datum + topology ports resolved");
    final bpThin = session.occurrence("win_thin")?.blueprint ?? throw Exception("Missing win_thin bp");
    final bpThick = session.occurrence("win_thick")?.blueprint ?? throw Exception("Missing win_thick bp");
    check(bpThin.hash() != bpThick.hash(), "two wall depths produce distinct Blueprint hashes");
    check(facetNumber(bpThin, "archkit.wall-fit", "wallDepth") == 200.0
      && facetNumber(bpThick, "archkit.wall-fit", "wallDepth") == 300.0, "wall-fit facets track host wallDepth");
    check(facetNumber(bpThin, "archkit.opening-schedule", "width")
      == facetNumber(bpThick, "archkit.opening-schedule", "width"),
      "opening-schedule type facet matches across wall depths");

    final compiledStage = session.compiled("stage") ?? throw Exception("Missing compiled XyzStage");
    final stageVolBefore = compiledStage.part.volume();
    near(stageVolBefore, srvVolBefore * 3.0, "XyzStage SubAssembly OCCT volume equals 3 placed servos", 5.0);
    final stageHeadBefore = compiledStage.port("tool_head") ?? throw Exception("Missing stage tool_head port");
    check(compiledStage.port("base_mount") != null && compiledStage.port("power_in") != null
      && stageHeadBefore.pose.isValid(), "XyzStage 3D ports resolved");

    // 4. Edit inputs & host inputs -> verify BOTH Blueprint.hash() and OCCT solid volume update cleanly
    final lugHashBefore = compiledLug.blueprintHash;
    final lugVolBefore = compiledLug.part.volume();
    check(session.setInput("lug", "thickness", Units.lengthMm(20.0)).unwrap(), "edit lug thickness");
    final compiledLugAfter = session.compiled("lug") ?? throw Exception("Missing lug after edit");
    final lugHashAfter = compiledLugAfter.blueprintHash;
    final lugVolAfter = compiledLugAfter.part.volume();
    check(lugHashAfter != lugHashBefore, "lug edit updates Blueprint.hash()");
    near(lugVolAfter, (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 20.0, "lug OCCT volume grew with thickness");
    check(lugVolAfter > lugVolBefore, "lug volume increased");
    near(requirePort(compiledLugAfter, "top_face").frame.z, 20.0, "lug top_face 3D port moved to Z=20", 0.05);

    // Edit stage travelX and brake -> verify tool_head 3D frame shifts, dynamic choices tighten, and volume increases
    final stageHashBefore = compiledStage.blueprintHash;
    check(session.setInput("stage", "travelX", Units.lengthMm(450.0)).unwrap(), "edit stage travelX");
    final stageAfterTravel = session.compiled("stage") ?? throw Exception("Missing stage after travelX");
    check(stageAfterTravel.blueprintHash != stageHashBefore, "stage travelX edit updates hash");
    near(requirePort(stageAfterTravel, "tool_head").frame.x - stageHeadBefore.frame.x, 125.0,
      "stage tool_head 3D frame X shifted +125mm", 0.05);
    final stageSeriesTight = session.inspectParam("stage", "servoSeries").unwrap();
    check(stageSeriesTight.control.hints.choices.length == 2
      && !stageSeriesTight.control.hints.choices.contains("40mm"),
      "dynamic FieldControl removed 40mm servo choice at travelX=450mm");

    check(session.setInput("stage", "brake", Boolean(true)).unwrap(), "enable stage Z brake");
    final stageAfterBrake = session.compiled("stage") ?? throw Exception("Missing stage after brake");
    near(stageAfterBrake.part.volume() - stageVolBefore, 60.0 * 60.0 * 29.0,
      "enabling stage brake increased OCCT compound volume by 60x60x29mm^3", 5.0);

    // Edit host wallDepth on win_thin from 200mm to 300mm -> matches win_thick volume & hash!
    final winThinHashBefore = compiledWinThin.blueprintHash;
    check(session.setHostInput("win_thin", "wallDepth", Units.lengthMm(300.0)).unwrap(), "edit win_thin wallDepth");
    final winThinAfter = session.compiled("win_thin") ?? throw Exception("Missing win_thin after host edit");
    check(winThinAfter.blueprintHash != winThinHashBefore, "host edit updated win_thin hash");
    check(winThinAfter.blueprintHash == compiledWinThick.blueprintHash,
      "same authored inputs + same wallDepth produce identical Blueprint.hash()");
    near(winThinAfter.part.volume(), winThickVol, "win_thin OCCT volume now matches win_thick");

    // 5. Verify undo() builds redo stack, and INVALID edits leave accepted state, geometry & redo stack untouched!
    check(session.undo().unwrap(), "undo win_thin wallDepth edit");
    check(session.canRedo && session.redoCount == 1, "redo stack has 1 entry");
    final acceptedRev = session.revision;
    final acceptedSource = session.source;
    final acceptedLugHash = session.compiled("lug")?.blueprintHash ?? "";
    final acceptedLugVol = requireVolume(session, "lug");

    // Invalid lug reach (below min 20mm)
    check(session.setInput("lug", "reach", Units.lengthMm(5.0)).isErr(), "reject lug reach below minimum");
    // Invalid servo power (100W below 60mm series min 200W)
    check(session.setInput("srv", "power", Number(100.0, "power")).isErr(), "reject servo power below series min");
    // Invalid stage servoSeries (40mm disallowed at travelX=450mm)
    check(session.setInput("stage", "servoSeries", Text("40mm")).isErr(), "reject undersized stage servo");
    // Invalid window frameDepth exceeding wallDepth
    check(session.setInput("win_thin", "frameDepth", Units.lengthMm(260.0)).isErr(), "reject window frameDepth > wall");

    check(session.revision == acceptedRev && session.source == acceptedSource,
      "rejected edits left accepted revision and source untouched");
    check(session.canRedo && session.redoCount == 1, "rejected edits left redo stack untouched");
    check((session.compiled("lug")?.blueprintHash ?? "") == acceptedLugHash, "rejected edits kept lug hash");
    near(requireVolume(session, "lug"), acceptedLugVol, "rejected edits kept lug solid");
    check(session.lastError != null, "lastError captured rejection reason");

    // Redo restores the undone host edit cleanly!
    check(session.redo().unwrap(), "redo after rejected edits succeeded");
    check(!session.canRedo && (session.compiled("win_thin")?.blueprintHash ?? "") == compiledWinThick.blueprintHash,
      "redo restored exact win_thin hash");

    // Undo all the way back past lug edit and redo forward -> exact hash & volume restoration!
    check(session.undo().unwrap(), "undo #1 (win_thin wallDepth)");
    check(session.undo().unwrap(), "undo #2 (stage brake)");
    check(session.undo().unwrap(), "undo #3 (stage travelX)");
    check(session.undo().unwrap(), "undo #4 (lug thickness)");
    check((session.compiled("lug")?.blueprintHash ?? "") == lugHashBefore, "undo restored exact lug hash");
    near(requireVolume(session, "lug"), lugVolBefore, "undo restored exact lug volume");
    check((session.compiled("stage")?.blueprintHash ?? "") == stageHashBefore, "undo restored exact stage hash");
    near(requireVolume(session, "stage"), stageVolBefore, "undo restored exact stage volume");

    check(session.redo().unwrap(), "redo #1 (lug thickness)");
    check((session.compiled("lug")?.blueprintHash ?? "") == lugHashAfter, "redo restored exact edited lug hash");
    near(requireVolume(session, "lug"), lugVolAfter, "redo restored exact edited lug volume");
    check(session.redo().unwrap(), "redo #2 (stage travelX)");
    check(session.redo().unwrap(), "redo #3 (stage brake)");
    check(session.redo().unwrap(), "redo #4 (win_thin wallDepth)");

    // 6. Save to disk and reopen in a brand-new BlueprintAssemblySession -> exact hashes & solids!
    final assemblyPath = Path.of(dir).join("unified-cell.assembly.hxon").toString();
    check(session.save(assemblyPath).unwrap() == assemblyPath, "saved assembly to disk");
    check(!session.isDirty, "session clean immediately after save");

    final savedHashes = [for (id in session.compiledIds()) id => session.compiled(id)?.blueprintHash ?? ""];
    final savedVolumes = [for (id in session.compiledIds()) id => requireVolume(session, id)];

    final reopened = BlueprintAssemblySession();
    defer reopened.dispose();
    reopened.openFile(assemblyPath, registry, assetStore).unwrap();
    check(reopened.source.startsWith("// Wave 4 M3 live editor assembly"), "saved file preserved comments");
    check(!reopened.isDirty, "reopened session starts clean");
    for (id => expectedHash in savedHashes) {
      final comp = reopened.compiled(id) ?? throw Exception('Missing compiled #$id after reopen');
      check(comp.blueprintHash == expectedHash, 'reopened #$id hash matches');
      near(comp.part.volume(), savedVolumes.get(id) ?? 0.0, 'reopened #$id OCCT volume matches');
    }

    // 7. Render BlueprintInspectorPanel headlessly for resolved occurrence (origin badges, Reset, bounds, facets)
    final srvLabels = renderPanelLabels(session, "srv");
    check(hasText(srvLabels, "Main Servo"), "panel renders component label");
    check(hasText(srvLabels, "Authored") && hasText(srvLabels, "Default"), "panel renders Authored & Default badges");
    check(hasText(srvLabels, "Reset"), "panel renders Reset button for authored param");
    check(hasText(srvLabels, "200..750 W"), "panel renders dynamic FieldControl bounds");
    check(hasText(srvLabels, "machinekit.purchasing") && hasText(srvLabels, "MK-SRV-60-400W-IP65-NB"),
      "panel renders facets summary");
  }

  static function makeUniqueFormulasAndUndoRedo():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    registry.register(ServoBlueprint.descriptor()).unwrap();

    final source =
      '// Shared variant with formula + equal-value pin
assembly "Dual Drive" {
  length_unit = "mm"
  use "servo" { component = "machinekit.motion.servo" version = "1.0.0" }

  param "basePower" { value = 200W }

  variant "StandardDrive" #v1 {
    of = "servo"
    set "power" { value = param.basePower.value * 2 }
    set "sealing" { value = "IP65" }
    set "brake" { value = false }
  }

  component "Left Drive" #c1 {
    of = "servo"
    variant = "v1"
    set "shaft" { value = 14mm }
  }

  component "Right Drive" #c2 {
    of = "servo"
    variant = "v1"
  }
}
';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(source, registry).unwrap();

    final c1Before = session.compiled("c1") ?? throw Exception("Missing c1");
    final c2Before = session.compiled("c2") ?? throw Exception("Missing c2");
    final hashBefore = c1Before.blueprintHash;
    final volBefore = c1Before.part.volume();
    check(hashBefore == c2Before.blueprintHash, "siblings sharing variant start with identical Blueprint hash");

    // Verify formula protection: power on #v1 is a formula and cannot be overwritten or reset
    final c1Power = session.inspectParam("c1", "power").unwrap();
    check(c1Power.source.match(Inherited("v1")) && c1Power.formula && !c1Power.canReset,
      "inherited formula reported with formula=true and canReset=false");
    check(session.setInput("v1", "power", Number(500.0, "power")).isErr(), "refuse overwriting formula on #v1");

    // Verify BlueprintInspectorPanel renders Inherited badge and formula lock indicator
    final panelLabels = renderPanelLabels(session, "c1");
    check(hasText(panelLabels, "Inherited"), "panel shows Inherited badge");
    check(hasText(panelLabels, "fx · Locked"), "panel shows formula lock indicator");
    check(hasText(panelLabels, "Make unique"), "panel shows Make unique button");

    // makeUnique forks #v1 -> #v2 for #c1 in 1 undo step, preserving formula and #c1's local shaft override
    check(session.makeUnique("c1", "v2", "Left Drive Custom").unwrap(), "makeUnique succeeded");
    check(session.occurrence("c1")?.variantId == "v2", "c1 points to forked variant #v2");
    check(session.occurrence("c2")?.variantId == "v1", "c2 still points to #v1");
    final v2Power = session.inspectParam("v2", "power").unwrap();
    check(v2Power.formula && v2Power.value.match(Number(400.0, "power")), "forked variant preserved formula");
    final c1Shaft = session.inspectParam("c1", "shaft").unwrap();
    check(c1Shaft.source.match(Authored) && c1Shaft.value.match(Number(14.0, "length")),
      "c1 preserved local shaft override");

    // Editing #v2 brake=true changes ONLY #c1 (hash + OCCT solid volume), leaving #c2 untouched!
    check(session.setInput("v2", "brake", Boolean(true)).unwrap(), "enable brake on forked variant #v2");
    final c1After = session.compiled("c1") ?? throw Exception("Missing c1 after fork edit");
    final c2After = session.compiled("c2") ?? throw Exception("Missing c2 after fork edit");
    check(c1After.blueprintHash != hashBefore, "c1 hash changed after editing #v2");
    check(c2After.blueprintHash == hashBefore, "c2 hash untouched after editing #v2");
    near(c1After.part.volume() - volBefore, 60.0 * 60.0 * 29.0, "c1 volume grew by brake box");
    near(c2After.part.volume(), volBefore, "c2 volume untouched");
    final c1Bp = session.occurrence("c1")?.blueprint ?? throw Exception("Missing c1 bp");
    check(facetText(c1Bp, "machinekit.purchasing", "sku") == "MK-SRV-60-400W-IP65-BRK", "c1 SKU updated");

    // Undo fork edit + undo makeUnique -> exact restoration; redo both -> exact forked state!
    final c1ForkEditedHash = c1After.blueprintHash;
    check(session.undo().unwrap(), "undo #v2 brake edit");
    check((session.compiled("c1")?.blueprintHash ?? "") == hashBefore, "undo restored c1 hash");
    check(session.undo().unwrap(), "undo makeUnique");
    check(session.occurrence("c1")?.variantId == "v1" && session.variant("v2") == null, "undo removed #v2");
    check(session.redo().unwrap(), "redo makeUnique");
    check(session.occurrence("c1")?.variantId == "v2", "redo restored #v2");
    check(session.redo().unwrap(), "redo #v2 brake edit");
    check((session.compiled("c1")?.blueprintHash ?? "") == c1ForkEditedHash, "redo restored exact forked hash");
  }

  static function missingPackageEditAndRetryRecovery():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();

    final partialRegistry = ComponentRegistry(CadPartFormatProvider());
    partialRegistry.register(ServoBlueprint.descriptor()).unwrap();

    final source =
      '// Recovery header comment
assembly "Recoverable Cell" {
  length_unit = "mm"
  use "servo" { component = "machinekit.motion.servo" version = "1.0.0" }
  use "lug" { component = "parts/pivot-lug" version = "1.0.0" }

  component "Drive" #c1 {
    of = "servo"
    set "power" { value = 400W }
  }

  component "Bracket" #c2 {
    of = "lug"
    x = 120mm
    set "thickness" { value = 16mm }
  }

  mate "Mount" #m1 { from = "c1.flange" to = "c2.base" kind = "fixed" }
}
';

    final session = BlueprintAssemblySession();
    defer session.dispose();

    // Open with missing `parts/pivot-lug` package -> opens cleanly with 1 resolved + 1 unresolved
    final opened = session.open(source, partialRegistry).unwrap();
    check(opened.resolved.length == 1 && opened.unresolved.length == 1 && !opened.hasErrors(),
      "missing package opened without fatal error");
    check(session.compiled("c1") != null && session.compiled("c2") == null,
      "resolved occurrence compiled; missing occurrence uncompiled");

    // Uniform inspect() still works on the missing occurrence!
    final missingThickness = session.inspectParam("c2", "thickness").unwrap();
    check(missingThickness.source.match(Authored) && missingThickness.value.match(Number(16.0, "length")),
      "inspect works on missing-package occurrence");

    // BlueprintInspectorPanel shows unresolved package banner + preserved input
    final unresolvedLabels = renderPanelLabels(session, "c2", () -> {});
    check(hasText(unresolvedLabels, "Unresolved package: parts/pivot-lug@1.0.0"),
      "panel renders unresolved package banner");
    check(hasText(unresolvedLabels, "Retry registry"), "panel renders Retry registry button");
    check(hasText(unresolvedLabels, "thickness"), "panel renders preserved authored parameter");

    // Edit BOTH the resolved occurrence AND the missing-package occurrence while still missing!
    check(session.setInput("c1", "power", Number(600.0, "power")).unwrap(), "edit resolved c1 while c2 missing");
    check(session.setInput("c2", "thickness", Units.lengthMm(22.0)).unwrap(), "edit missing c2 while missing");
    check(session.source.startsWith("// Recovery header comment") && session.source.contains('mate "Mount" #m1'),
      "comments and mates preserved during unresolved edits");
    check(session.undoCount == 2, "both edits recorded on undo stack");

    // Retry with complete registry discovering `parts/pivot-lug` -> recovers cleanly without losing edits or history!
    final completeRegistry = BlueprintAssemblySession.discoverRegistry([ServoBlueprint.descriptor()], partsDir, null,
      "parts").unwrap();
    final recovered = session.retryWithRegistry(completeRegistry).unwrap();
    check(recovered.resolved.length == 2 && recovered.unresolved.length == 0 && !recovered.hasErrors(),
      "retryWithRegistry resolved previously missing package");
    check(session.undoCount == 2, "retryWithRegistry preserved undo history");

    final recoveredC2 = session.compiled("c2") ?? throw Exception("Missing recovered c2 solid");
    near(recoveredC2.part.volume(), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 22.0,
      "recovered c2 compiled with edited thickness=22mm");
    near(requirePort(recoveredC2, "top_face").frame.z, 22.0, "recovered c2 top_face port at Z=22mm", 0.05);

    // Undo still works across retryWithRegistry, stepping c2 back to thickness=16mm!
    check(session.undo().unwrap(), "undo after retryWithRegistry succeeded");
    final undoneC2 = session.compiled("c2") ?? throw Exception("Missing undone c2 solid");
    near(undoneC2.part.volume(), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 16.0,
      "undo after recovery restored thickness=16mm solid");

    // Close / dispose is cleanly idempotent
    session.close();
    check(session.closed && session.compiled("c1") == null && session.compiled("c2") == null, "close cleared state");
    session.dispose();
  }

  static function renderOverviewLabels(session:BlueprintAssemblySession, ?onRetry:() -> Void):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestFonts.host());
    final frame = LayoutFrame(420, 2200);
    final root = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(session, ctx, true,
      onRetry)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function integrityBridgeValidOverlapGapAndPanel():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();

    final reg = BlueprintAssemblySession.discoverRegistry([], partsDir, null, "parts").unwrap();

    // Two 12mm thick lugs stacked flush at z=0 and z=12mm with a fixed mate -> zero overlap, touching cleanly!
    final source =
      'assembly "Mated Lugs" {
  length_unit = "mm"
  use "lug" { component = "parts/pivot-lug" }

  component "Lower Lug" #lug1 {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 0mm
  }

  component "Upper Lug" #lug2 {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 12mm
  }

  mate "Stack" #m1 {
    from = "lug1.top_face"
    to = "lug2.base"
    kind = "fixed"
  }
}
';
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(source, reg).unwrap();

    // Before running check -> Not Checked + Check Integrity trigger in panel
    check(session.lastIntegrityReport() == null, "integrity report starts null");
    final uncheckedLabels = renderPanelLabels(session, "lug1");
    check(hasText(uncheckedLabels, "Physical Integrity") && hasText(uncheckedLabels, "Not Checked")
      && hasText(uncheckedLabels, "Check Integrity"),
      "panel renders Physical Integrity section with Not Checked badge and Check Integrity button");

    // 1. Valid mated assembly -> Pass, 0 overlaps, 1 touching mate contact!
    final passReport = session.runIntegrityCheck().unwrap();
    check(passReport.isOk(), "valid mated lugs passed integrity check");
    check(passReport.occurrencesChecked == 2 && passReport.overlaps.length == 0
      && passReport.mateContacts.length == 1 && passReport.mateContacts[0].touching,
      "valid mated lugs report 2 checked, 0 overlaps, 1 touching mate");
    check(session.lastIntegrityReport() == passReport, "lastIntegrityReport caches active report");

    final passLabels = renderPanelLabels(session, "lug1");
    check(hasText(passLabels, "Pass") && hasText(passLabels, "0 overlaps"),
      "panel renders Pass badge and 0 overlaps summary");

    // 2. Shift lug2 down into collision (z = 4mm overlaps lug1 z = 0..12mm) -> invalidates old report, detects overlap!
    check(session.setPose("lug2", 0.0, 0.0, 4.0).unwrap(), "shifted lug2 into collision");
    check(session.lastIntegrityReport() == null, "edit invalidated stale integrity report");

    final overlapReport = session.runIntegrityCheck().unwrap();
    check(!overlapReport.isOk(), "overlapping lugs failed integrity check");
    check(overlapReport.overlaps.length == 1 && overlapReport.overlaps[0].volume > 1000.0,
      "detected substantial overlap volume between lug1 and lug2");

    final failLabels = renderPanelLabels(session, "lug1");
    check(hasText(failLabels, "Fail") && hasText(failLabels, "Overlap: lug1 / lug2")
      && hasText(failLabels, "integrity.overlap"),
      "panel renders Fail badge and overlap diagnostic");

    // 3. Shift lug2 upward to z = 30mm (18mm gap on fixed mate) -> detects floating mate gap!
    check(session.setPose("lug2", 0.0, 0.0, 30.0).unwrap(), "lifted lug2 off fixed mate");
    final gapReport = session.runIntegrityCheck().unwrap();
    check(!gapReport.isOk() && gapReport.overlaps.length == 0
      && gapReport.errors().exists(d -> d.code == "integrity.support.gap"),
      "detected floating fixed mate gap");
    final gapLabels = renderOverviewLabels(session);
    check(hasText(gapLabels, "Fail") && hasText(gapLabels, "integrity.support.gap"),
      "overview panel renders floating mate gap diagnostic");
  }

  static function quantityParsingFormattingAndDisplayUnitToggle():Void {
    // 1. Pure BlueprintQuantityInput parsing and unit conversions.
    switch BlueprintQuantityInput.parseQuantity("1.5in", "length", Metric) {
      case Ok(Number(n, dim)):
        check(dim == "length", "1.5in dimension is length");
        near(n, 38.1, "1.5in -> 38.1mm", 1e-6);
      default:
        check(false, "expected 1.5in to parse");
    }
    switch BlueprintQuantityInput.parseQuantity("0.6m", "length", Metric) {
      case Ok(Number(n, dim)):
        check(dim == "length", "0.6m dimension is length");
        near(n, 600.0, "0.6m -> 600mm", 1e-6);
      default:
        check(false, "expected 0.6m to parse");
    }
    switch BlueprintQuantityInput.parseQuantity("0.5kW", "power", Metric) {
      case Ok(Number(n, dim)):
        check(dim == "power", "0.5kW dimension is power");
        near(n, 500.0, "0.5kW -> 500W", 1e-6);
      default:
        check(false, "expected 0.5kW to parse");
    }
    switch BlueprintQuantityInput.parseQuantity("0.5rad", "angle", Metric) {
      case Ok(Number(n, dim)):
        check(dim == "angle", "0.5rad dimension is angle");
        near(n, 28.64788975654116, "0.5rad -> 28.648deg", 1e-6);
      default:
        check(false, "expected 0.5rad to parse");
    }
    switch BlueprintQuantityInput.parseQuantity("14", "length", Metric) {
      case Ok(Number(n, dim)):
        check(dim == "length" && Math.abs(n - 14.0) < 1e-6, "bare 14 in Metric -> 14mm");
      default:
        check(false, "expected bare 14 to parse");
    }
    switch BlueprintQuantityInput.parseQuantity("1.5", "length", Imperial) {
      case Ok(Number(n, dim)):
        check(dim == "length", "bare 1.5 in Imperial dimension is length");
        near(n, 38.1, "bare 1.5 in Imperial -> 38.1mm", 1e-6);
      default:
        check(false, "expected bare 1.5 in Imperial to parse");
    }

    // Dimension mismatch and unknown unit rejection.
    switch BlueprintQuantityInput.parseQuantity("400W", "length", Metric) {
      case Err(msg):
        check(msg.contains("Incompatible unit") && msg.contains("W") && msg.contains("power")
          && msg.contains("length"), 'clear dimension mismatch error: $msg');
      case Ok(_):
        check(false, "400W must be rejected for length parameter");
    }
    check(BlueprintQuantityInput.parseQuantity("12widgets", "length", Metric).isErr(),
      "unknown unit rejected cleanly");

    // Metric <-> Imperial formatting.
    check(BlueprintQuantityInput.formatQuantity(600.0, "length", Metric) == "600 mm", "Metric 600 mm");
    check(BlueprintQuantityInput.formatQuantity(600.0, "length", Imperial) == "23.622 in", "Imperial 23.622 in");
    check(BlueprintQuantityInput.formatQuantity(14.0, "length", Metric) == "14 mm", "Metric 14 mm");
    check(BlueprintQuantityInput.formatQuantity(14.0, "length", Imperial) == "0.551 in", "Imperial 0.551 in");
    check(BlueprintQuantityInput.formatQuantity(28.64788975654116, "angle", Metric) == "28.648 deg", "28.648 deg");
    check(BlueprintQuantityInput.formatQuantity(1.3558179483314004, "torque", Imperial) == "1 lbf·ft",
      "Imperial 1 lbf·ft");

    // 2. End-to-end session quantity editing, inline error retention, and display unit toggle in panel.
    final registry = BlueprintAssemblySession.discoverRegistry([ServoBlueprint.descriptor()], null,
      ["parts/pivot-lug" => lugPartSource()]).unwrap();
    final source = 'assembly "Units Cell" {\n'
      + '  length_unit = "mm"\n'
      + '  use "lug" { component = "parts/pivot-lug" version = "1.0.0" }\n'
      + '  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }\n'
      + '  component "Pivot Lug" #lug { of = "lug" x = 0mm y = 0mm z = 0mm }\n'
      + '  component "Main Servo" #srv { of = "servo" x = 200mm y = 0mm z = 0mm set "power" { value = 400W } }\n'
      + '}\n';
    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(source, registry).unwrap();

    // Enter "1in" -> 25.4mm canonical length in .assembly.hxon + updated OCCT solid volume!
    check(session.setParameterFromText("lug", "thickness", "1in").unwrap(), "set lug thickness via 1in");
    check(session.source.contains("25.4mm"), "canonical 25.4mm written to .assembly.hxon");
    near(requireVolume(session, "lug"), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 25.4,
      "lug OCCT volume reflects 25.4mm thickness", 1.0);

    // Enter "0.5kW" -> 500W canonical power!
    check(session.setParameterFromText("srv", "power", "0.5kW").unwrap(), "set servo power via 0.5kW");
    check(session.source.contains("500W"), "canonical 500W written to .assembly.hxon");

    // Enter dimension-mismatched "400W" into lug reach (length) -> rejected cleanly with inline error!
    final revBefore = session.revision;
    final srcBefore = session.source;
    check(session.setParameterFromText("lug", "reach", "400W").isErr(), "reject 400W into length field");
    check(session.revision == revBefore && session.source == srcBefore,
      "incompatible unit left accepted revision and source untouched");
    final inlineErr = session.parameterError("lug", "reach") ?? "";
    check(inlineErr.contains("Incompatible unit") && inlineErr.contains("power"),
      'inline error recorded: $inlineErr');

    // Panel renders inline error and Metric unit summary; toggling to Imperial switches formatted labels!
    final metricLabels = renderPanelLabels(session, "lug");
    check(hasText(metricLabels, "Metric (mm / deg / W / Nm)"), "panel renders Metric unit summary");
    check(hasText(metricLabels, "Incompatible unit"), "panel renders inline parameter error");
    check(hasText(metricLabels, "25.4 mm"), "panel renders Metric thickness");

    check(session.toggleDisplayUnitSystem() == Imperial, "toggled to Imperial display units");
    final imperialLabels = renderPanelLabels(session, "lug");
    check(hasText(imperialLabels, "Imperial (in / deg / W / lbf·ft)"), "panel renders Imperial unit summary");
    check(hasText(imperialLabels, "Switch to Metric"), "panel renders Switch to Metric button");
    check(hasText(imperialLabels, "1 in"), "panel formats 25.4mm as 1 in");

    // Bare numeric entry in Imperial mode writes canonical mm into .assembly.hxon!
    check(session.setParameterFromText("lug", "reach", "3").unwrap(), "bare 3 in Imperial -> 76.2mm");
    check(session.source.contains("76.2mm"), "Imperial bare number wrote canonical 76.2mm");
    check(session.parameterError("lug", "reach") == null, "successful edit cleared inline error");
  }

  static function rigidSnapMatePoseToggleAndParametricFollow():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    BlueprintAssemblySession.registerBuiltinBlueprints(registry,
      materia.extensions.MateriaExtensions.createBuiltin()).unwrap();

    final source = '// Snap mate test assembly\n'
      + 'assembly "Snap Workcell" #snap_cell {\n'
      + '  length_unit = "mm"\n'
      + '  use "worktable" { component = "machinekit:worktable" version = "1" }\n'
      + '  use "linear_stage" { component = "machinekit:linear-stage" version = "1" }\n'
      + '  component "Workbench" #bench {\n'
      + '    of = "worktable"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "kind" { value = "slotted" }\n'
      + '    set "widthMm" { value = 1200mm }\n'
      + '    set "depthMm" { value = 800mm }\n'
      + '    set "heightMm" { value = 850mm }\n'
      + '  }\n'
      + '  component "Stage" #stage {\n'
      + '    of = "linear_stage"\n'
      + '    x = 300mm\n'
      + '    y = 100mm\n'
      + '    z = 1200mm\n'
      + '    set "travel" { value = 250mm }\n'
      + '  }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(source, registry).unwrap();

    check(session.occurrence("stage")?.hasExplicitPose == true, "stage starts explicitly posed");
    near(session.occurrence("stage")?.pose?.oz ?? 0.0, 1200.0, "stage starts floating at Z=1200mm", 1e-4);

    // 1. snapMate atomically adds fixed mate AND clears stage pose -> snaps flush onto bench.top_surface (Z=850mm)!
    final mateId = session.snapMate("bench", "top_surface", "stage", "base_mount", {
      label: "Stage on Bench",
      id: "m_snap_stage"
    }).unwrap();
    check(mateId == "m_snap_stage", "snapMate returned mate ID");
    check(session.undoCount == 1, "snapMate recorded as one atomic undo step");
    check(session.occurrence("stage")?.hasExplicitPose == false, "stage pose cleared for auto-solve");
    check(session.isAutoPosed("stage"), "stage reported as auto-posed");
    near(session.occurrence("stage")?.pose?.ox ?? -1.0, 0.0, "stage snapped X=0mm", 1e-4);
    near(session.occurrence("stage")?.pose?.oy ?? -1.0, 0.0, "stage snapped Y=0mm", 1e-4);
    near(session.occurrence("stage")?.pose?.oz ?? -1.0, 850.0, "stage snapped flush Z=850mm (0.000mm gap)", 1e-4);

    // Panel renders Auto-Posed badge, Pin Pose toggle, and Snap Fixed Mate control.
    final autoLabels = renderPanelLabels(session, "stage");
    check(hasText(autoLabels, "Auto-Posed"), "panel shows Auto-Posed badge");
    check(hasText(autoLabels, "Pin Pose"), "panel shows Pin Pose toggle");
    check(hasText(autoLabels, "Snap Fixed Mate (Auto-Pose)"), "panel shows Snap Fixed Mate control");

    // 2. Parametric parent resize (bench height 850mm -> 1m = 1000mm) keeps #stage locked at Z=1000mm!
    check(session.setParameterFromText("bench", "heightMm", "1m").unwrap(), "resize bench height to 1m");
    near(session.occurrence("stage")?.pose?.oz ?? -1.0, 1000.0,
      "stage followed parent height resize to Z=1000mm automatically", 1e-4);

    // 3. Pin Pose writes explicit pose; subsequent parent resize does NOT move pinned stage; Auto-Solve re-snaps!
    check(session.pinPose("stage").unwrap(), "pinPose succeeded");
    check(session.occurrence("stage")?.hasExplicitPose == true && !session.isAutoPosed("stage"),
      "stage is now pinned");
    final pinnedLabels = renderPanelLabels(session, "stage");
    check(hasText(pinnedLabels, "Pinned Pose") && hasText(pinnedLabels, "Auto-Solve Pose"),
      "panel shows Pinned Pose badge and Auto-Solve Pose toggle");

    check(session.setParameterFromText("bench", "heightMm", "900mm").unwrap(), "resize bench height to 900mm");
    near(session.occurrence("stage")?.pose?.oz ?? -1.0, 1000.0, "pinned stage stayed at Z=1000mm", 1e-4);

    check(session.clearPose("stage").unwrap(), "clearPose restored auto-solve");
    near(session.occurrence("stage")?.pose?.oz ?? -1.0, 900.0, "cleared stage snapped immediately to Z=900mm", 1e-4);

    // 4. Undo all the way back past snapMate -> restores original floating Z=1200mm and 0 mates, then redo!
    check(session.undo().unwrap(), "undo clearPose");
    check(session.undo().unwrap(), "undo bench 900mm");
    check(session.undo().unwrap(), "undo pinPose");
    check(session.undo().unwrap(), "undo bench 1m");
    check(session.undo().unwrap(), "undo snapMate");
    check(session.evaluated()?.mates?.length == 0, "undo snapMate removed fixed mate");
    check(session.occurrence("stage")?.hasExplicitPose == true, "undo snapMate restored explicit pose");
    near(session.occurrence("stage")?.pose?.oz ?? 0.0, 1200.0, "undo snapMate restored Z=1200mm", 1e-4);

    check(session.redo().unwrap(), "redo snapMate");
    check(session.evaluated()?.mates?.length == 1 && session.isAutoPosed("stage"), "redo restored snapped mate");
    near(session.occurrence("stage")?.pose?.oz ?? 0.0, 850.0, "redo restored Z=850mm", 1e-4);
  }

  static function incrementalCompileCacheByHash():Void {
    final baseline = CadKit.resourceCountsGetChecked();
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(ServoBlueprint.descriptor()).unwrap();

    final source =
      'assembly "Hash Cache Check" {
  length_unit = "mm"
  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }

  component "Drive A" #srv1 {
    of = "servo"
    x = 0mm
    set "power" { value = 400W }
  }

  component "Drive B" #srv2 {
    of = "servo"
    x = 250mm
    set "power" { value = 400W }
  }
}
';
    {
      final session = BlueprintAssemblySession();
      defer session.close();
      session.open(source, reg).unwrap();
      // 1. Identical duplicate occurrences compile ONCE and share the CompiledBlueprint handle.
      check(session.compileCount == 1, 'duplicate occurrences must compile once (got ${session.compileCount})');
      final srv1Initial = session.compiled("srv1") ?? throw Exception("Missing srv1");
      final srv2Initial = session.compiled("srv2") ?? throw Exception("Missing srv2");
      check(srv1Initial == srv2Initial, "identical hashes must share CompiledBlueprint handle");
      check(session.activeBlueprintHashes().length == 1
        && session.activeBlueprintHashes()[0] == srv1Initial.blueprintHash,
        "activeBlueprintHashes deduped identical occurrences");

      // 2. Pose-only edit reuses cached solids with ZERO new compiles.
      check(session.setPose("srv2", 320.0, 15.0, 0.0).unwrap(), "setPose srv2");
      check(session.compileCount == 1, 'pose edit must trigger 0 compiles (got ${session.compileCount})');
      check(session.compiled("srv1") == srv1Initial && session.compiled("srv2") == srv1Initial,
        "pose edit retained cached handles");

      // 3. Undo & redo of pose edit trigger ZERO new compiles.
      check(session.undo().unwrap(), "undo pose edit");
      check(session.compileCount == 1, 'undo pose edit must trigger 0 compiles (got ${session.compileCount})');
      check(session.redo().unwrap(), "redo pose edit");
      check(session.compileCount == 1, 'redo pose edit must trigger 0 compiles (got ${session.compileCount})');

      // 4. Editing 1 occurrence's parameter compiles ONLY that occurrence (srv1 stays identical!).
      check(session.setInput("srv2", "power", Number(750.0, "power")).unwrap(), "setInput srv2 power");
      check(session.compileCount == 2, 'single-occurrence param edit must compile once (got ${session.compileCount})');
      check(session.compiled("srv1") == srv1Initial, "unchanged srv1 kept exact same CompiledBlueprint handle");
      final srv2Edited = session.compiled("srv2") ?? throw Exception("Missing edited srv2");
      check(srv2Edited != srv1Initial, "edited srv2 received newly compiled handle");
      check(session.activeBlueprintHashes().length == 2,
        'activeBlueprintHashes tracked 2 distinct hashes (got ${session.activeBlueprintHashes().length})');

      // 5. Rejected edit leaves handles & compileCount intact.
      check(session.setInput("srv2", "power", Number(-50.0, "power")).isErr(), "negative power rejected");
      check(session.compileCount == 2 && session.compiled("srv1") == srv1Initial
        && session.compiled("srv2") == srv2Edited, "rejected edit preserved handles and compileCount");

      // 6. Undo & redo of parameter edit: undo reuses srv1Initial for srv2 (0 compiles!), redo compiles srv2 once.
      check(session.undo().unwrap(), "undo param edit");
      check(session.compileCount == 2,
        'undo param edit back to shared hash must compile 0 times (got ${session.compileCount})');
      check(session.compiled("srv2") == srv1Initial, "undo restored shared handle for srv2");
      check(session.activeBlueprintHashes().length == 1, "undo pruned stale hash from activeBlueprintHashes");

      // 7. External reload with a fresh registry still reuses self-contained unchanged occurrences.
      final freshReg = ComponentRegistry(CadPartFormatProvider());
      freshReg.register(ServoBlueprint.descriptor()).unwrap();
      session.reloadExternal(session.source, freshReg).unwrap();
      check(session.compileCount == 2,
        'external reload of unchanged self-contained assembly compiles 0 times (got ${session.compileCount})');
      check(session.compiled("srv1") == srv1Initial && session.compiled("srv2") == srv1Initial,
        "external reload retained self-contained handles");
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == baseline.get_shapeCount() && after.get_meshCount() == baseline.get_meshCount()
      && after.get_operationCount() == baseline.get_operationCount(),
      'OCCT handle leak detected: shapes ${baseline.get_shapeCount()}->${after.get_shapeCount()}, '
      + 'meshes ${baseline.get_meshCount()}->${after.get_meshCount()}, '
      + 'ops ${baseline.get_operationCount()}->${after.get_operationCount()}');
  }

  static function makeBoxComponent(id:String, label:String, w:Float, d:Float, h:Float,
      bottomOutwardMinusZ:Bool = false):materia.component.ComponentDescriptor {
    final topPose = BlueprintPose.translate(0.0, 0.0, h);
    final bottomPose = bottomOutwardMinusZ
      ? BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 180.0, 0.0)
      : BlueprintPose.identity();
    return materia.component.ComponentDescriptor({id: id, label: label, version: "1.0.0", sourceKind: Code}, [], [],
      (inputs, host) -> {
        _ = inputs;
        _ = host;
        final fields = Map<String, Value>();
        fields.set("width", Number(w, "length"));
        fields.set("depth", Number(d, "length"));
        fields.set("height", Number(h, "length"));
        Ok(Blueprint(id, "1.0.0",
          Blueprint.featuresBody([materia.component.Blueprint.BlueprintFeature("b", "block", fields)]), [
            BlueprintPort.datum("bottom", "machinekit.mount", bottomPose),
            BlueprintPort.datum("top", "machinekit.mount", topPose),
            BlueprintPort.datum("power_in", "electrical.power", BlueprintPose.translate(w * 0.5, 0.0, h * 0.5))
          ], [], []));
      });
  }

  static function portSnap3dRayPickingMatingAndUndoRedo():Void {
    final registry = ComponentRegistry(CadPartFormatProvider());
    registry.register(makeBoxComponent("test.base_block", "Base Block", 100.0, 100.0, 80.0, false)).unwrap();
    // Cap block has outward -Z normal on its bottom port so zDot(base.top, cap.bottom) = -1.0 < -0.5!
    registry.register(makeBoxComponent("test.cap_block", "Cap Block", 80.0, 80.0, 40.0, true)).unwrap();
    final lugDesc = materia.cad.parametric.PartComponent.describe("test.lug", lugPartSource(), "1.0.0").unwrap();
    registry.register(lugDesc).unwrap();

    final source = 'assembly "Port Snap 3D Test" #snap3d {\n'
      + '  length_unit = "mm"\n'
      + '  use "base" { component = "test.base_block" version = "1.0.0" }\n'
      + '  use "cap" { component = "test.cap_block" version = "1.0.0" }\n'
      + '  use "lug" { component = "test.lug" version = "1.0.0" }\n'
      + '  component "Base" #b1 { of = "base" x = 0mm y = 0mm z = 0mm }\n'
      + '  component "Cap" #c1 { of = "cap" x = 300mm y = 0mm z = 250mm }\n'
      + '  component "Lug" #l1 { of = "lug" x = -200mm y = 0mm z = 0mm }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(source, registry).unwrap();

    // 1. Verify portMarkers() projects both datum ports AND OCCT-resolved topology ports into world metres.
    final tool = session.mateTool;
    final markers = tool.portMarkers();
    var hasBaseTop = false;
    var hasCapBottom = false;
    var hasTopoTopFace = false;
    for (m in markers) {
      if (m.ref == "b1.top") {
        hasBaseTop = true;
        near(m.origin[0], 0.0, "b1.top X=0m", 1e-5);
        near(m.origin[2], 0.08, "b1.top Z=0.08m", 1e-5);
        near(m.axisZ[2], 1.0, "b1.top +Z=(0,0,1)", 1e-5);
        check(!m.isTopologyResolved, "b1.top is datum port");
      } else if (m.ref == "c1.bottom") {
        hasCapBottom = true;
        near(m.origin[0], 0.30, "c1.bottom X=0.30m", 1e-5);
        near(m.origin[2], 0.25, "c1.bottom Z=0.25m", 1e-5);
        near(m.axisZ[2], -1.0, "c1.bottom +Z=(0,0,-1) opposing", 1e-5);
      } else if (m.ref == "l1.top_face") {
        hasTopoTopFace = true;
        check(m.isTopologyResolved, "l1.top_face is OCCT-resolved topology port");
        near(m.origin[2], 0.012, "l1.top_face Z=0.012m", 1e-3);
      }
    }
    check(hasBaseTop && hasCapBottom && hasTopoTopFace,
      "portMarkers projected datum ports and OCCT-resolved topology ports");

    // 2. Inspector toggle activates 3D mate mode, and cancel() exits cleanly.
    final idleLabels = renderOverviewLabels(session);
    check(hasText(idleLabels, "Mate in 3D"), "inspector renders Mate in 3D button");
    check(session.toggleMateMode(), "entered 3D mate mode");
    final activeLabels = renderOverviewLabels(session);
    check(hasText(activeLabels, "Cancel 3D Mate"), "inspector renders Cancel 3D Mate while active");

    // 3. Click 1 via 3D ray aimed at b1.top (0, 0, 0.08) -> selects source & highlights compatible targets.
    final click1 = tool.clickRay([0.0, -1.0, 0.08], [0.0, 1.0, 0.0], 0.04);
    check(click1.accepted && !click1.completed && click1.fromRef == "b1.top", "Click 1 ray-picked b1.top");
    check(tool.sourceRef == "b1.top", "sourceRef set to b1.top");

    final markersAfterClick1 = tool.portMarkers();
    var c1BottomCompatible = false;
    var b1BottomIncompatible = false;
    var c1PowerIncompatible = false;
    for (m in markersAfterClick1) {
      if (m.ref == "c1.bottom" && m.role == PortMarkerRole.CompatibleTarget) c1BottomCompatible = true;
      if (m.ref == "b1.bottom" && m.role == PortMarkerRole.Incompatible) b1BottomIncompatible = true;
      if (m.ref == "c1.power_in" && m.role == PortMarkerRole.Incompatible) c1PowerIncompatible = true;
    }
    check(c1BottomCompatible, "c1.bottom marked CompatibleTarget");
    check(b1BottomIncompatible, "same-occurrence b1.bottom marked Incompatible");
    check(c1PowerIncompatible, "service port c1.power_in marked Incompatible");

    // 4. Attempting self-mate via ray on b1.bottom (0, 0, 0) is rejected cleanly without mutating source!
    final revBeforeSelf = session.revision;
    final selfClick = tool.clickRay([0.0, -1.0, 0.0], [0.0, 1.0, 0.0], 0.04);
    check(!selfClick.accepted && !selfClick.completed, "self-mate ray click rejected");
    check(session.revision == revBeforeSelf && tool.sourceRef == "b1.top",
      "rejected self-mate preserved revision and sourceRef");

    // 5. Click 2 via 3D ray aimed at c1.bottom (0.30, 0, 0.25) -> auto-selects face_to_face (zDot = -1.0 < -0.5)!
    final click2 = tool.clickRay([0.30, -1.0, 0.25], [0.0, 1.0, 0.0], 0.04);
    check(click2.accepted && click2.completed, "Click 2 completed 3D port snap");
    check(click2.align == "face_to_face", "opposing +Z normals auto-selected face_to_face");
    check(session.source.contains('align = "face_to_face"'), "authored align = face_to_face in HXON");
    check(!tool.active && tool.sourceRef == null, "completed snap exited port-snap mode cleanly");

    // Verify child snapped flush at (0, 0, 80mm) with upright orientation (0.000mm gap)!
    final capPose = session.occurrence("c1")?.pose ?? throw Exception("Missing snapped c1 pose");
    near(capPose.ox, 0.0, "c1 snapped X=0mm", 1e-4);
    near(capPose.oy, 0.0, "c1 snapped Y=0mm", 1e-4);
    near(capPose.oz, 80.0, "c1 snapped flush Z=80mm (0.000mm gap)", 1e-4);
    near(capPose.zz, 1.0, "face_to_face kept c1 upright (+Z = +Z)", 1e-4);

    // 6. Undo/redo cleanly reverts and re-applies the 3D snap mate!
    check(session.undo().unwrap(), "undo 3D port snap");
    check(session.evaluated()?.mates?.length == 0, "undo removed snapped mate");
    near(session.occurrence("c1")?.pose?.ox ?? 0.0, 300.0, "undo restored c1 X=300mm", 1e-4);
    near(session.occurrence("c1")?.pose?.oz ?? 0.0, 250.0, "undo restored c1 Z=250mm", 1e-4);
    check(session.redo().unwrap(), "redo 3D port snap");
    near(session.occurrence("c1")?.pose?.oz ?? 0.0, 80.0, "redo restored flush Z=80mm", 1e-4);

    // 7. Test explicit Align override + 90deg Roll step (0 -> 90 -> 180 -> -90 -> 0).
    check(session.undo().unwrap(), "undo before roll test");
    tool.activate();
    near(tool.stepRoll(), 90.0, "roll step 90deg", 1e-6);
    near(tool.stepRoll(), 180.0, "roll step 180deg", 1e-6);
    near(tool.stepRoll(), -90.0, "roll step -90deg", 1e-6);
    near(tool.stepRoll(), 0.0, "roll step wraps to 0deg", 1e-6);
    near(tool.stepRoll(), 90.0, "roll set to 90deg", 1e-6);
    tool.setAlignMode(PortSnapAlignMode.FaceToFace);
    _ = tool.clickPort("b1.top");
    final rollRes = tool.clickPort("c1.bottom");
    check(rollRes.completed && rollRes.align == "face_to_face" && Math.abs(rollRes.rollDeg - 90.0) < 1e-6,
      "explicit FaceToFace + 90deg roll snap completed");
    check(session.source.contains("roll = 90deg"), "roll = 90deg written into HXON");
    final rolledCap = session.occurrence("c1")?.pose ?? throw Exception("Missing rolled c1 pose");
    near(rolledCap.oz, 80.0, "rolled c1 stays flush at Z=80mm", 1e-4);
    near(Math.abs(rolledCap.xy), 1.0, "90deg roll rotated c1 X/Y basis by 90deg", 1e-4);
  }

  static function sharedCompiledBlueprintCacheAndZeroRecompileIntegrity():Void {
    final preCounts = CadKit.resourceCountsGetChecked();
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(ExtrusionFrameBlueprint.descriptor()).unwrap();
    reg.register(ServoBlueprint.descriptor()).unwrap();

    final asmSource = 'assembly "Shared Cache Test" #shared_cache_test {\n'
      + '  length_unit = "mm"\n'
      + '  use "frame" { component = "${ExtrusionFrameBlueprint.ID}" version = "${ExtrusionFrameBlueprint.DEFAULT_VERSION}" }\n'
      + '  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }\n'
      + '  component "Frame" #frm1 {\n'
      + '    of = "frame"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "width" { value = 600mm }\n'
      + '    set "depth" { value = 400mm }\n'
      + '    set "height" { value = 500mm }\n'
      + '  }\n'
      + '  component "Servo 1" #srv1 {\n'
      + '    of = "servo"\n'
      + '    x = 600mm\n'
      + '    y = 0mm\n'
      + '    z = 120mm\n'
      + '    set "power" { value = 400W }\n'
      + '  }\n'
      + '  component "Servo 2" #srv2 {\n'
      + '    of = "servo"\n'
      + '    x = -600mm\n'
      + '    y = 0mm\n'
      + '    z = 120mm\n'
      + '    set "power" { value = 400W }\n'
      + '  }\n'
      + '}\n';

    final sharedCache = CompiledBlueprintCache();
    final session1 = BlueprintAssemblySession(null, null, null, sharedCache);
    final session2 = BlueprintAssemblySession(null, null, null, sharedCache);
    try {
      session1.open(asmSource, reg).unwrap();
      check(session1.compileCount == 2,
        'session1 compiled 2 unique solids (deduped 2 identical servos), got ${session1.compileCount}');
      check(sharedCache.size() == 2 && sharedCache.misses == 2,
        'sharedCache populated with 2 unique solids (size=${sharedCache.size()}, misses=${sharedCache.misses})');
      final afterSession1Counts = CadKit.resourceCountsGetChecked();

      // Second session sharing the same CompiledBlueprintCache hits with 0 new OCCT compiles!
      session2.open(asmSource, reg).unwrap();
      check(session2.compileCount == 0,
        'session2 reused sharedCache with 0 OCCT compiles (got ${session2.compileCount})');
      check(sharedCache.misses == 2 && sharedCache.hits >= 2,
        'sharedCache recorded hits with 0 new misses (hits=${sharedCache.hits}, misses=${sharedCache.misses})');
      final afterSession2Counts = CadKit.resourceCountsGetChecked();
      check(afterSession2Counts.get_shapeCount() == afterSession1Counts.get_shapeCount(),
        'session2 allocated 0 new OCCT shapes');

      // Closing session1 does NOT close the shared cache; session2 solids stay live and valid!
      session1.close();
      check(!sharedCache.closed && sharedCache.size() == 2, "closing session1 kept sharedCache open");
      final frm2 = session2.compiled("frm1") ?? throw Exception("Missing frm1 in session2");
      check(!frm2.part.shape.isClosed(), "session2 borrowed OCCT shape still live after session1.close()");

      // session2.runIntegrityCheck() borrows compiled solids directly (0 OCCT recompiles, 0 leaks)!
      final missesBeforeIntegrity = sharedCache.misses;
      final report = session2.runIntegrityCheck().unwrap();
      check(report.isOk() && report.occurrencesChecked == 3,
        "session2.runIntegrityCheck checked all 3 occurrences cleanly");
      check(sharedCache.misses == missesBeforeIntegrity,
        "session2.runIntegrityCheck triggered 0 cache misses");
      final afterIntegrityCounts = CadKit.resourceCountsGetChecked();
      check(afterIntegrityCounts.get_shapeCount() == afterSession2Counts.get_shapeCount(),
        "session2.runIntegrityCheck left 0 extra OCCT shapes");

      // Direct BlueprintIntegrity.check with sharedCache also hits cache with 0 new misses!
      final eval = session2.evaluated() ?? throw Exception("Missing evaluated assembly");
      final hitsBeforeBridge = sharedCache.hits;
      final bridgeReport = BlueprintIntegrity.check(eval, reg, {cache: sharedCache});
      check(bridgeReport.isOk() && bridgeReport.occurrencesChecked == 3,
        "BlueprintIntegrity.check with shared cache passed");
      check(sharedCache.misses == missesBeforeIntegrity && sharedCache.hits == hitsBeforeBridge + 3,
        'BlueprintIntegrity.check hit sharedCache 3 times with 0 misses '
        + '(hits ${hitsBeforeBridge}->${sharedCache.hits}, misses=${sharedCache.misses})');
      final afterBridgeCounts = CadKit.resourceCountsGetChecked();
      check(afterBridgeCounts.get_shapeCount() == afterSession2Counts.get_shapeCount(),
        "BlueprintIntegrity.check with sharedCache left 0 extra OCCT shapes");

      session2.close();
      check(!sharedCache.closed, "closing session2 kept externally-owned sharedCache open");
      sharedCache.close();
    } catch (e:Exception) {
      session1.close();
      session2.close();
      sharedCache.close();
      throw e;
    }

    final finalCounts = CadKit.resourceCountsGetChecked();
    check(finalCounts.get_shapeCount() == preCounts.get_shapeCount()
      && finalCounts.get_meshCount() == preCounts.get_meshCount()
      && finalCounts.get_operationCount() == preCounts.get_operationCount(),
      'Shared cache native handle leak: shapes ${preCounts.get_shapeCount()}->${finalCounts.get_shapeCount()}, '
      + 'meshes ${preCounts.get_meshCount()}->${finalCounts.get_meshCount()}, '
      + 'ops ${preCounts.get_operationCount()}->${finalCounts.get_operationCount()}');
  }

  static function subAssemblyManifoldFastPreviewDrag():Void {
    final preCounts = CadKit.resourceCountsGetChecked();
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(ServoBlueprint.descriptor()).unwrap();
    reg.register(XyzStageBlueprint.descriptor()).unwrap();

    // 1. Direct BlueprintCompiler.compileFastPreviewMeshWithRegistry on XyzStageBlueprint (3 placed servos):
    final stageBp = XyzStageBlueprint.descriptor().build(["travelX" => Units.lengthMm(300.0)]).unwrap();
    check(BlueprintCompiler.compileFastPreviewMesh(stageBp).isErr(),
      "compileFastPreviewMesh without registry rejects SubAssembly cleanly");
    final directPreview = BlueprintCompiler.compileFastPreviewMeshWithRegistry(stageBp, reg, 32).unwrap();
    check(directPreview.watertight && directPreview.triangleCount > 0 && directPreview.volume > 0.0,
      'SubAssembly fast preview produced watertight merged mesh (tris=${directPreview.triangleCount}, vol=${directPreview.volume})');
    final afterDirectCounts = CadKit.resourceCountsGetChecked();
    check(afterDirectCounts.get_shapeCount() == preCounts.get_shapeCount()
      && afterDirectCounts.get_meshCount() == preCounts.get_meshCount(),
      "SubAssembly compileFastPreviewMeshWithRegistry allocated 0 OCCT shapes and leaked 0 native meshes");

    // 2. Live drag of SubAssembly `travelX` in BlueprintAssemblySession uses Manifold fast preview with 0 OCCT compiles!
    final asmSource = 'assembly "SubAssembly Fast Preview" #sub_fast {\n'
      + '  length_unit = "mm"\n'
      + '  use "stage" { component = "${XyzStageBlueprint.ID}" version = "${XyzStageBlueprint.DEFAULT_VERSION}" }\n'
      + '  component "XYZ Stage" #stage1 {\n'
      + '    of = "stage"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "travelX" { value = 300mm }\n'
      + '  }\n'
      + '}\n';
    {
      final session = BlueprintAssemblySession();
      defer session.close();
      session.open(asmSource, reg).unwrap();
      check(session.compileCount == 1 && !session.fastPreviewActive, "initial open compiled stage in OCCT");
      final baselineCounts = CadKit.resourceCountsGetChecked();

      check(session.previewParameter("stage1", "travelX", Units.lengthMm(450.0), 32).unwrap(),
        "previewParameter stage1.travelX=450mm succeeded");
      check(session.fastPreviewActive && session.fastPreviewCompileCount == 1 && session.compileCount == 1,
        'SubAssembly drag used Manifold fast preview with 0 OCCT compiles '
        + '(fast=${session.fastPreviewCompileCount}, occt=${session.compileCount})');
      final pm = session.previewMesh("stage1") ?? throw Exception("Missing FastPreviewMesh for SubAssembly stage1");
      check(pm.watertight && pm.triangleCount == directPreview.triangleCount,
        "SubAssembly FastPreviewMesh matches expected merged triangle count");
      final duringCounts = CadKit.resourceCountsGetChecked();
      check(duringCounts.get_shapeCount() == baselineCounts.get_shapeCount()
        && duringCounts.get_meshCount() == baselineCounts.get_meshCount(),
        "SubAssembly live Manifold drag allocated 0 OCCT shapes and leaked 0 native meshes");

      // Commit promotes cleanly to exact OCCT B-Rep!
      check(session.commitParameterPreview("Adjust stage travelX").unwrap(),
        "commitParameterPreview promoted SubAssembly to exact OCCT");
      check(!session.fastPreviewActive && session.previewMesh("stage1") == null && session.compileCount == 2,
        "SubAssembly promoted cleanly to exact OCCT");
    }

    final finalCounts = CadKit.resourceCountsGetChecked();
    check(finalCounts.get_shapeCount() == preCounts.get_shapeCount()
      && finalCounts.get_meshCount() == preCounts.get_meshCount()
      && finalCounts.get_operationCount() == preCounts.get_operationCount(),
      'SubAssembly fast preview native handle leak: shapes ${preCounts.get_shapeCount()}->${finalCounts.get_shapeCount()}');
  }

  public static function run():Void {
    endToEndAllFourKindsAndStage();
    makeUniqueFormulasAndUndoRedo();
    missingPackageEditAndRetryRecovery();
    integrityBridgeValidOverlapGapAndPanel();
    quantityParsingFormattingAndDisplayUnitToggle();
    rigidSnapMatePoseToggleAndParametricFollow();
    incrementalCompileCacheByHash();
    portSnap3dRayPickingMatingAndUndoRedo();
    sharedCompiledBlueprintCacheAndZeroRecompileIntegrity();
    subAssemblyManifoldFastPreviewDrag();
  }
}
