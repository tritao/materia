import materia.cad.authoring.CadPartFormatProvider;
import CadKit;
import materia.cad.Shape;
import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.TopologyAnchorStatus;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.FeatureGraph;
import materia.cad.parametric.FeatureGraphLowerer;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.cad.authoring.PurePartComponent;

/**
 * Multi-body `.part.hxon` parts and master modeling (ROADMAP C-2):
 *  1. A split enclosure whose halves have their own holes, fillets and combined boss: OCCT against Manifold per body.
 *  2. The B-Rep `DocumentHxon` compiler makes the same bodies as the FeatureGraph one, with the same names.
 *  3. `#base` and `#lid` of one master mated through B-Rep ports: the master compiles once and both halves resolve.
 */
class MultiBodyPartSmoke {
  static var assertions:Int = 0;

  static inline final MAX_PARITY_PCT = 0.05;

  /** Outer 80 x 50 x 30, parted at z = 20, with a boss joined to the base and a removable jig kept out of the part. */
  static final ENCLOSURE = '
part "Enclosure" #enc {
  length_unit = "mm"
  param "Bore" #bore { value = 6mm export = true min = 3 max = 10 }
  body "lid" #meta_lid { material = "aluminum-6061" }
  body "jig" #meta_jig { export = false }
  block "Blank" #blank { x = 80mm y = 50mm z = 30mm }
  split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "lid" secondary_body = "base" }
  hole "Lid bore" #lid_bore { diameter = #bore.value x = 25mm body = "lid" }
  fillet "Lid edges" #lid_round { radius = 1.5mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 5 body = "lid" }
  hole "Base bore" #base_bore { diameter = #bore.value x = 25mm body = "base" }
  hole "Base drain" #base_drain { diameter = 9mm x = -20mm body = "base" }
  fillet "Base edges" #base_round { radius = 2mm edge_position = "min" edge_axis = [0, 0, 1] expected_count = 6 body = "base" }
  cylinder "Boss" #boss { radius = 6mm from = -8mm to = 5mm body = "boss" }
  combine "Join boss" #join { operation = "union" target = "base" tools = ["boss"] }
  cylinder "Jig" #jig { radius = 4mm from = 40mm to = 90mm body = "jig" }
  port "lid_axis" #p1 { kind = "cadkit.axis" anchor = "axis" feature = #lid_bore selector = "cylinder" }
  port "base_axis" #p2 { kind = "cadkit.axis" anchor = "axis" feature = #base_bore selector = "cylinder" }
  port "lid_seat" #p3 { anchor = "face" body = "lid" selector = "max:-z" }
  port "base_seat" #p4 { anchor = "face" feature = #base_bore selector = "max:+z" }
  port "origin" #p5 { z = 20mm }
}
';

  static function check(cond:Bool, label:String):Void {
    assertions++;
    if (!cond) throw Exception('MultiBodyPartSmoke failed: $label');
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-4):Void {
    assertions++;
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > tol)
      throw Exception('MultiBodyPartSmoke failed: $label (expected $expected, got $actual, tol $tol)');
  }

  static function withoutLeaks(label:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    body();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(),
      '$label leaked meshes (${before.get_meshCount()} -> ${after.get_meshCount()})');
    check(after.get_operationCount() == before.get_operationCount(),
      '$label leaked operations (${before.get_operationCount()} -> ${after.get_operationCount()})');
  }

  static function lowerAll(source:String):LoweredFeatureGraph
    return FeatureGraphLowerer.tryLowerSource(source, null, null, null, true).unwrap()
      ?? throw Exception("MultiBodyPartSmoke: the part did not lower to a FeatureGraph");

  static function faceNames(shape:Shape):String {
    // The document names a bore after the hole's cutter, the FeatureGraph after the hole.
    final names = [for (name in shape.elementNames(CadKit.ShapeKind.Face)) name.replace("-tool:bore:", ":")];
    names.sort((a, b) -> std.Comparison.compare(a, b));
    return names.join("\n");
  }

  static function everyBodyMatchesManifold():Void {
    final lowered = lowerAll(ENCLOSURE);
    final program = FeatureGraphProgram.fromFeatures(lowered.features, 256, lowered.tagPrefix,
      lowered.outputFeatureId, "enclosure", lowered.importedMeshes, lowered.bodies).unwrap();
    final shapes = FeatureGraph.executeMultiBody(program, "enclosure", ["base_bore"]).unwrap();
    defer shapes.close();
    check(shapes.feature("base_bore") != null, "a requested feature is exported next to the bodies");

    // The same history without fillets, to tell their error from that of the bodies they round.
    final plain = ENCLOSURE.split("\n").filter(line -> !line.contains("fillet ")).join("\n");
    final plainLowered = lowerAll(plain);
    final plainProgram = FeatureGraphProgram.fromFeatures(plainLowered.features, 256, plainLowered.tagPrefix,
      plainLowered.outputFeatureId, "enclosure", plainLowered.importedMeshes, plainLowered.bodies).unwrap();
    final plainShapes = FeatureGraph.executeMultiBody(plainProgram, "enclosure").unwrap();
    defer plainShapes.close();

    final meshes = FeatureGraph.executeMultiBodyMesh(program, 256).unwrap();
    final plainMeshes = FeatureGraph.executeMultiBodyMesh(plainProgram, 256).unwrap();
    for (name in ["base", "lid", "jig"]) {
      final solid = shapes.body(name) ?? throw Exception('MultiBodyPartSmoke: no body $name');
      check(CadKit.shapeValidChecked(solid.borrowHandle()) != 0, '$name is a valid B-Rep');
      check(solid.subshapeCount(CadKit.ShapeKind.Solid) == 1, '$name is one solid');
      final mesh = meshes.get(name) ?? throw Exception('MultiBodyPartSmoke: no mesh of $name');
      check(mesh.watertight, '$name mesh is watertight');
      final parity = Math.abs(solid.volume() - mesh.volume) / solid.volume() * 100.0;

      check(mesh.skippedBrepOps == 0, '$name with fillets skips no operation');
      final plainSolid = plainShapes.body(name) ?? throw Exception('MultiBodyPartSmoke: no plain body $name');
      final plainMesh = plainMeshes.get(name) ?? throw Exception('MultiBodyPartSmoke: no plain mesh of $name');
      check(plainMesh.skippedBrepOps == 0, '$name without fillets skips no operation');
      final plainParity = Math.abs(plainSolid.volume() - plainMesh.volume) / plainSolid.volume() * 100.0;
      println('  [MultiBody] $name: OCCT ${solid.volume()} / Manifold ${mesh.volume} mm3 = ${parity}% '
        + '(skips ${mesh.skippedBrepOps}); without fillets ${plainParity}%');
      check(parity < MAX_PARITY_PCT, '$name parity ${parity}% is over $MAX_PARITY_PCT%');
      check(plainParity < MAX_PARITY_PCT, '$name parity without fillets ${plainParity}% is over $MAX_PARITY_PCT%');
    }
    final base = shapes.body("base") ?? throw Exception("no base");
    final lid = shapes.body("lid") ?? throw Exception("no lid");
    near(base.bounds().get_max().get_z(), 20.0, "base ends at the parting plane", 1e-3);
    near(base.bounds().get_min().get_z(), -8.0, "the boss joined the base", 1e-3);
    near(lid.bounds().get_min().get_z(), 20.0, "lid starts at the parting plane", 1e-3);
    check(faceNames(base).contains("hxon-boss"), "a joined body keeps its face names");
  }

  static function documentMakesTheSameBodies():Void {
    final program = {final lowered = lowerAll(ENCLOSURE);
    FeatureGraphProgram.fromFeatures(lowered.features, 0, lowered.tagPrefix, lowered.outputFeatureId, "enclosure",
      lowered.importedMeshes, lowered.bodies).unwrap();
    };
    final shapes = FeatureGraph.executeMultiBody(program).unwrap();
    defer shapes.close();
    final doc = DocumentHxon.parse(ENCLOSURE).unwrap();
    defer doc.close();
    check(doc.bodies.length == 3, 'the document has 3 bodies (got ${doc.bodies.length})');
    var exported = 0.0;
    for (body in doc.bodies) {
      final solid = body.output.currentShape() ?? throw Exception('MultiBodyPartSmoke: no shape of ${body.name}');
      final other = shapes.body(body.name) ?? throw Exception('MultiBodyPartSmoke: no body ${body.name}');
      near(solid.volume(), other.volume(), '${body.name} volume in both compilers', 1e-3);
      check(faceNames(solid) == faceNames(other), '${body.name} face names in both compilers');
      if (body.metadata.export) exported += solid.volume();
      if (body.name == "lid") check(body.metadata.material == "aluminum-6061", "the lid keeps its material");
    }
    near(doc.result().volume(), exported, "the part is its exported bodies", 1e-3);

    for (bad in [
      'hole "H" #h1 { diameter = 4mm body = "cover" }',
      'combine "C" #c1 { operation = "union" target = "lid" tools = ["cover"] }',
      'split "S" #s1 { origin = [0, 0, 25] body = "lid" secondary_body = "top" }'
    ]) {
      final at = ENCLOSURE.findLast("}") ?? throw "missing closing brace";
      check(DocumentHxon.parse(ENCLOSURE.slice(ENCLOSURE.startIndex(), at) + bad + "\n}").isErr(),
        'the document rejects $bad');
    }
  }

  static function assembly(axis:String, bore:Float =
    6.0):String return '
