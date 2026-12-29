package materia.process.screwdriving;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.screwdriving.ScrewPlan.ScrewFinalContact;
import materia.process.screwdriving.TighteningModel.TighteningJoint;
import materia.process.screwdriving.simulation.SimulatedScrewdriver.ScrewdriverWorkState;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Interprets a current CAD packet in live occurrence frames; no geometry is guessed. */
class ScrewScenePlan {
  public static function frame(value:AssemblyFrame):Transform3 return Transform3.from(Vec3(value.x, value.y,
    value.z),
    Quat(value.qx, value.qy, value.qz, value.qw).normalized());
  public static function plan(job:SceneScrew,
      presenter:Null<Transform3>,
      work:Transform3,
      ?finalContact:ScrewFinalContact,
      stopAtSeat:Bool = false,
      slot:Int = 0):ScrewPlan {
    var pickup:Null<Transform3> = null;
    var toolFed = false;
    switch job.delivery {
      case Presented:
        final point = job.pickup;
        if (presenter == null || point == null) throw "Presented fastening lost its live pickup fixture/frame";
        pickup = presenter.compose(frame(point));
      case BlowFeed(_):
        toolFed = true;
    }
    return ScrewPlan({
      fastening: job.fastening,
      slot: slot == 0 ? job.slot : slot,
      program: TighteningProgram(job.program, stopAtSeat),
      pickup: pickup,
      entry: work.compose(frame(job.entry)),
      leadMm: job.leadMm,
      runDownMm: SceneScrewDefinition.runDownMm(job),
      approach: job.approach,
      finalContact: finalContact,
      toolFed: toolFed
    });
  }
  public static function joint(job:SceneScrew, springRate:Float):TighteningJoint {
    final response = job.simulation;
    return {
      leadMm: job.leadMm,
      runDownMm: SceneScrewDefinition.runDownMm(job),
      leadInMm: response.leadInMm,
      maximumAxisAngle: response.maximumAxisAngle,
      springRate: springRate,
      prevailingTorque: response.prevailingTorque,
      stiffnessNmPerRad: response.stiffnessNmPerRad,
      stripTorque: response.stripTorque
    };
  }
  /** Body origins are collision centres, while socket and hole frames are CAD datums. */
  public static function work(job:SceneScrew,
      live:Transform3, center:Array<Float>, damagedLeadIn:Bool = false):ScrewdriverWorkState {
    if (center == null || center.length != 3) throw 'Fastening "${job.fastening}" needs the screw collision centre';
    final head = live.compose(frame(job.entry));
    final body = head.compose(frame(job.socket).inverse()).compose(Transform3.from(Vec3.fromArray(center),
      Quat.identity()));
    final hole = live.compose(frame(job.hole));
    return ScrewdriverWorkState(head:,
      screwPose: body,
      engagementPoint: hole.translation().toArray(),
      hole: hole.translation().toArray(),
      direction: hole.transformVectorVec(Vec3(0, 0, 1)).toArray(),
      damagedLeadIn:);
  }
}
