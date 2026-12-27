package cadkit.parametric;

import cadkit.parametric.DocumentHxonSchema;
import cadkit.sketch.FaceWorkplane;
import std.document.Block;
import std.expression.Units;
import std.json.Json;

typedef HxonPickTarget = {
  final id:String;
  final owner:String;
  final field:String;
  final producer:String;
  final label:String;
}

/** Repair is scoped to the original input solid. Only literal named picks are replaceable. */
class HxonReferenceRepair {
  public final target:HxonPickTarget;
  public final support:DocumentHxon;
  public final edge:Bool;

  static function literal(block:Block, key:String):Null<String> {
    final field = block.field(key);
    if (field == null) return null;
    return switch field.expression {
      case Text(value), Reference(value): value;
      default: null;
    };
  }

  public static function targets(owner:Block):Array<HxonPickTarget> {
    final result:Array<HxonPickTarget> = [];
    final ownerId = owner.id;
    if (ownerId == null) return result;
    final stableOwner:String = ownerId;
    function add(block:Block, source:String, field:String, label:String):Void {
      final id = block.id;
      final producer = literal(block.kind == "edge" ? owner : block, source);
      if (id == null || producer == null || literal(block, field) == null) return;
      result.push({id: id, owner: stableOwner, field: field, producer: producer, label: label});
    }
    switch owner.kind {
      case "fillet", "chamfer":
        add(owner, "source", "edge_name", "edge");
        for (child in owner.children) {
          if (child.kind == "edge")
            add(child, "source", "edge_name", "edge #" + child.id);
        }
      case "sweep": add(owner, "path", "edge_name", "path edge");
      case "shell", "draft": add(owner, "source", "face_name", "face");
      case "hole": add(owner, "target", "face_name", "face");
      case "constrained":
        add(owner, "support", "face_name", "face");
        for (child in owner.children) {
          if (child.kind == "projectEdge")
            add(child, "source", "edge_name", "projection #" + child.id);
        }
      default:
    }
    return result;
  }

  /** Probe each available producer once. Blocked consumers are retried after upstream repairs. */
  public static function broken(source:String, ?extensions:Array<PartHxonExtension>):Array<HxonPickTarget> {
    final hxon = switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(value): value;
      case Err(_): return [];
    };
    final issues:Array<HxonPickTarget> = [];
    final supports = new Map<String, DocumentHxon>();
    defer {
      for (support in supports) support.close();
    }
    final blocked = new Map<String, Bool>();
    function active(block:Block):Bool {
      return block.field("active") == null
        || !hxon.model.resolve(hxon.blockPath(block) + ".active").match(Ok(Boolean(false)));
    }
    function inspect(owner:Block):Void {
      if (!active(owner)) return;
      for (target in targets(owner)) {
        if (blocked.exists(target.producer)) continue;
        var support = supports.get(target.producer);
        if (support == null) {
          switch DocumentHxon.repairSupport(hxon, target.producer, extensions) {
            case Ok(doc):
              supports.set(target.producer, doc);
              support = doc;
            case Err(_):
              blocked.set(target.producer, true);
              continue;
          }
        }
        final block = hxon.blockById(target.id);
        if (block == null || support == null) continue;
        final name = literal(block, target.field);
        if (name == null) continue;
        try {
          final recipe = if (target.field == "edge_name") {
            HxonEdgeSelector.recipe(name, literal(block, "edge_geometry") ?? "any");
          } else {
            final axis = switch hxon.model.resolve(hxon.blockPath(block) + ".face_axis") {
              case Ok(List(values)): [for (v in values) switch v {
                  case Number(n, _): n;
                  default: throw new ParametricError("Invalid normal");
                }];
              default: [0.0, 0.0, 1.0];
            };
            HxonFaceSupport.recipe(DocumentHxonCompiler.resolveVector(axis, target.id), name, "all", false);
          };
          for (shape in recipe.resolve(support.result())) shape.close();
        } catch (_:Exception) issues.push(target);
      }
    }
    for (node in hxon.binding.document.roots[0].children) {
      if (node.kind == "body") {
        if (active(node)) {
          for (child in node.children) inspect(child);
        }
      } else {
        inspect(node);
      }
    }
    return issues;
  }

  /** A temporary evaluation for display only. The caller owns the returned document. */
  public static function preview(source:String, feature:String,
      ?extensions:Array<PartHxonExtension>):Result<DocumentHxon, String> {
    final hxon = try DocumentHxonSchema.open(source, Units.metricMm());
    return DocumentHxon.repairSupport(hxon, feature, extensions);
  }

  public static function open(source:String, ownerId:String, id:String,
      ?extensions:Array<PartHxonExtension>):Result<HxonReferenceRepair, String> {
    final hxon = try DocumentHxonSchema.open(source, Units.metricMm());
    final owner = hxon.blockById(ownerId);
    if (owner == null) return Err("Missing feature to repair");
    final target = targets(owner).find(t -> t.id == id);
    if (target == null) return Err("Select a named face or edge reference");
    final support = try DocumentHxon.repairSupport(hxon, target.producer, extensions);
    return Ok(new HxonReferenceRepair(target, support));
  }

  function new(target:HxonPickTarget, support:DocumentHxon) {
    this.target = target;
    this.support = support;
    edge = target.field == "edge_name";
  }

  public function close():Void support.close();

  public function replace(index:Int):Result<String, String> {
    final block = support.blockById(target.id);
    if (block == null || index < 0) return Err(edge ? "Pick an edge" : "Pick a planar face");
    final shape = support.result();
    var next = support.hxon;
    var name:String;
    if (edge) {
      if (index >= shape.subshapeCount(CadKit.ShapeKind.Edge)) return Err("Pick an edge again");
      final selected = shape.subshape(CadKit.ShapeKind.Edge, index);
      defer selected.close();
      final pick = HxonEdgeSelector.capture(shape, selected);
      final geometry = literal(block, "edge_geometry");
      if (geometry != null && geometry != "any" && geometry != pick.geometry)
        return Err("Choose an edge of the original curve type");
      name = pick.name;
    } else {
      final pick = new HxonFaceSupport(support, index, FaceWorkplane.xForNormal);
      name = pick.name;
      final axis = block.field("face_axis");
      if (axis != null) {
        switch axis.expression {
          case Items(values):
            for (value in values) {
              if (!value.match(Decimal(_, _) | Negative(Decimal(_, _))))
                return Err("Edit the driving face axis in HXON");
            }
          default: return Err("Edit the driving face axis in HXON");
        }
      }
      final n = pick.normal;
      next = try next.setField(target.id, "face_axis", '[${n.x}, ${n.y}, ${n.z}]');
    }
    if (literal(block, target.field) == name) return Err("Choose a different reference");
    return Ok((try next.setField(target.id, target.field, Json.print(Text(name)))).source);
  }
}
