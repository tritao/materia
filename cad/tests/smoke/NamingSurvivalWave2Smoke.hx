import CadKit;
import materia.cad.ElementNames;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ResolvedPort;
import materia.cad.parametric.BlueprintCompiler.TopologyAnchorStatus;
import materia.component.Blueprint;
import materia.component.Blueprint.TopologyKind;
import materia.component.Blueprint.TopologySelector;
import materia.cad.parametric.PartComponent;

/**
 * Persistent names across the ADR-006 stack (plans/TOPOLOGICAL_NAMING.md, N3 and TN-D9):
 *  1. names stay bounded through many overlapping cuts;
 *  2. a `.part.hxon` compiled by the FeatureGraph batch has strong names that survive dimension edits;
 *  3. a `TopologyAnchor` captured on a face and a bore survives upstream edits, and a true tie is `Ambiguous`.
 */
class NamingSurvivalWave2Smoke {
  static inline final BRACKET:String =
    'part "Bracket" #p1 {
  length_unit = "mm"
  block "Plate" #b1 { x = 60mm y = 40mm z = 12mm align = ["min", "centre", "min"] }
  hole "Bore" #h1 { target = #b1 mode = "through-all" x = -10mm y = 0mm diameter = 10mm }
}';

  /** The bracket's plate with a centred slot along X through its top. */
  static inline final SLOTTED:String =
    'part "Slotted" #p1 {
  length_unit = "mm"
  output = "c1"
  block "Plate" #b1 { x = 60mm y = 40mm z = 12mm align = ["min", "centre", "min"] }
  sketch "Slot" #s1 { profile = "rectangle" width = 200mm height = 6mm plane = "XY" z = 8mm }
  extrude "Slot tool" #e1 { source = #s1 amount = 10mm }
  boolean "Slotted" #c1 { operation = "cut" first = #b1 second = #e1 }
}';

  static inline final LUG:String =
    'part "Lug" #p1 {
  output = "b1"
  constrained "Outline" #a1 {
    point #10 { x = 0mm y = -20mm }
    point #11 { x = -56mm y = -20mm }
    point #12 { x = -56mm y = 20mm }
    point #13 { x = 0mm y = 20mm }
    line #21 { start = "10" end = "11" }
    line #22 { start = "11" end = "12" }
    line #23 { start = "12" end = "13" }
    line #24 { start = "13" end = "10" }
    fixed #31 { point = "10" }
    fixed #32 { point = "13" }
    horizontal #34 { line = "21" }
    horizontal #35 { line = "23" }
    vertical #36 { line = "22" }
    distance "Reach" #41 { start = "10" end = "11" length = 60mm }
  }
  extrude "Body" #b1 { source = "a1" amount = 12mm }
}';

  public static function run():Void {
    noLeaks("bounded stems", testBoundedStems);
    noLeaks("feature graph names", testFeatureGraphNames);
    noLeaks("anchor survival", testAnchorSurvival);
    noLeaks("anchor ambiguity", testAnchorAmbiguity);
    noLeaks("anchor statuses", testAnchorStatuses);
    noLeaks("bolt circle capture", testBoltCircleCapture);
    noLeaks("solved sketch capture", testSolvedSketchCapture);
  }

  // 1. Bounded stems (N3)

  static function testBoundedStems():Void {
    final parts = [namedBox(200, 200, 40, "f0")];
    defer {
      for (part in parts) part.close();
    }
    var early = 0.0;
    for (step in 1...19) {
      final part = parts[step - 1];
      final tool = cutter(step);
      defer tool.close();
      final cut = part.cut(tool);
      defer cut.close();
      parts.push(cut.stamped('f$step', [part, tool]));
      final mean = checkBounded(parts[step], step);
      if (step == 9) early = mean;
      if (step == 18) check(mean <= early * 1.35, 'mean name length grew from $early to $mean over nine more cuts');
    }
  }

  /** Slots along X, slots along Y and drills, each crossing the ones before it. */
  static function cutter(step:Int):Shape {
    final at = 10.0 * step;
    final tool = switch step % 3 {
      case 0: Shape.box(220, 4, 20);
      case 1: Shape.box(4, 220, 20);
      default: Shape.cylinder(5, 60);
    };
    defer tool.close();
    final delta = switch step % 3 {
      case 0: Geometry.vec3(-10, at, 25);
      case 1: Geometry.vec3(at, -10, 25);
      default: Geometry.vec3(at, at, -10);
    };
    final placed = tool.translate(delta);
    defer placed.close();
    return placed.stamped('t$step', []);
  }

  /** Every face and edge name nests at most one clause and faces are unique; returns the mean face name length. */
  static function checkBounded(part:Shape, step:Int):Float {
    for (kind in [CadKit.ShapeKind.Face, CadKit.ShapeKind.Edge]) {
      for (name in part.elementNames(kind)) check(clauseDepth(name) <= 1, 'cut $step nests clauses: $name');
    }
    final seen = Map<String, Bool>();
    var total = 0;
    final faces = part.elementNames(CadKit.ShapeKind.Face);
    for (name in faces) {
      check(!seen.exists(name), 'cut $step repeats $name');
      seen.set(name, true);
      final len = name.codePointCount();
      total += len;
      check(len <= 400, 'cut $step made a $len character name');
    }
    return total / faces.length;
  }

  static function clauseDepth(name:String):Int {
    var depth = 0;
    var deepest = 0;
    for (cp in name.codePoints()) {
      if (cp == '{'.code) depth++;
      if (cp == '}'.code) depth--;
      if (depth > deepest) deepest = depth;
    }
    return deepest;
  }

  // 2. FeatureGraph batch naming

  static function testFeatureGraphNames():Void {
    final small = compile(mirroredBracket(30, 10));
    defer small.close();
    final large = compile(mirroredBracket(45, 16));
    defer large.close();
    check(small.document == null && large.document == null, "the bracket compiles through the FeatureGraph batch");
    for (kind in [CadKit.ShapeKind.Face, CadKit.ShapeKind.Edge]) {
      final names = sorted(small.part.shape.elementNames(kind));
      for (name in names) {
        check(ElementNames.isStrong(name), 'weak batch name "$name"');
        check([for (other in names) if (other == name) other].length == 1, 'repeated batch name "$name"');
      }
      final widened = sorted(large.part.shape.elementNames(kind));
      check(names.join("\n") == widened.join("\n"),
        'names change with the dimensions:\n${names.join("\n")}\n--\n${widened.join("\n")}');
    }
    final faces = small.part.shape.elementNames(CadKit.ShapeKind.Face);
    for (tag in ["hxon-b1", "hxon-h1-tool", "hxon-f1", "hxon-m1"])
      check(faces.find(n -> n.contains('$tag:')) != null, 'no face is named by $tag: ${faces.join(" ; ")}');
  }

  static function mirroredBracket(width:Float, thickness:Float):String {
    return 'part "Mirrored" #p1 {
  length_unit = "mm"
  block "Half" #b1 { x = ${width}mm y = 24mm z = ${thickness}mm align = ["min", "centre", "min"] }
  hole "Bore" #h1 { target = #b1 mode = "through-all" x = 0mm y = 0mm diameter = 8mm }
  fillet "Round" #f1 { source = #h1 radius = 1mm edge_position = "max" edge_axis = [0, 0, 1] }
  mirror "Whole" #m1 { source = #f1 plane = "YZ" offset = 0mm merge = true }
}';
  }

  // 3. TopologyAnchor survival

  static function testAnchorSurvival():Void {
    final original = compile(BRACKET);
    defer original.close();
    check(original.document == null, "BRACKET compiles through FeatureGraph");
    // The +X end face and the bore wall, as an editor picks them.
    final ported = withPorts(original, "hxon-b1:box.+x", "hxon-h1-tool:bore:");
    final before = compile(ported);
    defer before.close();
    check(before.document == null, "ported BRACKET compiles through FeatureGraph");
    near(port(before, "end").frame.x, 60, "the end port starts on the +X face");
    near(port(before, "bore").frame.x, 20, "the bore port starts on the bore");
    checkExact(before, "as captured");

    final resized = ported.replace("x = 60mm y = 40mm z = 12mm", "x = 85mm y = 52mm z = 18mm")
      .replace("x = -10mm y = 0mm diameter", "x = -9.5mm y = 6mm diameter");
    final edited = compile(resized);
    defer edited.close();
    check(edited.document == null, "resized BRACKET compiles through FeatureGraph");
    checkMoved(edited, "after width, depth, thickness and hole position edits");

    // A fillet between the plate and the hole renumbers every face; only the names still find them.
    final filleted = resized.replace("target = #b1", "target = #f9")
      .replace('  hole "Bore"',
      '  fillet "Upstream" #f9 { source = #b1 radius = 3mm edge_parallel = [0, 0, 1] expected_count = 4 }\n  hole "Bore"');
    check(filleted.contains("target = #f9"), "the fillet is inserted upstream");
    final rounded = compile(filleted);
    defer rounded.close();
    check(rounded.document == null, "BRACKET with upstream fillet compiles through FeatureGraph");
    check(faceCount(rounded) == faceCount(edited) + 4, "the upstream fillet adds four faces");
    checkMoved(rounded, "after an upstream fillet");
  }

  static function checkMoved(compiled:CompiledBlueprint, when:String):Void {
    checkExact(compiled, when);
    final end = port(compiled, "end");
    near(end.frame.x, 85, 'the end port follows the +X face $when');
    near(end.pose.zx, 1, 'the end port still faces +X $when');
    final bore = port(compiled, "bore");
    near(bore.frame.x, 33, 'the bore port follows the bore in X $when');
    near(bore.frame.y, 6, 'the bore port follows the bore in Y $when');
    near(Math.abs(bore.pose.zz), 1, 'the bore port keeps the bore axis $when');
  }

  static function checkExact(compiled:CompiledBlueprint, when:String):Void {
    for (name in ["end", "bore"]) {
      final status = port(compiled, name).resolution;
      check(status == TopologyAnchorStatus.ResolvedExact, 'port $name resolves by its exact name $when (got $status)');
    }
  }

  /** `BRACKET` with ports captured on the face and the bore whose names start with `face` and `bore`. */
  static function withPorts(original:CompiledBlueprint, face:String, bore:String):String {
    final end = capture(original, BRACKET, Face, faceIndex(original.part.shape, n -> n.startsWith(face)));
    final axis = capture(original, BRACKET, Axis, faceIndex(original.part.shape, n -> n.startsWith(bore)));
    check(end.startsWith("name:hxon-b1:box.+x;") && end.contains(";surface=plane;") && end.contains(";dx=1.0;"),
      'the face port stores its name and hints: $end');
    check(axis.startsWith("name:hxon-h1-tool:bore:") && axis.contains(";surface=cylinder;"),
      'the bore port stores its name and hints: $axis');
    return addPort(addPort(BRACKET, "end", "face", end), "bore", "axis", axis);
  }

  static function testAnchorAmbiguity():Void {
    final original = compile(BRACKET);
    defer original.close();
    final top = capture(original, BRACKET, Face, faceIndex(original.part.shape, n -> n == "hxon-b1:box.+z"));
    // A centred slot across the whole plate leaves two equal halves of the top.
    final halved = compile(SLOTTED);
    defer halved.close();
    final shape = halved.part.shape;

    final resolved = BlueprintCompiler.resolveTopologyAnchor(shape, TopologySelector("", Face, top));
    check(resolved.frame == null, "a bisected face is not guessed");
    final labels = switch resolved.status {
      case Ambiguous(candidates): candidates;
      default: throw 'a bisected face is Ambiguous, got ${resolved.status}';
    };
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    final expected = [
      for (name in names) if (name.startsWith("hxon-b1:box.+z")) ElementNames.label(name)
    ];
    check(expected.length == 2 && sorted(labels).join("|") == sorted(expected).join("|"),
      'candidates are the two halves in words: ${labels.join(" | ")}');
    for (label in labels) check(resolved.problem.contains(label), 'the diagnostic lists "$label": ${resolved.problem}');

    // The part itself reports the same choice instead of compiling with a wrong frame.
    final blueprint = blueprintOf(addPort(SLOTTED, "top", "face", top));
    switch BlueprintCompiler.compile(blueprint) {
      case Ok(compiled):
        compiled.close();
        throw "NamingSurvivalWave2Smoke failed: a part with an ambiguous port compiled";
      case Err(problem):
        for (label in labels) check(problem.contains(label), 'the compile error lists "$label": $problem');
    }
  }

  static function testAnchorStatuses():Void {
    final original = compile(BRACKET);
    defer original.close();
    final shape = original.part.shape;
    final end = capture(original, BRACKET, Face, faceIndex(shape, n -> n == "hxon-b1:box.+x"));

    check(statusOf(shape, Face, "hxon-b1:box.+x") == ResolvedExact, "a bare name resolves");
    check(statusOf(shape, Face, "name:hxon-b1:box.+x") == ResolvedExact, "a prefixed name resolves");
    check(statusOf(shape, Face, "name:hxon-b1:box.+x{hxon-c1:box.-z}") == ResolvedRelative,
      "a piece whose split is gone resolves to the whole face");
    check(statusOf(shape, Face, "name:hxon-b1:box") == Missing, "part of a name is not a name");
    check(statusOf(shape, Face, "name:hxon-b9:box.+x") == Missing, "a name that never was is missing");
    check(statusOf(shape, Axis, "name:hxon-b1:box.+x") == Missing, "a flat face has no axis");
    for (selector in ["max:+x", "plane:+x", "right", 'index:${faceIndex(shape, n -> n == "hxon-b1:box.+x")}'])
      check(statusOf(shape, Face, selector) == ResolvedGeometric, '$selector stays geometric');
    check(statusOf(shape, Axis, "cylinder:min_radius") == ResolvedGeometric, "an axial selector stays geometric");

    // A name from other naming rules is not trusted, but the same geometry is (TN-D13).
    final scheme = ';naming=${Shape.namingScheme()}';
    check(end.contains(scheme), 'the selector states its naming rules: $end');
    check(statusOf(shape, Face, end.replace(scheme, ";naming=1")) == ResolvedGeometric,
      "old rules fall back to geometry");

    // b's top merged into a's.
    final a = namedBox(10, 20, 30, "a");
    defer a.close();
    final b = namedBox(10, 20, 30, "b");
    defer b.close();
    final merged = a.fuse(b);
    defer merged.close();
    check(statusOf(merged, Face, "a:box.+z") == ResolvedExact, "the kept name is exact");
    check(statusOf(merged, Face, "b:box.+z") == ResolvedAlias, "the absorbed name is an alias");
  }

  /** A bolt circle's bores are told apart by their place on the circle, not by a feature number an edit shifts. */
  static function testBoltCircleCapture():Void {
    final source = BRACKET.replace("x = -10mm y = 0mm diameter = 10mm",
      "x = 0mm y = 0mm diameter = 4mm bolt_circle_diameter = 20mm count = 4");
    final original = compile(source);
    defer original.close();
    final shape = original.part.shape;
    var ported = source;
    final expected = Map<String, Float>();
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      final origin = face.faceAxis().get_origin();
      final name = 'bore$index';
      expected.set(name, origin.get_x() * 1000.0 + origin.get_y());
      ported = addPort(ported, name, "axis", capture(original, source, Axis, index));
    }
    check([for (_ in expected.keys()) 1].length == 4 && !ported.contains("index:"), 'four bores have names:\n$ported');
    final edited = compile(ported.replace("target = #b1", "target = #f9")
      .replace('  hole "Bore"',
      '  fillet "Upstream" #f9 { source = #b1 radius = 3mm edge_parallel = [0, 0, 1] expected_count = 4 }\n  hole "Bore"'));
    defer edited.close();
    check(edited.document == null, "bolt circle with upstream fillet compiles through FeatureGraph");
    for (name => at in expected) {
      final bore = port(edited, name);
      check(bore.resolution == TopologyAnchorStatus.ResolvedExact, '$name resolves by name (got ${bore.resolution})');
      near(bore.frame.x * 1000.0 + bore.frame.y, at, '$name is the same bore');
    }
  }

  /** A solved sketch stays on the unified FeatureGraph engine and keeps strong persistent wall names across edits. */
  static function testSolvedSketchCapture():Void {
    final original = compile(LUG);
    defer original.close();
    check(original.document == null, "LUG compiles through FeatureGraph");
    final wall = findFace(original.part.shape, 0, -1);
    final selector = capture(original, LUG, Face, wall);
    check(selector.startsWith("name:") && selector.contains("hxon-b1:side(hxon-a1:e."),
      'the wall is named by the sketch line it was extruded from: $selector');

    final ported = addPort(LUG, "wall", "face", selector);
    final edited = compile(ported.replace("length = 60mm", "length = 75mm").replace("amount = 12mm", "amount = 20mm"));
    defer edited.close();
    check(edited.document == null, "edited LUG compiles through FeatureGraph");
    final moved = port(edited, "wall");
    check(moved.resolution == TopologyAnchorStatus.ResolvedExact,
      'the wall resolves by name (got ${moved.resolution})');
    near(moved.pose.zy, -1, "the wall still faces -Y");
    near(moved.frame.x, -37.5, "the wall is centred on the longer line");

    final indexed = BlueprintCompiler.captureTopologySelector(blueprintOf(LUG), original.part.shape, Face, wall, true);
    check(indexed == 'index:$wall', 'ports by index keep the part on its path: $indexed');
  }

  // Helpers

  static function namedBox(x:Float, y:Float, z:Float, tag:String):Shape {
    final box = Shape.box(x, y, z);
    defer box.close();
    return box.stamped(tag, []);
  }

  static function blueprintOf(source:String):Blueprint {
    final descriptor = switch PartComponent.describe("parts/survival", source) {
      case Ok(d): d;
      case Err(problem): throw 'NamingSurvivalWave2Smoke failed: $problem\n$source';
    };
    return switch descriptor.build(Map()) {
      case Ok(blueprint): blueprint;
      case Err(problem): throw 'NamingSurvivalWave2Smoke failed: $problem\n$source';
    };
  }

  static function compile(source:String):CompiledBlueprint {
    return switch BlueprintCompiler.compile(blueprintOf(source)) {
      case Ok(compiled): compiled;
      case Err(problem): throw 'NamingSurvivalWave2Smoke failed: $problem\n$source';
    };
  }

  static function capture(compiled:CompiledBlueprint, source:String, kind:TopologyKind, index:Int):String
    return BlueprintCompiler.captureTopologySelector(blueprintOf(source), compiled.part.shape, kind, index, false);

  static function statusOf(shape:Shape, kind:TopologyKind, selector:String):TopologyAnchorStatus
    return BlueprintCompiler.resolveTopologyAnchor(shape, TopologySelector("", kind, selector)).status;

  static function addPort(source:String, name:String, anchor:String, selector:String):String {
    final end = source.findLast("}") ?? throw "missing closing brace";
    return source.slice(source.startIndex(), end)
      + '  port "$name" { kind = "cadkit.frame" anchor = "$anchor" selector = "$selector" }\n}';
  }

  static function port(compiled:CompiledBlueprint, name:String):ResolvedPort
    return compiled.port(name) ?? throw 'NamingSurvivalWave2Smoke failed: no port $name';

  static function faceCount(compiled:CompiledBlueprint):Int
    return compiled.part.shape.subshapeCount(CadKit.ShapeKind.Face);

  static function faceIndex(shape:Shape, wanted:(String) -> Bool):Int {
    final names = shape.elementNames(CadKit.ShapeKind.Face);
    for (index in 0...names.length) {
      if (wanted(names[index])) return index;
    }
    throw 'NamingSurvivalWave2Smoke failed: no such face among ${names.join(" ; ")}';
  }

  /** The planar face whose outward normal is (`x`, `y`, 0). */
  static function findFace(shape:Shape, x:Float, y:Float):Int {
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final normal = face.faceNormal();
      if (normal.get_x() * x + normal.get_y() * y > 0.999) return index;
    }
    throw 'NamingSurvivalWave2Smoke failed: no face towards ($x, $y)';
  }

  static function sorted(names:std.collections.ReadonlyArray<String>):Array<String> {
    final copy = names.copy();
    std.Comparison.sort(copy);
    return copy;
  }

  static function noLeaks(label:String, test:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    test();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(),
      '$label leaked meshes (${before.get_meshCount()} -> ${after.get_meshCount()})');
    check(after.get_operationCount() == before.get_operationCount(),
      '$label leaked operations (${before.get_operationCount()} -> ${after.get_operationCount()})');
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'NamingSurvivalWave2Smoke failed: $message';
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) <= 1e-4, '$message (expected $expected, got $actual)');
}
