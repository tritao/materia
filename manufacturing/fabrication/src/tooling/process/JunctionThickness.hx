package materia.tooling.process;

import materia.casting.BoxAlgebra;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingIds;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.FillAnalysis.FillBoundary;
import materia.tooling.process.OrthogonalSections.SectionAxis;

typedef ThicknessPoint = {
  var x:Float;
  var y:Float;
  var z:Float;
}
typedef ThicknessFace = {
  var axis:SectionAxis;
  var planeMm:Float;
  var region:MoldBox;
  var sourceIds:Array<String>;
}
typedef JunctionSearchSettings = {
  var diameterToleranceMm:Float;
  var maximumCells:Int;
}

typedef JunctionThicknessReport = {
  var sourceFingerprint:String;
  var settings:JunctionSearchSettings;
  var lowerDiameterMm:Float;
  var upperDiameterMm:Float;
  var witness:ThicknessPoint;
  var witnessSourceIds:Array<String>;
  var converged:Bool;
  var evaluatedCells:Int;
  var faces:Array<ThicknessFace>;
}

private struct SearchCell {
  public final box:MoldBox;
  public final radius:Float;
  public final upper:Float;
  public final point:ThicknessPoint;
}

/** Largest Euclidean inscribed sphere in an exact orthogonal union. Exposed
 * rectangles are exact. Branch-and-bound uses the 1-Lipschitz distance field;
 * every live cell retains an upper bound, including when the budget is exhausted.
 * Numerical diameter tolerance is not a recipe/process acceptance threshold.
 */
class JunctionThickness {
  static inline final EPS = 1e-7;

  static function lo(b:MoldBox, a:Int):Float return if (a == 0) b.x else if (a == 1) b.y else b.z;

  static function size(b:MoldBox, a:Int):Float return if (a == 0) b.width else if (a == 1) b.depth else b.height;

  static function point(p:ThicknessPoint, a:Int):Float return if (a == 0) p.x else if (a == 1) p.y else p.z;

  public static function boundary(sourceId:String,
      boxes:Array<MoldBox>, owners:Array<FillBoundary>):Array<ThicknessFace> {
    final faces:Array<ThicknessFace> = [];
    for (b in boxes) {
      for (axis in 0...3) {
        for (side in 0...2) {
          final plane = lo(b, axis) + (side == 0 ? 0 : size(b, axis));
          final u = (axis + 1) % 3;
          final v = (axis + 2) % 3;
          final footprint:MoldBox = {x: lo(b, u), y: lo(b, v), z: 0, width: size(b, u), depth: size(b, v), height: 1};
          final cover:Array<MoldBox> = [];
          for (c in boxes) {
            if (side == 0 ? lo(c, axis) < plane - EPS && lo(c, axis) + size(c, axis) >= plane - EPS : lo(c,
              axis) <= plane + EPS && lo(c,
              axis) + size(c,
              axis) > plane + EPS) {
              cover.push({
                x: lo(c, u),
                y: lo(c, v),
                z: 0,
                width: size(c, u),
                depth: size(c, v),
                height: 1
              });
            }
          }
          for (f in BoxAlgebra.subtract([footprint], cover)) {
            // Split by owner footprints so no face receives an adjacent feature's ID.
            var pieces = [{box: f, ids: Array<String>()}];
            for (owner in owners) {
              final ownerPlane = lo(owner.box, axis) + (side == 0 ? size(owner.box, axis) : 0);
              if (Math.abs(ownerPlane - plane) > EPS) continue;
              final mask:MoldBox = {
                x: lo(owner.box, u),
                y: lo(owner.box, v),
                z: 0,
                width: size(owner.box, u),
                depth: size(owner.box, v),
                height: 1
              };
              final next = [];
              for (piece in pieces) {
                for (rest in BoxAlgebra.difference(piece.box, mask)) next.push({box: rest, ids: piece.ids.copy()});
                final hit = BoxAlgebra.intersection(piece.box, mask);
                if (hit != null) {
                  final ids = piece.ids.copy();
                  if (!ids.contains(owner.id)) ids.push(owner.id);
                  next.push({box: hit, ids: ids});
                }
              }
              pieces = next;
            }
            for (piece in pieces) {
              final origin = [0.0, 0.0, 0.0];
              final extent = [0.0, 0.0, 0.0];
              origin[axis] = plane;
              origin[u] = piece.box.x;
              origin[v] = piece.box.y;
              extent[u] = piece.box.width;
              extent[v] = piece.box.depth;
              if (piece.ids.length == 0) piece.ids.push(sourceId);
              std.Comparison.sort(piece.ids);
              faces.push({
                axis: if (axis == 0) X else if (axis == 1) Y else Z,
                planeMm: plane,
                sourceIds: piece.ids,
                region: {
                  x: origin[0],
                  y: origin[1],
                  z: origin[2],
                  width: extent[0],
                  depth: extent[1],
                  height: extent[2]
                }
              });
            }
          }
        }
      }
    }
    faces.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
    return faces;
  }

