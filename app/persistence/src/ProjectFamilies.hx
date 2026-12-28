package app.persistence;

import cadkit.parametric.PartComponent;
import projectkit.authoring.ProjectModel.ProjectFamily;
import projectkit.authoring.ProjectModel.ProjectLink;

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
    final iface = try PartComponent.readInterface(source);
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

  /** Whether a `.part.hxon` source (or its legacy manifest `family`) publishes a component interface. */
  public static function isPublished(source:String, ?legacy:ProjectFamily):Bool {
    return switch resolveFamily(source, legacy) {
      case Ok(family): family != null;
      case Err(_): false;
    };
  }

  /** Whether a project part link publishes a self-describing `.part.hxon` interface (or legacy manifest `family`). */
  public static function isLinkPublished(project:DesignProject, link:ProjectLink):Bool {
    if (link.kind != Part) return false;
    return switch std.fs.Files.readText(project.location(link)) {
      case Ok(source): isPublished(source, link.family);
      case Err(_): link.family != null;
    };
  }
}
