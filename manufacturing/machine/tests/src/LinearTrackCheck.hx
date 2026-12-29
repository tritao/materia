import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.collision.native.NativeCollisionWorld;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentDetail;
import materia.machine.gantry.LinearTrack;
import materia.machine.testing.RobotArmFixture;
import materia.project.SceneArtifact;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;

class LinearTrackCheck {
  static function check(condition:Bool, message:String):Void if (!condition) throw 'Linear track: $message';
  static function near(actual:Float, expected:Float,
      message:String):Void check(Math.isFinite(actual) && Math.abs(actual - expected) <= 1e-7,
    '$message: $actual, expected $expected');

  public static function run():Void {
    final track = LinearTrack(3000, 300);
    check(!track.check().hasErrors(), "mechanics and powered drive validate");
    check(track.axisOvertravel("track") >= 50 - 1e-7, "guide blocks retain stated end clearance");
    var export = AssemblyModel();
    track.addTo(export, "");
    var definition = export.definition();
    final couplings = definition.couplings;
    if (couplings == null) throw "Linear track has no rack coupling";
    check(couplings.length == 1, "one physical rack coupling");
    // The pinion's shaft points along +Y and it rolls on the rack below it as the carriage runs along +X, so it turns
    // positively about +Y: 1/20 rad per mm, its pitch radius being 20 mm (the earlier -0.05 had the pinion sliding the wrong way round).
    near(couplings[0].ratio, 0.05, "module 2 / 20 teeth derive the shaft ratio");
    check(definition.actuators != null
      && definition.actuators.length == 1 && definition.actuators[0].joint == "pinion-turn",
      "motor drives the pinion");
    var state = AssemblyState(definition);
    near(state.worldPose("carriage").x, 300, "initial track coordinate");
    near(state.joint("pinion-turn"), 15, "initial shaft follows the rack");
    endClearance(track, state);
    final arm = RobotArmFixture(false);
    track.includeArm("arm", arm);
    check(track.hasPort("arm/compressedAir"), "arm service boundary is preserved at the track boundary");
    check(track.subassemblies().length == 1 && track.subassemblies()[0].id == "arm", "arm remains one whole include");
    export = AssemblyModel();
    track.addTo(export, "");
    definition = export.definition();
    state = AssemblyState(definition);
    for (coordinate in [0.0, 3000.0]) {
      state.setJoint("track", coordinate);
      final floor = state.worldConnector("arm/pedestal", "floor");
      near(floor.x, coordinate, "track translates the arm floor");
      near(floor.z, track.mountZero.z, "arm floor sits on the adapter");
    }
    check(definition.actuators != null && definition.actuators.length == 7, "arm and track preserve all seven drives");
    final scene = SceneArtifact.decode(SceneArtifact.encode(AssemblyPreview.scene(track, "linear-track")));
    final converted = AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition
      ?? throw Exception("Missing assembly definition"),
      AssemblyPhysicalPartView.fromSceneArtifact(scene),
      scene.assemblyState);
    final model = converted.model;
    final rackMotorInterface = converted.jointInterfaces.filter(pair -> (pair.first == "rackSupport"
      && pair.second == "motorPlate") || (pair.first == "motorPlate" && pair.second == "rackSupport"));
    check(rackMotorInterface.length == 1,
      "nested rack and motor mounts are clearance candidates across the track joint");
    check(model.validate().length == 0, "physical model validates");
    final toolFrames = [for (frame in model.frames) if (frame.name == "arm/toolFlange robot flange") frame];
    check(toolFrames.length == 1, "arm tool flange is a physical ownership frame");
    final manipulator = Manipulator(model, model.links[0].id, toolFrames[0].id);
    check(manipulator.group.count() == 7 && manipulator.external[0], "whole arm ownership derives the external track");
    for (index in 1...7) check(!manipulator.external[index], "six arm joints retain arm ownership");
    check(manipulator.swivel == null, "six-axis arm on a track has no fabricated swivel");
    final reference = [for (_ in 0...7) 0.0];
    final collisionDescription = materia.collision.CollisionDescription(0.003);
    final collisionOptions = materia.robot.collision.RobotCollision.RobotCollisionOptions("cad-fixture");
    collisionOptions.reference = manipulator.stateOf(reference).q;
    final collisionRobot = materia.cadbridge.CadCollision.describeMechanism(collisionDescription, converted,
      collisionOptions);
    final clearance = CollisionClearance(manipulator,
      collisionDescription,
      reference,
      () -> NativeCollisionWorld(),
      collisionRobot.bodies);
    for (coordinate in [manipulator.group.limitsOf(0).lower, manipulator.group.limitsOf(0).upper]) {
      final q = reference.copy();
      q[0] = coordinate;
      final hit = clearance.violation(q);
      check(hit == null,
        'runtime end clearance at $coordinate m: ' + (hit
        == null ? "clear" : hit.a + " / " + hit.b + ": " + hit.distance + " m"));
    }
    final limits = model.coupledLimits("track");
    check(limits.requireVelocity() > 0 && limits.requireAcceleration() > 0,
      "rack drive and moving arm mass derive track limits");
    println('Linear track: 3 m travel, arm ownership and end clearance; ${limits.requireVelocity() * 1000} mm/s, ${limits.requireAcceleration()} m/s²');
  }

  static function endClearance(track:LinearTrack, state:AssemblyState):Void {
    final posed = PosedParts();
    defer posed.close();
    final fixed = ["frameLeft", "frameRight", "frameEnd0", "frameEnd1", "rackSupport", "powerSupply", "driver"];
    for (member in track.components()) {
      if (member.id != "rackSupport") {
        check(posed.overlap(track.component("rackSupport"),
          state.worldPose("rackSupport"),
          member.component,
          state.worldPose(member.id),
          ComponentDetail.Preview) < 1e-5,
          'real rack support clears ${member.id}, including fixed same-motion parts');
      }
    }
    final moving = [
      "carriage",
      "armMount",
      "armAdapter",
      "motor",
      "motorPlate",
      "motorSupportLeft",
      "motorSupportRight",
      "pinion"
    ];
    for (coordinate in [0.0, 3000.0]) {
      state.setJoint("track", coordinate);
      near(state.worldPose("carriage").x, coordinate, "carriage reaches both travel ends");
      near(state.joint("pinion-turn"), coordinate / 20, "pinion follows each travel end");
      for (movingId in moving) {
        for (fixedId in fixed) {
          check(posed.overlap(track.component(movingId),
            state.worldPose(movingId),
            track.component(fixedId),
            state.worldPose(fixedId),
            ComponentDetail.Preview) < 1e-5,
            '$movingId clears $fixedId at $coordinate mm');
        }
      }
    }
  }

  static function main():Void run();
}
