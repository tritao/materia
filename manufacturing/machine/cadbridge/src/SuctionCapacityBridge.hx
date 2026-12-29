package materia.cadbridge;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.fluid.pneumatic.SuctionFacet;
import materia.machine.fluid.pneumatic.VacuumSourceFacet;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorFrames;
import materia.robot.tool.SuctionGrip;

/** Turn a connected MachineKit cup into a RobotKit holding-force check. */
class SuctionCapacityBridge {
  public static function toGrip(effector:EndEffector,
      cupInstanceId:String,
      minimumCupVacuumKpa:Float,
      frictionCoefficient:Float,
      safetyFactor:Float,
      ?state:AssemblyState):SuctionGrip {
    if (effector == null || cupInstanceId == null
      || cupInstanceId == "") {
      throw "Suction bridge requires an end effector and cup instance";
    }
    effector.validate();
    var found = false;
    var suction = false;
    var effectiveArea:Null<Float> = null;
    var ratedMoment:Null<Float> = null;
    var vacuumPort = "vacuum";
    var contactConnector = "contact";
    for (member in effector.components()) {
      if (member.id == cupInstanceId) {
        found = true;
        final cup = SuctionFacet.of(member.component);
        if (cup != null) {
          suction = true;
          effectiveArea = cup.effectiveAreaMm2;
          ratedMoment = cup.ratedMomentNm;
          vacuumPort = cup.vacuumPort;
          contactConnector = cup.contactConnector;
        }
      }
    }
    if (!found) throw 'Unknown suction cup "$cupInstanceId"';
    if (!suction) throw 'Member "$cupInstanceId" is not a suction cup';
    if (effectiveArea == null) throw 'Suction cup "$cupInstanceId" has no effective sealed area';
    final chain = effector.upstreamChain(cupInstanceId, vacuumPort);
    for (member in effector.components()) {
      final source = VacuumSourceFacet.of(member.component);
      if (source != null && chain.contains('${member.id}/${source.outputPort}')) {
        final rating = source.ratedVacuumKpa;
        if (rating == null) throw 'Vacuum generator "${member.id}" has no pressure rating';
        if (minimumCupVacuumKpa > rating + 1e-9) throw 'Cup vacuum exceeds generator "${member.id}" rating';
      }
    }
    final solved = effector.solve(state);
    final memberPose = solved.poses.get(cupInstanceId);
    if (memberPose == null) throw 'Missing solved pose for "$cupInstanceId"';
    final mountTContact = AssemblyFrames.compose(AssemblyFrames.inverse(solved.mountWorld),
      AssemblyFrames.compose(memberPose, effector.memberConnectorFrame(cupInstanceId, contactConnector)));
    final flangeTCup = EndEffectorFrames.toRobotFrame(materia.machine.robotics.ConnectorFrame(mountTContact));
    return SuctionGrip(flangeTCup,
      effectiveArea * 1e-6,
      minimumCupVacuumKpa,
      frictionCoefficient,
      safetyFactor,
      ratedMoment);
  }
}
