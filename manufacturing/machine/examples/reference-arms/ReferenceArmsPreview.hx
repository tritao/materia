import materia.assembly.AssemblyFrames;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.path.PoseMath;
import materia.motion.robot.ManipulatorKinematics;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;

class ReferenceArmsPreview {
  static final ROOT:String = ReferenceAssetLocation.DIRECTORY + "/";
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--slow-preview")) {
      BrakedReferencePreview.slowMove();
      return;
    }
    if (std.process.Environment.arguments().contains("--braked-preview")) {
      BrakedReferencePreview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--passive-dynamics")) {
      PassiveDynamicsReview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--manufacturer-checks")) {
      CommercialManufacturerChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--frozen-control")) {
      FrozenReferenceControl.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--arm-design")) {
      ArmDesignReview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--original-review")) {
      OriginalArmReview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--registration-previews")) {
      CellRegistration.previews();
      return;
    }
    if (std.process.Environment.arguments().contains("--registration-properties")) {
      CellRegistration.properties();
      return;
    }
    if (std.process.Environment.arguments().contains("--registration")) {
      CellRegistration.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--comparison")) {
      ComparisonReview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--straight-clearance")) {
      StraightCurveReview.run();
      return;
    }
    if (std.process.Environment.arguments().contains("--straight-boundaries")) {
      StraightBoundaryReview.run();
      return;
    }
    var models = [for (arg in std.process.Environment.arguments()) if (!arg.startsWith("--")) arg];
    if (models.length == 0) models = ["ur5e", "fairino5_v6"];
    for (id in models) {
      check(std.regex.Regex.compile("^[a-zA-Z0-9_]+$").unwrap().isMatch(id), "Invalid model ID");
      final source = ReferenceRobot(ROOT + id);
      std.fs.Files.writeText(ROOT + id + "/" + id + ".wrist-interfaces.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          model: id,
          catalogSha256: source.manifest.wristInterfaceCatalogSha256,
          profiles: source.wristInterfaces,
          selection: "No hardware revision or power-rating edition automatically selected"
        }),
        "  ")).unwrap();
      // Exercise the exact saved format consumed by the application.
      final bytes = SceneArtifact.encode(source.scene);
      std.fs.Files.write(ROOT + id + "/" + id + ".scene", bytes).unwrap();
      std.fs.Files.write(ROOT + id + "/" + id + ".mtrg", bytes).unwrap();
      final scene = SceneArtifact.decode(bytes);
      final converted = AssemblySimulationBridge.toRobotModel(SceneDefinitions.of(scene),
        AssemblyPhysicalPartView.fromSceneArtifact(scene));
      var expectedMass = 0.001;
      var expectedCollisions = 0;
      for (link in source.manifest.links) {
        if (link.visuals.length > 0) {
          expectedMass += link.massKg ?? throw "Reference link has no mass: " + link.id;
          expectedCollisions += link.collisions.length;
        }
      }
      var mass = 0.0;
      var collisions = 0;
      for (link in converted.model.links) {
        mass += link.mass;
        collisions += link.collisionShapes.length;
      }
      check(converted.model.links.length == 7, "Visual materials must retain seven physical links");
      check(Math.abs(mass - expectedMass) < 1e-8, "Visual materials must not duplicate mass");
      check(collisions == expectedCollisions, "Visual materials must retain source collision pieces exactly once");
      final planningWindows:Array<String> = [];
      for (joint in converted.model.joints) {
        if (joint.type == materia.robot.model.JointType.Continuous) {
          // Analytic turn enumeration needs a finite study window. The saved source
          // scene retains a continuous joint with no invented mechanical stop.
          joint.limits.lower = -Math.PI;
          joint.limits.upper = Math.PI;
          joint.limits.assumptions.push({
            quantity: "position",
            label: "Reference comparison planning window +/-pi; continuous source joint"
          });
          planningWindows.push(joint.name);
        }
      }
      final frame = [for (f in converted.model.frames) if (f.name == source.tipOccurrence + " robot flange") f];
      check(frame.length == 1, "Reference needs exactly one tip frame");
      final arm = Manipulator(converted.model, converted.model.links[0].id, frame[0].id);
      check(arm.group.count() == 6, "Reference must compile to six moving joints");
      final numeric = ManipulatorKinematics(arm);
      final solver = ReferenceKinematics(arm);
      var roundTrips = 0;
      var maxBranches = 0;
      var numericFallbacks = 0;
      final state = materia.cad.modeling.AssemblyState(SceneDefinitions.of(scene));
      final moving = [for (j in source.manifest.joints) if (j.type != "fixed") j];
      for (sample in 0...source.manifest.probes.length) {
        final probe = source.manifest.probes[sample];
        final q = probe.q;
        for (i in 0...6) state.setJoint(moving[i].id, q[i]);
        for (link in source.manifest.links) {
          final actual = source.linkPose(state, link.id);
          final expected = [for (row in probe.links) if (row.id == link.id) row.pose][0];
          final point = AssemblyFrames.transformPoint(actual, 0.017, -0.011, 0.007);
          final wanted = AssemblyFrames.transformPoint(expected, 0.017, -0.011, 0.007);
          check(Math.abs(point.x - wanted.x) < 1e-8
            && Math.abs(point.y - wanted.y) < 1e-8 && Math.abs(point.z - wanted.z) < 1e-8,
            '$id: source URDF joint jog differs for ${link.id}');
          final a = AssemblyFrames.toRotationMatrix(actual);
          final b = AssemblyFrames.toRotationMatrix(expected);
          for (i in 0...9) check(Math.abs(a[i] - b[i]) < 1e-8, "Source link orientation differs");
        }
        final target = numeric.forward(q);
        final f = source.manifest.flangeOffset == null ? probe.tip : AssemblyFrames.compose(probe.tip,
          source.manifest.flangeOffset);
        final independent = materia.spatial.Transform3(f.x, f.y, f.z, f.qx, f.qy, f.qz, f.qw);
        check(PoseMath.distance(target, independent) < 1e-8 && PoseMath.angle(target, independent) < 1e-7,
          '$id: source URDF FK differs at sample $sample');
        final candidates:Array<materia.motion.robot.AnalyticIk.AnalyticBranch> = solver.exact?.branches(target,
          q) ?? [];
        if (candidates.length == 0) {
          final seed = [for (i in 0...6) q[i] + 0.025 * Math.sin(i + 1)];
          final solved = solver.solvePose(target, seed, materia.motion.kinematics.IkTolerance(1e-6, 1e-6, 400, 0.005));
          if (solved == null) throw '$id: analytic and numerical inverse lost sample $sample: ${solver.lastFailure}';
          final pose = numeric.forward(solved);
          check(PoseMath.distance(target, pose) < 1e-6 && PoseMath.angle(target, pose) < 1e-6,
            "Numerical fallback fails FK");
          for (i in 0...6) {
            final bounds = arm.group.limitsOf(i);
            check(solved[i] >= bounds.lower - 1e-8 && solved[i] <= bounds.upper + 1e-8,
              "Numerical fallback violates limits");
          }
          numericFallbacks++;
        }
        maxBranches = Math.max(maxBranches, candidates.length).toInt();
        for (candidate in candidates) {
          final pose = numeric.forward(candidate.q);
          check(PoseMath.distance(target, pose) < 1e-6 && PoseMath.angle(target, pose) < 1e-6,
            "IK branch fails independent compiled FK");
          for (i in 0...6) {
            final bounds = arm.group.limitsOf(i);
            check(candidate.q[i] >= bounds.lower - 1e-8 && candidate.q[i] <= bounds.upper + 1e-8,
              "IK branch violates limits");
          }
        }
        roundTrips++;
      }
      final report = {
        model: id,
        roundTrips: roundTrips,
        maxBranches: maxBranches,
        solver: solver.exact == null ? "numeric-fallback" : "EAIK with numerical fallback",
        unsupportedDiagnostic: solver.unsupportedDiagnostic,
        numericFallbacks: numericFallbacks,
        continuousPlanningWindows: planningWindows,
        sceneBytes: bytes.length,
        tipStatus: source.manifest.tipStatus,
        hardwareConnected: false
      };
      std.fs.Files.writeText(ROOT + id + "/validation.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
      println(materia.project.CanonicalJson.write(report));
      if (std.process.Environment.arguments().contains("--cartesian")) ReferenceCartesianReview.run(id);
      final review = ReferenceArmsProject.artifact(id);
      std.fs.Files.write(ROOT + id + "/" + id + "-review.mtrg", review).unwrap();
    }
  }
}
