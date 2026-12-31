package materia.machine.process.foam;

import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutAxis;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutJob;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutPath;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutStock;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWaypoint;
import materia.machine.process.foam.DeclarativeWireCutPlayer.DeclarativeWireCutWire;
import materia.process.foam.WireCutJob;
import materia.process.session.SessionBuild;
import materia.sim.SimWorldOptions;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.ProjectProcessSource;
import materia.sim.runtime.RuntimeSessionProviders;
import materia.sim.runtime.SimulationDomainContributor.ProcessHeater;
import materia.sim.runtime.SimulationDomainContributor.SimulationProcessContributor;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationHostSurface.WireCutJobCarrier;
import materia.toolpath.motion.WireCutConfiguration;

typedef WireJobReader = (WireCutJobCarrier) -> Null<WireCutJob>;

class WireCutContributor implements SimulationProcessContributor {
  public function new(final read:WireJobReader) {}

  function jobOf(project:SimulationProjectHost):Null<WireCutJob> {
    for (record in project.attachedContributorRecords()) {
      final carrier = record.payload as? WireCutJobCarrier;
      if (carrier != null) return read(carrier);
    }
    return null;
  }

  public function freeStock(project:SimulationProjectHost, free:Map<String, Bool>):Void {
    final job = jobOf(project);
    if (job != null) {
      for (source in job.stockSources) free.set(source.occurrence, true);
    }
  }

  public function solver(project:SimulationProjectHost, fidelity:SimulationFidelity):Null<SimWorldOptions> {
    // Offcuts can create thousands of contacts. Avoid the quadratic no-slip matrix for a wire with no lateral load.
    return jobOf(project) == null ? null : {
      fidelity: fidelity,
      arenaMemoryBytes: 256 * 1024 * 1024,
      noslipIterations: 0
    };
  }

  public function heater(project:SimulationProjectHost, controller:Null<String>):Null<ProcessHeater> {
    final job = jobOf(project)?.specification;
    if (job == null || (controller != null && job.program.controllerId != controller)) return null;
    final config = WireCutConfiguration(job);
    return {
      mount: job.supply.mount,
      setup: config.newHeaterSetup(),
      channels: config.heaterChannels,
      stepTickHz: () -> job.program.controller?.stepTickHz ?? throw "Wire job needs its controller step rate"
    };
  }

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, document:Null<SimulationProjectHost>):Void {
    if (document == null) return;
    final wireJob = jobOf(document);
    if (wireJob != null) {
      build.put(WireCutSessionProvider.JOB, wireJob);
      build.put(WireCutSessionProvider.PROJECT, ProjectProcessSource(document));
    } else {
      final wireAtt = RuntimeSessionProviders.attachment(document, cap -> cap as? WireCutJobAttachment);
      if (wireAtt != null) {
        build.put(WireCutSessionProvider.DECLARATIVE_JOB, toWireCutJob(wireAtt));
        build.put(WireCutSessionProvider.PROJECT, ProjectProcessSource(document));
      }
    }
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
