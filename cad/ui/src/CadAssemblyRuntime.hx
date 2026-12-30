package materia.cad.ui;

import app.core.project.AssemblySessionHost;
import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.DocumentSessionSurface;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.cad.modeling.AssemblyState;

/** The kernel-backed side of an `AssemblySessionHost`, for the kits that work with its kinematic state. */
interface CadAssemblyRuntime extends AssemblySessionHost {
  /** The kinematic state shown, or null without an assembly. */
  public function kinematicState():Null<AssemblyState>;
  public function localCenters():Null<Map<String, Array<Float>>>;
  public function faceDescriptorMap():Map<String, String>;
  /**
   * A configuration at `record`, independent of the one shown. It shares the shown configuration's compiled model while
   * that is still `definition`'s.
   */
  public function stateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState;
  /** `install` for a caller that already holds the kinematic state. */
  public function installState(definition:Null<AssemblyDefinition>, next:Null<AssemblyState>,
      localCenters:Null<Map<String, Array<Float>>>, unit:Float, ?dependentJointIds:Array<String>,
      ?descriptors:Map<String, String>):Void;
}

/** The `CadAssemblyRuntime` of a session, when its assembly kit provides one. */
class CadAssemblyRuntimes {
  public static function find(session:DocumentSessionSurface):Null<CadAssemblyRuntime>
    return AssemblySessionHosts.of(session) as? CadAssemblyRuntime;

  public static function of(session:DocumentSessionSurface):CadAssemblyRuntime
    return find(session) ?? throw Exception("Document session is missing CadAssemblyRuntime");

  public static function stateAt(session:DocumentSessionSurface, definition:AssemblyDefinition,
      record:Null<AssemblyStateRecord>):AssemblyState
    return find(session)?.stateAt(definition, record) ?? AssemblyState(definition, record);
}
