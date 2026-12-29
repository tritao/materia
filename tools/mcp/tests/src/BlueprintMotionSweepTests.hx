import DirectModelingMcpTests.ok;
import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.repoFile;
import haxeon.mcp.McpProtocol;
import std.fs.Files;
import std.fs.TempDir;
import std.json.JsonValue;
import std.test.Expect;

/** A 20 mm cube with one datum port at its origin. */
final CUBE = 'part "Cube" #cube0 {\n'
  + '  length_unit = "mm"\n'
  + '  material = "steel-s355"\n'
  + '  block "Cube" #b1 {\n'
  + '    x = 20mm\n'
  + '    y = 20mm\n'
  + '    z = 20mm\n'
  + '  }\n'
  + '  port "origin" #pt1 { kind = "mount" anchor = "datum" x = 0mm y = 0mm z = 0mm axis = [0, 0, 1] }\n'
  + '  port "top" #pt2 { kind = "mount" anchor = "datum" x = 0mm y = 0mm z = 30mm axis = [0, 0, 1] }\n'
  + '  port "side" #pt3 { kind = "mount" anchor = "datum" x = 0mm y = 40mm z = 0mm axis = [0, 0, 1] }\n'
  + '}\n';

/** A 200 x 20 x 20 mm bar pivoting about its end. */
final BAR = 'part "Bar" #bar00 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Bar" #b1 {\n'
  + '    x = 200mm\n'
  + '    y = 20mm\n'
  + '    z = 20mm\n'
  + '  }\n'
  + '  port "pivot" #pt1 { kind = "mount" anchor = "datum" x = -100mm y = 0mm z = 10mm axis = [0, 0, 1] }\n'
  + '}\n';

/** A 50 mm cube, 15.625 times the mass of the 20 mm one. */
final BLOCK = 'part "Block" #block {\n'
  + '  length_unit = "mm"\n'
  + '  material = "steel-s355"\n'
  + '  block "Block" #b1 {\n'
  + '    x = 50mm\n'
  + '    y = 50mm\n'
  + '    z = 50mm\n'
  + '  }\n'
  + '  port "origin" #pt1 { kind = "mount" anchor = "datum" x = 0mm y = 0mm z = 0mm axis = [0, 0, 1] }\n'
  + '}\n';

/** A level slide that drives a vertical one, carrying a heavy block, at twice its travel. */
final LIFT = 'assembly "Lift" #lift0 {\n'
  + '  length_unit = "mm"\n'
  + '  use "cube" { component = "cube" version = "1.0.0" }\n'
  + '  use "block" { component = "block" version = "1.0.0" }\n'
  + '  component "Rail" #rail { of = "cube" }\n'
  + '  component "Carriage" #carriage { of = "cube" }\n'
  + '  component "Post" #post { of = "cube" x = 300mm }\n'
  + '  component "Load" #load { of = "block" }\n'
  + '  mate "Drive" #j_drive {\n'
  + '    from = "rail.side"\n'
  + '    to = "carriage.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "x"\n'
  + '    min = 0mm\n'
  + '    max = 40mm\n'
  + '  }\n'
  + '  mate "Lift" #j_lift {\n'
  + '    from = "post.top"\n'
  + '    to = "load.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "z"\n'
  + '    min = 0mm\n'
  + '    max = 80mm\n'
  + '  }\n'
  + '  couple "Twice" #c_lift { driven = #j_lift driver = #j_drive ratio = 2.0 }\n'
  + '}\n';

/** A slide above its rail that meets a stopper at 40 mm, clear at both ends of its travel. */
final SLIDE = 'assembly "Slide" #slide {\n'
  + '  length_unit = "mm"\n'
  + '  use "cube" { component = "cube" version = "1.0.0" }\n'
  + '  component "Rail" #rail { of = "cube" }\n'
  + '  component "Carriage" #carriage { of = "cube" }\n'
  + '  component "Stopper" #stopper { of = "cube" x = 40mm z = 30mm }\n'
  + '  mate "Slide" #j_slide {\n'
  + '    from = "rail.top"\n'
  + '    to = "carriage.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "x"\n'
  + '    min = 0mm\n'
  + '    max = 80mm\n'
  + '    value = 0mm\n'
  + '    home = 0mm\n'
  + '  }\n'
  + '}\n';

