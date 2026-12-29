package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.sketch.edit.DimensionInput;
import std.expression.Units;

/** Rebuild every trial from the committed snapshot, preserving untouched units and expressions. */
class PartLengthDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final canReverse:Bool;
  public private(set) var text:String;
  public final label:String;
  public final picks:Null<materia.cad.parametric.HxonEdgePicks>;
  final field:String;
  final create:Null<(Float) -> Result<String, String>>;
  public private(set) var reversed:Bool;
  final originalAmount:Float;
  final originalDirection:Bool;
  public function new(session:HxonDocumentSession, public final id:String, public final kind:String,
      ?create:(Float) -> Result<String, String>,
      ?edges:materia.cad.parametric.HxonEdgePicks) {
    this.create = create;
    field = switch kind {
      case "fillet": "radius";
      case "chamfer": "distance";
      case "extrude", "pad", "pocket": "amount";
      default: throw Exception("Unsupported feature");
    };
    label = if (field == "radius") "Radius" else if (field == "distance") "Distance" else "Depth";
    var amount = 0.0;
    var reverse = false;
    var reversible = false;
    final model = session.partDocument;
    picks = create == null && model != null ? materia.cad.parametric.HxonEdgePicks.existing(model, id) : edges;
    if (create == null) {
      final doc = session.partDocument ?? throw Exception("Missing part");
      final block = doc.blockById(id) ?? throw Exception("Assign a persistent feature ID first");
      final row = session.inspectorRow(id, field);
      if (row == null || !row.isEditableLiteral) throw Exception("Edit the driving expression in HXON");
      amount = switch row.evaluatedValue {
        case Number(value, dimension) if (dimension == Units.LENGTH): value;
        default: throw Exception("Expected a length");
      };
      final feature = doc.featureByBlockId(id);
      final standalone = feature as? ExtrudeFeature;
      final direction = block.field("reversed");
      reverse = standalone != null && standalone.reversed;
      reversible = standalone != null && !standalone.symmetric
        && (direction == null || direction.expression.match(Boolean(_)));
    }
    originalAmount = amount;
    originalDirection = reverse;
    canReverse = reversible;
    text = create == null ? amount + " mm" : "1 mm";
    reversed = reverse;
  }

  public function setInput(text:String, reverse:Bool):Void {
    this.text = text;
    reversed = reverse;
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final reverse = reversed;
    if (!canReverse && reverse != originalDirection) return Err("This feature has a fixed direction");
    final input = DimensionInput.parse(text, materia.cad.parametric.ParameterKind.Length, doc.part.length_unit);
    if (!input.ok || input.name != null || !Math.isFinite(input.canonical) || input.canonical <= 0)
      return Err("Enter a positive " + label.toLowerCase());
    final insert = create;
    if (insert != null) return insert(input.canonical);
    var next = doc.hxon;
    if (input.canonical != originalAmount) next = try next.editField(id, field, Units.lengthMm(input.canonical));
    if (reverse != originalDirection) next = try next.setField(id, "reversed", reverse ? "true" : "false");
    return picks?.update(next, id) ?? Ok(next.source);
  }
}
