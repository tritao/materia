package app.cad;

import cadkit.parametric.DocumentHxon;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import std.expression.Units;

/** Rebuild every trial from the committed snapshot, preserving untouched units and expressions. */
class PartLengthDraft implements std.Observable implements app.cad.PartFeatureDraft.PartFeatureInput {
  public final id:String;
  public final canReverse:Bool;
  public private(set) var text:String;
  public final label:String;
  public final kind:String;
  public final picks:Null<cadkit.parametric.HxonEdgePicks>;
  final field:String;
  final create:Null<(Float) -> Result<String, String>>;
  public private(set) var reversed:Bool;
  final originalAmount:Float;
  final originalDirection:Bool;
  public function new(session:HxonDocumentSession, id:String, kind:String, ?create:(Float) -> Result<String, String>,
      ?edges:cadkit.parametric.HxonEdgePicks) {
    this.kind = kind;
    this.id = id;
    this.create = create;
    field = switch kind {
      case "fillet": "radius";
      case "chamfer": "distance";
      case "extrude", "pad", "pocket": "amount";
      default: throw new Exception("Unsupported feature");
    };
    label = field == "radius" ? "Radius" : field == "distance" ? "Distance" : "Depth";
    var amount = 0.0;
    var reverse = false;
    var reversible = false;
    final model = session.partDocument;
    picks = create == null && model != null ? cadkit.parametric.HxonEdgePicks.existing(model, id) : edges;
    if (create == null) {
      final doc = session.partDocument ?? throw new Exception("Missing part");
      final block = doc.blockById(id) ?? throw new Exception("Assign a persistent feature ID first");
      final row = session.inspectorRow(id, field);
      if (row == null || !row.isEditableLiteral) throw new Exception("Edit the driving expression in HXON");
      amount = switch row.evaluatedValue {
        case Number(value, dimension) if (dimension == Units.LENGTH): value;
        default: throw new Exception("Expected a length");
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
    final input = DimensionInput.parse(text, cadkit.parametric.ParameterKind.Length, doc.part.length_unit);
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