/** A horizontal cantilever on a hub, hinged about Y. */
final ARM = 'assembly "Arm" #arm00 {\n'
  + '  length_unit = "mm"\n'
  + '  use "cube" { component = "cube" version = "1.0.0" }\n'
  + '  use "bar" { component = "bar" version = "1.0.0" }\n'
  + '  component "Hub" #hub { of = "cube" }\n'
  + '  component "Bar" #bar { of = "bar" }\n'
  + '  mate "Hinge" #j_hinge {\n'
  + '    from = "hub.side"\n'
  + '    to = "bar.pivot"\n'
  + '    kind = "revolute"\n'
  + '    axis = "y"\n'
  + '    min = -60\n'
  + '    max = 60\n'
  + '    value = 0\n'
  + '    home = 0\n'
  + '  }\n'
  + '}\n';

/** Runs `body` on a fresh session, and checks that it leaves no kernel handle behind. */
function sweeping(body:(McpProtocol) -> Void):Void {
  final before = CadKit.resourceCountsGetChecked();
  {
    final session = McpSession();
    defer session.dispose();
    body(session.protocol());
  }
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

/** `blueprint.sweep_motion` on inline `source` beside the local parts. */
function sweepInline(source:String, fields:String, check:(JsonValue) -> Void):Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/cube.part.hxon', CUBE));
  ok(Files.writeText('${directory.path}/bar.part.hxon', BAR));
  ok(Files.writeText('${directory.path}/block.part.hxon', BLOCK));
  final path = '${directory.path}/rig.assembly.hxon';
  sweeping(server -> check(call(server, "blueprint.sweep_motion",
    '{"source":${jsonText(source)},"sourcePath":${jsonText(path)}$fields}')));
}

function number(value:Null<JsonValue>):Float return value?.asNumber() ?? Math.NaN;

function name(value:Null<JsonValue>):String return value?.asText() ?? "";

function items(value:Null<JsonValue>):Array<JsonValue> return value?.asList() ?? [];

function extent(bounds:Null<JsonValue>, end:String, axis:String):Float return number(bounds?.field(end)?.field(axis));

@:test function sweepsBothAxesOfTheXyzStage():Void {
  final path = jsonText(repoFile("machines/xyz-stage/xyz-stage.assembly.hxon"));
  sweeping(server -> {
    final home = call(server, "blueprint.inspect", '{"path":$path,"include":["poses","summary"]}');
    final swept = call(server, "blueprint.sweep_motion", '{"path":$path}');
    Expect.equal(name(swept.field("assemblyName")), "XYZ Stage");
    Expect.equal(number(swept.field("jointCount")), 2.0);
    // Home, five steps of each joint less the shared home, and the four corners.
    Expect.that(number(swept.field("sampleCount")) >= 13.0);

    // The whole-machine envelope holds the home bounds; the carried Z stage covers more than it does at home.
    final envelope = swept.field("sweptEnvelope");
    final rest = home.field("summary")?.field("bounds");
    for (axis in ["x", "y", "z"]) {
      Expect.that(extent(envelope, "min", axis) <= extent(rest, "min", axis) + 0.01);
      Expect.that(extent(envelope, "max", axis) >= extent(rest, "max", axis) - 0.01);
    }
    final still = items(home.field("poses")).find(item -> name(item.field("id")) == "z_stage")?.field("bounds");
    final moved = items(swept.field("occurrenceEnvelopes")).find(item -> name(item.field("id")) == "z_stage")
      ?.field("bounds");
    var grown = 0;
    for (axis in ["x", "y", "z"]) {
      if (extent(moved, "size", axis) > extent(still, "size", axis) + 50.0) grown++;
    }
    Expect.that(grown >= 1);

    final loads = items(swept.field("actuatorLoads"));
    Expect.equal(loads.length, 2);
    for (load in loads) {
      Expect.equal(name(load.field("loadUnit")), "N");
      Expect.that(number(load.field("movedMassKg")) > 0.0);
      Expect.that(number(load.field("peakDynamicLoad")) > number(load.field("staticLoad")));
    }
  });
}