  public static function distance(p:ThicknessPoint, f:ThicknessFace):Float {
    var squared = 0.0;
    for (a in 0...3) {
      final x = point(p, a);
      final low = lo(f.region, a);
      final high = low + size(f.region, a);
      final d = if (x < low) low - x else if (x > high) x - high else 0;
      squared += d * d;
    }
    return Math.sqrt(squared);
  }

  static function cell(b:MoldBox, faces:Array<ThicknessFace>, cap:Float):SearchCell {
    final p:ThicknessPoint = {x: b.x + b.width / 2, y: b.y + b.depth / 2, z: b.z + b.height / 2};
    var radius = Math.POSITIVE_INFINITY;
    var nearest = faces[0];
    for (f in faces) {
      final d = distance(p, f);
      if (d < radius) {
        radius = d;
        nearest = f;
      }
    }
    final diagonal = Math.sqrt(b.width * b.width + b.depth * b.depth + b.height * b.height) / 2;
    // Distance to a fixed convex rectangle is convex: its maximum over a box
    // occurs at a vertex. This tightens, but never replaces, the Lipschitz bound.
    var faceUpper = 0.0;
    for (x in 0...2) {
      for (y in 0...2) {
        for (z in 0...2) {
          faceUpper = Math.max(faceUpper,
            distance({x: b.x + x * b.width, y: b.y + y * b.depth, z: b.z + z * b.height}, nearest));
        }
      }
    }
    return SearchCell(box: b,
      radius:,
      upper: Math.max(radius, Math.min(cap, Math.min(radius + diagonal, faceUpper)) + 1e-9),
      point: p);
  }

  static function better(a:SearchCell, b:SearchCell):Bool {
    if (a.upper != b.upper) return a.upper > b.upper;
    for (axis in 0...3) {
      final order = std.Comparison.compare(lo(a.box, axis), lo(b.box, axis));
      if (order != 0) return order < 0;
    }
    return ToolingCodec.canonical(a.box) < ToolingCodec.canonical(b.box);
  }

  static function push(heap:Array<SearchCell>, c:SearchCell):Void {
    heap.push(c);
    var i = heap.length - 1;
    while (i > 0) {
      final parent = ((i - 1) / 2).toInt();
      if (!better(heap[i], heap[parent])) break;
      final temp = heap[i];
      heap[i] = heap[parent];
      heap[parent] = temp;
      i = parent;
    }
  }

  static function pop(heap:Array<SearchCell>):SearchCell {
    final top = heap[0];
    final last = heap.pop();
    if (heap.length == 0 || last == null) return top;
    heap[0] = last;
    var i = 0;
    while (2 * i + 1 < heap.length) {
      var child = 2 * i + 1;
      if (child + 1 < heap.length && better(heap[child + 1], heap[child])) child++;
      if (!better(heap[child], heap[i])) break;
      final temp = heap[i];
      heap[i] = heap[child];
      heap[child] = temp;
      i = child;
    }
    return top;
  }

