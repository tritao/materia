import materia.cad.authoring.CadPartFormatProvider;
import DirectModelingMcpTests.ok;
import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.refusal;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.sim.blueprint.BlueprintFastenerPopulator;
import materia.sim.blueprint.BlueprintFastenerPopulator.BlueprintFastenerOptions;
import materia.sim.blueprint.BlueprintFastenerPopulator.BlueprintFastenerPlan;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.extensions.MateriaExtensions;
import materia.machine.catalog.MetricThreadCatalog;
import materia.machine.catalog.MetricThreadCatalog;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentProjectDiscovery;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

/** A 60 x 60 mm plate, `thickness` deep from z=0, with four holes of `diameter` mm at (+-20, +-20). */
function plate(name:String, id:String, thickness:Float, diameter:Float, depth:Float, counterbore:Bool = false,
    spread:Float = 20):String {
  var source = 'part "$name" #$id {\n  length_unit = "mm"\n'
    + '  block "Plate" #b1 { x = 60mm y = 60mm z = ${thickness}mm }\n';
  var previous = "b1";
  var index = 0;
  for (at in [[-spread, -spread], [spread, -spread], [-spread, spread], [spread, spread]]) {
    index++;
    source += '  cylinder "Drill $index" #c$index { radius = ${diameter / 2}mm from = ${thickness - depth}mm '
      + 'to = ${thickness + 1}mm origin_x = ${at[0]}mm origin_y = ${at[1]}mm }\n'
      + '  boolean "Hole $index" #h$index { operation = "cut" first = "$previous" second = "c$index" }\n';
    previous = 'h$index';
    if (counterbore) {
      source += '  cylinder "Sink $index" #s$index { radius = 5mm from = ${thickness - 5}mm to = ${thickness + 1}mm '
        + 'origin_x = ${at[0]}mm origin_y = ${at[1]}mm }\n'
        + '  boolean "Seat $index" #k$index { operation = "cut" first = "$previous" second = "s$index" }\n';
      previous = 'k$index';
    }
  }
  return source + '}\n';
}

/** `top` resting on a 12 mm `base`; a block stands on z=0. */
function stacked():String return 'assembly "Stack" #stack {\n'
  + '  length_unit = "mm"\n'
  + '  use "base" { component = "base" version = "1.0.0" }\n'
  + '  use "top" { component = "top" version = "1.0.0" }\n'
  + '  component "Base" #base1 { of = "base" }\n'
  + '  component "Top" #top1 { of = "top" z = 12mm }\n'
  + '}\n';

/** A plate like `plate`, its four through holes of 5.5 mm opened by 90 degree countersinks 10.4 mm wide. */
function countersunkPlate(thickness:Float):String
  return 'part "Top" #top0 {\n  length_unit = "mm"\n'
    + '  block "Plate" #b1 { x = 60mm y = 60mm z = ${thickness}mm }\n' // On a circle, since a hole's `x` and `y` count from the face centre, which each hole drilled before it shifts.
    + '  hole "Holes" #h1 { target = "b1" face_axis = [0, 0, 1] diameter = 5.5mm through_all = true '
    + 'style = "countersink" countersink_diameter = 10.4mm countersink_angle = 90deg '
    + 'bolt_circle_radius = 28.284271247461902mm count = 4 start_angle = 45deg }\n}\n';

/** World poses of `ids` once `source` is compiled and its face mates solved. */
function solvedPoses(source:String, registry:ComponentRegistry, ids:Array<String>):Array<BlueprintPose> {
  final opened = ok(ComponentAssembly.open(source, registry));
  scoped var compiled = ok(BlueprintCompiler.compileAssembly(opened, registry));
  Expect.equal(compiled.assembly.pendingTopologyMates.length, 0);
  Expect.that(!compiled.assembly.hasErrors());
  final poses:Array<BlueprintPose> = [];
  for (id in ids) {
    final occurrence = compiled.assembly.occurrence(id);
    Expect.that(occurrence != null);
    if (occurrence != null) poses.push(occurrence.pose);
  }
  return poses;
}

/** Fails unless the solids of the compiled `source` neither overlap nor leave a fixed mate apart. */
function expectSound(source:String, registry:ComponentRegistry):Void {
  final report = BlueprintIntegrity.check(ok(ComponentAssembly.open(source, registry)), registry, {floorZ: 0.0});
  Expect.equal(report.overlaps.length, 0);
  Expect.that(!report.mateContacts.any(contact -> !contact.touching));
}

