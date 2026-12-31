import materia.component.Blueprint.PortAnchor;
import materia.cad.authoring.CadPartFormatProvider;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentLockfile;
import materia.cad.authoring.PurePartComponent;
import std.expression.Units;
import std.expression.Value;
import std.test.Expect;

@:test function purePartDescribeExtractsParamsPortsFacetsAndUpdatesExpressions():Void {
  final source =
    'part "Mounting Bracket" #b1 {
  material = "steel-304"
  param "reach" #p1 { value = 60mm export = true min = 20 max = 200 description = "Center-to-base reach" }
  param "finish" #p2 { value = "anodized" export = true choices = ["raw", "anodized", "zinc"] }
  param "internal_margin" #p3 { value = 10mm }

  block "Body" #k1 { x = param.reach.value y = 40mm z = 12mm }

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
    feature = #k1
    selector = "max:+z"
  }

  facet "materialkit.material" #f1 { value = "steel-304" }
  facet "machinekit.purchasing" #f2 { key = "part_number" text = "BRK-60-304" }
}';

  final desc = PurePartComponent.describe("parts/bracket", source, "1.0.0").unwrap();
  Expect.equal(desc.id, "parts/bracket");
  Expect.equal(desc.label, "Mounting Bracket");
  Expect.equal(desc.sourceKind, ComponentSourceKind.HxonPart);
  Expect.equal(desc.inputs.length, 2);
  Expect.that(desc.input("internal_margin") == null);

  final reachSpec = desc.input("reach");
  Expect.that(reachSpec != null);
  if (reachSpec != null) {
    Expect.equal(reachSpec.type, "quantity:length");
    Expect.equal(reachSpec.unit ?? "", "mm");
    Expect.that(reachSpec.hints.minimum == 20.0 && reachSpec.hints.maximum == 200.0);
  }

  final finishSpec = desc.input("finish");
  Expect.that(finishSpec != null && finishSpec.hints.choices.length == 3);

  // Out-of-range and disallowed choice fail cleanly before blueprint construction.
  Expect.that(desc.build(["reach" => Units.lengthMm(5.0)]).isErr());
  Expect.that(desc.build(["finish" => Text("chrome")]).isErr());

  final bpDefault = desc.build(Map()).unwrap();
  Expect.equal(bpDefault.ports.length, 2);
  Expect.equal(bpDefault.facets.length, 2);
  final basePort = bpDefault.port("base");
  Expect.that(basePort != null);
  if (basePort != null) {
    switch basePort.anchor {
      case DatumFrame(pose):
        Expect.that(pose.isValid());
        Expect.that(Math.abs(pose.ox - (-60.0)) < 1e-6);
        Expect.that(Math.abs(pose.zx - (-1.0)) < 1e-6);
      default:
        Expect.that(false);
    }
  }
  final topPort = bpDefault.port("top_face");
  Expect.that(topPort != null && topPort.anchor.match(TopologyAnchor(_)));
  Expect.that(bpDefault.facet("materialkit.material")?.fields?.get("value").match(Text("steel-304")) == true);
  Expect.that(bpDefault.facet("machinekit.purchasing")?.fields?.get("part_number").match(Text("BRK-60-304")) == true);

  // Overriding reach updates the expression-driven datum port and blueprint hash.
  final bpEdited = desc.build(["reach" => Units.lengthMm(95.0), "finish" => Text("zinc")]).unwrap();
  Expect.that(bpEdited.hash() != bpDefault.hash());
  final editedBase = bpEdited.port("base");
  Expect.that(editedBase != null);
  if (editedBase != null) {
    switch editedBase.anchor {
      case DatumFrame(pose):
        Expect.that(Math.abs(pose.ox - (-95.0)) < 1e-6);
      default:
        Expect.that(false);
    }
  }
}

