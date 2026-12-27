package materia.casting;

import materia.casting.CastingFeature;

/** Exact orthogonal box set operations. Outputs are disjoint finished volumes, not meshes. */
class BoxAlgebra {
  // Millimetres: suppress arithmetic residue at coincident cut planes, not design clearances.
  static inline final PLANE_EPSILON = 1e-9;
  public static function intersection(a:Box3, b:Box3):Null<Box3> {
    final x = Math.max(a.x, b.x);
    final y = Math.max(a.y, b.y);
    final z = Math.max(a.z, b.z);
    final w = Math.min(a.x + a.width, b.x + b.width) - x;
    final d = Math.min(a.y + a.depth, b.y + b.depth) - y;
    final h = Math.min(a.z + a.height,
      b.z + b.height) - z;
    return w > PLANE_EPSILON && d > PLANE_EPSILON && h > PLANE_EPSILON ? {
      x: x, y: y, z: z, width: w, depth: d, height: h
    }
      : null;
  }

  public static function difference(a:Box3, b:Box3):Array<Box3> {
    final i = intersection(a, b);
    if (i == null) return [copy(a)];
    final out:Array<Box3> = [];
    function piece(x:Float, y:Float, z:Float, w:Float, d:Float, h:Float):Void {
      if (w > PLANE_EPSILON && d > PLANE_EPSILON && h > PLANE_EPSILON) {
        out.push({
          x: x,
          y: y,
          z: z,
          width: w,
          depth: d,
          height: h
        });
      }
    }
    piece(a.x, a.y, a.z, i.x - a.x, a.depth, a.height);
    piece(i.x + i.width, a.y, a.z, a.x + a.width - i.x - i.width, a.depth, a.height);
    piece(i.x, a.y, a.z, i.width, i.y - a.y, a.height);
    piece(i.x, i.y + i.depth, a.z, i.width, a.y + a.depth - i.y - i.depth, a.height);
    piece(i.x, i.y, a.z, i.width, i.depth, i.z - a.z);
    piece(i.x, i.y, i.z + i.height, i.width, i.depth, a.z + a.height - i.z - i.height);
    return out;
  }

  public static function subtract(add:Array<Box3>, cuts:Array<Box3>):Array<Box3> {
    final out:Array<Box3> = [];
    for (box in add) {
      var next = [copy(box)];
      for (c in out.concat(cuts)) {
        final pieces:Array<Box3> = [];
        for (p in next) {
          for (q in difference(p, c)) pieces.push(q);
        }
        next = pieces;
      }
      for (p in next) out.push(p);
      if (out.length > 2048) throw "Too many orthogonal volume pieces";
    }
    return out;
  }

  public static function groups(boxes:Array<Box3>):Array<Array<Box3>> {
    final remaining = boxes.copy();
    final out:Array<Array<Box3>> = [];
    remaining.sort((a,
      b) -> if (a.z != b.z) std.Comparison.compare(a.z, b.z) else if (a.y != b.y) std.Comparison.compare(a.y,
      b.y) else std.Comparison.compare(a.x,
      b.x));
    function connected(a:Box3, b:Box3):Bool {
      final x = Math.min(a.x + a.width,
        b.x + b.width) - Math.max(a.x, b.x);
      final y = Math.min(a.y + a.depth, b.y + b.depth) - Math.max(a.y,
        b.y);
      final z = Math.min(a.z + a.height,
        b.z + b.height) - Math.max(a.z,
        b.z);
      return x >= -1e-7
        && y >= -1e-7 && z >= -1e-7 && ((x > 1e-7 ? 1 : 0) + (y > 1e-7 ? 1 : 0) + (z > 1e-7 ? 1 : 0) >= 2);
    }
    while (remaining.length > 0) {
      final first = remaining.shift();
      if (first == null) throw "Cannot group a missing box";
      final group = [first];
      var changed = true;
      while (changed) {
        changed = false;
        var i = remaining.length - 1;
        while (i >= 0) {
          var match = false;
          for (a in group) {
            if (connected(a, remaining[i])) match = true;
          }
          if (match) {
            group.push(remaining[i]);
            remaining.splice(i, 1);
            changed = true;
          }
          i--;
        }
      }
      out.push(group);
    }
    return out;
  }

  public static function copy(b:Box3):Box3 return {
    x: b.x,
    y: b.y,
    z: b.z,
    width: b.width,
    depth: b.depth,
    height: b.height
  };

