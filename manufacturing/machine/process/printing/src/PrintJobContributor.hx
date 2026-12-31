package materia.machine.process.printing;

import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintAxis;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintBed;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintExtruder;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintFilament;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintJob;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintMove;
import materia.machine.process.printing.DeclarativePrintPlayer.DeclarativePrintRegion;
import materia.machine.sim.runtime.ProcessJobs;
import materia.machine.sim.runtime.RuntimeSessionProviders;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SimulationDomainContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;

/** Hands the project's generated or declarative print job to `PrintSessionProvider`. */
class PrintJobContributor implements SimulationDomainContributor {
  public function new() {}

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, document:Null<SimulationProjectHost>):Void {
    if (document == null) return;
    final printJob = ProcessJobs.printJob(document);
    if (printJob != null) {
      build.put(PrintSessionProvider.JOB, printJob);
    } else {
      final printAtt = RuntimeSessionProviders.attachment(document, cap -> cap as? PrintJobAttachment);
      if (printAtt != null) {
        build.put(PrintSessionProvider.DECLARATIVE_JOB, toPrintJob(printAtt));
      }
    }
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
}
