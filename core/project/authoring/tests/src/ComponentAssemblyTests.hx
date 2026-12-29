import materia.component.Blueprint;
import materia.component.BlueprintHash;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentContract.ParameterSource;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.kinematics.AssemblyMateInference.InferredJointKind;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.AssemblySchemaInput;
import materia.project.authoring.ComponentLockfile;
import materia.project.authoring.ComponentProjectDiscovery;
import materia.spatial.Vec3;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.schema.Hxon;
import std.schema.Schema;
import std.test.Expect;

function servoDescriptor(id:String = "acme.servo", version:String = "1.0", bodyScale:Float = 1.0):ComponentDescriptor {
  return ComponentDescriptor({id: id, label: "Servo Motor", version: version, sourceKind: Code}, [
    InputSpec("power", "quantity:power", Number(400.0, "power"), "W", ParameterHints([], 50.0, 5000.0)),
    InputSpec("shaft", "quantity:length", Number(14.0, "length"), "mm", ParameterHints([], 6.0, 60.0)),
    InputSpec("sealing", "String", Text("IP65"), null, ParameterHints(["IP54", "IP65", "IP67"])),
    InputSpec("frame", "String", Text("60mm"), null,
      ParameterHints(["40mm", "60mm", "80mm"], null, null, true)),
    InputSpec("torque", "quantity:torque", Number(1.27, "torque"), "Nm", ParameterHints([], 0.1, 50.0)),
    InputSpec("cableLength", "Null<quantity:length>", null, "mm", ParameterHints(), "", false)
  ], [], (inputs, _) -> {
    final power = switch inputs.get("power") {
      case Number(n, _): n;
      default: 400.0;
    };
    final shaft = switch inputs.get("shaft") {
      case Number(n, _): n;
      default: 14.0;
    };
    final torque = switch inputs.get("torque") {
      case Number(n, _): n;
      default: 1.27;
    };
    final cable = inputs.get("cableLength") ?? Value.Nil;
    Ok(Blueprint(id, version, Blueprint.featuresBody([
      BlueprintFeature("body", "box", [
        "x" => Number(60.0 * bodyScale, "length"),
        "y" => Number(60.0 * bodyScale, "length"),
        "z" => Number(120.0 * bodyScale, "length")
      ]),
      BlueprintFeature("shaft", "cylinder", ["diameter" => Number(shaft, "length")])
    ]), [
      BlueprintPort.datum("shaft", "machinekit.shaft", BlueprintPose.translate(0, 0, 120 * bodyScale)),
      BlueprintPort.topology("flange", "machinekit.flange", "body", Face, "front")
    ], [
      BlueprintFacet("machinekit.motor-rating", [
        "power" => Number(power, "power"),
        "torque" => Number(torque, "torque"),
        "cableLength" => cable
      ])
    ], []));
  }, (inputs, _) -> {
    final power = switch inputs.get("power") {
      case Number(n, _): n;
      default: 400.0;
    };
    // Dynamic catalog choices & bounds based on power rating.
    final frames = power >= 750.0 ? ["60mm", "80mm"] : ["40mm", "60mm", "80mm"];
    final maxShaft = power >= 750.0 ? 32.0 : 24.0;
    InterfaceState([
      "frame" => FieldControl(ParameterHints(frames, null, null, true), true, true, Text(frames[0])),
      "shaft" => FieldControl(ParameterHints([], 6.0, maxShaft), true, true, Number(14.0, "length"))
    ], []);
  });
}

function lugDescriptor():ComponentDescriptor {
  return ComponentDescriptor({id: "acme.lug", label: "Pivot Lug", version: "1.0", sourceKind: HxonPart}, [
    InputSpec("width", "quantity:length", Number(40.0, "length"), "mm", ParameterHints([], 10.0, 200.0)),
    InputSpec("thickness", "quantity:length", Number(12.0, "length"), "mm", ParameterHints([], 4.0, 40.0))
  ], [], (inputs, _) -> {
    Ok(Blueprint("acme.lug", "1.0", Blueprint.hxonBody("lug-doc", 'part "Lug" {}', inputs), [
      BlueprintPort.datum("base", "cadkit.mount", BlueprintPose.identity()),
      BlueprintPort.topology("bore", "cadkit.axis", "hole_pin", Axis, "center")
    ], [], []));
  });
}

function bearingDescriptor():ComponentDescriptor {
  return ComponentDescriptor({id: "supplier.bearing", label: "608 Bearing", version: "1.0", sourceKind: PinnedAsset}, [
    InputSpec("lubrication", "String", Text("grease"), null, ParameterHints(["grease", "oil", "dry"]))
  ], [], (inputs, _) -> {
    final lube = switch inputs.get("lubrication") {
      case Text(s): s;
      default: "grease";
    };
    Ok(Blueprint("supplier.bearing", "1.0", Blueprint.hxonBody("supplier.bearing",
      'part "608 Bearing" { import "Body" #a1 { asset = "assets/608.step" sha256 = "deadbeef01234567" format = "step" } }',
      Map()), [
        BlueprintPort.datum("inner", "machinekit.bore", BlueprintPose.identity()),
        BlueprintPort.datum("outer", "machinekit.housing", BlueprintPose.translate(0, 0, 7))
      ], [
        BlueprintFacet("supplier.spec", ["lubrication" => Text(lube)])
      ], [], [PinnedAssetRef("assets/608.step", "deadbeef01234567", "step")]));
  });
}

function windowAssemblyDescriptor():ComponentDescriptor {
  return ComponentDescriptor({id: "archkit.window-unit", label: "Window Assembly", version: "1.0",
    sourceKind: Assembly}, [
      InputSpec("width", "quantity:length", Number(1200.0, "length"), "mm", ParameterHints([], 400.0, 3000.0)),
      InputSpec("style", "String", Text("fixed"), null, ParameterHints(["fixed", "casement"]))
    ], [
      HostInputSpec("wallDepth", "quantity:length", true, "Thickness of the hosting wall")
    ], (inputs, host) -> {
      final w = switch inputs.get("width") {
        case Number(n, _): n;
        default: 1200.0;
      };
      final depth = switch host.get("wallDepth") {
        case Number(n, _): n;
        default: 200.0;
      };
      Ok(Blueprint("archkit.window-unit", "1.0", SubAssembly([
        BlueprintChild("frame", "archkit.frame", "1.0",
          ["width" => Number(w, "length"), "depth" => Number(depth, "length")], BlueprintPose.identity())
      ]), [
        BlueprintPort.datum("opening", "archkit.wall-opening", BlueprintPose.identity())
      ], [
        BlueprintFacet("archkit.schedule", [
          "width" => Number(w, "length"),
          "wallDepth" => Number(depth, "length")
        ])
      ], []));
    }, (inputs, _) -> {
    final style = switch inputs.get("style") {
      case Text(s): s;
      default: "fixed";
    };
    final maxW = style == "casement" ? 1800.0 : 3000.0;
    InterfaceState([
      "width" => FieldControl(ParameterHints([], 400.0, maxW), true, true, Number(1200.0, "length"))
    ], []);
  });
}

function fullRegistry():ComponentRegistry {
  final reg = ComponentRegistry();
  reg.register(servoDescriptor()).unwrap();
  reg.register(lugDescriptor()).unwrap();
  reg.register(bearingDescriptor()).unwrap();
  reg.register(windowAssemblyDescriptor()).unwrap();
  return reg;
}

@:test function allFourSourceKindsShareOneUnifiedPath():Void {
  final reg = fullRegistry();
  var source = '// Mixed ADR-006 assembly\nassembly "Prototype Cell" {\n  length_unit = "mm"\n}\n';

  // Insert all 4 ComponentSourceKinds through ONE insertComponent path.
  final s1 = ComponentAssembly.insertComponent(source, reg, "acme.servo", "Main Servo",
    InsertComponentOptions("c1", null, null, null, null, 0, 0, 0, 0, 0, 0,
    ["power" => Number(750.0, "power"), "torque" => Number(2.4, "torque")])).unwrap();
  source = s1.source;

  final s2 = ComponentAssembly.insertComponent(source, reg, "acme.lug", "Pivot Lug",
    InsertComponentOptions("c2", null, null, null, null, 120, 0, 0, 90, 0, 0,
    ["width" => Number(55.0, "length")])).unwrap();
  source = s2.source;

  final s3 = ComponentAssembly.insertComponent(source, reg, "supplier.bearing", "Shaft Bearing",
    InsertComponentOptions("c3", null, null, "deadbeef01234567", null, 120, 0, 20, 0, 0, 0,
    ["lubrication" => Text("oil")])).unwrap();
  source = s3.source;

  final s4 = ComponentAssembly.insertComponent(source, reg, "archkit.window-unit", "Inspection Window",
    InsertComponentOptions("c4", null, null, null, null, 0, 500, 0, 0, 0, 0,
    ["style" => Text("casement"), "width" => Number(1400.0, "length")],
    ["wallDepth" => Number(250.0, "length")])).unwrap();
  source = s4.source;

  // Inserting a second servo reuses the existing `use "servo"` declaration (no duplicate `use`).
  final s5 = ComponentAssembly.insertComponent(source, reg, "acme.servo", "Aux Servo",
    InsertComponentOptions("c5")).unwrap();
  source = s5.source;
  Expect.equal(s5.alias, s1.alias);
  Expect.that(source.startsWith("// Mixed ADR-006 assembly"));

  // Open and verify all 4 source kinds resolved and built pure-data blueprints + hashes.
  final opened = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!opened.hasErrors());
  Expect.equal(opened.uses.length, 4);
  Expect.equal(opened.resolved.length, 5);
  Expect.equal(opened.unresolved.length, 0);

  final occServo = opened.occurrence("c1");
  if (occServo == null) throw Exception("Missing c1");
  final occLug = opened.occurrence("c2");
  if (occLug == null) throw Exception("Missing c2");
  final occBearing = opened.occurrence("c3");
  if (occBearing == null) throw Exception("Missing c3");
  final occWindow = opened.occurrence("c4");
  if (occWindow == null) throw Exception("Missing c4");

  Expect.that(occServo.sourceKind.match(Code));
  Expect.that(occLug.sourceKind.match(HxonPart));
  Expect.that(occBearing.sourceKind.match(PinnedAsset));
  Expect.that(occWindow.sourceKind.match(Assembly));
  Expect.that(occLug.pose.isValid());
  Expect.that(Math.abs(occLug.pose.ox - 120.0) < 1e-6 && Math.abs(occLug.pose.xy - 1.0) < 1e-6);

  for (id in ["c1", "c2", "c3", "c4", "c5"]) {
    final bp = opened.blueprint(id);
    Expect.that(bp != null);
    final h = opened.hash(id);
    Expect.that(h != null && h.codePointCount() == 64);
  }

  // Uniform inspect() works identically across all 4 kinds, including dynamic FieldControls from describe().
  final servoFrame = ComponentAssembly.inspectParam(opened, "c1", "frame").unwrap();
  Expect.that(servoFrame.source.match(SchemaDefault) && !servoFrame.canReset);
  Expect.that(servoFrame.control.hints.catalog && servoFrame.control.hints.choices.length == 2); // 750W restricts frames

  final lugWidth = ComponentAssembly.inspectParam(opened, "c2", "width").unwrap();
  Expect.that(lugWidth.source.match(Authored) && lugWidth.canReset);
  Expect.equal(lugWidth.value, Value.Number(55.0, "length"));

  final bearingLube = ComponentAssembly.inspectParam(opened, "c3", "lubrication").unwrap();
  Expect.that(bearingLube.source.match(Authored) && bearingLube.value == Value.Text("oil"));

  final windowWidth = ComponentAssembly.inspectParam(opened, "c4", "width").unwrap();
  Expect.that(windowWidth.source.match(Authored));
  Expect.that(windowWidth.control.hints.maximum == 1800.0); // casement dynamic max

  // Edit via unified setInput + setHostInput, save, reopen, and verify blueprint hash changes cleanly.
  final oldWindowHash = opened.hash("c4") ?? "";
  final editedSource = ComponentAssembly.setHostInput(source, "c4", "wallDepth", Number(320.0, "length")).unwrap();
  final reopened = ComponentAssembly.open(editedSource, reg).unwrap();
  Expect.that(!reopened.hasErrors());
  Expect.that((reopened.hash("c4") ?? "") != oldWindowHash);
  Expect.that(reopened.blueprint("c4")?.facet("archkit.schedule")?.fields?.get("wallDepth")
    == Value.Number(320.0, "length"));
}

@:test function formulasPinsInheritanceResetAndMakeUnique():Void {
  final reg = fullRegistry();
  final source =
    'assembly "Gantry" {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "lug" { package = "acme.lug" version = "1.0" }

  param "basePower" { value = 400W export = true }
  param "span" { value = 200mm }

  variant "Heavy" #v1 {
    of = "servo"
    set "power" { value = param.basePower.value * 2 }
    set "sealing" { value = "IP67" }
    set "cableLength" { value = 3000mm }
  }

  component "Drive A" #c1 {
    of = "servo"
    variant = "v1"
    x = param.span.value / 2
    set "shaft" { value = 16mm }
    // Equal-value pin: matches variant value "IP67", must stay Authored!
    set "sealing" { value = "IP67" }
  }

  component "Drive B" #c2 {
    of = "servo"
    variant = "v1"
  }

  component "Bracket" #c3 {
    of = "lug"
    set "width" { value = component.id_c1.set.shaft.value * 4 }
  }

  mate "Flange" #m1 { from = "c1.flange" to = "c3.base" kind = "fixed" }
  mate { from = "c2.flange" to = "c3.base" }
  port "mainShaft" { target = "c1.shaft" }
}';

  final opened = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!opened.hasErrors());
  Expect.equal(opened.mates.length, 2);
  Expect.equal(opened.ports.length, 1);
  Expect.that(opened.param("basePower")?.exported == true);

  // Cross-block formulas evaluated with metric units (W, mm, deg, Nm).
  final c1 = opened.occurrence("c1");
  final c3 = opened.occurrence("c3");
  if (c1 == null || c3 == null) throw Exception("Missing c1 or c3");
  Expect.that(Math.abs(c1.pose.ox - 100.0) < 1e-6); // param.span.value / 2 = 100mm
  Expect.that(c1.resolvedInputs.get("power")?.match(Number(800.0, "power")) == true);
  Expect.that(c3.resolvedInputs.get("width")?.match(Number(64.0, "length")) == true); // 16mm * 4

  // Promoted port on assembly blueprint composes occurrence pose (100, 0, 0) + datum (0, 0, 120).
  final asmBp = opened.toBlueprint("acme.gantry", "1.0");
  final promoted = asmBp.port("mainShaft");
  Expect.that(promoted != null);
  if (promoted != null) {
    switch promoted.anchor {
      case DatumFrame(p):
        Expect.that(Math.abs(p.ox - 100.0) < 1e-6 && Math.abs(p.oz - 120.0) < 1e-6);
      default: Expect.that(false);
    }
  }

  // Inspect precedence, formula flags, equal-value pins, and canReset.
  final c1Power = ComponentAssembly.inspectParam(opened, "c1", "power").unwrap();
  Expect.that(c1Power.source.match(Inherited("v1")) && c1Power.formula && !c1Power.canReset);
  final c1Sealing = ComponentAssembly.inspectParam(opened, "c1", "sealing").unwrap();
  Expect.that(c1Sealing.source.match(Authored) && !c1Sealing.formula && c1Sealing.canReset);
  final c2Sealing = ComponentAssembly.inspectParam(opened, "c2", "sealing").unwrap();
  Expect.that(c2Sealing.source.match(Inherited("v1")) && !c2Sealing.canReset);

  // Formula protection: refuse to overwrite or reset a formula on #v1 or #c3.
  Expect.that(ComponentAssembly.setInput(source, "v1", "power", Number(500.0, "power")).isErr());
  Expect.that(ComponentAssembly.setInput(source, "v1", "power", null).isErr());
  Expect.that(ComponentAssembly.setInput(source, "c3", "width", Number(50.0, "length")).isErr());
  Expect.that(ComponentAssembly.setInput(source, "c3", "width", null).isErr());

  // Equal-value pin survives variant change! Change #v1 sealing to "IP54": #c1 stays "IP67", #c2 becomes "IP54".
  final sVariantEdit = ComponentAssembly.setInput(source, "v1", "sealing", Text("IP54")).unwrap();
  final afterVariant = ComponentAssembly.open(sVariantEdit, reg).unwrap();
  Expect.that(ComponentAssembly.inspectParam(afterVariant, "c1", "sealing").unwrap().value.match(Text("IP67")));
  Expect.that(ComponentAssembly.inspectParam(afterVariant, "c2", "sealing").unwrap().value.match(Text("IP54")));

  // Resetting #c1's sealing removes the local pin and inherits "IP54" from #v1.
  final sReset = ComponentAssembly.setInput(sVariantEdit, "c1", "sealing", null).unwrap();
  final afterReset = ComponentAssembly.open(sReset, reg).unwrap();
  final c1SealingAfter = ComponentAssembly.inspectParam(afterReset, "c1", "sealing").unwrap();
  Expect.that(c1SealingAfter.source.match(Inherited("v1")) && c1SealingAfter.value.match(Text("IP54")));

  // Explicit null pin (Value.Nil) overrides variant's 3000mm cableLength; reset (Haxeon null) restores 3000mm.
  final sNullPin = ComponentAssembly.setInput(sReset, "c1", "cableLength", Value.Nil).unwrap();
  final afterNullPin = ComponentAssembly.open(sNullPin, reg).unwrap();
  final c1CablePin = ComponentAssembly.inspectParam(afterNullPin, "c1", "cableLength").unwrap();
  Expect.that(c1CablePin.source.match(Authored) && c1CablePin.value == Value.Nil && c1CablePin.canReset);
  Expect.that(afterNullPin.blueprint("c1")?.facet("machinekit.motor-rating")?.fields?.get("cableLength")
    == Value.Nil);

  final sNullReset = ComponentAssembly.setInput(sNullPin, "c1", "cableLength", null).unwrap();
  final afterNullReset = ComponentAssembly.open(sNullReset, reg).unwrap();
  final c1CableRestored = ComponentAssembly.inspectParam(afterNullReset, "c1", "cableLength").unwrap();
  Expect.that(c1CableRestored.source.match(Inherited("v1"))
    && c1CableRestored.value.match(Number(3000.0, "length")));

  // makeUnique forks #v1 into #v2 for #c1, preserving #v1's formula and #c1's local overrides + mates.
  Expect.that(ComponentAssembly.makeUnique(sNullReset, "c1", "bad {}", "Bad").isErr());
  final sUnique = ComponentAssembly.makeUnique(sNullReset, "c1", "v2", "Custom Drive A").unwrap();
  final afterUnique = ComponentAssembly.open(sUnique, reg).unwrap();
  Expect.that(!afterUnique.hasErrors());
  final v2Power = ComponentAssembly.inspectParam(afterUnique, "v2", "power").unwrap();
  Expect.that(v2Power.formula && v2Power.value.match(Number(800.0, "power")));
  final c1Shaft = ComponentAssembly.inspectParam(afterUnique, "c1", "shaft").unwrap();
  Expect.that(c1Shaft.source.match(Authored) && c1Shaft.value.match(Number(16.0, "length")));
  Expect.equal(afterUnique.occurrence("c1")?.variantId ?? "", "v2");
  Expect.equal(afterUnique.occurrence("c2")?.variantId ?? "", "v1");

  // Editing #v2's sealing affects ONLY #c1, leaving #c2 on #v1 untouched.
  final sForkEdit = ComponentAssembly.setInput(sUnique, "v2", "sealing", Text("IP67")).unwrap();
  final afterForkEdit = ComponentAssembly.open(sForkEdit, reg).unwrap();
  Expect.that(ComponentAssembly.inspectParam(afterForkEdit, "c1", "sealing").unwrap().value.match(Text("IP67")));
  Expect.that(ComponentAssembly.inspectParam(afterForkEdit, "c2", "sealing").unwrap().value.match(Text("IP54")));
}

@:test function missingPackageOpensEditsAndRecoversLosslessly():Void {
  final partial = ComponentRegistry();
  partial.register(servoDescriptor()).unwrap();

  final source =
    '// Preserve this header comment
assembly "Workcell" {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "gripper" { component = "vendor.gripper" version = "2.1" }

  variant "Fast" #v1 {
    of = "gripper"
    set "stroke" { value = 40mm }
  }

  component "Drive" #c1 {
    of = "servo"
    set "power" { value = 400W }
  }

  component "Gripper" #c2 {
    of = "gripper"
    variant = "v1"
    x = 150mm
    set "force" { value = 80N }
    host "supplyBar" { value = 6 }
  }

  mate "Mount" #m1 { from = "c1.flange" to = "c2.base" kind = "fixed" }
}';

  // Opens cleanly despite missing vendor.gripper@2.1 package!
  final opened = ComponentAssembly.open(source, partial).unwrap();
  Expect.equal(opened.resolved.length, 1);
  Expect.equal(opened.unresolved.length, 1);
  Expect.equal(opened.mates.length, 1);
  Expect.that(!opened.hasErrors()); // missing package is a non-fatal Warning diagnostic

  final missing = opened.unresolvedOccurrence("c2");
  if (missing == null) throw Exception("Missing unresolved c2");
  Expect.equal(missing.diagnostic.code, "assembly.missingPackage");
  Expect.equal(missing.diagnostic.severity, Warning);
  Expect.equal(missing.componentId ?? "", "vendor.gripper");
  Expect.equal(missing.version ?? "", "2.1");
  Expect.that(missing.authoredInputs.get("force")?.value.match(Number(80.0, "force")) == true);
  Expect.that(missing.hostInputs.get("supplyBar")?.value.match(Number(6.0, "")) == true);

  // Uniform inspect() still works on the unresolved occurrence.
  final missingForce = ComponentAssembly.inspectParam(opened, "c2", "force").unwrap();
  Expect.that(missingForce.source.match(Authored) && missingForce.value.match(Number(80.0, "force")));
  final missingStroke = ComponentAssembly.inspectParam(opened, "c2", "stroke").unwrap();
  Expect.that(missingStroke.source.match(Inherited("v1")) && missingStroke.value.match(Number(40.0, "length")));

  // Edit both the resolved component and the missing-package component, preserving comments & mates.
  var saved = ComponentAssembly.setInput(source, "c1", "power", Number(750.0, "power")).unwrap();
  saved = ComponentAssembly.setInput(saved, "c2", "force", Number(95.0, "force")).unwrap();
  Expect.that(saved.startsWith("// Preserve this header comment"));
  Expect.that(saved.contains('mate "Mount" #m1'));
  Expect.that(saved.contains('host "supplyBar"'));

  // Fork registry and add vendor.gripper@2.1 -> reopens and resolves cleanly!
  final complete = partial.fork();
  final gripper = ComponentDescriptor({
    id: "vendor.gripper",
    label: "Pneumatic Gripper",
    version: "2.1",
    sourceKind: PinnedAsset
  }, [
    InputSpec("stroke", "quantity:length", Number(20.0, "length"), "mm"),
    InputSpec("force", "quantity:force", Number(50.0, "force"), "N")
  ], [
    HostInputSpec("supplyBar", "Float", true)
  ], (inputs, host) -> {
    Ok(Blueprint("vendor.gripper", "2.1", Blueprint.hxonBody("vendor.gripper",
      'part "Gripper" { import "Body" #a1 { asset = "vendor/gripper.step" sha256 = "cafe1234" format = "step" } }',
      Map()), [
        BlueprintPort.datum("base", "machinekit.flange", BlueprintPose.identity())
      ], [
        BlueprintFacet("vendor.pneumatic", [
          "stroke" => inputs.get("stroke") ?? Value.Nil,
          "force" => inputs.get("force") ?? Value.Nil,
          "supplyBar" => host.get("supplyBar") ?? Value.Nil
        ])
      ], [], [PinnedAssetRef("vendor/gripper.step", "cafe1234", "step")]));
  });
  complete.register(gripper).unwrap();

  // Original partial registry is still isolated and does NOT have vendor.gripper.
  Expect.that(!partial.has("vendor.gripper", "2.1"));

  final recovered = ComponentAssembly.open(saved, complete).unwrap();
  Expect.that(!recovered.hasErrors());
  Expect.equal(recovered.unresolved.length, 0);
  Expect.equal(recovered.resolved.length, 2);
  final c2 = recovered.occurrence("c2");
  if (c2 == null) throw Exception("Missing recovered c2");
  Expect.that(c2.resolvedInputs.get("stroke")?.match(Number(40.0, "length")) == true);
  Expect.that(c2.resolvedInputs.get("force")?.match(Number(95.0, "force")) == true);
  Expect.that(c2.resolvedHost.get("supplyBar")?.match(Number(6.0, "")) == true);
  Expect.that(c2.blueprint != null && c2.hash != null && c2.hash.codePointCount() == 64);

  // Duplicate `use` alias is reported as a diagnostic without failing open().
  final dupSource =
    'assembly "Dup" {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "servo" { component = "acme.servo" version = "1.0" }
  component "Drive" #c1 { of = "servo" }
}';
  final dupOpened = ComponentAssembly.open(dupSource, complete).unwrap();
  Expect.that(dupOpened.diagnostics.exists(d -> d.code == "assembly.duplicateUse"));
  Expect.equal(dupOpened.resolved.length, 1);
}

