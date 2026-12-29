package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.machine.component.PortKind;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.fluid.pneumatic.SolenoidValve;

/** Reference 6 mm service loops outside each gripper's -Y face. */
class GripperAirRouting {
  public static inline final OUTER_DIAMETER_MM:Float = 6;
  public static inline final PORT_STAND_OFF_MM:Float = 12;

  public static function sideReach(spec:ParallelGripperSpec):Float return spec.bodyDepth / 2 + SolenoidValve(true,
    false).bodyHeight + 2 * PORT_STAND_OFF_MM + OUTER_DIAMETER_MM / 2;

  public static function add(result:EndEffector,
      poses:Map<String, AssemblyFrame>,
      gripper:String,
      valve:String,
      spec:ParallelGripperSpec,
      outlet:String,
      id:String):Void {
    final bodyPose = poses.get(gripper + "/body");
    final valvePose = poses.get(valve);
    final cylinderMember = gripper + "/cylinder";
    final cylinderPose = poses.get(cylinderMember);
    if (bodyPose == null || valvePose == null
      || cylinderPose == null) {
      throw "Gripper air line needs solved body, valve and cylinder poses";
    }
    final start = AssemblyFrames.compose(valvePose, result.memberConnectorFrame(valve, "port" + outlet));
    final target = AssemblyFrames.compose(cylinderPose, spec.cylinder().connector("port" + outlet).frame);
    final inverseBody = AssemblyFrames.inverse(bodyPose);
    final from = AssemblyFrames.transformPoint(inverseBody, start.x, start.y, start.z);
    final to = AssemblyFrames.transformPoint(inverseBody, target.x, target.y, target.z);
    // Separate the two loops in depth and height so neither crosses the
    // other's lead-in. Both enter the barrel normally from below and leave
    // the valve normally toward -Y.
    final laneY = from.y - (outlet == "A" ? 2 : 1) * PORT_STAND_OFF_MM;
    final laneZ = from.z - (outlet == "B" ? PORT_STAND_OFF_MM : 0);
    final inBody = [Vector(from.x, from.y, from.z), Vector(from.x, laneY, from.z)];
    if (laneZ != from.z) inBody.push(Vector(from.x, laneY, laneZ));
    inBody.push(Vector(to.x, laneY, laneZ));
    inBody.push(Vector(to.x, to.y, laneZ));
    inBody.push(Vector(to.x, to.y, to.z));
    final hosePose = AssemblyFrames.compose(start, AssemblyFrames.inverse(AssemblyFrames.axial(0, 0, 0)));
    final toHose = AssemblyFrames.compose(AssemblyFrames.inverse(hosePose), bodyPose);
    final route = [for (point in inBody) {
      final p = AssemblyFrames.transformPoint(toHose, point.x, point.y, point.z);
      Vector(p.x, p.y, p.z);
    }];
    result.addComponent(id,
      RoutedHose('GRIPPER-6MM-$valve-$outlet',
      route,
      OUTER_DIAMETER_MM,
      4,
      0.03,
      {serviceKind: PortKind.Pneumatic}));
    result.addMate('$id-valve', "fixed", valve, "port" + outlet, id, "start");
    result.connectPorts('$id-in', valve, outlet, id, "input");
    result.connectPorts('$id-out', id, "output", cylinderMember, outlet);
  }
}
