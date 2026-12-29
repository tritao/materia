import RackScenario.RackLayout;
import haxeon.animation.rig.HumanBone;
import materia.human.Mat4;

/**
 * Diagnostic: one rack-to-table layout with a hinge allowed together with a crouch or kneel, printing the arm's bend
 * plane around the moment it turns fastest. HUMANKIT_PROBE=hand,surface,half,yaw.
 */
class ArmFlipProbe {
  public static function run(spec:String):Void {
    final parts = spec.split(",");
    final envCharacter = std.process.Environment.variable("HUMANKIT_CHARACTER");
    final layout:RackLayout = {
      hand: parts[0],
      surface: Float.parse(parts[1].trim()).unwrapOr(Float.NaN),
      yaw: Float.parse(parts[3].trim()).unwrapOr(Float.NaN),
      surfaceHalf: Float.parse(parts[2].trim()).unwrapOr(Float.NaN),
      character: envCharacter ?? "quaternius-ual/ual-work.glb"
    };
    final scenario = RackScenario.build(true, layout);
    final worker = scenario.worker;
    worker.body.posture.hingeWithCrouch = true;
    final gate = JobGate(worker, scenario.session, scenario.limbs(), [scenario.rack, scenario.table]);
    final rows:Array<String> = [];
    var ticks = 0;
    final envSide = std.process.Environment.variable("PROBE_SIDE");
    final tracked = envSide ?? parts[0];
    final side = tracked == "left" ? "L" : "R";
    var before:Null<Array<Float>> = null;
    var lastRoot:Null<Array<Float>> = null;
    var lastHand:Null<Array<Float>> = null;
    var lastShoulder:Null<Array<Float>> = null;
    var worstRate = 0.0;
    var worstAt = -1;
    final rates:Array<Float> = [];
    while (!worker.currentJobDone() && ticks++ < 1500) {
      _ = std.io.Stdio.stderr().writeText('TICK ${ticks}\n');
      _ = std.io.Stdio.stderr().flush();
      scenario.tick();
      gate.sample();
      final pose = worker.body.character.pose;
      final shoulder = bonePos(pose, side == "L" ? HumanBone.UpperArmL : HumanBone.UpperArmR);
      final elbow = bonePos(pose, side == "L" ? HumanBone.ForearmL : HumanBone.ForearmR);
      final hand = bonePos(pose, side == "L" ? HumanBone.HandL : HumanBone.HandR);
      final upper = Mat4.subtract(shoulder, elbow);
      final lower = Mat4.subtract(hand, elbow);
      final angle = Math.acos(Math.max(
        -1.0,
        Math.min(1.0, Mat4.dot(upper, lower) / Math.max(1e-9, len(upper) * len(lower))))) * 180.0 / Math.PI;
      final across = Mat4.cross(Mat4.subtract(elbow, shoulder), lower);
      final normal = angle < 175.0 && len(across) > 1e-9 ? Mat4.normalize(across) : null;
      var rate = 0.0;
      if (normal != null && before != null) {
        rate = Math.acos(Math.max(-1.0,
          Math.min(1.0, Mat4.dot(normal, before)))) / 0.01;
      }
      before = normal;
      rates.push(rate);
      if (rate > worstRate) {
        worstRate = rate;
        worstAt = rows.length;
      }
      var handSpeed = 0.0;
      var shoulderSpeed = 0.0;
      if (lastHand != null && lastShoulder != null) {
        handSpeed = len(Mat4.subtract(hand, lastHand)) / 0.01;
        shoulderSpeed = len(Mat4.subtract(shoulder, lastShoulder)) / 0.01;
      }
      lastHand = hand;
      lastShoulder = shoulder;
      final travel = worker.body.rootTransform();
      final travelDirection = lastRoot == null ? 0.0 : Math.atan2(travel[13] - lastRoot[1], travel[12] - lastRoot[0]);
      final facingNow = Math.atan2(travel[1], travel[0]);
      final crab = (lastRoot == null
        || Math.abs(travel[13] - lastRoot[1]) + Math.abs(travel[12] - lastRoot[0]) < 1e-5)
        ? 0.0 : Math.atan2(Math.sin(travelDirection - facingNow),
        Math.cos(travelDirection - facingNow)) * 180.0 / Math.PI;
      lastRoot = [travel[12], travel[13]];
      var feetInfo = "";
      if (std.process.Environment.variable("PROBE_FEET") != null) {
        final footL = worker.body.toWorld(bonePos(pose, HumanBone.FootL));
        final footR = worker.body.toWorld(bonePos(pose, HumanBone.FootR));
        feetInfo =
          ' footL=${footL.map(f).join(",")} footR=${footR.map(f).join(",")} lock=${f(worker.body.footHold())} crab=${f(crab)}deg walking=${worker.body.walker.isWalking()} turning=${worker.body.walker.isTurning()} share=${f(worker.body.walker.stanceShare())}';
      }
      final spinePos = bonePos(pose, HumanBone.Spine);
      final pelvisPos = bonePos(pose, HumanBone.Pelvis);
      rows.push('$ticks ${worker.currentActionLabel()} crouch=${f(worker.body.crouchAmount())} kneel=${f(worker.body.kneelAmount())} hinge=${f(worker.body.character.spineHinge())} lean=${f(worker.body.character.spineLean())} elbow=${f(angle)}deg reach=${f(len(Mat4.subtract(hand, shoulder)))} handSpeed=${f(handSpeed)} shoulderSpeed=${f(shoulderSpeed)} clearance=${f(gate.clearance)} root=${f(worker.body.rootTransform()[12])},${f(worker.body.rootTransform()[13])} spineX=${f(spinePos[0])} pelvisX=${f(pelvisPos[0])} reachW=${f(worker.body.reachWeight(materia.human.HumanLimb.ArmL))}$feetInfo rate=${f(rate)} normal=${normal == null ? "-" : normal.map(f).join(",")} shoulder=${shoulder.map(f).join(",")} elbowPos=${elbow.map(f).join(",")} hand=${hand.map(f).join(",")}');
    }
    final failures:Array<String> = [];
    gate.check("probe", failures);
    println('GATE ${spec}: worst plane turn ${f(gate.worst().turn)} rad/s; ' + (failures.length
      == 0 ? "no failures" : failures.join(" | ")));
    println('PROBE ${spec}: job done=${worker.currentJobDone()} failure=${worker.currentJobFailure()} worst plane turn ${f(worstRate)} rad/s at row $worstAt of ${rows.length}');
    final parsedCentre = parts.length > 4 ? (switch Int.parse(parts[4].trim()) {
      case Ok(v): v;
      case Err(_): null;
    }) : null;
    final centre = parsedCentre != null ? parsedCentre - 1 : worstAt;
    for (row in (std.process.Environment.variable("PROBE_ALL") != null ? 0 : Math.max(0,
      centre - 60).toInt())...(std.process.Environment.variable("PROBE_ALL") != null
      ? rows.length : Math.min(rows.length,
      centre + 8).toInt())) {
      println(rows[row]);
    }
  }

  static function bonePos(pose:haxeon.animation.rig.HumanPose, bone:HumanBone):Array<Float> {
    final pos = pose.bonePosition(bone);
    if (pos == null) throw 'Missing bone position for $bone';
    return pos;
  }

  static function len(v:Array<Float>):Float return Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
  static function f(v:Float):Float return v.roundTo(3);
}
