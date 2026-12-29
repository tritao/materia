package materia.cad.ui;

import app.core.ui.DraftInput;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.HxonBlockWriter;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import materia.cad.ui.PartFeatureDraft.PartFeatureInput;
import materia.cad.ui.PartPushPullDraft.PartFacePick;
import std.expression.Units;

/** One typed length of a B-Rep edit, in millimetres. */
class BrepEditValue implements std.Observable {
  public final original:Float;

  public function new(public final field:String, public final label:String, public var mm:Float) {
    original = mm;
  }
}

/**
 * A live edit of the solid's own faces or edges, which only the exact kernel can preview: a face stretch (`offset_face`)
 * or the radii of a variable fillet. A new edit writes its block through `create`; a reopened one changes its fields.
 */
class PartBrepEditDraft implements std.Observable implements PartFeatureInput {
  /** The stretched face, for the drag handle; null for a fillet or a reopened edit. */
  public final face:Null<PartFacePick>;
  final create:Null<(Array<BrepEditValue>) -> Result<String, String>>;

  function new(public final id:String, public final kind:String, public final values:Array<BrepEditValue>,
      ?create:(Array<BrepEditValue>) -> Result<String, String>, ?face:PartFacePick) {
    this.create = create;
    this.face = face;
  }

  /** Stretch the picked flat face, keeping the angles of the faces beside it. It starts at rest. */
  public static function stretch(session:HxonDocumentSession, faceIndex:Int):Result<PartBrepEditDraft, String> {
    final doc = session.partDocument;
    if (doc == null) return Err("Missing part");
    final face = try PartFacePick.of(session, faceIndex);
    final alloc = HxonBlockWriter.nextId(doc, "of", session.sceneTree().map(node -> node.label), "Stretch face");
    final name = face.support.name;
    return Ok(PartBrepEditDraft(alloc.id, "stretch face", [BrepEditValue("distance", "Distance", 0.0)], values -> {
      final block = HxonBlockWriter.block("offset_face", 'Stretch face ${alloc.number}', alloc.id)
        .ref("source", face.solidId).listStrings("faces", [name]).lengthMm("distance", values[0].mm);
      return HxonPartAuthoring.appendOutputTo(doc.hxon, alloc.id, block.build());
    }, face));
  }

  /** A new variable fillet; `fields` choose its source and edges. */
  public static function variableFillet(doc:DocumentHxon, alloc:{id:String, number:Int},
      fields:(HxonBlockWriter) -> Void):PartBrepEditDraft {
    final values = [BrepEditValue("radius_start", "Start radius", 1.0), BrepEditValue("radius_end", "End radius", 2.0)];
    return PartBrepEditDraft(alloc.id, "variable fillet", values, set -> {
      final block = HxonBlockWriter.block("fillet", 'Variable fillet ${alloc.number}', alloc.id);
      for (value in set) block.lengthMm(value.field, value.mm);
      fields(block);
      return HxonPartAuthoring.appendOutputTo(doc.hxon, alloc.id, block.build());
    });
  }

  /** Reopen the authored `offset_face` or variable `fillet` block `id`. */
  public static function reopen(session:HxonDocumentSession, kind:String, id:String):PartBrepEditDraft {
    function value(field:String, label:String):BrepEditValue {
      final row = session.inspectorRow(id, field);
      if (row == null || !row.isEditableLiteral) throw Exception("Edit the driving expression in HXON");
      return switch row.evaluatedValue {
        case Number(mm, dimension) if (dimension == Units.LENGTH): BrepEditValue(field, label, mm);
        default: throw Exception("Expected a length");
      };
    }
    return kind == "offset_face"
      ? PartBrepEditDraft(id, "stretch face", [value("distance", "Distance")])
      : PartBrepEditDraft(id, "variable fillet",
      [value("radius_start", "Start radius"), value("radius_end", "End radius")]);
  }

  /** Whether the value may be negative: a stretch can push a face in, but a radius cannot be. */
  public var signed:Bool {
    get return kind == "stretch face";
  }

  public function setValue(index:Int, mm:Float):Bool {
    if (!Math.isFinite(mm) || (!signed && mm <= 0.0)) return false;
    values[index].mm = mm.roundTo(6);
    return true;
  }

  /** Apply a typed length such as `3mm` or `-2.5`; false when it is not one the edit allows. */
  public function typeValue(index:Int, text:String, defaultUnit:String = "mm"):Bool {
    final command = DraftInput.parseVcb(text);
    final mm = command == null ? null : DraftInput.vcbMillimetres(command, defaultUnit);
    return mm != null && setValue(index, mm);
  }

  public function step(deltaMm:Float):Void {
    for (index in 0...values.length) _ = setValue(index, values[index].mm + deltaMm);
  }

  public function flip():Void {
    if (signed) _ = setValue(0, -values[0].mm);
  }

  public function status():String {
    if (signed) return "Stretch Face " + PartDraftFields.signedText(values[0].mm);
    return "Variable Fillet " + values.map(value -> PartDraftFields.lengthText(value.mm)).join(" → ");
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    if (signed && Math.abs(values[0].mm) < 1e-4) return Err("Type a distance to stretch the face");
    final insert = create;
    if (insert != null) return insert(values);
    var next = doc.hxon;
    for (value in values) {
      if (value.mm != value.original) next = try next.editField(id, value.field, Units.lengthMm(value.mm));
    }
    return Ok(next.source);
  }
}