  public static function analyze(sourceId:String,
      fingerprint:String,
      region:Array<MoldBox>,
      owners:Array<FillBoundary>,
      ?settings:JunctionSearchSettings,
      ?heatFaces:Array<ThicknessFace>):JunctionThicknessReport {
    ToolingIds.validate(sourceId);
    if (settings == null) settings = {diameterToleranceMm: 0.5, maximumCells: 20000};
    if (!Math.isFinite(settings.diameterToleranceMm) || settings.diameterToleranceMm <= 0
      || settings.maximumCells < 1 || settings.maximumCells > 1000000) {
      throw "Invalid junction search settings";
    }
    if (region.length == 0 || region.length > 2048 || owners.length > 512) throw "Invalid junction geometry count";
    for (b in region.concat([for (o in owners) o.box])) {
      for (n in [b.x, b.y, b.z, b.width, b.depth, b.height]) {
        if (!Math.isFinite(n)) throw "Invalid junction box";
      }
      if (b.width <= EPS || b.depth <= EPS || b.height <= EPS) throw "Invalid junction box";
    }
    final ordered = [for (b in region) BoxAlgebra.copy(b)];
    ordered.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
    final sortedOwners = owners.copy();
    sortedOwners.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (o in sortedOwners) ToolingIds.validate(o.id);
    final boxes = BoxAlgebra.subtract(ordered,
      []);
    final faces = heatFaces ?? boundary(sourceId, boxes, sortedOwners);
    if (faces.length == 0) throw "Thermal thickness needs at least one heat-removing face";
    if (boxes.length > settings.maximumCells) throw "Junction search budget below initial cell count";
    final lower = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final upper = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (b in boxes) {
      for (a in 0...3) {
        lower[a] = Math.min(lower[a], lo(b, a));
        upper[a] = Math.max(upper[a], lo(b, a) + size(b, a));
      }
    }
    var cap = Math.min(upper[0] - lower[0], Math.min(upper[1] - lower[1], upper[2] - lower[2])) / 2;
    if (heatFaces != null) {
      cap = Math.sqrt(Math.pow(upper[0] - lower[0],
        2) + Math.pow(upper[1] - lower[1], 2) + Math.pow(upper[2] - lower[2],
        2)) + distance({
          x: lower[0],
          y: lower[1],
          z: lower[2]
        },
        faces[0]);
    }
    final heap:Array<SearchCell> = [];
    var initialBest:Null<SearchCell> = null;
    var count = 0;
    for (b in boxes) {
      final c = cell(b, faces, cap);
      push(heap, c);
      count++;
      var currentBest:SearchCell = initialBest == null || c.radius > initialBest.radius ? c : initialBest;
      if (heatFaces != null) {
        for (x in [b.x, b.x + b.width]) {
          for (y in [b.y, b.y + b.depth]) {
            for (z in [
              b.z,
              b.z + b.height
            ]) {
              final point = {x: x, y: y, z: z};
              var radius = Math.POSITIVE_INFINITY;
              for (face in faces) radius = Math.min(radius, distance(point, face));
              if (radius > currentBest.radius) {
                currentBest = SearchCell(box: b, radius:, upper: c.upper,
                  point:);
              }
            }
          }
        }
      }
      initialBest = currentBest;
    }
    if (initialBest == null) throw "Thermal thickness search found no cells";
    var best:SearchCell = initialBest;
    while (heap.length > 0
      && 2 * (heap[0].upper - best.radius) > settings.diameterToleranceMm && count + 2 <= settings.maximumCells) {
      final current = pop(heap);
      if (current.upper <= best.radius) continue;
      var axis = 0;
      for (a in 1...3) {
        if (size(current.box, a) > size(current.box, axis)) axis = a;
      }
      final box = current.box;
      var a:MoldBox;
      var b:MoldBox;
      if (axis == 0) {
        final half = box.width / 2;
        a = {x: box.x, y: box.y, z: box.z, width: half, depth: box.depth, height: box.height};
        b = {x: box.x + half, y: box.y, z: box.z, width: half, depth: box.depth, height: box.height};
      } else if (axis == 1) {
        final half = box.depth / 2;
        a = {x: box.x, y: box.y, z: box.z, width: box.width, depth: half, height: box.height};
        b = {x: box.x, y: box.y + half, z: box.z, width: box.width, depth: half, height: box.height};
      } else {
        final half = box.height / 2;
        a = {x: box.x, y: box.y, z: box.z, width: box.width, depth: box.depth, height: half};
        b = {x: box.x, y: box.y, z: box.z + half, width: box.width, depth: box.depth, height: half};
      }
      for (part in [a, b]) {
        final c = cell(part, faces, cap);
        count++;
        if (c.radius > best.radius) best = c;
        if (c.upper > best.radius) push(heap, c);
      }
    }
    final maxRadius = heap.length == 0 ? best.radius : Math.max(best.radius, heap[0].upper);
    final ids:Array<String> = [];
    for (f in faces) {
      if (distance(best.point, f)
        <= best.radius + settings.diameterToleranceMm / 2) {
        for (id in f.sourceIds) {
          if (!ids.contains(id)) ids.push(id);
        }
      }
    }
    std.Comparison.sort(ids);
    return {
      sourceFingerprint: fingerprint,
      settings: {diameterToleranceMm: settings.diameterToleranceMm, maximumCells: settings.maximumCells},
      lowerDiameterMm: 2 * best.radius,
      upperDiameterMm: 2 * maxRadius,
      witness: best.point,
      witnessSourceIds: ids,
      converged: 2 * (maxRadius - best.radius) <= settings.diameterToleranceMm,
      evaluatedCells: count,
      faces: faces
    };
  }
}
