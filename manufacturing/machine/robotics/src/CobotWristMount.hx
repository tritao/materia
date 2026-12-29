package materia.machine.robotics;

import materia.cad.modeling.Vector;

/** Assumed M4 wrist interface. A shallow annular locating shoulder stays outside
 * the installed gearhead; six holes share the remaining housing annulus. The
 * counterbore locates a structural hub, not a separately specified rolling bearing.
 */
class CobotWristMount {
  public static inline final COUNT:Int = 6;
  public static inline final PILOT_DEPTH:Float = 2;
  public static inline final PILOT_CLEARANCE:Float = 0.2;
  public static inline final HOLE_RADIUS:Float = 2.25;
  public static inline final ENGAGEMENT:Float = 7;

  public static function hubRadius(module:CobotJoint):Float return module.diameter / 2 - 2.5;
  public static function pilotRadius(module:CobotJoint):Float return module.pocketDiameter / 2 + 2.5;
  public static function points(module:CobotJoint, clocking:Float = 0):Array<Vector> {
    if (!Math.isFinite(clocking)) throw "Wrist mounting clocking must be finite";
    final radius = (module.pocketDiameter + module.diameter) / 4;
    if (radius - HOLE_RADIUS < pilotRadius(module) + 1 || radius + 3.5 + 1
      > hubRadius(module)) {
      throw "Wrist interface has no room for its pilot and M4 mounting pattern";
    }
    return [for (i in 0...COUNT) Vector(radius * Math.cos(clocking + 2 * Math.PI * i / COUNT),
      radius * Math.sin(clocking + 2 * Math.PI * i / COUNT),
      0)];
  }

  /**
   * The mating hub's annular locating lip, recorded in `b` with its base at (`x`, `y`, `z`), rising towards the module it
   * locates in.
   */
  public static function recordPilot(b:materia.cad.parametric.recording.DocumentBuilder, module:CobotJoint, x:Float,
      y:Float,
      z:Float):materia.cad.parametric.Feature {
    final lip = b.cylinderZ(pilotRadius(module), z, z + PILOT_DEPTH, x, y);
    return b.label(b.cutAll(lip, [b.cylinderZ(module.pocketDiameter / 2 + 0.5, z - 0.1, z + PILOT_DEPTH + 0.1, x, y)],
      ["Pilot bore"]), "Pilot");
  }

  /**
   * The pilot seat and the mounting holes cut in a module's housing, in the joint's CAD frame (the rotor is its +Z end, the
   * stator z = 0) moved `dz` along Z: tools recorded in `b`, and their labels. The holes are nominal threaded-hole
   * envelopes; thread flanks are semantic, as on SocketHeadCapScrew, and leave 0.1 mm radial clearance to the major diameter.
   */
  public static function recordHousingCuts(b:materia.cad.parametric.recording.DocumentBuilder, module:CobotJoint,
      rotor:Bool,
      clocking:Float = 0,
      dz:Float = 0):{
        tools:Array<materia.cad.parametric.Feature>,
        labels:Array<String>
      } {
    final face = rotor ? module.length : 0;
    final low = rotor ? face - PILOT_DEPTH - PILOT_CLEARANCE : -0.1;
    final high = rotor ? face + 0.1 : PILOT_DEPTH + PILOT_CLEARANCE;
    final side = rotor ? "Rotor" : "Stator";
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderZ(pilotRadius(module) + PILOT_CLEARANCE, low + dz,
      high + dz)],
      labels = ['$side pilot seat'];
    for (k => point in points(module, clocking)) {
      tools.push(b.cylinderZ(2.1, (rotor ? face - ENGAGEMENT - 0.5 : -0.1) + dz,
        (rotor ? face + 0.1 : ENGAGEMENT + 0.5) + dz, point.x, point.y));
      labels.push('$side M4 ${k + 1}');
    }
    return {tools: tools, labels: labels};
  }

  /** Axisymmetric bearing/output recess in the fixed housing. The rotating
   * flange is a separate member; a bolt pattern must never be cut in a stator
   * and then expected to follow the driven joint.
   */
  public static function recordRotorPocket(b:materia.cad.parametric.recording.DocumentBuilder,
      module:CobotJoint):Array<materia.cad.parametric.Feature> {
    final outer = module.diameter / 2 - 2.3;
    final top = module.length + 0.1;
    return [
      b.label(b.cylinderZ(outer, module.length - 4.2, top), "Rotor face pocket"),
      b.label(b.cutAll(b.cylinderZ(outer, module.length - 8.2, top),
        [b.cylinderZ(module.pocketDiameter / 2 + 0.3, module.length - 8.3, top + 0.1)], ["Hub"]),
        "Rotor bearing pocket")
    ];
  }
}
