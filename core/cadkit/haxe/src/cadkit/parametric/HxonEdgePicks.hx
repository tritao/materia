package cadkit.parametric;

import cadkit.parametric.DocumentHxonSchema.HxonPart;
import std.document.StructureEdit;
import std.schema.HxonDocument;

/** Indices belong only to this committed producer. Persist names and retain untouched child blocks. */
class HxonEdgePicks {
  public final producer:String;
  public final indices:Array<Int>;
  final doc:DocumentHxon;
  final original:Map<Int, String> = [];

  public function new(doc:DocumentHxon, producer:String, indices:Array<Int>) {
    this.doc = doc;
    this.producer = producer;
    this.indices = indices.copy();
  }

  public static function existing(doc:DocumentHxon, id:String):Null<HxonEdgePicks> {
    final owner = doc.blockById(id);
    if (owner == null || (owner.kind != "fillet" && owner.kind != "chamfer")) return null;
    final targets = HxonReferenceRepair.targets(owner);
    if (targets.length == 0 || (owner.children.length > 0 && targets.length != owner.children.length)) return null;
    final count = owner.field("expected_count");
    if (count != null && !count.expression.match(Decimal(_, _))) return null;
    final picks = new HxonEdgePicks(doc, targets[0].producer, []);
    final shape = doc.featureByBlockId(picks.producer)?.currentShape();
    if (shape == null) return null;
    for (target in targets) {
      final block = doc.blockById(target.id);
      if (block == null) return null;
      final geometry = block.field("edge_geometry");
      if (geometry != null && !geometry.expression.match(Text(_))) return null;
      final name = switch block.field("edge_name")?.expression {
        case Text(value): value;
        default: return null;
      };
      final match = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Edge, name);
      if (match.state != ReferenceState.Resolved) return null;
      picks.indices.push(match.index);
      picks.original.set(match.index, target.id);
    }
    return picks;
  }

  public function select(next:Array<Int>):Void {
    if (next.length == 0) throw new ParametricError("Choose at least one edge");
    final seen = new Map<Int, Bool>();
    for (index in next) {
      if (seen.exists(index)) throw new ParametricError("Duplicate edge");
      seen.set(index, true);
      fields(index);
    }
    indices.truncate(0);
    for (index in next) indices.push(index);
  }

  function fields(index:Int):String {
    final shape = doc.featureByBlockId(producer)?.currentShape() ?? throw new ParametricError("Missing input solid");
    if (index < 0
      || index >= shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      throw new ParametricError("Select an edge again");
    }
    final edge = shape.subshape(CadKit.ShapeKind.Edge, index);
    defer edge.close();
    return HxonEdgeSelector.fields(shape, edge);
  }

  function blocks():Array<String> {
    var serial = 0;
    final result:Array<String> = [];
    for (index in indices) {
      final old = original.get(index);
      if (old != null && doc.blockById(old)?.kind == "edge") continue;
      while (doc.blockById("e" + serial) != null) serial++;
      result.push('edge #e${serial++} { ${fields(index)} }');
    }
    return result;
  }

  public function source():String {
    if (indices.length == 0) throw new ParametricError("Choose at least one edge");
    if (indices.length == 1) return fields(indices[0]) + " expected_count = 1";
    return 'expected_count = ${indices.length}\n    ' + blocks().join("\n    ") + "\n  ";
  }

  public function update(next:HxonDocument<HxonPart>, id:String):Result<String, String> {
    final removed = [for (index => key in original) if (!indices.contains(index)) key];
    if (removed.length == 0 && !indices.any(i -> !original.exists(i))) return Ok(next.source);
    final owner = next.blockById(id) ?? throw new ParametricError("Missing edge feature");
    if (owner.field("edge_name") != null) {
      next = try next.removeField(id, "edge_name");
      if (owner.field("edge_geometry") != null) next = try next.removeField(id, "edge_geometry");
    }
    next = try next.setField(id, "expected_count", "" + indices.length);
    final parent = next.blockById(id) ?? throw new ParametricError("Missing edge feature");
    final changes:Array<StructureEdit> = [];
    for (child in parent.children) {
      if (child.id != null && removed.contains(child.id)) changes.push(Delete(child));
    }
    for (block in blocks()) changes.push(Insert(parent, block));
    return Ok((try next.restructure(changes)).source);
  }
}