@:test function scopedRegistryIsolationProducesDistinctBlueprintsAndHashes():Void {
  final base = ComponentRegistry();
  final regA = base.fork();
  final regB = base.fork();

  // Same component ID and version, different generator implementations in isolated registries.
  regA.register(servoDescriptor("acme.servo", "1.0", 1.0)).unwrap();
  regB.register(servoDescriptor("acme.servo", "1.0", 1.5)).unwrap();

  final source =
    'assembly "Shared Design" {
  use "servo" { component = "acme.servo" version = "1.0" }
  component "Drive" #c1 {
    of = "servo"
    set "power" { value = 400W }
  }
}';

  final evalA = ComponentAssembly.open(source, regA).unwrap();
  final evalB = ComponentAssembly.open(source, regB).unwrap();
  Expect.that(!evalA.hasErrors() && !evalB.hasErrors());

  final hashA = evalA.hash("c1") ?? "";
  final hashB = evalB.hash("c1") ?? "";
  Expect.equal(hashA.codePointCount(), 64);
  Expect.equal(hashB.codePointCount(), 64);
  Expect.that(hashA != hashB);

  // Re-evaluating against regA is deterministic and unaffected by regB.
  final evalA2 = ComponentAssembly.open(source, regA).unwrap();
  Expect.equal(evalA2.hash("c1") ?? "", hashA);
  Expect.that(!base.has("acme.servo", "1.0"));
}

@:test function exactVersionPinBuildFailuresAndReferenceProtection():Void {
  final reg = fullRegistry();

  // Exact version pin mismatch produces missing-package diagnostic, then resolves when forked registry adds 2.0.
  final pinned =
    'assembly "Pinned" {
  use "servo" { component = "acme.servo" version = "2.0" }
  component "Drive" #c1 { of = "servo" }
}';
  final miss = ComponentAssembly.open(pinned, reg).unwrap();
  Expect.equal(miss.unresolved.length, 1);
  Expect.equal(miss.unresolved[0].diagnostic.code, "assembly.missingPackage");
  final upgraded = reg.fork();
  upgraded.register(servoDescriptor("acme.servo", "2.0", 1.2)).unwrap();
  final hit = ComponentAssembly.open(pinned, upgraded).unwrap();
  Expect.equal(hit.unresolved.length, 0);
  Expect.equal(hit.resolved.length, 1);
  Expect.equal(hit.resolved[0].version, "2.0");

  // Missing required host input and dynamic describe() bound violation still open with assembly.buildFailed
  // so the inspector can inspect bounds and fix them via setInput / setHostInput.
  final badWindow =
    'assembly "Wall" {
  use "win" { component = "archkit.window-unit" version = "1.0" }
  component "Window" #w1 {
    of = "win"
    set "style" { value = "casement" }
    set "width" { value = 2200mm }
  }
}';
  final failedOpen = ComponentAssembly.open(badWindow, reg).unwrap();
  Expect.that(failedOpen.hasErrors());
  Expect.that(failedOpen.diagnostics.exists(d -> d.code == "assembly.buildFailed"));
  Expect.that(failedOpen.blueprint("w1") == null);
  final widthState = ComponentAssembly.inspectParam(failedOpen, "w1", "width").unwrap();
  Expect.that(widthState.control.hints.maximum == 1800.0);

  // Fix width and supply wallDepth host input -> builds cleanly!
  var fixed = ComponentAssembly.setInput(badWindow, "w1", "width", Number(1600.0, "length")).unwrap();
  fixed = ComponentAssembly.setHostInput(fixed, "w1", "wallDepth", Number(240.0, "length")).unwrap();
  final fixedOpen = ComponentAssembly.open(fixed, reg).unwrap();
  Expect.that(!fixedOpen.hasErrors());
  Expect.that(fixedOpen.blueprint("w1") != null);

  // Mate referencing missing port produces assembly.mateMissingPort; mate with 2 labels is rejected.
  final badMate =
    'assembly "BadMate" {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Drive" #c1 { of = "servo" }
  component "Lug" #c2 { of = "lug" }
  mate "Wrong" #m1 { from = "c1.nonexistent" to = "c2.base" }
}';
  final mateEval = ComponentAssembly.open(badMate, reg).unwrap();
  Expect.that(mateEval.diagnostics.exists(d -> d.code == "assembly.mateMissingPort"));
  Expect.that(ComponentAssembly.open(badMate.replace('mate "Wrong"', 'mate "A" "B"'), reg).isErr());

  // Resetting a `set` block referenced by another component's formula is refused by StructureTransaction.
  final linked =
    'assembly "Linked" {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Drive" #c1 { of = "servo" set "shaft" { value = 16mm } }
  component "Lug" #c2 { of = "lug" set "width" { value = component.id_c1.set.shaft.value * 4 } }
}';
  Expect.that(ComponentAssembly.setInput(linked, "c1", "shaft", null).isErr());
}

function gasSupplyDescriptor():ComponentDescriptor {
  return ComponentDescriptor({
    id: "acme.gas-cylinder",
    label: "Shielding Gas Cylinder",
    version: "1.0",
    sourceKind: PinnedAsset
  }, [], [], (_, _) -> {
    Ok(Blueprint("acme.gas-cylinder", "1.0", Blueprint.hxonBody("acme.gas-cylinder",
      'part "Gas" { import "Body" #a1 { asset = "assets/gas.step" sha256 = "aa11bb22" format = "step" } }',
      Map()), [
        BlueprintPort.datum("outlet", "fluid.gas", BlueprintPose.translate(0, 0, 1200), [
          "service" => Text("fluid.gas")
        ])
      ], [
        BlueprintFacet("supplykit.item", [
          "partNumber" => Text("SUP-GAS-50L"),
          "description" => Text("50L Ar/CO2 Cylinder"),
          "quantity" => Number(1.0, ""),
          "unit" => Text("ea"),
          "category" => Text("gas-supply"),
          "manufacturer" => Text("Linde")
        ])
      ], [], [PinnedAssetRef("assets/gas.step", "aa11bb22", "step")]));
  });
}

function welderHeadDescriptor():ComponentDescriptor {
  return ComponentDescriptor({id: "acme.welder-head", label: "Welder Head", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("acme.welder-head", "1.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", ["x" => Number(200.0, "length")])
      ]), [
        BlueprintPort.datum("gas_in", "fluid.gas", BlueprintPose.identity(), [
          "service" => Text("fluid.gas")
        ]),
        BlueprintPort.datum("power_in", "electrical.power", BlueprintPose.translate(0, 50, 0), [
          "service" => Text("electrical.power")
        ]),
        BlueprintPort.datum("aux_io", "machinekit.port", BlueprintPose.translate(0, 100, 0), [
          "domain" => Text("signal.io")
        ])
      ], [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Text("MK-HEAD-350A"),
          "description" => Text("350A MIG Welder Head"),
          "quantity" => Number(1.0, ""),
          "unit" => Text("ea"),
          "category" => Text("machine"),
          "manufacturer" => Text("Acme Welding")
        ])
      ], []));
    });
}

@:test function connectionsValidationMissingPackagePreservationAndLosslessHelpers():Void {
  final reg = ComponentRegistry();
  reg.register(gasSupplyDescriptor()).unwrap();
  reg.register(welderHeadDescriptor()).unwrap();

  var source = '// Keep header comment intact\nassembly "Service Cell" {\n  length_unit = "mm"\n}\n';
  source = ComponentAssembly.insertComponent(source, reg, "acme.gas-cylinder", "Gas Bottle",
    InsertComponentOptions("gas", "gas")).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "acme.welder-head", "Torch Head",
    InsertComponentOptions("head", "head")).unwrap().source;

  // Losslessly add valid connection and bomItem blocks.
  final c1 = ComponentAssembly.addConnection(source, "Shielding Gas Hose", "fluid.gas", "gas.outlet", "head.gas_in", {
    spec: "6mm PU hose",
    lengthMm: 3000.0,
    id: "hose1"
  }).unwrap();
  source = c1.source;
  Expect.equal(c1.id, "hose1");
  Expect.that(source.startsWith("// Keep header comment intact"));

  final b1 = ComponentAssembly.addBomItem(source, "ER70S-6 Wire Spool", "WLD-WIRE-1.2", 2.0, {
    unit: "spool",
    category: "consumable",
    manufacturer: "ESAB",
    forOccurrence: "head",
    id: "wire1"
  }).unwrap();
  source = b1.source;
  Expect.equal(b1.id, "wire1");

  // Reject duplicate IDs and invalid port references in helpers.
  Expect.that(ComponentAssembly.addConnection(source, "Dup", "fluid.gas", "gas.outlet", "head.gas_in", {
    id: "hose1"
  }).isErr());
  Expect.that(ComponentAssembly.addConnection(source, "BadRef", "fluid.gas", "no_dot", "head.gas_in").isErr());
  Expect.that(ComponentAssembly.addBomItem(source, "ZeroQty", "PN-0", 0.0).isErr());

  final valid = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!valid.hasErrors());
  Expect.equal(valid.connections.length, 1);
  Expect.equal(valid.connections[0].label, "Shielding Gas Hose");
  Expect.equal(valid.connections[0].kind, "fluid.gas");
  Expect.equal(valid.connections[0].spec ?? "", "6mm PU hose");
  Expect.equal(valid.connections[0].length ?? 0.0, 3000.0);
  Expect.equal(valid.bomItems.length, 1);
  Expect.equal(valid.bomItems[0].partNumber, "WLD-WIRE-1.2");
  Expect.equal(valid.bomItems[0].quantity, 2.0);
  Expect.equal(valid.bomItems[0].forOccurrence ?? "", "head");

  // Missing port produces assembly.connectionMissingPort.
  final badPortSrc = ComponentAssembly.addConnection(source, "Bad Port", "fluid.gas", "gas.outlet",
    "head.nonexistent").unwrap().source;
  final badPort = ComponentAssembly.open(badPortSrc, reg).unwrap();
  Expect.that(badPort.hasErrors());
  Expect.that(badPort.diagnostics.exists(d -> d.code == "assembly.connectionMissingPort"));

  // Kind mismatch against port.kind / port.metadata produces assembly.connectionKindMismatch.
  final mismatchSrc = ComponentAssembly.addConnection(source, "Wrong Service", "fluid.gas", "gas.outlet",
    "head.power_in").unwrap().source;
  final mismatch = ComponentAssembly.open(mismatchSrc, reg).unwrap();
  Expect.that(mismatch.hasErrors());
  Expect.that(mismatch.diagnostics.exists(d -> d.code == "assembly.connectionKindMismatch"));

  // Kind mismatch against metadata domain on a generic port also produces assembly.connectionKindMismatch.
  final metaMismatchSrc = ComponentAssembly.addConnection(source, "Wrong Meta", "pneumatic.air", "gas.outlet",
    "head.aux_io").unwrap().source;
  final metaMismatch = ComponentAssembly.open(metaMismatchSrc, reg).unwrap();
  Expect.that(metaMismatch.hasErrors());
  Expect.that(metaMismatch.diagnostics.exists(d -> d.code == "assembly.connectionKindMismatch"));

  // Missing-package occurrence preserves connections & bomItems cleanly without errors!
  final partialReg = ComponentRegistry();
  partialReg.register(gasSupplyDescriptor()).unwrap();
  final partialEval = ComponentAssembly.open(source, partialReg).unwrap();
  Expect.that(!partialEval.hasErrors());
  Expect.equal(partialEval.resolved.length, 1);
  Expect.equal(partialEval.unresolved.length, 1);
  Expect.equal(partialEval.connections.length, 1);
  Expect.equal(partialEval.connections[0].to, "head.gas_in");
  Expect.equal(partialEval.bomItems.length, 1);
  Expect.equal(partialEval.bomItems[0].forOccurrence ?? "", "head");

  // bomItem referencing truly unknown occurrence emits assembly.bomItemMissingOccurrence.
  final badBomSrc = ComponentAssembly.addBomItem(source, "Orphan Tip", "TIP-M6", 5.0, {
    unit: "ea",
    category: "consumable",
    forOccurrence: "ghost"
  }).unwrap().source;
  final badBom = ComponentAssembly.open(badBomSrc, reg).unwrap();
  Expect.that(badBom.hasErrors());
  Expect.that(badBom.diagnostics.exists(d -> d.code == "assembly.bomItemMissingOccurrence"));
}

@:test function unifiedBillOfMaterialsAggregatesFacetsAndBomItems():Void {
  final reg = ComponentRegistry();
  reg.register(gasSupplyDescriptor()).unwrap();
  reg.register(welderHeadDescriptor()).unwrap();

  var source = 'assembly "BOM Aggregation" {\n  length_unit = "mm"\n}\n';
  // Two welder heads with identical part number MK-HEAD-350A -> should group to quantity 2.0.
  source = ComponentAssembly.insertComponent(source, reg, "acme.welder-head", "Head A",
    InsertComponentOptions("h1", "head")).unwrap().source;
  source = ComponentAssembly.insertComponent(source, reg, "acme.welder-head", "Head B",
    InsertComponentOptions("h2", "head")).unwrap().source;
  // One gas cylinder via supplykit.item facet -> SUP-GAS-50L qty 1.0.
  source = ComponentAssembly.insertComponent(source, reg, "acme.gas-cylinder", "Gas Bottle",
    InsertComponentOptions("g1", "gas")).unwrap().source;

  // Assembly-level bomItems: two separate tip packs sharing TIP-M6-1.2 plus one extra gas cylinder line.
  source = ComponentAssembly.addBomItem(source, "M6 Contact Tips", "TIP-M6-1.2", 10.0, {
    unit: "ea",
    category: "consumable",
    manufacturer: "Binzel",
    forOccurrence: "h1"
  }).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "Spare Contact Tips", "TIP-M6-1.2", 5.0, {
    unit: "ea",
    category: "consumable",
    manufacturer: "Binzel",
    forOccurrence: "h2"
  }).unwrap().source;
  source = ComponentAssembly.addBomItem(source, "Backup Ar/CO2 Bottle", "SUP-GAS-50L", 1.0, {
    unit: "ea",
    category: "gas-supply",
    manufacturer: "Linde"
  }).unwrap().source;

  final opened = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!opened.hasErrors());
  final bom = opened.billOfMaterials();
  Expect.equal(bom.length, 3);

  function findLine(pn:String):Null<BomLine> {
    for (line in bom) {
      if (line.partNumber == pn) return line;
    }
    return null;
  }

  final headLine = findLine("MK-HEAD-350A");
  Expect.that(headLine != null);
  if (headLine != null) {
    Expect.equal(headLine.quantity, 2.0);
    Expect.equal(headLine.manufacturer ?? "", "Acme Welding");
    Expect.equal(headLine.sources.length, 2);
  }

  final gasLine = findLine("SUP-GAS-50L");
  Expect.that(gasLine != null);
  if (gasLine != null) {
    // 1 from resolved supplykit.item facet + 1 from assembly-level bomItem = 2.0
    Expect.equal(gasLine.quantity, 2.0);
    Expect.equal(gasLine.manufacturer ?? "", "Linde");
    Expect.equal(gasLine.sources.length, 2);
  }

  final tipLine = findLine("TIP-M6-1.2");
  Expect.that(tipLine != null);
  if (tipLine != null) {
    Expect.equal(tipLine.quantity, 15.0);
    Expect.equal(tipLine.category, "consumable");
    Expect.equal(tipLine.manufacturer ?? "", "Binzel");
    Expect.equal(tipLine.sources.length, 2);
  }
}

@:test function structuralEditingRoundTripAndCommentPreservation():Void {
  final reg = fullRegistry();
  reg.register(gasSupplyDescriptor()).unwrap();
  reg.register(welderHeadDescriptor()).unwrap();

  final initial =
    '// Preserve top comment\nassembly "Structural Cell" {\n  length_unit = "mm"\n'
    + '  // Keep use declarations\n'
    + '  use "servo" { component = "acme.servo" version = "1.0" }\n'
    + '  use "lug" { component = "acme.lug" version = "1.0" }\n'
    + '  use "gas" { component = "acme.gas-cylinder" version = "1.0" }\n'
    + '  use "head" { component = "acme.welder-head" version = "1.0" }\n'
    + '  variant "HeavyDrive" #v1 {\n'
    + '    of = "servo"\n'
    + '    set "power" { value = 750W }\n'
    + '  }\n'
    + '}\n';

  var eval = ComponentAssembly.open(initial, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.resolved.length, 0);

  // 1. addComponent (with variant by label or ID + inputs + pose)
  var src = eval.addComponent("c1", "servo", {
    variantName: "HeavyDrive",
    inputs: ["shaft" => Number(18.0, "length")],
    label: "Main Servo"
  }).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.resolved.length, 1);
  Expect.equal(eval.occurrence("c1")?.variantId ?? "", "v1");
  Expect.that(eval.occurrence("c1")?.resolvedInputs?.get("power")?.match(Number(750.0, "power")) == true);
  Expect.that(eval.occurrence("c1")?.resolvedInputs?.get("shaft")?.match(Number(18.0, "length")) == true);

  // Reject unknown alias or duplicate component ID
  Expect.that(eval.addComponent("c1", "servo").isErr());
  Expect.that(eval.addComponent("c_bad", "unknown_alias").isErr());
  Expect.that(eval.addComponent("c_bad", "lug", {variantName: "v1"}).isErr()); // variant mismatch

  // Add second component, gas supply, and welder head
  src = eval.addComponent("c2", "lug", {
    inputs: ["width" => Number(48.0, "length")],
    label: "Bracket",
    x: 120.0,
    y: 0.0,
    z: 0.0
  }).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  src = eval.addComponent("g1", "gas", {label: "Gas Bottle", x: 0.0, y: 300.0, z: 0.0}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  src = eval.addComponent("h1", "head", {label: "Torch Head", x: 200.0, y: 0.0, z: 0.0}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.equal(eval.resolved.length, 4);

  // 2. setPose updates occurrence coordinates losslessly
  src = eval.setPose("c2", 150.0, 25.0, 10.0, 90.0).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  final c2Pose = eval.occurrence("c2")?.pose;
  Expect.that(c2Pose != null && Math.abs(c2Pose.ox - 150.0) < 1e-6 && Math.abs(c2Pose.oy - 25.0) < 1e-6
    && Math.abs(c2Pose.oz - 10.0) < 1e-6);

  // 3. addMate + removeMate (by index and by endpoints)
  src = eval.addMate("c1", "flange", "c2", "base", {kind: "fixed", label: "Servo Mount", id: "m1"}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  src = eval.addMate("c1", "shaft", "c2", "bore", {kind: "coaxial", label: "Shaft Align", id: "m2"}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.mates.length, 2);
  Expect.equal(eval.mates[0].from, "c1.flange");
  Expect.equal(eval.mates[0].to, "c2.base");
  Expect.equal(eval.mates[0].kind, "fixed");
  Expect.equal(eval.mates[1].kind, "coaxial");

  // Remove mate by index (index 0) and verify mate 1 remains
  src = eval.removeMate(0).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.equal(eval.mates.length, 1);
  Expect.equal(eval.mates[0].id ?? "", "m2");
  Expect.that(eval.removeMate(5).isErr());

  // Re-add m1 and remove m2 by endpoints
  src = eval.addMate("c1", "flange", "c2", "base", {kind: "fixed", label: "Servo Mount", id: "m1"}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  src = eval.removeMateByEndpoints("c1", "shaft", "c2", "bore").unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.equal(eval.mates.length, 1);
  Expect.equal(eval.mates[0].id ?? "", "m1");

  // 4. addConnection (with physical unit length string) + removeConnection
  src = eval.addConnection("hose1", {
    fromInstance: "g1",
    fromPort: "outlet",
    toInstance: "h1",
    toPort: "gas_in"
  }, "fluid.gas", {
    length: "2.5m",
    spec: "6mm PU hose",
    label: "Gas Hose"
  }).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.connections.length, 1);
  Expect.equal(eval.connections[0].id ?? "", "hose1");
  Expect.equal(eval.connections[0].length ?? 0.0, 2500.0);
  Expect.that(eval.addConnection("hose_bad", {
    fromInstance: "g1",
    fromPort: "outlet",
    toInstance: "h1",
    toPort: "gas_in"
  }, "fluid.gas", {length: "-5mm"}).isErr());

  src = eval.removeConnection("hose1").unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.equal(eval.connections.length, 0);
  Expect.that(eval.removeConnection("hose1").isErr());

  // Re-add connection so we can verify removeComponent reference pruning too
  src = eval.addConnection("hose1", {
    fromInstance: "g1",
    fromPort: "outlet",
    toInstance: "h1",
    toPort: "gas_in"
  }, "fluid.gas", {length: "3000mm"}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();

  // 5. addBomItem + removeBomItem
  src = eval.addBomItem("tips1", "TIP-M6-1.2", 10.0, {
    unit: "ea",
    description: "M6 Contact Tips",
    category: "consumable",
    manufacturer: "Binzel",
    forOccurrence: "h1"
  }).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  src = eval.addBomItem("wire1", "WIRE-1.2", 2.0, {unit: "spool", description: "ER70S-6 Wire"}).unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.bomItems.length, 2);
  Expect.equal(eval.bomItems[0].partNumber, "TIP-M6-1.2");
  Expect.equal(eval.bomItems[0].quantity, 10.0);

  src = eval.removeBomItem("wire1").unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.equal(eval.bomItems.length, 1);
  Expect.equal(eval.bomItems[0].id ?? "", "tips1");
  Expect.that(eval.removeBomItem("wire1").isErr());

  // 6. removeComponent with pruneReferences = false leaves dangling diagnostics cleanly detectable
  final unpruned = eval.removeComponent("h1", false).unwrap();
  final unprunedEval = ComponentAssembly.open(unpruned, reg).unwrap();
  Expect.that(unprunedEval.hasErrors());
  Expect.that(unprunedEval.diagnostics.exists(d -> d.code == "assembly.connectionMissingOccurrence"));
  Expect.that(unprunedEval.diagnostics.exists(d -> d.code == "assembly.bomItemMissingOccurrence"));

  // 7. removeComponent with pruneReferences = true (default) cleanly prunes dangling connection & bomItem!
  src = eval.removeComponent("h1").unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.resolved.length, 3);
  Expect.equal(eval.connections.length, 0);
  Expect.equal(eval.bomItems.length, 0);
  Expect.equal(eval.mates.length, 1); // unrelated mate m1 (c1 <-> c2) preserved!

  // Removing c2 prunes mate m1 cleanly while preserving c1 and g1
  src = eval.removeComponent("c2").unwrap();
  eval = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.resolved.length, 2);
  Expect.equal(eval.mates.length, 0);
  Expect.that(eval.removeComponent("c2").isErr());

  // Header & inline comments preserved through all round-trip edits!
  Expect.that(src.startsWith("// Preserve top comment"));
  Expect.that(src.contains("// Keep use declarations"));
}

