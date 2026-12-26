package app;

import machinekit.authoring.ProjectPartFamily;
import machinekit.component.ComponentRegistry;
import machinekit.component.Connector;
import machinekit.component.MachineKitComponents;
import materia.assembly.AssemblyFrames;
import projectkit.authoring.ProjectReader;
import std.expression.Units;

/** Approvals belong to one editor instance. Never write into the shared built-in registry. */
class FamilyApprovals {
  final projects:Map<String, ComponentRegistry> = [];

  public function new() {}

  public function registry(manifest:Null<String>):Null<ComponentRegistry>
    return manifest == null ? null : projects.get(manifest);

  public function approve(manifest:String, type:machinekit.component.ComponentType):Void {
    var registry = projects.get(manifest);
    if (registry == null) {
      registry = new ComponentRegistry();
      for (builtin in MachineKitComponents.defaultRegistry().all()) registry.register(builtin);
      projects.set(manifest, registry);
    }
    registry.register(type);
  }
}

/** A selection on a specific part revision. Only an explicit Publish can approve it. */
class FamilyDraft implements std.Observable {
  public final inputs:Array<{id:String, name:String}> = [];
  public var expanded:Bool = false;
  public var base:Bool = false;
  public private(set) var message:String = "";
  public private(set) var published:Bool = false;
  var chosen:Array<String> = [];
  final owner:ProjectDocumentSession;
  final approvals:FamilyApprovals;
  final project:DesignProject;
  final id:String;
  final source:String;

  public function new(owner:ProjectDocumentSession, approvals:FamilyApprovals, project:DesignProject, id:String,
      part:cadkit.parametric.DocumentHxon) {
    this.owner = owner;
    this.approvals = approvals;
    this.project = project;
    this.id = id;
    source = part.source;
    final recipe = ProjectReader.PROJECT_PART + id;
    published = approvals.registry(project.path)?.has(recipe) == true;
    if (published) message = 'Published $recipe for this session';
    final doc = part.hxon;
    for (block in doc.binding.document.roots[0].children) {
      final key = block.id;
      if (key == null || block.kind != "param") continue;
      final field = block.field("value");
      if (field == null || !field.expression.match(Decimal(_, _))) continue;
      switch doc.model.resolve(doc.blockPath(block) + ".value") {
        case Ok(Number(_, dimension)) if (dimension == Units.LENGTH):
          final name = block.labels[0].toLowerCase().replace(" ", "_");
          inputs.push({id: key, name: name});
        default:
      }
    }
  }

  public function matches(current:DesignProject, link:String, text:String):Bool
    return project == current && id == link && source == text;

  public function selected(key:String):Bool return chosen.contains(key);

  public function toggle(key:String):Void {
    if (published) return;
    chosen = selected(key) ? chosen.filter(item -> item != key) : chosen.concat([key]);
    message = "";
  }

  public function publish():Void {
    if (published) return;
    try {
      if (owner.familyDraft() != this
        || owner.isDirty()) throw new Exception("Save the current part before publishing.");
      if (project.read(id).item.document.source != source)
        throw new Exception("The part changed on disk. Reopen it before publishing.");
      final mapping:Map<String, String> = [];
      for (input in inputs) if (selected(input.id)) {
        if (mapping.exists(input.name)) throw new Exception('Duplicate input ${input.name}');
        mapping.set(input.name, input.id);
      }
      final frames:Array<Connector> = base ? [{name: "base", role: Face, frame: AssemblyFrames.rearward(0, 0, 0)}] : [];
      switch ProjectPartFamily.bind(id, source, mapping, frames, project.path) {
        case Err(reason): message = reason;
        case Ok(type):
          approvals.approve(project.path, type);
          published = true;
          message = 'Published ${type.id} for this session';
      }
    } catch (failure:Exception) {
      message = failure.message;
    }
  }
}
