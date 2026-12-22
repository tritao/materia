package app;

import cadkit.parametric.DocumentHxd;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import std.expression.Units;

/** Rebuild every trial from the committed snapshot, preserving untouched units and expressions. */
class PartLengthDraft implements std.Observable {
  public final id:String;
  public final canReverse:Bool;
  public var text(default, null):String;
  public final label:String;
  public final kind:String;
  final field:String;
  final create:Null<Float->Result<String, String>>;
  public var reversed(default, null):Bool;
  final originalAmount:Float;
  final originalDirection:Bool;
  public var validSource:Null<String>;
  public var pending(default, null):Bool = false;
  @:unobservable var deadline:Float = 0;

  public function queue(text:String, now:Float):Void {
    validSource = null;
    this.text = text;
    deadline = now + 0.25;
    pending = true;
  }

  public function ready(now:Float):Bool return pending && now >= deadline;

  public function new(session:HxdDocumentSession, id:String, kind:String, ?create:Float->Result<String, String>) {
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
    if (create == null) {
      final doc = session.partDocument ?? throw new Exception("Missing part");
      final block = doc.blockById(id) ?? throw new Exception("Assign a persistent feature ID first");
      final row = session.inspectorRow(id, field);
      if (row == null || !row.isEditableLiteral) throw new Exception("Edit the driving expression in HXD");
      amount = switch row.evaluatedValue {
        case Number(value, dimension) if (dimension == Units.LENGTH): value;
        default: throw new Exception("Expected a length");
      };
      final feature = doc.featureByBlockId(id);
      final standalone:Null<ExtrudeFeature> = feature is ExtrudeFeature ? cast feature : null;
      final direction = block.field("reversed");
      reverse = standalone != null && standalone.reversed;
      reversible = standalone != null && !standalone.symmetric && (direction == null || direction.expression.match(Boolean(_)));
    }
    originalAmount = amount;
    originalDirection = reverse;
    canReverse = reversible;
    text = create == null ? amount + " mm" : "1 mm";
    reversed = reverse;
    validSource = create == null ? session.source : null;
  }

  public function candidate(doc:DocumentHxd, text:String, reverse:Bool):Result<String, String> {
    pending = false;
    validSource = null;
    this.text = text;
    if (!canReverse && reverse != originalDirection) return Err("This feature has a fixed direction");
    reversed = reverse;
    final input = DimensionInput.parse(text, cadkit.parametric.ParameterKind.Length, doc.part.length_unit);
    if (!input.ok || input.name != null || !Math.isFinite(input.canonical) || input.canonical <= 0)
      return Err("Enter a positive " + label.toLowerCase());
    final insert = create;
    if (insert != null) return insert(input.canonical);
    var next = doc.hxd;
    if (input.canonical != originalAmount) next = try next.editField(id, field, Units.lengthMm(input.canonical));
    if (reverse != originalDirection) next = try next.setField(id, "reversed", reverse ? "true" : "false");
    return Ok(next.source);
  }
}