  public static function volume(boxes:Array<Box3>):Float {
    var v = 0.0;
    for (b in boxes) v += b.width * b.depth * b.height;
    return v;
  }

  /** Remove decomposition seams using exact coordinate equality. */
  public static function coalesce(input:Array<Box3>):Array<Box3> {
    final boxes = [for (b in input) copy(b)];
    boxes.sort(compare);
    var changed = true;
    while (changed) {
      changed = false;
      for (i in 0...boxes.length) {
        for (j in i + 1...boxes.length) {
          final a = limits(boxes[i]);
          final b = limits(boxes[j]);
          for (axis in 0...3) {
            var same = true;
            for (k in 0...3) {
              if (k != axis && (a[k] != b[k] || a[k + 3] != b[k + 3])) same = false;
            }
            if (!same || (a[axis + 3] != b[axis] && b[axis + 3] != a[axis])) continue;
            a[axis] = Math.min(a[axis], b[axis]);
            a[axis + 3] = Math.max(a[axis + 3], b[axis + 3]);
            boxes[i] = fromLimits(a);
            boxes.splice(j, 1);
            changed = true;
            break;
          }
          if (changed) break;
        }
        if (changed) break;
      }
    }
    boxes.sort(compare);
    return boxes;
  }

  public static function limits(b:Box3):Array<Float> return [
    b.x,
    b.y,
    b.z,
    b.x + b.width,
    b.y + b.depth,
    b.z + b.height
  ];

  public static function fromLimits(b:Array<Float>):Box3 {
    if (b.length != 6) throw "Box needs six bounds";
    for (v in b) {
      if (!Math.isFinite(v)) throw "Nonfinite box";
    }
    if (b[3] <= b[0] || b[4] <= b[1] || b[5] <= b[2]) throw "Nonpositive box";
    return {x: b[0], y: b[1], z: b[2], width: b[3] - b[0], depth: b[4] - b[1], height: b[5] - b[2]};
  }

  public static function compare(a:Box3, b:Box3):Int {
    final aa = limits(a);
    final bb = limits(b);
    for (i in 0...6) {
      if (aa[i] != bb[i]) return std.Comparison.compare(aa[i], bb[i]);
    }
    return 0;
  }

  public static function remove(boxes:Array<Box3>, cut:Box3):Array<Box3> return subtract(boxes, [cut]);

  public static function material(body:Array<CastingPrism>,
      features:Array<CastingFeature>):Array<Box3> return materialLess(body, CastingCavities.derive(body, features));

  /** The envelope less `cavities`, each of which must be a box cavity (`CastingCavities.supportsBoxes`). */
  public static function materialLess(body:Array<CastingPrism>,
      cavities:Array<CastingCavities.FinishedCastingCavity>):Array<Box3> {
    // Validate cavities before the envelope, preserving the source feature in diagnostics.
    final cuts = [for (c in cavities) for (b in CastingCavities.boxes(c)) b];
    final region:Array<Box3> = [];
    for (prism in body) {
      final residue:CastingCavities.FinishedCastingCavity = {
        featureId: prism.id,
        geometry: CastingCavities.FinishedCavityGeometry.Prisms([prism])
      };
      if (!CastingCavities.supportsBoxes(residue)) {
        final ids = [for (cavity in cavities) cavity.featureId];
        std.Comparison.sort(ids);
        throw ids.length == 0 ? "Unsupported non-box casting material envelope: " + prism.id
          : "Unsupported non-box casting material residue after features: " + ids.join(", ");
      }
      for (box in CastingCavities.boxes(residue)) region.push(box);
    }
    return coalesce(subtract(region, cuts));
  }

  /** Exact minimum centroidal second moment about Y over X, in mm^4. */
  public static function minimumIy(cells:Array<Box3>, x0:Float, x1:Float):Float {
    if (!Math.isFinite(x0 + x1) || x0 >= x1) throw "Invalid section interval";
    final material = subtract(cells, []);
    final cuts = [x0, x1];
    for (b in material) {
      for (x in [b.x, b.x + b.width]) {
        if (x > x0 && x < x1 && !cuts.contains(x)) cuts.push(x);
      }
    }
    std.Comparison.sort(cuts);
    var minimum = Math.POSITIVE_INFINITY;
    for (i in 0...cuts.length - 1) {
      // Use the same coincident-plane resolution as the Boolean algebra.
      // Clipping a rotated source can leave adjacent bounds one ULP apart.
      if (cuts[i + 1] - cuts[i] <= PLANE_EPSILON) continue;
      final x = (cuts[i] + cuts[i + 1]) / 2;
      var area = 0.0;
      var first = 0.0;
      var second = 0.0;
      for (b in material) {
        if (x > b.x && x < b.x + b.width) {
          final a = b.depth * b.height;
          final z = b.z + b.height / 2;
          area += a;
          first += a * z;
          second += b.depth * b.height * b.height * b.height / 12 + a * z * z;
        }
      }
      if (area <= 0) throw "Casting has no continuous beam section";
      minimum = Math.min(minimum, second - first * first / area);
    }
    if (!Math.isFinite(minimum)) throw "Section interval below casting plane resolution";
    return minimum;
  }

