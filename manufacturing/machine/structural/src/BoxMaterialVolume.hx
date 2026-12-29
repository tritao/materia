package materia.machine.structural;

import materia.cad.InertiaTensor;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.component.VolumeProperties;
import materia.casting.Box3;

/**
 * Volume properties of material given as disjoint orthogonal boxes less a set of solids (embedded hardware, drilled
 * receivers), without building the material's B-rep. The boxes integrate in closed form; each solid removes only its
 * share inside the boxes, found box by box: a solid inside one box removes all of itself, one clear of a box none, and
 * only a solid crossing a box face needs a boolean against that one box. Overlapping solids would be removed twice, so
 * an overlap between two of them inside the material makes the result unavailable (null) and the caller integrates
 * the real solid instead.
 */
class BoxMaterialVolume {
  /** Shared volume (mm³) below which two solids only touch: the casting cavity contact threshold. */
  static inline final CONTACT_VOLUME = 1e-8;

  /**
   * What each keyed solid contributed before: its bounds and integrated properties, whether two of them overlap, and its
   * share inside a material box. Sizing integrates many layouts holding the same cavities and anchor screws at the same
   * places; a keyed solid is built only when one of these is not yet known.
   */
  @:processWide("bounded thread-safe process-wide memo cache")
  static final keptBounds = materia.machine.cache.Memo<PartBox>("box-volume-bounds", 2048);
  @:processWide("bounded thread-safe process-wide memo cache")
  static final keptWhole = materia.machine.cache.Memo<materia.cad.PhysicalProperties>("box-volume-whole", 2048);
  @:processWide("bounded thread-safe process-wide memo cache")
  static final keptOverlaps = materia.machine.cache.Memo<Bool>("box-volume-overlaps", 2048);
  @:processWide("bounded thread-safe process-wide memo cache")
  static final keptShares = materia.machine.cache.Memo<Null<materia.cad.PhysicalProperties>>("box-volume-shares", 2048);

  /** `boxes` must be pairwise disjoint (as `BoxAlgebra.material` returns them). The caller owns `tools`. */
  public static function of(boxes:Array<Box3>, tools:Array<Part>):Null<VolumeProperties> return integrate(boxes,
    [for (tool in tools) {key: null, build: () -> tool}], false);

  /**
   * The same for solids each named by `key` (its shape and pose, or null for one not kept) and built by `build` only when
   * something about it is not yet known. The solids built here are closed here.
   */
  public static function ofKeyed(boxes:Array<Box3>,
      tools:Array<KeyedSolid>):Null<VolumeProperties> return integrate(boxes,
    tools, true);

  static function integrate(boxes:Array<Box3>, tools:Array<KeyedSolid>, owned:Bool):Null<VolumeProperties> {
    if (boxes.length == 0) return null;
    final built:Array<Null<Part>> = [for (_ in tools) null];
    function solid(index:Int):Part {
      final existing = built[index];
      if (existing != null) return existing;
      final created = tools[index].build();
      built[index] = created;
      return created;
    }
    defer {
      if (owned) {
        for (part in built) part?.close();
      }
    }
    final result = sum(boxes, tools, solid);
    return result;
  }

  static function sum(boxes:Array<Box3>, tools:Array<KeyedSolid>, solid:(Int) -> Part):Null<VolumeProperties> {
    final sums = Moments(boxes[0].x + boxes[0].width / 2, boxes[0].y + boxes[0].depth / 2,
      boxes[0].z + boxes[0].height / 2);
    for (box in boxes) sums.addBox(box);
    final toolBoxes:Array<PartBox> = [];
    for (index in 0...tools.length) {
      toolBoxes.push(keptBounds.get(tools[index].key, () -> PosedParts.boxOf(solid(index))));
    }
    for (i in 0...tools.length) {
      for (j in i + 1...tools.length) {
        if (PosedParts.apart(toolBoxes[i], toolBoxes[j], 0)) continue;
        final a = tools[i].key;
        final b = tools[j].key;
        final pair = a == null || b == null ? null : a + "#" + b;
        final overlap = keptOverlaps.get(pair, () -> {
          final shared = solid(i).combineKept(solid(j), materia.cad.modeling.Mode.Intersect);
          final volume = shared.volume();
          shared.close();
          return volume > CONTACT_VOLUME;
        });
        if (overlap) return null;
      }
    }
    for (t in 0...tools.length) {
      final key = tools[t].key;
      final bounds = toolBoxes[t];
      for (box in boxes) {
        if (PosedParts.apart(bounds, limits(box), 0)) continue;
        if (inside(bounds, box)) {
          sums.addSolid(keptWhole.get(key, () -> solid(t).massProperties()), -1);
          continue;
        }
        final cellKey = key == null ? null : key + "#" + box.x + "," + box.y + "," + box.z + "," + box.width + ","
          + box.depth + "," + box.height;
        final share = keptShares.get(cellKey, () -> {
          final placed = materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(box.x, box.x + box.width,
            box.y,
            box.y + box.depth, box.z, box.z + box.height));
          final common = solid(t).combineKept(placed, materia.cad.modeling.Mode.Intersect);
          placed.close();
          var share:Null<materia.cad.PhysicalProperties> = null;
          {
            defer common.close();
            if (common.volume() > 0) share = common.massProperties();
          }
          return share;
        });
        if (share != null) sums.addSolid(share, -1);
      }
    }
    return sums.result();
  }

  static function limits(box:Box3):PartBox return PartBox(box.x, box.y, box.z,
    box.x + box.width, box.y + box.depth, box.z + box.height);

  static function inside(bounds:PartBox, box:Box3):Bool return bounds.minX >= box.x && bounds.minY >= box.y
    && bounds.minZ >= box.z && bounds.maxX <= box.x + box.width && bounds.maxY <= box.y + box.depth
    && bounds.maxZ <= box.z + box.height;
}

