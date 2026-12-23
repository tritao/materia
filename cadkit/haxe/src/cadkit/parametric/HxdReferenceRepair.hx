package cadkit.parametric;

import cadkit.parametric.DocumentHxdSchema;
import cadkit.sketch.FaceWorkplane;
import std.document.Block;
import std.expression.Units;
import std.json.Json;

typedef HxdPickTarget = {
  final id:String;
  final owner:String;
  final field:String;
  final producer:String;
  final label:String;
}

/** Repair is scoped to the original input solid. Only literal named picks are replaceable. */
class HxdReferenceRepair {
  public final target:HxdPickTarget;
  public final support:DocumentHxd;
  public final edge:Bool;

  static function literal(block:Block, key:String):Null<String> {
    final field = block.field(key);
    if (field == null) return null;
    return switch field.expression {
      case Text(value): value;
      default: null;
    };
  }

  public static function targets(owner:Block):Array<HxdPickTarget> {
    final result:Array<HxdPickTarget> = [];
    final ownerId = owner.id;
    if (ownerId == null) return result;
    final stableOwner:String = ownerId;
    function add(block:Block, source:String, field:String, label:String):Void {
      final id = block.id;
      final producer = literal(block.kind == "edge" ? owner : block, source);
      if (id == null || producer == null || literal(block, field) == null) return;
      result.push({id:id, owner:stableOwner, field:field, producer:producer, label:label});
    }
    switch owner.kind {
      case "fillet", "chamfer":
        add(owner, "source", "edge_name", "edge");
        for (child in owner.children) if (child.kind == "edge")
          add(child, "source", "edge_name", "edge #" + child.id);
      case "sweep": add(owner, "path", "edge_name", "path edge");
      case "shell", "draft": add(owner, "source", "face_name", "face");
      case "hole": add(owner, "target", "face_name", "face");
      case "constrained":
        add(owner, "support", "face_name", "face");
        for (child in owner.children) if (child.kind == "projectEdge")
          add(child, "source", "edge_name", "projection #" + child.id);
      default:
    }
    return result;
  }

  public static function open(source:String, ownerId:String, id:String):Result<HxdReferenceRepair, String> {
    final hxd = try DocumentHxdSchema.open(source, Units.metricMm());
    final owner = hxd.blockById(ownerId);
    if (owner == null) return Err("Missing feature to repair");
    final target = targets(owner).find(t -> t.id == id);
    if (target == null) return Err("Select a named face or edge reference");
    final support = try DocumentHxd.repairSupport(hxd, target.producer);
    return Ok(new HxdReferenceRepair(target, support));
  }

  function new(target:HxdPickTarget, support:DocumentHxd) {
    this.target = target;
    this.support = support;
    edge = target.field == "edge_name";
  }

  public function close():Void support.close();

  public function replace(index:Int):Result<String, String> {
    final block = support.blockById(target.id);
    if (block == null || index < 0) return Err(edge ? "Pick an edge" : "Pick a planar face");
    final shape = support.result();
    var next = support.hxd;
    var name:String;
    if (edge) {
      if (index >= shape.subshapeCount(CadKit.ShapeKind.Edge)) return Err("Pick an edge again");
      final selected = shape.subshape(CadKit.ShapeKind.Edge, index);
      defer selected.close();
      final pick = HxdEdgeSelector.capture(shape, selected);
      final geometry = literal(block, "edge_geometry");
      if (geometry != null && geometry != "any" && geometry != pick.geometry)
        return Err("Choose an edge of the original curve type");
      name = pick.name;
    } else {
      final pick = new HxdFaceSupport(support, index, FaceWorkplane.xForNormal);
      name = pick.name;
      final axis = block.field("face_axis");
      if (axis != null) switch axis.expression {
        case Items(values):
          for (value in values) if (!value.match(Decimal(_, _) | Negative(Decimal(_, _))))
            return Err("Edit the driving face axis in HXD");
        default: return Err("Edit the driving face axis in HXD");
      }
      final n = pick.normal;
      next = try next.setField(target.id, "face_axis", '[${n.x}, ${n.y}, ${n.z}]');
    }
    if (literal(block, target.field) == name) return Err("Choose a different reference");
    return Ok((try next.setField(target.id, target.field, Json.print(Text(name)))).source);
  }
}