@:test function purePartDescribeSupportsImportsAndRejectsMalformedInputs():Void {
  final sha = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
  final bearingSource =
    'part "608 Bearing" #brg1 {
  import "Body" #a1 {
    asset = "supplier/608.step"
    sha256 = "$sha"
    format = "step"
  }
  port "bore" #p1 { kind = "cadkit.axis" anchor = "datum" x = 0mm y = 0mm z = 3.5mm }
}';

  final desc = PurePartComponent.describe("supplier/bearing-608", bearingSource, "1.0.0").unwrap();
  Expect.equal(desc.sourceKind, ComponentSourceKind.PinnedAsset);
  final bp = desc.build(Map()).unwrap();
  Expect.that(bp.hxonSource() != null);
  Expect.equal(bp.assets.length, 1);
  Expect.equal(bp.assets[0].asset, "supplier/608.step");
  Expect.equal(bp.assets[0].sha256, sha);
  Expect.equal(bp.assets[0].format, "step");

  // An import whose own faces are edited is no longer the pinned solid.
  for (edit in [
    'delete_face "No bore" #d1 { select = "hole" }',
    'offset_face "Taller" #d1 { select = "top" distance = 2mm }'
  ]) {
    final edited = bearingSource.replace("  port", '  $edit\n  port');
    Expect.equal(PurePartComponent.describe("supplier/bearing-608", edited, "1.0.0").unwrap().sourceKind,
      ComponentSourceKind.HxonPart);
  }

  // Multi-import + post-machined part flows through the unified HxonPart pipeline with all assets pinned!
  final sha2 = "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";
  final machinedSource =
    'part "Machined Casting" #mc1 {
  import "Blank" #blank {
    asset = "castings/housing.step"
    sha256 = "$sha"
    format = "step"
    scale = 1.0
  }
  body "Insert" #b1 {
    import "Bushing" #bush {
      asset = "castings/bushing.brep"
      sha256 = "$sha2"
      format = "brep"
      origin = [10, 0, 0]
      solid = 0
    }
  }
  hole "Bore" #h1 { target = #blank diameter = 12mm through_all = true }
}';
  final machinedDesc = PurePartComponent.describe("parts/machined-casting", machinedSource, "1.0.0").unwrap();
  Expect.equal(machinedDesc.sourceKind, ComponentSourceKind.HxonPart);
  final machinedBp = machinedDesc.build(Map()).unwrap();
  Expect.that(machinedBp.hxonSource() != null);
  Expect.equal(machinedBp.assets.length, 2);
  Expect.equal(machinedBp.assets[0].asset, "castings/housing.step");
  Expect.equal(machinedBp.assets[1].format, "brep");

  // Reject empty ID, empty version, duplicate exported param, and duplicate port.
  Expect.that(PurePartComponent.describe("", bearingSource).isErr());
  Expect.that(PurePartComponent.describe("supplier/bearing-608", bearingSource, " ").isErr());
  final dupParam =
    'part "Bad" {
    param "width" #p1 { value = 10mm export = true }
    param "Width" #p2 { value = 20mm export = true }
  }';
  Expect.that(PurePartComponent.describe("parts/bad", dupParam).isErr());
  final dupPort =
    'part "Bad" {
    port "base" #pt1 { anchor = "datum" }
    port "base" #pt2 { anchor = "datum" }
  }';
  Expect.that(PurePartComponent.describe("parts/bad", dupPort).isErr());
}

@:test function lockfileStaysPinnedAcrossPartFormattingChangesAndDetectsSemanticDrift():Void {
  final partOriginal =
    'part "Mount Plate" #p0 {
  material = "aluminum-6061"
  param "thickness" #p1 { value = 12mm export = true min = 6 max = 40 }
  block "Body" #b1 { x = 100mm y = 80mm z = param.thickness.value }
  port "base" #pt1 { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  facet "machinekit.purchasing" #f1 { key = "partNumber" text = "PLT-12" }
}';

  final partReformatted =
    '// Reformatted by haxeon fmt with extra blank lines and comments
