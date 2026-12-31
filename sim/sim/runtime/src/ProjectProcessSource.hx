package materia.sim.runtime;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionRuntimeGeometry;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;

/** Project geometry and placement as seen by stock and preflight adapters. */
final class ProjectProcessSource {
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

  public function objectFlags(sceneId:String):Null<{final dynamicBody:Bool, final collisionEnabled:Bool}> {
    return session.simulationScene().objectFlags(sceneId);
  }

  public function runtimeGeometry():SessionRuntimeGeometry return session.simulationScene();

  public function sessionBuildContext():SessionBuildContext return session.sessionBuildContext();
}
