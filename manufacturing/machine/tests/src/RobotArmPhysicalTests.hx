import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.IndustrialArmClass;
import materia.machine.testing.RobotArmFixture;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.ActuatorDrive.ServoDrive;

/** Physical acceptance uses the same compiled geometry and masses as the app. */
class RobotArmPhysicalTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function run(cls:IndustrialArmClass):Void {
    final authored = RobotArmFixture(false, null, cls);
    authored.check().throwIfErrors();
    final mass = authored.massProperties();
    check(mass.mass > 0 && mass.inertia != null && mass.unaccounted.length == 0 && mass.unaccountedInertia.length == 0,
      "All industrial parts and BOM extras need mass and inertia");
    final bom = authored.billOfMaterials();
    final expected = Map<String, Int>();
    for (entry in authored.components()) {
      final item = entry.component.bom;
      expected.set(item.partNumber,
        (expected.exists(item.partNumber) ? expected.get(item.partNumber) : 0) + item.quantity);
    }
    for (number => value in expected) {
      check(bom.quantity(number) == value,
        "BOM must retain every authored component quantity");
    }
    final scene =
      materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(AssemblyPreview.scene(authored,
      "industrial-physical")));
    final converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition
      ?? throw Exception("Missing assembly definition"),
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final model = converted.model;
    final flange = [for (frame in model.frames) if (frame.name == "toolFlange robot flange") frame][0];
    final arm = Manipulator(model, model.links[0].id, flange.id);
    final home = [for (_ in 0...6) 0.0];
    final collisionDescription = materia.collision.CollisionDescription(materia.process.WeldPathPlanner.AIR_MARGIN);
    final collisionOptions = materia.robot.collision.RobotCollision.RobotCollisionOptions("cad-fixture");
    collisionOptions.reference = arm.stateOf(home).q;
    final collisionRobot = materia.cadbridge.CadCollision.describeMechanism(collisionDescription, converted,
      collisionOptions);
    final clearance = CollisionClearance(arm,
      collisionDescription,
      home,
      () -> NativeCollisionWorld(),
      collisionRobot.bodies);
    final continuous:Array<Float> = [];
    for (index in 0...6) {
      final id = arm.jointIds()[index];
      final motors:Array<materia.robot.model.Actuator> = [];
      for (motor in model.actuators) {
        if (motor.transmission is SimpleTransmission(joint, _, _)) {
          if (joint == id) motors.push(motor);
        }
      }
      check(motors.length == 1, "Every industrial joint must have one servo");
      final motor = motors[0];
      check((motor.drive is ServoDrive), "Industrial drives must retain servo ratings");
      final actuatorDrive = motor.drive;
      if (actuatorDrive == null) throw "Missing industrial drive";
      final drive = cast(actuatorDrive, ServoDrive);
      final ratio = switch motor.transmission {
        case SimpleTransmission(_, value, _):
          Math.abs(value);
        default:
          throw "Expected simple industrial transmission";
      };
      check(Math.abs(ratio - authored.specs[index].gearbox.ratio) < 1e-9, "Compiled gearbox ratio must match BOM");
      final bound = model.coupledLimits(id);
      final velocity = bound.velocity;
      final effort = bound.effort;
      if (velocity == null || effort == null || !(velocity > 0) || !(effort > 0))
        throw "Compiled industrial drive limits must be positive";
      check(Math.abs(velocity - drive.maxSpeedValue / ratio) < 1e-8,
        "Joint speed must derive from the servo and gearbox");
      check(Math.abs(effort - drive.peakTorqueValue * ratio * motor.efficiency) < 1e-8,
        "Joint peak torque must derive from servo, gearbox and efficiency");
      final bounds = arm.group.limitsOf(index);
      check(Math.abs(bounds.lower + authored.specs[index].initial - authored.specs[index].lower) < 1e-10
        && Math.abs(bounds.upper + authored.specs[index].initial - authored.specs[index].upper) < 1e-10,
        "Compiled limits retain absolute mechanical travel");
      continuous.push(drive.ratedTorque * ratio * motor.efficiency);
    }
    final links = [for (link in model.links) link.id];
    function potential(q:Array<Float>):Float {
      final poses = arm.linkPoses(q, links);
      var energy = 0.0;
      for (index in 0...model.links.length) {
        final link = model.links[index];
        final centre = poses[index].transformPointVec(materia.spatial.Vec3.fromArray(link.centerOfMass));
        energy += link.mass * 9.81 * centre.z;
      }
      return energy;
    }
    final poses:Array<{name:String, q:Array<Float>}> = [{name: "ready", q: home}];
    final zero = [for (index in 0...6) -authored.specs[index].initial];
    poses.push({name: "industrial-zero", q: zero});
    for (index in 0...6) {
      for (side in 0...2) {
        final q = home.copy();
        final bounds = arm.group.limitsOf(index);
        q[index] = side == 0 ? bounds.lower : bounds.upper;
        poses.push({name: 'j${index+1}-${side==0?"lower":"upper"}', q: q});
      }
    }
    // Verify travel to each stop as well as its endpoint; joint combinations
    // still use the planner's clearance checks for their actual route.
    for (endpoint in poses.copy()) {
      if (endpoint.name.startsWith("j")) {
        var angle = 0.0;
        for (value in endpoint.q) angle = Math.max(angle, Math.abs(value));
        final steps = Math.ceil(angle / 0.05);
        for (sample in 1...steps) {
          poses.push({
            name: '${endpoint.name}-travel-$sample',
            q: [for (value in endpoint.q) value * sample / steps]
          });
        }
      }
    }
    final cadModel = materia.cad.modeling.AssemblyModel("mm");
    authored.addTo(cadModel, "");
    final state = materia.cad.modeling.AssemblyState(cadModel.definition("physical"));
    function placed(id:String):materia.cad.modeling.Part {
      final component = [for (entry in authored.components()) if (entry.id == id) entry.component][0];
      final frame = state.worldPose(id);
      final x = materia.assembly.AssemblyFrames.transformVector(frame,
        1, 0, 0);
      final z = materia.assembly.AssemblyFrames.transformVector(frame,
        0,
        0,
        1);
      final source = component.geometry();
      defer source.close();
      final result =
        source.placed(materia.cad.modeling.Location(materia.cad.modeling.Plane(materia.cad.modeling.Vector(frame.x,
        frame.y, frame.z),
        materia.cad.modeling.Vector(x.x, x.y, x.z),
        materia.cad.modeling.Vector(z.x, z.y, z.z))));
      return result;
    }
    final worst = [for (_ in 0...6) 0.0];
    final violations:Array<String> = [];
    for (pose in poses) {
      final failure = clearance.violation(pose.q);
      if (failure != null) {
        for (index in 0...6) state.setJoint(authored.specs[index].id, pose.q[index] + authored.specs[index].initial);
        state.forwardKinematics();
        final a = placed(failure.a);
        final b = placed(failure.b);
        var overlap = 0.0;
        {
          defer {
            a.close();
            b.close();
          }
          final common = a.intersect(b);
          overlap = common.shape.volume();
          common.close();
        }
        violations.push('${pose.name}: ${failure.a}/${failure.b}, ${failure.distance*1000} mm, exact overlap=$overlap mm3');
      }
      for (index in 0...6) {
        final low = pose.q.copy();
        final high = pose.q.copy();
        low[index] -= 1e-5;
        high[index] += 1e-5;
        worst[index] = Math.max(worst[index], Math.abs((potential(high) - potential(low)) / 2e-5));
      }
    }
    for (index in 0...6) {
      check(Math.isFinite(worst[index]) && worst[index] < continuous[index],
        'Industrial j${index+1} cannot hold sampled static gravity continuously');
    }
    check(violations.length == 0,
      'Industrial ${authored.reference.designation} limit interference: ${violations.join("; ")}');
    println('physical ${authored.reference.designation}: samples=${poses.length}, mass=${mass.mass}, BOM=${bom.lines().length}, continuous=$continuous, gravity=$worst, collisions=$violations');
  }
  public static function main():Void {
    for (cls in [Reach700, Reach900, Reach1300]) run(cls);
    println("Industrial RobotArm all-size physical acceptance passed");
  }
}