/** A solid named by its shape and pose (`key`, or null for one not kept), built on demand by `build`. */
typedef KeyedSolid = {key:Null<String>, build:() -> Part};

private typedef CentroidalCovariance = {
  var xx:Float;
  var yy:Float;
  var zz:Float;
  var xy:Float;
  var xz:Float;
  var yz:Float;
}

/* What `BoxMaterialVolume` knows about keyed solids. */
/** Signed zeroth, first and second volume moments about a fixed reference point near the material. */
private class Moments {
  var v = 0.0;
  var fx = 0.0;
  var fy = 0.0;
  var fz = 0.0;
  var sxx = 0.0;
  var syy = 0.0;
  var szz = 0.0;
  var sxy = 0.0;
  var sxz = 0.0;
  var syz = 0.0;

  public function new(final rx:Float, final ry:Float, final rz:Float) {}

  public function addBox(box:Box3):Void {
    final volume = box.width * box.depth * box.height;
    final center = Vector(box.x + box.width / 2 - rx, box.y + box.depth / 2 - ry, box.z + box.height / 2 - rz);
    add(volume, center, {
      xx: volume * box.width * box.width / 12,
      yy: volume * box.depth * box.depth / 12,
      zz: volume * box.height * box.height / 12,
      xy: 0,
      xz: 0,
      yz: 0
    }, 1);
  }

  /** A solid's integrated properties; `sign` -1 removes it. */
  public function addSolid(properties:materia.cad.PhysicalProperties, sign:Float):Void {
    final c = properties.centerOfMass;
    final i = properties.inertia;
    // Centroidal covariance from the inertia tensor (off-diagonals are minus the products).
    add(properties.volume, Vector(c.x - rx, c.y - ry, c.z - rz), {
      xx: (i.yy + i.zz - i.xx) / 2,
      yy: (i.xx + i.zz - i.yy) / 2,
      zz: (i.xx + i.yy - i.zz) / 2,
      xy: -i.xy,
      xz: -i.xz,
      yz: -i.yz
    }, sign);
  }

  function add(volume:Float, center:Vector, covariance:CentroidalCovariance, sign:Float):Void {
    final cx = center.x;
    final cy = center.y;
    final cz = center.z;
    v += sign * volume;
    fx += sign * volume * cx;
    fy += sign * volume * cy;
    fz += sign * volume * cz;
    sxx += sign * (covariance.xx + volume * cx * cx);
    syy += sign * (covariance.yy + volume * cy * cy);
    szz += sign * (covariance.zz + volume * cz * cz);
    sxy += sign * (covariance.xy + volume * cx * cy);
    sxz += sign * (covariance.xz + volume * cx * cz);
    syz += sign * (covariance.yz + volume * cy * cz);
  }

  public function result():Null<VolumeProperties> {
    if (!(v > 0)) return null;
    final cx = fx / v;
    final cy = fy / v;
    final cz = fz / v;
    final xx = sxx - v * cx * cx;
    final yy = syy - v * cy * cy;
    final zz = szz - v * cz * cz;
    final xy = sxy - v * cx * cy;
    final xz = sxz - v * cx * cz;
    final yz = syz - v * cy * cz;
    return VolumeProperties(v, Vector(cx + rx, cy + ry, cz + rz),
      InertiaTensor(yy + zz, -xy, -xz, xx + zz, -yz, xx + yy));
  }
}