assembly "Case" {
  length_unit = "mm"
  use "base" { component = "parts/enclosure.part.hxon#base" version = "1.0.0" }
  use "lid" { component = "parts/enclosure.part.hxon#lid" version = "1.0.0" }
  component "Base" #b1 { of = "base" grounded = true x = 100mm y = 10mm set "bore" { value = ${bore}mm } }
  component "Lid" #l1 { of = "lid" grounded = false x = 7mm y = -30mm z = 60mm set "bore" { value = ${bore}mm } }
  mate "Hinge" #m1 { from = "b1.base_axis" to = "l1.$axis" kind = "coaxial" }
  mate "Seat" #m2 { from = "b1.base_seat" to = "l1.lid_seat" kind = "planar" align = "face_to_face" }
}
';

  static function halvesOfOneMasterMate(source:String, label:String):Void {
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(PurePartComponent.describe("parts/enclosure", source).unwrap()).unwrap();
    final cache = CompiledBlueprintCache();
    defer cache.close();

    final stage1 = ComponentAssembly.open(assembly("lid_axis"), reg).unwrap();
    check(!stage1.hasErrors(), '$label: ${[for (d in stage1.diagnostics) d.message].join("; ")}');
    check(stage1.pendingTopologyMates.length == 2, '$label: both mates wait for B-Rep frames');
    {
      final compiled = BlueprintCompiler.compileAssembly(stage1, reg, {cache: cache}).unwrap();
      defer compiled.close();
      check(!compiled.assembly.hasErrors() && compiled.assembly.pendingTopologyMates.length == 0,
        '$label: both mates resolve');
      check(cache.misses == 1 && cache.size() == 1,
        '$label: the master compiled once (${cache.misses} compiles, ${cache.size()} entries)');
      check(cache.hits == 1, '$label: the other half came from the same master (${cache.hits} hits)');

      // The lid seats where it was modeled and can only turn on its bore.
      final lid = compiled.assembly.occurrence("l1")?.pose ?? throw Exception("Missing lid pose");
      check(compiled.assembly.freeDofs == 1, '$label: the lid can only turn (${compiled.assembly.freeDofs} DOF)');
      near(lid.zz, 1.0, '$label lid tilt', 1e-6);
      near(lid.oz, 0.0, '$label lid Z', 1e-3);
      final baseAxis = compiled.port("b1.base_axis") ?? throw Exception("Missing base axis");
      final lidAxis = compiled.port("l1.lid_axis") ?? throw Exception("Missing lid axis");
      near(lidAxis.frame.x, baseAxis.frame.x, '$label axes line up in X', 1e-3);
      near(lidAxis.frame.y, baseAxis.frame.y, '$label axes line up in Y', 1e-3);
      check(compiled.occurrence("b1")?.port("lid_seat") == null, '$label: the base has no port of the lid');
      final halves = (compiled.occurrence("b1")?.part?.volume() ?? 0.0)
        + (compiled.occurrence("l1")?.part?.volume() ?? 0.0);
      near(compiled.part.volume(), halves, '$label assembly volume', 1e-2);
    }
    {
      // Compiling again takes both halves from the cached master.
      final again = BlueprintCompiler.compileAssembly(stage1, reg, {cache: cache}).unwrap();
      defer again.close();
      check(cache.misses == 1, '$label: a second compile does not rebuild the master');
    }
    {
      final wider = ComponentAssembly.open(assembly("lid_axis", 8.0), reg).unwrap();
      final edited = BlueprintCompiler.compileAssembly(wider, reg, {cache: cache}).unwrap();
      defer edited.close();
      check(cache.misses == 2, '$label: one new master for new inputs');
    }

    // The two halves are what the whole part is, and stay the same without a cache.
    final wholeBp = reg.resolve("parts/enclosure").unwrap().build(Map()).unwrap();
    final whole = BlueprintCompiler.compile(wholeBp).unwrap();
    defer whole.close();
    var halves = 0.0;
    for (name in ["base", "lid"]) {
      final bp = PurePartComponent.resolveReference(reg, 'parts/enclosure#$name').unwrap().build(Map()).unwrap();
      final half = BlueprintCompiler.compile(bp).unwrap();
      defer half.close();
      halves += half.part.volume();
      check(half.blueprintHash == bp.hash(), '$label: $name has its own hash');
    }
    near(whole.part.volume(), halves, '$label: the exported bodies are the part', 1e-3);
  }

  static function namedPortsFollowTheirBody():Void {
    // A stored element name of the lid still finds the same face after the part grows.
    final named = ENCLOSURE.replace('body = "lid" selector = "max:-z"', 'body = "lid" selector = "NAME"');
    final name = {final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(PurePartComponent.describe("parts/enclosure", ENCLOSURE).unwrap()).unwrap();
    final bp = PurePartComponent.resolveReference(reg, "parts/enclosure#lid").unwrap().build(Map()).unwrap();
    final lid = BlueprintCompiler.compile(bp).unwrap();
    defer lid.close();
    final shape = lid.part.shape;
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    var found = "";
    final faces = shape.faces();
    for (i in 0...names.length) {
      final face = faces.at(i);
      defer face.close();
      if (face.surfaceKind() == CadKit.SurfaceKind.Plane && face.normal().get_z() < -0.99) found = names[i];
    }
    check(found != "", "the parting face of the lid has a name");
    found;
    };
    final reg = ComponentRegistry(CadPartFormatProvider());
    final grown = named.replace("NAME", name).replace("x = 80mm", "x = 95mm");
    reg.register(PurePartComponent.describe("parts/enclosure", grown).unwrap()).unwrap();
    final bp = PurePartComponent.resolveReference(reg, "parts/enclosure#lid").unwrap().build(Map()).unwrap();
    final lid = BlueprintCompiler.compile(bp).unwrap();
    defer lid.close();
    final seat = lid.port("lid_seat") ?? throw Exception("Missing lid seat");
    check(seat.resolution?.match(ResolvedExact) == true, "the lid seat resolves by its exact name");
    near(seat.frame.z, 20.0, "the lid seat is at the parting plane", 1e-3);
  }

  public static function run():Void {
    assertions = 0;
    withoutLeaks("body parity", everyBodyMatchesManifold);
    withoutLeaks("document bodies", documentMakesTheSameBodies);
    withoutLeaks("master modeling", () -> halvesOfOneMasterMate(ENCLOSURE, "FeatureGraph master"));
    // An arc sketch keeps the part from lowering, so its bodies come from the B-Rep document.
    final arcs = ENCLOSURE.replace('  cylinder "Jig" #jig { radius = 4mm from = 40mm to = 90mm body = "jig" }',
      '
  constrained "Round" #round {
    plane = "XY"
    point #pc { x = 0mm y = 0mm }
    circle #pr { center = "pc" radius = 4mm }
    fixed #pf { point = "pc" }
    radius "Rim" #pd { entity = "pr" length = 4mm }
  }
  extrude "Jig" #jig { source = #round amount = 60mm body = "jig" }');
    withoutLeaks("document master",
      () -> halvesOfOneMasterMate(arcs, "Document master"));
    withoutLeaks("named ports", namedPortsFollowTheirBody);
    println('MultiBodyPartSmoke passed ($assertions assertions)');
  }
}