@:test function subAssemblyAsDescriptorComposesParamsPortsBomHashAndCycleProtection():Void {
  final reg = fullRegistry();
  reg.register(gasSupplyDescriptor()).unwrap();
  reg.register(welderHeadDescriptor()).unwrap();

  // Sub-assembly with exported + internal params, child components with purchasing facets,
  // assembly-level bomItem, service connection, and promoted DatumFrame + TopologyAnchor ports.
  final subSource =
    'assembly "Torch Module" {
  length_unit = "mm"
  use "servo" { component = "acme.servo" version = "1.0" }
  use "head" { component = "acme.welder-head" version = "1.0" }
  use "gas" { component = "acme.gas-cylinder" version = "1.0" }

  param "reach" { value = 100mm export = true }
  param "drivePower" { value = 400W export = true }
  param "internalBias" { value = 15mm }

  component "Feed Servo" #drv {
    of = "servo"
    x = param.reach.value
    y = param.internalBias.value
    z = 0mm
    yaw = 90deg
    set "power" { value = param.drivePower.value }
  }

  component "Torch Head" #head {
    of = "head"
    x = param.reach.value + 50mm
    y = 0mm
    z = 0mm
  }

  component "Gas Bottle" #gas {
    of = "gas"
    x = 0mm
    y = 200mm
    z = 0mm
  }

  connection "Module Gas Hose" #hose {
    kind = "fluid.gas"
    from = "gas.outlet"
    to = "head.gas_in"
    spec = "6mm PU"
    length = 1500mm
  }

  bomItem "Contact Tip Pack" #tips {
    partNumber = "TIP-M6-SUB"
    quantity = 4
    unit = "ea"
    category = "consumable"
    manufacturer = "Binzel"
  }

  port "drive_shaft" { target = "drv.shaft" }
  port "drive_flange" { target = "drv.flange" }
}';

  final subDesc = ComponentAssembly.registerSubAssembly(reg, "acme.torch-module", "1.0.0", subSource).unwrap();
  Expect.that(subDesc.sourceKind.match(Assembly));
  Expect.equal(subDesc.label, "Torch Module");
  // Because `export = true` is used, only exported params ("reach", "drivePower") are public inputs.
  Expect.equal(subDesc.inputs.length, 2);
  Expect.that(subDesc.input("reach") != null);
  Expect.that(subDesc.input("drivePower") != null);
  Expect.that(subDesc.input("internalBias") == null);

  // Parent assembly places TWO instances of the sub-assembly with different `reach` overrides.
  final parentSource =
    'assembly "Twin Torch Cell" {
  length_unit = "mm"
  use "mod" { component = "acme.torch-module" version = "1.0.0" }

  component "Left Module" #left {
    of = "mod"
    x = 0mm
    y = 0mm
    z = 0mm
    set "reach" { value = 120mm }
    set "drivePower" { value = 750W }
  }

  component "Right Module" #right {
    of = "mod"
    x = 500mm
    y = 0mm
    z = 0mm
    set "reach" { value = 200mm }
  }

  port "left_shaft" { target = "left.drive_shaft" }
}';

  final opened = ComponentAssembly.open(parentSource, reg).unwrap();
  Expect.that(!opened.hasErrors());
  Expect.equal(opened.resolved.length, 2);

  final leftOcc = opened.occurrence("left");
  final rightOcc = opened.occurrence("right");
  if (leftOcc == null || rightOcc == null) throw Exception("Missing left/right occurrences");
  final leftBp = leftOcc.blueprint;
  final rightBp = rightOcc.blueprint;
  if (leftBp == null || rightBp == null) throw Exception("Missing left/right blueprints");

  // SubAssembly body has 3 children with parameter-driven poses & inputs.
  switch leftBp.body {
    case SubAssembly(children):
      Expect.equal(children.length, 3);
      Expect.equal(children[0].id, "drv");
      Expect.that(Math.abs(children[0].pose.ox - 120.0) < 1e-6);
      Expect.that(Math.abs(children[0].pose.oy - 15.0) < 1e-6);
      Expect.that(children[0].inputs.get("power")?.match(Number(750.0, "power")) == true);
      Expect.that(Math.abs(children[1].pose.ox - 170.0) < 1e-6); // reach (120) + 50
    default:
      Expect.that(false);
  }

  // Promoted DatumFrame port transforms child port (0,0,120) through rotated occurrence pose (120,15,0, yaw=90).
  final shaftPort = leftBp.port("drive_shaft");
  Expect.that(shaftPort != null);
  if (shaftPort != null) {
    switch shaftPort.anchor {
      case DatumFrame(p):
        Expect.that(Math.abs(p.ox - 120.0) < 1e-6);
        Expect.that(Math.abs(p.oy - 15.0) < 1e-6);
        Expect.that(Math.abs(p.oz - 120.0) < 1e-6);
        Expect.that(Math.abs(p.xy - 1.0) < 1e-6); // yaw = 90deg rotated X-axis to +Y
      default:
        Expect.that(false);
    }
  }
  // Promoted TopologyAnchor port references child occurrence ID directly for BlueprintCompiler compatibility.
  final flangePort = leftBp.port("drive_flange");
  Expect.that(flangePort != null);
  if (flangePort != null) {
    switch flangePort.anchor {
      case TopologyAnchor(sel):
        Expect.equal(sel.feature, "drv");
        Expect.equal(sel.selector, "front");
      default:
        Expect.that(false);
    }
  }

  // Deterministic hashing: repeated open produces identical hash; different param gives distinct hash.
  final leftHash = leftOcc.hash ?? "";
  final rightHash = rightOcc.hash ?? "";
  Expect.equal(leftHash.codePointCount(), 64);
  Expect.equal(rightHash.codePointCount(), 64);
  Expect.that(leftHash != rightHash);
  final reopened = ComponentAssembly.open(parentSource, reg).unwrap();
  Expect.equal(reopened.hash("left") ?? "", leftHash);
  Expect.equal(reopened.hash("right") ?? "", rightHash);

  // Automatic BOM rollup across BOTH sub-assembly instances (child purchasing facets + sub-assembly bomItem)!
  final bom = opened.billOfMaterials();
  function bomQty(pn:String):Float {
    for (line in bom) {
      if (line.partNumber == pn) return line.quantity;
    }
    return -1.0;
  }
  Expect.equal(bomQty("MK-HEAD-350A"), 2.0); // 1 per sub-assembly * 2 instances
  Expect.equal(bomQty("SUP-GAS-50L"), 2.0); // 1 per sub-assembly * 2 instances
  Expect.equal(bomQty("TIP-M6-SUB"), 8.0); // 4 per sub-assembly * 2 instances
  // Sub-assembly connection propagated as structured facet.
  Expect.equal(leftBp.facetsOf("assembly.connection").length, 1);

  // Top-level params without explicit `export = true` are still exposed when none set `export = true`.
  final implicitSource =
    'assembly "Implicit Param Sub" {
  use "lug" { component = "acme.lug" version = "1.0" }
  param "w" { value = 65mm }
  component "Lug" #l1 { of = "lug" set "width" { value = param.w.value } }
}';
  final implicitDesc = ComponentAssembly.asDescriptor("acme.implicit", "1.0", implicitSource, reg).unwrap();
  Expect.equal(implicitDesc.inputs.length, 1);
  Expect.equal(implicitDesc.inputs[0].name, "w");

  // Cycle protection: direct self-reference A -> A and mutual cycle B -> C -> B fail cleanly without stack overflow.
  final cycleReg = ComponentRegistry();
  final selfSrc =
    'assembly "Self" {
  use "self" { component = "cycle.self" version = "1.0" }
  component "Loop" #l1 { of = "self" }
}';
  final selfDesc = ComponentAssembly.registerSubAssembly(cycleReg, "cycle.self", "1.0", selfSrc).unwrap();
  final selfBuilt = selfDesc.build(Map());
  Expect.that(selfBuilt.isErr());
  final selfOpened = ComponentAssembly.open(selfSrc, cycleReg).unwrap();
  Expect.that(selfOpened.hasErrors());
  Expect.that(selfOpened.diagnostics.exists(d -> d.code == "assembly.circularReference"));

  final mutualA =
    'assembly "Mutual A" {
  use "b" { component = "cycle.b" version = "1.0" }
  component "Child B" #cb { of = "b" }
}';
  final mutualB =
    'assembly "Mutual B" {
  use "a" { component = "cycle.a" version = "1.0" }
  component "Child A" #ca { of = "a" }
}';
  final descA = ComponentAssembly.registerSubAssembly(cycleReg, "cycle.a", "1.0", mutualA).unwrap();
  _ = ComponentAssembly.registerSubAssembly(cycleReg, "cycle.b", "1.0", mutualB).unwrap();
  Expect.that(descA.build(Map()).isErr());
  final mutualOpened = ComponentAssembly.open(mutualA, cycleReg).unwrap();
  Expect.that(mutualOpened.hasErrors());
  Expect.that(mutualOpened.diagnostics.exists(d -> d.code == "assembly.circularReference"));
}

@:test function kinematicMatesValidationAndForwardKinematicsPosePropagation():Void {
  final reg = ComponentRegistry();
  final linkDesc = ComponentDescriptor({id: "kin.link", label: "Rigid Link", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("kin.link", "1.0", Blueprint.featuresBody([
        BlueprintFeature("body", "box", [
          "x" => Number(100.0, "length"),
          "y" => Number(20.0, "length"),
          "z" => Number(20.0, "length")
        ])
      ]), [
        BlueprintPort.datum("base", "kin.mount", BlueprintPose.identity()),
        BlueprintPort.datum("tip", "kin.mount", BlueprintPose.translate(100.0, 0.0, 0.0))
      ], [], []));
    });
  reg.register(linkDesc).unwrap();

  // Serial chain: base -(prismatic x, [0..200], value=50)-> carriage -(revolute z, [-90..90], value=90)-> arm
  //               -(fixed)-> tool
  final kinSource =
    'assembly "Kinematic Chain" {
  length_unit = "mm"
  use "link" { component = "kin.link" version = "1.0" }

  component "Base" #base { of = "link" x = 0mm y = 0mm z = 0mm }
  component "Carriage" #carriage { of = "link" x = 100mm y = 0mm z = 0mm }
  component "Arm" #arm { of = "link" x = 200mm y = 0mm z = 0mm }
  component "Tool" #tool { of = "link" x = 300mm y = 0mm z = 0mm }

  mate "Slide" #j_slide {
    from = "base.tip"
    to = "carriage.base"
    kind = "prismatic"
    axis = "x"
    min = 0mm
    max = 200mm
    value = 50mm
    home = 0mm
  }

  mate "Pivot" #j_pivot {
    from = "carriage.tip"
    to = "arm.base"
    kind = "revolute"
    axis = [0, 0, 1]
    min = -90deg
    max = 90deg
    value = 90deg
    home = 0deg
  }

  mate "Tool Mount" #m_tool {
    from = "arm.tip"
    to = "tool.base"
    kind = "fixed"
  }

  port "tool_tip" { target = "tool.tip" }
}';

  final eval = ComponentAssembly.open(kinSource, reg).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.mates.length, 3);

  // Parsed kinematic fields exposed on AssemblyMate.
  Expect.equal(eval.mates[0].kind, "prismatic");
  Expect.equal(eval.mates[0].axis, "x");
  Expect.equal(eval.mates[0].min ?? -1.0, 0.0);
  Expect.equal(eval.mates[0].max ?? -1.0, 200.0);
  Expect.equal(eval.mates[0].value, 50.0);
  Expect.equal(eval.mates[0].home, 0.0);
  Expect.that(eval.mates[0].isKinematic() && eval.mates[0].hasLimits());
  Expect.that(!eval.mates[2].isKinematic());

  // Forward kinematics at initial authored values (slide=50mm, pivot=90deg):
  // - base stays at (0, 0, 0)
  // - carriage translates +50mm along X -> (150, 0, 0)
  // - carriage.tip is at (250, 0, 0); arm (rest 200->250 after slide) rotates 90deg around (250, 0, 0):
  //   arm origin stays at (250, 0, 0), arm X-axis rotates to +Y!
  // - tool (rest 300->350 after slide, +100 along X from pivot) rotates 90deg around (250, 0, 0) -> (250, 100, 0)!
  // - promoted tool_tip (+100 along tool local X = +Y) -> (250, 200, 0)!
  final baseP = eval.occurrence("base")?.pose;
  final carrP = eval.occurrence("carriage")?.pose;
  final armP = eval.occurrence("arm")?.pose;
  final toolP = eval.occurrence("tool")?.pose;
  if (baseP == null || carrP == null || armP == null || toolP == null) throw Exception("Missing kinematic poses");

  Expect.that(Math.abs(baseP.ox) < 1e-6 && Math.abs(baseP.oy) < 1e-6);
  Expect.that(Math.abs(carrP.ox - 150.0) < 1e-6 && Math.abs(carrP.oy) < 1e-6);
  Expect.that(Math.abs(armP.ox - 250.0) < 1e-6 && Math.abs(armP.oy) < 1e-6);
  Expect.that(Math.abs(armP.xx) < 1e-6 && Math.abs(armP.xy - 1.0) < 1e-6);
  Expect.that(Math.abs(toolP.ox - 250.0) < 1e-6 && Math.abs(toolP.oy - 100.0) < 1e-6);
  Expect.that(Math.abs(toolP.xx) < 1e-6 && Math.abs(toolP.xy - 1.0) < 1e-6);

  final tipPort = eval.ports[0].resolved;
  Expect.that(tipPort != null);
  if (tipPort != null) {
    switch tipPort.anchor {
      case DatumFrame(tp):
        Expect.that(Math.abs(tp.ox - 250.0) < 1e-6 && Math.abs(tp.oy - 200.0) < 1e-6);
      default:
        Expect.that(false);
    }
  }

  // withJointValues overrides from REST poses (not cumulative!) and supports keying by mate #id OR toInstance!
  final zeroed = eval.withJointValues(["j_slide" => 0.0, "arm" => 0.0], reg).unwrap();
  Expect.that(!zeroed.hasErrors());
  Expect.that(Math.abs((zeroed.occurrence("carriage")?.pose?.ox ?? -1.0) - 100.0) < 1e-6);
  Expect.that(Math.abs((zeroed.occurrence("arm")?.pose?.ox ?? -1.0) - 200.0) < 1e-6);
  Expect.that(Math.abs((zeroed.occurrence("tool")?.pose?.ox ?? -1.0) - 300.0) < 1e-6);
  Expect.that(Math.abs(zeroed.occurrence("tool")?.pose?.oy ?? -1.0) < 1e-6);
  // Original eval remains immutable!
  Expect.that(Math.abs((eval.occurrence("carriage")?.pose?.ox ?? -1.0) - 150.0) < 1e-6);

  // Override slide to 120mm and pivot to -90deg (by toInstance "carriage" and mate id "j_pivot"):
  final swung = eval.withJointValues(["carriage" => 120.0, "j_pivot" => -90.0], reg).unwrap();
  Expect.that(!swung.hasErrors());
  Expect.that(Math.abs((swung.occurrence("carriage")?.pose?.ox ?? -1.0) - 220.0) < 1e-6);
  Expect.that(Math.abs((swung.occurrence("tool")?.pose?.ox ?? -1.0) - 320.0) < 1e-6);
  Expect.that(Math.abs((swung.occurrence("tool")?.pose?.oy ?? 0.0) - (-100.0)) < 1e-6);

  // Unknown mate key or fixed mate key rejected cleanly.
  Expect.that(eval.withJointValues(["nonexistent" => 10.0], reg).isErr());
  Expect.that(eval.withJointValues(["m_tool" => 10.0], reg).isErr());

  // Out-of-range value in HXON emits clear `assembly.mateValueOutOfRange` diagnostic.
  final outOfRangeSrc = kinSource.replace("value = 50mm", "value = 250mm");
  final oorEval = ComponentAssembly.open(outOfRangeSrc, reg).unwrap();
  Expect.that(oorEval.hasErrors());
  Expect.that(oorEval.diagnostics.exists(d -> d.code == "assembly.mateValueOutOfRange"));

  // Overriding back in-range via withJointValues clears the out-of-range diagnostic; out-of-range override emits it.
  final recovered = oorEval.withJointValues(["j_slide" => 100.0], reg).unwrap();
  Expect.that(!recovered.hasErrors());
  final badOverride = eval.withJointValues(["j_slide" => -5.0], reg).unwrap();
  Expect.that(badOverride.hasErrors());
  Expect.that(badOverride.diagnostics.exists(d -> d.code == "assembly.mateValueOutOfRange"));
}

