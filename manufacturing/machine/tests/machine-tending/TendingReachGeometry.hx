import TendingCyclePlan.TendingTransferRequest;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingReach.TendingReachRequest;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.robotics.CobotArm;
import materia.motion.kinematics.PathRequest;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseSampling;
import materia.motion.path.PoseWaypoint;
import materia.motion.robot.HandlingPlanRunner;
import materia.motion.robot.JointMargins;
import materia.motion.robot.JointMotionPolicy;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

typedef ReachPlacementCandidate = {
  var height:Float;
  var baseXOffset:Float;
  var baseYOffset:Float;
}

typedef TrayHandlingProjection = {
  var radius:Float;
  var minimumZ:Float;
}

/** One reversible route must be clear in each physical state in which it is used. */
class ReachReuseFailure extends Exception {
  public function new(public final reason:String) {
    super("Saved reach cannot be reused: " + reason);
  }
  override public function toString():String return "Saved reach cannot be reused: " + reason;
}

class ReachProfileComplete extends Exception {
  public function new() super("Reach setup probe complete");
}

/** Pure pose, margin, key, tray-spacing and placement-grid helpers for `TendingReach`. */
class TendingReachGeometry {
  public static inline final MIN_JOINT_MARGIN:Float = 0.1;
  public static inline final LOOK_TILT:Float = 0.20;

