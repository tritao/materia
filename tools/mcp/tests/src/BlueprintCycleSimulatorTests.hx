import BlueprintMotionSweepTests.BLOCK;
import BlueprintMotionSweepTests.CUBE;
import BlueprintMotionSweepTests.LIFT;
import BlueprintMotionSweepTests.items;
import BlueprintMotionSweepTests.name;
import BlueprintMotionSweepTests.number;
import BlueprintMotionSweepTests.sweeping;
import DirectModelingMcpTests.ok;
import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.repoFile;
import std.fs.Files;
import std.fs.TempDir;
import std.json.JsonValue;
import std.test.Expect;

/** A two-axis gantry whose head meets a pillar only halfway along the diagonal of its travel. */
final GANTRY = 'assembly "Gantry" #gantry {\n'
  + '  length_unit = "mm"\n'
  + '  use "cube" { component = "cube" version = "1.0.0" }\n'
  + '  component "Rail" #rail { of = "cube" }\n'
  + '  component "Beam" #beam { of = "cube" }\n'
  + '  component "Head" #head { of = "cube" }\n'
  + '  component "Pillar" #pillar { of = "cube" x = 40mm y = 40mm z = 60mm }\n'
  + '  mate "X" #j_x {\n'
  + '    from = "rail.top"\n'
  + '    to = "beam.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "x"\n'
  + '    min = 0mm\n'
  + '    max = 80mm\n'
  + '    value = 0mm\n'
  + '    home = 0mm\n'
  + '  }\n'
  + '  mate "Y" #j_y {\n'
  + '    from = "beam.top"\n'
  + '    to = "head.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "y"\n'
  + '    min = 0mm\n'
  + '    max = 80mm\n'
  + '    value = 0mm\n'
  + '    home = 0mm\n'
  + '  }\n'
  + '}\n';

/** A vertical slide lifting a load. */
final HOIST = 'assembly "Hoist" #hoist {\n'
  + '  length_unit = "mm"\n'
  + '  use "cube" { component = "cube" version = "1.0.0" }\n'
  + '  use "load" { component = "LOAD" version = "1.0.0" }\n'
  + '  component "Post" #post { of = "cube" }\n'
  + '  component "Load" #load { of = "load" }\n'
  + '  mate "Lift" #j_lift {\n'
  + '    from = "post.top"\n'
  + '    to = "load.origin"\n'
  + '    kind = "prismatic"\n'
  + '    axis = "z"\n'
  + '    min = 0mm\n'
  + '    max = 80mm\n'
  + '    value = 0mm\n'
  + '    home = 0mm\n'
  + '  }\n'
  + '}\n';

/** `blueprint.simulate_cycle` on inline `source` beside the local parts. */
function simulateInline(source:String, fields:String, check:(JsonValue) -> Void):Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  ok(Files.writeText('${directory.path}/cube.part.hxon', CUBE));
  ok(Files.writeText('${directory.path}/block.part.hxon', BLOCK));
  final path = '${directory.path}/rig.assembly.hxon';
  sweeping(server -> check(call(server, "blueprint.simulate_cycle",
    '{"source":${jsonText(source)},"sourcePath":${jsonText(path)},$fields}')));
}

function stop(joint:String, value:Float):String
  return '{"joints":[{"joint":"$joint","value":$value}]}';

/** Up, a pause, and down again. */
function lifting(limits:String, check:(JsonValue) -> Void):Void {
  final waypoints = '{"joints":[]},{"joints":[{"joint":"j_lift","value":80}],"dwellSeconds":0.5},'
    + stop("j_lift", 0.0);
  simulateInline(HOIST.replace("LOAD", "block"),
    '"waypoints":[$waypoints],"jointLimits":[{"joint":"j_lift"$limits}]', check);
}

@:test function timesAPickAndPlaceCycleOfTheXyzStage():Void {
  final path = jsonText(repoFile("machines/xyz-stage/xyz-stage.assembly.hxon"));
  final waypoints = '[{"label":"home","joints":[]},'
    + '{"label":"pick","joints":[{"joint":"j_x_axis","value":60},{"joint":"j_y_axis","value":20}],"dwellSeconds":0.3},'
    + '{"label":"place","joints":[{"joint":"j_x_axis","value":-60}],"dwellSeconds":0.2,"speedScale":0.5},'
    + '{"label":"home","joints":[{"joint":"j_x_axis","value":0},{"joint":"j_y_axis","value":0}]}]';
  sweeping(server -> {
    final cycle = call(server, "blueprint.simulate_cycle", '{"path":$path,"waypoints":$waypoints}');
    // The 60 mm moves are too short to reach 500 mm/s. The 120 mm one, at half the limits, cruises at 250 mm/s.
    final first = 2.0 * Math.sqrt(60.0 / 2000.0);
    final second = 120.0 / 250.0 + 250.0 / 1000.0;
    final total = number(cycle.field("totalCycleTimeSeconds"));
    Expect.near(number(cycle.field("dwellTimeSeconds")), 0.5, 1e-9);
    Expect.near(total, 2.0 * first + second + 0.5, 1e-5);
    Expect.that(total > number(cycle.field("dwellTimeSeconds")));
    Expect.near(number(cycle.field("cyclesPerHour")), 3600.0 / total, 1e-2);
    Expect.equal(name(cycle.field("bottleneckJoint")), "j_x_axis");
    Expect.near(number(cycle.field("bottleneckSharePercent")), 100.0, 1e-3);
    final segments = items(cycle.field("segments"));
    Expect.equal(segments.length, 3);
    Expect.equal(name(segments[1].field("fromLabel")), "pick");
    Expect.equal(name(segments[1].field("limitingJoint")), "j_x_axis");
    final envelope = cycle.field("sweptEnvelope");
    Expect.that(number(envelope?.field("size")?.field("x")) > 0.0);
    Expect.equal(items(cycle.field("limitViolations")).length, 0);
    final metrics = items(cycle.field("actuatorMetrics"));
    Expect.equal(metrics.length, 2);
    for (metric in metrics) {
      Expect.that(number(metric.field("rmsLoad")) > 0.0);
      Expect.that(number(metric.field("rmsLoad")) <= number(metric.field("peakLoad")));
      Expect.that(number(metric.field("peakPowerW")) > 0.0);
      Expect.that(number(metric.field("averagePowerW")) <= number(metric.field("peakPowerW")));
    }
  });
}

