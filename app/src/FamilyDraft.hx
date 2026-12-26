package app;

import projectkit.authoring.ProjectReader;
import std.expression.Units;

/** A selection on a specific part revision. Only an explicit Publish can approve it. */
class FamilyDraft implements std.Observable {
  public final inputs:Array<{id:String, name:String}> = [];
  public var expanded:Bool = false;
  public var base:Bool = false;
  public private(set) var message:String = "";
  public private(set) var published:Bool = false;
  var chosen:Array<String> = [];
  final owner:ProjectDocumentSession;
  final project:DesignProject;
  final id:String;
  final source:String;

  public function new(owner:ProjectDocumentSession, project:DesignProject, id:String,
      part:cadkit.parametric.DocumentHxon) {
    this.owner = owner;
    this.project = project;
    this.id = id;
    source = part.source;
    final recipe = ProjectReader.PROJECT_PART + id;
    published = project.links.find(link -> link.id == id)?.family != null;
    if (published) message = 'Published $recipe in this project';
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
      final family:projectkit.authoring.ProjectModel.ProjectFamily = {inputs: mapping, base: base};
      switch ProjectFamilies.bind(project, id, source, family) {
        case Err(reason): message = reason;
        case Ok(type):
          project.edit(PublishFamily(id, family));
          published = true;
          message = 'Published ${type.id} in this project';
      }
    } catch (failure:Exception) {
      message = failure.message;
    }
  }
}
