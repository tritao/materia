package app.project;

import cadkit.parametric.PartComponent;
import machinekit.authoring.ProjectPartFamily;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.Connector;
import machinekit.component.MachineKitComponents;
import materia.assembly.AssemblyFrames;
import projectkit.authoring.ProjectModel.ProjectFamily;
import projectkit.authoring.ProjectModel.ProjectLink;
import projectkit.authoring.ProjectReader;

/**
 * Discovers and binds published project parts from their self-describing `.part.hxon` interfaces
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

  public static function bind(project:DesignProject, id:String, source:String,
      family:ProjectFamily):Result<ComponentType, String> {
    final frames:Array<Connector> = family.base
      ? [{name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}] : [];
    return ProjectPartFamily.bind(id, source, family.inputs, frames, project.path);
  }

  /** Resolve just the declared recipes from ProjectKit's checked snapshot, without reopening files. */
  public static function registry(project:DesignProject, document:std.document.Document,
      parts:Map<String, String>):Null<ComponentRegistry> {
    var registry:Null<ComponentRegistry> = null;
    for (block in document.roots[0].children) {
      final id = ProjectReader.projectPartId(block);
      if (id == null) continue;
      if (registry == null) {
        registry = new ComponentRegistry();
        for (builtin in MachineKitComponents.defaultRegistry().all()) registry.register(builtin);
      }
      if (registry.has(ProjectReader.PROJECT_PART + id)) continue;
      final source = parts.get(id) ?? throw new Exception('Missing project part #$id');
      final legacy = project.links.find(link -> link.id == id)?.family;
      final family = switch resolveFamily(source, legacy) {
        case Ok(found):
          if (found == null) throw new Exception('Publish part #$id as a family before opening this assembly.');
          found;
        case Err(reason): throw new Exception(reason);
      };
      switch bind(project, id, source, family) {
        case Ok(type): registry.register(type);
        case Err(reason): throw new Exception(reason);
      }
    }
    return registry;
  }
}
