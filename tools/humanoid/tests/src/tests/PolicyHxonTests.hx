package tests;

import robotkit.policy.ObservationBuilder;
import robotkit.policy.PolicySpec;
import robotkit.policy.PolicySpec.ObservationTerm;
import robotkit.policy.PolicySpecHxon;
import robotkit.policy.VelocityReference.VelocityCommand;
import std.expression.Units;
import std.schema.HxonPath;

/** HXON policy specification tests: JSON parity, dimensional units, lossless edits, and structural rename. */
class PolicyHxonTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw new Exception("PolicyHxonTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 1e-12):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw new Exception('PolicyHxonTests failed ($message): expected $expected, got $actual');
  }

  static function g1JsonPath():String return Files.robotkit("policy/models/unitree-g1/policy.json");

  static function g1HxonPath():String return Files.robotkit("policy/models/unitree-g1/policy.hxon");

  static function floatArraysEqual(a:Array<Float>, b:Array<Float>, label:String, tolerance:Float = 1e-12):Void {
    check(a.length == b.length, '$label length: ${a.length} vs ${b.length}');
    for (i in 0...a.length) near(a[i], b[i], '$label[$i]', tolerance);
  }

  static function termsEqual(a:ObservationTerm, b:ObservationTerm, index:Int):Void {
    switch [a, b] {
      case [AngularVelocity(sa), AngularVelocity(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].angularVelocity');
      case [ProjectedGravity(sa), ProjectedGravity(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].projectedGravity');
      case [VelocityCommand(sa), VelocityCommand(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].velocityCommand');
      case [JointPosition(sa), JointPosition(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].jointPosition');
      case [JointVelocity(sa), JointVelocity(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].jointVelocity');
      case [LastAction(sa), LastAction(sb)]:
        floatArraysEqual(sa, sb, 'obs[$index].lastAction');
      case [GaitPhase(pa), GaitPhase(pb)]:
        near(pa, pb, 'obs[$index].gaitPhase.period');
      default:
        throw new Exception('PolicyHxonTests failed: observation term mismatch at index $index');
    }
  }

  static function unitreeG1Parity():Void {
    final jsonSpec = PolicySpec.load(g1JsonPath());
    final hxonSpec = PolicySpec.load(g1HxonPath());
    final hxonDoc = PolicySpecHxon.loadFile(g1HxonPath()).unwrap();

    check(hxonSpec.name == jsonSpec.name, "policy name parity");
    check(hxonSpec.model == jsonSpec.model, "model path parity");
    near(hxonSpec.controlPeriod, jsonSpec.controlPeriod, "controlPeriod parity");
    check(hxonSpec.historyLength == jsonSpec.historyLength, "historyLength parity");
    near(hxonSpec.actionScale, jsonSpec.actionScale, "actionScale parity");
    check(hxonSpec.observationInput == jsonSpec.observationInput, "observationInput parity");
    check(hxonSpec.actionOutput == jsonSpec.actionOutput, "actionOutput parity");

    // Provenance metadata parity
    var jsonSourceCount = 0;
    for (key => val in jsonSpec.source) {
      jsonSourceCount++;
      check(hxonSpec.source.get(key) == val, 'provenance "$key" parity');
    }
    var hxonSourceCount = 0;
    for (_ in hxonSpec.source.keys()) hxonSourceCount++;
    check(hxonSourceCount == jsonSourceCount, "provenance key count parity");

    // Joint ordering, defaultPose, kp, kd parity
    check(hxonSpec.joints.length == jsonSpec.joints.length && hxonSpec.joints.length == 12, "joint count parity");
    for (i in 0...jsonSpec.joints.length) check(hxonSpec.joints[i] == jsonSpec.joints[i], 'joint[$i] parity');
    floatArraysEqual(hxonSpec.defaultPose, jsonSpec.defaultPose, "defaultPose");
    floatArraysEqual(hxonSpec.kp, jsonSpec.kp, "kp");
    floatArraysEqual(hxonSpec.kd, jsonSpec.kd, "kd");

    // Observation layout parity
    check(hxonSpec.observation.length == jsonSpec.observation.length, "observation count parity");
    check(hxonSpec.observationSize() == jsonSpec.observationSize() && hxonSpec.observationSize() == 47,
      "observationSize parity");
    for (i in 0...jsonSpec.observation.length) termsEqual(hxonSpec.observation[i], jsonSpec.observation[i], i);

    // Recurrent state parity
    check(hxonSpec.recurrent.length == jsonSpec.recurrent.length, "recurrent count parity");
    for (i in 0...jsonSpec.recurrent.length) {
      check(hxonSpec.recurrent[i].input == jsonSpec.recurrent[i].input
        && hxonSpec.recurrent[i].output == jsonSpec.recurrent[i].output,
        'recurrent[$i] parity');
    }

    // IMU parity
    check(hxonSpec.imu.id == jsonSpec.imu.id && hxonSpec.imu.link == jsonSpec.imu.link, "imu id/link parity");
    floatArraysEqual(hxonSpec.imu.position, jsonSpec.imu.position, "imu.position");
    floatArraysEqual(hxonSpec.imu.rotation, jsonSpec.imu.rotation, "imu.rotation");

    // Hold parity (null for 12-DoF spec)
    check(hxonSpec.hold == null && jsonSpec.hold == null, "hold parity");

    // Command limits parity
    floatArraysEqual(hxonSpec.command.limit, jsonSpec.command.limit, "command.limit");
    floatArraysEqual(hxonSpec.command.acceleration, jsonSpec.command.acceleration, "command.acceleration");

    // Identical ObservationBuilder output
    final q = [for (i in 0...12) jsonSpec.defaultPose[i] + 0.01 * (i + 1)];
    final dq = [for (i in 0...12) 0.1 * (i + 1)];
    final lastAction = [for (i in 0...12) 0.5 - 0.1 * i];
    final observed:Observed = new Observed(q:,
      dq:,
      angularVelocity: [1.0, -2.0, 4.0],
      down: [0.0, 0.1, -0.99],
      command: new VelocityCommand(vx: 0.5, vy: -0.25, wz: 1.0),
      lastAction:,
      gaitTime: 0.2);
    final obsJson = new ObservationBuilder(jsonSpec).build(observed);
    final obsHxon = new ObservationBuilder(hxonSpec).build(observed);
    floatArraysEqual(obsHxon, obsJson, "ObservationBuilder output");

    // Verify PolicySpecHxon.loadFile matches PolicySpec.load
    check(hxonDoc.spec.joints.length == 12 && hxonDoc.spec.kp[3] == 150.0, "PolicySpecHxon.loadFile compiles");
  }

  static function dimensionalUnitsAndHoldSpec():Void {
    final source =
      '
policy "unit-test-biped" #a001 {
  model = "biped.onnx"
  control_period = period(50Hz)
  history_length = 2
  action_scale = 0.5

  joint "hip_left" #a101 {
    id = "joint/hip_l"
    default_pose = -15deg
    kp = 120Nm_rad
    kd = 3.5Nms_rad
  }

  joint "hip_right" #a102 {
    id = "joint/hip_r"
    default_pose = joint.hip_left.default_pose
    kp = joint.hip_left.kp
    kd = joint.hip_left.kd
  }

  observation "angular_velocity" #a201 { scale = [0.25] }
  observation "joint_position" #a202 {}
  observation "gait_phase" #a203 { period = 800ms }

  io #a301 {
    observation = "obs"
    action = "act"
  }

  imu "torso_imu" #a401 {
    link = "link/torso"
    x = 50mm
    y = -2cm
    z = 0.15m
  }

  hold #a501 {
    kp = 150Nm_rad
    kd = 5Nms_rad

    hold_pose "waist_yaw" #a511 {
      id = "joint/waist_yaw"
      angle = 10deg
    }
  }

  command #a601 {
    max_vx = 1500mm_s
    max_vy = 0.5m_s
    max_wz = 90deg_s
    accel_vx = 1.2m_s2
    accel_vy = 0.8m_s2
    accel_wz = 180deg_s2
  }
}
';
    final doc = PolicySpecHxon.parse(source).unwrap();
    final spec = doc.spec;
    near(spec.controlPeriod, 0.02, "period(50Hz) -> 0.02s");
    check(spec.historyLength == 2, "historyLength");
    near(spec.defaultPose[0], -15.0 * Math.PI / 180.0, "-15deg -> rad");
    near(spec.defaultPose[1], spec.defaultPose[0], "symmetric right hip pose");
    near(spec.kp[0], 120.0, "120Nm_rad");
    near(spec.kd[0], 3.5, "3.5Nms_rad");
    near(spec.imu.position[0], 0.05, "50mm -> 0.05m");
    near(spec.imu.position[1], -0.02, "-2cm -> -0.02m");
    near(spec.imu.position[2], 0.15, "0.15m");
    floatArraysEqual(spec.imu.rotation, [0.0, 0.0, 0.0, 1.0], "default imu quaternion");
    near(spec.command.limit[0], 1.5, "1500mm_s -> 1.5m/s");
    near(spec.command.limit[2], Math.PI / 2.0, "90deg_s -> pi/2 rad/s");
    near(spec.command.acceleration[2], Math.PI, "180deg_s2 -> pi rad/s^2");

    switch spec.observation[2] {
      case GaitPhase(period):
        near(period, 0.8, "800ms -> 0.8s");
      default:
        throw new Exception("expected GaitPhase");
    }

    final hold = spec.hold;
    check(hold != null, "hold spec parsed");
    if (hold != null) {
      near(hold.kp, 150.0, "hold kp");
      near(hold.kd, 5.0, "hold kd");
      final waist = hold.pose.get("joint/waist_yaw");
      check(waist != null, "hold_pose waist_yaw present");
      if (waist != null) near(waist, 10.0 * Math.PI / 180.0, "10deg hold pose");
    }

    // Explicit `control_period = 0.02s` also works
    final withSeconds = PolicySpecHxon.parse(source.replace("control_period = period(50Hz)", "control_period = 0.02s"))
      .unwrap();
    near(withSeconds.spec.controlPeriod, 0.02, "explicit 0.02s control_period");

    // Validation failures
    check(PolicySpecHxon.parse(source.replace("120Nm_rad", "120s")).isErr(),
      "reject wrong unit dimension for kp");
    check(PolicySpecHxon.parse(source.replace("control_period = period(50Hz)",
      "control_period = 0.02s\n  control_rate = 100Hz")).isErr(),
      "reject conflicting control_period and control_rate");
    check(PolicySpecHxon.parse(source.replace("model = \"biped.onnx\"", "version = 2\n  model = \"biped.onnx\""))
      .isErr(),
      "reject unsupported version");
    check(PolicySpecHxon.parse(source.replace("angular_velocity", "joint_jerk")).isErr(),
      "reject unknown observation term");
    check(PolicySpecHxon.parse(source.replace("control_period = period(50Hz)", "")).isErr(),
      "reject missing control_period and control_rate");
  }

  static function losslessEditAndRename():Void {
    final originalSource = std.fs.Files.readText(g1HxonPath()).unwrap();
    final doc = PolicySpecHxon.parse(originalSource).unwrap();

    // 1. Lossless literal edit on left_knee (#0104) kp: 150Nm_rad -> 180Nm_rad
    final stiffened = doc.editField("0104", "kp", Units.stiffness(180.0)).unwrap();
    final expectedKpSource = originalSource.replace("kp = 150Nm_rad // primary weight-bearing knee stiffness",
      "kp = 180Nm_rad // primary weight-bearing knee stiffness");
    check(stiffened.source == expectedKpSource,
      "Binding.edit preserves inline comments, formatting, and untouched formulas byte-for-byte");
    near(stiffened.spec.kp[3], 180.0, "left_knee kp updated to 180");
    near(stiffened.spec.kp[9], 180.0, "right_knee kp follows left_knee formula to 180");

    // 2. Lossless edit on negative angle literal: left_hip_pitch (#0101) -0.1rad -> -0.15rad
    final crouched = stiffened.editField("0101", "default_pose", Units.angle(-0.15)).unwrap();
    check(crouched.source.contains("default_pose = -0.15rad // standing knee-bend crouch"),
      "Binding.edit updates negative angle literal while preserving comment");
    near(crouched.spec.defaultPose[0], -0.15, "left_hip_pitch default_pose updated");
    near(crouched.spec.defaultPose[6], -0.15, "right_hip_pitch follows left_hip_pitch default_pose");

    // 3. Lossless edit on frequency literal: control_rate 50Hz -> 100Hz
    final faster = crouched.editField("0001", "control_rate", Units.frequency(100.0)).unwrap();
    check(faster.source.contains("control_rate = 100Hz // 20ms control tick"),
      "Binding.edit updates frequency literal preserving comment");
    near(faster.spec.controlPeriod, 0.01, "100Hz -> 0.01s controlPeriod");

    // 4. Editing a formula field directly must be rejected without mutating the snapshot
    final formulaRejection = doc.editField("010a", "kp", Units.stiffness(200.0));
    check(formulaRejection.isErr(), "Binding.edit rejects editing a formula field directly");
    check(doc.source == originalSource, "failed edit preserves original source snapshot");

    // 5. Document.setField on scalar field
    final withHistory = doc.setField("0001", "history_length", "3").unwrap();
    check(withHistory.spec.historyLength == 3, "setField updates history_length");
    check(withHistory.source.contains("// primary weight-bearing knee stiffness"),
      "setField preserves comments");

    // 6. StructureTransaction.Rename on 2-segment block path:
    //    Rename left_knee (#0104) -> knee_left; all 3 formulas in right_knee rewrite cleanly!
    final renamed = doc.renameBlock("0104", "knee_left").unwrap();
    check(!renamed.source.contains("joint.left_knee."),
      "Rename rewrites all old 2-segment references to joint.left_knee.*");
    check(renamed.source.contains("default_pose = joint.knee_left.default_pose")
      && renamed.source.contains("kp = joint.knee_left.kp")
      && renamed.source.contains("kd = joint.knee_left.kd"),
      "all right_knee formulas rewrite cleanly to joint.knee_left.*");
    check(renamed.source.contains("// primary weight-bearing knee stiffness"),
      "Rename preserves inline comments");
    // Compiled PolicySpec remains identical (joint ID is unchanged!)
    check(renamed.spec.joints[3] == "joint/left_knee_joint", "renamed block keeps RobotModel joint ID");
    near(renamed.spec.kp[3], 150.0, "renamed left knee kp");
    near(renamed.spec.kp[9], 150.0, "right knee still resolves renamed left knee kp");

    // Verify 2-segment slug helper edge cases
    check(HxonPath.slug("2nd Joint - Left!") == "_2nd_joint_left",
      "slug normalizes leading digits and punctuation");
  }

  public static function run():Void {
    unitreeG1Parity();
    dimensionalUnitsAndHoldSpec();
    losslessEditAndRename();
    println("Policy HXON tests passed");
  }
}
