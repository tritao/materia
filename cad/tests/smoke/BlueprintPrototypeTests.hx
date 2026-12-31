import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.Shape;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartComponent;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintBody;
import materia.component.Blueprint.BlueprintChild;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.PortAnchor;
import materia.component.Blueprint.TopologyKind;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import std.expression.Units;
import std.expression.Value;

/**
 * ADR-006 Track A prototype tests:
 *  1. Self-describing CAD lug (`.part.hxon`) with exported params, DatumFrame + TopologyAnchor ports, zero MachineKit.
 *  2. Supplier STEP bearing (`.part.hxon` with `pinnedAsset` + SHA-256 verification + datum ports + facet), zero MachineKit.
 *  3. Procedural `FeatureGraph` (`box`, `cylinder`, `cut`, `hole`) compilation + port resolution.
 *  4. Backwards-compatible loading of an existing `.part.hxon` with 0 exported params.
 */
class BlueprintPrototypeTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw Exception("BlueprintPrototypeTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.05):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw Exception('BlueprintPrototypeTests failed ($message): expected $expected, got $actual');
  }

  static function lugPartSource():String {
    return '
part "Pivot Lug" #aa03 {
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

  /** Prototype #1: Self-describing CAD lug with exported params, datum + topology ports, zero MachineKit. */
  static function prototype1CadLug():Void {
    final source = lugPartSource();
    final descriptor = PartComponent.describe("parts/pivot-lug", source).unwrap();

    check(descriptor.id == "parts/pivot-lug", "descriptor id");
    check(descriptor.label == "Pivot Lug", "descriptor label");
    check(descriptor.sourceKind == ComponentSourceKind.HxonPart, "lug sourceKind is HxonPart");
    check(descriptor.inputs.length == 3, 'expected 3 exported inputs, got ${descriptor.inputs.length}');

    final reachSpec = descriptor.input("reach");
    final pinSpec = descriptor.input("pin_radius");
    final thickSpec = descriptor.input("thickness");
    check(reachSpec != null && reachSpec.type == "quantity:length" && reachSpec.unit == "mm", "reach input spec");
    check(reachSpec != null && reachSpec.hints.minimum == 20.0 && reachSpec.hints.maximum == 200.0,
      "reach min/max hints");
    check(pinSpec != null && pinSpec.type == "quantity:length", "pin_radius input spec");
    check(thickSpec != null && thickSpec.type == "quantity:length", "thickness input spec");
    check(descriptor.input("internal_margin") == null, "unexported param stays private");

    // Contract derivation works cleanly with ComponentContract / TypeFamily (using distinct instanceKind
    // because ComponentDescriptor.contract()'s default instanceKind="component" collides with root block "component").
    final contract = descriptor.contract("partType", "partInstance").unwrap();
    check(contract.parameters.length == 3, "derived ComponentContract exposes 3 parameters");

    // Bounds validation happens before any CAD kernel work.
    check(descriptor.build(["reach" => Units.lengthMm(5.0)]).isErr(), "reject reach below minimum");
    check(descriptor.build(["thickness" => Units.lengthMm(99.0)]).isErr(), "reject thickness above maximum");

    // Default build: kernel-free Blueprint inspection before compilation.
    final bpDefault = descriptor.build(Map()).unwrap();
    check(bpDefault.ports.length == 3, "lug blueprint declares 3 ports");
    final basePort = bpDefault.port("base");
    check(basePort != null, "base datum port present");
    if (basePort != null) {
      switch basePort.anchor {
        case DatumFrame(pose):
          check(pose.isValid(), "default base datum pose is valid");
          near(pose.ox, -60.0, "default base datum port ox = -60mm");
          near(pose.zx, -1.0, "default base datum port axis points along -X");
        default:
          check(false, "base port should be a DatumFrame");
      }
    }
    final matFacet = bpDefault.facet("materialkit.material");
    check(matFacet != null && matFacet.fields.get("value").match(Text("steel-304")), "material facet preserved");

    // Compile default lug to B-rep solid and resolve all 3 ports.
    final compiledDefault = BlueprintCompiler.compile(bpDefault).unwrap();
    defer compiledDefault.close();
    final expectedVolDefault = (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 12.0;
    near(compiledDefault.part.volume(), expectedVolDefault, "default lug OCCT volume", 0.5);

    final baseResolved = compiledDefault.port("base");
    final topResolved = compiledDefault.port("top_face");
    final pinResolved = compiledDefault.port("pin_axis");
    check(baseResolved != null && baseResolved.pose.isValid(), "resolved base port valid");
    check(topResolved != null && topResolved.pose.isValid(), "resolved top_face port valid");
    check(pinResolved != null && pinResolved.pose.isValid(), "resolved pin_axis port valid");
    if (baseResolved != null) {
      near(baseResolved.frame.x, -60.0, "resolved base frame X");
      near(baseResolved.frame.y, 0.0, "resolved base frame Y");
      near(baseResolved.frame.z, 0.0, "resolved base frame Z");
    }
    if (topResolved != null) {
      near(topResolved.frame.z, 12.0, "default top_face Z = 12mm");
      near(topResolved.pose.zz, 1.0, "top_face normal along +Z");
    }
    if (pinResolved != null) {
      near(pinResolved.frame.x, 0.0, "pin_axis centered at X = 0");
      near(pinResolved.frame.y, 0.0, "pin_axis centered at Y = 0");
      near(pinResolved.frame.z, 6.0, "default pin_axis Z midpoint = 6mm");
      near(Math.abs(pinResolved.pose.zz), 1.0, "pin_axis Z direction parallel to Z");
    }

    // Parameter edit via ComponentDescriptor.build(...) -> new solid volume + updated ports + new hash.
    final bpEdited = descriptor.build([
      "reach" => Units.lengthMm(85.0),
      "pin_radius" => Units.lengthMm(10.0),
      "thickness" => Units.lengthMm(20.0)
    ]).unwrap();
    final bpEditedAgain = descriptor.build([
      "reach" => Units.lengthMm(85.0),
      "pin_radius" => Units.lengthMm(10.0),
      "thickness" => Units.lengthMm(20.0)
    ]).unwrap();
    check(bpEdited.hash() == bpEditedAgain.hash(), "blueprint hash is deterministic");
    check(bpEdited.hash() != bpDefault.hash(), "parameter change changes blueprint hash");

    // Datum port updated purely from HXON expression before CAD kernel ran.
    final editedBase = bpEdited.port("base");
    check(editedBase != null, "edited base port present");
    if (editedBase != null) {
      switch editedBase.anchor {
        case DatumFrame(pose): near(pose.ox, -85.0, "edited base datum ox updated pre-kernel to -85mm");
        default: check(false, "expected DatumFrame");
      }
    }

    final compiledEdited = BlueprintCompiler.compile(bpEdited).unwrap();
    defer compiledEdited.close();
    final expectedVolEdited = (85.0 * 40.0 + Math.PI * (200.0 - 100.0)) * 20.0;
    near(compiledEdited.part.volume(), expectedVolEdited, "edited lug OCCT volume", 0.5);
    check(compiledEdited.part.volume() > compiledDefault.part.volume(), "larger lug has greater volume");

    final editedTop = compiledEdited.port("top_face");
    final editedPin = compiledEdited.port("pin_axis");
    check(editedTop != null && editedPin != null, "edited topology ports resolved");
    if (editedTop != null) near(editedTop.frame.z, 20.0, "edited top_face moved to Z = 20mm");
    if (editedPin != null) {
      near(editedPin.frame.x, 0.0, "edited pin_axis stays at X = 0");
      near(editedPin.frame.y, 0.0, "edited pin_axis stays at Y = 0");
      near(editedPin.frame.z, 10.0, "edited pin_axis midpoint moved to Z = 10mm");
    }

    // Source edit also changes Blueprint.hash().
    final tweakedDescriptor = PartComponent.describe("parts/pivot-lug",
      source.replace("y = -20mm", "y = -21mm")).unwrap();
    final bpTweaked = tweakedDescriptor.build(Map()).unwrap();
    check(bpTweaked.hash() != bpDefault.hash(), "source edit changes blueprint hash");

    // Verify persistent topological name selector (e.g. from extruded sketch entity e.25) resolves cleanly.
    final faceNames = compiledDefault.part.shape.elementNames(CadKit.ShapeKind.Face);
    final pinFaceName = faceNames.find(n -> n.contains("hxon-a1:e.25"));
    check(pinFaceName != null, "extruded lug carries persistent face name for pin circle e.25");
    if (pinFaceName != null) {
      final namedLugSource = source.replace('selector = "cylinder:min_radius"', 'selector = "$pinFaceName"');
      final namedDesc = PartComponent.describe("parts/pivot-lug-named", namedLugSource).unwrap();
      final namedBp = namedDesc.build(["thickness" => Units.lengthMm(18.0)]).unwrap();
      final namedCompiled = BlueprintCompiler.compile(namedBp).unwrap();
      defer namedCompiled.close();
      final namedPin = namedCompiled.port("pin_axis");
      check(namedPin != null && namedPin.pose.isValid(), "persistent-name TopologyAnchor resolved");
      if (namedPin != null) near(namedPin.frame.z, 9.0, "persistent-name pin_axis Z = 9mm");
    }

    // Verify missing topology selector fails cleanly without leaking handles.
    final badPortSource = source.replace('selector = "max:+z"', 'selector = "hxon-b1:missing_face"');
    final badPortBp = PartComponent.describe("parts/bad-port", badPortSource).unwrap().build(Map()).unwrap();
    check(BlueprintCompiler.compile(badPortBp).isErr(), "unresolved topology port fails cleanly");
  }

  /** Prototype #2: Supplier STEP bearing wrapped in self-describing `.part.hxon` with SHA-256 verification. */
  static function prototype2StepBearing():Void {
    final dir = std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
      .join("cadkit-bp-bearing-" + std.random.Random.fromEntropy().int(1000000000))
      .toString();
    std.fs.Files.createDirectory(dir).unwrap();
    defer {
      if (std.fs.Files.list(dir) is Ok(entries)) {
        for (entry in entries) _ = std.fs.Files.delete(std.fs.Path.of(dir).join(entry.name).toString());
      }
      _ = std.fs.Files.delete(dir);
    }

    // Build a real 608-style bearing envelope (OD=22mm, ID=8mm, width=7mm) and write it to STEP.
    final outer = Shape.cylinder(11.0, 7.0);
    final bore = Shape.cylinder(4.0, 7.0);
    final bearingShape = outer.cut(bore);
    final stepFile = std.fs.Path.of(dir).join("608-2rs.step").toString();
    bearingShape.exportStep(stepFile);
    outer.close();
    bore.close();
    bearingShape.close();

    final sha = std.crypto.Sha256.digest(std.fs.Files.read(stepFile).unwrap()).toHex().toLowerCase();
    final bearingSource =
      '
part "608-2RS Deep Groove Bearing" #brg1 {
  import "Bearing Body" #a1 {
    asset = "supplier/bearings/608-2rs.step"
    sha256 = "$sha"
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

    final descriptor = PartComponent.describe("supplier/bearing-608", bearingSource).unwrap();
    check(descriptor.sourceKind == ComponentSourceKind.PinnedAsset, "bearing sourceKind is PinnedAsset");
    check(descriptor.inputs.length == 0, "bearing has 0 exported inputs");

    final bp = descriptor.build(Map()).unwrap();
    check(bp.hxonSource() != null, "bearing flows through unified Part(HxonSource) body");
    check(bp.assets.length == 1, "bearing declares 1 pinned asset ref");
    check(bp.assets[0].asset == "supplier/bearings/608-2rs.step", "import asset path");
    check(bp.assets[0].sha256 == sha, "import sha256");
    check(bp.assets[0].format == "step", "import format");
    final purchaseFacet = bp.facet("machinekit.purchasing");
    check(purchaseFacet != null && purchaseFacet.fields.get("part_number").match(Text("SKF-608-2RS")),
      "bearing purchasing facet attached");

    final store = AssetStore.fromMap(["supplier/bearings/608-2rs.step" => stepFile], false);
    defer store.close();
    final compiled = BlueprintCompiler.compile(bp, store).unwrap();
    defer compiled.close();

    final expectedVol = Math.PI * (11.0 * 11.0 - 4.0 * 4.0) * 7.0;
    near(compiled.part.volume(), expectedVol, "compiled STEP bearing volume", 0.5);
    final borePort = compiled.port("inner_bore");
    final frontPort = compiled.port("front_face");
    check(borePort != null && borePort.pose.isValid(), "bearing inner_bore port valid");
    check(frontPort != null && frontPort.pose.isValid(), "bearing front_face port valid");
    if (borePort != null) {
      near(borePort.frame.z, 3.5, "bearing inner_bore Z = 3.5mm");
      near(borePort.pose.zz, 1.0, "bearing inner_bore axis +Z");
    }
    if (frontPort != null) {
      near(frontPort.frame.z, 7.0, "bearing front_face Z = 7mm");
      near(frontPort.pose.zz, 1.0, "bearing front_face normal +Z");
    }

    // SHA-256 mismatch is caught cleanly.
    final wrongSha = sha.startsWith("0")
      ? "1" + sha.removePrefix("0") : "0" + sha.slice(sha.indexAfter(sha.startIndex()));
    final badDesc = PartComponent.describe("supplier/bearing-608",
      bearingSource.replace(sha, wrongSha)).unwrap();
    final badBp = badDesc.build(Map()).unwrap();
    switch BlueprintCompiler.compile(badBp, store) {
      case Ok(unexpected):
        unexpected.close();
        check(false, "SHA-256 mismatch must fail compilation");
      case Err(msg):
        check(msg.contains("SHA-256 mismatch"), 'expected SHA-256 mismatch error, got: $msg');
    }

    // Tampered STEP file bytes on disk also fail SHA-256 check on a fresh AssetStore.
    final existingText = std.fs.Files.readText(stepFile).unwrap();
    std.fs.Files.writeText(stepFile, existingText + "\n/* tampered */\n").unwrap();
    final freshStore = AssetStore.fromMap(["supplier/bearings/608-2rs.step" => stepFile], false);
    defer freshStore.close();
    switch BlueprintCompiler.compile(bp, freshStore) {
      case Ok(unexpected):
        unexpected.close();
        check(false, "tampered STEP file must fail SHA-256 check");
      case Err(msg):
        check(msg.contains("SHA-256 mismatch"), 'expected SHA-256 mismatch after tamper, got: $msg');
    }
  }

  /** Verify procedural `FeatureGraph` (`box`, `cylinder`, `cut`, `hole`) + port resolution. */
  static function featureGraphCompilation():Void {
    final bp = Blueprint("procedural/flange-block", "1.0.0", Blueprint.featuresBody([
      BlueprintFeature("body", "box", [
        "width" => Units.lengthMm(40.0),
        "depth" => Units.lengthMm(40.0),
        "height" => Units.lengthMm(10.0)
      ]),
      BlueprintFeature("boss", "cylinder", [
        "radius" => Units.lengthMm(12.0),
        "from" => Units.lengthMm(10.0),
        "to" => Units.lengthMm(22.0)
      ]),
      BlueprintFeature("joined", "fuse", ["first" => Text("body"), "second" => Text("boss")]),
      BlueprintFeature("bore", "hole", [
        "target" => Text("joined"),
        "diameter" => Units.lengthMm(10.0)
      ]),
      BlueprintFeature("notch_tool", "box", [
        "x" => Units.lengthMm(10.0),
        "y" => Units.lengthMm(10.0),
        "z" => Units.lengthMm(10.0),
        "ox" => Units.lengthMm(20.0)
      ]),
      BlueprintFeature("final", "cut", ["first" => Text("bore"), "second" => Text("notch_tool")])
    ]), [
      BlueprintPort.datum("mount", "cadkit.frame", BlueprintPose.identity()),
      BlueprintPort.topology("top", "cadkit.frame", "final", TopologyKind.Face, "max:+z"),
      BlueprintPort.topology("bore_axis", "cadkit.axis", "final", TopologyKind.Axis, "cylinder:min_radius")
    ], [
      BlueprintFacet("materialkit.material", ["value" => Text("aluminum-6061")])
    ], []);

    final compiled = BlueprintCompiler.compile(bp).unwrap();
    defer compiled.close();
    // 40*40*10 + pi*12^2*12 - pi*5^2*22 - 5*10*10 (half the 10x10x10 notch overlaps the +X edge at x=15..20)
    final expectedVol = 40.0 * 40.0 * 10.0 + Math.PI * 144.0 * 12.0 - Math.PI * 25.0 * 22.0 - 5.0 * 10.0 * 10.0;
    near(compiled.part.volume(), expectedVol, "FeatureGraph box+cylinder+fuse+hole+cut volume", 0.5);
    final top = compiled.port("top");
    final boreAxis = compiled.port("bore_axis");
    check(top != null && boreAxis != null, "FeatureGraph topology ports resolved");
    if (top != null) near(top.frame.z, 22.0, "FeatureGraph top face Z = 22mm");
    if (boreAxis != null) {
      near(boreAxis.frame.x, 0.0, "FeatureGraph bore axis X = 0");
      near(boreAxis.frame.y, 0.0, "FeatureGraph bore axis Y = 0");
    }

    // Verify BlueprintPose <-> AssemblyFrame round-trip.
    final testPose = BlueprintPose(12.5, -4.0, 8.25, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);
    final rtPose = BlueprintCompiler.frameToPose(BlueprintCompiler.poseToFrame(testPose));
    check(rtPose.isValid(), "round-tripped pose valid");
    near(rtPose.ox, testPose.ox, "pose round-trip ox", 1e-6);
    near(rtPose.oy, testPose.oy, "pose round-trip oy", 1e-6);
    near(rtPose.oz, testPose.oz, "pose round-trip oz", 1e-6);
    near(rtPose.xx, testPose.xx, "pose round-trip xx", 1e-6);
    near(rtPose.yy, testPose.yy, "pose round-trip yy", 1e-6);
    near(rtPose.zz, testPose.zz, "pose round-trip zz", 1e-6);
  }

  /** Existing `.part.hxon` files with 0 exported params work seamlessly as ordinary components. */
  static function zeroExportedParamsPart():Void {
    final legacyLug = Embed.text("../../examples/lug.part.hxon");
    final desc = PartComponent.describe("examples/lug", legacyLug).unwrap();
    check(desc.sourceKind == ComponentSourceKind.HxonPart, "legacy lug sourceKind");
    check(desc.inputs.length == 0, "legacy lug has 0 exported params");
    final bp = desc.build(Map()).unwrap();
    final compiled = BlueprintCompiler.compile(bp).unwrap();
    defer compiled.close();
    near(compiled.part.volume(), (60.0 * 40.0 + Math.PI * (200.0 - 64.0)) * 12.0,
      "legacy lug compiled via BlueprintCompiler matches exact volume", 0.5);

    // Exported choice parameter validation + Blueprint error finding refusal.
    final choicePart =
      '
part "Spacer" #sp1 {
  param "finish" #p1 { value = "anodized" export = true choices = ["raw", "anodized", "zinc"] }
  param "height" #p2 { value = 10mm export = true min = 2 max = 50 }
  cylinder "Body" #c1 { radius = 8mm to = param.height.value }
  port "top" #pt1 { anchor = "face" feature = #c1 selector = "top" }
}
';
    final spacerDesc = PartComponent.describe("parts/spacer", choicePart).unwrap();
    check(spacerDesc.build(["finish" => Text("chrome")]).isErr(), "reject disallowed choice");
    final spacerBp = spacerDesc.build(["finish" => Text("zinc"), "height" => Units.lengthMm(15.0)]).unwrap();
    final compiledSpacer = BlueprintCompiler.compile(spacerBp).unwrap();
    defer compiledSpacer.close();
    near(compiledSpacer.part.volume(), Math.PI * 64.0 * 15.0, "spacer cylinder volume", 0.5);
    final spacerTop = compiledSpacer.port("top");
    check(spacerTop != null, "spacer top face port resolved");
    if (spacerTop != null) near(spacerTop.frame.z, 15.0, "spacer top face Z = 15mm");

    // Blueprint with error finding is refused before compiling geometry.
    final erroredBp = Blueprint("parts/errored", "1.0.0", spacerBp.body, spacerBp.ports, spacerBp.facets, [
      materia.component.ComponentDiagnostic("INVALID", "height", "Height conflict")
    ]);
    check(BlueprintCompiler.compile(erroredBp).isErr(), "BlueprintCompiler refuses blueprints with error findings");
  }

  /** Source-preserving interface editing: setInterface -> readInterface -> PartComponent.describe round-trip. */
  static function interfaceEditingRoundTrip():Void {
    final plainSpacer =
      'part "Spacer" #b1 {
  material = "machined-steel"
  // primary thickness input
  param "Thickness" #a1 { value = 5mm }
  // derived width formula must stay intact
  param "Width" #a2 { value = param.thickness.value * 2 }
  param "Depth" #a3 { value = 20mm }
  block "Body" #b2 { x = param.width.value y = param.depth.value z = param.thickness.value }
}
';
    // Initial readInterface reports no exported params and no base port.
    final initial = PartComponent.readInterface(plainSpacer).unwrap();
    check(initial.exportedParams.length == 0, "plain spacer starts with 0 exported params");
    check(initial.exportedParamIds.length == 0, "plain spacer starts with 0 exported param IDs");
    check(!initial.hasBasePort, "plain spacer starts without base port");
    check(initial.ports.length == 0, "plain spacer starts with 0 ports");

    // Reject unknown and non-param block IDs before mutating anything.
    check(PartComponent.setInterface(plainSpacer, ["missing"], false).isErr(), "reject unknown param ID");
    check(PartComponent.setInterface(plainSpacer, ["b2"], false).isErr(), "reject feature block ID as param");

    // Export Thickness (#a1) and Depth (#a3) + add origin base datum port.
    final published = PartComponent.setInterface(plainSpacer, ["a1", "a3"], true).unwrap();
    check(published.contains("// primary thickness input"), "setInterface preserves param comment");
    check(published.contains("// derived width formula must stay intact"), "setInterface preserves formula comment");
    check(published.contains("param.thickness.value * 2"), "setInterface preserves non-exported formula");
    check(published.contains('port "base" #pt_base'), "setInterface adds base datum port");

    final iface1 = PartComponent.readInterface(published).unwrap();
    check(iface1.exportedParams.length == 2, 'expected 2 exported params, got ${iface1.exportedParams.length}');
    check(iface1.exportedParamIds.length == 2 && iface1.exportedParamIds.contains("a1")
      && iface1.exportedParamIds.contains("a3"), "readInterface returns exported param IDs");
    check(iface1.exportedParams[0].name == "thickness" && iface1.exportedParams[0].id == "a1",
      "first exported param is thickness #a1");
    check(iface1.exportedParams[1].name == "depth" && iface1.exportedParams[1].id == "a3",
      "second exported param is depth #a3");
    check(iface1.hasBasePort && iface1.ports.length == 1, "readInterface detects base datum port");

    // Round-trip through PartComponent.describe + BlueprintCompiler.compile.
    final desc = PartComponent.describe("parts/spacer", published).unwrap();
    check(desc.inputs.length == 2, "describe sees 2 exported inputs");
    check(desc.input("thickness") != null && desc.input("depth") != null, "describe input names match");
    check(desc.input("width") == null, "unexported formula param stays private");
    final bp = desc.build(["thickness" => Units.lengthMm(7.0), "depth" => Units.lengthMm(30.0)]).unwrap();
    check(bp.port("base") != null, "blueprint includes added base datum port");
    final compiled = BlueprintCompiler.compile(bp).unwrap();
    defer compiled.close();
    near(compiled.part.volume(), 14.0 * 30.0 * 7.0, "compiled edited spacer volume matches 2t * depth * t", 0.5);

    // Toggle off Depth (#a3) and base port while keeping Thickness (#a1).
    final reduced = PartComponent.setInterface(published, ["a1"], false).unwrap();
    check(reduced.contains("// primary thickness input"), "toggling off preserves comments");
    check(reduced.contains("param.thickness.value * 2"), "toggling off preserves formula");
    check(!reduced.contains('port "base"'), "toggling base off removes base port");

    final iface2 = PartComponent.readInterface(reduced).unwrap();
    check(iface2.exportedParams.length == 1 && iface2.exportedParams[0].id == "a1",
      "only #a1 remains exported");
    check(!iface2.hasBasePort && iface2.ports.length == 0, "base port removed");

    // Toggle all exports off and verify describe returns 0 inputs.
    final cleared = PartComponent.setInterface(reduced, [], false).unwrap();
    final iface3 = PartComponent.readInterface(cleared).unwrap();
    check(iface3.exportedParams.length == 0 && !iface3.hasBasePort, "all exports and base port cleared");
    final clearedDesc = PartComponent.describe("parts/spacer-cleared", cleared).unwrap();
    check(clearedDesc.inputs.length == 0, "cleared part describes 0 inputs");

    // Existing custom base port + other ports on lugPartSource: keeping base preserves it, removing base keeps other ports.
    final lug = lugPartSource();
    final lugIface = PartComponent.readInterface(lug).unwrap();
    check(lugIface.exportedParams.length == 3 && lugIface.hasBasePort && lugIface.ports.length == 3,
      "readInterface reads existing lug exports and all 3 ports");
    final lugKeptBase = PartComponent.setInterface(lug, ["p1", "p3"], true).unwrap();
    final lugKeptIface = PartComponent.readInterface(lugKeptBase).unwrap();
    check(lugKeptIface.exportedParams.length == 2 && lugKeptIface.hasBasePort && lugKeptIface.ports.length == 3,
      "setInterface preserves existing custom base port and sibling ports");
    check(lugKeptBase.contains("x = -param.reach.value"), "existing custom base port expression preserved");
    final lugNoBase = PartComponent.setInterface(lugKeptBase, ["p1"], false).unwrap();
    final lugNoBaseIface = PartComponent.readInterface(lugNoBase).unwrap();
    check(lugNoBaseIface.exportedParams.length == 1 && !lugNoBaseIface.hasBasePort && lugNoBaseIface.ports.length == 2,
      "removing base port keeps top_face and pin_axis ports intact");
  }

  /** Recursive SubAssembly compilation: multi-child transforms, qualified ports, 2-level nesting, cycle detection. */
  static function subAssemblyCompilation():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();

    final registry = ComponentRegistry(CadPartFormatProvider());

    // Leaf part: 20x10x30mm block centered in X/Y, z in [0, 30], with datum base and topology top port.
    final blockDesc = ComponentDescriptor({id: "test/block", label: "Block", version: "1.0.0", sourceKind: Code}, [
      InputSpec("z", "quantity:length", Units.lengthMm(30.0), "mm")
    ], [], (inputs, _host) -> {
      final sz = switch inputs.get("z") {
        case Number(n, _): n;
        default: 30.0;
      };
      Ok(Blueprint("test/block", "1.0.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Units.lengthMm(20.0),
          "y" => Units.lengthMm(10.0),
          "z" => Units.lengthMm(sz)
        ])
      ]), [
        BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
        BlueprintPort.topology("top", "cadkit.frame", "body", TopologyKind.Face, "max:+z")
      ], [], []));
    });
    registry.register(blockDesc).unwrap();

    // Level-1 SubAssembly: two blocks — one translated, one rotated +90 deg around Y (local +Z -> parent +X) and translated.
    // Rotation +90 deg around Y: X'=(0,0,-1), Y'=(0,1,0), Z'=(1,0,0) (det = +1).
    final rotY90Pose = BlueprintPose(100.0, 25.0, 10.0, 0.0, 0.0, -1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0);
    check(rotY90Pose.isValid(), "rotY90Pose is valid");

    final level1Desc = ComponentDescriptor({
      id: "test/bracket-pair",
      label: "Bracket Pair",
      version: "1.0.0",
      sourceKind: Assembly
    }, [], [],
      (_inputs, _host) -> {
        Ok(Blueprint("test/bracket-pair", "1.0.0", SubAssembly([
          BlueprintChild("upright", "test/block", "1.0.0", ["z" => Units.lengthMm(30.0)],
            BlueprintPose.translate(10.0, 0.0, 0.0)),
          BlueprintChild("arm", "test/block", "1.0.0", ["z" => Units.lengthMm(40.0)], rotY90Pose)
        ]), [
          BlueprintPort.datum("origin", "cadkit.frame", BlueprintPose.identity()),
          BlueprintPort.topology("upright_top", "cadkit.frame", "upright", TopologyKind.Face, "max:+z")
        ], [], []));
      });
    registry.register(level1Desc).unwrap();

    final level1Bp = level1Desc.build(Map()).unwrap();

    // compile() without registry must refuse SubAssembly cleanly.
    check(BlueprintCompiler.compile(level1Bp).isErr(), "compile() without registry rejects SubAssembly");

    // compileWithRegistry() compiles multi-child SubAssembly with accurate B-rep volume, transforms, and ports.
    {
      final compiled = BlueprintCompiler.compileWithRegistry(level1Bp, registry).unwrap();
      defer compiled.close();

      final expectedVol = 20.0 * 10.0 * 30.0 + 20.0 * 10.0 * 40.0;
      near(compiled.part.volume(), expectedVol, "level-1 SubAssembly compound volume", 0.5);
      check(compiled.children.exists("upright") && compiled.children.exists("arm"),
        "CompiledBlueprint.children populated");
      final uprightChild = compiled.children.get("upright");
      check(uprightChild != null && [for (_ in uprightChild.children) 0].length == 0,
        "leaf child has empty children map");

      // Bounds check: upright spans x=[0,20], y=[-5,5], z=[0,30];
      // arm (rotY90 at (100,25,10)) maps local x in [-10,10]->z in [0,20], y in [-5,5]->y in [20,30], z in [0,40]->x in [100,140].
      final b = compiled.part.shape.bounds();
      near(b.get_min().get_x(), 0.0, "level-1 bounds min X", 0.1);
      near(b.get_max().get_x(), 140.0, "level-1 bounds max X", 0.1);
      near(b.get_min().get_y(), -5.0, "level-1 bounds min Y", 0.1);
      near(b.get_max().get_y(), 30.0, "level-1 bounds max Y", 0.1);
      near(b.get_min().get_z(), 0.0, "level-1 bounds min Z", 0.1);
      near(b.get_max().get_z(), 30.0, "level-1 bounds max Z", 0.1);

      // Qualified child ports in parent coordinates.
      final uprightTop = compiled.port("upright.top");
      check(uprightTop != null && uprightTop.pose.isValid(), "qualified upright.top port present");
      if (uprightTop != null) {
        near(uprightTop.frame.x, 10.0, "upright.top X = 10");
        near(uprightTop.frame.y, 0.0, "upright.top Y = 0");
        near(uprightTop.frame.z, 30.0, "upright.top Z = 30");
      }

      final armTop = compiled.port("arm.top");
      check(armTop != null && armTop.pose.isValid(), "qualified arm.top port present");
      if (armTop != null) {
        // Local top is at (0, 0, 40) with normal +Z -> under rotY90Pose at (100, 25, 10), world is (140, 25, 10) with normal +X.
        near(armTop.frame.x, 140.0, "arm.top world X = 140");
        near(armTop.frame.y, 25.0, "arm.top world Y = 25");
        near(armTop.frame.z, 10.0, "arm.top world Z = 10");
        near(armTop.pose.zx, 1.0, "arm.top world Z-axis rotated to +X");
        near(armTop.pose.zy, 0.0, "arm.top world Z-axis Y = 0");
        near(armTop.pose.zz, 0.0, "arm.top world Z-axis Z = 0");
      }

      // Parent's own DatumFrame and TopologyAnchor ports resolved cleanly.
      check(compiled.port("origin") != null, "parent datum port origin present");
      final parentUprightTop = compiled.port("upright_top");
      check(parentUprightTop != null, "parent TopologyAnchor port against child present");
      if (parentUprightTop != null) {
        near(parentUprightTop.frame.x, 10.0, "parent upright_top X = 10");
        near(parentUprightTop.frame.z, 30.0, "parent upright_top Z = 30");
      }
    }

    // Level-2 nested SubAssembly: rotates level-1 by +90 deg around Z (X->Y, Y->-X, Z->Z) at (50, 200, 5).
    final rotZ90Pose = BlueprintPose(50.0, 200.0, 5.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    final level2Bp = Blueprint("test/station", "1.0.0", SubAssembly([
      BlueprintChild("sub", "test/bracket-pair", "1.0.0", Map(), rotZ90Pose)
    ]), [
      BlueprintPort.datum("station_base", "cadkit.frame", BlueprintPose.identity())
    ], [], []);

    {
      final compiled2 = BlueprintCompiler.compileWithRegistry(level2Bp, registry).unwrap();
      defer compiled2.close();

      near(compiled2.part.volume(), 20.0 * 10.0 * 30.0 + 20.0 * 10.0 * 40.0,
        "level-2 nested SubAssembly preserves total volume", 0.5);
      final subCompiled = compiled2.children.get("sub");
      check(subCompiled != null && subCompiled.children.exists("arm"),
        "nested CompiledBlueprint.children tree preserved");

      // Under rotZ90 at (50, 200, 5), point (x, y, z) maps to (50 - y, 200 + x, 5 + z).
      // arm.top in level-1 was (140, 25, 10) with Z-axis (+1, 0, 0) -> in level-2: (25, 340, 15) with Z-axis (0, +1, 0).
      final nestedArmTop = compiled2.port("sub.arm.top");
      check(nestedArmTop != null && nestedArmTop.pose.isValid(), "2-level qualified port sub.arm.top present");
      if (nestedArmTop != null) {
        near(nestedArmTop.frame.x, 25.0, "sub.arm.top world X = 25");
        near(nestedArmTop.frame.y, 340.0, "sub.arm.top world Y = 340");
        near(nestedArmTop.frame.z, 15.0, "sub.arm.top world Z = 15");
        near(nestedArmTop.pose.zx, 0.0, "sub.arm.top Z-axis X = 0");
        near(nestedArmTop.pose.zy, 1.0, "sub.arm.top Z-axis rotated to +Y");
        near(nestedArmTop.pose.zz, 0.0, "sub.arm.top Z-axis Z = 0");
      }
    }

    // maxDepth=1 rejects a 2-level SubAssembly cleanly.
    switch BlueprintCompiler.compileWithRegistry(level2Bp, registry, null, 1) {
      case Ok(unexpected):
        unexpected.close();
        check(false, "maxDepth=1 must reject 2-level SubAssembly");
      case Err(msg):
        check(msg.toLowerCase().contains("depth"), 'expected depth error, got: $msg');
    }

    // Empty SubAssembly returns a clear error.
    final emptySub = Blueprint("test/empty-sub", "1.0.0", SubAssembly([]), [], [], []);
    check(BlueprintCompiler.compileWithRegistry(emptySub, registry).isErr(),
      "empty SubAssembly must fail compilation");

    // Cycle detection: A -> B -> A must return a clear circular reference error.
    final cycleA = ComponentDescriptor({id: "test/cycle-a", label: "Cycle A", version: "1.0.0", sourceKind: Assembly},
      [], [],
      (_i, _h) -> Ok(Blueprint("test/cycle-a", "1.0.0", SubAssembly([
        BlueprintChild("b", "test/cycle-b", "1.0.0", Map(), BlueprintPose.identity())
      ]), [], [], [])));
    final cycleB = ComponentDescriptor({id: "test/cycle-b", label: "Cycle B", version: "1.0.0", sourceKind: Assembly},
      [], [],
      (_i, _h) -> Ok(Blueprint("test/cycle-b", "1.0.0", SubAssembly([
        BlueprintChild("a", "test/cycle-a", "1.0.0", Map(), BlueprintPose.identity())
      ]), [], [], [])));
    registry.register(cycleA).unwrap();
    registry.register(cycleB).unwrap();

    final cycleRootBp = cycleA.build(Map()).unwrap();
    switch BlueprintCompiler.compileWithRegistry(cycleRootBp, registry) {
      case Ok(unexpected):
        unexpected.close();
        check(false, "circular SubAssembly must fail compilation");
      case Err(msg):
        check(msg.toLowerCase().contains("circular"), 'expected circular error, got: $msg');
    }

    // Verify zero OCCT handle leaks across all SubAssembly success & error paths.
    final afterCounts = CadKit.resourceCountsGetChecked();
    check(afterCounts.get_shapeCount() == beforeCounts.get_shapeCount(),
      'shape handle leak: before=${beforeCounts.get_shapeCount()}, after=${afterCounts.get_shapeCount()}');
    check(afterCounts.get_meshCount() == beforeCounts.get_meshCount(),
      'mesh handle leak: before=${beforeCounts.get_meshCount()}, after=${afterCounts.get_meshCount()}');
    check(afterCounts.get_operationCount() == beforeCounts.get_operationCount(),
      'operation handle leak: before=${beforeCounts.get_operationCount()}, after=${afterCounts.get_operationCount()}');
  }

  /** Verify post-machined STEP/BREP/STL `.part.hxon` (`import` + `hole` + `split`) across BOTH
      OCCT `DocumentHxon`/`BlueprintCompiler.compile` AND Manifold `compileFastPreviewMesh` with
      `< 0.5%` volume parity and 0 OCCT handle leaks! */
  static function postMachinedImportedPartOcctAndManifoldParity():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final dir = std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
      .join("cadkit-z1-postmachine-" + std.random.Random.fromEntropy().int(1000000000))
      .toString();
    std.fs.Files.createDirectory(dir).unwrap();
    defer {
      if (std.fs.Files.list(dir) is Ok(entries)) {
        for (entry in entries) _ = std.fs.Files.delete(std.fs.Path.of(dir).join(entry.name).toString());
      }
      _ = std.fs.Files.delete(dir);
    }

    final stepFile = std.fs.Path.of(dir).join("blank.step").toString();
    final brepFile = std.fs.Path.of(dir).join("blank.brep").toString();
    final stlFile = std.fs.Path.of(dir).join("blank.stl").toString();
    {
      final rawBlank = Shape.box(40.0, 30.0, 20.0);
      defer rawBlank.close();
      rawBlank.exportStep(stepFile);
      rawBlank.exportBrep(brepFile);
    }

    // Write ASCII STL for a 40x30x20 box
    final stlVerts = [
      [0.0, 0.0, 0.0], [40.0, 0.0, 0.0], [40.0, 30.0, 0.0], [0.0, 30.0, 0.0],
      [0.0, 0.0, 20.0], [40.0, 0.0, 20.0], [40.0, 30.0, 20.0], [0.0, 30.0, 20.0]
    ];
    final stlTris = [
      [0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7],
      [0, 1, 5], [0, 5, 4], [2, 3, 7], [2, 7, 6],
      [0, 4, 7], [0, 7, 3], [1, 2, 6], [1, 6, 5]
    ];
    final stlText = std.text.StringBuilder();
    stlText.append("solid blank\n");
    for (t in stlTris) {
      stlText.append("  facet normal 0 0 0\n    outer loop\n");
      for (idx in t) {
        final v = stlVerts[idx];
        stlText.append('      vertex ${v[0]} ${v[1]} ${v[2]}\n');
      }
      stlText.append("    endloop\n  endfacet\n");
    }
    stlText.append("endsolid blank\n");
    std.fs.Files.writeText(stlFile, stlText.toString()).unwrap();

    final stepSha = std.crypto.Sha256.digest(std.fs.Files.read(stepFile).unwrap()).toHex().toLowerCase();
    final brepSha = std.crypto.Sha256.digest(std.fs.Files.read(brepFile).unwrap()).toHex().toLowerCase();
    final stlSha = std.crypto.Sha256.digest(std.fs.Files.read(stlFile).unwrap()).toHex().toLowerCase();

    final machinedStepSource =
      'part "Post-Machined Blank" #pm1 {
  param "bore_d" #p1 { value = 12mm export = true min = 4 max = 24 }
  import "Casting Blank" #blank {
    asset = "blank.step"
    sha256 = "$stepSha"
    format = "step"
    origin = [5, 0, 0]
    scale = 1.0
  }
  hole "Center Bore" #bore {
    target = #blank
    diameter = param.bore_d.value
    through_all = true
    face_axis = [0, 0, 1]
  }
  split "Trim Height" #trim {
    target = #bore
    origin = [0, 0, 14]
    normal = [0, 0, 1]
    keep = "negative"
  }
  port "top_face" #pt1 {
    kind = "cadkit.mount"
    anchor = "face"
    feature = #trim
    selector = "max:+z"
  }
}';

    final desc = PartComponent.describe("parts/machined-blank", machinedStepSource, "1.0.0").unwrap();
    check(desc.sourceKind == ComponentSourceKind.HxonPart, "post-machined import classifies as HxonPart");

    {
      final store = AssetStore.fromDirectory(dir, false);
      defer store.close();

      final bp12 = desc.build(["bore_d" => Units.lengthMm(12.0)]).unwrap();
      check(bp12.assets.length == 1 && bp12.assets[0].sha256 == stepSha, "post-machined part pins step asset");

      final occt12 = BlueprintCompiler.compile(bp12, store).unwrap();
      defer occt12.close();
      final expected12 = (40.0 * 30.0 - Math.PI * 36.0) * 14.0;
      near(occt12.part.volume(), expected12, "OCCT post-machined STEP volume (12mm bore)", 1.0);
      final topPort = occt12.port("top_face");
      check(topPort != null && topPort.pose.isValid(), "topology port on post-machined STEP trim face");
      if (topPort != null) near(topPort.frame.z, 14.0, "post-machined STEP top_face Z = 14mm", 0.05);

      // Manifold 60fps fast preview on the exact same post-machined STEP blueprint!
      final fast12 = BlueprintCompiler.compileFastPreviewMesh(bp12, 64, false, store).unwrap();
      check(fast12.watertight, "Manifold fast-preview post-machined STEP is watertight");
      check(fast12.skippedBrepOps == 0, "Manifold fast-preview skipped 0 ops");
      final relErr12 = Math.abs(fast12.volume - occt12.part.volume()) / occt12.part.volume();
      check(relErr12 < 0.005, 'STEP OCCT vs Manifold parity (12mm): relErr=$relErr12');
      check(store.cachedMesh(stepSha) != null, "AssetStore cached watertight mesh by sha256");

      // Second parameter drag tick (bore_d = 18mm) hits cached sha256 mesh cleanly with < 0.5% parity!
      final bp18 = desc.build(["bore_d" => Units.lengthMm(18.0)]).unwrap();
      final fast18 = BlueprintCompiler.compileFastPreviewMesh(bp18, 64, false, store).unwrap();
      final expected18 = (40.0 * 30.0 - Math.PI * 81.0) * 14.0;
      final relErr18 = Math.abs(fast18.volume - expected18) / expected18;
      check(fast18.watertight && relErr18 < 0.005,
        'STEP cached drag tick (18mm): vol=${fast18.volume}, expected=$expected18');

      // BREP & STL imports with downstream hole cut in OCCT DocumentHxon!
      final brepSource =
        'part "BREP Machined" #bm1 {
  import "Brep Blank" #blank { asset = "blank.brep" sha256 = "$brepSha" format = "brep" }
  hole "Bore" #bore { target = #blank diameter = 10mm through_all = true face_axis = [0, 0, 1] }
}';
      final brepDoc = DocumentHxon.parse(brepSource, null, null, null, null, store).unwrap();
      defer brepDoc.close();
      near(brepDoc.result().volume(), (40.0 * 30.0 - Math.PI * 25.0) * 20.0, "BREP + hole volume", 1.0);

      final stlSource =
        'part "STL Machined" #sm1 {
  import "Stl Blank" #blank { asset = "blank.stl" sha256 = "$stlSha" format = "stl" }
  hole "Bore" #bore { target = #blank diameter = 10mm through_all = true face_axis = [0, 0, 1] }
}';
      final stlDoc = DocumentHxon.parse(stlSource, null, null, null, null, store).unwrap();
      defer stlDoc.close();
      near(stlDoc.result().volume(), (40.0 * 30.0 - Math.PI * 25.0) * 20.0, "STL + hole volume", 1.0);
    }

    final afterCounts = CadKit.resourceCountsGetChecked();
    check(afterCounts.get_shapeCount() == beforeCounts.get_shapeCount(),
      'post-machined import shape leak: before=${beforeCounts.get_shapeCount()}, after=${afterCounts.get_shapeCount()}');
    check(afterCounts.get_meshCount() == beforeCounts.get_meshCount(),
      'post-machined import mesh leak: before=${beforeCounts.get_meshCount()}, after=${afterCounts.get_meshCount()}');
    check(afterCounts.get_operationCount() == beforeCounts.get_operationCount(),
      'post-machined import op leak: before=${beforeCounts.get_operationCount()}, after=${afterCounts.get_operationCount()}');
  }

  /**
   * Stage-2 TopologyAnchor Port Mate Solving end-to-end:
   * Parametric counterbored housing + imported STEP 608 bearing mated purely via B-Rep
   * `TopologyAnchor` ports (`coaxial` on bore axis + `planar face_to_face` on counterbore floor).
   */
  static function stage2TopologyMatedBearingInCounterboredHousing():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    {
      final dir = std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
        .join("cadkit-m2-topo-" + std.random.Random.fromEntropy().int(1000000000))
        .toString();
      std.fs.Files.createDirectory(dir).unwrap();
      defer {
        if (std.fs.Files.list(dir) is Ok(entries)) {
          for (entry in entries) _ = std.fs.Files.delete(std.fs.Path.of(dir).join(entry.name).toString());
        }
        _ = std.fs.Files.delete(dir);
      }

      // Export a real 608 bearing STEP solid (OD=22mm, ID=8mm, height=7mm, sitting on Z=[0..7]).
      final stepFile = std.fs.Path.of(dir).join("bearing-608.step").toString();
      {
        final outer = Shape.cylinder(11.0, 7.0);
        defer outer.close();
        final bore = Shape.cylinder(4.0, 7.0);
        defer bore.close();
        final ring = outer.cut(bore);
        defer ring.close();
        ring.exportStep(stepFile);
      }
      final stepSha = std.crypto.Sha256.digest(std.fs.Files.read(stepFile).unwrap()).toHex().toLowerCase();

      final housingSource =
        'part "Bearing Housing" #housing_part {
  param "height" #p_h { value = 30mm export = true min = 15 max = 60 }
  param "bore_x" #p_bx { value = 0mm export = true min = -25 max = 25 }
  param "cbore_depth" #p_cd { value = 7mm export = true min = 3 max = 18 }

  block "Stock" #b1 { x = 80mm y = 60mm z = param.height.value }

  hole "Bearing Pocket" #h_bore {
    target = #b1
    style = "counterbore"
    mode = "through-all"
    x = param.bore_x.value
    y = 0mm
    diameter = 14mm
    recess_diameter = 22.02mm
    recess_depth = param.cbore_depth.value
    face_axis = [0, 0, 1]
    face_position = "max"
  }

  port "bore_axis" #p_axis {
    kind = "cadkit.axis"
    anchor = "axis"
    feature = #h_bore
    selector = "cylinder:max_radius"
  }

  port "seat_face" #p_seat {
    kind = "cadkit.frame"
    anchor = "face"
    feature = #h_bore
    selector = "aligned:min:+z"
  }

  port "top_face" #p_top {
    kind = "cadkit.frame"
    anchor = "face"
    feature = #h_bore
    selector = "max:+z"
  }
}';

      final bearingSource =
        'part "608 Bearing" #brg_part {
  import "Bearing Body" #imp {
    asset = "supplier/bearing-608.step"
    sha256 = "$stepSha"
    format = "step"
  }

  port "outer_axis" #p_outer {
    kind = "cadkit.axis"
    anchor = "axis"
    selector = "cylinder:max_radius"
  }

  port "bottom_face" #p_bot {
    kind = "cadkit.frame"
    anchor = "face"
    selector = "max:-z"
  }
}';

      final reg = ComponentRegistry(CadPartFormatProvider());
      reg.register(PartComponent.describe("parts/bearing-housing", housingSource).unwrap()).unwrap();
      reg.register(PartComponent.describe("parts/bearing-608", bearingSource).unwrap()).unwrap();

      final store = AssetStore.fromMap(["supplier/bearing-608.step" => stepFile]);
      defer store.close();

      final assemblySource =
        'assembly "Bearing Housing Assembly" #bh_asm {
  length_unit = "mm"
  use "housing" { component = "parts/bearing-housing" version = "1.0.0" }
  use "bearing" { component = "parts/bearing-608" version = "1.0.0" }

  component "Housing" #housing {
    of = "housing"
    grounded = true
    x = 10mm
    y = -5mm
    z = 0mm
  }

  component "Bearing" #bearing {
    of = "bearing"
    grounded = false
    x = 120mm
    y = 80mm
    z = 60mm
  }

  mate "Bore Coaxial" #m_coax {
    from = "housing.bore_axis"
    to = "bearing.outer_axis"
    kind = "coaxial"
  }

  mate "Seat Planar" #m_seat {
    from = "housing.seat_face"
    to = "bearing.bottom_face"
    kind = "planar"
    align = "face_to_face"
  }

  port "housing_top" { target = "housing.top_face" }
}';

      // 1. Stage 1 reports pendingTopologyMates cleanly without errors.
      final stage1 = ComponentAssembly.open(assemblySource, reg).unwrap();
      check(!stage1.hasErrors(), "Stage 1 bearing housing assembly has no errors");
      check(stage1.pendingTopologyMates.length == 2,
        'Stage 1 expected 2 pendingTopologyMates, got ${stage1.pendingTopologyMates.length}');
      check(stage1.pendingTopologyMates.contains("m_coax") && stage1.pendingTopologyMates.contains("m_seat"),
        "Stage 1 tracks m_coax and m_seat as pending");

      // 2. Stage 2 BlueprintCompiler.compileAssembly resolves B-Rep ports & seats bearing to < 1e-3 mm!
      final compiled1 = BlueprintCompiler.compileAssembly(stage1, reg, {assetStore: store}).unwrap();
      defer compiled1.close();
      check(!compiled1.assembly.hasErrors(), "Stage 2 resolved assembly has no errors");
      check(compiled1.assembly.pendingTopologyMates.length == 0, "Stage 2 clears pendingTopologyMates");
      check(compiled1.assembly.freeDofs == 1,
        'Stage 2 coaxial+planar leaves 1 spin DOF (got ${compiled1.assembly.freeDofs})');

      // Housing placed at (10, -5, 0), height=30, cbore_depth=7, bore_x=0 -> seat at world (10, -5, 23).
      final brgPose1 = compiled1.assembly.occurrence("bearing")?.pose ?? throw Exception("Missing bearing pose");
      near(brgPose1.ox, 10.0, "Stage 2 default bearing X = 10mm", 1e-3);
      near(brgPose1.oy, -5.0, "Stage 2 default bearing Y = -5mm", 1e-3);
      near(brgPose1.oz, 23.0, "Stage 2 default bearing Z = 23mm (30 - 7)", 1e-3);
      near(brgPose1.zz, 1.0, "Stage 2 default bearing +Z points up", 1e-3);
      final topWorld = compiled1.port("housing_top") ?? throw Exception("Missing promoted housing_top port");
      near(topWorld.frame.z, 30.0, "Stage 2 promoted housing_top Z = 30mm", 1e-3);

      // Verify zero overlap in BlueprintIntegrity at Stage-2 solved pose!
      final integrity1 = BlueprintIntegrity.check(stage1, reg, {assetStore: store});
      check(integrity1.isOk() && integrity1.overlaps.length == 0,
        'Stage 2 default bearing seat has 0 overlaps (got ${integrity1.overlaps.length})');

      // 3. Parametric edit: change cbore_depth (7mm -> 12mm) and bore_x (0mm -> 15mm)!
      //    Bearing automatically follows the new B-Rep counterbore floor & axis with ZERO manual coordinate math!
      final edited1 = ComponentAssembly.setInput(assemblySource, "housing", "cbore_depth",
        Units.lengthMm(12.0)).unwrap();
      final edited2 = ComponentAssembly.setInput(edited1, "housing", "bore_x", Units.lengthMm(15.0)).unwrap();
      final stage1Edited = ComponentAssembly.open(edited2, reg).unwrap();
      check(!stage1Edited.hasErrors() && stage1Edited.pendingTopologyMates.length == 2,
        "Edited Stage 1 reports 2 pendingTopologyMates");

      final compiled2 = BlueprintCompiler.compileAssembly(stage1Edited, reg, {assetStore: store}).unwrap();
      defer compiled2.close();
      check(!compiled2.assembly.hasErrors() && compiled2.assembly.pendingTopologyMates.length == 0,
        "Edited Stage 2 resolved cleanly");
      final brgPose2 = compiled2.assembly.occurrence("bearing")?.pose ?? throw Exception("Missing edited bearing pose");
      // New seat at world (10 + 15, -5, 30 - 12) = (25, -5, 18)!
      near(brgPose2.ox, 25.0, "Stage 2 edited bearing X = 25mm (10 + 15)", 1e-3);
      near(brgPose2.oy, -5.0, "Stage 2 edited bearing Y = -5mm", 1e-3);
      near(brgPose2.oz, 18.0, "Stage 2 edited bearing Z = 18mm (30 - 12)", 1e-3);
      near(brgPose2.zz, 1.0, "Stage 2 edited bearing +Z points up", 1e-3);

      final integrity2 = BlueprintIntegrity.check(stage1Edited, reg, {assetStore: store});
      check(integrity2.isOk() && integrity2.overlaps.length == 0,
        'Stage 2 edited bearing seat has 0 overlaps (got ${integrity2.overlaps.length})');
    }

    final afterCounts = CadKit.resourceCountsGetChecked();
    check(afterCounts.get_shapeCount() == beforeCounts.get_shapeCount(),
      'Stage 2 topo-mated assembly shape leak: before=${beforeCounts.get_shapeCount()}, after=${afterCounts.get_shapeCount()}');
    check(afterCounts.get_meshCount() == beforeCounts.get_meshCount(),
      'Stage 2 topo-mated assembly mesh leak: before=${beforeCounts.get_meshCount()}, after=${afterCounts.get_meshCount()}');
    check(afterCounts.get_operationCount() == beforeCounts.get_operationCount(),
      'Stage 2 topo-mated assembly op leak: before=${beforeCounts.get_operationCount()}, after=${afterCounts.get_operationCount()}');
  }

  public static function run():Void {
    prototype1CadLug();
    prototype2StepBearing();
    postMachinedImportedPartOcctAndManifoldParity();
    stage2TopologyMatedBearingInCounterboredHousing();
    featureGraphCompilation();
    zeroExportedParamsPart();
    interfaceEditingRoundTrip();
    subAssemblyCompilation();
  }
}