@:test function catchesAClashOnTheDiagonalOfAGantryMove():Void {
  // Axis by axis, around the pillar, is clear.
  final around = [
    '{"joints":[]}', stop("j_x", 80.0), stop("j_y", 80.0), stop("j_x", 0.0), stop("j_y", 0.0)
  ].join(",");
  simulateInline(GANTRY, '"waypoints":[$around]', cycle -> {
    Expect.equal(items(cycle.field("trajectoryClashes")).length, 0);
    Expect.that(cycle.field("ok")?.asBool() == true);
  });

  final diagonal = '{"joints":[]},{"joints":[{"joint":"j_x","value":80},{"joint":"j_y","value":80}]}';
  simulateInline(GANTRY, '"waypoints":[$diagonal]', cycle -> {
    Expect.that(cycle.field("ok")?.asBool() == false);
    final clashes = items(cycle.field("trajectoryClashes"));
    Expect.equal(clashes.length, 1);
    Expect.equal(name(clashes[0].field("a")), "head");
    Expect.equal(name(clashes[0].field("b")), "pillar");
    Expect.that(number(clashes[0].field("firstClashTimeSeconds")) > 0.0);
    Expect.that(number(clashes[0].field("clashSampleCount")) >= 1.0);
    Expect.near(number(clashes[0].field("maxOverlapVolumeMm3")), 8000.0, 1.0);
  });

  simulateInline(GANTRY, '"waypoints":[$diagonal],"checkClashes":false',
    cycle -> Expect.equal(items(cycle.field("trajectoryClashes")).length, 0));

  // Past the travel limit, which is reported and not clamped.
  simulateInline(GANTRY, '"waypoints":[{"joints":[]},${stop("j_x", 90.0)}]', cycle -> {
    Expect.that(cycle.field("ok")?.asBool() == false);
    final violations = items(cycle.field("limitViolations"));
    Expect.equal(violations.length, 1);
    Expect.equal(number(violations[0].field("waypointIndex")), 1.0);
  });
}

@:test function flagsThermalAndPeakOverloadOfALift():Void {
  var mass = 0.0;
  var rms = 0.0;
  // 80 mm at 2000 mm/s^2 is triangular: two 0.4 s moves, all of them ramps, and a 0.5 s pause.
  final total = 1.3;
  lifting(',"ratedLoad":5,"peakLoad":5', cycle -> {
    Expect.that(cycle.field("ok")?.asBool() == false);
    Expect.near(number(cycle.field("totalCycleTimeSeconds")), total, 1e-5);
    final metric = items(cycle.field("actuatorMetrics"))[0];
    Expect.that(metric.field("thermalOverload")?.asBool() == true);
    Expect.that(metric.field("peakOverload")?.asBool() == true);
    mass = number(metric.field("movedMassKg"));
    rms = number(metric.field("rmsLoad"));
    Expect.that(mass > 0.5);
    // Gravity and inertia are orthogonal over moves that start and end at rest.
    Expect.near(rms, mass * Math.sqrt(9.81 * 9.81 + 4.0 * 0.8 / total), 1e-4);
    Expect.near(number(metric.field("peakLoad")), mass * (9.81 + 2.0), 1e-4);
    Expect.that(rms <= number(metric.field("peakLoad")));
  });

  lifting(',"maxAccel":4000,"ratedLoad":1000,"peakLoad":1000', cycle -> {
    Expect.that(cycle.field("ok")?.asBool() == true);
    Expect.that(number(items(cycle.field("actuatorMetrics"))[0].field("rmsLoad")) > rms);
  });

  // A lighter payload loads the actuator less.
  simulateInline(HOIST.replace("LOAD", "cube"), '"waypoints":[{"joints":[]},${stop("j_lift", 80.0)}]', cycle -> {
    final metric = items(cycle.field("actuatorMetrics"))[0];
    Expect.that(number(metric.field("movedMassKg")) < mass);
    Expect.that(number(metric.field("rmsLoad")) < rms);
  });
}

@:test function reflectsACoupledLoadThroughACycle():Void {
  simulateInline(LIFT, '"waypoints":[{"joints":[]},${stop("j_drive", 40.0)}]', cycle -> {
    final metric = items(cycle.field("actuatorMetrics"))[0];
    final carriage = number(metric.field("movedMassKg")) / 16.625;
    final block = carriage * 15.625;
    // 40 mm at 2000 mm/s^2: the drive holds twice the block's weight and accelerates it four times over.
    final peak = 2.0 * block * 9.81 + 0.15 * carriage * 9.81 + (carriage + 4.0 * block) * 2.0;
    Expect.near(number(metric.field("peakLoad")), peak, 1e-3);
  });
}
