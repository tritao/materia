package app.cad;

import app.project.DesignProject;
import app.project.ProjectDocumentSession;
import app.project.ProjectFamilies;
import cadkit.parametric.PartComponent;
import projectkit.authoring.ProjectReader;
import std.expression.Units;
import std.schema.HxonPath;

/** A selection on a specific part revision. Publishing writes the self-describing interface into `.part.hxon`. */
class FamilyDraft implements std.Observable {
  public final inputs:Array<{id:String, name:String}> = [];
  public var expanded:Bool = false;
  public var base:Bool = false;
  public private(set) var message:String = "";
  public private(set) var failed:Bool = false;
  public private(set) var published:Bool = false;
  var chosen:Array<String> = [];
  final owner:ProjectDocumentSession;
  final project:DesignProject;
  final id:String;
  var source:String;

  public function new(owner:ProjectDocumentSession, project:DesignProject, id:String,
      part:cadkit.parametric.DocumentHxon) {
    this.owner = owner;
    this.project = project;
    this.id = id;
    source = part.source;
    final recipe = ProjectReader.PROJECT_PART + id;
    final doc = part.hxon;
    for (block in doc.binding.document.roots[0].children) {
      final key = block.id;
      if (key == null || block.kind != "param") continue;
      final field = block.field("value");
      if (field == null || !field.expression.match(Decimal(_, _))) continue;
      switch doc.model.resolve(doc.blockPath(block) + ".value") {
        case Ok(Number(_, dimension)) if (dimension == Units.LENGTH):
          final name = HxonPath.slug(block.labels[0]);
          inputs.push({id: key, name: name});
        default:
      }
    }
    final legacy = project.links.find(link -> link.id == id)?.family;
    if (ProjectFamilies.resolveFamily(source, legacy) is Ok(found)) {
      if (found != null) {
        published = true;
        base = found.base;
        for (input in inputs) {
          for (_ => targetId in found.inputs) {
            if (targetId == input.id && !chosen.contains(input.id)) chosen.push(input.id);
          }
        }
        message = 'Published $recipe in this part';
      }
    }
  }

  public function matches(current:DesignProject, link:String, text:String):Bool
    return project == current && id == link && source == text;

  public function selected(key:String):Bool return chosen.contains(key);

  public function toggle(key:String):Void {
    chosen = selected(key) ? chosen.filter(item -> item != key) : chosen.concat([key]);
    failed = false;
    message = "";
  }

  public function publish():Void {
    try {
      if (owner.familyDraft() != this
        || owner.isDirty()) {
        throw new Exception("Save the current part before publishing.");
      }
      if (project.read(id).item.document.source != source)
        throw new Exception("The part changed on disk. Reopen it before publishing.");
      final mapping:Map<String, String> = [];
      final selectedIds:Array<String> = [];
      for (input in inputs) {
        if (selected(input.id)) {
          if (mapping.exists(input.name)) throw new Exception('Duplicate input ${input.name}');
          mapping.set(input.name, input.id);
          selectedIds.push(input.id);
        }
      }
      final nextSource = switch PartComponent.setInterface(source, selectedIds, base) {
        case Ok(updated): updated;
        case Err(reason):
          failed = true;
          message = reason;
          return;
      };
      final resolved = switch ProjectFamilies.resolveFamily(nextSource) {
        case Ok(family): family;
        case Err(reason):
          failed = true;
          message = reason;
          return;
      };
      if (!published && resolved == null) {
        failed = true;
        message = "Select at least one input parameter or the base connector to publish.";
        return;
      }
      var boundId = ProjectReader.PROJECT_PART + id;
      if (resolved != null) {
        switch ProjectFamilies.bind(project, id, nextSource, resolved) {
          case Err(reason):
            failed = true;
            message = reason;
            return;
          case Ok(type):
            boundId = type.id;
        }
      }
      final part = owner.scene.part ?? throw new Exception("No open part");
      final changed = switch part.applySource("Update part interface", nextSource) {
        case Ok(didChange): didChange;
        case Err(reason): throw new Exception(reason);
      };
      if (changed) {
        try {
          owner.save();
        } catch (saveFailure:Exception) {
          if (owner.document.canUndo) _ = owner.document.undo();
          throw saveFailure;
        }
      }
      source = nextSource;
      published = resolved != null;
      failed = false;
      message = published ? 'Published $boundId in this part' : "Removed published interface from this part";
    } catch (failure:Exception) {
      failed = true;
      message = failure.message;
    }
  }
}
