import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.testing.CoreXyPlotterFixture;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBelt.BeltWrap;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;

/** A pulley's coefficients on x and y: it turns `x * x + y * y` pitch radii per millimetre. */
private class PulleyTerm {

  public function new(public final id:String, public final x:Int, public final y:Int) {}
}

/** Geometry builds, belts and pulleys agree with the head's motion, and nothing collides. */
class CoreXyPlotterChecks {
  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-6):Void {
    if (!(Math.abs(actual - expected) <= tolerance)) throw '$message: expected $expected, got $actual';
  }

  /** Each pulley's angle per millimetre of x and of y, in pitch radii: its belt's side times the belt's heading along each axis. */
  static final TERMS:Array<PulleyTerm> = [
    PulleyTerm("pulleyA", 1, -1),
    PulleyTerm("idlerAFront", 1, -1),
    PulleyTerm("idlerARear", 1, -1),
    PulleyTerm("pulleyB", 1, 1),
    PulleyTerm("idlerBFront", 1, 1),
    PulleyTerm("idlerBRear", 1, 1),
    PulleyTerm("idlerAStart", 1, 0),
    PulleyTerm("idlerAEnd", -1, 0),
    PulleyTerm("idlerBStart", 1, 0),
    PulleyTerm("idlerBEnd", -1, 0)
  ];

  public static function run():Void {
    PosedParts.scope(posed -> {
      clearance = posed;
      runChecks();
    });
  }

  /** The members posed by this run, with their geometry built once each; closed when the run ends. */
  static var clearance:Null<PosedParts> = null;

  static function runChecks():Void {
    final scene = SceneArtifact.decode(CoreXyPlotterFixture.plotter());
    final definition = scene.assemblyDefinition;
    final plotter = CoreXyPlotterFixture();
    if (definition == null || definition.occurrences.length
      != plotter.components().length) {
      throw "CoreXY plotter preview has the wrong number of occurrences";
    }
    for (part in scene.parts) {
      if (part.volume == null
        || part.volume <= 0 || part.inertia == null) {
        throw 'CoreXY plotter part "${part.id}" has no mass properties';
      }
    }
    final prismatic = [for (joint in definition.joints) if ('${joint.type}' == "prismatic") joint.id];
    if (prismatic.join(",") != "y,x") throw 'CoreXY plotter should have prismatic joints y, x, got $prismatic';
    final turning = [for (joint in definition.joints) if ('${joint.type}' == "continuous") joint.id];
    if (turning.length
      != TERMS.length) {
      throw 'CoreXY plotter should have ${TERMS.length} turning pulleys, got $turning';
    }
    final motors =
      [for (entry in plotter.components()) if ((entry.component is materia.machine.motion.NemaStepper)) entry.id];
    if (motors.join(",") != "motorA,motorB") throw 'CoreXY plotter should have motors A and B, got $motors';

    // Every pulley follows its belt: one coupling per axis it sees, of the pulley's pitch radius.
    final radius = plotter.pulleyRadius;
    final couplings = definition.couplings;
    if (couplings == null) throw "CoreXY plotter has no couplings";
    var expectedCouplings = 0;
    for (term in TERMS) expectedCouplings += (term.x != 0 ? 1 : 0) + (term.y != 0 ? 1 : 0);
    if (couplings.length
      != expectedCouplings) {
      throw 'CoreXY plotter should have $expectedCouplings couplings, got ${couplings.length}';
    }
    for (coupling in couplings) {
      final drive = plotter.transmissionFor(coupling.id);
      if (drive == null || !switch drive.source {
        case TimingBelt(_, pulley), BeltIdler(_, pulley):
          pulley + "-turn" == coupling.target;
        default:
          false;
      }) {
        throw 'coupling ${coupling.id} should be the belt drive of its pulley';
      }
      near(Math.abs(coupling.ratio), 1 / radius, '${coupling.id} turns one pitch radius per radian', 1e-12);
    }
    final leaders = Map<String, Int>();
    for (coupling in couplings) {
      leaders.set(coupling.target,
        (leaders.exists(coupling.target) ? leaders.get(coupling.target) : 0) + 1);
    }
    for (term in TERMS) {
      final count = leaders.get(term.id + "-turn");
      final wanted = (term.x != 0 ? 1 : 0) + (term.y != 0 ? 1 : 0);
      if (count != wanted) throw '${term.id} should follow $wanted axes, got $count';
    }

    final model = AssemblyModel("mm");
    plotter.addTo(model, "");
    final state = AssemblyState(model.definition(CoreXyPlotterFixture.ASSEMBLY_ID));
    final base = state.worldPose("base");
    final baseSum = base.x + base.y + base.z;
    final travel = [[0.0, 0], [35, 35], [-35, 35], [35, -35], [-35, -35], [17.5, -22], [-33, 9]];
    for (at in travel) {
      state.setJoint("x", at[0]);
      state.setJoint("y", at[1]);
      state.forwardKinematics();
      final label = 'pen at ${at.join(", ")}';
      final tip = state.worldConnector("pen", "tip");
      near(tip.x, at[0], '$label, x', 1e-6);
      near(tip.y - at[1], -13, '$label, y (the pen sits 13 mm in front of the middle line of the gantry)', 1e-6);
      near(tip.z, CoreXyPlotterFixture.PEN_BASE, '$label, height', 1e-6);
      for (term in TERMS) {
        near(state.joint(term.id + "-turn"),
          (term.x * at[0] + term.y * at[1]) / radius,
          '$label: ${term.id}',
          1e-9);
      }
      near(state.joint("pulleyA-turn"), (at[0] - at[1]) / radius, '$label: motor A', 1e-9);
      near(state.joint("pulleyB-turn"), (at[0] + at[1]) / radius, '$label: motor B', 1e-9);
      near(state.worldPose("base").x + state.worldPose("base").y + state.worldPose("base").z,
        baseSum,
        "the base stays put",
        1e-9);
    }
    state.setJoint("x", 0);
    state.setJoint("y", 0);
    state.forwardKinematics();
    final home = state.worldConnector("pen", "tip");
    near(home.x, 0, "the pen is over the middle of the bed at home, x", 1e-9);

    // One motor alone moves the head diagonally; both together, along an axis.
    final a = 0.25 * radius;
    state.setJoint("x", radius * a / 2);
    state.setJoint("y", -radius * a / 2);
    state.forwardKinematics();
    near(state.joint("pulleyA-turn"), a, "motor A turned alone, motor A", 1e-9);
    near(state.joint("pulleyB-turn"), 0, "motor A turned alone leaves motor B still", 1e-9);
    near(state.worldConnector("pen", "tip").x - home.x,
      -(state.worldConnector("pen", "tip").y - home.y),
      "so the head moves along a diagonal",
      1e-9);

    for (letter in ["A", "B"]) {
      final belt = beltOf(plotter, "belt" + letter);
      near(belt.length, loopAt(plotter, letter, 25).length, 'belt $letter keeps its length as the gantry moves', 1e-9);
      final strands = belt.strands();
      near(Math.abs(strands[0].dx), 1, 'belt $letter: the clamped strand runs along X', 1e-9);
      near(strands[0].dy, 0, 'belt $letter: the clamped strand runs along X', 1e-9);
      near(Math.abs(strands[1].dy), 1, 'belt $letter: the strand from the gantry to the frame runs along Y', 1e-9);
      final moved = loopAt(plotter, letter, 25).strands();
      near(moved[1].length - strands[1].length, 25, 'belt $letter: the front strand lengthens with y', 1e-9);
      near(moved[4].length - strands[4].length, -25, 'belt $letter: the rear strand shortens with y', 1e-9);
      near(moved[0].length, strands[0].length, 'belt $letter: the gantry strand keeps its length', 1e-9);
    }
    for (letter in ["A", "B"]) {
      final belt = beltOf(plotter, "belt" + letter);
      final rest = belt.strands();
      final wrap = belt.wraps()[3];
      for (at in [[10.0, 0.0], [0.0, 20.0], [-15.0, 12.0]]) {
        final moved = loopAt(plotter, letter, at[1]).strands();
        final toPulley = (moved[0].length - at[0] * rest[0].dx) + moved[1].length + moved[2].length;
        final before = rest[0].length + rest[1].length + rest[2].length;
        final feed = -(toPulley - before);
        final turn = wrap.side * feed / radius;
        state.setJoint("x", at[0]);
        state.setJoint("y", at[1]);
        state.forwardKinematics();
        near(state.joint("pulley" + letter + "-turn"),
          turn,
          'belt $letter: motor pulley follows the belt feed at ${at.join(", ")}',
          1e-9);
      }
    }

    // Parts of the moving gantry and carriage clear the frame at the corners of travel.
    final gantry = [
      "blockYLeft",
      "blockYRight",
      "bracketLeft",
      "bracketRight",
      "crossbar",
      "railX",
      "idlerAStartPin",
      "idlerAEndPin",
      "idlerBStartPin",
      "idlerBEndPin"
    ];
    final carriage = ["blockX", "carriagePlate", "clamp", "pen"];
    final frame = [
      "base",
      "railYLeft",
      "railYRight",
      "motorA",
      "motorB",
      "pulleyA",
      "pulleyB",
      "idlerAFront",
      "idlerARear",
      "idlerBFront",
      "idlerBRear",
      "idlerAFrontPin",
      "idlerARearPin",
      "idlerBFrontPin",
      "idlerBRearPin"
    ];
    for (at in [[35.0, 35], [-35.0, 35], [35.0, -35], [-35.0, -35], [0.0, 0.0]]) {
      checkClear(plotter, state, at, gantry.concat(carriage), frame);
      checkClear(plotter, state, at, carriage, gantry.filter(id -> id != "railX"));
    }
    for (pair in [["railYLeft", "blockYLeft"], ["railX", "blockX"]]) {
      final rail = [for (entry in plotter.components()) if (entry.id == pair[0]) cast(entry.component,
        materia.machine.motion.LinearRail)][0];
      final reach = rail.spec.railEndMargin + rail.spec.blockLength / 2;
      for (at in [[35.0, 35], [-35.0, -35]]) {
        state.setJoint("x", at[0]);
        state.setJoint("y", at[1]);
        state.forwardKinematics();
        final local = AssemblyFrames.compose(AssemblyFrames.inverse(state.worldPose(pair[0])),
          state.worldPose(pair[1]));
        near(local.x, 0, '${pair[1]} centred on ${pair[0]}', 1e-6);
        near(local.y, 0, '${pair[1]} seated on ${pair[0]}', 1e-6);
        if (!(local.z >= reach - 1e-6 && local.z <= rail.length - reach + 1e-6)) throw '${pair[1]} runs off ${pair[0]}';
      }
    }
    if (!(plotter.axisOvertravel("x") > 0
      && plotter.axisOvertravel("y") > 0)) {
      throw "each axis has room past its travel";
    }

    // At home each belt is clamped by the carriage's pad on exactly its one strand, and clear of everything else.
    final clamp = 24.0 * 1.38 * CoreXyPlotterFixture.BELT_WIDTH;
    for (letter in ["A", "B"]) {
      near(overlap(plotter, state, [0, 0], "belt" + letter, "clamp"),
        clamp,
        'the clamp holds belt $letter\'s one strand',
        0.5);
      for (other in [
        "base",
        "motorA",
        "motorB",
        "bracketLeft",
        "bracketRight",
        "crossbar",
        "carriagePlate",
        "blockX",
        "railX",
        "pen",
        "idlerAStartPin",
        "idlerAEndPin",
        "idlerBStartPin",
        "idlerBEndPin"
      ]) {
        if (overlap(plotter,
          state,
          [0, 0],
          "belt" + letter,
          other) > 1e-3) {
          throw 'belt $letter runs through $other';
        }
      }
    }
    final mass = plotter.massProperties().mass;
    println('corexy plotter: ${scene.parts.length} definitions, ${definition.occurrences.length} occurrences, '
      + '${plotter.billOfMaterials().lines().length} BOM lines, ${mass.roundTo(2)} kg, pulley radius ${radius.roundTo(3)} mm');
  }

  static function beltOf(plotter:CoreXyPlotterFixture, id:String):TimingBelt {
    for (entry in plotter.components()) {
      if (entry.id == id) {
        return cast(entry.component, TimingBelt);
      }
    }
    throw 'CoreXY plotter has no member "$id"';
  }

  /** Belt `letter`'s loop with the gantry's idlers at `y`, the frame's where they are. */
  static function loopAt(plotter:CoreXyPlotterFixture, letter:String, y:Float):TimingBelt {
    final wraps = beltOf(plotter, "belt" + letter).wraps().copy();
    for (index in 0...2) {
      wraps[index] = BeltWrap(wraps[index].x,
        wraps[index].y + y,
        wraps[index].radius,
        wraps[index].side);
    }
    return TimingBelt(GT2, CoreXyPlotterFixture.BELT_WIDTH, wraps);
  }

  /** No member of `moving` intersects a member of `others` at the pen's position `at`. */
  static function checkClear(plotter:CoreXyPlotterFixture,
      state:AssemblyState,
      at:Array<Float>,
      moving:Array<String>,
      others:Array<String>):Void {
    moveTo(state, at);
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    active.checkClear(plotter,
      state,
      "CoreXY plotter",
      moving,
      others,
      (a, b, volume) -> '$a collides with $b at ${at.join(", ")}: ${Math.round(volume)} mm³');
  }

  static function moveTo(state:AssemblyState, at:Array<Float>):Void {
    state.setJoint("x", at[0]);
    state.setJoint("y", at[1]);
    state.forwardKinematics();
  }

  static function overlap(plotter:CoreXyPlotterFixture, state:AssemblyState, at:Array<Float>, a:String,
      b:String):Float {
    moveTo(state, at);
    final active = clearance;
    if (active == null) throw "PosedParts scope is not initialized";
    return active.volume(plotter, state, "CoreXY plotter", a, b);
  }
}
