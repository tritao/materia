package simkit.blueprint.ui;

import cadkit.ui.PartMaterialDropper;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import std.document.Document;
import std.expression.Value;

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
