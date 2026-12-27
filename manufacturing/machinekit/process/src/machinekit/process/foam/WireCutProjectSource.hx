package machinekit.process.foam;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import processkit.session.SessionBuildContext;
import processkit.session.SessionRuntimeGeometry;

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
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition>;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord>;
  public private(set) var projectPhysical:Null<AssemblyPhysicalData>;

  public function assemblySceneId(occurrenceId:String):String;
  public function wireSceneObjectFlags(sceneId:String):Null<WireCutSceneObjectFlags>;
  public function wireRuntimeGeometry():SessionRuntimeGeometry;
  public function wireSessionBuildContext():SessionBuildContext;
}
