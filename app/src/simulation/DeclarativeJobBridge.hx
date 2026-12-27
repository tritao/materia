package app.simulation;

import componentkit.commands.MachiningJobExtension.MachiningJobAttachment;
import componentkit.commands.PrintJobExtension.PrintJobAttachment;
import componentkit.commands.WireCutJobExtension.WireCutJobAttachment;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutAxis;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutJob;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutPath;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutStock;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWaypoint;
import machinekit.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWire;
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
}
