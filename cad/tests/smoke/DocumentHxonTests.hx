import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartComponent;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.threads.Threads;
import materia.project.authoring.PurePartComponent;
import std.document.DocumentVariant;
import std.document.StructureEdit;
import std.expression.Units;
import std.schema.HxonPath;

class DocumentHxonTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception("DocumentHxonTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw Exception('DocumentHxonTests failed ($message): expected $expected, got $actual');
  }

  static function mountingPlateSource():String return Embed.text("../../examples/mounting-plate.part.hxon");

  /** Build the exact programmatic CadKit equivalent of mounting-plate.part.hxon to verify OCCT parity. */
  static function buildManualMountingPlate(bossRadius:Float = 16.0):Document {
    final doc = Document();
    final outline = doc.add(SketchFeature("rounded-rectangle", 120.0, 80.0, Plane.XY(), 8.0));
    final extrude = doc.add(ExtrudeFeature.along(outline, 12.0, Vector.Z()));
    final topFace = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    final boreTool = doc.add(HoleFeature.plain(extrude,
      {selection: topFace, xDirection: Vector.X(), x: 0.0, y: 0.0}, "through-all", 24.0));
    final bored = doc.add(BooleanFeature(extrude, boreTool, BooleanOperation.Cut));
    final topCircles = SelectionRecipe("edge", "circle", null, "max", Vector.Z(), 5);
    final chamfered = doc.add(ChamferFeature(bored, 1.5, null, null, topCircles));

    final boss = doc.add(CylinderAlongFeature(Vector(36.0, 0.0, 12.0), Vector.Z(), bossRadius, 0.0, 20.0));
    final bossTopCircle = SelectionRecipe("edge", "circle", null, "max", Vector.Z(), 1);
    final bossFillet = doc.add(FilletFeature(boss, 2.0, null, null, bossTopCircle));
    final combined = doc.add(BooleanFeature(chamfered, bossFillet, BooleanOperation.Fuse));
    doc.setOutput(combined);
    doc.recompute();
    return doc;
  }

  static function occtSolidParityAndIncrementalEdit():Void {
    final originalSource = mountingPlateSource();
    final docHxon = DocumentHxon.parse(originalSource).unwrap();
    final manual = buildManualMountingPlate(16.0);
    var manualEdited:Null<Document> = null;
    var coldEdited:Null<DocumentHxon> = null;
    defer {
      coldEdited?.close();
      manualEdited?.close();
      manual.close();
      docHxon.close();
    }
    final hxonShape = docHxon.result();
    final manShape = manual.result();
    near(hxonShape.volume(), manShape.volume(), "mounting-plate initial OCCT solid volume parity");
    near(hxonShape.bounds().get_max().get_z(), 32.0, "mounting-plate top Z = 12mm + 20mm = 32mm");
    check(docHxon.lastRecomputedFeatureCount == 8,
      'initial compile evaluates all 8 features, got ${docHxon.lastRecomputedFeatureCount}');
    check(docHxon.bodyElementByBlockId("0201") != null && docHxon.bodyElementByBlockId("0202") != null,
      "both body blocks create CadKit elements");

    // 2. Incremental edit via Binding.editProjected + Evaluator.evaluatedKeys():
    //    Edit `param "Boss Radius"` (#0106) from 16mm -> 22mm.
    //    ONLY `Aux Boss` -> `Boss Top Fillet` -> `Combined Plate` (3 features) should recompute!
    //    All 5 features of `Plate Body` (sketch, extrude, hole tool, hole cut, chamfer) stay CACHED!
    final edited = docHxon.editField("0106", "value", Units.lengthMm(22.0)).unwrap();
    check(edited.lastEditWasIncremental, "editField uses incremental Binding.editProjected path");
    check(edited.lastEvaluatedKeys.contains("param.boss_radius.value")
      && edited.lastEvaluatedKeys.contains("cylinder.aux_boss.radius"),
      "evaluatedKeys reports only dirty boss keys");
    check(edited.lastEvaluatedKeys.length == 2,
      'expected exactly 2 evaluated HXON keys, got ${edited.lastEvaluatedKeys.join(",")}');
    check(edited.lastReusedKeys.contains("sketch.plate_outline.width")
      && edited.lastReusedKeys.contains("extrude.plate_extrude.amount")
      && edited.lastReusedKeys.contains("hole.center_bore.diameter"),
      "reusedKeys carries forward all clean Plate Body expressions");
    check(edited.lastDirtyFeatureBlockIds.length == 1 && edited.lastDirtyFeatureBlockIds[0] == "0401",
      'only Aux Boss (#0401) marked dirty, got ${edited.lastDirtyFeatureBlockIds.join(",")}');
    check(edited.lastRecomputedFeatureCount == 3,
      'incremental OCCT recompute evaluates ONLY 3 features (Aux Boss + Boss Top Fillet + Combined Plate), got ${edited.lastRecomputedFeatureCount}');

    // Verify lossless source edit preserves inline comments, formatting, and untouched formulas
    final expectedSource = originalSource.replace("value = 16mm // offset stand boss radius",
      "value = 22mm // offset stand boss radius");
    check(edited.source == expectedSource,
      "Binding.editProjected preserves comments, formatting, and formulas byte-for-byte");

    // Verify exact OCCT solid parity against both cold re-parse AND manual CadKit build
    manualEdited = buildManualMountingPlate(22.0);
    coldEdited = DocumentHxon.parse(edited.source).unwrap();
    near(edited.result().volume(), manualEdited.result().volume(),
      "incrementally recomputed OCCT volume matches manual CadKit build");
    near(edited.result().volume(), coldEdited.result().volume(),
      "incrementally recomputed OCCT volume matches cold fresh HXON parse");

    // 3. Invalid geometric edit (fillet radius too large: 50mm on 22mm boss) fails cleanly
    //    and rolls back the CadKit transaction, leaving committed OCCT geometry intact!
    final volumeBeforeFailure = edited.result().volume();
    final badFillet = edited.editField("0402", "radius", Units.lengthMm(50.0));
    check(badFillet.isErr(), "impossible fillet radius fails cleanly");
    near(edited.result().volume(), volumeBeforeFailure,
      "failed incremental edit rolls back CadKit transaction and preserves committed solid");

    // 4. Direct edit of a formula field is rejected cleanly
    final formulaReject = edited.editField("0401", "radius", Units.lengthMm(18.0));
    check(formulaReject.isErr(), "Binding.editProjected rejects editing a formula field directly");
    check(edited.source == expectedSource, "rejected edit preserves source snapshot");
  }

  static function setFieldRenameAndMove():Void {
    final doc = DocumentHxon.parse(mountingPlateSource()).unwrap();
    var withDesc:Null<DocumentHxon> = null;
    var renamed:Null<DocumentHxon> = null;
    var moved:Null<DocumentHxon> = null;
    defer {
      moved?.close();
      renamed?.close();
      withDesc?.close();
      doc.close();
    }
    withDesc = doc.setField("0106", "description", '"Offset stand-off boss outer radius"').unwrap();
    check(withDesc.source.contains("// primary X span")
      && withDesc.source.contains("// offset stand boss radius")
      && withDesc.source.contains('description = "Offset stand-off boss outer radius"'),
      "Document.setField inserts unset optional field while preserving comments and formulas");
    near(withDesc.result().volume(), doc.result().volume(),
      "setField metadata edit preserves exact OCCT solid volume");

    // 2. StructureTransaction.Rename: rename `param "Plate Thickness"` (#0103) -> "Base Height"
    //    Both `extrude.plate_extrude.amount` and `cylinder.aux_boss.origin_z` must rewrite!
    final refsBefore = countOccurrences(withDesc.source, "param.plate_thickness.value");
    check(refsBefore == 2, 'expected 2 references to param.plate_thickness.value, got $refsBefore');
    renamed = withDesc.renameBlock("0103", "Base Height").unwrap();
    check(!renamed.source.contains("param.plate_thickness"),
      "Rename rewrites all old 2-segment param.plate_thickness references");
    check(countOccurrences(renamed.source, "param.base_height.value") == refsBefore,
      "all references rewrite cleanly to param.base_height.value");
    check(renamed.source.contains("// primary X span"), "Rename preserves inline comments");
    near(renamed.result().volume(), doc.result().volume(), "renamed part produces identical OCCT volume");

    // 3. StructureTransaction.Move: reparent `fillet "Boss Top Fillet"` (#0402) from
    //    `body "Stand Boss"` (#0202) to root `part "Mounting Plate"` (#a001)
    check(renamed.bodyOfBlockId("0402") == "Stand Boss", "Boss Top Fillet starts inside Stand Boss body");
    moved = renamed.moveBlock("0402", "a001").unwrap();
    check(moved.bodyOfBlockId("0402") == null, "StructureTransaction.Move moves feature to root part");
    check(moved.source.contains("// offset stand boss radius"), "Move preserves comments");
    near(moved.result().volume(), doc.result().volume(), "moved feature still produces identical OCCT solid");

    // Verify Move back into Stand Boss via explicit StructureEdit.Move
    final filletBlock = moved.blockById("0402");
    final bossBodyBlock = moved.blockById("0202");
    check(filletBlock != null && bossBodyBlock != null, "fillet and body blocks exist");
    if (filletBlock != null && bossBodyBlock != null) {
      final movedBack = moved.restructure([StructureEdit.Move(filletBlock, bossBodyBlock)]).unwrap();
      defer movedBack.close();
      check(movedBack.bodyOfBlockId("0402") == "Stand Boss",
        "explicit StructureEdit.Move restores body ownership");
      near(movedBack.result().volume(), doc.result().volume(), "restored solid volume matches");
    }
  }

  static function profileRevolveBlockAndUnits():Void {
    // Exercise profile + vertex + revolve + block + boolean(cut) + mixed units (cm, in, deg)
    final source =
      '
part "Turned Bushing" #b001 {
  length_unit = "mm"
  output = #b303

  param "Inner Radius" #b101 { value = 1cm }
  param "Outer Radius" #b102 { value = 2cm }
  param "Bushing Height" #b103 { value = 15mm }
  param "Sweep Angle" #b104 { value = 360deg }

  profile "Bushing Section" #b201 {
    plane = "XZ"
    vertex "Inner Bottom" #b211 { u = param.inner_radius.value v = 0mm }
    vertex "Outer Bottom" #b212 { u = param.outer_radius.value v = 0mm }
    vertex "Outer Top" #b213 { u = param.outer_radius.value v = param.bushing_height.value }
    vertex "Inner Top" #b214 { u = param.inner_radius.value v = param.bushing_height.value }
  }

  revolve "Bushing Body" #b301 {
    source = #b201
    angle = param.sweep_angle.value
    axis = [0, 0, 1]
  }

  block "Keyway Slot" #b302 {
    x = 4mm
    y = 4mm
    z = param.bushing_height.value
    align = ["centre", "min", "min"]
  }

  boolean "Slotted Bushing" #b303 {
    operation = "cut"
    first = #b301
    second = #b302
  }
}
';
    final doc = DocumentHxon.parse(source).unwrap();
    defer doc.close();
    final revolvedFeat = doc.featureByBlockId("b301");
    check(revolvedFeat != null, "revolve feature compiled");
    if (revolvedFeat != null) {
      final revShape = revolvedFeat.currentShape();
      check(revShape != null, "revolve produced OCCT solid");
      if (revShape != null) {
        // Exact analytical volume of hollow cylinder: pi * (20^2 - 10^2) * 15 = 4500 * pi
        near(revShape.volume(), Math.PI * (20.0 * 20.0 - 10.0 * 10.0) * 15.0,
          "revolve profile solid volume matches analytical hollow cylinder", 0.5);
      }
    }
    // Keyway slot sits inside the bore (y in [0, 4] < inner radius 10mm) so cut leaves full bushing,
    // then extend slot y via incremental edit into the wall (y = 14mm -> cuts 4x4x15 into inner bore wall)
    final fullVol = doc.result().volume();
    final deeperSlot = doc.editField("b302", "y", Units.lengthMm(14.0)).unwrap();
    check(deeperSlot.lastEditWasIncremental, "block edit is incremental");
    check(deeperSlot.lastRecomputedFeatureCount == 2,
      'editing Keyway Slot recomputes ONLY Keyway Slot + Slotted Bushing (2 features), keeping Profile + Revolve cached! got ${deeperSlot.lastRecomputedFeatureCount}');
    check(deeperSlot.result().volume() < fullVol - 100.0,
      "extending keyway slot cuts into bushing wall");
    check(HxonPath.slug("1st Flange (Top)") == "_1st_flange_top",
      "HxonPath.slug normalizes leading digits and punctuation");
  }

  static function countOccurrences(text:String, needle:String):Int
    return needle == "" ? 0 : text.split(needle).length - 1;

  static function constrainedProfile():Void {
    final source = Embed.text("../../examples/lug.part.hxon");
    final lug = DocumentHxon.parse(source).unwrap();
    defer lug.close();
    near(lug.result().volume(), (60 * 40 + Math.PI * (200 - 64)) * 12, "solved reach and pin radius");
    final cm = DocumentHxon.parse(source.replace("#aa03 {", '#aa03 { length_unit = "cm"')).unwrap();
    defer cm.close();
    final feature = cm.featureByBlockId("a1") as? ConstrainedSketchFeature
      ?? throw "constrained block exposes an editable feature";
    final sketch = feature.sketch();
    near(sketch.constraints().filter(c -> c.id == "41")[0].value, 6, "draft reach in model coordinates");
    near(cm.result().bounds().get_min().get_x(), -6, "centimetre model reach");
    near(cm.result().volume(), lug.result().volume() / 1000, "millimetre and centimetre volumes agree");
    final edited = lug.editField("41", "length", Units.lengthMm(75)).unwrap();
    defer edited.close();
    near(edited.result().bounds().get_min().get_x(), -75, "edited reach");
    check(edited.source == source.replace("60mm", "75mm"), "preserve solver seeds and other fields");
    check(edited.editField("41", "length", Units.lengthMm(-5)).isErr(), "reject negative distance");
    near(edited.result().bounds().get_min().get_x(), -75, "failed solve preserves accepted projection");
    check(DocumentHxon.parse(source.replace('line = "21"', 'line = "10"')).isErr(), "reject wrong entity kind");
    check(DocumentHxon.parse(source.replace("point #10", "point")).isErr(), "require persistent IDs");
    check(DocumentHxon.parse(source.replace("fixed #31", 'fixed #30 { point = "11" } fixed #31')).isErr(),
      "reject conflicting constraints");
    final driven = DocumentHxon.parse(source.replace("8mm", "distance.reach.length / 6")).unwrap();
    defer driven.close();
    near(driven.result().volume(), (60 * 40 + Math.PI * (200 - 100)) * 12, "formula-driven pin");
  }

  /** The shared composer serves machined parts as well as houses. */
  static function variantPart():Void {
    final base = Embed.text("../../examples/lug.part.hxon");
    final longer = DocumentVariant.compose('variant "Long" { base = "lug.part.hxon" set "41" { length = 75mm } }', base)
      .unwrap();
    final part = DocumentHxon.parse(longer).unwrap();
    defer part.close();
    near(part.result().bounds().get_min().get_x(), -75, "variant reach");
    near(part.result().volume(), (75 * 40 + Math.PI * (200 - 64)) * 12, "variant keeps the pin and thickness");
  }

  static function faceFinishes():Void {
    final source = Embed.text("../../examples/drafted-tray.part.hxon");
    function broken(text:String):String
      return [for (target in materia.cad.parametric.HxonReferenceRepair.broken(text)) target.owner].join(",");
    check(broken(source) == "", "valid named supports");
    check(broken(source.replace("box.+x", "box.+y")) == "b2", "normal mismatch on a named face");
    check(broken(source.replace("box.+z", "box.missing")) == "b3", "identify missing opening");
    check(broken(source.replace("box.", "missing.")) == "b2", "defer unreachable downstream picks");
    check(broken(source.replace('source = "b2"', 'source = "b1"').replace("box.", "missing.")) == "b2,b3",
      "check both independent picks against one support");
    final tray = DocumentHxon.parse(source).unwrap();
    defer tray.close();
    final tapered = tray.featureByBlockId("b2")?.currentShape() ?? throw Exception("Missing taper");
    near(tapered.volume(), 48000 - 8000 * Math.tan(8 * Math.PI / 180), "draft removes a wedge");
    check(tapered.elementNames(CadKit.ShapeKind.Face).contains("hxon-b2:draft(hxon-b1:box.+x)"),
      "persistent drafted wall");
    final copy =
      materia.cad.parametric.DocumentCodec.decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(tray.document));
    defer copy.close();
    near(copy.result().volume(), tray.result().volume(), "native draft and shell round trip");
    final centered = tray.editField("b2", "offset", Units.lengthMm(10)).unwrap();
    defer centered.close();
    near((centered.featureByBlockId("b2")?.currentShape() ?? throw Exception("Missing taper")).volume(),
      48000, "neutral plane through the centre preserves volume");
    check(DocumentHxon.parse(source.replace("hxon-b1:box.+x", "hxon-b1:box.-x")).isErr(), "reject reversed wall");
    check(DocumentHxon.parse(source.replace("hxon-b1:box.+z", "hxon-b1:missing")).isErr(), "reject missing opening");
    check(DocumentHxon.parse(source.replace("angle = 8deg", "angle = 90deg")).isErr(), "reject vertical taper");
    final box = source.replace('source = "b2"', 'source = "b1"');
    final hollow = DocumentHxon.parse(box).unwrap();
    defer hollow.close();
    near(hollow.result().volume(), 48000 - 56 * 36 * 18, "two millimetre inward shell");
    final outward = DocumentHxon.parse(box.replace("thickness = -2mm", "thickness = 2mm")).unwrap();
    defer outward.close();
    check(outward.result().bounds().get_max().get_x() > 31.9, "positive thickness builds outward");
  }

  static function patternedSolids():Void {
    final flange = Embed.text("../../examples/bolt-circle.part.hxon");
    final doc = DocumentHxon.parse(flange).unwrap();
    defer doc.close();
    final names = doc.result().elementNames(CadKit.ShapeKind.Face);
    for (i in 0...6) check(names.contains("hxon-b3:i" + i + ":hxon-b2:cyl.side"), "persistent drill instance " + i);
    check(DocumentHxon.parse(flange.replace("count = 6", "count = 1")).isErr(), "reject a singleton pattern");
    check(DocumentHxon.parse(flange.replace("span = 360deg", "span = 361deg")).isErr(), "reject repeated arcs");
    check(DocumentHxon.parse(flange.replace("span = 360deg", "radial = [0,0,1]")).isErr(),
      "reject radial direction parallel to axis");
    final source =
      'part "Array" #aa {
      length_unit = "cm"
      param "Pitch" #cc { value = 2cm }
      body "Row" #ab {
        block "Seed" #b1 { x = 1cm y = 1cm z = 1cm }
        linearPattern "Copies" #b2 { source = "b1" count = 3 spacing = param.pitch.value }
        mirror "Reflected" #b3 { source = "b2" offset = 4cm mode = "copy" }
      }
    }';
    final row = DocumentHxon.parse(source).unwrap();
    defer row.close();
    near(row.result().bounds().get_min().get_x(), 5.5, "offset in centimetres");
    final changed = row.editField("cc", "value", Units.lengthMm(30)).unwrap();
    defer changed.close();
    near(changed.result().bounds().get_min().get_x(), 4.5, "spacing follows parameter");
    check(changed.source.contains("spacing = param.pitch.value"), "retain spacing expression");
  }

  static function openPaths():Void {
    final source = Embed.text("../../examples/bent-tube.part.hxon");
    final tube = DocumentHxon.parse(source).unwrap();
    defer tube.close();
    final expected = 20 * Math.PI * (90 + 15 * Math.PI);
    near(tube.result().volume(), expected, "annular sweep with a tangent quarter bend");
    final names = tube.result().elementNames(CadKit.ShapeKind.Face);
    for (id in ["30", "31", "32"])
      check(names.find(n -> n.contains("hxon-a2:e." + id)) != null, "stable face from guide segment " + id);
    final copy =
      materia.cad.parametric.DocumentCodec.decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(tube.document));
    defer copy.close();
    near(copy.result().volume(), expected, "open guide survives graph round trip");
    final reversed = source.replace('start = "21" end = "23"', 'start = "23" end = "21" clockwise = true')
      .replace('line #32 { start = "23" end = "24"', 'line #32 { start = "24" end = "23"');
    final mixed = DocumentHxon.parse(reversed).unwrap();
    defer mixed.close();
    near(mixed.result().volume(), expected, "orient reversed path entities");
    final arcFirst = source.replace('line #30 { start = "20" end = "21" }', '')
      .replace('line #32', 'line #30 { start = "21" end = "20" } line #32');
    final shuffled = DocumentHxon.parse(arcFirst).unwrap();
    defer shuffled.close();
    near(shuffled.result().volume(), expected, "guide direction follows first authored arc");
    final spine = shuffled.featureByBlockId("a2")?.currentShape() ?? throw Exception("Missing guide");
    check(spine.elementName(CadKit.ShapeKind.Edge, 0).contains("e.30"), "start at the inlet even with a reversed line");
    final wider = DocumentHxon.parse(source.replace("length = 30mm", "length = 55mm")).unwrap();
    defer wider.close();
    near(wider.result().volume(), 20 * Math.PI * (90 + 27.5 * Math.PI), "tangencies follow a new bend radius");
    final edited = tube.editField("45", "length", Units.lengthMm(70)).unwrap();
    defer edited.close();
    near(edited.result().volume(), expected + 400 * Math.PI, "guide dimension rebuild");
    check(DocumentHxon.parse(source.replace("open_path = true", "")).isErr(), "keep closed profile validation");
    check(DocumentHxon.parse(source.replace('profile = "a1"', 'profile = "a2"')).isErr(), "guide cannot be a section");
    final extra = 'point #50 { x = 20mm y = 10mm } point #51 { x = 11mm y = 12mm } ';
    for (start in ["21", "51"]) {
      final link = extra + 'line #52 { start = "$start" end = "50" }';
      check(DocumentHxon.parse(source.replace("open_path = true", "open_path = true " + link)).isErr(),
        "reject branching or disconnected guide");
    }
    final corner = source.split("    fixed #40")[0].replace('arc #31 { center = "22"', 'line #31 {')
      + '  } sweep "Corner" #b1 { profile = "a1" path = "a2" } }';
    final polyline = corner.split('sweep "Corner"')[0].replace('output = "b1"', 'output = "a2"') + '}';
    final guide = DocumentHxon.parse(polyline).unwrap();
    defer guide.close();
    check(guide.result().subshapeCount(CadKit.ShapeKind.Edge) == 3, "sharp guide remains editable");
    switch DocumentHxon.parse(corner) {
      case Err(reason): check(reason.contains("tangent arc"), "explain how to fix sharp corners");
      case Ok(bad): bad.close();
        throw Exception("Sweep accepted a sharp corner");
    }
    check(DocumentHxon.parse(polyline.replace('x = 70mm y = 80mm', 'x = -20mm y = -30mm')).isErr(),
      "reject crossing between first and last segments");
    check(DocumentHxon.parse(polyline.replace('x = 70mm y = 80mm', 'x = 0mm y = 0mm')).isErr(),
      "reject a closed path in open mode");
  }

  static function profileOperations():Void {
    final profiles =
      'part "Transition" #aa { output = "b1"
      sketch "Base" #a1 { profile = "circle" width = 8mm }
      sketch "Top" #a2 { profile = "circle" width = 4mm z = 12mm }
    ';
    final reducer = profiles + 'loft "Reducer" #b1 { sections = ["a1", "a2"] ruled = true } }';
    final rod =
      'part "Rod" #aa { output = "b2"
      sketch "Section" #a1 { profile = "circle" width = 2mm x = -20mm y = -10mm }
      block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
      sweep "Rod" #b2 { profile = "a1" path = "b1" ';
    final seed = DocumentHxon.parse(rod.split('sweep "Rod"')[0].replace('"b2"', '"b1"') + '}').unwrap();
    defer seed.close();
    final edge = seed.result().subshape(CadKit.ShapeKind.Edge, 0);
    defer edge.close();
    final picked = rod + materia.cad.parametric.HxonEdgeSelector.fields(seed.result(), edge) + ' } }';
    final repair = materia.cad.parametric.HxonReferenceRepair.open(picked, "b2", "b2").unwrap();
    defer repair.close();
    final replaced = repair.replace(4).unwrap();
    check(replaced != picked, "replace the named path edge");
    for (source in [reducer, picked, replaced]) {
      final doc = DocumentHxon.parse(source).unwrap();
      defer doc.close();
      near(doc.result().volume(), Math.PI * (source == reducer ? 448 : 40), "section operation volume");
      final copy =
        materia.cad.parametric.DocumentCodec
        .decodeBytes(materia.cad.parametric.DocumentCodec.encodeBytes(doc.document));
      defer copy.close();
      near(copy.result().volume(), doc.result().volume(), "section operation codec");
    }
    for (invalid in [
      'loft "Bad" #b1 { sections = ["a1"] }',
      'loft "Bad" #b1 { sections = ["a1", "a1"] }',
      'sweep "Bad" #b1 { profile = "a2" path = "a2" }'
    ]) {
      check(DocumentHxon.parse(profiles + invalid + '}').isErr(), "reject invalid sections");
    }
  }

  static function datumGeometry():Void {
    final source = 'part "Datum Demo" #d001 {
  length_unit = "mm"
  output = "b4"

  block "Base" #b1 { x = 40mm y = 20mm z = 10mm }
  datumPlane "Top Offset" #dp1 { mode = "offset" base = "XY" offset = 15mm }
  datumPlane "Mid Height" #dp2 { mode = "midplane" base = "XY" offset = 0mm second_offset = 10mm }
  datumPlane "Tilted" #dp3 { mode = "angle" base = "XZ" angle = 45deg }
  datumPlane "Three Pt" #dp4 { mode = "threePoint" origin = [0, 0, 20] x_point = [10, 0, 20] y_point = [0, 10, 20] }
  datumPlane "Flipped Top" #dp5 { mode = "offset" from = "dp1" offset = 5mm flipped = true }
  datumPlane "Face Offset" #dp6 { mode = "offset" support = "b1" face_axis = [0, 0, 1] face_position = "max" offset = 4mm }
  datumAxis "Spin Axis" #da1 { origin_x = 0mm origin_y = 0mm origin_z = 0mm direction = [0, 0, 1] }
  datumAxis "Pin Axis" #da2 { origin_x = 10mm origin_y = 0mm origin_z = 15mm direction = [0, 0, 1] }

  sketch "Upper Pad Profile" #s1 { datum_plane = "dp1" profile = "rectangle" width = 20mm height = 10mm }
  extrude "Upper Pad" #b2 { source = "s1" amount = 5mm direction = [0, 0, 1] }
  cylinder "Datum Pin" #b3 { datum_axis = "da2" radius = 3mm from = 0mm to = 10mm }
  mirror "Mirrored Pin" #b4 { source = "b3" datum_plane = "dp1" mode = "both" }
}';
    final doc = DocumentHxon.parse(source).unwrap();
    defer doc.close();
    final dp1 = doc.datumPlane("dp1") ?? throw Exception("Missing dp1");
    near(dp1.origin.z, 15.0, "dp1 offset Z");
    final dp2 = doc.datumPlane("dp2") ?? throw Exception("Missing dp2");
    near(dp2.origin.z, 5.0, "dp2 midplane Z");
    final dp3 = doc.datumPlane("dp3") ?? throw Exception("Missing dp3");
    near(Math.abs(dp3.normal.z), Math.sin(Math.PI / 4), "dp3 45deg tilt");
    final dp4 = doc.datumPlane("dp4") ?? throw Exception("Missing dp4");
    near(dp4.origin.z, 20.0, "dp4 three-point origin Z");
    final dp5 = doc.datumPlane("dp5") ?? throw Exception("Missing dp5");
    near(dp5.origin.z, 20.0, "dp5 chained offset Z");
    near(dp5.normal.z, -1.0, "dp5 flipped normal Z");
    final dp6 = doc.datumPlane("dp6") ?? throw Exception("Missing dp6");
    near(dp6.origin.z, 14.0, "dp6 face-offset Z (10mm top + 4mm)");
    final da2 = doc.datumAxis("da2") ?? throw Exception("Missing da2");
    near(da2.origin.x, 10.0, "da2 origin X");
    near(da2.origin.z, 15.0, "da2 origin Z");

    final upperPad = doc.featureByBlockId("b2")?.currentShape() ?? throw Exception("Missing b2");
    near(upperPad.bounds().get_min().get_z(), 15.0, "sketch on datumPlane dp1 starts at Z=15");
    near(upperPad.bounds().get_max().get_z(), 20.0, "extrude on datumPlane dp1 ends at Z=20");

    final pin = doc.featureByBlockId("b3")?.currentShape() ?? throw Exception("Missing b3");
    near(pin.bounds().get_min().get_z(), 15.0, "cylinder on datumAxis da2 starts at Z=15");
    near(pin.bounds().get_max().get_z(), 25.0, "cylinder on datumAxis da2 ends at Z=25");

    // Mirror across dp1 (Z=15) mirrors pin [15..25] to [5..15], so combined bounds are Z=[5..25].
    near(doc.result().bounds().get_min().get_z(), 5.0, "mirror across datumPlane dp1 reaches Z=5");
    near(doc.result().bounds().get_max().get_z(), 25.0, "mirror across datumPlane dp1 keeps Z=25");

    // Datum axis drives revolve and circularPattern too.
    final revSource =
      'part "Datum Revolve" #d002 {
  length_unit = "mm"
  output = "r1"
  datumAxis "Z Axis" #da1 { origin_x = 0mm origin_y = 0mm origin_z = 0mm direction = [0, 0, 1] }
  profile "Ring" #pr1 {
    plane = "XZ"
    vertex "A" #v1 { u = 10mm v = 0mm }
    vertex "B" #v2 { u = 15mm v = 0mm }
    vertex "C" #v3 { u = 15mm v = 5mm }
    vertex "D" #v4 { u = 10mm v = 5mm }
  }
  revolve "Ring Solid" #r1 { source = "pr1" datum_axis = "da1" angle = 360deg }
  cylinder "Lug Pin" #c1 { radius = 2mm from = 0mm to = 5mm }
  circularPattern "Four Pins" #p1 { source = "c1" datum_axis = "da1" count = 4 radius = 12mm span = 360deg }
}';
    final revDoc = DocumentHxon.parse(revSource).unwrap();
    defer revDoc.close();
    near(revDoc.result().volume(), Math.PI * (15.0 * 15.0 - 10.0 * 10.0) * 5.0,
      "datumAxis revolve volume", 1.0);
    final patShape = revDoc.featureByBlockId("p1")?.currentShape() ?? throw Exception("Missing p1");
    near(patShape.volume(), 4.0 * Math.PI * 4.0 * 5.0, "datumAxis circularPattern volume", 0.5);
  }

  static function sheetMetalPart():Void {
    final source = 'part "Bracket" #sm01 {
  length_unit = "mm"
  output = "h1"

  constrained "Base Profile" #s1 {
    plane = "XY"
    point #p1 { x = 0mm y = 0mm }
    point #p2 { x = 80mm y = 0mm }
    point #p3 { x = 80mm y = 50mm }
    point #p4 { x = 0mm y = 50mm }
    line #l1 { start = "p1" end = "p2" }
    line #l2 { start = "p2" end = "p3" }
    line #l3 { start = "p3" end = "p4" }
    line #l4 { start = "p4" end = "p1" }
    fixed #c1 { point = "p1" }
    horizontal #c2 { line = "l1" }
    vertical #c3 { line = "l2" }
    horizontal #c4 { line = "l3" }
    vertical #c5 { line = "l4" }
    distance "Width" #c6 { start = "p1" end = "p2" length = 80mm }
    distance "Height" #c7 { start = "p2" end = "p3" length = 50mm }
  }
  sheetBase "Base Wall" #sh1 {
    source = "s1"
    material = "steel.mild"
    thickness = 2mm
    k_factor = 0.4
  }
  sheetFlange "Right Flange" #fl1 {
    source = "sh1"
    wall = 1
    edge_id = "sketch:l2"
    length = 25mm
    angle = 90deg
    radius = 2mm
  }
  sheetHem "Top Hem" #h1 {
    source = "fl1"
    wall = 2
    edge_id = "flange:tip"
    type = "open"
    length = 8mm
    gap = 1mm
  }
}';
    final doc = SheetHxon.parse(source).unwrap();
    defer doc.close();
    final sheet = SheetHxon.sheetFeature(doc) ?? throw Exception("Missing sheet output feature");
    check(sheet.sheet().walls().length == 3,
      'expected 3 walls (base + flange + hem), got ${sheet.sheet().walls().length}');
    check(sheet.sheet().bends().length == 2, 'expected 2 bends (flange + hem), got ${sheet.sheet().bends().length}');

    final pattern = SheetHxon.flatPattern(doc) ?? throw Exception("Missing flat pattern");
    check(pattern.bends().length == 2, "flat pattern exposes both bend lines");
    final flat = SheetHxon.flatShape(doc) ?? throw Exception("Missing flat 3D shape");
    defer flat.close();
    near(flat.bounds().get_max().get_z() - flat.bounds().get_min().get_z(), 2.0,
      "flat 3D sheet thickness equals 2mm");
    check(flat.bounds().get_max().get_x() - flat.bounds().get_min().get_x() > 105.0,
      "flat blank unfolds flange and hem length");

    final dxf = SheetHxon.exportFlat(doc, false);
    check(dxf.contains("SECTION") && dxf.contains("ENTITIES"), "DXF flat export contains valid DXF sections");
    final svg = SheetHxon.exportFlat(doc, true);
    check(svg.contains("<svg") && svg.contains("</svg>"), "SVG flat export contains valid SVG markup");

    // Incremental flange length edit should work cleanly and update blank width.
    final taller = doc.editField("fl1", "length", Units.lengthMm(35.0)).unwrap();
    defer taller.close();
    check(taller.lastEditWasIncremental, "sheetFlange length edit is incremental");
    final tallerFlat = SheetHxon.flatShape(taller) ?? throw Exception("Missing taller flat shape");
    defer tallerFlat.close();
    near((tallerFlat.bounds().get_max().get_x() - tallerFlat.bounds().get_min().get_x())
      - (flat.bounds().get_max().get_x() - flat.bounds().get_min().get_x()), 10.0,
      "increasing flange length by 10mm grows flat blank by 10mm");

    // Adjacent flanges + corner relief compile cleanly in .part.hxon.
    final cornerSource = source.replace('output = "h1"', 'output = "cr1"')
      .replace('sheetHem "Top Hem" #h1 {',
      'sheetFlange "Top Flange" #fl2 { source = "fl1" wall = 1 edge_id = "sketch:l3" length = 25mm angle = 90deg radius = 2mm }\n  sheetCorner "Corner Seam" #cr1 { source = "fl2" first_wall = 2 first_edge = "flange:end" second_wall = 3 second_edge = "flange:start" join = "gap" gap = 1mm relief = "round" relief_size = 2mm }\n  sheetHem "Top Hem" #h1 { active = false');
    final cornerDoc = SheetHxon.parse(cornerSource).unwrap();
    defer cornerDoc.close();
    check(SheetHxon.sheetFeature(cornerDoc) != null, "sheetCorner compiles into sheet output");
  }

  static function freeformSketchCurves():Void {
    // 1. Ellipse profile in .part.hxon -> exact analytical extruded volume pi * a * b * h.
    final ellipseSrc =
      'part "Elliptic Boss" #ef01 {
  length_unit = "mm"
  output = "b1"
  constrained "Oval" #s1 {
    plane = "XY"
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 20mm y = 0mm }
    ellipse #e1 { center = "p0" major_end = "p1" minor_radius = 10mm }
    fixed #c1 { point = "p0" }
    fixed #c2 { point = "p1" }
  }
  extrude "Boss" #b1 { source = "s1" amount = 5mm }
}';
    final ellipseDoc = DocumentHxon.parse(ellipseSrc).unwrap();
    defer ellipseDoc.close();
    near(ellipseDoc.result().volume(), Math.PI * 20.0 * 10.0 * 5.0, "extruded ellipse solid volume", 1.5);

    // 2. Spline + line profile with G1 continuity -> valid OCCT solid + HxonSketchPatch round trip.
    final splineSrc =
      'part "Spline Cam" #ef02 {
  length_unit = "mm"
  output = "b1"
  constrained "Cam" #s1 {
    plane = "XY"
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 30mm y = 0mm }
    point #p2 { x = 30mm y = 20mm }
    point #p3 { x = 15mm y = 26mm }
    point #p4 { x = 0mm y = 20mm }
    line #l1 { start = "p0" end = "p1" }
    line #l2 { start = "p1" end = "p2" }
    spline #sp1 { controls = ["p2", "p3", "p4"] degree = 2 }
    line #l3 { start = "p4" end = "p0" }
    fixed #c1 { point = "p0" }
    fixed #c2 { point = "p1" }
    fixed #c3 { point = "p2" }
    fixed #c4 { point = "p3" }
    fixed #c5 { point = "p4" }
  }
  extrude "Cam Solid" #b1 { source = "s1" amount = 8mm }
}';
    final splineDoc = DocumentHxon.parse(splineSrc).unwrap();
    defer splineDoc.close();
    check(splineDoc.result().volume() > 30.0 * 20.0 * 8.0, "spline cam extrudes with positive dome volume");

    // 3. Conic arc profile + HxonSketchPatch conic rho edit.
    final conicSrc =
      'part "Conic Fin" #ef03 {
  length_unit = "mm"
  output = "b1"
  constrained "Fin" #s1 {
    plane = "XY"
    point #p0 { x = 0mm y = 0mm }
    point #p1 { x = 40mm y = 0mm }
    point #p2 { x = 20mm y = 30mm }
    line #l1 { start = "p0" end = "p1" }
    conic #cn1 { start = "p1" apex = "p2" end = "p0" rho = 0.5 }
    fixed #c1 { point = "p0" }
    fixed #c2 { point = "p1" }
    fixed #c3 { point = "p2" }
  }
  extrude "Fin Solid" #b1 { source = "s1" amount = 4mm }
}';
    final conicDoc = DocumentHxon.parse(conicSrc).unwrap();
    defer conicDoc.close();
    final vol05 = conicDoc.result().volume();
    check(vol05 > 1000.0, "conic profile extrudes to solid");
    final feat = conicDoc.featureByBlockId("s1") as? ConstrainedSketchFeature ?? throw Exception("Missing s1");
    final candidate = feat.sketch().copy();
    final oldConic = candidate.entities().find(e -> e.id == "cn1") ?? throw Exception("Missing cn1");
    candidate.replaceEntity(oldConic.withRadius(0.7));
    final solved = candidate.solve();
    final patch = materia.cad.parametric.HxonSketchPatch.build(conicDoc, "s1", feat.sketch(), candidate,
      solved).unwrap();
    final sharper = DocumentHxon.parse(patch.source).unwrap();
    defer sharper.close();
    check(sharper.result().volume() > vol05 + 100.0, "increasing conic rho via HxonSketchPatch grows area");
  }

  static function helixAndRibFeatures():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Helical coil spring + body block + lossless editField
      final springSrc =
        'part "Coil Spring" #hs01 {
  length_unit = "mm"
  body "SpringBody" #sb1 {
    helix "Spring" #h1 {
      radius = 14mm
      turns = 2.5
      pitch = 8mm
      wire_radius = 1.8mm
      segments_per_turn = 24
    }
  }
}';
      final springDoc = DocumentHxon.parse(springSrc).unwrap();
      defer springDoc.close();
      final springVol = springDoc.result().volume();
      check(springVol > 1000.0, "coil spring produces positive solid volume");
      final springBounds = springDoc.result().bounds();
      near(springBounds.get_min().get_x(), -15.8, "coil spring min X", 0.3);
      near(springBounds.get_max().get_x(), 15.8, "coil spring max X", 0.3);
      check(springDoc.timeline().exists(step -> step.id == "h1" && step.kind == "helix"),
        "timeline records helix step");

      final tallerSpring = springDoc.editField("h1", "pitch", Units.lengthMm(12.0)).unwrap();
      defer tallerSpring.close();
      check(tallerSpring.result().bounds().get_max().get_z() > springBounds.get_max().get_z() + 8.0,
        "editing helix pitch extends Z height");

      // 2. Tapered left-handed helix with datumAxis + rectangular sketch profile + cut thread on cylinder
      final threadSrc =
        'part "Threaded Pin" #tp01 {
  length_unit = "mm"
  datumAxis "PinAxis" #ax1 { origin_x = 0mm origin_y = 0mm origin_z = 0mm direction = [0, 0, 1] }
  cylinder "Shaft" #c1 { radius = 12mm from = -3mm to = 23mm }
  sketch "Groove" #sk1 { profile = "rectangle" width = 3mm height = 3mm }
  helix "Thread" #h1 {
    datum_axis = #ax1
    target = #c1
    operation = "cut"
    profile = #sk1
    radius = 12mm
    turns = 2
    pitch = 10mm
    left_handed = true
    segments_per_turn = 24
  }
}';
      final threadDoc = DocumentHxon.parse(threadSrc).unwrap();
      defer threadDoc.close();
      final fullCylVol = Math.PI * 12.0 * 12.0 * 26.0;
      final threadVol = threadDoc.result().volume();
      check(threadVol > fullCylVol * 0.8 && threadVol < fullCylVol - 500.0,
        "helical thread cut removes groove volume from shaft");

      // 3. Closed gusset rib fused onto L-bracket -> exact analytical volume
      final gussetSrc =
        'part "Gusset Bracket" #gb01 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 5mm align = ["min", "centre", "max"] }
  block "Wall" #w1 { x = 5mm y = 30mm z = 45mm align = ["max", "centre", "min"] }
  boolean "Bracket" #br1 { operation = "fuse" first = #b1 second = #w1 }
  profile "GussetTri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 0mm v = 0mm }
    vertex "v1" { u = 30mm v = 0mm }
    vertex "v2" { u = 0mm v = 30mm }
  }
  rib "Gusset" #r1 {
    target = #br1
    profile = #pr1
    thickness = 6mm
    side = "midplane"
  }
}';
      final gussetDoc = DocumentHxon.parse(gussetSrc).unwrap();
      defer gussetDoc.close();
      // Base is [0,40]x[-15,15]x[-5,0], Wall is [-5,0]x[-15,15]x[0,45] -> zero overlap; Gusset triangle 30x30x6
      final expectedGussetVol = 40.0 * 30.0 * 5.0 + 5.0 * 30.0 * 45.0 + 0.5 * 30.0 * 30.0 * 6.0;
      near(gussetDoc.result().volume(), expectedGussetVol, "closed gusset rib analytical volume", 1e-2);
      check(gussetDoc.timeline().exists(step -> step.id == "r1" && step.kind == "rib"),
        "timeline records rib step");

      // 4. Open-path drafted L-web rib fused to floor plate
      final webSrc =
        'part "Stiffened Floor" #sf01 {
  length_unit = "mm"
  block "Floor" #f1 { x = 80mm y = 60mm z = 5mm align = ["centre", "centre", "max"] }
  constrained "WebSpine" #ws1 {
    open_path = true
    plane = "XY"
    point #p0 { x = -25mm y = 0mm }
    point #p1 { x = 15mm y = 0mm }
    point #p2 { x = 15mm y = 20mm }
    line #l0 { start = "p0" end = "p1" }
    line #l1 { start = "p1" end = "p2" }
  }
  rib "Stiffener" #r1 {
    target = #f1
    path = #ws1
    thickness = 4mm
    depth = 12mm
    draft = 2deg
  }
}';
      final webDoc = DocumentHxon.parse(webSrc).unwrap();
      defer webDoc.close();
      final basePlateVol = 80.0 * 60.0 * 5.0;
      check(webDoc.result().volume() > basePlateVol + 2000.0, "open-path drafted web rib adds stiffener volume");
      near(webDoc.result().bounds().get_max().get_z(), 12.0, "open-path web rib top Z", 0.05);

      // Toggle suppression on rib exposes underlying floor plate cleanly
      final suppressedSrc = webDoc.toggleSource("r1").unwrap();
      final suppressedDoc = DocumentHxon.parse(suppressedSrc).unwrap();
      defer suppressedDoc.close();
      near(suppressedDoc.result().volume(), basePlateVol, "suppressed rib restores base plate volume", 1e-2);
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(),
      'helixAndRibFeatures leaked handles: shapes ${before.get_shapeCount()}->${after.get_shapeCount()}, ops ${before.get_operationCount()}->${after.get_operationCount()}');
  }

  static function wave5CounterboreCountersinkAndThreadFeatures():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Shorthand counterbore_* and countersink_* hole fields in .part.hxon
      final plateSrc =
        'part "Recessed Plate" #rp01 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 40mm z = 16mm }
  hole "CBore" #h1 {
    target = #b1
    mode = "through-all"
    x = -15mm
    y = 0mm
    diameter = 6mm
    counterbore_diameter = 12mm
    counterbore_depth = 5mm
  }
  hole "CSink" #h2 {
    target = #h1
    mode = "through-all"
    x = 15mm
    y = 0mm
    diameter = 6mm
    countersink_diameter = 14mm
    countersink_angle = 90deg
  }
}';
      final plateDoc = DocumentHxon.parse(plateSrc).unwrap();
      defer plateDoc.close();
      final cbVol = Math.PI * 36.0 * 5.0 + Math.PI * 9.0 * 11.0;
      final csVol = (Math.PI / 3.0) * 4.0 * (49.0 + 21.0 + 9.0) + Math.PI * 9.0 * 12.0;
      near(plateDoc.result().volume(), 60.0 * 40.0 * 16.0 - cbVol - csVol,
        "counterbore + countersink shorthand volume", 0.1);

      // 2. Physical M8x1.25 external thread + suppression restores full cylinder
      final extSrc =
        'part "M8 Bolt" #tb01 {
  length_unit = "mm"
  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 7.5mm }
  thread "M8" #t1 {
    target = #s1
    major_diameter = 8mm
    pitch = 1.25mm
    length = 7.5mm
    segments_per_turn = 24
  }
}';
      final extDoc = DocumentHxon.parse(extSrc).unwrap();
      defer extDoc.close();
      final shaftVol = Math.PI * 16.0 * 7.5;
      final rMinor = 0.5 * (8.0 - 1.0825317547305482 * 1.25);
      final coreVol = Math.PI * rMinor * rMinor * 7.5;
      check(extDoc.result().volume() > coreVol && extDoc.result().volume() < shaftVol,
        "physical M8x1.25 external thread cuts helical groove");
      final supSrc = extDoc.toggleSource("t1").unwrap();
      final supDoc = DocumentHxon.parse(supSrc).unwrap();
      defer supDoc.close();
      near(supDoc.result().volume(), shaftVol, "suppressed thread restores cylinder volume", 0.05);

      // 3. Cosmetic thread leaves cylinder intact
      final cosSrc =
        'part "Cosmetic M8" #tc01 {
  length_unit = "mm"
  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 10mm }
  thread "M8" #t1 {
    target = #s1
    diameter = 8mm
    pitch = 1.25mm
    length = 10mm
    cosmetic = true
  }
}';
      final cosDoc = DocumentHxon.parse(cosSrc).unwrap();
      defer cosDoc.close();
      near(cosDoc.result().volume(), Math.PI * 16.0 * 10.0, "cosmetic thread leaves cylinder intact", 0.05);
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(),
      'wave5CounterboreCountersinkAndThreadFeatures leaked handles');
  }

  static function wave6SplitThroughAllAndBoltCircleFeatures():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Split by datumPlane (positive & negative) + suppression restores full block
      final splitSrc =
        'part "Split Block" #w6sp1 {
  length_unit = "mm"
  datumPlane "MidPlane" #dp1 { base = "XY" offset = 7mm }
  block "Base" #b1 { x = 40mm y = 30mm z = 20mm }
  split "Trim" #s1 {
    plane = #dp1
    keep = "positive"
  }
}';
      final splitDoc = DocumentHxon.parse(splitSrc).unwrap();
      defer splitDoc.close();
      near(splitDoc.result().volume(), 40.0 * 30.0 * 13.0, "split datumPlane positive volume", 0.05);
      final supSrc = splitDoc.toggleSource("s1").unwrap();
      final supDoc = DocumentHxon.parse(supSrc).unwrap();
      defer supDoc.close();
      near(supDoc.result().volume(), 40.0 * 30.0 * 20.0, "suppressed split restores full block", 0.05);

      // 2. through_all = true on extrude cut + automatic adaptation when thickness increases
      final cutSrc =
        'part "Through Cut Plate" #w6ec1 {
  length_unit = "mm"
  param "thick" #p_t { value = 12mm export = true }
  block "Base" #b1 { x = 60mm y = 40mm z = param.thick.value }
  sketch "Cutout" #sk1 { profile = "rectangle" width = 20mm height = 10mm plane = "XY" }
  extrude "CutSlot" #e1 {
    source = #sk1
    target = #b1
    mode = "cut"
    through_all = true
  }
}';
      final cutDoc1 = DocumentHxon.parse(cutSrc).unwrap();
      defer cutDoc1.close();
      near(cutDoc1.result().volume(), (60.0 * 40.0 - 20.0 * 10.0) * 12.0, "through_all extrude cut 12mm", 0.05);
      final thickerDoc = cutDoc1.editField("p_t", "value", Number(28.0, "length")).unwrap();
      defer thickerDoc.close();
      near(thickerDoc.result().volume(), (60.0 * 40.0 - 20.0 * 10.0) * 28.0,
        "through_all extrude cut adapts to 28mm thickness", 0.05);

      // 3. Flange with center bore + 6x counterbored through_all bolt-circle + split trim
      final flangeSrc =
        'part "Bolt Flange" #w6bf1 {
  length_unit = "mm"
  cylinder "Disc" #c1 { radius = 40mm from = 0mm to = 12mm }
  hole "CenterBore" #h0 {
    target = #c1
    diameter = 20mm
    through_all = true
  }
  hole "BoltCircle" #h1 {
    target = #h0
    diameter = 6mm
    counterbore_diameter = 11mm
    counterbore_depth = 4mm
    through_all = true
    bolt_circle_diameter = 56mm
    count = 6
    start_angle = 0deg
    span_angle = 360deg
  }
  split "HalfFlange" #s1 {
    origin = [0, 0, 0]
    normal = [0, 1, 0]
    keep = "positive"
  }
}';
      final flangeDoc = DocumentHxon.parse(flangeSrc).unwrap();
      defer flangeDoc.close();
      final fullFlange = Math.PI * 1600.0 * 12.0 - Math.PI * 100.0 * 12.0
        - 6.0 * (Math.PI * 30.25 * 4.0 + Math.PI * 9.0 * 8.0);
      near(flangeDoc.result().volume(), 0.5 * fullFlange, "bolt-circle counterbored flange + split volume", 0.5);
    }

    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(),
      'wave6SplitThroughAllAndBoltCircleFeatures leaked handles');
  }

  static function wave7SketchPrimitivesAndSheetCutFlatPattern():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // 1. Plate with hex polygon (`across_flats`), rotated `slot`, and `ellipse` cutouts in one `sketch`
      final plateSrc =
        'part "Wave7 Primitives" #w7p1 {
  length_unit = "mm"
  sketch "Plate" #s1 {
    profile = "rectangle"
    width = 100mm
    height = 60mm
    plane = "XY"
    cutout "Hex" #c1 { profile = "polygon" sides = 6 across_flats = 14mm x = 0mm y = 0mm }
    cutout "Slot" #c2 { profile = "slot" length = 22mm width = 6mm x = -30mm y = 0mm angle = 90deg }
    cutout "Oval" #c3 { profile = "ellipse" rx = 10mm ry = 6mm x = 30mm y = 0mm angle = 20deg }
  }
  extrude "Body" #e1 { source = #s1 amount = 5mm }
}';
      final plateDoc = DocumentHxon.parse(plateSrc).unwrap();
      defer plateDoc.close();
      final expectedPlateVol = (100.0 * 60.0 - (Math.sqrt(3.0) * 0.5) * 14.0 * 14.0
        - (Math.PI * 9.0 + 16.0 * 6.0) - Math.PI * 10.0 * 6.0) * 5.0;
      near(plateDoc.result().volume(), expectedPlateVol, "Wave7 multi-cutout plate analytical OCCT volume", 0.25);

      // 2. Sheet-metal U-bracket with downstream extrude slot cut + hole -> exact flat pattern & SVG/DXF layers
      final sheetSrc =
        'part "Wave7 Sheet Bracket" #w7sb1 {
  length_unit = "mm"
  output = "cut1"
  sketch "Base" #sb { profile = "rectangle" width = 90mm height = 50mm plane = "XY" }
  sheetBase "Wall" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }
  sheetFlange "Left" #fl1 { source = #sh1 wall = 1 edge_id = "left" length = 25mm angle = 90deg radius = 2mm }
  sheetFlange "Right" #fl2 { source = #fl1 wall = 1 edge_id = "right" length = 25mm angle = 90deg radius = 2mm }
  sketch "CenterSlot" #ss { profile = "slot" length = 20mm width = 8mm plane = "XY" z = 5mm }
  extrude "CutSlot" #cut1 { source = #ss target = #fl2 operation = "cut" through_all = true direction = [0, 0, -1] }
}';
      final sheetDoc = SheetHxon.parse(sheetSrc).unwrap();
      defer sheetDoc.close();
      final flat = SheetHxon.flatPattern(sheetDoc) ?? throw Exception("Missing flat pattern after extrude cut");
      check(flat.bends().length == 2, "flat pattern has 2 bends");
      check(flat.regions().length == 1 && flat.regions()[0].loops().length == 2,
        "downstream extrude slot cut unfolds into flat pattern hole");
      final svg = SheetHxon.exportFlat(sheetDoc, true);
      final dxf = SheetHxon.exportFlat(sheetDoc, false);
      check(svg.contains('id="OUTLINE"') && svg.contains('id="BEND_UP"') && svg.contains('id="CUTOUTS"'),
        "SVG flat pattern contains OUTLINE, BEND_UP, and CUTOUTS");
      check(dxf.contains("OUTLINE") && dxf.contains("BEND_UP") && dxf.contains("CUTOUTS"),
        "DXF flat pattern contains OUTLINE, BEND_UP, and CUTOUTS");
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(),
      "wave7SketchPrimitivesAndSheetCutFlatPattern leaked handles");
  }

  /** The single thread of `shape`, which names one cylindrical face of `radius`. */
  static function threadOn(shape:materia.cad.Shape, designation:String, radius:Float,
      internal:Bool):materia.cad.threads.ThreadedFace {
    final threads = shape.threadedFaces();
    check(threads.length == 1, '$designation: expected one thread, got ${threads.length}');
    final thread = threads[0];
    check(thread.spec.designation == designation, 'thread designation is ${thread.spec.designation}');
    near(thread.spec.majorDiameter, 8.0, "thread major diameter", 1e-9);
    near(thread.spec.pitch, 1.25, "thread pitch", 1e-9);
    check(thread.spec.internal == internal, '$designation internal side');
    final indices = Threads.namedIndices(shape, thread.faceName);
    check(indices.length == 1, 'thread face ${thread.faceName} resolves to ${indices.length} faces');
    final face = shape.subshape(CadKit.ShapeKind.Face, indices[0]);
    defer face.close();
    check(face.surfaceKind() == CadKit.SurfaceKind.Cylinder, "thread face is a cylinder");
    near(face.faceAxis().get_radius(), radius, "thread face radius", 1e-6);
    return thread;
  }

  static function semanticThreads():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      // A cosmetic `thread` block marks the shaft; a modeled one only cuts.
      final stud =
        'part "Stud" #st01 {
  length_unit = "mm"
  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 7.5mm }
  thread "M8" #t1 {
    target = #s1
    major_diameter = 8mm
    pitch = 1.25mm
    length = 7.5mm
    cosmetic = true
  }
}';
      final studDoc = DocumentHxon.parse(stud).unwrap();
      defer studDoc.close();
      final external = threadOn(studDoc.result(), "M8", 4.0, false);
      near(external.length ?? 0.0, 7.5, "thread length", 1e-9);
      check(Threads.ofShape(studDoc.result()).length == 1, "the thread is visible on the shaft");
      final suppressed = DocumentHxon.parse(studDoc.toggleSource("t1").unwrap()).unwrap();
      defer suppressed.close();
      check(suppressed.result().threadedFaces().length == 0, "a suppressed thread marks nothing");
      final modeled = DocumentHxon.parse(stud.replace("cosmetic = true", "cosmetic = false")).unwrap();
      defer modeled.close();
      check(modeled.result().threadedFaces().length == 0, "a modeled thread is geometry only");

      // A tapped hole marks its bore, and the mark survives a chamfer of the bore's mouth.
      final tapped =
        'part "Tapped Plate" #tp01 {
  length_unit = "mm"
  block "Base" #b1 { x = 30mm y = 30mm z = 10mm }
  hole "Tap" #h1 {
    target = #b1
    mode = "through-all"
    diameter = 6.8mm
    thread = "M8"
  }
  chamfer "Mouth" #c1 {
    source = #h1
    distance = 0.5mm
    edge_geometry = "circle"
    edge_position = "max"
    edge_axis = [0, 0, 1]
    expected_count = 1
  }
}';
      final doc = DocumentHxon.parse(tapped).unwrap();
      defer doc.close();
      threadOn(doc.featureByBlockId("h1")?.currentShape() ?? throw Exception("Missing hole"), "M8", 3.4, true);
      threadOn(doc.result(), "M8", 3.4, true);

      final part = PartComponent.describe("parts/tapped-plate", tapped).unwrap().build(Map()).unwrap();
      final compiled = BlueprintCompiler.compile(part).unwrap();
      defer compiled.close();
      threadOn(compiled.part.shape, "M8", 3.4, true);

      // A blind tapped hole in a named body, with its own thread depth, and a `thread` block on a plain bore.
      final blind =
        'part "Two Bosses" #tb01 {
  length_unit = "mm"
  body "Left" #bl {
    block "Base" #b1 { x = 20mm y = 20mm z = 12mm }
    hole "Tap" #h1 {
      mode = "blind"
      depth = 10mm
      diameter = 6.8mm
      thread = "M8"
      thread_depth = 8mm
    }
  }
  body "Right" #br {
    block "Right Base" #b2 { x = 20mm y = 20mm z = 12mm }
    hole "Bore" #h2 { mode = "through-all" diameter = 6.8mm }
    thread "M8" #t2 {
      target = #h2
      major_diameter = 8mm
      pitch = 1.25mm
      length = 12mm
      origin_z = -6mm
      side = "internal"
      cosmetic = true
    }
  }
}';
      final bodies = DocumentHxon.parse(blind).unwrap();
      defer bodies.close();
      final left = threadOn(bodies.featureByBlockId("h1")?.currentShape() ?? throw Exception("Missing left"),
        "M8", 3.4, true);
      near(left.length ?? 0.0, 8.0, "blind thread depth", 1e-5);
      threadOn(bodies.featureByBlockId("t2")?.currentShape() ?? throw Exception("Missing right"), "M8", 3.4, true);
      check(bodies.result().threadedFaces().length == 2, "both bodies keep their threads in the part");
      final both = BlueprintCompiler.compile(PartComponent.describe("parts/two-bosses", blind).unwrap().build(Map())
        .unwrap()).unwrap();
      defer both.close();
      check(both.part.shape.threadedFaces().length == 2, "both compiled bodies keep their threads");

      // A later cut through the tapped bore keeps its thread.
      final drilled = tapped.replace('chamfer "Mouth" #c1 {',
        'cylinder "Cross" #x1 {
    radius = 1mm from = -20mm to = 20mm origin_z = 5mm axis = [1, 0, 0]
  }
  boolean "Drill" #d1 { operation = "cut" first = #h1 second = #x1 }
  chamfer "Mouth" #c1 {')
        .replace("source = #h1", "source = #d1");
      final crossed = DocumentHxon.parse(drilled).unwrap();
      defer crossed.close();
      threadOn(crossed.result(), "M8", 3.4, true);

      check(DocumentHxon.parse(tapped.replace('thread = "M8"', 'thread = "Q8"')).isErr(), "reject unknown thread");
      check(DocumentHxon.parse(tapped.replace("diameter = 6.8mm", "diameter = 8.5mm")).isErr(),
        "reject a tap drill above the major diameter");
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(), "semanticThreads leaked handles");
  }

  /** Every thread of `shape` as text, in a fixed order. */
  static function threadText(shape:materia.cad.Shape):String {
    final lines = [for (thread in shape.threadedFaces()) {
      final indices = Threads.namedIndices(shape, thread.faceName);
      check(indices.length == 1, 'thread face ${thread.faceName} resolves to ${indices.length} faces');
      '${thread.spec.designation} ${thread.spec.majorDiameter} ${thread.spec.pitch} ${thread.spec.internal} '
        + '${thread.faceName} ${Math.round(thread.start * 1e6)} ${thread.direction} '
        + '${Math.round((thread.length ?? -1.0) * 1e6)}';
    }];
    lines.sort((a, b) -> std.Comparison.compare(a, b));
    return lines.join("\n");
  }

  /** The part compiled by `BlueprintCompiler`, with the threads `DocumentHxon` gives, and without the document. */
  static function fastThreads(name:String, source:String, count:Int, fast:Bool = true):Void {
    final doc = DocumentHxon.parse(source).unwrap();
    defer doc.close();
    check(doc.result().threadedFaces().length == count,
      '$name: the document has ${doc.result().threadedFaces().length} threads');
    final part = PartComponent.describe("parts/" + name, source).unwrap().build(Map()).unwrap();
    final compiled = BlueprintCompiler.compile(part).unwrap();
    defer compiled.close();
    check((compiled.document == null) == fast, '$name: compiled by the ${fast ? "document" : "FeatureGraph"}');
    near(compiled.part.shape.volume(), doc.result().volume(), '$name volume', 1e-3);
    final expected = threadText(doc.result());
    final actual = threadText(compiled.part.shape);
    check(actual == expected, '$name threads differ:\n$actual\nexpected:\n$expected');
  }

  static function fastPathThreads():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final plate =
        'part "Threaded Plate" #fp01 {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 10mm }
  hole "Bore" #h2 { x = 10mm diameter = 6.8mm }
  thread "M8" #t1 {
    target = #h2
    major_diameter = 8mm
    pitch = 1.25mm
    length = 10mm
    origin_x = 10mm
    origin_z = -5mm
    side = "internal"
    cosmetic = true
  }
  hole "Tap" #h1 { x = -10mm diameter = 6.8mm thread = "M8" }
  chamfer "Mouth" #c1 {
    distance = 0.5mm
    edge_geometry = "circle"
    edge_position = "max"
    edge_axis = [0, 0, 1]
    expected_count = 2
  }
}';
      fastThreads("plate", plate, 2);
      fastThreads("bolt-circle",
        'part "Flange" #fp02 {
  length_unit = "mm"
  block "Base" #b1 { x = 60mm y = 60mm z = 10mm }
  hole "Taps" #h1 { diameter = 6.8mm thread = "M8" depth = 8mm thread_depth = 6mm bolt_circle_radius = 20mm count = 3 }
}',
        3);
      fastThreads("tapped-style",
        'part "Tapped Style" #fp02b {
  length_unit = "mm"
  block "Base" #b1 { x = 40mm y = 30mm z = 10mm }
  hole "Tap" #h1 { style = "tapped" diameter = 6.8mm thread = "M8" depth = 8mm }
}',
        1);
      // The copies of a pattern carry threads only the document can follow.
      fastThreads("pattern",
        'part "Row" #fp03 {
  length_unit = "mm"
  block "Base" #b1 { x = 30mm y = 30mm z = 10mm }
  hole "Tap" #h1 { diameter = 6.8mm thread = "M8" }
  linearPattern "Row" #p1 { source = #h1 count = 2 spacing = 40mm }
}',
        2, false);

      // A sheet part has no document without its extension, so its threads come from the FeatureGraph run alone.
      final sheet =
        'part "Sheet" #fp04 {
  length_unit = "mm"
  constrained "Outline" #s1 {
    plane = "XY"
    point #p1 { x = -30mm y = -20mm }
    point #p2 { x = 30mm y = -20mm }
    point #p3 { x = 30mm y = 20mm }
    point #p4 { x = -30mm y = 20mm }
    line #l1 { start = "p1" end = "p2" }
    line #l2 { start = "p2" end = "p3" }
    line #l3 { start = "p3" end = "p4" }
    line #l4 { start = "p4" end = "p1" }
  }
  sheetBase "Wall" #sh1 { source = "s1" material = "steel.mild" thickness = 3mm k_factor = 0.4 }
  hole "Tap" #h1 { target = #sh1 diameter = 6.8mm thread = "M8" }
}';
      final sheetPart = PartComponent.describe("parts/sheet", sheet).unwrap().build(Map()).unwrap();
      final compiled = BlueprintCompiler.compile(sheetPart).unwrap();
      defer compiled.close();
      check(compiled.document == null, "the sheet part runs on the FeatureGraph");
      threadOn(compiled.part.shape, "M8", 3.4, true);
      final unnamed = BlueprintCompiler.compile(PartComponent.describe("parts/sheet-unnamed",
        sheet.replace(' #h1 {', ' {')).unwrap().build(Map()).unwrap()).unwrap();
      defer unnamed.close();
      threadOn(unnamed.part.shape, "M8", 3.4, true);
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(), "fastPathThreads leaked handles");
  }

  /** The bore of the one thread of `shape`, which has the given designation and stands at `x`. */
  static function checkBody(shape:materia.cad.Shape, label:String, designation:String, radius:Float, x:Float):Void {
    near(shape.volume(), 40.0 * 40.0 * 12.0 - Math.PI * radius * radius * 12.0, '$label volume', 1e-2);
    final threads = shape.threadedFaces();
    check(threads.length == 1 && threads[0].spec.designation == designation, '$label: expected one $designation');
    final indices = Threads.namedIndices(shape, threads[0].faceName);
    check(indices.length == 1, '$label: the thread face resolves');
    final face = shape.subshape(CadKit.ShapeKind.Face, indices[0]);
    defer face.close();
    near(face.faceAxis().get_radius(), radius, '$label bore radius', 1e-6);
    near(face.faceAxis().get_origin().get_x(), x, '$label bore position', 1e-6);
  }

  static function repeatedBlockLabels():Void {
    final before = CadKit.resourceCountsGetChecked();
    {
      final source =
        'part "TwoBodies" #tb {
  length_unit = "mm"
  body "Left" {
    block "Base" #b1 { x = 40mm y = 40mm z = 12mm align = ["max", "centre", "min"] }
    hole "Tap" #h1 { x = 0mm y = 0mm diameter = 6.8mm thread = "M8" depth = 12mm }
  }
  body "Right" {
    block "Base" #b2 { x = 40mm y = 40mm z = 12mm align = ["min", "centre", "min"] }
    hole "Tap" #h2 { x = 0mm y = 0mm diameter = 5mm thread = "M6" depth = 12mm }
  }
}';
      final doc = DocumentHxon.parse(source).unwrap();
      defer doc.close();
      check(doc.bodies.length == 2, "two bodies");
      for (body in doc.bodies) {
        final solid = body.output.currentShape() ?? throw Exception("Missing body solid");
        if (body.name == "Left") checkBody(solid, "document Left", "M8", 3.4, -20.0);
        else checkBody(solid, "document Right", "M6", 2.5, 20.0);
      }
      // A literal edit goes to the block it names, not to its namesake.
      final wider = doc.editField("h2", "diameter", Units.lengthMm(5.2)).unwrap();
      defer wider.close();
      for (body in wider.bodies) {
        final solid = body.output.currentShape() ?? throw Exception("Missing edited solid");
        if (body.name == "Left") checkBody(solid, "edited Left", "M8", 3.4, -20.0);
        else checkBody(solid, "edited Right", "M6", 2.6, 20.0);
      }

      final part = PartComponent.describe("parts/two-bodies", source).unwrap().build(Map()).unwrap();
      final left = BlueprintCompiler.compile(PurePartComponent.bodyBlueprint(part, "Left").unwrap()).unwrap();
      defer left.close();
      checkBody(left.part.shape, "#Left", "M8", 3.4, -20.0);
      final right = BlueprintCompiler.compile(PurePartComponent.bodyBlueprint(part, "Right").unwrap()).unwrap();
      defer right.close();
      checkBody(right.part.shape, "#Right", "M6", 2.5, 20.0);
      fastThreads("two-bodies", source, 2);

      // Duplicate sheetBase labels across two bodies must resolve independently via SheetHxon.
      final twoSheets =
        'part "TwoSheets" #ts {
  length_unit = "mm"
  body "Thin" {
    constrained "Profile" #s1 {
      plane = "XY"
      point #p1 { x = 0mm y = 0mm }
      point #p2 { x = 40mm y = 0mm }
      point #p3 { x = 40mm y = 30mm }
      point #p4 { x = 0mm y = 30mm }
      line #l1 { start = "p1" end = "p2" }
      line #l2 { start = "p2" end = "p3" }
      line #l3 { start = "p3" end = "p4" }
      line #l4 { start = "p4" end = "p1" }
    }
    sheetBase "Wall" #sb1 { source = #s1 material = "steel.mild" thickness = 2mm k_factor = 0.4 }
  }
  body "Thick" {
    constrained "Profile" #s2 {
      plane = "XY"
      point #p5 { x = 60mm y = 0mm }
      point #p6 { x = 100mm y = 0mm }
      point #p7 { x = 100mm y = 30mm }
      point #p8 { x = 60mm y = 30mm }
      line #l5 { start = "p5" end = "p6" }
      line #l6 { start = "p6" end = "p7" }
      line #l7 { start = "p7" end = "p8" }
      line #l8 { start = "p8" end = "p5" }
    }
    sheetBase "Wall" #sb2 { source = #s2 material = "steel.mild" thickness = 5mm k_factor = 0.4 }
  }
}';
      final sheetDoc = SheetHxon.parse(twoSheets).unwrap();
      defer sheetDoc.close();
      check(sheetDoc.bodies.length == 2, "two sheet bodies");
      final thinVol = (sheetDoc.bodies[0].output.currentShape() ?? throw Exception("missing Thin")).volume();
      final thickVol = (sheetDoc.bodies[1].output.currentShape() ?? throw Exception("missing Thick")).volume();
      check(Math.abs(thinVol - 40.0 * 30.0 * 2.0) < 1e-3, 'Thin sheet volume: $thinVol');
      check(Math.abs(thickVol - 40.0 * 30.0 * 5.0) < 1e-3, 'Thick sheet volume: $thickVol');
    }
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(), "repeatedBlockLabels leaked handles");
  }

  public static function run():Void {
    fastPathThreads();
    repeatedBlockLabels();
    semanticThreads();
    wave7SketchPrimitivesAndSheetCutFlatPattern();
    wave6SplitThroughAllAndBoltCircleFeatures();
    wave5CounterboreCountersinkAndThreadFeatures();
    helixAndRibFeatures();
    freeformSketchCurves();
    datumGeometry();
    sheetMetalPart();
    openPaths();
    profileOperations();
    patternedSolids();
    faceFinishes();
    variantPart();
    constrainedProfile();
    occtSolidParityAndIncrementalEdit();
    setFieldRenameAndMove();
    profileRevolveBlockAndUnits();
  }
}