part "Mount Plate" #p0 {
    material = "aluminum-6061"

    param "thickness" #p1 {
        value = 12mm
        export = true
        min = 6
        max = 40
    }


    block "Body" #b1 {
        x = 100mm
        y = 80mm
        z = param.thickness.value
    }

    port "base" #pt1 {
        kind = "cadkit.frame"
        anchor = "datum"
        x = 0mm
        y = 0mm
        z = 0mm
    }

    facet "machinekit.purchasing" #f1 {
        key = "partNumber"
        text = "PLT-12"
    }
}
';

  final assemblySource =
    'assembly "Plate Test" {
  use "plate" { component = "parts/plate" version = "1.0.0" }
  component "Mount" #c1 { of = "plate" }
}';

  final regOriginal = ComponentRegistry(CadPartFormatProvider());
  regOriginal.register(PurePartComponent.describe("parts/plate", partOriginal, "1.0.0").unwrap()).unwrap();
  final evalOriginal = ComponentAssembly.open(assemblySource, regOriginal).unwrap();
  final lockfile = ComponentLockfile.capture(evalOriginal).unwrap();

  // Reformatting / whitespace / blank-line / comment changes preserve the exact blueprintSha256!
  final regReformatted = ComponentRegistry(CadPartFormatProvider());
  regReformatted.register(PurePartComponent.describe("parts/plate", partReformatted, "1.0.0").unwrap()).unwrap();
  final evalReformatted = ComponentAssembly.open(assemblySource, regReformatted).unwrap();
  Expect.equal(evalReformatted.hash("c1") ?? "", evalOriginal.hash("c1") ?? "");
  Expect.that(ComponentLockfile.verify(evalReformatted, lockfile).unwrap().clean);

  // Semantic edits (material, block dimension, param default, port, facet) all trigger BlueprintDrift.
  final semanticVariants = [
    partOriginal.replace("aluminum-6061", "steel-304"),
    partOriginal.replace("x = 100mm", "x = 110mm"),
    partOriginal.replace("value = 12mm", "value = 15mm"),
    partOriginal.replace("z = 0mm", "z = 2mm"),
    partOriginal.replace("PLT-12", "PLT-15")
  ];
  for (variant in semanticVariants) {
    final regDrifted = ComponentRegistry(CadPartFormatProvider());
    regDrifted.register(PurePartComponent.describe("parts/plate", variant, "1.0.0").unwrap()).unwrap();
    final evalDrifted = ComponentAssembly.open(assemblySource, regDrifted).unwrap();
    Expect.that((evalDrifted.hash("c1") ?? "") != (evalOriginal.hash("c1") ?? ""));
    final verifyDrifted = ComponentLockfile.verify(evalDrifted, lockfile).unwrap();
    Expect.that(!verifyDrifted.clean);
    Expect.equal(verifyDrifted.findingsOf(BlueprintDrift).length, 1);
  }
}

