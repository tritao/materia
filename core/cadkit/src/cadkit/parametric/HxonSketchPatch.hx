package cadkit.parametric;

import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.document.Field;
import std.document.StructureEdit;
import std.expression.Value;

/** Translate an authored sketch delta once at Apply. Only previously unseen items receive new IDs. */
class HxonSketchPatch {
  final ids = new Map<String, String>();
  final candidate:ConstrainedSketch;
  final solved:SolvedSketch;
  public private(set) var source:String = "";

  function new(candidate:ConstrainedSketch, solved:SolvedSketch) {
    this.candidate = candidate;
    this.solved = solved;
  }

  function ref(id:Null<String>):String {
    if (id == null) throw new ParametricError("Missing sketch reference");
    return ids.get(id) ?? throw new ParametricError('Unknown sketch reference $id');
  }

  public static function build(part:DocumentHxon, sketchId:String, original:ConstrainedSketch,
      candidate:ConstrainedSketch, solved:SolvedSketch, ?projections:Array<HxonEdgeProjection>,
      ?newBlock:String):Result<HxonSketchPatch, String> {
    final patch = new HxonSketchPatch(candidate, solved);
    try {
      patch.source = try patch.write(part, sketchId, original, projections ?? [], newBlock);
      return Ok(patch);
    } catch (failure:Exception) {
      return Err(failure.message);
    }
  }

