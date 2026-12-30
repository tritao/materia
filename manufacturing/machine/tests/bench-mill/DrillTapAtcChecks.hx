import DrillTapAtc.TurretSignals;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.milling.MillDirectSpindle;
import materia.machine.milling.MillDrawbarLayout;
import materia.machine.milling.MillToolTurret;
import materia.machine.milling.MillZAxis;

/** DT5 checks for the drill-tap turret: the exchange pocket meets the spindle, the swing and index clear the head and
 * its tool, the parked turret clears the head's whole Z stroke, neighbouring tools clear each other, every interlock
 * rejects its unsafe state, and a full change runs on the assembly's joints with its time reported.
 */
class DrillTapAtcChecks {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static inline final SWING_SAMPLES:Int = 12;

  /** Head members that move with Z: the spindle package and the Z axis's translating members. */
  static function head(id:String):Bool
    return id.startsWith("spindle/")
      || (id.startsWith("zAxis/") && MillZAxis.isTranslating(id.removePrefix("zAxis/")));

  static function turretSide(id:String):Bool return id.startsWith("turret/")
    || id.startsWith("turretTool");

  /** Exact intersection volume of each pair, skipping pairs whose boxes are apart. */
  static function clashes(a:MachineAssembly, state:AssemblyState, cache:PosedParts, first:Array<String>,
      second:Array<String>):Array<String> {
    final rows:Map<String, MachineComponent> = [for (row in a.components()) row.id => row.component];
    final out:Array<String> = [];
    for (p in first) {
      for (q in second) {
        final cp = rows.get(p);
        final cq = rows.get(q);
        if (cp == null || cq == null) throw 'Missing component for $p/$q';
        final pa = state.worldPose(p);
        final qa = state.worldPose(q);
        if (PosedParts.apart(cache.box(cp, pa), cache.box(cq, qa), 0)) continue;
        final x = cache.posed(cp, pa);
        final y = cache.posed(cq, qa);
        final hit = x.intersect(y);
        final v = hit.volume();
        hit.close();
        x.close();
        y.close();
        if (v > 1e-3) out.push('$p/$q ($v mm³)');
      }
    }
    return out;
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final c = l.capacity;
    final a = DrillTapStudy.build(l);
    a.validate();
    final model = AssemblyModel("mm");
    a.addTo(model, "");
    final state = AssemblyState(model.definition("drill-tap-atc"));
    final turret = MillToolTurret(l.turret);
    final exchange = -l.toolChangeHeight;
    final cache = PosedParts();
    final ids = [for (row in a.components()) row.id];
    final heads = ids.filter(head);
    final turrets = ids.filter(turretSide);
    function pose(z:Float, swing:Float, index:Float, release:Bool):Void {
      state.setJoint("zAxis/z", z);
      state.setJoint("turret/swing", swing);
      state.setJoint("turret/index", index);
      state.setJoint("spindle/drawbar-release", release ? MillDirectSpindle.DRAWBAR_STROKE : 0);
      state.setJoint("spindle/pistonRod-release", release ? MillDrawbarLayout.RELEASE_STROKE : 0);
      state.forwardKinematics();
    }

    // Exchange: swung in at the top of the working stroke, pocket 0 lies on the spindle axis at the gauge line.
    pose(exchange, turret.swingAngle, 0, false);
    final gauge = state.worldPose("spindle/spindle");
    final pocket = state.worldConnector("turret/disc", "pocket0");
    check(Math.abs(pocket.x - gauge.x) < 1e-6 && Math.abs(pocket.y - gauge.y) < 1e-6
      && Math.abs(pocket.z - gauge.z) < 1e-6,
      'Pocket 0 meets the spindle gauge line (${pocket.x - gauge.x}, ${pocket.y - gauge.y}, ${pocket.z - gauge.z})');
    check(Math.abs(gauge.z - (c.tableTop + c.noseMax)) < 1e-6, "Exchange is at the top of the working stroke");

    // Swinging in and out with the head at the exchange: the disc, carrier and parked tools clear the head and its tool.
    for (i in 0...SWING_SAMPLES + 1) {
      pose(exchange, turret.swingAngle * i / SWING_SAMPLES, 0, false);
      final hits = clashes(a, state, cache, turrets, heads);
      check(hits.length == 0,
        'Turret swing ${Math.round(i * 90 / SWING_SAMPLES)}° clears the head: ${hits.join(", ")}');
    }
    // Indexing with the spindle pulled off: the returned tool turns with the disc, so the spindle's own holder and tool
    // are not part of the head here; the disc and tools clear the rest of the head through a full turn.
    final unloaded = heads.filter(id -> id != "spindle/holder" && id != "spindle/tool" && id != "spindle/pullStud");
    for (step in 0...2 * turret.pockets) {
      pose(0, turret.swingAngle, step * Math.PI / turret.pockets, true);
      final hits = clashes(a, state, cache, turrets, unloaded);
      check(hits.length == 0, 'Index step $step clears the head: ${hits.join(", ")}');
    }
    // Parked: the head's whole Z stroke, sampled at every 20 mm, clears the turret and its tools.
    final stroke = c.zTravel + l.toolChangeHeight;
    final samples = Math.ceil(stroke / 20);
    for (i in 0...samples + 1) {
      pose(-stroke * i / samples, 0, 0, false);
      final hits = clashes(a, state, cache, turrets, heads);
      check(hits.length == 0, 'Parked turret clears the head at Z ${-stroke * i / samples}: ${hits.join(", ")}');
    }
    // Tools: neighbours clear each other in the pockets, and the longest hangs clear of the 4th-axis stack.
    pose(exchange, 0, 0, false);
    final tools = ids.filter(id -> id.startsWith("turretTool"));
    for (i in 0...tools.length - 1) {
      final hits = clashes(a, state, cache, [tools[i]], [tools[i + 1]]);
      check(hits.length == 0, 'Parked tools clear their neighbours: ${hits.join(", ")}');
    }
    final longest = l.tooling.longest();
    check(c.noseMax - longest.length >= l.stackTop + DrillTapLayout.CLEARANCE,
      'Parked ${longest.id} hangs clear of the 4th-axis stack');
    cache.close();

    // Sequence: every interlock rejects its unsafe state, and a change runs on the joints.
    final atc = DrillTapAtc(turret, l.toolChangeHeight, ["spindle"].concat([for (t in l.tooling.tools) t.id]),
      "spindle");
    function blank():TurretSignals return {
      spindleStopped: false,
      oriented: false,
      airPa: 0,
      clamped: false,
      released: false,
      toolPresent: false,
      swungIn: false,
      parked: false,
      indexed: false,
      zAtTarget: false,
      doorClosed: false,
      pocketOccupied: [for (_ in 0...turret.pockets) false]
    };
    function copy(s:TurretSignals):TurretSignals return {
      spindleStopped: s.spindleStopped,
      oriented: s.oriented,
      airPa: s.airPa,
      clamped: s.clamped,
      released: s.released,
      toolPresent: s.toolPresent,
      swungIn: s.swungIn,
      parked: s.parked,
      indexed: s.indexed,
      zAtTarget: s.zAtTarget,
      doorClosed: s.doorClosed,
      pocketOccupied: s.pocketOccupied.copy()
    };
    final timings:Array<{tool:String, seconds:Float, toolToToolSeconds:Float}> = [];
    var rejected = 0;
    for (next in ["T01", "T12"]) {
      final plan = atc.plan(next);
      var total = 0.0;
      var toolToTool = 0.0;
      check(plan.length == 9, 'A change to $next has nine steps');
      for (step in plan) {
        var nominal = blank();
        for (r in step.requires) nominal = r.holds(nominal);
        check(DrillTapAtc.interlock(step, nominal) == null, '${step.name}: proceeds when every interlock holds');
        for (r in step.requires) {
          final unsafe = r.breaks(copy(nominal));
          check(DrillTapAtc.interlock(step, unsafe) == r.name, '${step.name}: rejects "${r.name}"');
          rejected++;
        }
        // Apply the step to the joints and check the head against the turret at its end.
        final z:Null<Float> = step.z;
        final swing:Null<Float> = step.swing;
        final index:Null<Float> = step.index;
        final release:Null<Bool> = step.release;
        if (z != null) state.setJoint("zAxis/z", z);
        if (swing != null) state.setJoint("turret/swing", swing);
        if (index != null) state.setJoint("turret/index", index);
        if (release != null) {
          final open:Bool = release;
          state.setJoint("spindle/drawbar-release", open ? MillDirectSpindle.DRAWBAR_STROKE : 0);
          state.setJoint("spindle/pistonRod-release", open ? MillDrawbarLayout.RELEASE_STROKE : 0);
        }
        state.forwardKinematics();
        if (step.name == "clamp drawbar") {
          final p = state.worldConnector("turret/disc", 'pocket${atc.pocket(next)}');
          final g = state.worldPose("spindle/spindle");
          check(Math.abs(p.x - g.x) < 1e-6 && Math.abs(p.y - g.y) < 1e-6 && Math.abs(p.z - g.z) < 1e-6,
            '$next is clamped from its own pocket');
        }
        total += step.seconds;
        if (step.name != "stop and orient spindle") toolToTool += step.seconds;
      }
      atc.complete(next);
      check(state.joint("turret/swing") == 0 && state.joint("zAxis/z") == exchange,
        "The change ends parked at the exchange height");
      timings.push({tool: next, seconds: total, toolToToolSeconds: toolToTool});
      println('Tool change to $next: ${total.roundTo(2)} s with spindle stop, ${toolToTool.roundTo(2)} s tool to tool');
    }
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/atc.json", std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
      status: "DT5 turret envelope and sequence; swing cam, actuators and sensors not qualified",
      pockets: turret.pockets,
      pitchRadius: turret.pitchRadius,
      swingDegrees: turret.swingAngle * 180 / Math.PI,
      exchangeAboveTable: c.noseMax,
      pullOut: l.toolChangeHeight,
      timings: timings,
      interlocksRejected: rejected,
      assertions: assertions
    }), "  ")).unwrap();
    println('Drill-tap turret: $assertions assertions, $rejected interlock rejections');
  }
}