@:test function rigidPortToPortMateSolvingMultiHopParametricKinematicAndDiagnostics():Void {
  final reg = ComponentRegistry();

  // Parametric column/frame whose `top` port moves with `height` and is rotated +90deg around Z
  // (local X -> +Y, local Y -> -X, local Z -> +Z) at (10, 20, height).
  final frameDesc = ComponentDescriptor({id: "rigid.frame", label: "Parametric Frame", version: "1.0",
    sourceKind: Code}, [
      InputSpec("height", "quantity:length", Number(100.0, "length"), "mm")
    ], [], (inputs, _) -> {
      final h = switch inputs.get("height") {
        case Number(n, _): n;
        default: 100.0;
      };
      final topPose = BlueprintPose(10.0, 20.0, h, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
      Ok(Blueprint("rigid.frame", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "rigid.mount", BlueprintPose.identity()),
        BlueprintPort.datum("top", "rigid.mount", topPose),
        BlueprintPort.datum("side", "rigid.mount", BlueprintPose.translate(50.0, 0.0, h / 2.0))
      ], [], []));
    });

  // Adapter with NON-IDENTITY `mount` port at (5, -10, 15) rotated +90deg around Z, and `out` port at (5, -10, 55)
  // with identity orientation.
  final adapterDesc = ComponentDescriptor({
    id: "rigid.adapter",
    label: "Offset Adapter",
    version: "1.0",
    sourceKind: Code
  }, [], [], (_, _) -> {
    final mountPose = BlueprintPose(5.0, -10.0, 15.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    final outPose = BlueprintPose.translate(5.0, -10.0, 55.0);
    Ok(Blueprint("rigid.adapter", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("mount", "rigid.mount", mountPose),
      BlueprintPort.datum("out", "rigid.mount", outPose)
    ], [], []));
  });

  // Sensor with base at (0, 0, -5) and tip at (0, 0, 25).
  final sensorDesc = ComponentDescriptor({id: "rigid.sensor", label: "End Sensor", version: "1.0", sourceKind: Code},
    [], [], (_, _) -> {
      Ok(Blueprint("rigid.sensor", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "rigid.mount", BlueprintPose.translate(0.0, 0.0, -5.0)),
        BlueprintPort.datum("tip", "rigid.mount", BlueprintPose.translate(0.0, 0.0, 25.0))
      ], [], []));
    });

  // Rigid link for kinematic + rigid mate composition.
  final linkDesc = ComponentDescriptor({id: "rigid.link", label: "Rigid Link", version: "1.0", sourceKind: Code}, [],
    [], (_, _) -> {
      Ok(Blueprint("rigid.link", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "rigid.mount", BlueprintPose.identity()),
        BlueprintPort.datum("tip", "rigid.mount", BlueprintPose.translate(100.0, 0.0, 0.0))
      ], [], []));
    });

  reg.register(frameDesc).unwrap();
  reg.register(adapterDesc).unwrap();
  reg.register(sensorDesc).unwrap();
  reg.register(linkDesc).unwrap();

  // 1. Multi-hop rigid chain (frame -> adapter -> sensor) with rotated/translated parent AND child ports,
  //    plus a reversed fixed mate (from = side_sensor.base, to = frame.side) and an explicit-pose override!
  final chainSource =
    'assembly "Rigid Mate Chain" {
  length_unit = "mm"
  use "frame" { component = "rigid.frame" version = "1.0" }
  use "adapter" { component = "rigid.adapter" version = "1.0" }
  use "sensor" { component = "rigid.sensor" version = "1.0" }

  component "Frame" #frame {
    of = "frame"
    x = 100mm
    y = 50mm
    z = 10mm
    set "height" { value = 100mm }
  }

  component "Adapter" #adapter {
    of = "adapter"
  }

  component "Top Sensor" #sensor {
    of = "sensor"
  }

  component "Side Sensor Reversed" #side_sensor {
    of = "sensor"
  }

  component "Manual Override Sensor" #manual_sensor {
    of = "sensor"
    x = 500mm
    y = 600mm
    z = 700mm
  }

  mate "FrameToAdapter" #m1 {
    from = "frame.top"
    to = "adapter.mount"
    kind = "fixed"
  }

  mate "AdapterToSensor" #m2 {
    from = "adapter.out"
    to = "sensor.base"
    kind = "fixed"
  }

  mate "ReversedFixedMate" #m3 {
    from = "side_sensor.base"
    to = "frame.side"
    kind = "fixed"
  }

  mate "IgnoredBecauseExplicitPose" #m4 {
    from = "frame.top"
    to = "manual_sensor.base"
    kind = "fixed"
  }

  port "sensor_tip" { target = "sensor.tip" }
}';

  final eval1 = ComponentAssembly.open(chainSource, reg).unwrap();
  Expect.that(!eval1.hasErrors());
  Expect.equal(eval1.diagnostics.length, 0);

  // Verify frame explicit pose flag vs auto-solved occurrences.
  Expect.that(eval1.occurrence("frame")?.hasExplicitPose == true);
  Expect.that(eval1.occurrence("adapter")?.hasExplicitPose == false);
  Expect.that(eval1.occurrence("sensor")?.hasExplicitPose == false);
  Expect.that(eval1.occurrence("manual_sensor")?.hasExplicitPose == true);

  // Math check for adapter:
  //   frame.pose = T(100, 50, 10)
  //   frame.top  = T(10, 20, 100) * Rz(90) -> world = T(110, 70, 110) * Rz(90)
  //   adapter.mount = T(5, -10, 15) * Rz(90)
  //   inv(adapter.mount) = Rz(-90) * T(-5, 10, -15)
  //   adapter.pose = T(110, 70, 110) * Rz(90) * Rz(-90) * T(-5, 10, -15) = T(105, 80, 95) * I!
  final adapterP = eval1.occurrence("adapter")?.pose ?? throw Exception("Missing adapter pose");
  Expect.that(Math.abs(adapterP.ox - 105.0) < 1e-6);
  Expect.that(Math.abs(adapterP.oy - 80.0) < 1e-6);
  Expect.that(Math.abs(adapterP.oz - 95.0) < 1e-6);
  Expect.that(Math.abs(adapterP.xx - 1.0) < 1e-6 && Math.abs(adapterP.yy - 1.0) < 1e-6
    && Math.abs(adapterP.zz - 1.0) < 1e-6);

  // Math check for sensor (grandchild):
  //   adapter.out in world = T(105, 80, 95) * T(5, -10, 55) = T(110, 70, 150)
  //   sensor.base = T(0, 0, -5) -> inv = T(0, 0, +5)
  //   sensor.pose = T(110, 70, 155)!
  final sensorP = eval1.occurrence("sensor")?.pose ?? throw Exception("Missing sensor pose");
  Expect.that(Math.abs(sensorP.ox - 110.0) < 1e-6);
  Expect.that(Math.abs(sensorP.oy - 70.0) < 1e-6);
  Expect.that(Math.abs(sensorP.oz - 155.0) < 1e-6);

  // Promoted sensor_tip port (+25mm Z from sensor.pose) -> (110, 70, 180)!
  final tip1 = eval1.ports[0].resolved;
  Expect.that(tip1 != null);
  if (tip1 != null) {
    switch tip1.anchor {
      case DatumFrame(tp):
        Expect.that(Math.abs(tp.ox - 110.0) < 1e-6 && Math.abs(tp.oy - 70.0) < 1e-6 && Math.abs(tp.oz - 180.0) < 1e-6);
      default: Expect.that(false);
    }
  }

  // Reversed fixed mate (`side_sensor.base -> frame.side`):
  //   frame.side in world = (100+50, 50, 10+50) = (150, 50, 60); sensor.base = (0,0,-5) -> (150, 50, 65).
  final sideP = eval1.occurrence("side_sensor")?.pose ?? throw Exception("Missing side_sensor pose");
  Expect.that(Math.abs(sideP.ox - 150.0) < 1e-6);
  Expect.that(Math.abs(sideP.oy - 50.0) < 1e-6);
  Expect.that(Math.abs(sideP.oz - 65.0) < 1e-6);

  // Explicit pose override stays untouched at (500, 600, 700)!
  final manualP = eval1.occurrence("manual_sensor")?.pose ?? throw Exception("Missing manual_sensor pose");
  Expect.that(Math.abs(manualP.ox - 500.0) < 1e-6 && Math.abs(manualP.oy - 600.0) < 1e-6
    && Math.abs(manualP.oz - 700.0) < 1e-6);

  // 2. Parametric change propagates automatically through the entire chain with ZERO manual pose math!
  final tallerSource = ComponentAssembly.setInput(chainSource, "frame", "height", Number(240.0, "length")).unwrap();
  final evalTaller = ComponentAssembly.open(tallerSource, reg).unwrap();
  Expect.that(!evalTaller.hasErrors());
  final tallAdapterP = evalTaller.occurrence("adapter")?.pose ?? throw Exception("Missing tall adapter");
  final tallSensorP = evalTaller.occurrence("sensor")?.pose ?? throw Exception("Missing tall sensor");
  final tallSideP = evalTaller.occurrence("side_sensor")?.pose ?? throw Exception("Missing tall side sensor");
  Expect.that(Math.abs(tallAdapterP.oz - 235.0) < 1e-6); // shifted +140mm automatically!
  Expect.that(Math.abs(tallSensorP.oz - 295.0) < 1e-6); // grandchild shifted +140mm automatically!
  Expect.that(Math.abs(tallSideP.oz - 135.0) < 1e-6); // frame.side at height/2=120 -> 10+120+5 = 135!

  // 3. Ungrounded root chain (all occurrences omit pose): root with in-degree 0 grounds at identity!
  final ungroundedRootSrc =
    'assembly "Ungrounded Root Chain" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "A" #a { of = "link" }
  component "B" #b { of = "link" }
  component "C" #c { of = "link" }
  mate #m1 { from = "a.tip" to = "b.base" kind = "fixed" }
  mate #m2 { from = "b.tip" to = "c.base" kind = "fixed" }
}';
  final rootEval = ComponentAssembly.open(ungroundedRootSrc, reg).unwrap();
  Expect.that(!rootEval.hasErrors());
  Expect.that(Math.abs((rootEval.occurrence("a")?.pose?.ox ?? -1.0) - 0.0) < 1e-6);
  Expect.that(Math.abs((rootEval.occurrence("b")?.pose?.ox ?? -1.0) - 100.0) < 1e-6);
  Expect.that(Math.abs((rootEval.occurrence("c")?.pose?.ox ?? -1.0) - 200.0) < 1e-6);

  // 4. Rigid fixed mates downstream of a kinematic joint (including omitted poses & reversed fixed mate)
  //    follow `withJointValues` FK updates automatically!
  final kinRigidSrc =
    'assembly "Kinematic Plus Rigid Mates" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "Base" #base { of = "link" x = 0mm y = 0mm z = 0mm }
  component "Arm" #arm { of = "link" }
  component "Tool" #tool { of = "link" }
  component "Cap" #cap { of = "link" }

  mate "Pivot" #j_pivot {
    from = "base.tip"
    to = "arm.base"
    kind = "revolute"
    axis = "z"
    min = -90deg
    max = 90deg
    value = 0deg
  }
  mate "ToolMount" #m_tool { from = "arm.tip" to = "tool.base" kind = "fixed" }
  mate "CapReversed" #m_cap { from = "cap.base" to = "tool.tip" kind = "fixed" }
  port "cap_tip" { target = "cap.tip" }
}';
  final krEval = ComponentAssembly.open(kinRigidSrc, reg).unwrap();
  Expect.that(!krEval.hasErrors());
  // Rest poses solved automatically: base=(0,0,0), arm=(100,0,0), tool=(200,0,0), cap=(300,0,0).
  Expect.that(Math.abs((krEval.occurrence("arm")?.pose?.ox ?? -1.0) - 100.0) < 1e-6);
  Expect.that(Math.abs((krEval.occurrence("tool")?.pose?.ox ?? -1.0) - 200.0) < 1e-6);
  Expect.that(Math.abs((krEval.occurrence("cap")?.pose?.ox ?? -1.0) - 300.0) < 1e-6);

  // Rotate j_pivot to +90deg around (100, 0, 0):
  //   arm=(100, 0, 0, X->+Y), tool=(100, 100, 0, X->+Y), cap=(100, 200, 0, X->+Y), cap_tip=(100, 300, 0)!
  final krRotated = krEval.withJointValues(["j_pivot" => 90.0], reg).unwrap();
  Expect.that(!krRotated.hasErrors());
  final rTool = krRotated.occurrence("tool")?.pose ?? throw Exception("Missing rotated tool");
  final rCap = krRotated.occurrence("cap")?.pose ?? throw Exception("Missing rotated cap");
  Expect.that(Math.abs(rTool.ox - 100.0) < 1e-6 && Math.abs(rTool.oy - 100.0) < 1e-6);
  Expect.that(Math.abs(rCap.ox - 100.0) < 1e-6 && Math.abs(rCap.oy - 200.0) < 1e-6);
  Expect.that(Math.abs(rCap.xy - 1.0) < 1e-6);
  final rotTip = krRotated.ports[0].resolved;
  Expect.that(rotTip != null);
  if (rotTip != null) {
    switch rotTip.anchor {
      case DatumFrame(tp):
        Expect.that(Math.abs(tp.ox - 100.0) < 1e-6 && Math.abs(tp.oy - 300.0) < 1e-6);
      default: Expect.that(false);
    }
  }

  // 5. Ungrounded cycle A <-> B fails gracefully with `assembly.rigidMateCycle` (no infinite loop, no crash).
  final cycleSrc =
    'assembly "Rigid Cycle" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "A" #a { of = "link" }
  component "B" #b { of = "link" }
  mate #m1 { from = "a.tip" to = "b.base" kind = "fixed" }
  mate #m2 { from = "b.tip" to = "a.base" kind = "fixed" }
}';
  final cycleEval = ComponentAssembly.open(cycleSrc, reg).unwrap();
  Expect.that(cycleEval.hasErrors());
  Expect.that(cycleEval.diagnostics.exists(d -> d.code == "assembly.rigidMateCycle"));

  // 6. Conflicting over-constrained fixed mates on an un-posed occurrence emit `assembly.overConstrainedMate`.
  final overConstrainedSrc =
    'assembly "Overconstrained" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "A" #a { of = "link" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "link" x = 0mm y = 500mm z = 0mm }
  component "C" #c { of = "link" }
  mate #m1 { from = "a.tip" to = "c.base" kind = "fixed" }
  mate #m2 { from = "b.tip" to = "c.base" kind = "fixed" }
}';
  final overEval = ComponentAssembly.open(overConstrainedSrc, reg).unwrap();
  Expect.that(overEval.diagnostics.exists(d -> d.code == "assembly.overConstrainedMate"));
  // First solved pose from A is deterministically preserved.
  Expect.that(Math.abs((overEval.occurrence("c")?.pose?.ox ?? -1.0) - 100.0) < 1e-6);
  Expect.that(Math.abs((overEval.occurrence("c")?.pose?.oy ?? -1.0) - 0.0) < 1e-6);

  // 7. Missing port on a fixed mate emits `assembly.mateMissingPort` cleanly without crashing.
  final missingPortSrc =
    'assembly "Missing Port" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "A" #a { of = "link" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "link" }
  mate #m1 { from = "a.does_not_exist" to = "b.base" kind = "fixed" }
}';
  final missingEval = ComponentAssembly.open(missingPortSrc, reg).unwrap();
  Expect.that(missingEval.hasErrors());
  Expect.that(missingEval.diagnostics.exists(d -> d.code == "assembly.mateMissingPort"));
  Expect.that(!missingEval.diagnostics.exists(d -> d.code == "assembly.rigidMateCycle"));

  // 8. Auto-solved intermediate occurrence with an explicit-override downstream child (even when the child is
  //    declared BEFORE the parent) solves forward from parent -> mid with ZERO false-positive overConstrainedMate.
  final overrideChildSrc =
    'assembly "Forward Priority With Explicit Child" {
  use "link" { component = "rigid.link" version = "1.0" }
  component "Child" #child { of = "link" x = 200mm y = 50mm z = 0mm yaw = 90deg }
  component "Parent" #parent { of = "link" x = 0mm y = 0mm z = 0mm }
  component "Mid" #mid { of = "link" }
  mate #m_pm { from = "parent.tip" to = "mid.base" kind = "fixed" }
  mate #m_mc { from = "mid.tip" to = "child.base" kind = "fixed" }
}';
  final overrideEval = ComponentAssembly.open(overrideChildSrc, reg).unwrap();
  Expect.that(!overrideEval.hasErrors());
  Expect.equal(overrideEval.diagnostics.length, 0);
  final midP = overrideEval.occurrence("mid")?.pose ?? throw Exception("Missing mid pose");
  Expect.that(Math.abs(midP.ox - 100.0) < 1e-6 && Math.abs(midP.oy) < 1e-6 && Math.abs(midP.xx - 1.0) < 1e-6);
}

@:test function clearPoseSnapMateAndSetMateValues():Void {
  final reg = ComponentRegistry();
  final frameDesc = ComponentDescriptor({id: "snap.frame", label: "Frame", version: "1.0", sourceKind: Code}, [
    InputSpec("height", "quantity:length", Number(100.0, "length"), "mm")
  ], [], (inputs, _) -> {
    final h = switch inputs.get("height") {
      case Number(n, _): n;
      default: 100.0;
    };
    Ok(Blueprint("snap.frame", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
      BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, h))
    ], [], []));
  });
  final headDesc = ComponentDescriptor({id: "snap.head", label: "Head", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("snap.head", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("mount", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, -10.0)),
        BlueprintPort.datum("tip", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, 25.0))
      ], [], []));
    });
  reg.register(frameDesc).unwrap();
  reg.register(headDesc).unwrap();

  final source =
    '// Header comment preserved
assembly "Snap Test" {
  length_unit = "mm"
  use "frame" { component = "snap.frame" version = "1.0" }
  use "head" { component = "snap.head" version = "1.0" }

  component "Base Frame" #base {
    of = "frame"
    x = 50mm
    y = 20mm
    z = 0mm
    set "height" { value = 120mm }
  }

  component "Pick Head" #head {
    of = "head"
    // keep this comment
    x = 400mm
    y = 300mm
    z = 250mm
    yaw = 45deg
  }
}
';

  // 1. clearPose losslessly removes authored pose fields while keeping comments and sibling fields!
  final cleared = ComponentAssembly.clearPose(source, "head").unwrap();
  Expect.that(cleared.startsWith("// Header comment preserved"));
  Expect.that(cleared.contains("// keep this comment"));
  Expect.that(!cleared.contains("x = 400mm") && !cleared.contains("yaw = 45deg"));
  Expect.that(cleared.contains("x = 50mm")); // #base untouched!
  final clearedEval = ComponentAssembly.open(cleared, reg).unwrap();
  Expect.that(!clearedEval.hasErrors());
  Expect.that(clearedEval.occurrence("head")?.hasExplicitPose == false);
  Expect.that(clearedEval.occurrence("base")?.hasExplicitPose == true);
  // Idempotent on an occurrence that already has no pose fields.
  Expect.equal(ComponentAssembly.clearPose(cleared, "head").unwrap(), cleared);
  // Rejects unknown occurrence cleanly.
  Expect.that(ComponentAssembly.clearPose(source, "missing").isErr());

  // 2. snapMate atomically adds a fixed mate AND clears #head's manual pose so solveRigidMates snaps flush!
  final snapped = ComponentAssembly.snapMate(source, "base", "top", "head", "mount", {
    label: "Snap Head",
    id: "m_snap"
  }).unwrap();
  Expect.equal(snapped.id, "m_snap");
  Expect.that(snapped.poseCleared);
  Expect.that(snapped.source.startsWith("// Header comment preserved"));
  Expect.that(snapped.source.contains("// keep this comment"));
  Expect.that(!snapped.source.contains("x = 400mm") && !snapped.source.contains("yaw = 45deg"));
  final snappedEval = ComponentAssembly.open(snapped.source, reg).unwrap();
  Expect.that(!snappedEval.hasErrors());
  Expect.equal(snappedEval.mates.length, 1);
  Expect.equal(snappedEval.mates[0].kind, "fixed");
  Expect.that(snappedEval.occurrence("head")?.hasExplicitPose == false);
  // base.top world = (50, 20, 120); head.mount local = (0, 0, -10) -> head.pose = (50, 20, 130) (0.000mm gap!)
  final headPose = snappedEval.occurrence("head")?.pose ?? throw Exception("Missing snapped head pose");
  Expect.that(Math.abs(headPose.ox - 50.0) < 1e-6);
  Expect.that(Math.abs(headPose.oy - 20.0) < 1e-6);
  Expect.that(Math.abs(headPose.oz - 130.0) < 1e-6);

  // 3. Parametric parent resize (height 120mm -> 260mm) keeps #head automatically snapped with 0.000mm gap!
  final resized = ComponentAssembly.setInput(snapped.source, "base", "height", Number(260.0, "length")).unwrap();
  final resizedEval = ComponentAssembly.open(resized, reg).unwrap();
  Expect.that(!resizedEval.hasErrors());
  final resizedHead = resizedEval.occurrence("head")?.pose ?? throw Exception("Missing resized head pose");
  Expect.that(Math.abs(resizedHead.ox - 50.0) < 1e-6);
  Expect.that(Math.abs(resizedHead.oy - 20.0) < 1e-6);
  Expect.that(Math.abs(resizedHead.oz - 270.0) < 1e-6);

  // 4. snapMate rejects self-snap, unknown components, invalid align/offset, and supports align/roll/offset.
  Expect.that(ComponentAssembly.snapMate(source, "base", "top", "base", "base").isErr());
  Expect.that(ComponentAssembly.snapMate(source, "base", "top", "nope", "mount").isErr());
  Expect.that(ComponentAssembly.snapMate(source, "base", "top", "head", "mount", {
    autoClearPose: true,
    align: "bogus"
  }).isErr());
  Expect.that(ComponentAssembly.snapMate(source, "base", "top", "head", "mount", {
    autoClearPose: true,
    align: "coincident",
    roll: 0.0,
    offset: [1.0, 2.0]
  }).isErr());

  final f2fSnap = ComponentAssembly.snapMate(source, "base", "top", "head", "mount", {
    label: "Face Snap",
    id: "m_f2f",
    autoClearPose: true,
    align: "face_to_face",
    roll: 90.0,
    offset: [10.0, -5.0, 2.0]
  }).unwrap();
  Expect.that(f2fSnap.source.contains('align = "face_to_face"'));
  Expect.that(f2fSnap.source.contains("roll = 90deg"));
  Expect.that(f2fSnap.source.contains("offset = [10mm, -5mm, 2mm]"));
  final f2fEval = ComponentAssembly.open(f2fSnap.source, reg).unwrap();
  Expect.that(!f2fEval.hasErrors());
  Expect.equal(f2fEval.mates[0].align, "face_to_face");
  Expect.that(Math.abs(f2fEval.mates[0].roll - 90.0) < 1e-6);
  Expect.that(Math.abs(f2fEval.mates[0].offsetX - 10.0) < 1e-6);
  Expect.that(Math.abs(f2fEval.mates[0].offsetY - (-5.0)) < 1e-6);
  Expect.that(Math.abs(f2fEval.mates[0].offsetZ - 2.0) < 1e-6);

  // 5. setMateValues persists kinematic joint coordinates losslessly with canonical units.
  final kinSource =
    '// Kinematic assembly
assembly "Kin" {
  length_unit = "mm"
  use "frame" { component = "snap.frame" version = "1.0" }
  use "head" { component = "snap.head" version = "1.0" }
  component "Base" #base { of = "frame" x = 0mm y = 0mm z = 0mm }
  component "Head" #head { of = "head" }
  mate "Slide" #j_slide {
    from = "base.top"
    to = "head.mount"
    kind = "prismatic"
    axis = "x"
    min = 0mm
    max = 200mm
    value = 0mm
    home = 50mm
  }
}
';
  final updatedKin = ComponentAssembly.setMateValues(kinSource, ["j_slide" => 125.0]).unwrap();
  Expect.that(updatedKin.startsWith("// Kinematic assembly"));
  Expect.that(updatedKin.contains("value = 125mm"));
  final kinEval = ComponentAssembly.open(updatedKin, reg).unwrap();
  Expect.that(!kinEval.hasErrors());
  Expect.that(Math.abs(kinEval.mates[0].value - 125.0) < 1e-6);
  Expect.that(Math.abs((kinEval.occurrence("head")?.pose?.ox ?? 0.0) - 125.0) < 1e-6);
  // Rejects unknown or non-kinematic mate keys.
  Expect.that(ComponentAssembly.setMateValues(kinSource, ["unknown_joint" => 10.0]).isErr());
  Expect.that(ComponentAssembly.setMateValues(snapped.source, ["m_snap" => 10.0]).isErr());
}

