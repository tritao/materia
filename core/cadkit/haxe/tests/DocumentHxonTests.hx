import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.SketchFeature;
import projectkit.authoring.DocumentVariant;
import std.document.StructureEdit;
import std.expression.Units;
import std.schema.HxonPath;

class DocumentHxonTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("DocumentHxonTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('DocumentHxonTests failed ($message): expected $expected, got $actual');
  }

  static function mountingPlateSource():String return Embed.text("../../examples/mounting-plate.part.hxon");

  /** Build the exact programmatic CadKit equivalent of mounting-plate.part.hxon to verify OCCT parity. */
  static function buildManualMountingPlate(bossRadius:Float = 16.0):Document {
    final doc = new Document();
    final outline = doc.add(new SketchFeature("rounded-rectangle", 120.0, 80.0, Plane.XY(), 8.0));
    final extrude = doc.add(ExtrudeFeature.along(outline, 12.0, Vector.Z()));
    final topFace = new SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    final boreTool = doc.add(HoleFeature.plain(extrude, topFace, Vector.X(), "through-all", 0.0, 0.0, 24.0));
    final bored = doc.add(new BooleanFeature(extrude, boreTool, BooleanOperation.Cut));
    final topCircles = new SelectionRecipe("edge", "circle", null, "max", Vector.Z(), 5);
    final chamfered = doc.add(new ChamferFeature(bored, 1.5, null, null, topCircles));

    final boss = doc.add(new CylinderAlongFeature(new Vector(36.0, 0.0, 12.0), Vector.Z(), bossRadius, 0.0, 20.0));
    final bossTopCircle = new SelectionRecipe("edge", "circle", null, "max", Vector.Z(), 1);
    final bossFillet = doc.add(new FilletFeature(boss, 2.0, null, null, bossTopCircle));
    final combined = doc.add(new BooleanFeature(chamfered, bossFillet, BooleanOperation.Fuse));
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
      if (coldEdited != null) coldEdited.close();
      if (manualEdited != null) manualEdited.close();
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
      if (moved != null) moved.close();
      if (renamed != null) renamed.close();
      if (withDesc != null) withDesc.close();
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
  output = "Slotted Bushing"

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
    source = "Bushing Section"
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
    first = "Bushing Body"
    second = "Keyway Slot"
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

  static function countOccurrences(text:String, needle:String):Int {
    var count = 0;
    var index = 0;
    while (true) {
      final found = text.indexOf(needle, index);
      if (found < 0) break;
      count++;
      index = found + needle.length;
    }
    return count;
  }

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
      return [for (target in cadkit.parametric.HxonReferenceRepair.broken(text)) target.owner].join(",");
    check(broken(source) == "", "valid named supports");
    check(broken(source.replace("box.+x", "box.+y")) == "b2", "normal mismatch on a named face");
    check(broken(source.replace("box.+z", "box.missing")) == "b3", "identify missing opening");
    check(broken(source.replace("box.", "missing.")) == "b2", "defer unreachable downstream picks");
    check(broken(source.replace('source = "b2"', 'source = "b1"').replace("box.", "missing.")) == "b2,b3",
      "check both independent picks against one support");
    final tray = DocumentHxon.parse(source).unwrap();
    defer tray.close();
    final tapered = tray.featureByBlockId("b2")?.currentShape() ?? throw new Exception("Missing taper");
    near(tapered.volume(), 48000 - 8000 * Math.tan(8 * Math.PI / 180), "draft removes a wedge");
    check(tapered.elementNames(CadKit.ShapeKind.Face).contains("hxon-b2:draft(hxon-b1:box.+x)"),
      "persistent drafted wall");
    final copy =
      cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(tray.document));
    defer copy.close();
    near(copy.result().volume(), tray.result().volume(), "native draft and shell round trip");
    final centered = tray.editField("b2", "offset", Units.lengthMm(10)).unwrap();
    defer centered.close();
    near((centered.featureByBlockId("b2")?.currentShape() ?? throw new Exception("Missing taper")).volume(),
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
      cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(tube.document));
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
    final spine = shuffled.featureByBlockId("a2")?.currentShape() ?? throw new Exception("Missing guide");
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
        throw new Exception("Sweep accepted a sharp corner");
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
    final picked = rod + cadkit.parametric.HxonEdgeSelector.fields(seed.result(), edge) + ' } }';
    final repair = cadkit.parametric.HxonReferenceRepair.open(picked, "b2", "b2").unwrap();
    defer repair.close();
    final replaced = repair.replace(4).unwrap();
    check(replaced != picked, "replace the named path edge");
    for (source in [reducer, picked, replaced]) {
      final doc = DocumentHxon.parse(source).unwrap();
      defer doc.close();
      near(doc.result().volume(), Math.PI * (source == reducer ? 448 : 40), "section operation volume");
      final copy =
        cadkit.parametric.DocumentCodec.decodeBytes(cadkit.parametric.DocumentCodec.encodeBytes(doc.document));
      defer copy.close();
      near(copy.result().volume(), doc.result().volume(), "section operation codec");
    }
    for (invalid in [
      'loft "Bad" #b1 { sections = ["a1"] }',
      'loft "Bad" #b1 { sections = ["a1", "a1"] }',
      'sweep "Bad" #b1 { profile = "a2" path = "a2" }'
    ])
      check(DocumentHxon.parse(profiles + invalid + '}').isErr(), "reject invalid sections");
  }

  public static function run():Void {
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
