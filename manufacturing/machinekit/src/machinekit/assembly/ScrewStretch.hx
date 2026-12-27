package machinekit.assembly;

import machinekit.motion.LeadScrew;
import machinekit.motion.LeadScrewNut;
import machinekit.motion.ScrewSupportUnit;
import machinekit.transmission.BeltPoseContext;
import machinekit.transmission.TransmissionDesignError;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;

/** Axial load path from the nut's physical bore to the actual fixed bearing, not the bending support or full shaft length. */
class ScrewStretch {
  public static function law(flat:FlatAssembly, screwId:String, nutId:String,
      leader:String, ?context:BeltPoseContext):Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring> {
    var screw = flat.member(screwId) as? LeadScrew ?? throw new Exception('Expected LeadScrew for "$screwId"');
    var nut = flat.member(nutId) as? LeadScrewNut ?? throw new Exception('Expected LeadScrewNut for "$nutId"');
    if (context == null) context = new BeltPoseContext(flat.definition);
    context.reset();
    var state = context.state, inverse = AssemblyFrames.inverse(state.worldPose(screwId));
    var bearing = Math.NaN, bearingStiffness = 0.0;
    for (member in flat.members) {
      // A fixed bearing pair: a fixed screw support, or a motor mount with its own (a connector at the bearing centre).
      var rigidity:Null<Float> = null, connector = "axis";
      switch member.component {
        case unit is ScrewSupportUnit:
          if (!unit.fixed) continue;
          rigidity = unit.axialStiffness();
        case mount is machinekit.motion.MotorMount:
          if (mount.axialStiffness() == null) continue;
          rigidity = mount.axialStiffness();
          connector = "bearingAxis";
        case _:
          continue;
      }
      var world = state.worldConnector(member.id, connector);
      var local = AssemblyFrames.transformPoint(inverse, world.x, world.y, world.z);
      if (Math.abs(local.x) > 1e-5 || Math.abs(local.y) > 1e-5 || local.z < 0 || local.z > screw.totalLength) continue;
      var axis = AssemblyFrames.transformVector(AssemblyFrames.compose(inverse, world), 0, 1, 0);
      if (Math.abs(axis.x) > 1e-5 || Math.abs(axis.y) > 1e-5) continue;
      if (Math.isFinite(bearing))
        throw new TransmissionDesignError("Two axial fixed supports need an explicit parallel shaft/support model");
      if (rigidity == null) throw new TransmissionDesignError("Fixed support needs axial rigidity");
      bearing = local.z;
      bearingStiffness = rigidity;
    }
    if (!Math.isFinite(bearing))
      throw new TransmissionDesignError('Ball screw "$screwId" needs its physical fixed axial support');
    var bore = state.worldConnector(nutId, "bore");
    var local = AssemblyFrames.transformPoint(inverse, bore.x, bore.y, bore.z);
    if (Math.abs(local.x) > 1e-5 || Math.abs(local.y)
      > 1e-5) {
      throw new TransmissionDesignError("Ball screw nut and fixed bearing must be coaxial");
    }
    var joint = [for (candidate in flat.definition.joints) if (candidate.id == leader) candidate];
    if (joint.length != 1
      || joint[0].type != AssemblyJointType.Prismatic || joint[0].limits.lower == null || joint[0].limits.upper
      == null) {
      throw new TransmissionDesignError("Ball screw stiffness needs bounded nut travel");
    }
    var edge = joint[0];
    var axis = AssemblyFrames.transformVector(AssemblyFrames.compose(inverse,
      state.worldConnector(edge.parent, edge.parentConnector)),
      edge.axis.x,
      edge.axis.y,
      edge.axis.z);
    if (Math.abs(axis.x) > 1e-5 || Math.abs(axis.y) > 1e-5 || Math.abs(Math.abs(axis.z) - 1.0)
      > 1e-5) {
      throw new TransmissionDesignError("Ball screw carriage must travel along its shaft");
    }
    var direction = local.z > bearing ? 1.0 : -1.0;
    var gradient = direction * axis.z / screw.axialRigidityAt(local.z);
    var shaft = screw.axialComplianceBetween(bearing, local.z);
    var lower = edge.limits.lower, upper = edge.limits.upper;
    if (lower == null || upper == null) throw new TransmissionDesignError("Ball screw nut travel must be bounded");
    var overtravel = edge.limits.overtravel ?? 0.0;
    for (q in [lower - overtravel, upper + overtravel]) {
      var station = local.z + axis.z * (q - edge.defaultValue);
      if ((station - bearing) * direction <= 0 || Math.abs(screw.axialComplianceBetween(bearing,
        station) - shaft - gradient * (q - edge.defaultValue))
        > 1e-12) {
        throw new TransmissionDesignError("Ball screw nut travel crosses its fixed bearing or a shaft-section boundary");
      }
    }
    var nutStiffness = nut.axialStiffness();
    if (nutStiffness == null) throw new TransmissionDesignError("Ball screw nut needs its axial rigidity");
    return [{
      compliance: shaft + 1.0 / bearingStiffness + 1.0 / nutStiffness - gradient * edge.defaultValue,
      coordinates: [{joint: leader, coefficient: gradient}]
    }];
  }
}
