package materia.cadbridge;

import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssembly.MachineAssemblyMassProperties;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorFrames;
import materia.robot.material.LoadLimits;
import materia.robot.material.Payload;
import materia.robot.model.Link;
import materia.spatial.LengthUnit;

/** Maps a complete MachineKit mass rollup into RobotKit's SI conventions. */
class MachineAssemblyMassBridge {
  static function complete(assembly:MachineAssembly,
      state:Null<AssemblyState>, needInertia:Bool):MachineAssemblyMassProperties {
    if (assembly == null) throw "Machine assembly is required";
    final mounted = assembly as? EndEffector;
    final properties = mounted?.massPropertiesAtMount(state) ?? assembly.massProperties(state);
    if (properties.unaccounted.length
      != 0) {
      throw 'Machine assembly has unaccounted BOM mass: ${properties.unaccounted.join(", ")}';
    }
    if (!Math.isFinite(properties.mass) || properties.mass <= 0) throw "Machine assembly requires positive mass";
    if (needInertia && properties.inertia
      == null) {
      throw 'Machine assembly has missing inertia: ${properties.unaccountedInertia.join(", ")}';
    }
    if (mounted != null) {
      final centre = EndEffectorFrames.pointYToZ(properties.centreOfMass.x,
        properties.centreOfMass.y,
        properties.centreOfMass.z);
      final half = Math.sqrt(0.5);
      return {
        mass: properties.mass,
        centreOfMass: Vector(centre.x, centre.y, centre.z),
        inertia: properties.inertia?.rotated(half, 0, 0, half),
        unaccounted: properties.unaccounted,
        unaccountedInertia: properties.unaccountedInertia
      };
    }
    return properties;
  }

  /** Set a RobotKit link's mass, centre and centroidal inertia; mm and kg mm² become SI. */
  public static function applyToLink(assembly:MachineAssembly, link:Link, ?state:AssemblyState):Void {
    if (link == null) throw "Robot link is required";
    final properties = complete(assembly, state, true);
    final tensor = properties.inertia;
    if (tensor == null) throw "Missing inertia tensor";
    link.mass = properties.mass;
    link.centerOfMass = [
      LengthUnit.mmToMetres(properties.centreOfMass.x),
      LengthUnit.mmToMetres(properties.centreOfMass.y),
      LengthUnit.mmToMetres(properties.centreOfMass.z)
    ];
    link.inertiaTensor = [for (value in [
      tensor.xx,
      tensor.xy,
      tensor.xz,
      tensor.xy,
      tensor.yy,
      tensor.yz,
      tensor.xz,
      tensor.yz,
      tensor.zz
    ]) value * 1e-6];
  }

  /** Evaluate the RobotKit load envelope using the assembly's mass and centre of mass. */
  public static function payloadViolation(assembly:MachineAssembly,
      limits:LoadLimits,
      liftHeightMeters:Float,
      lengthMeters:Float,
      widthMeters:Float,
      heightMeters:Float,
      ?state:AssemblyState):Null<String> {
    if (limits == null) throw "Load limits are required";
    final properties = complete(assembly, state, false);
    final centre = properties.centreOfMass;
    final payload = Payload(properties.mass,
      lengthMeters,
      widthMeters,
      heightMeters,
      LengthUnit.mmToMetres(centre.x),
      LengthUnit.mmToMetres(centre.y),
      LengthUnit.mmToMetres(centre.z));
    return limits.violation(payload, liftHeightMeters);
  }
}