@:test function rigidMateAlignmentRollAndOffset():Void {
  final reg = ComponentRegistry();

  // Parametric base block with top port at (0, 0, height) rotated +90deg around Z so local +X -> world +Y, +Y -> -X, +Z -> +Z.
  final baseDesc = ComponentDescriptor({id: "align.base", label: "Align Base", version: "1.0", sourceKind: Code}, [
    InputSpec("height", "quantity:length", Number(100.0, "length"), "mm")
  ], [], (inputs, _) -> {
    final h = switch inputs.get("height") {
      case Number(n, _): n;
      default: 100.0;
    };
    final topPort = BlueprintPose(0.0, 0.0, h, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    final leftRail = BlueprintPose.translate(-50.0, 0.0, h);
    final rightRail = BlueprintPose.translate(50.0, 0.0, h);
    Ok(Blueprint("align.base", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("top", "rigid.mount", topPort),
      BlueprintPort.datum("left_rail", "rigid.mount", leftRail),
      BlueprintPort.datum("right_rail", "rigid.mount", rightRail)
    ], [], []));
  });

  // Tool with outward +Z mount port at (0, 0, 10) and tip port at (20, 0, -30).
  final toolDesc = ComponentDescriptor({id: "align.tool", label: "Align Tool", version: "1.0", sourceKind: Code}, [],
    [], (_, _) -> {
      Ok(Blueprint("align.tool", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("mount", "rigid.mount", BlueprintPose.translate(0.0, 0.0, 10.0)),
        BlueprintPort.datum("tip", "rigid.mount", BlueprintPose.translate(20.0, 0.0, -30.0))
      ], [], []));
    });

  // Link with base at identity and tip at (0, 0, 50).
  final linkDesc = ComponentDescriptor({id: "align.link", label: "Align Link", version: "1.0", sourceKind: Code}, [],
    [], (_, _) -> {
      Ok(Blueprint("align.link", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "rigid.mount", BlueprintPose.identity()),
        BlueprintPort.datum("tip", "rigid.mount", BlueprintPose.translate(0.0, 0.0, 50.0))
      ], [], []));
    });

  reg.register(baseDesc).unwrap();
  reg.register(toolDesc).unwrap();
  reg.register(linkDesc).unwrap();

  // 1. face_to_face + roll (deg, rad, bare) + scalar/vector/component offsets + parametric propagation.
  final src =
    'assembly "CAD Mate Alignment" {
  length_unit = "mm"
  use "base" { component = "align.base" version = "1.0" }
  use "tool" { component = "align.tool" version = "1.0" }
  use "link" { component = "align.link" version = "1.0" }

  component "Base" #base {
    of = "base"
    x = 10mm
    y = 20mm
    z = 30mm
    set "height" { value = 100mm }
  }

  component "FaceToFaceTool" #t_f2f { of = "tool" }
  component "FaceToFaceRoll90" #t_f2f_r90 { of = "tool" }
  component "CoincidentRollNeg90" #t_roll_neg90 { of = "link" }
  component "RollRad" #t_roll_rad { of = "link" }
  component "RollBare" #t_roll_bare { of = "link" }
  component "ScalarOffset" #t_scalar_off { of = "link" }
  component "VecOffset" #t_vec_off { of = "link" }
  component "CompOffset" #t_comp_off { of = "link" }
  component "GrandChild" #t_grand { of = "link" }

  mate #m_f2f {
    from = "base.top"
    to = "t_f2f.mount"
    kind = "fixed"
    align = "face_to_face"
  }
  mate #m_f2f_r90 {
    from = "base.top"
    to = "t_f2f_r90.mount"
    kind = "fixed"
    align = "face_to_face"
    roll = 90deg
  }
  mate #m_roll_neg90 {
    from = "base.top"
    to = "t_roll_neg90.base"
    kind = "fixed"
    align = "coincident"
    roll = -90deg
  }
  mate #m_roll_rad {
    from = "base.left_rail"
    to = "t_roll_rad.base"
    kind = "fixed"
    roll = 1.5707963267948966rad
  }
  mate #m_roll_bare {
    from = "base.left_rail"
    to = "t_roll_bare.base"
    kind = "fixed"
    roll = 180
  }
  mate #m_scalar_off {
    from = "base.top"
    to = "t_scalar_off.base"
    kind = "fixed"
    offset = 15mm
  }
  mate #m_vec_off {
    from = "base.top"
    to = "t_vec_off.base"
    kind = "fixed"
    offset = [10mm, -20mm, 5mm]
  }
  mate #m_comp_off {
    from = "base.left_rail"
    to = "t_comp_off.base"
    kind = "fixed"
    offsetX = 4mm
    offsetY = -6mm
    offsetZ = 8mm
  }
  mate #m_grand {
    from = "t_f2f.tip"
    to = "t_grand.base"
    kind = "fixed"
    offset = 5mm
  }
}';

  final ev = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!ev.hasErrors());
  Expect.equal(ev.diagnostics.length, 0);

  // Check AssemblyMate parsed fields.
  Expect.equal(ev.mates[0].align, "face_to_face");
  Expect.that(Math.abs(ev.mates[0].roll) < 1e-9);
  Expect.equal(ev.mates[1].align, "face_to_face");
  Expect.that(Math.abs(ev.mates[1].roll - 90.0) < 1e-9);
  Expect.that(Math.abs(ev.mates[5].offsetZ - 15.0) < 1e-9);
  Expect.that(Math.abs(ev.mates[6].offsetX - 10.0) < 1e-9 && Math.abs(ev.mates[6].offsetY - (-20.0)) < 1e-9
    && Math.abs(ev.mates[6].offsetZ - 5.0) < 1e-9);

  // base.top in world: origin (10, 20, 130), X=(0,1,0), Y=(-1,0,0), Z=(0,0,1).
  // #t_f2f with align="face_to_face":
  //   M = diag(1, -1, -1) -> world target frame: X=(0,1,0), Y=(1,0,0), Z=(0,0,-1) at (10, 20, 130).
  //   tool.mount = T(0,0,10) -> inv = T(0,0,-10) along Z=(0,0,-1) => origin shifts by (0,0,+10) -> (10, 20, 140)!
  final pF2f = ev.occurrence("t_f2f")?.pose ?? throw Exception("Missing t_f2f");
  Expect.that(Math.abs(pF2f.ox - 10.0) < 1e-6 && Math.abs(pF2f.oy - 20.0) < 1e-6 && Math.abs(pF2f.oz - 140.0) < 1e-6);
  Expect.that(Math.abs(pF2f.xx) < 1e-6 && Math.abs(pF2f.xy - 1.0) < 1e-6 && Math.abs(pF2f.zz + 1.0) < 1e-6);

  // #t_f2f_r90 with align="face_to_face", roll=90deg:
  //   base.top * rotZ(90) * flipX180 = Rz(90)*Rz(90)*flipX180 = Rz(180)*flipX180 = diag(-1, 1, -1)!
  final pF2f90 = ev.occurrence("t_f2f_r90")?.pose ?? throw Exception("Missing t_f2f_r90");
  Expect.that(Math.abs(pF2f90.ox - 10.0) < 1e-6 && Math.abs(pF2f90.oy - 20.0) < 1e-6
    && Math.abs(pF2f90.oz - 140.0) < 1e-6);
  Expect.that(Math.abs(pF2f90.xx + 1.0) < 1e-6 && Math.abs(pF2f90.yy - 1.0) < 1e-6
    && Math.abs(pF2f90.zz + 1.0) < 1e-6);

  // #t_roll_neg90: base.top (Rz(+90)) * Rz(-90) = identity orientation at (10, 20, 130)!
  final pNeg90 = ev.occurrence("t_roll_neg90")?.pose ?? throw Exception("Missing t_roll_neg90");
  Expect.that(Math.abs(pNeg90.xx - 1.0) < 1e-6 && Math.abs(pNeg90.yy - 1.0) < 1e-6
    && Math.abs(pNeg90.zz - 1.0) < 1e-6);

  // #t_roll_rad (pi/2 rad = +90deg) and #t_roll_bare (180 deg) on identity-oriented base.left_rail (-40, 20, 130).
  final pRad = ev.occurrence("t_roll_rad")?.pose ?? throw Exception("Missing t_roll_rad");
  Expect.that(Math.abs(pRad.ox - (-40.0)) < 1e-6 && Math.abs(pRad.xy - 1.0) < 1e-6 && Math.abs(pRad.yx + 1.0) < 1e-6);
  final pBare = ev.occurrence("t_roll_bare")?.pose ?? throw Exception("Missing t_roll_bare");
  Expect.that(Math.abs(pBare.xx + 1.0) < 1e-6 && Math.abs(pBare.yy + 1.0) < 1e-6 && Math.abs(pBare.zz - 1.0) < 1e-6);

  // #t_scalar_off: +15mm along base.top +Z -> (10, 20, 145).
  final pScalar = ev.occurrence("t_scalar_off")?.pose ?? throw Exception("Missing t_scalar_off");
  Expect.that(Math.abs(pScalar.ox - 10.0) < 1e-6 && Math.abs(pScalar.oy - 20.0) < 1e-6
    && Math.abs(pScalar.oz - 145.0) < 1e-6);

  // #t_vec_off: [10, -20, 5] in base.top local frame (X=(0,1,0), Y=(-1,0,0), Z=(0,0,1)):
  //   world delta = 10*(0,1,0) + (-20)*(-1,0,0) + 5*(0,0,1) = (+20, +10, +5) -> (30, 30, 135)!
  final pVec = ev.occurrence("t_vec_off")?.pose ?? throw Exception("Missing t_vec_off");
  Expect.that(Math.abs(pVec.ox - 30.0) < 1e-6 && Math.abs(pVec.oy - 30.0) < 1e-6 && Math.abs(pVec.oz - 135.0) < 1e-6);

  // #t_comp_off: offsetX=4, offsetY=-6, offsetZ=8 from base.left_rail (-40, 20, 130) -> (-36, 14, 138).
  final pComp = ev.occurrence("t_comp_off")?.pose ?? throw Exception("Missing t_comp_off");
  Expect.that(Math.abs(pComp.ox - (-36.0)) < 1e-6 && Math.abs(pComp.oy - 14.0) < 1e-6
    && Math.abs(pComp.oz - 138.0) < 1e-6);

  // #t_grand: t_f2f at (10, 20, 140) with X=(0,1,0), Y=(1,0,0), Z=(0,0,-1);
  //   t_f2f.tip = (20, 0, -30) -> world = (10, 20+20, 140+30) = (10, 40, 170) with Z=(0,0,-1);
  //   +5mm along tip +Z (world -Z) -> (10, 40, 165)!
  final pGrand = ev.occurrence("t_grand")?.pose ?? throw Exception("Missing t_grand");
  Expect.that(Math.abs(pGrand.ox - 10.0) < 1e-6 && Math.abs(pGrand.oy - 40.0) < 1e-6
    && Math.abs(pGrand.oz - 165.0) < 1e-6);

  // 2. Parametric height change propagates automatically through face_to_face + offset chain.
  final tallerSrc = ComponentAssembly.setInput(src, "base", "height", Number(220.0, "length")).unwrap();
  final evTaller = ComponentAssembly.open(tallerSrc, reg).unwrap();
  Expect.that(!evTaller.hasErrors());
  Expect.that(Math.abs((evTaller.occurrence("t_f2f")?.pose?.oz ?? 0.0) - 260.0) < 1e-6);
  Expect.that(Math.abs((evTaller.occurrence("t_grand")?.pose?.oz ?? 0.0) - 285.0) < 1e-6);

  // 3. Reverse solve (`child -> parent`): child explicitly placed, parent solved via invert(M).
  final revSrc =
    'assembly "Reverse Alignment Solve" {
  use "base" { component = "align.base" version = "1.0" }
  use "tool" { component = "align.tool" version = "1.0" }
  component "UnposedBase" #base { of = "base" set "height" { value = 100mm } }
  component "PosedTool" #tool {
    of = "tool"
    x = 30mm
    y = 30mm
    z = 145mm
    yaw = 180deg
    roll = 180deg
  }
  mate #m_rev {
    from = "base.top"
    to = "tool.mount"
    kind = "fixed"
    align = "face_to_face"
    roll = 90deg
    offset = [10mm, -20mm, 5mm]
  }
}';
  final evRev = ComponentAssembly.open(revSrc, reg).unwrap();
  Expect.that(!evRev.hasErrors());
  Expect.equal(evRev.diagnostics.length, 0);
  // Check exact inverse: PosedTool matches base=(10, 20, 30) identity!
  //   With base at (10,20,30), base.top=(10,20,130, Rz(90)), offset=[10,-20,5] -> world (30,30,135);
  //   Rz(90)*Rz(90)*flipX180 = diag(-1,1,-1) == yaw=180, roll=180;
  //   tool.mount=(0,0,10) -> tool.pose = (30, 30, 145, diag(-1,1,-1))!
  final pRevBase = evRev.occurrence("base")?.pose ?? throw Exception("Missing reversed base");
  Expect.that(Math.abs(pRevBase.ox - 10.0) < 1e-6 && Math.abs(pRevBase.oy - 20.0) < 1e-6
    && Math.abs(pRevBase.oz - 30.0) < 1e-6);
  Expect.that(Math.abs(pRevBase.xx - 1.0) < 1e-6 && Math.abs(pRevBase.yy - 1.0) < 1e-6
    && Math.abs(pRevBase.zz - 1.0) < 1e-6);

  // 4. Over-constrained checks: consistent dual-rail mates with matching offsets pass cleanly;
  //    conflicting align/roll/offset emits `assembly.overConstrainedMate`.
  final dualConsistentSrc =
    'assembly "Consistent Dual Rail" {
  use "base" { component = "align.base" version = "1.0" }
  use "link" { component = "align.link" version = "1.0" }
  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm }
  component "Bridge" #bridge { of = "link" }
  mate #m_l { from = "base.left_rail" to = "bridge.base" kind = "fixed" roll = 90deg offset = [50mm, 0mm, 0mm] }
  mate #m_r { from = "base.right_rail" to = "bridge.base" kind = "fixed" roll = 90deg offset = [-50mm, 0mm, 0mm] }
}';
  final evConsistent = ComponentAssembly.open(dualConsistentSrc, reg).unwrap();
  Expect.that(!evConsistent.hasErrors());
  Expect.equal(evConsistent.diagnostics.length, 0);

  final dualConflictSrc =
    'assembly "Conflicting Alignment" {
  use "base" { component = "align.base" version = "1.0" }
  use "link" { component = "align.link" version = "1.0" }
  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm }
  component "Bridge" #bridge { of = "link" }
  mate #m_l { from = "base.left_rail" to = "bridge.base" kind = "fixed" align = "coincident" offset = [50mm, 0mm, 0mm] }
  mate #m_r { from = "base.right_rail" to = "bridge.base" kind = "fixed" align = "face_to_face" offset = [-50mm, 0mm, 0mm] }
}';
  final evConflict = ComponentAssembly.open(dualConflictSrc, reg).unwrap();
  Expect.that(evConflict.diagnostics.exists(d -> d.code == "assembly.overConstrainedMate"));

  // 5. Structured error diagnostics for invalid align, invalid roll units, invalid offset vector/units.
  final invalidAlignSrc =
    'assembly "Invalid Align" {
  use "link" { component = "align.link" version = "1.0" }
  component "A" #a { of = "link" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "link" }
  mate #m_bad_align { from = "a.tip" to = "b.base" kind = "fixed" align = "upside_down" }
}';
  final evBadAlign = ComponentAssembly.open(invalidAlignSrc, reg).unwrap();
  Expect.that(evBadAlign.hasErrors());
  Expect.that(evBadAlign.diagnostics.exists(d -> d.code == "assembly.invalidMateAlign" && d.severity == Error));

  final invalidUnitsSrc =
    'assembly "Invalid Mate Alignment Units" {
  use "link" { component = "align.link" version = "1.0" }
  component "A" #a { of = "link" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "link" }
  mate #m_bad_roll { from = "a.tip" to = "b.base" kind = "fixed" roll = 5mm }
  mate #m_bad_off { from = "a.tip" to = "b.base" kind = "fixed" offset = [1mm, 2mm] }
}';
  final evBadUnits = ComponentAssembly.open(invalidUnitsSrc, reg).unwrap();
  Expect.that(evBadUnits.hasErrors());
  Expect.that(evBadUnits.diagnostics.exists(d -> d.code == "assembly.invalidMateUnits" && d.severity == Error));
  Expect.that(evBadUnits.diagnostics.exists(d -> d.code == "assembly.invalidMateOffset" && d.severity == Error));
}

@:test function idFieldParamAndCrossComponentReferences():Void {
  final reg = fullRegistry();

  final source =
    'assembly "IdRef Machine" {
  length_unit = "mm"

  use "servo" { component = "acme.servo" version = "1.0" }
  use "lug" { component = "acme.lug" version = "1.0" }

  param "width" #p_width { value = 200mm export = true }
  param "base_power" #p_power { value = 500W export = true }
  param "derived_power" #p_double { value = #p_power.value * 2 }
  param "legacy_span" { value = 120mm }

  variant "Heavy Servo" #v_heavy {
    of = "servo"
    set "power" { value = #p_double.value }
    set "shaft" #v_shaft { value = 20mm }
  }

  component "Frame Lug" #frame {
    of = "lug"
    x = 50mm
    z = 25mm
    set "width" #frame_w { value = #p_width.value - 80mm }
    set "thickness" { value = 16mm }
  }

  // Cross-component references: sibling pose (#frame.x, #frame.z), sibling set (#frame.set.thickness.value),
  // direct set block ID (#frame_w.value), variant set (#v_heavy.set.power.value), and legacy param.<name>.value.
  component "Mirror Lug" #mirror {
    of = "lug"
    x = #frame.x + param.legacy_span.value
    z = #frame.z + 10mm
    set "width" { value = #frame_w.value }
    set "thickness" { value = #frame.set.thickness.value + 4mm }
  }

  component "Drive Servo" #drive {
    of = "servo"
    variant = #v_heavy
    x = #frame.x
    set "shaft" { value = #v_shaft.value + 2mm }
  }
}';

  final ev = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!ev.hasErrors());
  Expect.equal(ev.diagnostics.length, 0);

  // AssemblyParam exposes #id and lookup via paramById.
  final pWidth = ev.param("width");
  Expect.that(pWidth != null && pWidth.id == "p_width" && !pWidth.formula);
  Expect.that(ev.paramById("p_width") == pWidth);
  final pDouble = ev.paramById("p_double");
  Expect.that(pDouble != null && pDouble.name == "derived_power" && pDouble.formula);
  Expect.equal(pDouble?.expression ?? "", "#p_power.value * 2");
  switch pDouble?.value {
    case Number(n, "power"): Expect.that(Math.abs(n - 1000.0) < 1e-6);
    default: throw Exception("Expected derived_power == 1000W");
  }

  // Verify evaluated cross-component poses & inputs.
  final frame = ev.occurrence("frame") ?? throw Exception("Missing frame");
  final mirror = ev.occurrence("mirror") ?? throw Exception("Missing mirror");
  final drive = ev.occurrence("drive") ?? throw Exception("Missing drive");
  Expect.that(Math.abs(mirror.pose.ox - 170.0) < 1e-6); // 50 + 120
  Expect.that(Math.abs(mirror.pose.oz - 35.0) < 1e-6); // 25 + 10
  Expect.that(Math.abs(drive.pose.ox - 50.0) < 1e-6);
  switch frame.resolvedInputs.get("width") {
    case Number(n, "length"): Expect.that(Math.abs(n - 120.0) < 1e-6); // 200 - 80
    default: throw Exception("Expected frame.width == 120mm");
  }
  switch mirror.resolvedInputs.get("width") {
    case Number(n, "length"): Expect.that(Math.abs(n - 120.0) < 1e-6);
    default: throw Exception("Expected mirror.width == 120mm");
  }
  switch mirror.resolvedInputs.get("thickness") {
    case Number(n, "length"): Expect.that(Math.abs(n - 20.0) < 1e-6); // 16 + 4
    default: throw Exception("Expected mirror.thickness == 20mm");
  }
  switch drive.resolvedInputs.get("power") {
    case Number(n, "power"): Expect.that(Math.abs(n - 1000.0) < 1e-6); // inherited #v_heavy -> #p_double -> 1000W
    default: throw Exception("Expected drive.power == 1000W");
  }
  switch drive.resolvedInputs.get("shaft") {
    case Number(n, "length"): Expect.that(Math.abs(n - 22.0) < 1e-6); // 20 + 2
    default: throw Exception("Expected drive.shaft == 22mm");
  }

  // Formula detection on ReferencePath: formula == true, canReset == false, expression preserved.
  final frameWState = ComponentAssembly.inspectParam(ev, "frame", "width").unwrap();
  Expect.that(frameWState.formula && !frameWState.canReset);
  Expect.equal(frameWState.expression ?? "", "#p_width.value - 80mm");
  final mirrorWState = ComponentAssembly.inspectParam(ev, "mirror", "width").unwrap();
  Expect.that(mirrorWState.formula && !mirrorWState.canReset);
  Expect.equal(mirrorWState.expression ?? "", "#frame_w.value");
  final drivePowState = ComponentAssembly.inspectParam(ev, "drive", "power").unwrap();
  Expect.that(drivePowState.formula && !drivePowState.canReset);
  Expect.equal(drivePowState.expression ?? "", "#p_double.value");

  // Formula guards: setInput and setPose refuse to clobber #id.field formulas.
  Expect.that(ComponentAssembly.setInput(source, "frame", "width", Number(150.0, "length")).isErr());
  Expect.that(ComponentAssembly.setInput(source, "frame", "width", null).isErr());
  Expect.that(ComponentAssembly.setInput(source, "mirror", "width", Number(150.0, "length")).isErr());
  Expect.that(ComponentAssembly.setInput(source, "mirror", "thickness", Number(18.0, "length")).isErr());
  Expect.that(ComponentAssembly.setInput(source, "v_heavy", "power", Number(900.0, "power")).isErr());
  Expect.that(ComponentAssembly.setPose(source, "mirror", 10.0, 0.0, 0.0).isErr());

  // applyParams preserves all #id.field formulas intact and propagates new values through the chain.
  final updatedSrc = ComponentAssembly.applyParams(source, [
    "width" => Number(260.0, "length"),
    "base_power" => Number(600.0, "power")
  ]).unwrap();
  Expect.that(updatedSrc.contains("#p_width.value - 80mm"));
  Expect.that(updatedSrc.contains("#p_power.value * 2"));
  Expect.that(updatedSrc.contains("#frame_w.value"));
  final evUpdated = ComponentAssembly.open(updatedSrc, reg).unwrap();
  Expect.that(!evUpdated.hasErrors());
  switch evUpdated.occurrence("frame")?.resolvedInputs?.get("width") {
    case Number(n, "length"): Expect.that(Math.abs(n - 180.0) < 1e-6); // 260 - 80
    default: throw Exception("Expected propagated frame.width == 180mm");
  }
  switch evUpdated.occurrence("mirror")?.resolvedInputs?.get("width") {
    case Number(n, "length"): Expect.that(Math.abs(n - 180.0) < 1e-6);
    default: throw Exception("Expected propagated mirror.width == 180mm");
  }
  switch evUpdated.occurrence("drive")?.resolvedInputs?.get("power") {
    case Number(n, "power"): Expect.that(Math.abs(n - 1200.0) < 1e-6); // 600 * 2
    default: throw Exception("Expected propagated drive.power == 1200W");
  }

  // makeUnique preserves #id.field formulas in forked variants.
  final forkedSrc = ComponentAssembly.makeUnique(source, "drive", "v_drive_only", "Drive Only").unwrap();
  final evForked = ComponentAssembly.open(forkedSrc, reg).unwrap();
  Expect.that(!evForked.hasErrors());
  final forkedPow = ComponentAssembly.inspectParam(evForked, "v_drive_only", "power").unwrap();
  Expect.that(forkedPow.formula && forkedPow.expression == "#p_double.value");
}

@:test function idFieldDanglingRefsAndRemoveComponentProtection():Void {
  final reg = fullRegistry();

  // 1. Dangling #id.field in open() returns a clear error naming the missing block ID.
  final missingIdSrc =
    'assembly "Dangling" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Lug" #c1 { of = "lug" set "width" { value = #no_such_param.value } }
}';
  switch ComponentAssembly.open(missingIdSrc, reg) {
    case Ok(_): throw Exception("Expected open() to reject dangling #no_such_param.value");
    case Err(msg): Expect.that(msg.contains("#no_such_param"), msg);
  }

  // 2. Non-existent field on an existing #id fails cleanly.
  final badFieldSrc =
    'assembly "BadField" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Base" #base { of = "lug" x = 10mm }
  component "Child" #child { of = "lug" x = #base.nonexistent }
}';
  switch ComponentAssembly.open(badFieldSrc, reg) {
    case Ok(_): throw Exception("Expected open() to reject unknown field #base.nonexistent");
    case Err(msg): Expect.that(msg.contains("nonexistent"), msg);
  }

  // 3. Cyclic #id.field reference is detected cleanly.
  final cyclicSrc =
    'assembly "Cycle" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "A" #a { of = "lug" x = #b.x + 10mm }
  component "B" #b { of = "lug" x = #a.x + 10mm }
}';
  switch ComponentAssembly.open(cyclicSrc, reg) {
    case Ok(_): throw Exception("Expected open() to reject cyclic #id.field reference");
    case Err(msg): Expect.that(msg.contains("Cyclic"), msg);
  }

  // 4. removeComponent refuses to delete #base while a surviving sibling references #base.x or child #base_w.value.
  final depPoseSrc =
    'assembly "DepPose" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Base" #base { of = "lug" x = 40mm set "width" #base_w { value = 60mm } }
  component "Follower" #follower { of = "lug" x = #base.x + 20mm }
}';
  switch ComponentAssembly.removeComponent(depPoseSrc, "base", true) {
    case Ok(_): throw Exception("Expected removeComponent to refuse deleting referenced #base");
    case Err(msg): Expect.that(msg.contains("#base"), msg);
  }

  final depChildSetSrc =
    'assembly "DepChildSet" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Base" #base { of = "lug" set "width" #base_w { value = 60mm } }
  component "Follower" #follower { of = "lug" set "width" { value = #base_w.value } }
}';
  switch ComponentAssembly.removeComponent(depChildSetSrc, "base", true) {
    case Ok(_): throw Exception("Expected removeComponent to refuse deleting parent of referenced #base_w");
    case Err(msg): Expect.that(msg.contains("#base_w"), msg);
  }

  // 5. Removing #base succeeds when the ONLY reference to #base.x lives on a pruned mate attached to #base.
  final prunedMateRefSrc =
    'assembly "PrunedMateRef" {
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Base" #base { of = "lug" x = 40mm }
  component "Keep" #keep { of = "lug" x = 0mm }
  mate #m1 { from = "base.base" to = "keep.base" kind = "fixed" offsetX = #base.x }
}';
  final pruned = ComponentAssembly.removeComponent(prunedMateRefSrc, "base", true).unwrap();
  final evPruned = ComponentAssembly.open(pruned, reg).unwrap();
  Expect.that(!evPruned.hasErrors());
  Expect.equal(evPruned.resolved.length, 1);
  Expect.equal(evPruned.mates.length, 0);
}

