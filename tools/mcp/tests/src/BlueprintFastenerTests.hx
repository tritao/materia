import DirectModelingMcpTests.ok;
import materia.cad.parametric.BlueprintCompiler;
import materia.component.ComponentRegistry;
import materia.component.commands.BlueprintFastenerPopulator;
import materia.component.commands.BlueprintFastenerPopulator.BlueprintFastenerOptions;
import materia.component.commands.BlueprintFastenerPopulator.BlueprintFastenerPlan;
import materia.machine.catalog.MetricThreadCatalog;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentProjectDiscovery;
import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;

/** A 60 x 60 mm plate, `thickness` deep from z=0, with four holes of `diameter` mm at (+-20, +-20). */
function plate(name:String, id:String, thickness:Float, diameter:Float, depth:Float, counterbore:Bool = false):String {
  var source = 'part "$name" #$id {\n  length_unit = "mm"\n'
    + '  block "Plate" #b1 { x = 60mm y = 60mm z = ${thickness}mm }\n';
  var previous = "b1";
  var index = 0;
  for (at in [[-20, -20], [20, -20], [-20, 20], [20, 20]]) {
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

/** Populate the stack, then run again on the result; checks that no kernel handle is left behind. */
function populated(base:String, top:String, ?options:BlueprintFastenerOptions,
    check:(BlueprintFastenerPlan, BlueprintFastenerPlan, ComponentRegistry) -> Void):Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/base.part.hxon', base));
  ok(Files.writeText('${directory.path}/top.part.hxon', top));
  final source = stacked();
  final registry = ComponentRegistry();
  ok(ComponentProjectDiscovery.registerProjectContext(registry, directory.path.toString(), source,
    '${directory.path}/stack.assembly.hxon'));
  final before = CadKit.resourceCountsGetChecked();
  final first = ok(BlueprintFastenerPopulator.populateSource(source, registry, options));
  final second = ok(BlueprintFastenerPopulator.populateSource(first.updatedSource, registry, options));
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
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
    for (id in first.insertedOccurrences) {
      final screw = compiled.occurrence(id);
      Expect.that(screw != null && screw.part.volume() > 0);
      final pose = reopened.occurrence(id)?.pose;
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
    });
}

@:test function seatsAScrewInACounterbore():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 8, 5.5, 8, true), null,
    (first, _, registry) -> {
      Expect.equal(first.matches.length, 4);
      final reopened = ok(ComponentAssembly.open(first.updatedSource, registry));
      // The counterbore floor is 5 mm below the top face at z=20.
      Expect.near(reopened.occurrence(first.insertedOccurrences[0])?.pose?.oz ?? 0.0, 15.0, 1e-6);
    });
}

@:test function leavesUnmatchedDiametersAlone():Void {
  populated(plate("Base", "base0", 12, 4.2, 10), plate("Top", "top0", 6, 7.7, 6), null, (first, _, _) -> {
    Expect.equal(first.matches.length, 0);
    Expect.equal(first.insertedOccurrences.length, 0);
  });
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
