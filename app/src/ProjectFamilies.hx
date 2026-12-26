package app;

import machinekit.authoring.ProjectPartFamily;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.Connector;
import machinekit.component.MachineKitComponents;
import materia.assembly.AssemblyFrames;
import projectkit.authoring.ProjectModel.ProjectFamily;
import projectkit.authoring.ProjectReader;

/** Only the built-in project adapter interprets family metadata. Projects cannot select arbitrary providers. */
class ProjectFamilies {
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
      final family = project.links.find(link -> link.id == id)?.family
        ?? throw new Exception('Publish part #$id as a family before opening this assembly.');
      final source = parts.get(id) ?? throw new Exception('Missing project part #$id');
      switch bind(project, id, source, family) {
        case Ok(type): registry.register(type);
        case Err(reason): throw new Exception(reason);
      }
    }
    return registry;
  }
}