  /** Opt-in diagnostics: distinguish cumulative VM allocations, retained heap and OS RSS. */
  public static function memory(stage:String):Void {
    if (!std.process.Environment.arguments().contains("--profile-memory")) return;
    #if (haxeon || hl)
    println("Reach memory " + materia.project.CanonicalJson.write({
      stage: stage,
      time: std.time.Clock.unixTime(),
      heapBytes: std.memory.Collector.heapBytes().toFloat(),
      allocatedBytes: std.memory.Collector.allocatedBytes().toFloat(),
      collections: std.memory.Collector.collections().toFloat(),
      sinceCollection: std.memory.Collector.allocatedBytesSinceCollection().toFloat(),
      triggerBytes: std.memory.Collector.triggerBytes().toFloat()
    }));
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--profile-census=")) {
        std.memory.Collector.writeCensus(arg.removePrefix("--profile-census="));
      }
    }
    #end
    _ = std.io.Stdio.stdout().flush();
  }

  /** Project the real tool at each grasp. Only parts near the pocket hardware
   * constrain pitch; their complete projection conservatively covers the jaw sweep.
   * A radial bound permits any roll without reaching a neighbouring blank.
   */
  public static function traySpacing(scene:materia.project.SceneArtifact.SceneArtifactData,
      physical:AssemblyPhysicalData,
      spec:materia.machine.robotics.ParallelGripperSpec,
      grasp:AssemblyFrame,
      tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>):{
        x:Float,
        y:Float
      } {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Tray sizing needs the tool's assembly definition";
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(definition);
    final allowance = CollisionClearance.MARGIN * 1000 + TendingReach.TRAY_PLACEMENT_ALLOWANCE_MM;
    final hardwareTop = BenchMill.STOCK_HEIGHT + allowance;
    var radius = 0.0;
    for (tool in tools) {
      final projections = Map<String, TrayHandlingProjection>();
      for (closed in [false, true]) {
        final travel = closed ? (spec.maximumPartWidth() - spec.expectedPartWidth) / 2 : 0.0;
        final sensors = flat.sensors;
        if (sensors == null) throw "Tray sizing lost its flattened sensors";
        for (jaw in tools) {
          final switches = [for (sensor in sensors) if (sensor.id == jaw.sensor) sensor];
          if (switches.length != 1 || switches[0].joint == null) throw "Tray sizing lost its typed jaw joint switch";
          state.setJoint(switches[0].joint, travel);
        }
        final placement = AssemblyFrames.compose(grasp,
          AssemblyFrames.inverse(state.worldConnector(tool.contact.occurrence, tool.contact.connector)));
        for (occurrence in flat.occurrences) {
          if (tool.members.contains(occurrence.id)) {
            final part = [for (part in physical.parts) if (part.id == occurrence.definition) part][0];
            final hull = part.collisionHull;
            if (hull == null) throw 'Tray sizing lost the hull for ${occurrence.id}';
            final pose = AssemblyFrames.compose(placement, state.worldPose(occurrence.id));
            var minimumZ = Math.POSITIVE_INFINITY, projected = 0.0;
            for (vertex in 0...(hull.length / 3).toInt()) {
              final point = AssemblyFrames.transformPoint(pose, hull[3 * vertex], hull[3 * vertex + 1],
                hull[3 * vertex + 2]);
              minimumZ = Math.min(minimumZ, point.z);
              projected = Math.max(projected, Math.sqrt(point.x * point.x + point.y * point.y));
            }
            final previous = projections.get(occurrence.id);
            projections.set(occurrence.id, {
              radius: previous == null ? projected : Math.max(previous.radius, projected),
              minimumZ: previous == null ? minimumZ : Math.min(previous.minimumZ, minimumZ)
            });
          }
        }
      }
      // The jaws translate affinely. Endpoint bounds enclose their whole
      // sweep, including a part that crosses the hardware-height plane.
      for (projection in projections) {
        if (projection.minimumZ <= hardwareTop) radius = Math.max(radius, projection.radius);
      }
    }
    if (!Math.isFinite(radius) || radius <= 0) throw "Tray sizing has no finite handling envelope";
    final neighbourX = BenchMill.STOCK_WIDTH / 2, neighbourY = BenchMill.STOCK_DEPTH / 2;
    return {
      x: Math.max(BenchMill.STOCK_WIDTH + PartTray.PAD_EDGE_WIDTH, radius + neighbourX + allowance),
      y: Math.max(BenchMill.STOCK_DEPTH + PartTray.PAD_EDGE_DEPTH, radius + neighbourY + allowance)
    };
  }

  /** The infeed blank the gripper grasps at `pose`, or null. */
  public static function trayStock(pose:TendingPose):Null<String> return switch pose {
    case At(Infeed(row, column), Contact): infeedBlank(row, column);
    case _: null;
  }

  public static function infeedBlank(row:Int, column:Int):String return 'infeedTray/blank-$row-$column';

  /**
   * Reorder existing design candidates only; a previous certificate cannot add a new placement.
   * A changed tool envelope can move the design grid: optionally try its nearest candidate first.
   */
  public static function prioritizePlacement(candidates:Array<ReachPlacementCandidate>,
      p:Null<AssemblyFrame>,
      d4:Float,
      baseY:Float,
      nearest:Bool = false):Bool {
    if (p == null) return false;
    for (value in [p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw]) {
      if (!Math.isFinite(value)) return false;
    }
    final rotation = AssemblyFrames.fromRotationMatrix(0, 0, 0, [0.0, 1, 0, -1, 0, 0, 0, 0, 1]);
    if (Math.abs(p.qx - rotation.qx) >= 1e-12 || Math.abs(p.qy - rotation.qy) >= 1e-12
      || Math.abs(p.qz - rotation.qz) >= 1e-12 || Math.abs(p.qw - rotation.qw) >= 1e-12) {
      return false;
    }
    var closest = -1;
    var closestDistance = Math.POSITIVE_INFINITY;
    for (index in 0...candidates.length) {
      final c = candidates[index];
      if (nearest) {
        final dx = p.x - d4 - c.baseXOffset;
        final dy = p.y - baseY - c.baseYOffset;
        final dz = p.z - c.height;
        final distance = dx * dx + dy * dy + dz * dz;
        if (distance < closestDistance) {
          closest = index;
          closestDistance = distance;
        }
      }
      if (Math.abs(p.x - d4 - c.baseXOffset) > 1e-6
        || Math.abs(p.y - baseY - c.baseYOffset) > 1e-6 || Math.abs(p.z - c.height) > 1e-6) {
        continue;
      }
      candidates.splice(index, 1);
      candidates.insert(0, c);
      return true;
    }
    if (closest >= 0) {
      final candidate = candidates[closest];
      candidates.splice(closest, 1);
      candidates.insert(0, candidate);
      return true;
    }
    return false;
  }

  /** A production edge owns its certificate, including cross-tool edges. */
  public static function certificateKey(request:TendingTransferRequest):String {
    final site = request.site;
    return '${request.role}/${site == null ? "" : TendingPoses.siteName(site)}@${request.tool}@${request.fromTool}'
      + '/${TendingPoses.name(request.from)}>${TendingPoses.name(request.to)}';
  }

  /** The vise end a vise-entry route serves. */
  public static function requestSite(request:TendingTransferRequest):TendingSite {
    final site = request.site;
    if (site == null || !TendingPoses.vise(site))
      throw 'A vise-entry route needs its vise end, not ${TendingPoses.name(request.to)}';
    return site;
  }

  /** The vise end a vise approach stands at. */
  public static function viseSite(pose:TendingPose):TendingSite return switch pose {
    case At(site, Approach) if (TendingPoses.vise(site)): site;
    case _: throw 'No vise approach: ${TendingPoses.name(pose)}';
  };

  /** The planner states of one tool's route to one vise end. */
  public static function viseSpaceKey(site:TendingSite, tool:String):String return TendingPoses.siteName(site) + "@"
    + tool;

  public static function toolRecord(tools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>,
      channel:String):materia.project.SceneArtifact.SceneArtifactRobotTool {
    final selected = [for (tool in tools) if (tool.channel == channel) tool];
    if (selected.length != 1) throw 'Reach needs one physical tool for channel "$channel"';
    return selected[0];
  }

  /** The poses past the outside staging on the doorway route to the vise, ending at a vise approach. */
  public static function transitWaypoint(pose:TendingPose):Bool return switch pose {
    case Guide(OutsideStaging): false;
    case Guide(_): true;
    case _: TendingPoses.viseApproach(pose);
  }

  public static function samePosition(a:Array<Float>, b:Array<Float>):Bool {
    if (a.length != b.length) return false;
    for (joint in 0...a.length) {
      if (a[joint] != b[joint]) return false;
    }
    return true;
  }

  public static function jointMargin(arm:Manipulator, q:Array<Float>):Float
    return JointMargins.normalized(arm, q, 6);

  /** Try the nearest winding first, then each legal single-joint full-turn alternative. Every path is still certified. */
  public static function equivalentTurns(arm:Manipulator, q:Array<Float>):Array<Array<Float>>
    return JointMargins.equivalentTurns(arm, q, MIN_JOINT_MARGIN);

  /** Rank equivalent revolute turns before certifying their actual bounded path. */
  public static function preferNearbyTurns(arm:Manipulator, q:Array<Float>, reference:Array<Float>):Void
    JointMargins.preferNearbyTurns(arm, q, reference, MIN_JOINT_MARGIN);

  public static function withinMargins(arm:Manipulator, q:Array<Float>):Bool
    return jointMargin(arm, q) >= MIN_JOINT_MARGIN && Math.abs(Math.sin(q[4])) >= 0.2;

  /** Endpoints can solve on branches that cannot follow the intervening Cartesian task. */
  public static function insertionFailure(arm:Manipulator, from:Array<Float>, to:Array<Float>):Null<String> {
    final solver = ManipulatorKinematics(arm, 1e-8);
    final tolerance = HandlingPlanRunner.gripperTolerance();
    final line = PoseLine(PoseWaypoint(solver.forward(from), tolerance.position, tolerance.orientation),
      PoseWaypoint(solver.forward(to), tolerance.position, tolerance.orientation),
      OrientationPolicy.Fixed,
      0.1,
      0.08);
    final path = PosePath(HandlingPlanRunner.FRAME, [line]);
    final pieces = PoseSampling.pieces(line,
      HandlingPlanRunner.CARTESIAN_RESOLUTION,
      HandlingPlanRunner.ANGULAR_RESOLUTION);
    final distances = [for (index in 0...pieces + 1) index == pieces ? path.length() : path.length() * index / pieces];
    final joints = arm.jointIndices();
    final policy = JointMotionPolicy.mission();
    final velocity = [
      for (index in 0...joints.length) policy.rates(arm.robot.joints[joints[index]].type,
        arm.group.limitsOf(index)).velocity
    ];
    final request = PathRequest(distances,
      [for (distance in distances) path.poseAt(distance)],
      from,
      tolerance,
      [for (_ in joints) HandlingPlanRunner.MAX_JOINT_JUMP],
      velocity,
      {maxCandidates: 48, freedoms: [for (_ in distances) OrientationPolicy.Fixed]});
    try {
      final curve = StructuredJointPathPlanner(arm).plan(path, request, true);
      for (q in curve.q) {
        if (!withinMargins(arm, q)) return "Cartesian insertion loses joint or wrist margin";
      }
    } catch (error:Exception) return '$error';
    return null;
  }

  /** View 0 looks straight down; views 1 to 4 tilt by LOOK_TILT about the tool's +X, -X, +Y and -Y. */
  public static function lookTilt(view:Int):Quat return switch view {
    case 0: Quat.identity();
    case 1: Quat.fromAxisAngle(Vec3(1, 0, 0), LOOK_TILT);
    case 2: Quat.fromAxisAngle(Vec3(1, 0, 0), -LOOK_TILT);
    case 3: Quat.fromAxisAngle(Vec3(0, 1, 0), LOOK_TILT);
    case 4: Quat.fromAxisAngle(Vec3(0, 1, 0), -LOOK_TILT);
    case _: throw 'No tending look view $view';
  };

  /**
   * The frame a request's tool offset must reach at tool roll `yaw`: the grasp orientation at its point, or, for a
   * camera look, that orientation tilted and moved back from the aim's centre along its view (+Z) by its distance.
   */
  public static function requestFrame(request:TendingReachRequest, grasp:AssemblyFrame, yaw:Float):AssemblyFrame {
    final aim = request.aim;
    if (aim == null) return graspFrame(request.point, grasp, yaw);
    final rotation = Quat.fromAxisAngle(Vec3(0, 0, 1), yaw)
      .multiply(Quat(grasp.qx, grasp.qy, grasp.qz, grasp.qw))
      .multiply(aim.tilt);
    final view = rotation.rotate(Vec3(0, 0, 1));
    return AssemblyFrame(aim.centre[0] - view.x * aim.distance, aim.centre[1] - view.y * aim.distance,
      aim.centre[2] - view.z * aim.distance, rotation.x, rotation.y, rotation.z, rotation.w);
  }

  public static function graspFrame(point:Array<Float>, grasp:AssemblyFrame, yaw:Float):AssemblyFrame {
    final roll = Quat.fromAxisAngle(Vec3(0, 0, 1), yaw);
    final rotation = roll.multiply(Quat(grasp.qx, grasp.qy, grasp.qz, grasp.qw));
    return AssemblyFrame(point[0], point[1], point[2], rotation.x, rotation.y, rotation.z, rotation.w);
  }

  /** Resolve the base-flange part frame created by the cell's fixed riser mate. */
  public static function mountedBaseFlange(arm:CobotArm, placement:AssemblyFrame):AssemblyFrame {
    final localPoses = arm.solvedPoses();
    final localBase = localPoses.get("baseFlange");
    if (localBase == null) throw "Cobot arm has no solved base flange";
    return AssemblyFrames.compose(placement, localBase);
  }

  public static function transform(frame:AssemblyFrame):Transform3 return Transform3.from(Vec3(frame.x / 1000,
    frame.y / 1000, frame.z / 1000),
    Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