@:test function idFieldSubAssemblyPropagationAndBlueprintHashStability():Void {
  final reg = fullRegistry();

  // Sub-assembly whose internal set, pose, and derived param all use #id.field expressions.
  final subSource =
    'assembly "IdRef Submodule" {
  length_unit = "mm"
  use "lug" { component = "acme.lug" version = "1.0" }
  use "servo" { component = "acme.servo" version = "1.0" }

  param "width" #p_w { value = 60mm export = true }
  param "power" #p_pow { value = 500W export = true }
  param "offset_x" #p_ox { value = #p_w.value / 2 }

  component "Mount" #mount {
    of = "lug"
    x = 0mm
    set "width" { value = #p_w.value }
  }
  component "Drive" #drive {
    of = "servo"
    x = #p_ox.value
    set "power" { value = #p_pow.value }
  }
  port "shaft" { target = "drive.shaft" }
}';

  ComponentAssembly.registerSubAssembly(reg, "acme.idref-sub", "1.0.0", subSource, "IdRef Submodule").unwrap();

  final parentSource =
    'assembly "Parent Cell" {
  length_unit = "mm"
  use "sub" { component = "acme.idref-sub" version = "1.0.0" }
  param "cell_width" #p_cw { value = 90mm export = true }
  param "cell_power" #p_cp { value = 900W export = true }

  component "Unit A" #u1 {
    of = "sub"
    set "width" { value = #p_cw.value }
    set "power" { value = #p_cp.value }
  }
}';

  final ev = ComponentAssembly.open(parentSource, reg).unwrap();
  Expect.that(!ev.hasErrors());
  final u1 = ev.occurrence("u1") ?? throw Exception("Missing u1");
  final bp = u1.blueprint ?? throw Exception("Missing sub-assembly blueprint");
  switch bp.body {
    case SubAssembly(children):
      Expect.equal(children.length, 2);
      final driveChild = children.find(c -> c.id == "drive") ?? throw Exception("Missing drive child");
      Expect.that(Math.abs(driveChild.pose.ox - 45.0) < 1e-6); // 90 / 2
      switch driveChild.inputs.get("power") {
        case Number(n, "power"): Expect.that(Math.abs(n - 900.0) < 1e-6);
        default: throw Exception("Expected propagated power == 900W");
      }
      final mountChild = children.find(c -> c.id == "mount") ?? throw Exception("Missing mount child");
      switch mountChild.inputs.get("width") {
        case Number(n, "length"): Expect.that(Math.abs(n - 90.0) < 1e-6);
        default: throw Exception("Expected propagated width == 90mm");
      }
    default:
      throw Exception("Expected SubAssembly body");
  }

  // Lockfile capture & verify is clean and deterministic with #id.field sub-assembly formulas.
  final lock1 = ComponentLockfile.capture(ev).unwrap();
  final lock2 = ComponentLockfile.capture(ComponentAssembly.open(parentSource, reg).unwrap()).unwrap();
  Expect.equal(lock1, lock2);
  Expect.that(ComponentLockfile.verify(ev, lock1).unwrap().clean);

  // BlueprintHash deterministically hashes Expression.ReferencePath inside HxonPart sources,
  // ignoring formatting/comments while distinguishing block IDs and member paths.
  final partRefA = 'part "Plate" { param "w" #p_w { value = 80mm } block "B" #b1 { x = #p_w.value y = 10mm z = 5mm } }';
  final partRefAComment =
    '// comment\npart "Plate" {\n  param "w" #p_w { value = 80mm }\n  block "B" #b1 {\n    x = #p_w.value\n    y = 10mm\n    z = 5mm\n  }\n}\n';
  final partRefB =
    'part "Plate" { param "w" #p_width { value = 80mm } block "B" #b1 { x = #p_width.value y = 10mm z = 5mm } }';
  final partRefC = 'part "Plate" { param "w" #p_w { value = 80mm } block "B" #b1 { x = #p_w.other y = 10mm z = 5mm } }';
  final bpA = Blueprint("hash.test", "1.0", Blueprint.hxonBody("d", partRefA, Map()), [], [], []);
  final bpAComment = Blueprint("hash.test", "1.0", Blueprint.hxonBody("d", partRefAComment, Map()), [], [], []);
  final bpB = Blueprint("hash.test", "1.0", Blueprint.hxonBody("d", partRefB, Map()), [], [], []);
  final bpC = Blueprint("hash.test", "1.0", Blueprint.hxonBody("d", partRefC, Map()), [], [], []);
  Expect.that(BlueprintHash.canonical(bpA).contains('RefP("p_w",["value"])'));
  Expect.equal(BlueprintHash.digest(bpA), BlueprintHash.digest(bpAComment));
  Expect.that(BlueprintHash.digest(bpA) != BlueprintHash.digest(bpB));
  Expect.that(BlueprintHash.digest(bpA) != BlueprintHash.digest(bpC));
}

@:test function assemblyBindDefaultsPackageFieldAndEdgeValidation():Void {
  final reg = fullRegistry();
  final source =
    'assembly "Defaults & Package Bind" {
  defaults component { z = 10cm }
  defaults bomItem { unit = "pcs" category = "fastener" }
  defaults mate { align = "face_to_face" }

  use "drv" { package = "acme.servo" version = "1.0" }
  use "lug" { component = "acme.lug" version = "1.0" }

  component "Motor" #m1 { of = "drv" x = 0mm y = 0mm }
  component "Bracket" #b1 { of = "lug" }

  mate "Joint" #j1 {
    from = "m1.shaft"
    to = "b1.base"
    kind = "revolute"
    axis = [0, 3, 4]
    roll = 1.5707963267948966rad
    offset = [1cm, 20mm, 0.03m]
    min = -90deg
    max = 90deg
    value = 0deg
  }

  connection "Power" #c1 {
    kind = "machinekit.shaft"
    from = "m1.shaft"
    to = "m1.shaft"
    length = 1.5m
  }

  bomItem "M5 Bolt" #bm1 {
    partNumber = "ISO4762-M5x16"
    quantity = 4
    forOccurrence = "m1"
  }
}';

  final ev = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!ev.hasErrors());
  Expect.equal(ev.uses.length, 2);
  Expect.equal(ev.useByAlias("drv")?.componentId ?? "", "acme.servo");

  // Default z = 10cm (100mm) applies to authored-pose component #m1.
  final m1 = ev.occurrence("m1") ?? throw Exception("Missing m1");
  Expect.that(Math.abs(m1.pose.oz - 100.0) < 1e-6);

  // Mate inherited align, normalized 3-vector axis, rad->deg roll, and mixed-unit 3-vector offset.
  Expect.equal(ev.mates.length, 1);
  final j1 = ev.mates[0];
  Expect.equal(j1.align, "face_to_face");
  Expect.that(Math.abs(j1.axisY - 0.6) < 1e-6 && Math.abs(j1.axisZ - 0.8) < 1e-6);
  Expect.that(Math.abs(j1.roll - 90.0) < 1e-5);
  Expect.that(Math.abs(j1.offsetX - 10.0) < 1e-6 && Math.abs(j1.offsetY - 20.0) < 1e-6
    && Math.abs(j1.offsetZ - 30.0) < 1e-6);

  // Connection length converted 1.5m -> 1500mm; bomItem inherited unit and category.
  Expect.equal(ev.connections.length, 1);
  Expect.that(Math.abs((ev.connections[0].length ?? 0.0) - 1500.0) < 1e-6);
  Expect.equal(ev.bomItems.length, 1);
  Expect.equal(ev.bomItems[0].unit, "pcs");
  Expect.equal(ev.bomItems[0].category, "fastener");

  // Invalid mate align, axis, offset, and incompatible units produce structured diagnostics.
  final badMate =
    'assembly "Bad Mate" {
  use "drv" { package = "acme.servo" }
  use "lug" { component = "acme.lug" }
  component "M" #m1 { of = "drv" x = 0mm }
  component "B" #b1 { of = "lug" }
  mate "Bad" #j1 {
    from = "m1.shaft"
    to = "b1.base"
    kind = "prismatic"
    align = "sideways"
    axis = [0, 0, 0]
    offset = "nope"
    min = 10deg
  }
}';
  final evBad = ComponentAssembly.open(badMate, reg).unwrap();
  Expect.that(evBad.diagnostics.exists(d -> d.code == "assembly.invalidMateAlign"));
  Expect.that(evBad.diagnostics.exists(d -> d.code == "assembly.invalidMateAxis"));
  Expect.that(evBad.diagnostics.exists(d -> d.code == "assembly.invalidMateOffset"));
  Expect.that(evBad.diagnostics.exists(d -> d.code == "assembly.invalidMateUnits"));

  // Sub-assembly asDescriptor honors `defaults param { export = true }` via Hxon.bindDocument.
  final subDefaults =
    'assembly "Sub Defaults" {
  defaults param { export = true }
  param "span" #p1 { value = 25cm }
  use "lug" { component = "acme.lug" }
  component "L" #l1 { of = "lug" }
}';
  final subDesc = ComponentAssembly.asDescriptor("acme.sub-defaults", "1.0.0", subDefaults, reg).unwrap();
  Expect.equal(subDesc.inputs.length, 1);
  final spanSpec = subDesc.input("span") ?? throw Exception("Missing span");
  Expect.equal(spanSpec.type, "quantity:length");
  switch spanSpec.defaultValue {
    case Number(v, "length"): Expect.that(Math.abs(v - 250.0) < 1e-6);
    default: throw Exception("Expected 25cm == 250mm");
  }
}

@:test function assemblySchemaHasZeroDriftFromStructs():Void {
  final derived = ComponentAssembly.schema();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../assembly.schema.hxon");
  Expect.equal(exported, checkedIn);
  final reparsed = Schema.parse(checkedIn).unwrap();
  Expect.equal(reparsed.root, "assembly");
  Expect.equal(derived.kinds().join(","), reparsed.kinds().join(","));
  for (kind in derived.kinds()) {
    final a = derived.rule(kind);
    final b = reparsed.rule(kind);
    Expect.that(a != null && b != null, kind);
    if (a == null || b == null) continue;
    Expect.equal(a.labels, b.labels);
    Expect.equal(a.children.join(","), b.children.join(","));
    for (name => field in a.fields) {
      final other = b.fields.get(name);
      Expect.that(other != null, '$kind.$name');
      if (other == null) continue;
      Expect.equal(field.type, other.type);
      Expect.equal(field.required, other.required);
      Expect.equal(field.values?.join(",") ?? "", other.values?.join(",") ?? "");
      Expect.equal(field.description ?? "", other.description ?? "");
    }
  }
}

@:test function assemblyStructBindDirectAndSchemaRejections():Void {
  final reg = fullRegistry();
  final sample =
    'assembly "Direct Bind" {
  use "drv" { package = "acme.servo" version = "1.0" }
  param "lift" #p_lift { value = 10cm export = true }
  component "Motor" #c1 {
    of = "drv"
    y = 0.5m
    z = #p_lift.value
    yaw = 90deg
    pitch = 1.5707963267948966rad
  }
  connection "Shaft" #k1 {
    kind = "machinekit.shaft"
    from = "c1.shaft"
    to = "c1.shaft"
    length = 1.25m
  }
  bomItem "Bolt" #b1 { partNumber = "M5" }
  port "out" { target = "c1.shaft" }
}';

  final bound = Hxon.bind<AssemblySchemaInput>(sample, ComponentAssembly.schema(), ComponentAssembly.context(),
    b -> b.kind == "assembly" ? "assembly" : '${b.kind}.${b.start}').unwrap();
  final val = bound.value;
  Expect.equal(val.length_unit, "mm");
  Expect.equal(val.use[0].pkg ?? "", "acme.servo");
  Expect.that(val.param[0].export);
  Expect.that(Math.abs(val.component[0].x.amount - 0.0) < 1e-6);
  Expect.that(Math.abs(val.component[0].y.amount - 500.0) < 1e-6);
  Expect.that(Math.abs(val.component[0].z.amount - 100.0) < 1e-6);
  Expect.that(Math.abs(val.component[0].yaw.amount - 90.0) < 1e-6);
  Expect.that(Math.abs(val.component[0].pitch.amount - 90.0) < 1e-5);
  Expect.that(val.connection[0].length != null
    && Math.abs((val.connection[0].length?.amount ?? 0.0) - 1250.0) < 1e-6);
  Expect.equal(val.bomItem[0].unit, "ea");
  Expect.equal(val.bomItem[0].category, "consumable");
  Expect.equal(val.port[0].target, "c1.shaft");

  // Schema-derived rejections for missing required fields, unknown fields/blocks, invalid choices, and bad types.
  Expect.that(ComponentAssembly.open('assembly "Bad" { component "A" #c1 {} }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { component "A" #c1 { of = "s" set "w" {} } }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { mate "M" { from = "c1.a" } }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { bomItem "B" {} }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { port "P" {} }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { length_unit = "cubits" }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { unknownField = 1 }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { bogusBlock "X" {} }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { component "A" #c1 { of = "s" x = 10deg } }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { component "A" #c1 { of = "s" yaw = 10mm } }', reg).isErr());
  Expect.that(ComponentAssembly.open('assembly "Bad" { bomItem "B" { partNumber = "P1" quantity = "two" } }', reg)
    .isErr());
}

@:test function projectContextRegistersSubAssemblyDependingOnSiblingProject():Void {
  scoped var root = TempDir.create("project-context-sibling").unwrap();

  final projectsDir = Path.of(root.path).join("projects").toString();
  final siblingDir = Path.of(projectsDir).join("robot-arm").toString();
  final siblingPartsDir = Path.of(siblingDir).join("parts").toString();
  final consumerDir = Path.of(projectsDir).join("pick-cell").toString();
  final consumerSubDir = Path.of(consumerDir).join("sub").toString();
  Files.createDirectory(projectsDir).unwrap();
  Files.createDirectory(siblingDir).unwrap();
  Files.createDirectory(siblingPartsDir).unwrap();
  Files.createDirectory(consumerDir).unwrap();
  Files.createDirectory(consumerSubDir).unwrap();

  final partSource =
    'part "Arm Base" #ab01 {
  block "Body" #k1 { x = 100mm y = 100mm z = 20mm }
  port "mount" #pt1 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = 0mm
    y = 0mm
    z = 0mm
  }
}';
  final siblingAsm =
    'assembly "Robot Arm" #arm {
  length_unit = "mm"
  use "base_part" { component = "parts/arm_base" version = "1.0.0" }
  component "Base" #b1 { of = "base_part" x = 0mm y = 0mm z = 0mm }
  port "mount" { target = "b1.mount" }
}';
  final localSubAsm =
    'assembly "Arm Station" #station {
  length_unit = "mm"
  use "arm" { component = "projects.robot-arm" version = "1.0.0" }
  component "Robot" #r1 { of = "arm" x = 0mm y = 0mm z = 0mm }
  port "mount" { target = "r1.mount" }
}';
  final consumerAsm =
    'assembly "Pick Cell" #cell {
  length_unit = "mm"
  use "station" { component = "project.pick-cell.station" version = "1.0.0" }
  component "Station" #st1 { of = "station" x = 0mm y = 0mm z = 0mm }
}';

  final consumerPath = Path.of(consumerDir).join("pick-cell.assembly.hxon").toString();
  Files.writeText(Path.of(siblingPartsDir).join("arm_base.part.hxon").toString(), partSource).unwrap();
  Files.writeText(Path.of(siblingDir).join("robot-arm.assembly.hxon").toString(), siblingAsm).unwrap();
  Files.writeText(Path.of(consumerSubDir).join("station.assembly.hxon").toString(), localSubAsm).unwrap();
  Files.writeText(consumerPath, consumerAsm).unwrap();

  final registry = ComponentRegistry();
  ComponentProjectDiscovery.registerProjectContext(registry, consumerDir, consumerAsm, consumerPath).unwrap();
  Expect.that(registry.has("projects.robot-arm"), "sibling machine registered transitively from local sub-assembly");
  Expect.that(registry.has("project.pick-cell.station"), "local sub-assembly resolved after sibling registration");

  final evaluated = ComponentAssembly.open(consumerAsm, registry).unwrap();
  Expect.that(!evaluated.hasErrors() && evaluated.unresolved.length == 0 && evaluated.resolved.length == 1,
    "consumer assembly evaluates cleanly with 0 unresolved occurrences");
}

@:test function bomQuantitiesAbove2147DoNotOverflow32BitInt():Void {
  final reg = fullRegistry();
  final asm =
    'assembly "Large Qty BOM" #large_bom {
  bomItem "M5 Fastener A" #b1 { partNumber = "DIN912-M5" quantity = 3500.125 unit = "ea" }
  bomItem "M5 Fastener B" #b2 { partNumber = "DIN912-M5" quantity = 2500.25 unit = "ea" }
}';
  final evaluated = ComponentAssembly.open(asm, reg).unwrap();
  final lines = evaluated.billOfMaterials();
  Expect.equal(lines.length, 1);
  Expect.that(Math.abs(lines[0].quantity - 6000.375) < 1e-6,
    'expected 6000.375 without 32-bit int overflow, got ${lines[0].quantity}');
}

@:test function geometricMatesCoaxialAndPlanarTrackParamChanges():Void {
  final reg = ComponentRegistry();
  final baseDesc = ComponentDescriptor({id: "geom.base", label: "Housing Base", version: "1.0", sourceKind: Code}, [
    InputSpec("height", "quantity:length", Number(40.0, "length"), "mm")
  ], [], (inputs, _) -> {
    final h = switch inputs.get("height") {
      case Number(n, _): n;
      default: 40.0;
    };
    Ok(Blueprint("geom.base", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("bore", "cadkit.axis", BlueprintPose.translate(25.0, -10.0, h)),
      BlueprintPort.datum("face", "cadkit.face", BlueprintPose.translate(25.0, -10.0, h))
    ], [], []));
  });
  final bearingDesc = ComponentDescriptor({
    id: "geom.bearing",
    label: "Flanged Bearing",
    version: "1.0",
    sourceKind: Code
  }, [], [], (_, _) -> {
    Ok(Blueprint("geom.bearing", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("shaft", "cadkit.axis", BlueprintPose.identity()),
      BlueprintPort.datum("flange", "cadkit.face", BlueprintPose.identity())
    ], [], []));
  });
  reg.register(baseDesc).unwrap();
  reg.register(bearingDesc).unwrap();

  final src =
    'assembly "Bearing Housing" #bh {
  length_unit = "mm"
  use "base" { component = "geom.base" version = "1.0" }
  use "bearing" { component = "geom.bearing" version = "1.0" }
  param "housing_h" #housing_h { value = 40mm }
  component "Base" #base {
    of = "base"
    grounded = true
    set "height" { value = #housing_h.value }
  }
  component "Bearing" #bearing {
    of = "bearing"
    grounded = false
    x = 120mm
    y = 80mm
    z = 5mm
  }
  mate "Seat" #m_seat {
    from = "base.face"
    to = "bearing.flange"
    kind = "planar"
    align = "face_to_face"
  }
  mate "Bore" #m_bore {
    from = "base.bore"
    to = "bearing.shaft"
    kind = "coaxial"
  }
}';

  final ev1 = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!ev1.hasErrors(), "planar + coaxial assembly has no errors");
  Expect.equal(ev1.diagnostics.length, 0);
  Expect.equal(ev1.freeDofs, 1);
  Expect.equal(ev1.movableOccurrences.length, 1);
  Expect.equal(ev1.movableOccurrences[0], "bearing");
  Expect.that(ev1.constraintDiagnosis != null);
  final p1 = ev1.occurrence("bearing")?.pose ?? throw Exception("Missing bearing pose");
  Expect.that(Math.abs(p1.ox - 25.0) < 1e-3 && Math.abs(p1.oy - (-10.0)) < 1e-3 && Math.abs(p1.oz - 40.0) < 1e-3,
    'bearing seated at (25, -10, 40), got (${p1.ox}, ${p1.oy}, ${p1.oz})');
  Expect.that(Math.abs(p1.zz - (-1.0)) < 1e-4, 'face_to_face flips bearing Z to -1, got ${p1.zz}');

  // Change housing height parameter from 40mm to 75mm -> bearing tracks automatically!
  final updatedSrc = ComponentAssembly.applyParams(src, ["housing_h" => Number(75.0, "length")]).unwrap();
  final ev2 = ComponentAssembly.open(updatedSrc, reg).unwrap();
  Expect.that(!ev2.hasErrors());
  Expect.equal(ev2.diagnostics.length, 0);
  final p2 = ev2.occurrence("bearing")?.pose ?? throw Exception("Missing updated bearing pose");
  Expect.that(Math.abs(p2.ox - 25.0) < 1e-3 && Math.abs(p2.oy - (-10.0)) < 1e-3 && Math.abs(p2.oz - 75.0) < 1e-3,
    'bearing tracks updated height z=75mm, got (${p2.ox}, ${p2.oy}, ${p2.oz})');
  Expect.that(Math.abs(p2.zz - (-1.0)) < 1e-4);
}