/** Populate the stack, then run again on the result; checks that no kernel handle is left behind. */
function populated(base:String, top:String, ?options:BlueprintFastenerOptions,
    check:(BlueprintFastenerPlan, BlueprintFastenerPlan, ComponentRegistry) -> Void):Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/base.part.hxon', base));
  ok(Files.writeText('${directory.path}/top.part.hxon', top));
  final source = stacked();
  final registry = ComponentRegistry(CadPartFormatProvider());
  ok(ComponentProjectDiscovery.registerProjectContext(registry, directory.path.toString(), source,
    '${directory.path}/stack.assembly.hxon'));
  final before = CadKit.resourceCountsGetChecked();
  defer {
    final after = CadKit.resourceCountsGetChecked();
    Expect.equal(after.get_shapeCount(), before.get_shapeCount());
    Expect.equal(after.get_meshCount(), before.get_meshCount());
    Expect.equal(after.get_operationCount(), before.get_operationCount());
  }
  final first = ok(BlueprintFastenerPopulator.populateSource(source, registry, options));
  final second = ok(BlueprintFastenerPopulator.populateSource(first.updatedSource, registry, options));
  check(first, second, registry);
}

@:test function fastensFourTappedHolesOnceOnly():Void {
  // 4.2 mm tap drill, 10 mm deep, under 5.5 mm M5 clearance holes in a 6 mm plate.
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 6, 5.5, 6), null, (first, second, registry) -> {
    Expect.equal(first.matches.length, 4);
    Expect.equal(first.insertedOccurrences.length, 4);
    Expect.equal(first.warnings.length, 0);
    Expect.equal(first.summary(), "4x M5x16");
    for (match in first.matches) {
      Expect.equal(match.through, false);
      Expect.equal(match.occurrences.join(","), "top1,base1");
    }
    final reopened = ok(ComponentAssembly.open(first.updatedSource, registry));
    Expect.equal(reopened.resolved.length, 6);
    Expect.equal(reopened.unresolved.length, 0);
    scoped var compiled = ok(BlueprintCompiler.compileAssembly(reopened, registry));
    for (match in first.matches) Expect.that(match.parametricMate && match.headStyle == "shcs");
    for (id in first.insertedOccurrences) {
      final screw = compiled.occurrence(id);
      Expect.that(screw != null && screw.part.volume() > 0);
      final pose = compiled.assembly.occurrence(id)?.pose;
      // Head seated on the top face of the upper plate, pointing up.
      Expect.near(pose?.oz ?? 0.0, 18.0, 1e-6);
      Expect.near(pose?.zz ?? 0.0, 1.0, 1e-6);
    }
    Expect.equal(second.insertedOccurrences.length, 0);
    Expect.equal(second.skippedExisting, 4);
    Expect.equal(second.updatedSource, first.updatedSource);
  });
}

@:test function boltsThroughHolesWithWashersAndNuts():Void {
  final options = BlueprintFastenerOptions(includeWashers: true);
  populated(plate("Base", "base0", 12, 5.5, 12), plate("Top", "top0", 6, 5.5, 6), options,
    (first, second, registry) -> {
      Expect.equal(first.matches.length, 4);
      // A screw, two washers and a nut per stack: 18 grip + 2 washers + 4.7 nut + 2 = 26.7, so M5x30.
      Expect.equal(first.insertedOccurrences.length, 16);
      Expect.equal(first.summary(), "4x M5x30");
      Expect.equal(ok(ComponentAssembly.open(first.updatedSource, registry)).resolved.length, 18);
      Expect.equal(second.insertedOccurrences.length, 0);
      expectSound(first.updatedSource, registry);
    });
}

@:test function seatsAScrewInACounterbore():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 8, 5.5, 8, true), null,
    (first, _, registry) -> {
      Expect.equal(first.matches.length, 4);
      // The counterbore floor is 5 mm below the top face at z=20.
      Expect.near(solvedPoses(first.updatedSource, registry, first.insertedOccurrences)[0].oz, 15.0, 1e-6);
      Expect.equal(first.matches[0].headStyle, "shcs");
    });
}

@:test function leavesUnmatchedDiametersAlone():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 6, 7.7, 6), null, (first, _, _) -> {
    Expect.equal(first.matches.length, 0);
    Expect.equal(first.insertedOccurrences.length, 0);
  });
}

@:test function builtinCatalogContributesTheStandardFasteners():Void {
  final ids = [
    BlueprintFastenerPopulator.SCREW_ID, BlueprintFastenerPopulator.COUNTERSUNK_ID,
    BlueprintFastenerPopulator.HEX_BOLT_ID, BlueprintFastenerPopulator.WASHER_ID, BlueprintFastenerPopulator.NUT_ID
  ];
  final builtin = MateriaExtensions.createBuiltin();
  Expect.that(builtin.has("materia.standard-fasteners"));
  final registry = ComponentRegistry(CadPartFormatProvider());
  ok(builtin.registerBlueprints(registry));
  for (id in ids) Expect.that(registry.has(id, "1"));
  // The catalog itself adds none: they come from the extension.
  final bare = ComponentRegistry(CadPartFormatProvider());
  ok(ExtensionCatalog.empty().registerBlueprints(bare));
  for (id in ids) Expect.that(!bare.has(id, "1"));
}