@:test function findsAClashThatOnlyHappensMidStroke():Void {
  sweepInline(SLIDE, "", swept -> {
    Expect.that(swept.field("ok")?.asBool() == false);
    Expect.equal(number(swept.field("midStrokeClashCount")), 1.0);
    final clashes = items(swept.field("dynamicClashes"));
    Expect.equal(clashes.length, 1);
    final clash = clashes[0];
    Expect.equal(name(clash.field("a")), "carriage");
    Expect.equal(name(clash.field("b")), "stopper");
    Expect.that(clash.field("midStrokeOnly")?.asBool() == true);
    Expect.equal(number(clash.field("clashSampleCount")), 1.0);
    Expect.near(number(clash.field("maxOverlapVolumeMm3")), 8000.0, 1.0);
    Expect.equal(name(clash.field("worstClashQ")?.at(0)?.field("joint")), "j_slide");
    Expect.near(number(clash.field("worstClashQ")?.at(0)?.field("value")), 40.0, 1e-9);
    Expect.near(extent(swept.field("sweptEnvelope"), "max", "x"), 90.0, 0.01);

    // A slide across gravity is loaded by friction alone until it accelerates.
    final load = swept.field("actuatorLoads")?.at(0);
    final mass = number(load?.field("movedMassKg"));
    Expect.that(mass > 0.0);
    Expect.near(number(load?.field("staticLoad")), 0.15 * mass * 9.81, 1e-4);
    Expect.near(number(load?.field("peakDynamicLoad")), mass * (0.15 * 9.81 + 2.0), 1e-4);
  });

  // A travel that stops short of the stopper is clear.
  sweepInline(SLIDE, ',"jointRanges":[{"joint":"j_slide","min":0,"max":20}],"stepsPerJoint":99', swept -> {
    Expect.that(swept.field("ok")?.asBool() == true);
    Expect.equal(number(swept.field("sampleCount")), 25.0);
    Expect.equal(items(swept.field("dynamicClashes")).length, 0);
  });
}

@:test function sizesTheTorqueOfAHingedCantilever():Void {
  sweepInline(ARM, "", swept -> {
    Expect.that(swept.field("ok")?.asBool() == true);
    final load = swept.field("actuatorLoads")?.at(0);
    Expect.equal(name(load?.field("loadUnit")), "N*m");
    Expect.equal(name(load?.field("unit")), "deg");
    Expect.equal(items(load?.field("movedOccurrences")).length, 1);
    final mass = number(load?.field("movedMassKg"));
    // 80 cm3 of the default density.
    Expect.near(mass, 0.216, 1e-3);
    // Worst when level, with the centre of mass 100 mm from the hinge.
    final held = mass * 9.81 * 0.1;
    Expect.near(number(load?.field("staticLoad")), held, 1e-4);
    Expect.near(number(load?.field("worstPoseQ")?.at(0)?.field("value")), 0.0, 1e-9);
    // Parallel axis: a box about its centre plus the mass at 100 mm.
    final inertia = mass * (0.2 * 0.2 + 0.02 * 0.02) / 12.0 + mass * 0.1 * 0.1;
    Expect.near(number(load?.field("peakDynamicLoad")), held + inertia * 5.0, 1e-4);
  });
}

@:test function reflectsACoupledLoadOntoItsDriver():Void {
  sweepInline(LIFT, "", swept -> {
    Expect.equal(number(swept.field("jointCount")), 1.0);
    Expect.equal(items(swept.field("warnings")).length, 0);
    final loads = items(swept.field("actuatorLoads"));
    Expect.equal(loads.length, 1);
    final load = loads[0];
    Expect.equal(name(load.field("jointId")), "j_drive");
    Expect.equal(items(load.field("movedOccurrences")).length, 2);
    final carriage = number(load.field("movedMassKg")) / 16.625;
    final block = carriage * 15.625;
    Expect.that(block > 0.5);
    // Friction on its own carriage, and twice the weight of the block it lifts.
    final still = 0.15 * carriage * 9.81 + 2.0 * block * 9.81;
    Expect.near(number(load.field("staticLoad")), still, 1e-3);
    // The block accelerates twice as fast, and its force reflects twice.
    Expect.near(number(load.field("peakDynamicLoad")), still + (carriage + 4.0 * block) * 2.0, 1e-3);
  });
}

@:test function refusesARangeForNoJoint():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/cube.part.hxon', CUBE));
  sweeping(server -> Expect.equal(McpServerTests.refusal(server, "blueprint.sweep_motion",
    '{"source":${jsonText(SLIDE)},"sourcePath":${jsonText('${directory.path}/rig.assembly.hxon')},'
    + '"jointRanges":[{"joint":"nothing","min":0,"max":1}]}'), "sweep_failed"));
}