@:test function geometricMatesParallelDistanceAndAngleWithUnits():Void {
  final reg = ComponentRegistry();
  final blockDesc = ComponentDescriptor({id: "geom.block", label: "Block", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("geom.block", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("ref", "cadkit.frame", BlueprintPose.identity())
      ], [], []));
    });
  reg.register(blockDesc).unwrap();

  final src =
    'assembly "Geometric Units" #gu {
  length_unit = "mm"
  use "blk" { component = "geom.block" version = "1.0" }
  component "Base" #base { of = "blk" grounded = true }
  component "DistPart" #p_dist { of = "blk" grounded = false }
  component "AngPart" #p_ang { of = "blk" grounded = false }
  component "PerpPart" #p_perp { of = "blk" grounded = false }
  mate #m_dist { from = "base.ref" to = "p_dist.ref" kind = "distance" distance = 25mm }
  mate #m_par { from = "base.ref" to = "p_dist.ref" kind = "parallel" }
  mate #m_ang { from = "base.ref" to = "p_ang.ref" kind = "angle" angle = 45deg }
  mate #m_perp { from = "base.ref" to = "p_perp.ref" kind = "perpendicular" }
}';

  final ev = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!ev.hasErrors(), "parallel + distance + angle + perpendicular has no errors");
  Expect.equal(ev.diagnostics.length, 0);

  final pDist = ev.occurrence("p_dist")?.pose ?? throw Exception("Missing p_dist");
  final dist = Math.sqrt(pDist.ox * pDist.ox + pDist.oy * pDist.oy + pDist.oz * pDist.oz);
  Expect.that(Math.abs(dist - 25.0) < 1e-3, 'distance == 25mm, got $dist');
  Expect.that(Math.abs(Math.abs(pDist.zz) - 1.0) < 1e-4, 'parallel Z axis, got ${pDist.zz}');

  final pAng = ev.occurrence("p_ang")?.pose ?? throw Exception("Missing p_ang");
  final angDeg = Math.acos(Math.min(1.0, Math.max(-1.0, pAng.zz))) * 180.0 / Math.PI;
  Expect.that(Math.abs(angDeg - 45.0) < 1e-3, 'angle == 45deg, got $angDeg');

  final pPerp = ev.occurrence("p_perp")?.pose ?? throw Exception("Missing p_perp");
  Expect.that(Math.abs(pPerp.zz) < 1e-4, 'perpendicular Z dot Z == 0, got ${pPerp.zz}');
}

@:test function closedKinematicLoopsFourBarAndDualRailConverge():Void {
  final reg = ComponentRegistry();
  final barDesc = ComponentDescriptor({id: "loop.bar", label: "Bar", version: "1.0", sourceKind: Code}, [
    InputSpec("length", "quantity:length", Number(50.0, "length"), "mm")
  ], [], (inputs, _) -> {
    final len = switch inputs.get("length") {
      case Number(n, _): n;
      default: 50.0;
    };
    Ok(Blueprint("loop.bar", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("a", "cadkit.pin", BlueprintPose.identity()),
      BlueprintPort.datum("b", "cadkit.pin", BlueprintPose.translate(len, 0.0, 0.0))
    ], [], []));
  });
  reg.register(barDesc).unwrap();

  final fourBarSrc =
    'assembly "Four Bar" #fb {
  length_unit = "mm"
  use "bar" { component = "loop.bar" version = "1.0" }
  component "Ground" #ground {
    of = "bar"
    grounded = true
    set "length" { value = 100mm }
  }
  component "Crank" #crank {
    of = "bar"
    set "length" { value = 40mm }
  }
  component "Coupler" #coupler {
    of = "bar"
    set "length" { value = 90mm }
  }
  component "Rocker" #rocker {
    of = "bar"
    set "length" { value = 60mm }
  }
  mate #j1 { from = "ground.a" to = "crank.a" kind = "revolute" axis = "z" value = 60deg }
  mate #j2 { from = "crank.b" to = "coupler.a" kind = "revolute" axis = "z" }
  mate #j4 { from = "ground.b" to = "rocker.a" kind = "revolute" axis = "z" }
  mate #j3 { from = "coupler.b" to = "rocker.b" kind = "revolute" axis = "z" }
}';

  final ev = ComponentAssembly.open(fourBarSrc, reg).unwrap();
  Expect.that(!ev.hasErrors(), "4-bar closed loop converges without errors");
  Expect.equal(ev.diagnostics.length, 0);
  Expect.equal(ev.freeDofs, 0);

  final couplerP = ev.occurrence("coupler")?.pose ?? throw Exception("Missing coupler");
  final rockerP = ev.occurrence("rocker")?.pose ?? throw Exception("Missing rocker");
  final endC = couplerP.transformPoint(90.0, 0.0, 0.0);
  final endR = rockerP.transformPoint(60.0, 0.0, 0.0);
  final gap = Math.sqrt((endC.x - endR.x) * (endC.x - endR.x) + (endC.y - endR.y) * (endC.y - endR.y)
    + (endC.z - endR.z) * (endC.z - endR.z));
  Expect.that(gap < 1e-3, '4-bar loop closure gap < 1e-3mm (got $gap)');

  // Scrubbing driven crank j1 to 90deg via withJointValues keeps the loop closed!
  final ev90 = ev.withJointValues(["j1" => 90.0], reg).unwrap();
  Expect.that(!ev90.hasErrors());
  final coupler90 = ev90.occurrence("coupler")?.pose ?? throw Exception("Missing coupler at 90deg");
  final rocker90 = ev90.occurrence("rocker")?.pose ?? throw Exception("Missing rocker at 90deg");
  final endC90 = coupler90.transformPoint(90.0, 0.0, 0.0);
  final endR90 = rocker90.transformPoint(60.0, 0.0, 0.0);
  final gap90 = Math.sqrt((endC90.x - endR90.x) * (endC90.x - endR90.x) + (endC90.y - endR90.y) * (endC90.y - endR90.y)
    + (endC90.z - endR90.z) * (endC90.z - endR90.z));
  Expect.that(gap90 < 1e-3, '4-bar loop at 90deg closes within 1e-3mm (got $gap90)');
  Expect.that(Math.abs(endC90.x - endC.x) > 1.0, "4-bar moved cleanly when crank scrubbed from 60deg to 90deg");
}

@:test function conflictingImpliedAndPendingTopologyMateDiagnostics():Void {
  final reg = fullRegistry();
  final plateDesc = ComponentDescriptor({id: "diag.plate", label: "Plate", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("diag.plate", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("face", "cadkit.face", BlueprintPose.identity())
      ], [], []));
    });
  reg.register(plateDesc).unwrap();

  // 1. Conflicting mates emit `assembly.conflictingMate` Error.
  final conflictSrc =
    'assembly "Conflict" #cf {
  use "plate" { component = "diag.plate" version = "1.0" }
  component "Base" #base { of = "plate" grounded = true }
  component "Top" #top { of = "plate" grounded = false }
  mate #m1 { from = "base.face" to = "top.face" kind = "planar" distance = 10mm }
  mate #m2 { from = "base.face" to = "top.face" kind = "planar" distance = 25mm }
}';
  final evConflict = ComponentAssembly.open(conflictSrc, reg).unwrap();
  Expect.that(evConflict.hasErrors(), "conflicting planar mates emit error");
  Expect.that(evConflict.diagnostics.exists(d -> d.code == "assembly.conflictingMate" && d.severity == Error),
    "emits assembly.conflictingMate error");

  // 2. Truly redundant mate emits `assembly.impliedMate` Warning (not Error).
  final impliedSrc =
    'assembly "Implied" #imp {
  use "plate" { component = "diag.plate" version = "1.0" }
  component "Base" #base { of = "plate" grounded = true }
  component "Top" #top { of = "plate" grounded = false }
  mate #m_full { from = "base.face" to = "top.face" kind = "coincident" }
  mate #m_extra { from = "base.face" to = "top.face" kind = "parallel" }
}';
  final evImplied = ComponentAssembly.open(impliedSrc, reg).unwrap();
  Expect.that(!evImplied.hasErrors(), "implied mate is Warning, not Error");
  Expect.that(evImplied.diagnostics.exists(d -> d.code == "assembly.impliedMate" && d.id == "m_extra"
    && d.severity == Warning), "m_extra flagged as assembly.impliedMate warning");

  // 3. Mate referencing a TopologyAnchor port is tracked in `pendingTopologyMates`.
  final topoSrc =
    'assembly "Pending Topo" #pt {
  use "servo" { component = "acme.servo" version = "1.0" }
  use "lug" { component = "acme.lug" version = "1.0" }
  component "Servo" #s1 { of = "servo" grounded = true }
  component "Lug" #l1 { of = "lug" x = 100mm y = 0mm z = 0mm }
  mate #m_topo { from = "s1.flange" to = "l1.base" kind = "planar" }
}';
  final evTopo = ComponentAssembly.open(topoSrc, reg).unwrap();
  Expect.that(!evTopo.hasErrors(), "pending TopologyAnchor mate produces no false errors");
  Expect.equal(evTopo.pendingTopologyMates.length, 1);
  Expect.equal(evTopo.pendingTopologyMates[0], "m_topo");
}

@:test function stage2ResolveWithPortFramesAndPromotedTopologyPorts():Void {
  final reg = ComponentRegistry();
  final housingDesc = ComponentDescriptor({
    id: "topo.housing",
    label: "Housing",
    version: "1.0",
    sourceKind: Code
  }, [], [], (_, _) -> {
    Ok(Blueprint("topo.housing", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
      BlueprintPort.topology("bore_axis", "cadkit.axis", "h_bore", Axis, "cylinder:max_radius"),
      BlueprintPort.topology("seat_face", "cadkit.frame", "h_bore", Face, "aligned:min:+z"),
      BlueprintPort.topology("top_face", "cadkit.frame", "b1", Face, "max:+z")
    ], [], []));
  });
  final bearingDesc = ComponentDescriptor({
    id: "topo.bearing",
    label: "Bearing",
    version: "1.0",
    sourceKind: Code
  }, [], [], (_, _) -> {
    Ok(Blueprint("topo.bearing", "1.0", Blueprint.featuresBody([]), [
      BlueprintPort.datum("outer_axis", "cadkit.axis", BlueprintPose.translate(0.0, 0.0, 3.5)),
      BlueprintPort.datum("bottom_face", "cadkit.frame", BlueprintPose(0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0,
        0.0, 0.0, -1.0))
    ], [], []));
  });
  reg.register(housingDesc).unwrap();
  reg.register(bearingDesc).unwrap();

  final source =
    'assembly "Bearing Seat" #seat_asm {
  length_unit = "mm"
  use "housing" { component = "topo.housing" version = "1.0" }
  use "bearing" { component = "topo.bearing" version = "1.0" }

  component "Housing" #housing {
    of = "housing"
    grounded = true
    x = 10mm
    y = 20mm
    z = 0mm
  }

  component "Bearing" #bearing {
    of = "bearing"
    grounded = false
    x = 200mm
    y = -150mm
    z = 80mm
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

  // Stage 1: TopologyAnchor mates remain pending cleanly.
  final stage1 = ComponentAssembly.open(source, reg).unwrap();
  Expect.that(!stage1.hasErrors(), "Stage 1 open has no errors");
  Expect.equal(stage1.pendingTopologyMates.length, 2);
  Expect.that(stage1.pendingTopologyMates.contains("m_coax"));
  Expect.that(stage1.pendingTopologyMates.contains("m_seat"));

  // Stage 2: Supply resolved local frames (simulating OCCT B-Rep resolution at bore=(15, -5, 23), top=(0, 0, 30)).
  final extraPorts = Map<String, Map<String, BlueprintPose>>();
  final housingPorts = Map<String, BlueprintPose>();
  housingPorts.set("bore_axis", BlueprintPose.translate(15.0, -5.0, 26.5));
  housingPorts.set("seat_face", BlueprintPose.translate(15.0, -5.0, 23.0));
  housingPorts.set("top_face", BlueprintPose.translate(0.0, 0.0, 30.0));
  extraPorts.set("housing", housingPorts);

  final stage2 = stage1.resolveWithPortFrames(extraPorts).unwrap();
  Expect.that(!stage2.hasErrors(), "Stage 2 resolve has no errors");
  Expect.equal(stage2.pendingTopologyMates.length, 0);
  Expect.equal(stage2.freeDofs, 1);
  Expect.equal(stage2.movableOccurrences.length, 1);
  Expect.equal(stage2.movableOccurrences[0], "bearing");

  // Bearing seated at world (10 + 15, 20 - 5, 23) = (25, 15, 23) with +Z aligned up!
  final bp = stage2.occurrence("bearing")?.pose ?? throw Exception("Missing bearing pose");
  Expect.that(Math.abs(bp.ox - 25.0) < 1e-4, 'bearing ox=25 (got ${bp.ox})');
  Expect.that(Math.abs(bp.oy - 15.0) < 1e-4, 'bearing oy=15 (got ${bp.oy})');
  Expect.that(Math.abs(bp.oz - 23.0) < 1e-4, 'bearing oz=23 (got ${bp.oz})');
  Expect.that(Math.abs(bp.zz - 1.0) < 1e-4, 'bearing +Z points up (got ${bp.zz})');

  // Promoted topology port is now resolved to concrete DatumFrame at world (10, 20, 30)!
  Expect.equal(stage2.ports.length, 1);
  final promoted = stage2.ports[0].resolved ?? throw Exception("Missing promoted port");
  switch promoted.anchor {
    case DatumFrame(p):
      Expect.that(Math.abs(p.ox - 10.0) < 1e-4 && Math.abs(p.oy - 20.0) < 1e-4 && Math.abs(p.oz - 30.0) < 1e-4);
    default:
      throw Exception("Expected promoted topology port to resolve to DatumFrame in Stage 2");
  }

  // Stage-2 kinematic mate on a topology port persists resolved frames across withJointValues(...)!
  final kinTopoSrc =
    'assembly "Kin Topo" #kt {
  length_unit = "mm"
  use "housing" { component = "topo.housing" version = "1.0" }
  use "bearing" { component = "topo.bearing" version = "1.0" }
  component "Housing" #housing { of = "housing" x = 0mm y = 0mm z = 0mm }
  component "Bearing" #bearing { of = "bearing" }
  mate "Slide" #j_slide {
    from = "housing.seat_face"
    to = "bearing.outer_axis"
    kind = "prismatic"
    axis = "z"
    min = 0mm
    max = 50mm
    value = 0mm
  }
}';
  final ktStage1 = ComponentAssembly.open(kinTopoSrc, reg).unwrap();
  Expect.equal(ktStage1.pendingTopologyMates.length, 1);
  final ktStage2 = ktStage1.resolveWithPortFrames(extraPorts).unwrap();
  Expect.equal(ktStage2.pendingTopologyMates.length, 0);
  // Rest pose: seat_face (15, -5, 23) matched to outer_axis (0, 0, 3.5) => bearing origin at (15, -5, 19.5)
  final ktRest = ktStage2.occurrence("bearing")?.pose ?? throw Exception("Missing kt rest pose");
  Expect.that(Math.abs(ktRest.ox - 15.0) < 1e-4 && Math.abs(ktRest.oz - 19.5) < 1e-4);

  final ktMoved = ktStage2.withJointValues(["j_slide" => 12.0], reg).unwrap();
  final ktPose = ktMoved.occurrence("bearing")?.pose ?? throw Exception("Missing kt moved pose");
  Expect.that(Math.abs(ktPose.ox - 15.0) < 1e-4 && Math.abs(ktPose.oz - 31.5) < 1e-4);
}

@:test function linearKinematicCouplesDualZGearAndCoreXY():Void {
  final reg = ComponentRegistry();
  final blockDesc = ComponentDescriptor({id: "cpl.block", label: "Block", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("cpl.block", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity()),
        BlueprintPort.datum("mount_a", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, 0.0)),
        BlueprintPort.datum("mount_b", "cadkit.frame", BlueprintPose.translate(100.0, 0.0, 0.0)),
        BlueprintPort.datum("mount_c", "cadkit.frame", BlueprintPose.translate(200.0, 0.0, 0.0)),
        BlueprintPort.datum("mount_d", "cadkit.frame", BlueprintPose.translate(300.0, 0.0, 0.0))
      ], [], []));
    });
  reg.register(blockDesc).unwrap();

  // 1. Dual-Z sync (ratio=1, offset=5mm) + 2:1 inverted gear (ratio=-2) + chained leadscrew (ratio=5/360)
  final dualZAndGearSrc =
    'assembly "Coupled Axes" #cpl_asm {
  length_unit = "mm"
  use "blk" { component = "cpl.block" version = "1.0" }
  component "Frame" #frame { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "Z Left" #z_left { of = "blk" }
  component "Z Right" #z_right { of = "blk" }
  component "Gear A" #gear_a { of = "blk" }
  component "Gear B" #gear_b { of = "blk" }
  component "Lead Nut" #nut { of = "blk" }

  mate "Z Left" #j_z_left {
    from = "frame.mount_a"
    to = "z_left.base"
    kind = "prismatic"
    axis = "z"
    min = 0mm
    max = 100mm
    value = 20mm
  }
  mate "Z Right" #j_z_right {
    from = "frame.mount_b"
    to = "z_right.base"
    kind = "prismatic"
    axis = "z"
    min = 0mm
    max = 100mm
    value = 0mm
  }
  mate "Gear A" #j_gear_a {
    from = "frame.mount_c"
    to = "gear_a.base"
    kind = "revolute"
    axis = "z"
    min = -720deg
    max = 720deg
    value = 90deg
  }
  mate "Gear B" #j_gear_b {
    from = "frame.mount_d"
    to = "gear_b.base"
    kind = "revolute"
    axis = "z"
    min = -720deg
    max = 720deg
    value = 0deg
  }
  mate "Lead Nut" #j_nut {
    from = "frame.mount_a"
    to = "nut.base"
    kind = "prismatic"
    axis = "y"
    min = -50mm
    max = 50mm
    value = 0mm
  }

  couple "Dual Z Sync" #c_z {
    driven = #j_z_right
    driver = #j_z_left
    ratio = 1.0
    offset = 5mm
  }
  couple "2:1 Gear Mesh" #c_gear {
    driven = "j_gear_b"
    driver = "j_gear_a"
    ratio = -2.0
  }
  couple "Chained Leadscrew" #c_screw {
    driven = #j_nut
    driver = #j_gear_b
    ratio = 0.013888888888888888
  }
}';

  final ev = ComponentAssembly.open(dualZAndGearSrc, reg).unwrap();
  Expect.that(!ev.hasErrors(), 'unexpected diagnostics: ${[for (d in ev.diagnostics) d.describe()].join("; ")}');
  Expect.equal(ev.couples.length, 3);
  // Check initial coupled mate values: j_z_right = 20 + 5 = 25, j_gear_b = -2 * 90 = -180, j_nut = -180 * 5/360 = -2.5
  final mZRight = ev.mates.find(m -> m.id == "j_z_right") ?? throw Exception("Missing j_z_right");
  final mGearB = ev.mates.find(m -> m.id == "j_gear_b") ?? throw Exception("Missing j_gear_b");
  final mNut = ev.mates.find(m -> m.id == "j_nut") ?? throw Exception("Missing j_nut");
  Expect.that(Math.abs(mZRight.value - 25.0) < 1e-6);
  Expect.that(Math.abs(mGearB.value - (-180.0)) < 1e-6);
  Expect.that(Math.abs(mNut.value - (-2.5)) < 1e-6);
  Expect.that(Math.abs((ev.occurrence("z_right")?.pose?.oz ?? 0.0) - 25.0) < 1e-6);
  Expect.that(Math.abs((ev.occurrence("nut")?.pose?.oy ?? 0.0) - (-2.5)) < 1e-6);

  // Live joint override on driver automatically updates driven & chained occurrences!
  final moved = ev.withJointValues(["j_z_left" => 40.0, "j_gear_a" => 180.0], reg).unwrap();
  Expect.that(!moved.hasErrors());
  Expect.that(Math.abs((moved.occurrence("z_left")?.pose?.oz ?? 0.0) - 40.0) < 1e-6);
  Expect.that(Math.abs((moved.occurrence("z_right")?.pose?.oz ?? 0.0) - 45.0) < 1e-6);
  Expect.that(Math.abs((moved.occurrence("nut")?.pose?.oy ?? 0.0) - (-5.0)) < 1e-6);

  // Pushing driver so coupled driven joint exceeds max=100mm (98 + 5 = 103 > 100) emits mateValueOutOfRange!
  final overLimit = ev.withJointValues(["j_z_left" => 98.0], reg).unwrap();
  Expect.that(overLimit.hasErrors(), "coupled driven limit violation emits error");
  Expect.that(overLimit.diagnostics.exists(d -> d.code == "assembly.mateValueOutOfRange" && d.id == "j_z_right"),
    "j_z_right flagged as mateValueOutOfRange");

  // 2. Multi-term CoreXY differential coupling: A = X + Y, B = X - Y
  final coreXySrc =
    'assembly "CoreXY Kinematics" #corexy {
  length_unit = "mm"
  use "blk" { component = "cpl.block" version = "1.0" }
  component "Frame" #frame { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "X Axis" #x_axis { of = "blk" }
  component "Y Axis" #y_axis { of = "blk" }
  component "Motor A" #motor_a { of = "blk" }
  component "Motor B" #motor_b { of = "blk" }

  mate "X" #j_x { from = "frame.mount_a" to = "x_axis.base" kind = "prismatic" axis = "x" min = 0mm max = 300mm value = 0mm }
  mate "Y" #j_y { from = "frame.mount_b" to = "y_axis.base" kind = "prismatic" axis = "y" min = 0mm max = 300mm value = 0mm }
  mate "Belt A" #j_a { from = "frame.mount_c" to = "motor_a.base" kind = "prismatic" axis = "x" min = -600mm max = 600mm value = 0mm }
  mate "Belt B" #j_b { from = "frame.mount_d" to = "motor_b.base" kind = "prismatic" axis = "x" min = -600mm max = 600mm value = 0mm }

  couple "CoreXY A" #c_a {
    driven = #j_a
    term { joint = #j_x ratio = 1.0 }
    term { joint = #j_y ratio = 1.0 }
  }
  couple "CoreXY B" #c_b {
    driven = #j_b
    term { joint = #j_x ratio = 1.0 }
    term { joint = #j_y ratio = -1.0 }
  }
}';
  final xyEval = ComponentAssembly.open(coreXySrc, reg).unwrap();
  Expect.that(!xyEval.hasErrors());
  Expect.equal(xyEval.couples.length, 2);
  Expect.equal(xyEval.couples[0].terms.length, 2);
  Expect.equal(xyEval.couples[1].terms.length, 2);

  final xyMoved = xyEval.withJointValues(["j_x" => 30.0, "j_y" => 10.0], reg).unwrap();
  Expect.that(!xyMoved.hasErrors());
  final mA = xyMoved.mates.find(m -> m.id == "j_a") ?? throw Exception("Missing j_a");
  final mB = xyMoved.mates.find(m -> m.id == "j_b") ?? throw Exception("Missing j_b");
  Expect.that(Math.abs(mA.value - 40.0) < 1e-6, 'CoreXY A = 30 + 10 = 40 (got ${mA.value})');
  Expect.that(Math.abs(mB.value - 20.0) < 1e-6, 'CoreXY B = 30 - 10 = 20 (got ${mB.value})');
  // motor_a rest X = 200 + 40 = 240, motor_b rest X = 300 + 20 = 320
  Expect.that(Math.abs((xyMoved.occurrence("motor_a")?.pose?.ox ?? 0.0) - 240.0) < 1e-6);
  Expect.that(Math.abs((xyMoved.occurrence("motor_b")?.pose?.ox ?? 0.0) - 320.0) < 1e-6);
}

