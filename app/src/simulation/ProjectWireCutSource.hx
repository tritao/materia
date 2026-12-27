package app.simulation;

import app.project.ProjectDocumentSession;
import app.project.ProjectSessionBuildContext;
import machinekit.process.foam.WireCutProjectSource;
import machinekit.process.foam.WireCutProjectSource.WireCutSceneObjectFlags;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import processkit.session.SessionBuildContext;
import processkit.session.SessionRuntimeGeometry;

/**
 * Lightweight adapter exposing `ProjectDocumentSession` as a `WireCutProjectSource` for hot-wire
 * cutting providers and preflight without coupling `ProjectDocumentSession` to foam-cutting types.
 */
final class ProjectWireCutSource implements WireCutProjectSource {
  public function new(final session:ProjectDocumentSession) {}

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
    final item = session.scene.object(sceneId);
    return item == null ? null : {dynamicBody: item.dynamicBody, collisionEnabled: item.collisionEnabled};
  }

  public function wireRuntimeGeometry():SessionRuntimeGeometry return session.scene;

  public function wireSessionBuildContext():SessionBuildContext return ProjectSessionBuildContext(session);
}
