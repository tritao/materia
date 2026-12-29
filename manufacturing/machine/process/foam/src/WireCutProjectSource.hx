package materia.machine.process.foam;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionRuntimeGeometry;

/** Fixed/dynamic scene flags needed by wire-cut collision preflight for an occurrence. */
typedef WireCutSceneObjectFlags = {
  final dynamicBody:Bool;
  final collisionEnabled:Bool;
}

/**
 * Minimal project contract read by hot-wire cutting preflight, guide observation, and playback.
 * Implemented directly by the host document session without coupling `machinekit.process.foam` to `app`.
 */
interface WireCutProjectSource {
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get;
  }

  public function assemblySceneId(occurrenceId:String):String;
  public function wireSceneObjectFlags(sceneId:String):Null<WireCutSceneObjectFlags>;
  public function wireRuntimeGeometry():SessionRuntimeGeometry;
  public function wireSessionBuildContext():SessionBuildContext;
}