@:test function embedsTheMetricThreadTable():Void {
  final expected = [
    [3.0, 0.5, 2.5], [4.0, 0.7, 3.3], [5.0, 0.8, 4.2], [6.0, 1.0, 5.0], [8.0, 1.25, 6.8], [
      10.0,
      1.5,
      8.5
    ],
    [12.0, 1.75, 10.2], [14.0, 2.0, 12.0], [16.0, 2.0, 14.0], [20.0, 2.5, 17.5]
  ];
  final catalog = MetricThreadCatalog.catalog();
  final names = catalog.designations();
  Expect.equal(names.join(","), "M3,M4,M5,M6,M8,M10,M12,M14,M16,M20");
  for (i in 0...names.length) {
    final row = catalog.get(names[i]);
    Expect.equal(row.size, names[i]);
    Expect.equal(row.diameter, expected[i][0]);
    Expect.equal(row.pitch, expected[i][1]);
    Expect.equal(row.tapDrill, expected[i][2]);
  }
}

/** Plan a stack whose base holes of `drill` mm carry an M8 thread on their faces. */
function planThreaded(drill:Float, threaded:Bool):BlueprintFastenerPlan {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/base.part.hxon', plate("Base", "base0", 20, drill, 16)));
  ok(Files.writeText('${directory.path}/top.part.hxon', plate("Top", "top0", 6, 9, 6)));
  final source = stacked().replace("z = 12mm", "z = 20mm");
  final registry = ComponentRegistry(CadPartFormatProvider());
  ok(ComponentProjectDiscovery.registerProjectContext(registry, directory.path.toString(), source,
    '${directory.path}/stack.assembly.hxon'));
  ok(BlueprintFastenerPopulator.register(registry));
  scoped var compiled = ok(BlueprintCompiler.compileAssembly(ok(ComponentAssembly.open(source, registry)), registry));
  final base = compiled.children.get("base1");
  Expect.that(base != null);
  if (threaded && base != null) {
    final shape = base.part.shape;
    final threads:Array<ThreadedFace> = [];
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder) continue;
      threads.push(ThreadedFace(shape.elementName(CadKit.ShapeKind.Face, index),
        ThreadSpec("M8", 8.0, 1.25, {internal: true}), 0.0, 1, 12.0, null));
    }
    Expect.equal(threads.length, 4);
    shape.setThreadedFaces(threads);
  }
  return ok(BlueprintFastenerPopulator.plan(source, registry, compiled.assembly, compiled.children));
}

@:test function aThreadedFaceFixesTheSizeOfItsHole():Void {
  final plan = planThreaded(6.8, true);
  Expect.equal(plan.warnings.length, 0);
  Expect.equal(plan.matches.length, 4);
  for (match in plan.matches) Expect.that(match.size == "M8" && !match.through);
  // 6.65 mm is no tap drill, so only the thread says what the hole takes.
  Expect.equal(planThreaded(6.65, false).matches.length, 0);
  final threaded = planThreaded(6.65, true);
  Expect.equal(threaded.matches.length, 4);
  Expect.equal(threaded.matches[0].size, "M8");
}

@:test function seatsACountersunkScrewInACountersink():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), countersunkPlate(6), null, (first, second, registry) -> {
    Expect.equal(first.warnings.length, 0);
    Expect.equal(first.matches.length, 4);
    for (match in first.matches) Expect.equal(match.headStyle, "countersunk");
    Expect.that(first.updatedSource.contains('component = "machinekit:countersunk-screw"'));
    // On the cone: 10.4 mm wide under a 10 mm head, so 0.2 mm below the top face at z=18.
    for (pose in solvedPoses(first.updatedSource, registry, first.insertedOccurrences)) {
      Expect.near(pose.oz, 17.8, 1e-6);
      Expect.near(pose.zz, 1.0, 1e-6);
    }
    Expect.equal(second.insertedOccurrences.length, 0);
    expectSound(first.updatedSource, registry);
  });
}

@:test function takesAHexBoltWhenAsked():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 6, 5.5, 6),
    BlueprintFastenerOptions(headStyle: "hex"), (first, second, registry) -> {
      Expect.equal(first.matches.length, 4);
      for (match in first.matches) Expect.equal(match.headStyle, "hex");
      Expect.that(first.updatedSource.contains('component = "machinekit:hex-bolt"'));
      Expect.equal(second.insertedOccurrences.length, 0);
      expectSound(first.updatedSource, registry);
    });
}

