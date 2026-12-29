import materia.assembly.AssemblyFrames;
import materia.cadbridge.robot.LaserLineProfiler;
import materia.cadbridge.robot.LaserLineProfilerFacet;
import materia.cadbridge.robot.RobotScene;
import materia.machine.robotics.RobotFlange;
import materia.machine.testing.ArmWeldingToolFixture;
import materia.machine.testing.MobileWeldingRobotFixture;

class LaserCadTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  public static function main():Void {
    final profiler = LaserLineProfiler();
    final facet = LaserLineProfilerFacet.of(profiler);
    if (facet == null) throw "Physical profiler declares its optical calibration";
    checks++;
    final config = facet.configuration();
    check(config.width == 256 && config.height == 64 && config.nearMeters == 0.02 && config.sheetNormal[2] == 1
      && config.transverseAxis[1] == -1 && config.deliveryLatencySeconds == 0.02,
      "CAD calibration preserves camera axes, metric units and timing");
    config.sheetNormal[2] = 0;
    check(facet.configuration().sheetNormal[2] == 1, "Export cannot mutate physical optical calibration");
    check(Math.abs(profiler.massProperties().mass - LaserLineProfiler.MASS) < 1e-9,
      "Profiler has declared physical mass");
    final body = profiler.geometry();
    check(Math.abs(body.shape.volume() - LaserLineProfiler.LENGTH * LaserLineProfiler.WIDTH * LaserLineProfiler.HEIGHT)
      < 0.01,
      "Profiler housing is derived from its declared CAD dimensions");
    final bounds = body.shape.bounds();
    final minY = bounds.get_min().get_y();
    final maxY = bounds.get_max().get_y();
    check(Math.abs(minY + LaserLineProfiler.WINDOW_INSET) < 1e-5
      && Math.abs(maxY - minY - LaserLineProfiler.WIDTH) < 1e-5,
      "Full CAD housing sits behind its explicitly inset optical window");
    check(Math.abs(profiler.massProperties().centreOfMass.y - (minY + maxY) / 2) < 1e-5,
      "Declared mass centre follows the actual housing around the offset window");
    body.close();
    final tracking = ArmWeldingToolFixture(45, true).build(RobotFlange(50));
    final sensors = RobotScene.robotSensors(tracking, "tool/");
    check(sensors.length == 1 && sensors[0].kind == "laser" && sensors[0].mount.occurrence == "tool/profiler"
      && sensors[0].mount.connector == "camera", "Tracking tool exports its mounted sensor from CAD facets");
    final poses = tracking.solvedPoses();
    final profilerPose = poses.get("profiler");
    final torchPose = poses.get("torch");
    if (profilerPose == null || torchPose == null) throw "Missing tracking tool poses";
    final camera = AssemblyFrames.compose(profilerPose, tracking.memberConnectorFrame("profiler", "camera"));
    final tcp = AssemblyFrames.compose(torchPose, tracking.memberConnectorFrame("torch", "tcp"));
    final relative = AssemblyFrames.compose(AssemblyFrames.inverse(tcp), camera);
    final exposed = materia.machine.welding.WeldingTorch.STICKOUT + materia.machine.welding.WeldingTorch.TIP_PROTRUSION;
    check(relative.x > 0 && Math.abs(relative.y) < 1e-8 && -relative.z > exposed
      && -relative.z < exposed + materia.machine.welding.WeldingTorch.NOZZLE_LENGTH,
      "Physical optical window is beside the nozzle rather than behind its neck");
    final rimDistance = relative.x * exposed / (-relative.z);
    check(rimDistance >= materia.machine.welding.WeldingTorch.NOZZLE_R + LaserLineProfiler.OPTICAL_CLEARANCE - 1e-8,
      "CAD optical ray reaches the wire tip without passing through the nozzle rim");
    check(rimDistance - (1 - exposed / (-relative.z)) * materia.machine.welding.WeldingRecipe.MAX_LEG
      >= materia.machine.welding.WeldingTorch.NOZZLE_R + LaserLineProfiler.OPTICAL_CLEARANCE - 1e-8,
      "Camera rays clear the nozzle across the entire recipe-sized profile section");
    final tipDistance = relative.x * materia.machine.welding.WeldingTorch.STICKOUT / (-relative.z);
    check(tipDistance >= materia.machine.welding.WeldingTorch.TIP_R + LaserLineProfiler.OPTICAL_CLEARANCE,
      "CAD optical ray also clears the exposed contact tip");
    final laser:materia.project.SceneArtifact.SceneArtifactLaser = sensors[0].laser
      ?? throw Exception("Missing laser");
    check(laser.width == 1024 && laser.height == 256,
      "Tracking camera declares the endpoint sampling resolution in its CAD calibration");
    final sheetNormal = AssemblyFrames.transformVector(relative, laser.sheetNormal[0], laser.sheetNormal[1],
      laser.sheetNormal[2]);
    final transverse = AssemblyFrames.transformVector(relative, laser.transverseAxis[0], laser.transverseAxis[1],
      laser.transverseAxis[2]);
    check(Math.abs(transverse.x) < 1e-8 && Math.abs(transverse.y - 1) < 1e-8 && Math.abs(transverse.z) < 1e-8,
      "Profile ordering follows the torch's lateral axis across both fillet faces");
    final sheetOffset = laser.sheetOffsetMeters * 1000 + sheetNormal.x * relative.x + sheetNormal.y * relative.y
      + sheetNormal.z * relative.z;
    final push = materia.machine.welding.WeldSeam.PUSH_ANGLE;
    check(Math.abs(sheetOffset) < 1e-8 && Math.abs(sheetNormal.x - Math.cos(push)) < 1e-8
      && Math.abs(sheetNormal.z - Math.sin(push)) < 1e-8,
      "CAD projector defines the recipe's exact cross-section through the nominal wire tip");
    check(Math.abs(laser.sheetOffsetMeters) > 0.02, "Triangulating camera is physically outside the projector plane");
    final projectorPose = poses.get("projector");
    if (projectorPose == null) throw "Missing projector pose";
    final emitter = AssemblyFrames.compose(projectorPose, tracking.memberConnectorFrame("projector", "emitter"));
    final projected = AssemblyFrames.compose(AssemblyFrames.inverse(tcp), emitter);
    check(projected.x > 0 && projected.y > 0 && Math.abs(projected.z - relative.z) < 1e-8,
      "Camera and laser have distinct CAD optical windows");
    check(projected.y * exposed / (-projected.z)
      >= materia.machine.welding.WeldingTorch.NOZZLE_R + LaserLineProfiler.OPTICAL_CLEARANCE - 1e-8,
      "Projector central ray clears the complete gas nozzle rim");
    check(Math.abs(sheetNormal.x * projected.x + sheetNormal.y * projected.y + sheetNormal.z * projected.z
      - sheetOffset) < 1e-8,
      "Calibrated sheet is derived from the physical emitter window");
    final seam = materia.machine.welding.WeldSeam({member: "base", face: "top"},
      {member: "post", face: "side"},
      materia.machine.welding.WeldSeam.JointType.Fillet,
      {
        start: materia.cad.modeling.Vector(0, 0, 0),
        stop: materia.cad.modeling.Vector(0, 40, 0),
        normalA: materia.cad.modeling.Vector(0, 0, 1),
        normalB: materia.cad.modeling.Vector(1, 0, 0)
      },
      {legSize: 5.0, passes: 1, travelAngle: materia.machine.welding.WeldSeam.PUSH_ANGLE, workAngle: 0.0});
    final seamFrame = seam.frameAtParameter(0.0).toAssemblyFrame();
    final section = AssemblyFrames.transformVector(seamFrame, sheetNormal.x, sheetNormal.y, sheetNormal.z);
    check(Math.abs(Math.abs(section.x * seam.tangent().x + section.y * seam.tangent().y + section.z * seam.tangent().z)
      - 1) < 1e-8,
      "The mounted projector observes a perpendicular section at the CAD push angle");
    final view = AssemblyFrames.compose(seamFrame, relative);
    final look = AssemblyFrames.transformVector(view, 1, 0, 0);
    check(Math.abs(look.x) > 0.5 && Math.abs(look.z) > 0.5,
      "Both CAD fillet faces have a nongrazing view from the physical camera");
    check(RobotScene.robotSensors(ArmWeldingToolFixture().build(RobotFlange(50)), "tool/").length == 0,
      "Ordinary torch does not acquire an undeclared optical device");
    final mobile = MobileWeldingRobotFixture(null, null, null, true);
    final mobileSensors = RobotScene.robotSensors(mobile, "robot/");
    final laserSensors = [for (sensor in mobileSensors) if (sensor.kind == "laser") sensor];
    check(mobile.tracking && laserSensors.length == 1 && laserSensors[0].mount.occurrence == "robot/arm/tool/profiler",
      "Mobile tracking configuration carries and exports its physical torch profiler");
    check([for (sensor in mobileSensors) if (sensor.kind == "lidar") sensor].length == 1,
      "Torch profiling and base lidar retain distinct CAD-mounted devices");
    println('CAD laser profiler: $checks checks passed');
  }
}
