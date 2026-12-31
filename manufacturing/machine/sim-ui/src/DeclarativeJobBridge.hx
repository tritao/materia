package materia.machine.sim.ui;

import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.machine.sim.runtime.ProcessJobs;
import materia.machine.sim.runtime.RuntimeSessionProviders;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJob;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJoint;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJointTarget;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionStep;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionTool;
import materia.process.session.MissionSessionProvider;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.toolpath.motion.CncSessionProvider;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncAxis;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncJob;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncOperation;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncStock;
import materia.toolpath.motion.DeclarativeCncPlayer.DeclarativeCncTool;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintAxis;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintBed;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintExtruder;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintFilament;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintJob;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintMove;
import materia.toolpath.motion.DeclarativePrintPlayer.DeclarativePrintRegion;
import materia.toolpath.motion.PrintSessionProvider;

class DeclarativeJobBridge implements SimulationDomainContributor {
  public function new() {}

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, document:Null<SimulationProjectHost>):Void {
    if (document == null) return;
    final cncJob = ProcessJobs.cncJob(document);
    if (cncJob != null) {
      build.put(CncSessionProvider.JOB, cncJob);
      build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
    } else {
      final machining = RuntimeSessionProviders.attachment(document, cap -> cap as? MachiningJobAttachment);
      if (machining != null) {
        // A job that leaves values to CAM has no authored motion to play.
        if (toCncJob(machining) is Ok(job)) {
          build.put(CncSessionProvider.DECLARATIVE_JOB, job);
          build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
        }
      }
    }

    final printJob = ProcessJobs.printJob(document);
    if (printJob != null) {
      build.put(PrintSessionProvider.JOB, printJob);
    } else {
      final printAtt = RuntimeSessionProviders.attachment(document, cap -> cap as? PrintJobAttachment);
      if (printAtt != null) {
        build.put(PrintSessionProvider.DECLARATIVE_JOB, toPrintJob(printAtt));
      }
    }

    final missionAtt = RuntimeSessionProviders.attachment(document, cap -> cap as? MissionJobAttachment);
    if (missionAtt != null) {
      build.put(MissionSessionProvider.DECLARATIVE_JOB, toMissionJob(missionAtt));
    }
  }

  public static function toCncJob(attachment:MachiningJobAttachment):Result<DeclarativeCncJob, String> {
    final explicit = try attachment.explicit();
    return Ok(DeclarativeCncJob(attachment.label, attachment.machine?.spindleOccurrence, [
      for (a in attachment.axes) DeclarativeCncAxis(a.name, a.joint, a.stage)
    ], DeclarativeCncStock(attachment.stock.label, attachment.stock.material, attachment.stock.x,
      attachment.stock.y, attachment.stock.z, attachment.stock.origin.copy()), [
        for (t in explicit.tools) DeclarativeCncTool(t.id, t.label, t.diameter, t.flutes, t.rpm)
      ], [
        for (op in explicit.operations) DeclarativeCncOperation(op.id, op.label, op.kind, op.toolId,
          op.feedrate, op.depth, op.stepdown, op.boundsX, op.boundsY)
      ]));
  }

  public static function toPrintJob(attachment:PrintJobAttachment):DeclarativePrintJob {
    return DeclarativePrintJob(attachment.label, [
      for (a in attachment.axes) DeclarativePrintAxis(a.name, a.joint, a.stage)
    ], DeclarativePrintFilament(attachment.filament.label, attachment.filament.material,
      attachment.filament.diameter, attachment.filament.nozzleTemp, attachment.filament.bedTemp),
      DeclarativePrintExtruder(attachment.extruder.label, attachment.extruder.nozzleDiameter,
      attachment.extruder.layerHeight, attachment.extruder.lineWidth, attachment.extruder.printSpeed,
      attachment.extruder.travelSpeed),
      DeclarativePrintBed(attachment.bed.label, attachment.bed.x, attachment.bed.y, attachment.bed.z,
      attachment.bed.origin.copy()), [
        for (r in attachment.regions) DeclarativePrintRegion(r.id, r.label, r.kind, r.x, r.y, r.height,
          r.walls, r.infill, r.origin.copy())
      ], [
        for (m in attachment.moves) DeclarativePrintMove(m.id, m.from.copy(), m.to.copy(), m.extrude,
          m.layer, m.feature)
      ]);
  }

  public static function toMissionJob(attachment:MissionJobAttachment):DeclarativeMissionJob {
    return DeclarativeMissionJob(attachment.label, [
      for (j in attachment.joints) DeclarativeMissionJoint(j.name, j.joint, j.stage, j.kind)
    ], DeclarativeMissionTool(attachment.tool.label, attachment.tool.mode, attachment.tool.defaultSpeedMmS,
      attachment.tool.maxTorqueNm, attachment.tool.vacuumKpa, attachment.tool.payloadKg,
      attachment.tool.weldCurrentA, attachment.tool.weldVoltageV, attachment.tool.wireFeedMMin),
      attachment.cycle.repeatCount, attachment.cycle.approachClearanceMm, attachment.cycle.dwellDefaultS, [
        for (s in attachment.steps) DeclarativeMissionStep(s.id, s.label, s.kind, s.pose?.copy(), [
          for (t in s.jointTargets) DeclarativeMissionJointTarget(t.axis, t.value)
        ], s.speedMmS, s.durationS, s.torqueNm, s.toolActive)
      ]);
  }
}
