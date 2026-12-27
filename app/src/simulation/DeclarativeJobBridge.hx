package app.simulation;

import componentkit.commands.MachiningJobExtension.MachiningJobAttachment;
import componentkit.commands.MissionJobExtension.MissionJobAttachment;
import componentkit.commands.PressBrakeJobExtension.PressBrakeJobAttachment;
import componentkit.commands.PrintJobExtension.PrintJobAttachment;
import componentkit.commands.WireCutJobExtension.WireCutJobAttachment;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutAxis;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutJob;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutPath;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutStock;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWaypoint;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWire;
import machinekit.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeAxis;
import machinekit.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeBend;
import machinekit.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeJob;
import machinekit.process.pressbrake.DeclarativePressBrakePlayer.DeclarativePressBrakeSheet;
import processkit.session.DeclarativeMissionPlayer.DeclarativeMissionJob;
import processkit.session.DeclarativeMissionPlayer.DeclarativeMissionJoint;
import processkit.session.DeclarativeMissionPlayer.DeclarativeMissionJointTarget;
import processkit.session.DeclarativeMissionPlayer.DeclarativeMissionStep;
import processkit.session.DeclarativeMissionPlayer.DeclarativeMissionTool;
import toolpathkit.motion.DeclarativeCncPlayer.DeclarativeCncAxis;
import toolpathkit.motion.DeclarativeCncPlayer.DeclarativeCncJob;
import toolpathkit.motion.DeclarativeCncPlayer.DeclarativeCncOperation;
import toolpathkit.motion.DeclarativeCncPlayer.DeclarativeCncStock;
import toolpathkit.motion.DeclarativeCncPlayer.DeclarativeCncTool;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintAxis;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintBed;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintExtruder;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintFilament;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintJob;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintMove;
import toolpathkit.motion.DeclarativePrintPlayer.DeclarativePrintRegion;

/** Translates pure-data `.job.hxon` extension attachments into domain Play Mode job contracts. */
class DeclarativeJobBridge {
  public static function toCncJob(attachment:MachiningJobAttachment):DeclarativeCncJob {
    return DeclarativeCncJob(attachment.label, attachment.machine?.spindleOccurrence, [
      for (a in attachment.axes) DeclarativeCncAxis(a.name, a.joint, a.stage)
    ], DeclarativeCncStock(attachment.stock.label, attachment.stock.material, attachment.stock.x,
      attachment.stock.y, attachment.stock.z, attachment.stock.origin.copy()), [
        for (t in attachment.tools) DeclarativeCncTool(t.id, t.label, t.diameter, t.flutes, t.rpm)
      ], [
        for (op in attachment.operations) DeclarativeCncOperation(op.id, op.label, op.kind, op.toolId,
          op.feedrate, op.depth, op.stepdown, op.boundsX, op.boundsY)
      ]);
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
