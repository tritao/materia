package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.ui.PartMaterialDropper;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import std.document.Document;
import std.expression.Value;

/** The paint bucket while it is out: each click paints the component under it, and `Alt` picks a material up instead. */
class BlueprintPaintMode implements ViewportToolHandle {
  public static inline final ID:String = "materia.sim.blueprint-paint";
  static final SCENE_KEY = ExtensionKey<BlueprintPaintMode>("materia.sim.blueprint-paint-mode",
    raw -> raw as? BlueprintPaintMode);

  public private(set) var materialId:String = "aluminium";
  public private(set) var category:String = PartMaterialDropper.METAL;
  /** What the last click did, or why it was refused. */
  public private(set) var message:String = "";
  public private(set) var failed:Bool = false;

  public function new(final scene:SceneSurface) {}

  @:borrowed public static function active(scene:SceneSurface):Null<BlueprintPaintMode>
    return scene.extensions.get(SCENE_KEY);

  /** Take the bucket out, and put away whichever other tool has the pointer. */
  public static function enable(scene:SceneSurface, session:BlueprintAssemblySession):Bool {
    if (session.closed || session.inContextEdit.active) return false;
    final mode = BlueprintPaintMode(scene);
    session.bindViewportTools(scene).activate(mode);
    scene.extensions.set(SCENE_KEY, mode);
    session.notifyAuthoringToolChanged();
    return true;
  }

  public static function disable(scene:SceneSurface):Bool return scene.extensions.remove(SCENE_KEY);

  /** Returns whether the bucket is out afterwards. */
  public static function toggle(scene:SceneSurface, session:BlueprintAssemblySession):Bool {
    if (!disable(scene)) return enable(scene, session);
    session.notifyAuthoringToolChanged();
    return false;
  }

  public function id():String return ID;

  public function isActive():Bool return active(scene) == this;

  /** Every click is an edit of its own, so there is nothing to keep or drop. */
  public function deactivate(_commit:Bool):Void _ = disable(scene);

  public function statusSummary():Null<String>
    return message == ""
      ? 'Click a component to apply ${PartMaterialDropper.nameOf(materialId)}. Alt-click picks up a material'
      : message;

  public function setCategory(name:String):Void if (PartMaterialDropper.categories().contains(name)) category = name;

  public function choose(id:String):Result<Void, String> {
    materialId = (try PartMaterialDropper.resolve(id)).id;
    message = "";
    failed = false;
    return Ok();
  }

  /** Paint the occurrence, or with `sample` take up its material. False when that was refused, with `message` saying why. */
  public function click(session:BlueprintAssemblySession, occurrenceId:Null<String>, sample:Bool):Bool {
    final outcome:Result<String, String> = if (occurrenceId == null) Err("Point at a component")
      else if (sample) pickUp(session, occurrenceId)
      else paint(session, occurrenceId);
    failed = outcome.isErr();
    message = switch outcome {
      case Ok(text): text;
      case Err(reason): reason;
    };
    session.notifyAuthoringToolChanged();
    return !failed;
  }

  function paint(session:BlueprintAssemblySession, id:String):Result<String, String> {
    _ = try BlueprintMaterialDropper.applyToOccurrence(session, id, materialId);
    return Ok('${PartMaterialDropper.nameOf(materialId)} applied to $id');
  }

  function pickUp(session:BlueprintAssemblySession, id:String):Result<String, String> {
    final found = BlueprintMaterialDropper.sampleMaterialFromOccurrence(session, id);
    if (found == null) return Err("Nothing to pick up: no material is set here");
    try choose(found);
    return Ok("Picked up " + PartMaterialDropper.nameOf(materialId));
  }
}

/** The paint bucket and eyedropper for the occurrences of a `.assembly.hxon`. */
class BlueprintMaterialDropper {
  static inline final INPUT:String = "material";

  static function text(value:Null<Value>):Null<String> return switch value {
    case Text(name) if (name.trim() != ""): name.trim();
    default: null;
  };

  /** The material a component fixes in its own facet. It wins over every input. */
  static function facetMaterial(occurrence:ResolvedOccurrence):Null<String> {
    final fields = occurrence.blueprint?.facet("materialkit.material")?.fields;
    return fields == null ? null : text(fields.get("id")) ?? text(fields.get("value"));
  }

  /**
   * Sets one occurrence's material as one undoable edit. An occurrence has no material of its own: only a component
   * that declares a `material` input takes one, and any other is refused with the reason.
   */
  public static function applyToOccurrence(session:BlueprintAssemblySession, occurrenceId:String,
      materialId:String):Result<Bool, String> {
    final item = try PartMaterialDropper.resolve(materialId);
    final occurrence = session.assembly?.occurrence(occurrenceId);
    if (occurrence == null) return Err('No component "$occurrenceId" in this assembly');
    if (!occurrence.descriptor.inputs.exists(input -> input.name == INPUT)) {
      return Err('"${occurrence.label}" has no material input. Open its part and set the material there');
    }
    if (facetMaterial(occurrence) != null)
      return Err('"${occurrence.label}" has a fixed material that its input cannot change');
    return session.setInput(occurrence.sourceOccurrenceId ?? occurrenceId, INPUT, Text(item.id));
  }

  /** The material of an occurrence: its component's own, its `material` input, or its part's; null when none is set. */
  public static function sampleMaterialFromOccurrence(session:BlueprintAssemblySession,
      occurrenceId:String):Null<String> {
    final occurrence = session.assembly?.occurrence(occurrenceId);
    if (occurrence == null) return null;
    final authored = facetMaterial(occurrence) ?? text(occurrence.resolvedInputs.get(INPUT))
      ?? partMaterial(occurrence);
    if (authored == null) return null;
    return switch PartMaterialDropper.resolve(authored) {
      case Ok(item): item.id;
      case Err(_): authored;
    };
  }

  static function partMaterial(occurrence:ResolvedOccurrence):Null<String> {
    final hxon = occurrence.blueprint?.hxonSource();
    if (hxon == null) return null;
    return switch Document.parse(hxon.source) {
      case Ok(doc) if (doc.roots.length > 0):
        switch doc.roots[0].field(INPUT)?.expression {
          case Text(name) if (name.trim() != ""): name.trim();
          default: null;
        };
      default: null;
    };
  }
}