@:test function matedFastenersFollowEditsOfThePlates():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final base = '${directory.path}/base.part.hxon';
  final top = '${directory.path}/top.part.hxon';
  ok(Files.writeText(base, plate("Base", "base0", 12, 5.5, 12)));
  ok(Files.writeText(top, plate("Top", "top0", 6, 5.5, 6)));
  final source = stacked();
  final path = '${directory.path}/stack.assembly.hxon';
  function project(text:String):ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    ok(ComponentProjectDiscovery.registerProjectContext(registry, directory.path.toString(), text, path));
    ok(BlueprintFastenerPopulator.register(registry));
    return registry;
  }
  // A through stack: screw, two washers and a nut on each of the four axes.
  final registry = project(source);
  final plan = ok(BlueprintFastenerPopulator.populateSource(source, registry,
    BlueprintFastenerOptions(includeWashers: true)));
  final before = solvedPoses(plan.updatedSource, registry, plan.insertedOccurrences);

  // The top plate thickens by 2 mm, the holes move in by 2 mm and both plates move 5 mm along +X.
  ok(Files.writeText(base, plate("Base", "base0", 12, 5.5, 12, false, 18)));
  ok(Files.writeText(top, plate("Top", "top0", 8, 5.5, 8, false, 18)));
  final moved = plan.updatedSource.replace('of = "base"', 'of = "base" x = 5mm')
    .replace('of = "top"', 'of = "top" x = 5mm');
  final after = solvedPoses(moved, project(moved), plan.insertedOccurrences);

  Expect.equal(after.length, 16);
  for (i in 0...after.length) {
    final was = before[i];
    final now = after[i];
    Expect.near(now.ox - was.ox, 5.0 + (was.ox < 0 ? 2.0 : -2.0), 1e-6);
    Expect.near(now.oy - was.oy, was.oy < 0 ? 2.0 : -2.0, 1e-6);
    // What sits on the top plate rises with it; what sits under the base stays.
    Expect.near(now.oz - was.oz, was.oz > 9 ? 2.0 : 0.0, 1e-6);
  }
}

@:test function writesWorldCoordinatesWithoutParametricMates():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 6, 5.5, 6),
    BlueprintFastenerOptions(parametricMates: false), (first, _, registry) -> {
      Expect.that(!first.matches[0].parametricMate && !first.updatedSource.contains("mate "));
      final reopened = ok(ComponentAssembly.open(first.updatedSource, registry));
      Expect.near(reopened.occurrence(first.insertedOccurrences[0])?.pose?.oz ?? 0.0, 18.0, 1e-6);
    });
}

@:test function populatesFastenersOverMcp():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/base.part.hxon', plate("Base", "base0", 12, 4.2, 10)));
  ok(Files.writeText('${directory.path}/top.part.hxon', plate("Top", "top0", 6, 5.5, 6)));
  final sourcePath = '${directory.path}/stack.assembly.hxon';
  final outputPath = '${directory.path}/fastened.assembly.hxon';
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final before = CadKit.resourceCountsGetChecked();

  final arguments = '{"source":${jsonText(stacked())},"sourcePath":${jsonText(sourcePath)},'
    + '"outputPath":${jsonText(outputPath)}}';
  final first = call(server, "blueprint.populate_fasteners", arguments);
  Expect.that(first.field("ok")?.asBool() == true);
  Expect.equal(first.field("insertedCount")?.asInteger()?.toInt() ?? -1, 4);
  Expect.equal(first.field("insertedOccurrences")?.asList()?.length ?? 0, 4);
  Expect.equal(first.field("warnings")?.asList()?.length ?? -1, 0);
  final match = first.field("matches")?.at(0);
  Expect.equal(match?.field("size")?.asText() ?? "", "M5");
  Expect.equal(match?.field("headStyle")?.asText() ?? "", "shcs");
  Expect.that(match?.field("parametricMate")?.asBool() == true);
  Expect.equal(ok(Files.readText(outputPath)), first.field("source")?.asText() ?? "");

  final checked = call(server, "blueprint.check", '{"path":${jsonText(outputPath)}}');
  Expect.that(checked.field("valid")?.asBool() == true);

  final second = call(server, "blueprint.populate_fasteners", '{"path":${jsonText(outputPath)}}');
  Expect.equal(second.field("insertedCount")?.asInteger()?.toInt() ?? -1, 0);
  Expect.equal(second.field("skippedExisting")?.asInteger()?.toInt() ?? -1, 4);
  Expect.equal(refusal(server, "blueprint.populate_fasteners",
    '{"path":${jsonText(outputPath)},"outputPath":${jsonText(outputPath)},"overwrite":false}'), "file_exists");

  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}