  /** A trimmed circle keeps its ID, center, construction flag and comments.
      Change radius to start and insert end before rebinding the new block kind. */
  static function trimmedCircle(document:Document, id:String, start:String, end:String):Result<String, String> {
    final block = document.byId(id);
    if (block == null || block.kind != "circle") return Err('Missing circle #$id');
    switch block.field("radius")?.expression {
      case Decimal(_, _), Negative(Decimal(_, _)):
      default: return Err('Edit the expression for #$id.radius before trimming');
    }
    final first = switch document.setField(block, "start", HxonBlockWriter.quote(start), "radius") {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(document.source));
    };
    final circle = first.byId(id) ?? throw new ParametricError('Missing circle #$id');
    final second = switch first.setField(circle, "end", HxonBlockWriter.quote(end)) {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(first.source));
    };
    return HxonBlockWriter.retypeBlock(second, id, "circle", "arc");
  }

  /** A trimmed ellipse keeps its ID, center, major_end, minor_radius, construction flag and comments. */
  static function trimmedEllipse(document:Document, id:String, start:String, end:String,
      clockwise:Bool):Result<String, String> {
    final block = document.byId(id);
    if (block == null || block.kind != "ellipse") return Err('Missing ellipse #$id');
    final first = switch document.setField(block, "start", HxonBlockWriter.quote(start)) {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(document.source));
    };
    final secondBlock = first.byId(id) ?? throw new ParametricError('Missing ellipse #$id');
    final second = switch first.setField(secondBlock, "end", HxonBlockWriter.quote(end)) {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(first.source));
    };
    final thirdBlock = second.byId(id) ?? throw new ParametricError('Missing ellipse #$id');
    final third = clockwise ? switch second.setField(thirdBlock, "clockwise", "true") {
      case Ok(next): next;
      case Err(problem): return Err(problem.describe(second.source));
    } : second;
    return HxonBlockWriter.retypeBlock(third, id, "ellipse", "ellipseArc");
  }

  function write(part:DocumentHxon, sketchId:String, base:ConstrainedSketch,
      projections:Array<HxonEdgeProjection>, newBlock:Null<String>):Result<String, String> {
    var staged = part.hxon;
    if (newBlock != null) staged = try staged.restructure([Insert(staged.document.roots[0], newBlock)]);
    final parent = staged.blockById(sketchId);
    if (parent == null || parent.kind != "constrained") return Err("Missing sketch");
    final target:std.document.Block = parent;
    final structure:Array<StructureEdit> = [];
    final changes:Array<{id:String, name:String, value:Value}> = [];
    final arcs:Array<{id:String, start:String, end:String}> = [];
    final ellipseArcs:Array<{id:String, start:String, end:String, clockwise:Bool}> = [];
    final toggles:Array<{id:String, construction:Bool}> = [];
    final resized:Array<{id:String, name:String, text:String}> = [];
    final unit = part.part.length_unit;
    final feature = part.featureByBlockId(sketchId);
    final externals = feature is ConstrainedSketchFeature ? feature.externals() : [];
    final original = projections.length == 0 ? base : base.copy();
    for (projection in projections) {
      if (projection.present(candidate)) {
        projection.append(original);
        externals.push(projection.external);
        structure.push(Insert(target, projection.block));
      }
    }
    final points = [for (p in original.points()) p.id => p];
    final edges = [for (e in original.entities()) e.id => e];
    final constraints = [for (c in original.constraints()) c.id => c];
    // Projected items have no writable blocks. A drag can recreate every
    // point, so compare coordinates even when point identities change.
    if (externals.length > 0) {
      final nextPoints = [for (p in candidate.viewPoints()) p.id => p];
      final nextEdges = [for (e in candidate.viewEntities()) e.id => e];
      final nextConstraints = [for (c in candidate.viewConstraints()) c.id => c];
      for (external in externals) {
        final reason = 'Edit the source of projected edge #${external.id} instead';
        if (nextEdges.get(external.id) != edges.get(external.id)) return Err(reason);
        for (key in external.pointIds()) {
          final before = points.get(key);
          final after = nextPoints.get(key);
          if (before == null || after == null || before.x != after.x || before.y != after.y) return Err(reason);
        }
        for (key in external.constraintIds()) {
          if (nextConstraints.get(key) != constraints.get(key)) return Err(reason);
        }
      }
    }
    var serial = 0;
    function assign(key:String, existing:Bool):String {
      var id = key;
      if (!existing) {
        id = "d" + serial++;
        while (part.blockById(id) != null) id = "d" + serial++;
      }
      ids.set(key, id);
      return id;
    }
    function add(text:String):Void structure.push(Insert(target, text));
    function mmOf(value:Float):Float return HxonSketch.toMm(value, unit);
    function change(id:String, name:String, amount:Float):Void changes.push({
      id: id, name: name,
      value: name == "angle" ? std.expression.Units.angle(amount) : std.expression.Units.lengthMm(mmOf(amount))
    });
    for (p in candidate.points()) {
      final old = points.get(p.id);
      final id = assign(p.id, old != null);
      if (old == null) {
        add(HxonBlockWriter.block("point", null, id).lengthMm("x", mmOf(p.x)).lengthMm("y",
          mmOf(p.y)).build());
      }
      else {
        if (p.x != old.x) change(id, "x", p.x);
        if (p.y != old.y) change(id, "y", p.y);
      }
    }
    for (e in candidate.entities()) {
      final old = edges.get(e.id);
      final id = assign(e.id, old != null);
      if (old != null) {
        if (old == e) continue;
        if (old.kind == "circle" && e.kind == "arc" && old.first == e.first && !e.clockwise) {
          arcs.push({id: id, start: ref(e.second), end: ref(e.third)});
        } else if (old.kind == "ellipse" && e.kind == "ellipseArc" && old.first == e.first
          && old.second == e.second) {
          if (old.radius != e.radius) change(id, "minor_radius", e.radius);
          ellipseArcs.push({id: id, start: ref(e.third), end: ref(e.fourth), clockwise: e.clockwise});
        } else if (old.kind == "spline" && e.kind == "spline" && old.degree == e.degree) {
          final nextCtrls = "[" + [for (pt in e.controls) '"' + ref(pt) + '"'].join(", ") + "]";
          resized.push({id: id, name: "controls", text: nextCtrls});
        } else if (old.kind == "ellipse" && e.kind == "ellipse" && old.first == e.first && old.second == e.second) {
          if (old.radius != e.radius) change(id, "minor_radius", e.radius);
        } else if (old.kind == "ellipseArc" && e.kind == "ellipseArc" && old.first == e.first
          && old.second == e.second && old.clockwise == e.clockwise) {
          if (old.radius != e.radius) change(id, "minor_radius", e.radius);
          if (old.third != e.third) changes.push({id: id, name: "start", value: Value.Text(ref(e.third))});
          if (old.fourth != e.fourth) changes.push({id: id, name: "end", value: Value.Text(ref(e.fourth))});
        } else if (old.kind == "conic" && e.kind == "conic" && old.second == e.second) {
          if (old.first != e.first) changes.push({id: id, name: "start", value: Value.Text(ref(e.first))});
          if (old.third != e.third) changes.push({id: id, name: "end", value: Value.Text(ref(e.third))});
          if (old.radius != e.radius) changes.push({id: id, name: "rho", value: Value.Number(e.radius, "")});
        } else {
          if (old.radius != e.radius && e.kind == "circle") change(id, "radius", e.radius);
          if (old.kind != e.kind || (old.radius != e.radius && e.kind != "circle") || old.clockwise != e.clockwise
            || (e.kind != "line" && old.first != e.first)) {
            return Err('Unsupported change to entity #$id');
          }
          final line = e.kind == "line";
          if ((line ? old.first : old.second) != (line ? e.first : e.second))
            changes.push({id: id, name: "start", value: Value.Text(ref(line ? e.first : e.second))});
          if ((line ? old.second : old.third) != (line ? e.second : e.third))
            changes.push({id: id, name: "end", value: Value.Text(ref(line ? e.second : e.third))});
        }
        if (old.construction != e.construction) toggles.push({id: id, construction: e.construction});
        continue;
      }
      final writer = switch e.kind {
        case "line":
          HxonBlockWriter.block("line", null, id).ref("start", ref(e.first)).ref("end", ref(e.second));
        case "arc":
          HxonBlockWriter.block("arc", null, id).ref("center", ref(e.first)).ref("start", ref(e.second))
            .ref("end", ref(e.third)).bool("clockwise", e.clockwise);
        case "circle":
          HxonBlockWriter.block("circle", null, id).ref("center", ref(e.first)).lengthMm("radius", mmOf(e.radius));
        case "ellipse":
          HxonBlockWriter.block("ellipse", null, id).ref("center", ref(e.first)).ref("major_end", ref(e.second))
            .lengthMm("minor_radius", mmOf(e.radius));
        case "ellipseArc":
          HxonBlockWriter.block("ellipseArc", null, id).ref("center", ref(e.first)).ref("major_end", ref(e.second))
            .lengthMm("minor_radius", mmOf(e.radius)).ref("start", ref(e.third)).ref("end", ref(e.fourth))
            .bool("clockwise", e.clockwise);
        case "spline":
          HxonBlockWriter.block("spline", null, id)
            .listStrings("controls", [for (pt in e.controls) ref(pt)]).int("degree", e.degree);
        case "conic":
          HxonBlockWriter.block("conic", null, id).ref("start", ref(e.first)).ref("apex", ref(e.second))
            .ref("end", ref(e.third)).float("rho", e.radius);
        default: return Err("Unsupported entity " + e.kind);
      };
      if (e.construction) writer.bool("construction", true);
      add(writer.build());
    }
    for (c in candidate.constraints()) {
      final old = constraints.get(c.id);
      final id = assign(c.id, old != null);
      if (old == c) continue;
      if ((c.reference && HxonSketch.dimensionField(c.kind) == null)
        || c.inactive) {
        return Err("Unsupported sketch constraint");
      }
      if (old != null) {
        if (c.kind == "rotated" && old.kind == c.kind && old.first == c.first && old.second == c.second) {
          if (old.value != c.value) change(id, "angle", c.value);
          if (old.third != c.third) changes.push({id: id, name: "center", value: Value.Text(ref(c.third))});
          continue;
        }
        final field = HxonSketch.dimensionField(c.kind);
        if (field == null || old.reference || c.reference || old.first != c.first || old.second != c.second
          || old.third != c.third || old.kind != c.kind) {
          return Err('Unsupported change to constraint #$id');
        }
        if (old.value != c.value) change(id, field, c.value);
        continue;
      }
      final first = ref(c.first);
      final cw = switch c.kind {
        case "fixed": HxonBlockWriter.block("fixed", null, id).ref("point", first);
        case "horizontal", "vertical": HxonBlockWriter.block(c.kind, null, id).ref("line", first);
        case "midpoint": HxonBlockWriter.block("midpoint", null, id).ref("point", first).ref("line", ref(c.second));
        case "pointOn": HxonBlockWriter.block("pointOn", null, id).ref("point", first).ref("entity", ref(c.second));
        case "angle":
          HxonBlockWriter.block("angle", 'Angle $id', id).ref("first", first).ref("second", ref(c.second))
            .angleDeg("angle", c.value * 180 / Math.PI);
        case "translated":
          HxonBlockWriter.block("translated", null, id).ref("point", first).ref("source", ref(c.second))
            .ref("vector", ref(c.third));
        case "rotated":
          HxonBlockWriter.block("rotated", null, id).ref("point", first).ref("source", ref(c.second))
            .ref("center", ref(c.third)).angleDeg("angle", c.value * 180 / Math.PI);
        case "pointSymmetric":
          HxonBlockWriter.block("pointSymmetric", null, id).ref("first", first).ref("second", ref(c.second))
            .ref("center", ref(c.third));
        case "symmetric":
          HxonBlockWriter.block("symmetric", null, id).ref("first", first).ref("second", ref(c.second))
            .ref("axis", ref(c.third));
        case "g1", "g2":
          HxonBlockWriter.block(c.kind, null, id).ref("first", first).ref("second", ref(c.second))
            .ref("joint", ref(c.third));
        case "collinear", "concentric", "parallel", "perpendicular", "equal", "tangent", "coincident":
          HxonBlockWriter.block(c.kind, null, id).ref("first", first).ref("second", ref(c.second));
        case "radius", "diameter", "arcLength":
          final label = c.kind == "radius" ? "Radius" : c.kind == "diameter" ? "Diameter" : "Arc length";
          HxonBlockWriter.block(c.kind, '$label $id', id).ref("entity", first).lengthMm("length", mmOf(c.value));
        case "horizontalDistance", "verticalDistance":
          final label = c.kind == "horizontalDistance" ? "Horizontal" : "Vertical";
          HxonBlockWriter.block(c.kind, '$label $id', id).ref("start", first).ref("end", ref(c.second))
            .lengthMm("length", mmOf(c.value));
        case "lineDistance":
          HxonBlockWriter.block("lineDistance", 'Offset $id', id).ref("point", first).ref("line", ref(c.second))
            .lengthMm("length", mmOf(c.value));
        case "distance":
          final second = c.second ?? throw new ParametricError("Missing distance endpoint");
          final label = Math.abs(solved.x(c.first) - solved.x(second)) < 1e-7 ? "Height"
            : Math.abs(solved.y(c.first) - solved.y(second)) < 1e-7 ? "Width" : "Length";
          HxonBlockWriter.block("distance", '$label $id', id).ref("start", first).ref("end", ref(second))
            .lengthMm("length", mmOf(c.value));
        default: return Err("Unsupported constraint " + c.kind);
      };
      if (c.reference) cw.bool("reference", true);
      add(cw.build());
    }
    function references(items:ReadonlyArray<String>):String
      return "[" + [for (item in items) '"' + ref(item) + '"'].join(", ") + "]";
    final patterns = [for (p in original.patterns()) p.id => p];
    for (p in candidate.patterns()) {
      final old = patterns.get(p.id);
      final id = assign(p.id, old != null);
      if (old == p) continue;
      if (old == null) {
        final helpers = p.helpers.length == 0 ? "" : ' helpers = ${references(p.helpers)}';
        add('pattern #$id { count = ${p.count} members = ${references(p.members)} links = ${references(p.links)}$helpers }');
      } else {
        if (p.helpers.length != old.helpers.length)
          resized.push({id: id, name: "helpers", text: references(p.helpers)});
        if (old.count == p.count) continue;
        resized.push({id: id, name: "count", text: '${p.count}'});
        resized.push({id: id, name: "members", text: references(p.members)});
        resized.push({id: id, name: "links", text: references(p.links)});
      }
    }
    final removed:Array<String> = [];
    for (child in target.children) {
      final id = child.id;
      if (id != null && !ids.exists(id)
        && (points.exists(id) || edges.exists(id) || constraints.exists(id) || patterns.exists(id))) {
        for (field in child.fields) {
          switch field.expression {
            case Boolean(_), Text(_), Reference(_), Decimal(_, _), Negative(Decimal(_, _)):
            case Items(values) if (child.kind == "pattern" || child.kind == "spline"):
              for (value in values) {
                switch value {
                  case Text(_), Reference(_):
                  default: return Err('Edit the pattern membership expression for #$id');
                }
              }
            default: return Err('Edit the expression for #$id.${field.name} before removing it');
          }
        }
        removed.push(id);
      }
    }
    // Structural transactions invalidate field spans. Resolve the surviving IDs against the new binding.
    if (structure.length > 0) staged = try staged.restructure(structure);
    for (item in resized) {
      final field = staged.blockById(item.id)?.field(item.name);
      if (field == null) return Err('Missing pattern field ${item.name}');
      switch field.expression {
        case Decimal(_, _):
        case Items(values):
          for (value in values) {
            switch value {
              case Text(_), Reference(_):
              default: return Err('Edit the pattern membership expression for #${item.id}');
            }
          }
        default: return Err('Edit the expression for #${item.id}.${item.name}');
      }
      staged = try staged.setField(item.id, item.name, item.text);
    }
    // After the patterns have let go of their old members.
    if (removed.length > 0) {
      staged = try staged.restructure([for (id in removed) {
        final block = staged.blockById(id);
        if (block == null) return Err('Missing sketch item #$id');
        Delete(block);
      }]);
    }
    for (arc in arcs) {
      final next = try trimmedCircle(staged.document, arc.id, arc.start, arc.end);
      staged = try staged.rebindSource(next, false);
    }
    for (ea in ellipseArcs) {
      final next = try trimmedEllipse(staged.document, ea.id, ea.start, ea.end, ea.clockwise);
      staged = try staged.rebindSource(next, false);
    }
    for (toggle in toggles) {
      final field = staged.blockById(toggle.id)?.field("construction");
      if (field == null) {
        staged = try staged.setField(toggle.id, "construction", toggle.construction ? "true" : "false");
      } else {
        changes.push({id: toggle.id, name: "construction", value: Value.Boolean(toggle.construction)});
      }
    }
    final edits:Array<{field:Field, value:Value}> = [];
    for (item in changes) {
      final field = staged.blockById(item.id)?.field(item.name);
      if (field == null) return Err('Missing field #${item.id}.${item.name}');
      switch field.expression {
        case Boolean(_), Text(_), Reference(_), Decimal(_, _), Negative(Decimal(_, _)):
          edits.push({field: field, value: item.value});
        default: return Err('Edit the expression for #${item.id}.${item.name}');
      }
    }
    if (edits.length > 0) staged = try staged.edit(edits);
    return Ok(staged.source);
  }

  public function matches(actual:SolvedSketch):Bool {
    for (p in candidate.points()) {
      final id = ref(p.id);
      if (Math.abs(actual.x(id) - solved.x(p.id)) > 1e-5
        || Math.abs(actual.y(id) - solved.y(p.id)) > 1e-5) {
        return false;
      }
    }
    for (e in candidate.entities()) {
      if ((e.kind == "circle" || e.kind == "ellipse" || e.kind == "ellipseArc"
        || e.kind == "conic") && Math.abs(actual.radius(ref(e.id)) - solved.radius(e.id)) > 1e-5) {
        return false;
      }
    }
    return true;
  }
}
