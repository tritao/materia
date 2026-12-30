package app.core.project;

import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.properties.PropertyDescriptor;

/** What a domain kit adds to the assembly occurrences of one document. */
interface AssemblyOccurrenceContributor {
  /** Prepares `scene` before its occurrences are declared. */
  public function configureScene(scene:SceneSurface):Void;
  /** Properties listed before the joint properties of an occurrence; null outside the assembly. */
  public function occurrenceProperties(occurrenceId:Null<String>):Array<PropertyDescriptor>;
  /** Called after an assembly runtime is installed over `scene`. */
  public function assemblyInstalled(scene:SceneSurface):Void;
}

/** Extension slot for `AssemblyOccurrenceContributor`. */
class AssemblyOccurrenceContributors {
  public static final KEY = ExtensionKey<AssemblyOccurrenceContributor>("assembly.occurrence-contributor",
    raw -> raw as? AssemblyOccurrenceContributor);
}
