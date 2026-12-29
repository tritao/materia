import materia.assembly.AssemblyDefinition;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.PoseMath;
import materia.project.SceneArtifact;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.json.JsonObject;
import std.text.StringBuilder;

/** Standalone arm diagnostics; no cell, trays, production plan or physical gripper. */
class ArmDesignReview {
  static final ROOT = ReferenceAssetLocation.DIRECTORY + "/arm-design";
  static function pose(p:Transform3):JsonObject return StudyReport.row([
    "x" => p.x,
    "y" => p.y,
    "z" => p.z,
    "qx" => p.qx,
    "qy" => p.qy,
    "qz" => p.qz,
    "qw" => p.qw
  ]);
  static function wanted(p:JsonObject):Transform3 {
    function n(name:String):Float return StudyInput.number(p, name);
    return Transform3(n("x"), n("y"), n("z"), n("qx"), n("qy"), n("qz"), n("qw"));
  }
  static function proof(clearance:materia.robot.collision.CollisionClearance, path:Array<Array<Float>>):JsonObject {
    final zeros = [for (q in path) [for (_ in q) 0.0]];
    final curve = materia.motion.planner.JointPathSamples([for (i in 0...path.length) i * 1.0],
      path,
      zeros,
      zeros);
    var review:Null<materia.motion.robot.JointCurveClearance> = null;
    try {
      review = materia.motion.robot.JointCurveClearance(clearance, curve, [for (_ in 0...curve.jointCount) 1e-6],
        false);
      final clear = review.check();
      return StudyReport.row([
        "clear" => clear,
        "queries" => review.queries,
        "failedSpan" => review.failedSpan,
        "witness" => review.failure,
        "error" => null
      ]);
    } catch (error:Exception) return StudyReport.row([
      "clear" => false,
      "error" => '$error',
      "queries" => review?.queries ?? 0
    ]);
  }
  public static function run():Void {
    final inputText = std.fs.Files.readText(ROOT + "/inputs.json").unwrap();
    final input = StudyInput.parse(inputText);
    final rows = StudyInput.rows(input, "models");
    final targets = StudyInput.rows(input, "targets");
    final tasks = StudyInput.rows(input, "paths");
    final moduleHash =
      std.crypto.Sha256.digest(std.fs.Files.read(std.process.Environment.programPath().toString()).unwrap());
    final moduleHex = StringBuilder();
    for (i in 0...moduleHash.length) moduleHex.append(std.text.Format.hex(moduleHash.get(i), 2));
    final dependencies = [for (name in ["ComparisonProject.hx", "ReferenceRobot.hx", "ReferenceKinematics.hx"]) {
      name: name,
      sha256: std.crypto.Sha256.digest(std.bytes.Bytes
        .ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY + "/../" + name).unwrap())).toHex()
    }];
    for (row in rows) {
      final id = StudyInput.text(row, "id");
      final raw = ComparisonProject.source(id);
      final sourceHash = ComparisonReview.fingerprint(raw);
      if (sourceHash != row.string("sourceFingerprint")) throw "Changed standalone source: " + id;
      final scene = ComparisonProject.withTool(raw);
      final definition:AssemblyDefinition = SceneDefinitions.of(scene);
      final converted = AssemblySimulationBridge.toRobotModel(definition,
        AssemblyPhysicalPartView.fromSceneArtifact(scene));
      final frames = [for (f in converted.model.frames) if (f.name.endsWith(" robot flange")) f];
      if (frames.length != 1) throw "Standalone arm needs one flange";
      final limits:Array<Array<Float>> = StudyInput.table(row, "limits");
      final moving = [for (j in converted.model.joints) if (j.type != materia.robot.model.JointType.Fixed) j];
      if (moving.length != 6) throw "Standalone arm needs six joints";
      for (i in 0...6) {
        moving[i].limits.lower = limits[i][0];
        moving[i].limits.upper = limits[i][1];
      }
      final arm = Manipulator(converted.model,
        converted.model.links[0].id,
        frames[0].id,
        Transform3.from(Vec3(0, 0, 0.15), Quat.identity()));
      final solver = ReferenceKinematics(arm);
      final tolerance = IkTolerance(1e-6, 1e-6, 400, 0.005);
      function bounded(q:Array<Float>):Bool {
        if (q == null || q.length != 6) return false;
        for (i in 0...6) {
          if (!Math.isFinite(q[i])
            || q[i] < limits[i][0] - 1e-9 || q[i] > limits[i][1] + 1e-9) {
            return false;
          }
        }
        return true;
      }
      final probes:Array<Array<Float>> = StudyInput.table(row, "probes");
      final builder = CollisionSceneBuilder(arm, probes[0], id, StudyInput.number(input, "collisionMarginMetres"));
      final clearance = builder.clearance(() -> materia.collision.native.NativeCollisionWorld());
      final observations:Array<JsonObject> = [];
      final queries:Array<JsonObject> = [];
      final paths:Array<JsonObject> = [];
      final wraps:Array<JsonObject> = [];
      var initial:Null<Array<Float>> = null;
      for (index in 0...probes.length) {
        final q = probes[index];
        if (!bounded(q)) throw "Invalid standalone probe";
        final p = solver.forward(q);
        final violation = clearance.violation(q);
        var ik:Null<JsonObject> = null;
        if (violation == null && initial == null) initial = q.copy();
        if (index % 4 == 0 && violation == null) {
          final seed = [for (i in 0...6) Math.max(limits[i][0], Math.min(limits[i][1], q[i] + 0.02 * Math.sin(i + 1)))];
          final solved = solver.solvePose(p, seed, tolerance);
          if (solved == null || !bounded(solved) || PoseMath.distance(solver.forward(solved),
            p) > 1e-6 || PoseMath.angle(solver.forward(solved),
            p) > 1e-6) {
            throw "Standalone reachable FK/IK regression: " + id + " probe " + index;
          }
          ik = StudyReport.row([
            "positionError" => PoseMath.distance(solver.forward(solved), p),
            "angleError" => PoseMath.angle(solver.forward(solved), p)
          ]);
        }
        observations.push(StudyReport.row([
          "q" => q,
          "tcp" => pose(p),
          "clear" => violation == null,
          "witness" => violation,
          "jacobian" => arm.tcpJacobian(q),
          "ik" => ik
        ]));
      }
      function candidates(target:Transform3, seed:Null<Array<Float>>):Array<Array<Float>> {
        final options:Array<Array<Float>> = solver.exact == null ? solver.sampleCandidates(target,
          8, tolerance) : [for (b in solver.exact.branches(target,
          seed ?? [0.0, 0.0, 0.0, 0.0, 0.0, 0.0])) b.q];
        if (options.length == 0) {
          final q = solver.solvePose(target, seed ?? [0.2, -0.8, 1.0, 0.1, -0.6, 0.2], tolerance);
          if (q != null) options.push(q);
        }
        return options;
      }
      for (target in targets) {
        final goal = wanted(StudyInput.object(target, "pose"));
        var selected:Null<Array<Float>> = null;
        var witness:Null<ClearanceViolation> = null;
        final options = candidates(goal, null);
        for (q in options) {
          if (bounded(q)) {
            if (PoseMath.distance(solver.forward(q),
              goal) > 1e-6 || PoseMath.angle(solver.forward(q), goal) > 1e-6) {
              throw "Standalone target IK residual";
            }
            witness = clearance.violation(q);
            if (witness == null) {
              selected = q;
              break;
            }
          }
        }
        queries.push(StudyReport.row([
          "id" => target.field("id"),
          "q" => selected,
          "clear" => selected != null,
          "witness" => witness,
          "reason" => if (selected
            != null) "clear_solution_found" else if (options.length == 0) "no_solution_found"
            else "no_clear_candidate_found"
        ]));
      }
      for (task in tasks) {
        final samples = StudyInput.rows(task, "poses");
        final path:Array<Array<Float>> = [];
        var failure:Null<JsonObject> = null;
        var maximumJump = 0.0;
        for (index in 0...samples.length) {
          final goal = wanted(samples[index]);
          final seed = path.length == 0 ? null : path[path.length - 1];
          final options = candidates(goal,
            seed);
          var chosen:Null<Array<Float>> = null;
          if (seed != null) {
            options.sort((a, b) -> {
              var da = 0.0, db = 0.0;
              for (i in 0...6) {
                da += (a[i] - seed[i]) * (a[i] - seed[i]);
                db += (b[i] - seed[i]) * (b[i] - seed[i]);
              }
              return if (da < db) -1 else if (da > db) 1 else 0;
            });
          }
          for (q in options) {
            if (bounded(q) && clearance.violation(q) == null) {
              chosen = q;
              break;
            }
          }
          if (chosen == null) {
            failure = StudyReport.row(["sample" => index, "reason" => "No clear IK candidate found"]);
            break;
          }
          if (PoseMath.distance(solver.forward(chosen),
            goal) > 1e-6 || PoseMath.angle(solver.forward(chosen), goal) > 1e-6) {
            throw "Standalone path IK residual";
          }
          if (seed != null) {
            for (i in 0...6) maximumJump = Math.max(maximumJump, Math.abs(chosen[i] - seed[i]));
          }
          path.push(chosen);
        }
        final continuous = failure == null ? proof(clearance,
          path) : StudyReport.row([
            "clear" => false,
            "error" => null
          ]);
        paths.push(StudyReport.row([
          "id" => task.field("id"),
          "path" => path,
          "complete" => failure == null,
          "failure" => failure,
          "maxJointStep" => maximumJump,
          "continuous" => continuous,
          "scope"
            => "Joint quintics through Cartesian knots; straight Cartesian motion between knots and timed dynamics are not certified"
        ]));
      }
      for (j in 0...6) {
        if (limits[j][1] - limits[j][0] >= 2 * Math.PI + 0.2) {
          final a = probes[0].copy();
          final b = a.copy();
          a[j] = limits[j][0] + 0.1;
          b[j] = a[j] + 2 * Math.PI;
          final pa = solver.forward(a);
          final pb = solver.forward(b);
          if (PoseMath.distance(pa, pb) > 1e-8 || PoseMath.angle(pa, pb) > 1e-7) throw "Joint periodicity regression";
          wraps.push(StudyReport.row([
            "joint" => j,
            "a" => a[j],
            "b" => b[j],
            "positionError" => PoseMath.distance(pa, pb),
            "angleError" => PoseMath.angle(pa, pb),
            "scope" => "FK equivalence only; not a clear full-turn path or harness permission"
          ]));
        }
      }
      clearance.world.dispose();
      if (initial == null) throw "No hull-clear standalone observation";
      final state = materia.cad.modeling.AssemblyState(definition);
      final joints = [for (j in definition.joints) if (j.type != "fixed") j];
      for (i in 0...6) state.setJoint(joints[i].id, initial[i]);
      scene.assemblyState = state.record();
      std.fs.Files.write(ROOT + "/" + id + ".mtrg", SceneArtifact.encode(scene)).unwrap();
      final result = {
        model: id,
        collisionMarginMetres: input.field("collisionMarginMetres"),
        sourceFingerprint: sourceHash,
        moduleSha256: moduleHex.toString(),
        dependencies: dependencies,
        inputSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(inputText)).toHex(),
        producerSha256: std.crypto.Sha256
          .digest(std.bytes.Bytes.ofString(std.fs.Files.readText(ReferenceAssetLocation.DIRECTORY
          + "/../ArmDesignReview.hx").unwrap())).toHex(),
        observations: observations,
        targets: queries,
        paths: paths,
        periodicity: wraps,
        numericFallbacks: solver.numericFallbacks,
        ikBackend: solver.exact == null ? "numeric_fallback" : "analytic_with_numeric_fallback",
        scope: "Standalone arm with common 40x40x150 mm tool box, configured margin, standard articulation exclusions. No fixtures, gripper, cell or hardware qualification."
      };
      std.fs.Files.writeText(ROOT + "/" + id + "-native.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(result), "  ")).unwrap();
      println(id + ": " + observations.length + " standalone probes; " + [for (q in queries) if (q.bool("clear")
        == true) q].length + "/" + queries.length + " target solutions; "
        + [for (p in paths) if (p.object("continuous")?.bool("clear")
        == true) p].length + "/" + paths.length + " continuous basic paths");
      _ = std.io.Stdio.stdout().flush();
    }
  }
}