  static function compactLimits(input:Array<Array<Float>>):Array<Array<Float>> {
    if (input.length < 100) return [for (b in input) b.copy()];
    final planes:Array<Array<Float>> = [[], [], []];
    for (b in input) {
      for (axis in 0...3) {
        for (v in [b[axis],
          b[axis + 3]]) {
          if (!planes[axis].any(p -> Math.abs(p - v) <= PLANE_EPSILON)) planes[axis].push(v);
        }
      }
    }
    for (p in planes) p.sort((a, b) -> std.Comparison.compare(a, b));
    final dims = [for (p in planes) p.length - 1];
    final nx = dims[0];
    final ny = dims[1];
    final nz = dims[2];
    final total = nx * ny * nz;
    if (total <= 0 || total > 200000) return [for (b in input) b.copy()];
    final occupied = [for (_ in 0...total) false];
    for (b in input) {
      function indexAt(axis:Int, value:Float):Int {
        for (i in 0...planes[axis].length) {
          if (Math.abs(planes[axis][i] - value) <= PLANE_EPSILON) return i;
        }
        throw "Missing casting partition plane";
      }
      final lo = [for (a in 0...3) indexAt(a, b[a])];
      final hi = [for (a in 0...3) indexAt(a, b[a + 3])];
      for (z in lo[2]...hi[2]) {
        for (y in lo[1]...hi[1]) {
          for (x in lo[0]...hi[0]) occupied[(z * ny + y) * nx + x] = true;
        }
      }
    }
    var best = [for (b in input) b.copy()];
    for (order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]) {
      final remaining = occupied.copy();
      var boxes:Array<Array<Float>> = [];
      for (z0 in 0...nz) {
        for (y0 in 0...ny) {
          for (x0 in 0...nx) {
            if (!remaining[(z0 * ny + y0) * nx + x0]) continue;
            final lo = [x0, y0, z0];
            final hi = [x0 + 1, y0 + 1, z0 + 1];
            for (axis in order) {
              while (hi[axis] < dims[axis]) {
                final faceLo = lo.copy();
                final faceHi = hi.copy();
                faceLo[axis] = hi[axis];
                faceHi[axis]++;
                var full = true;
                for (z in faceLo[2]...faceHi[2]) {
                  for (y in faceLo[1]
                    ...faceHi[1]) {
                    for (x in faceLo[0]...faceHi[0]) {
                      if (!remaining[(z * ny + y) * nx + x]) full = false;
                    }
                  }
                }
                if (!full) break;
                hi[axis]++;
              }
            }
            for (z in lo[2]...hi[2]) {
              for (y in lo[1]...hi[1]) {
                for (x in lo[0]...hi[0]) {
                  remaining[(z
                    * ny + y) * nx + x] = false;
                }
              }
            }
            boxes.push([
              planes[0][lo[0]],
              planes[1][lo[1]],
              planes[2][lo[2]],
              planes[0][hi[0]],
              planes[1][hi[1]],
              planes[2][hi[2]]
            ]);
          }
        }
      }
      boxes = [for (b in coalesce([for (v in boxes) fromLimits(v)])) limits(b)];
      if (boxes.length < best.length) best = boxes;
    }
    if (Math.abs(volume([for (v in best) fromLimits(v)]) - volume([for (v in input) fromLimits(v)])) > Math.max(1e-6,
      volume([for (v in input) fromLimits(v)]) * 1e-10)) {
      throw "Casting cell compaction changed volume";
    }
    return best;
  }

  public static function compact(input:Array<Box3>):Array<Box3> return [for (b in compactLimits([for (v in subtract(input,
    [])) limits(v)])) fromLimits(b)];
}