@:test function purePartBindDefaultsUnitsRebindAndValidation():Void {
  final source =
    'part "Flange" #f0 {
  defaults param { export = true }
  defaults port { kind = "cadkit.axis" }
  defaults facet { value = "steel-304" }

  param "length" #p1 { value = 10cm }
  param "count" #p2 { number = 4 min = 1 max = 12 }
  param "chamfered" #p3 { value = true }
  param "tag" #p4 {}

  block "Body" #k1 { x = param.length.value y = 0.05m z = 1in }

  import "Disabled" #pa0 {
    asset = "ignored.step"
    sha256 = "deadbeef"
    active = false
  }

  port "inlet" #pt1 {
    x = 0.05m
    y = 1in
    z = 0mm
    axis = [0, 0, 1]
    x_axis = [0, 1, 0]
  }
  port "bolt_axis" #pt2 {
    anchor = "axis"
    feature = #k1
    selector = "hole:1"
  }
  facet "materialkit.material" #fc1 {}
  facet "machinekit.weight" #fc2 { key = "grams" number = 42.5 }
}';

  final desc = PurePartComponent.describe("parts/flange", source, "2.0.0").unwrap();
  Expect.equal(desc.sourceKind, ComponentSourceKind.HxonPart);
  Expect.equal(desc.inputs.length, 4);

  final lengthSpec = desc.input("length") ?? throw Exception("Missing length spec");
  Expect.equal(lengthSpec.type, "quantity:length");
  Expect.equal(lengthSpec.unit ?? "", "mm");
  switch lengthSpec.defaultValue {
    case Number(v, "length"): Expect.that(Math.abs(v - 100.0) < 1e-6);
    default: throw Exception("Expected 10cm == 100mm");
  }

  final countSpec = desc.input("count") ?? throw Exception("Missing count spec");
  Expect.equal(countSpec.type, "Float");
  switch countSpec.defaultValue {
    case Number(v, ""): Expect.that(Math.abs(v - 4.0) < 1e-6);
    default: throw Exception("Expected count == 4");
  }

  final chamferSpec = desc.input("chamfered") ?? throw Exception("Missing chamfered spec");
  Expect.equal(chamferSpec.type, "Bool");
  Expect.that(chamferSpec.defaultValue.match(Boolean(true)));

  final tagSpec = desc.input("tag") ?? throw Exception("Missing tag spec");
  Expect.that(tagSpec.required);
  Expect.that(desc.build(Map()).isErr());

  final bp1 = desc.build(["tag" => Text("A")]).unwrap();
  final inlet = bp1.port("inlet") ?? throw Exception("Missing inlet port");
  Expect.equal(inlet.kind, "cadkit.axis");
  switch inlet.anchor {
    case DatumFrame(pose):
      Expect.that(Math.abs(pose.ox - 50.0) < 1e-6);
      Expect.that(Math.abs(pose.oy - 25.4) < 1e-6);
      Expect.that(Math.abs(pose.xy - 1.0) < 1e-6);
    default:
      throw Exception("Expected datum inlet");
  }
  final boltAxis = bp1.port("bolt_axis") ?? throw Exception("Missing bolt_axis port");
  Expect.equal(boltAxis.kind, "cadkit.axis");
  Expect.that(boltAxis.anchor.match(TopologyAnchor(_)));
  Expect.that(bp1.facet("materialkit.material")?.fields?.get("value").match(Text("steel-304")) == true);
  Expect.that(bp1.facet("machinekit.weight")?.fields?.get("grams").match(Number(42.5, "")) == true);

  // Sequential builds with overrides do not mutate baseBinding state.
  final bpOverride = desc.build(["tag" => Text("A"), "length" => Units.lengthMm(250.0)]).unwrap();
  final bpBack = desc.build(["tag" => Text("A")]).unwrap();
  Expect.that(bpOverride.hash() != bp1.hash());
  Expect.equal(bpBack.hash(), bp1.hash());

  // Reject missing topology selector, parallel x_axis/axis, invalid scale/solid, empty asset/sha256, wrong root.
  Expect.that(PurePartComponent.describe("p/err1",
    'part "Err" { port "f" { anchor = "face" } }').isErr());
  Expect.that(PurePartComponent.describe("p/err2",
    'part "Err" { port "d" { anchor = "datum" axis = [0, 0, 1] x_axis = [0, 0, -2] } }').isErr());
  Expect.that(PurePartComponent.describe("p/err3",
    'part "Err" { import "A" { asset = "a.step" sha256 = "aa" scale = 0 } }').isErr());
  Expect.that(PurePartComponent.describe("p/err3b",
    'part "Err" { import "A" { asset = "a.step" sha256 = "aa" solid = -2 } }').isErr());
  Expect.that(PurePartComponent.describe("p/err4",
    'part "Err" { import "A" { asset = "  " sha256 = "aa" } }').isErr());
  Expect.that(PurePartComponent.describe("p/err5",
    'part "Err" { import "A" { asset = "a.step" sha256 = "  " } }').isErr());
  Expect.that(PurePartComponent.describe("p/err6", 'assembly "NotPart" {}').isErr());
}
