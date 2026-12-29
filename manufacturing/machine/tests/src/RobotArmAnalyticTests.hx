import TrajectoryCore;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.IndustrialArmClass;
import materia.machine.testing.RobotArmFixture;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.path.PoseMath;
import materia.motion.robot.EaikKinematics;
import materia.motion.robot.ManipulatorKinematics;
import materia.robot.manipulation.Manipulator;

/** Authored mechanisms and production limits; no supplied OPW parameters. */
class RobotArmAnalyticTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function runAssembly(authored:materia.machine.assembly.MachineAssembly, label:String):Void {
    authored.check().throwIfErrors();
    // Round-trip through the saved scene codec, which resolves materials and
    // fills mesh inertia exactly as a generated project does before bridging.
    final scene =
      materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(AssemblyPreview.scene(authored,
      "industrial-analytic")));
    if (scene.assemblyDefinition == null) throw "Authored arm has no definition";
    final converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final model = converted.model;
    final flanges = [for (frame in model.frames) if (frame.name == "toolFlange robot flange") frame];
    check(flanges.length == 1, "Authored arm must export exactly one tool flange");
    final arm = Manipulator(model, model.links[0].id, flanges[0].id);
    check(arm.group.count() == 6, "Industrial arm must compile to six joints");
    final analytic = EaikKinematics(arm);
    final numeric = ManipulatorKinematics(arm);
    final eaik = materia.motion.robot.EaikChain(arm);
    final eaikLabels = materia.motion.robot.EaikConfiguration(eaik);
    final seen = [for (_ in 0...8) false];
    var complete = 0;
    var maximum = 0;
    var pinsChecked = false;
    final labels = [
      "front/up/no-flip",
      "front/down/no-flip",
      "back/up/no-flip",
      "back/down/no-flip",
      "front/up/flip",
      "front/down/flip",
      "back/up/flip",
      "back/down/flip"
    ];
    for (sample in 0...1000) {
      final q = [for (joint in 0...6) {
        final bounds = arm.group.limitsOf(joint);
        final fraction = 0.5 + 0.45 * Math.sin((sample + 1) * (joint + 1) * 1.61803398875);
        bounds.lower + fraction * (bounds.upper - bounds.lower);
      }];
      final target = numeric.forward(q);
      check(PoseMath.distance(analytic.forward(q), target) < 1e-6 && PoseMath.angle(analytic.forward(q), target) < 1e-6,
        'Model-derived FK disagrees for $label, sample $sample');
      final slots = [for (_ in 0...8) false];
      var original = false;
      final branches = analytic.branches(target, q);
      final exact = MotionKitNative.mk_eaik_inverse(eaik.solver, eaik.localTarget(target, q), 32);
      check(exact.status == TrajectoryCoreConstants.MK_OK && exact.out_count > 0,
        "Production EAIK compiled-chain inverse");
      var eaikOriginal = false;
      for (i in 0...exact.out_count) {
        final raw = exact.out_solutions[i];
        final joints = [for (j in 0...6) raw.get_joints(j)];
        final fullJoints = q.copy();
        for (j in 0...6) fullJoints[eaik.armIndices[j]] = joints[j];
        final actual = numeric.forward(fullJoints);
        check(PoseMath.distance(actual, target) < 1e-9 && PoseMath.angle(actual, target) < 1e-9,
          "Production EAIK independent compiled FK");
        var same = true;
        for (j in 0...6) {
          if (Math.abs(Math.atan2(Math.sin(joints[j] - q[j]),
            Math.cos(joints[j] - q[j]))) > 1e-9) {
            same = false;
          }
        }
        eaikOriginal = eaikOriginal || same;
      }
      check(eaikOriginal, "Production EAIK contains original branch");
      for (branch in branches) {
        check(branch.configuration != null, "Every industrial solution needs a label");
        final configuration:SixAxisConfiguration = branch.configuration ?? throw Exception("Missing configuration");
        check(configuration.shoulder + "/" + configuration.elbow + "/" + configuration.wrist == labels[branch.branch],
          "Industrial branch label convention");
        check(configuration.accepts(SixAxisConfiguration.of("EAIK", branch.branch, branch.q)),
          "Industrial physical turn labels match joint coordinates");
        check(eaikLabels.branch(branch.q) == branch.branch, "EAIK native and Haxe geometric labels agree");
        final actual = numeric.forward(branch.q);
        check(PoseMath.distance(actual, target) < 1e-6 && PoseMath.angle(actual, target) < 1e-6,
          "Every returned branch passes independent model FK");
        var same = true;
        for (joint in 0...6) {
          final bounds = arm.group.limitsOf(joint);
          check(branch.q[joint] >= bounds.lower - 1e-10 && branch.q[joint] <= bounds.upper + 1e-10,
            "Every solution respects authored limits");
          if (Math.abs(branch.q[joint] - q[joint]) > 1e-5) same = false;
        }
        original = original || same;
        slots[branch.branch] = true;
        seen[branch.branch] = true;
      }
      check(original, 'Industrial inverse lost authored joints at sample $sample');
      final count = [for (slot in slots) if (slot) slot].length;
      maximum = Math.max(maximum, count).toInt();
      if (count == 8) {
        complete++;
        if (!pinsChecked) {
          for (slot in 0...8) {
            final source = [for (branch in branches) if (branch.branch == slot) branch][0];
            final pin:SixAxisConfiguration = source.configuration ?? throw Exception("Missing configuration");
            final request = materia.motion.kinematics.PathRequest([0.0, 1.0],
              [target, target],
              source.q,
              materia.motion.kinematics.IkTolerance(1e-6, 1e-6),
              [for (_ in 0...6) 1.0],
              [for (_ in 0...6) 1.0]);
            final problem = materia.motion.robot.CandidateProblem(arm,
              request,
              materia.motion.robot.CandidateProblem.CandidateSamplingOptions(1, 1, 1, true, {configuration: pin}));
            check(problem.family == "EAIK", "Authored industrial ladder must use the analytic backend");
            for (layer in problem.samples) {
              check(layer.candidates.length > 0, 'Authored configuration pin lost slot $slot');
              for (candidate in layer.candidates) {
                check(pin.accepts(candidate.configuration),
                  "Authored pinned candidates preserve labels and physical turns");
              }
            }
            final selected = materia.motion.robot.StructuredLadder.search(problem);
            check(selected.diagnostic == null, "Every authored configuration pin selects a complete route");
            final refiner = materia.motion.robot.AnalyticPathRefiner(arm, problem, selected);
            check(pin.accepts(refiner.sample(0.5, target, materia.motion.path.OrientationPolicy.Fixed,
              source.q).configuration),
              "Every authored configuration pin survives native sampling, selection and refinement");
          }
          pinsChecked = true;
        }
      }
    }
    println('6R $label: 1000 round trips, slots=${seen}, max=$maximum, eight-branch targets=$complete');
    check([for (slot in seen) if (slot) slot].length == 8,
      "All eight industrial branches must be reachable within authored limits");
    check(complete > 0, "An authored target must expose all eight labelled solutions within real limits");
  }
  public static function main():Void {
    for (cls in [Reach700, Reach900, Reach1300]) runAssembly(RobotArmFixture(false, null, cls), '$cls');
    for (cls in [
      materia.machine.robotics.CobotClass.Reach500,
      materia.machine.robotics.CobotClass.Reach850,
      materia.machine.robotics.CobotClass.Reach900,
      materia.machine.robotics.CobotClass.Reach1300
    ]) {
      runAssembly(materia.machine.robotics.CobotArm(cls),
        '$cls');
    }
    println("Production EAIK all-size RobotArm/Cobot acceptance passed");
  }
}