@:test function couplingValidationDiagnostics():Void {
  final reg = ComponentRegistry();
  final blockDesc = ComponentDescriptor({id: "cplv.block", label: "Block", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> {
      Ok(Blueprint("cplv.block", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("base", "cadkit.frame", BlueprintPose.identity())
      ], [], []));
    });
  reg.register(blockDesc).unwrap();

  // 1. Unknown mate, non-kinematic mate, duplicate driven, invalid zero ratio
  final badSrc =
    'assembly "Bad Couples" #bad_c {
  use "blk" { component = "cplv.block" version = "1.0" }
  component "A" #a { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "blk" }
  component "C" #c { of = "blk" }
  component "D" #d { of = "blk" }

  mate "Fixed" #m_fix { from = "a.base" to = "b.base" kind = "fixed" }
  mate "J1" #j1 { from = "a.base" to = "c.base" kind = "prismatic" axis = "x" }
  mate "J2" #j2 { from = "a.base" to = "d.base" kind = "prismatic" axis = "x" }

  couple "Unknown Driven" #c_unk { driven = "j_missing" driver = #j1 ratio = 1.0 }
  couple "NonKin Driver" #c_nonkin { driven = #j2 driver = #m_fix ratio = 1.0 }
  couple "Valid J2" #c_ok { driven = #j2 driver = #j1 ratio = 1.0 }
  couple "Dup J2" #c_dup { driven = #j2 driver = #j1 ratio = 2.0 }
  couple "Zero Ratio" #c_zero { driven = #j1 driver = #j2 ratio = 0.0 }
}';
  final badEv = ComponentAssembly.open(badSrc, reg).unwrap();
  Expect.that(badEv.hasErrors());
  Expect.that(badEv.diagnostics.exists(d -> d.code == "assembly.unknownCoupledMate" && d.id == "c_unk"));
  Expect.that(badEv.diagnostics.exists(d -> d.code == "assembly.nonKinematicCoupledMate" && d.id == "c_nonkin"));
  Expect.that(badEv.diagnostics.exists(d -> d.code == "assembly.duplicateCoupledDriver" && d.id == "c_dup"));
  Expect.that(badEv.diagnostics.exists(d -> d.code == "assembly.invalidCoupling" && d.id == "c_zero"));

  // 2. Cyclic coupling graph (2-cycle: j1 <-> j2)
  final cycSrc =
    'assembly "Cyclic Couples" #cyc_c {
  use "blk" { component = "cplv.block" version = "1.0" }
  component "A" #a { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "B" #b { of = "blk" }
  component "C" #c { of = "blk" }
  mate "J1" #j1 { from = "a.base" to = "b.base" kind = "prismatic" axis = "x" }
  mate "J2" #j2 { from = "a.base" to = "c.base" kind = "prismatic" axis = "x" }
  couple "C1" #c1 { driven = #j2 driver = #j1 ratio = 1.0 }
  couple "C2" #c2 { driven = #j1 driver = #j2 ratio = 1.0 }
}';
  final cycEv = ComponentAssembly.open(cycSrc, reg).unwrap();
  Expect.that(cycEv.hasErrors());
  Expect.that(cycEv.diagnostics.exists(d -> d.code == "assembly.cyclicCoupling"));
}

@:test function evaluatedAssemblyInferredJointsAndConstrainedDrag():Void {
  final reg = ComponentRegistry();
  final housingDesc = ComponentDescriptor({id: "m3.housing", label: "Housing", version: "1.0", sourceKind: Code}, [],
    [], (_, _) -> {
      Ok(Blueprint("m3.housing", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("bore", "cadkit.axis", BlueprintPose.translate(25.0, -10.0, 30.0)),
        BlueprintPort.datum("seat", "cadkit.frame", BlueprintPose.translate(25.0, -10.0, 30.0)),
        BlueprintPort.datum("rail_top", "cadkit.frame", BlueprintPose.translate(0.0, 0.0, 15.0)),
        BlueprintPort.datum("rail_side", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 40.0, 15.0, 0.0, 0.0, 90.0))
      ], [], []));
    });
  final bearingDesc = ComponentDescriptor({id: "m3.bearing", label: "Bearing", version: "1.0", sourceKind: Code}, [],
    [], (_, _) -> {
      Ok(Blueprint("m3.bearing", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("shaft", "cadkit.axis", BlueprintPose.identity()),
        BlueprintPort.datum("flange", "cadkit.frame", BlueprintPose.identity())
      ], [], []));
    });
  final carriageDesc = ComponentDescriptor({id: "m3.carriage", label: "Carriage", version: "1.0", sourceKind: Code},
    [], [], (_, _) -> {
      Ok(Blueprint("m3.carriage", "1.0", Blueprint.featuresBody([]), [
        BlueprintPort.datum("bottom", "cadkit.frame", BlueprintPose.identity()),
        BlueprintPort.datum("side", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 0.0, 90.0))
      ], [], []));
    });
  reg.register(housingDesc).unwrap();
  reg.register(bearingDesc).unwrap();
  reg.register(carriageDesc).unwrap();

  final src =
    'assembly "Inferred Bearing And Carriage" #m3_asm {
  length_unit = "mm"
  use "housing" { component = "m3.housing" version = "1.0" }
  use "bearing" { component = "m3.bearing" version = "1.0" }
  use "carriage" { component = "m3.carriage" version = "1.0" }

  component "Housing" #housing { of = "housing" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Bearing" #bearing { of = "bearing" }
  component "Carriage" #carriage { of = "carriage" }

  mate "Bore" #m_bore { from = "housing.bore" to = "bearing.shaft" kind = "coaxial" }
  mate "Seat" #m_seat { from = "housing.seat" to = "bearing.flange" kind = "planar" align = "face_to_face" }
  mate "Rail Top" #m_rtop { from = "housing.rail_top" to = "carriage.bottom" kind = "planar" align = "coincident" }
  mate "Rail Side" #m_rside { from = "housing.rail_side" to = "carriage.side" kind = "planar" align = "coincident" }
}';

  final ev = ComponentAssembly.open(src, reg).unwrap();
  Expect.that(!ev.hasErrors(), 'unexpected diagnostics: ${[for (d in ev.diagnostics) d.describe()].join("; ")}');
  Expect.equal(ev.inferredJoints.length, 2);

  final rev = ev.inferredJoints.find(j -> j.childBody == "bearing")
    ?? throw Exception("Missing inferred revolute joint for bearing");
  Expect.equal(rev.kind, InferredJointKind.Revolute);
  Expect.equal(rev.parentBody, "housing");
  Expect.that(Math.abs(rev.pivot.x - 25.0) < 1e-3 && Math.abs(rev.pivot.y - (-10.0)) < 1e-3
    && Math.abs(rev.pivot.z - 30.0) < 1e-3);
  Expect.that(Math.abs(Math.abs(rev.axis.z) - 1.0) < 1e-4);

  final pris = ev.inferredJoints.find(j -> j.childBody == "carriage")
    ?? throw Exception("Missing inferred prismatic joint for carriage");
  Expect.equal(pris.kind, InferredJointKind.Prismatic);
  Expect.equal(pris.parentBody, "housing");
  Expect.that(Math.abs(Math.abs(pris.axis.x) - 1.0) < 1e-4);

  // Live constrained drag on bearing rim rotates it around (25, -10, 30) with < 1e-3mm drift
  final bPose0 = ev.occurrence("bearing")?.pose ?? throw Exception("Missing bearing");
  final rimPt0 = bPose0.transformPoint(30.0, 0.0, 0.0);
  final bDrag = ev.beginConstrainedDrag("bearing", Vec3(rimPt0.x, rimPt0.y, rimPt0.z)).unwrap();
  final bUpd = bDrag.moveTo(25.0, -10.0 + 30.0, 30.0 + 15.0);
  Expect.that(bUpd.converged);
  Expect.that(bUpd.maxPositionError < 1e-3);
  final bPose1 = bUpd.assembly.occurrence("bearing")?.pose ?? throw Exception("Missing dragged bearing");
  Expect.that(Math.abs(bPose1.ox - 25.0) < 1e-3 && Math.abs(bPose1.oy - (-10.0)) < 1e-3
    && Math.abs(bPose1.oz - 30.0) < 1e-3);
  Expect.that(bPose1.rotationErrorRad(bPose0) > 0.5);

  // Committing dragged bearing persists pose + grounded=false so it stays rotatable on reopen!
  final committedSrc = bDrag.buildCommitSource(src).unwrap();
  final reopened = ComponentAssembly.open(committedSrc, reg).unwrap();
  Expect.that(!reopened.hasErrors());
  Expect.equal(reopened.inferredJoints.length, 2);
  final bReopened = reopened.occurrence("bearing")?.pose ?? throw Exception("Missing reopened bearing");
  Expect.that(bReopened.positionError(bPose1) < 1e-3);
  Expect.that(bReopened.rotationErrorRad(bPose1) < 1e-3);

  // Live constrained drag on carriage slides purely along X with < 1e-3mm plane drift
  final cPose0 = reopened.occurrence("carriage")?.pose ?? throw Exception("Missing carriage");
  final cDrag = reopened.beginConstrainedDrag("carriage", Vec3(cPose0.ox, cPose0.oy, cPose0.oz)).unwrap();
  final cUpd = cDrag.moveTo(cPose0.ox + 55.0, cPose0.oy + 20.0, cPose0.oz - 12.0);
  Expect.that(cUpd.converged);
  Expect.that(cUpd.maxPositionError < 1e-3);
  final cPose1 = cUpd.assembly.occurrence("carriage")?.pose ?? throw Exception("Missing dragged carriage");
  Expect.that(Math.abs(cPose1.ox - (cPose0.ox + 55.0)) < 1e-2);
  Expect.that(Math.abs(cPose1.oy - 40.0) < 1e-3 && Math.abs(cPose1.oz - 15.0) < 1e-3);

  // Grounded housing rejects constrained drag cleanly
  Expect.that(ev.beginConstrainedDrag("housing", Vec3(0.0, 0.0, 0.0)).isErr());
}

@:test function declarativeComponentPatternsAndBom():Void {
  final reg = ComponentRegistry();
  final bolt = ComponentDescriptor({id: "w3.bolt", label: "M6 Bolt", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> Ok(Blueprint("w3.bolt", "1.0", Blueprint.featuresBody([
      BlueprintFeature("shank", "box", [
        "x" => Number(10.0, "length"),
        "y" => Number(10.0, "length"),
        "z" => Number(20.0, "length")
      ])
    ]), [BlueprintPort.datum("head", "cadkit.frame", BlueprintPose.identity())], [
      BlueprintFacet("machinekit.purchasing", [
        "partNumber" => Text("BOLT-M6-20"),
        "quantity" => Number(1.0, ""),
        "unit" => Text("ea")
      ])
    ], [])));
  reg.register(bolt).unwrap();

  // 1. Linear 1D + skip
  final linSrc =
    'assembly "Linear Pattern" #p_lin {
  length_unit = "mm"
  use "bolt" { component = "w3.bolt" version = "1.0" }
  component "Bolt" #b1 { of = "bolt" x = 10mm y = 0mm z = 0mm }
  pattern "Row" #pat_row { kind = "linear" source = "b1" count = 4 spacing = 25mm axis = [1, 0, 0] skip = [2] }
}';
  final linEv = ComponentAssembly.open(linSrc, reg).unwrap();
  Expect.that(!linEv.hasErrors(), 'linear errors: ${[for (d in linEv.diagnostics) d.describe()].join("; ")}');
  Expect.equal(linEv.patterns.length, 1);
  Expect.equal(linEv.resolved.length, 3); // index 0, 1, 3 (2 skipped)
  Expect.equal(linEv.authoredOccurrences().length, 1);
  Expect.equal(linEv.patternInstances("pat_row").length, 2);
  Expect.that(Math.abs((linEv.occurrence("b1#1")?.pose?.ox ?? -999.0) - 35.0) < 1e-4);
  Expect.that(linEv.occurrence("b1#2") == null);
  Expect.that(Math.abs((linEv.occurrence("b1#3")?.pose?.ox ?? -999.0) - 85.0) < 1e-4);
  final linBom = linEv.billOfMaterials();
  Expect.equal(linBom.length, 1);
  Expect.that(Math.abs(linBom[0].quantity - 3.0) < 1e-6);

  // 2. Linear 2D grid + skip
  final gridSrc =
    'assembly "Grid Pattern" #p_grid {
  length_unit = "mm"
  use "bolt" { component = "w3.bolt" version = "1.0" }
  component "Bolt" #b1 { of = "bolt" x = 0mm y = 0mm z = 0mm }
  pattern "Grid" #pat_grid {
    kind = "linear" source = "b1"
    count = 3 spacing = 20mm axis = [1, 0, 0]
    count2 = 2 spacing2 = 30mm axis2 = [0, 1, 0]
    skip = [4]
  }
}';
  final gridEv = ComponentAssembly.open(gridSrc, reg).unwrap();
  Expect.that(!gridEv.hasErrors());
  Expect.equal(gridEv.resolved.length, 5); // 3x2 - 1 skipped
  Expect.that(gridEv.occurrence("b1#4") == null);
  Expect.that(Math.abs((gridEv.occurrence("b1#5")?.pose?.ox ?? -999.0) - 40.0) < 1e-4);
  Expect.that(Math.abs((gridEv.occurrence("b1#5")?.pose?.oy ?? -999.0) - 30.0) < 1e-4);
  Expect.that(Math.abs(gridEv.billOfMaterials()[0].quantity - 5.0) < 1e-6);

  // 3. Circular pattern (full circle rotated vs non-rotated) + explicit angle_step
  final circSrc =
    'assembly "Circular Pattern" #p_circ {
  length_unit = "mm"
  use "bolt" { component = "w3.bolt" version = "1.0" }
  component "Bolt" #b1 { of = "bolt" x = 50mm y = 0mm z = 0mm }
  pattern "Ring" #pat_ring {
    kind = "circular" source = "b1" count = 4 center = [0mm, 0mm, 0mm] axis = [0, 0, 1]
    total_angle = 360deg rotate_instances = true
  }
}';
  final circEv = ComponentAssembly.open(circSrc, reg).unwrap();
  Expect.that(!circEv.hasErrors());
  Expect.equal(circEv.resolved.length, 4);
  final c1Pose = circEv.occurrence("b1#1")?.pose ?? throw Exception("Missing b1#1");
  Expect.that(Math.abs(c1Pose.ox) < 1e-3 && Math.abs(c1Pose.oy - 50.0) < 1e-3);
  Expect.that(Math.abs(c1Pose.xy - 1.0) < 1e-3); // rotated 90 deg around Z

  final circNoRotSrc = circSrc.replace("rotate_instances = true", "rotate_instances = false");
  final circNoRotEv = ComponentAssembly.open(circNoRotSrc, reg).unwrap();
  final nr1 = circNoRotEv.occurrence("b1#1")?.pose ?? throw Exception("Missing non-rotated b1#1");
  Expect.that(Math.abs(nr1.ox) < 1e-3 && Math.abs(nr1.oy - 50.0) < 1e-3);
  Expect.that(Math.abs(nr1.xx - 1.0) < 1e-3 && Math.abs(nr1.xy) < 1e-3); // orientation preserved

  // 4. Mirror pattern
  final mirSrc =
    'assembly "Mirror Pattern" #p_mir {
  length_unit = "mm"
  use "bolt" { component = "w3.bolt" version = "1.0" }
  component "Bolt" #b1 { of = "bolt" x = 40mm y = 10mm z = 5mm }
  pattern "Mir" #pat_mir {
    kind = "mirror" source = "b1" plane_origin = [0mm, 0mm, 0mm] plane_normal = [1, 0, 0]
  }
}';
  final mirEv = ComponentAssembly.open(mirSrc, reg).unwrap();
  Expect.that(!mirEv.hasErrors());
  Expect.equal(mirEv.resolved.length, 2);
  final mPose = mirEv.occurrence("b1#mirror")?.pose ?? throw Exception("Missing b1#mirror");
  Expect.that(Math.abs(mPose.ox - (-40.0)) < 1e-4 && Math.abs(mPose.oy - 10.0) < 1e-4
    && Math.abs(mPose.oz - 5.0) < 1e-4);
  Expect.that(Math.abs(mPose.xx - (-1.0)) < 1e-4 && Math.abs(mPose.yy - 1.0) < 1e-4); // reflected X basis

  // 5. AST addPattern / removePattern round-trip
  final baseSrc =
    'assembly "Edit Pattern" #p_edit {
  length_unit = "mm"
  use "bolt" { component = "w3.bolt" version = "1.0" }
  component "Bolt" #b1 { of = "bolt" x = 0mm y = 0mm z = 0mm }
}';
  final added = ComponentAssembly.addPattern(baseSrc, "linear", "b1", {
    id: "row1",
    count: 3,
    spacingMm: 15.0,
    axis: [0.0, 1.0, 0.0]
  }).unwrap();
  final afterAdd = ComponentAssembly.open(added.source, reg).unwrap();
  Expect.equal(afterAdd.resolved.length, 3);
  final removed = ComponentAssembly.removePattern(added.source, "row1").unwrap();
  final afterRemove = ComponentAssembly.open(removed, reg).unwrap();
  Expect.equal(afterRemove.resolved.length, 1);

  // 6. BlueprintHash backward compatibility: empty patterns matches legacy hash exactly
  final bpEmpty = Blueprint("w3.compat", "1.0", Blueprint.featuresBody([]), [], [], [], []);
  final bpDefault = Blueprint("w3.compat", "1.0", Blueprint.featuresBody([]), [], [], []);
  Expect.equal(BlueprintHash.digest(bpEmpty), BlueprintHash.digest(bpDefault));
  final bpWithPat = Blueprint("w3.compat", "1.0", Blueprint.featuresBody([]), [], [], [], [],
    afterAdd.patterns);
  Expect.that(BlueprintHash.digest(bpWithPat) != BlueprintHash.digest(bpEmpty));
}

@:test function flexibleSubAssembliesIndependentInstances():Void {
  final reg = ComponentRegistry();
  final baseDesc = ComponentDescriptor({id: "w3.base", label: "Base", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> Ok(Blueprint("w3.base", "1.0", Blueprint.featuresBody([
      BlueprintFeature("body", "box", [
        "x" => Number(20.0, "length"),
        "y" => Number(20.0, "length"),
        "z" => Number(20.0, "length")
      ])
    ]), [BlueprintPort.datum("rail", "cadkit.frame", BlueprintPose.identity())], [], [])));
  final jawDesc = ComponentDescriptor({id: "w3.jaw", label: "Jaw", version: "1.0", sourceKind: Code}, [], [],
    (_, _) -> Ok(Blueprint("w3.jaw", "1.0", Blueprint.featuresBody([
      BlueprintFeature("jaw", "box", [
        "x" => Number(10.0, "length"),
        "y" => Number(20.0, "length"),
        "z" => Number(30.0, "length")
      ])
    ]), [BlueprintPort.datum("mount", "cadkit.frame", BlueprintPose.identity())], [], [])));
  reg.register(baseDesc).unwrap();
  reg.register(jawDesc).unwrap();

  final gripperSub =
    'assembly "Linear Gripper" #sub_grip {
  length_unit = "mm"
  use "base" { component = "w3.base" version = "1.0" }
  use "jaw" { component = "w3.jaw" version = "1.0" }
  component "Base" #gbase { of = "base" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Jaw" #gjaw { of = "jaw" }
  mate "Slide" #j_jaw {
    from = "gbase.rail" to = "gjaw.mount" kind = "prismatic" axis = "x" min = 0mm max = 50mm value = 0mm
  }
}';
  ComponentAssembly.registerSubAssembly(reg, "w3.gripper", "1.0", gripperSub, "Gripper").unwrap();

  final parentSrc =
    'assembly "Dual Gripper Cell" #cell {
  length_unit = "mm"
  use "grip" { component = "w3.gripper" version = "1.0" }
  component "Left Gripper" #g1 {
    of = "grip" x = 0mm y = 0mm z = 0mm
    flexible = true
    joint_overrides = { j_jaw = 12mm }
  }
  component "Right Gripper" #g2 {
    of = "grip" x = 200mm y = 0mm z = 0mm
    flexible = true
    joint_overrides = { j_jaw = 38mm }
  }
  component "Rigid Gripper" #g3 {
    of = "grip" x = 400mm y = 0mm z = 0mm
  }
}';
  final ev = ComponentAssembly.open(parentSrc, reg).unwrap();
  Expect.that(!ev.hasErrors(), 'flex errors: ${[for (d in ev.diagnostics) d.describe()].join("; ")}');

  function jawX(occId:String):Float {
    final bp = ev.blueprint(occId) ?? throw Exception('Missing blueprint $occId');
    return switch bp.body {
      case SubAssembly(children):
        final jaw = children.find(c -> c.id == "gjaw") ?? throw Exception('Missing gjaw in $occId');
        jaw.pose.ox;
      default: throw Exception('$occId is not a SubAssembly');
    };
  }
  Expect.that(Math.abs(jawX("g1") - 12.0) < 1e-4);
  Expect.that(Math.abs(jawX("g2") - 38.0) < 1e-4);
  Expect.that(Math.abs(jawX("g3") - 0.0) < 1e-4);
  Expect.that(ev.hash("g1") != ev.hash("g2"));
  Expect.that(ev.hash("g1") != ev.hash("g3"));

  // Rigid blueprint keeps zero assembly.joint facets (preserves legacy hash invariant)
  Expect.equal((ev.blueprint("g3")?.facetsOf("assembly.joint")?.length ?? -1), 0);
  // Flexible blueprints expose assembly.joint facets for UI scrubbing & MuJoCo articulation
  Expect.equal((ev.blueprint("g1")?.facetsOf("assembly.joint")?.length ?? -1), 1);

  // Per-instance live override without changing the other instance
  final scrubbed = ev.withSubAssemblyJointValues("g1", ["j_jaw" => 25.0], reg).unwrap();
  final g1ScrubbedX = switch scrubbed.blueprint("g1")?.body {
    case SubAssembly(children): (children.find(c -> c.id == "gjaw") ?? throw Exception("Missing gjaw")).pose.ox;
    default: -1.0;
  };
  final g2UnchangedX = switch scrubbed.blueprint("g2")?.body {
    case SubAssembly(children): (children.find(c -> c.id == "gjaw") ?? throw Exception("Missing gjaw")).pose.ox;
    default: -1.0;
  };
  Expect.that(Math.abs(g1ScrubbedX - 25.0) < 1e-4);
  Expect.that(Math.abs(g2UnchangedX - 38.0) < 1e-4);

  // AST mutation round-trip
  final updatedSrc = ComponentAssembly.setJointOverrides(parentSrc, "g2", ["j_jaw" => 44.0]).unwrap();
  final reopened = ComponentAssembly.open(updatedSrc, reg).unwrap();
  final g2ReopenedX = switch reopened.blueprint("g2")?.body {
    case SubAssembly(children): (children.find(c -> c.id == "gjaw") ?? throw Exception("Missing gjaw")).pose.ox;
    default: -1.0;
  };
  Expect.that(Math.abs(g2ReopenedX - 44.0) < 1e-4);
}
