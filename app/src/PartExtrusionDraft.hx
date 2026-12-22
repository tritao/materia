package app;

import cadkit.parametric.DocumentHxd;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.edit.DimensionInput;
import std.expression.Units;

/** Rebuild every trial from the committed snapshot, preserving untouched units and expressions. */
class PartExtrusionDraft implements std.Observable {
  public final id:String;
  public final canReverse:Bool;
  public var depth(default, null):String;
  public var reversed(default, null):Bool;
  final originalAmount:Float;
  final originalDirection:Bool;
  public var validSource:Null<String>;
  public var pending(default, null):Bool = false;
  @:unobservable var deadline:Float = 0;

  public function queue(text:String, now:Float):Void {
    validSource = null;
    depth = text;
    deadline = now + 0.25;
    pending = true;
  }

  public function ready(now:Float):Bool return pending && now >= deadline;

  public function new(session:HxdDocumentSession, id:String) {
    final doc = session.partDocument ?? throw new Exception("Missing part");
    final block = doc.blockById(id) ?? throw new Exception("Assign a persistent feature ID first");
    final row = session.inspectorRow(id, "amount");
    if (row == null || !row.isEditableLiteral) throw new Exception("Edit the driving depth expression in HXD");
    final amount = switch row.evaluatedValue {
      case Number(value, dimension) if (dimension == Units.LENGTH): value;
      default: throw new Exception("Expected an extrusion length");
    };
    final feature = doc.featureByBlockId(id);
    final standalone:Null<ExtrudeFeature> = feature is ExtrudeFeature ? cast feature : null;
    final direction = block.field("reversed");
    this.id = id;
    originalAmount = amount;
    originalDirection = standalone != null && standalone.reversed;
    canReverse = standalone != null && !standalone.symmetric && (direction == null || direction.expression.match(Boolean(_)));
    depth = amount + " mm";
    reversed = originalDirection;
    validSource = session.source;
  }

  public function candidate(doc:DocumentHxd, text:String, reverse:Bool):Result<String, String> {
    pending = false;
    validSource = null;
    depth = text;
    if (!canReverse && reverse != originalDirection) return Err("The extrusion direction is constrained");
    reversed = reverse;
    final input = DimensionInput.parse(text, cadkit.parametric.ParameterKind.Length, doc.part.length_unit);
    if (!input.ok || input.name != null || !Math.isFinite(input.canonical) || input.canonical <= 0)
      return Err("Enter a positive extrusion depth");
    var next = doc.hxd;
    if (input.canonical != originalAmount) next = try next.editField(id, "amount", Units.lengthMm(input.canonical));
    if (reverse != originalDirection) next = try next.setField(id, "reversed", reverse ? "true" : "false");
    return Ok(next.source);
  }
}
