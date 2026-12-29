package materia.sim.runtime;

import materia.component.extensions.ExtensionCapability;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutAxis;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutJob;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutPath;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutStock;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWaypoint;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWire;
import materia.machine.process.foam.WireCutProjectSource;
import materia.machine.process.foam.WireCutSessionProvider;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeAxis;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeBend;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeJob;
import materia.machine.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeSheet;
import materia.machine.process.pressbrake.PressBrakeSessionProvider;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJob;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJoint;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJointTarget;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionStep;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionTool;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SessionBuild;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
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

/** Translates attached runtime capabilities (declarative `.job.hxon` and programmatic jobs) into Play Mode session keys. */
class DeclarativeJobBridge {
  /** Populate domain Play Mode session inputs solely from `document.attachedContributors` capabilities. */
  public static function populate(build:SessionBuild, document:SimulationProjectHost):Void {
    final cncJob = document.cncJob();
    if (cncJob != null) {
      build.put(CncSessionProvider.JOB, cncJob);
      build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
    } else {
      final machining = attachment(document, cap -> cap as? MachiningJobAttachment);
      if (machining != null) {
        // A job that leaves values to CAM has no authored motion to play.
        if (toCncJob(machining) is Ok(job)) {
          build.put(CncSessionProvider.DECLARATIVE_JOB, job);
          build.put(CncSessionProvider.RESOLVE_SCENE_ID, document.assemblySceneId);
        }
      }
    }

    final printJob = document.printJob();
    if (printJob != null) {
      build.put(PrintSessionProvider.JOB, printJob);
    } else {
      final printAtt = attachment(document, cap -> cap as? PrintJobAttachment);
      if (printAtt != null) {
        build.put(PrintSessionProvider.DECLARATIVE_JOB, toPrintJob(printAtt));
      }
    }

    final wireJob = document.wireCutJob();
    if (wireJob != null) {
      build.put(WireCutSessionProvider.JOB, wireJob);
      build.put(WireCutSessionProvider.PROJECT, (ProjectWireCutSource(document):WireCutProjectSource));
    } else {
      final wireAtt = attachment(document, cap -> cap as? WireCutJobAttachment);
      if (wireAtt != null) {
        build.put(WireCutSessionProvider.DECLARATIVE_JOB, toWireCutJob(wireAtt));
        build.put(WireCutSessionProvider.PROJECT, (ProjectWireCutSource(document):WireCutProjectSource));
      }
    }

    final missionAtt = attachment(document, cap -> cap as? MissionJobAttachment);
    if (missionAtt != null) {
      build.put(MissionSessionProvider.DECLARATIVE_JOB, toMissionJob(missionAtt));
    }

    final pressAtt = attachment(document, cap -> cap as? PressBrakeJobAttachment);
    if (pressAtt != null) {
      build.put(PressBrakeSessionProvider.DECLARATIVE_JOB, toPressBrakeJob(pressAtt));
    }
  }

  /** The first runtime capability attached to `document` that `extract` accepts. */
  static function attachment<T>(document:SimulationProjectHost, extract:(ExtensionCapability) -> Null<T>):Null<T> {
    for (record in document.attachedContributorRecords()) {
      final payload = record.payload;
      final matched = payload == null ? null : extract(payload);
      if (matched != null) return matched;
    }
    return null;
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

  public static function toWireCutJob(attachment:WireCutJobAttachment):DeclarativeWireCutJob {
    return DeclarativeWireCutJob(attachment.label, [
      for (a in attachment.axes) DeclarativeWireCutAxis(a.name, a.joint, a.stage)
    ], DeclarativeWireCutStock(attachment.stock.label, attachment.stock.material, attachment.stock.x,
      attachment.stock.y, attachment.stock.span, attachment.stock.origin.copy()),
      DeclarativeWireCutWire(attachment.wire.label, attachment.wire.diameter, attachment.wire.temperature,
      attachment.wire.kerf, attachment.wire.feedrate), [
        for (c in attachment.cuts) DeclarativeWireCutPath(c.id, c.label, [
          for (wp in c.waypoints) DeclarativeWireCutWaypoint(wp.id, wp.left.copy(), wp.right.copy())
        ])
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

  public static function toPressBrakeJob(attachment:PressBrakeJobAttachment):DeclarativePressBrakeJob {
    return DeclarativePressBrakeJob(attachment.label, [
      for (a in attachment.axes) DeclarativePressBrakeAxis(a.name, a.joint, a.stage)
    ], DeclarativePressBrakeSheet(attachment.sheet.label, attachment.sheet.material, attachment.sheet.thicknessMm,
      attachment.sheet.widthMm, attachment.sheet.lengthMm, attachment.sheet.tensileMpa), [
        for (b in attachment.bends) DeclarativePressBrakeBend(b.id, b.label, b.angleDeg, b.bendLengthMm,
          b.vDieOpeningMm, b.punchRadiusMm, b.backgaugeXMm, b.backgaugeRMm, b.ramStrokeMm, b.bendSpeedMmS,
          b.dwellS, b.requiredTonnageT)
      ]);
  }
}
