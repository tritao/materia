package materia.sim.blueprint.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartComponent;
import materia.project.authoring.ProjectReader;
import materia.sim.blueprint.ui.FamilyPublishPanel.FamilyPublishDraft;
import std.Observable;
import std.expression.Units;
import std.schema.HxonPath;

/** Resolved published family metadata inspected from a `.part.hxon` file. */
typedef PublishedFamilyInfo = {
  final base:Bool;
  final inputs:Map<String, String>;
}

/** Narrow host contract isolating `FamilyDraft` from `app.persistence.DesignProject` and `ProjectDocumentSession`. */
interface FamilyPublishHost {
  public function matches(projectKey:String, linkId:String, source:String):Bool;
  public function isCurrent(draft:FamilyDraft):Bool;
  public function isDirty():Bool;
  public function diskSource():String;
  public function resolveFamily(source:String, ?legacy:Bool):Result<Null<PublishedFamilyInfo>, String>;
  public function bindFamily(nextSource:String, info:PublishedFamilyInfo):Result<String, String>;
  public function applyAndSave(nextSource:String):Void;
}

/** The draft of the open document's part, kept in its session extensions. */
class FamilyDraftSlot {
  @:unobservable public var draft:Null<FamilyDraft> = null;

  public function new() {}
}

/** A selection on a specific part revision. Publishing writes the self-describing interface into `.part.hxon`. */
class FamilyDraft implements FamilyPublishDraft implements Observable {
  public static final DOC_KEY = ExtensionKey<FamilyDraftSlot>("blueprint.family-draft",
    raw -> raw as? FamilyDraftSlot);

  public final inputs:Array<{id:String, name:String}> = [];
  public var expanded:Bool = false;
  public var base:Bool = false;
  public private(set) var message:String = "";
  public private(set) var failed:Bool = false;
  public private(set) var published:Bool = false;
  var chosen:Array<String> = [];
  var source:String;

  public function new(final host:FamilyPublishHost, final id:String, part:DocumentHxon) {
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
    if (host.resolveFamily(source, true) is Ok(found)) {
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

  public function matches(projectKey:String, link:String, text:String):Bool
    return host.matches(projectKey, link, text);

  public function selected(key:String):Bool return chosen.contains(key);

  public function toggle(key:String):Void {
    chosen = selected(key) ? chosen.filter(item -> item != key) : chosen.concat([key]);
    failed = false;
    message = "";
  }

  public function publish():Void {
    try {
      if (!host.isCurrent(this) || host.isDirty()) {
        throw Exception("Save the current part before publishing.");
      }
      if (host.diskSource() != source) {
        throw Exception("The part changed on disk. Reopen it before publishing.");
      }
      final mapping:Map<String, String> = [];
      final selectedIds:Array<String> = [];
      for (input in inputs) {
        if (selected(input.id)) {
          if (mapping.exists(input.name)) throw Exception('Duplicate input ${input.name}');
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
      final resolved = switch host.resolveFamily(nextSource, false) {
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
        switch host.bindFamily(nextSource, resolved) {
          case Err(reason):
            failed = true;
            message = reason;
            return;
          case Ok(typeId):
            boundId = typeId;
        }
      }
      host.applyAndSave(nextSource);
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
