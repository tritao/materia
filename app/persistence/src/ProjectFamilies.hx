package app.persistence;

import materia.project.authoring.ProjectModel.ProjectFamily;
import materia.project.authoring.PurePartComponent;

/**
 * Discovers published project part interfaces from their self-describing `.part.hxon` declarations
 * (`export = true` parameters and `port` blocks), with fallback to legacy `.project.hxon` `family` blocks
 * only when the `.part.hxon` declares neither exported parameters nor ports.
 */
class ProjectFamilies {
  /**
   * Resolve a part's published family interface directly from `.part.hxon`, falling back to `legacy`
   * only when the `.part.hxon` declares neither exported parameters nor ports.
   */
  public static function resolveFamily(source:String,
      ?legacy:ProjectFamily):Result<Null<ProjectFamily>, String> {
    final iface = try PurePartComponent.readInterface(source);
    if (iface.exportedParams.length > 0 || iface.ports.length > 0) {
      final inputs:Map<String, String> = [];
      for (param in iface.exportedParams) {
        final id = param.id;
        if (id == null) return Err('Exported parameter "${param.name}" requires an explicit #id');
        inputs.set(param.name, id);
      }
      return Ok({inputs: inputs, base: iface.hasBasePort});
    }
    return Ok(legacy);
  }
}
