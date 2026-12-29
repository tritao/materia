package materia.sim.runtime;

import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.machine.process.foam.WireCutProjectSource;
import materia.machine.process.foam.WireCutProjectSource.WireCutSceneObjectFlags;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionRuntimeGeometry;

/**
 * Lightweight adapter exposing a `SimulationProjectHost` as a `WireCutProjectSource` for hot-wire
 * cutting providers and preflight without coupling the host to foam-cutting types.
 */
final class ProjectWireCutSource implements WireCutProjectSource {
  public function new(final session:SimulationProjectHost) {}

  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }

  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }

  public var projectPhysical:Null<AssemblyPhysicalData> {
    get return session.projectPhysical;
  }

  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);

  public function wireSceneObjectFlags(sceneId:String):Null<WireCutSceneObjectFlags> {
    return session.simulationScene().objectFlags(sceneId);
  }

  public function wireRuntimeGeometry():SessionRuntimeGeometry return session.simulationScene();

  public function wireSessionBuildContext():SessionBuildContext return session.sessionBuildContext();
}
