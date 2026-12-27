package machinekit.component;

import cadkit.modeling.Part;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.HoleSpec.HoleKind;
import materia.assembly.AssemblyFrames;
import materia.project.ThreadSpecData.ThreadHand;

/**
 * The holes a host is cut with to take a flanged part, as hole records in the face frame (origin on the flange face, +Z into
 * the host): a pilot or bore on the axis and the bolt holes round it. A recording host cuts them with `DocumentBuilder.holes`
 * (they become its hole table); a check or a host that does not record yet takes their tools as one solid with `tool`.
 */
class MountingHoles {
  /** A bore of `diameter` on the face's axis, `depth` into the host, through it unless `through` is false. */
  public static function bore(name:String, diameter:Float, depth:Float, through:Bool = true):HoleSpec {
    if (!(diameter > 0) || !(depth > 0)) throw 'Mounting bore "$name" needs a positive diameter and depth';
    return {
      frame: AssemblyFrames.identity(),
      x: 0,
      y: 0,
      diameter: diameter,
      depth: depth,
      through: through,
      kind: Bore,
      name: name
    };
  }

  /** Clearance holes of `diameter` through `depth` at `points`, named `<prefix><k>` from 1. */
  public static function clearance(points:Array<{x:Float, y:Float}>, diameter:Float, depth:Float,
      prefix:String = "bolt"):Array<HoleSpec> {
    if (!(diameter > 0) || !(depth > 0)) throw "Mounting clearance holes need a positive diameter and depth";
    return [for (k => p in points) {
      frame: AssemblyFrames.identity(),
      x: p.x,
      y: p.y,
      diameter: diameter,
      depth: depth,
      through: true,
      kind: Clearance({}),
      name: prefix + (k + 1)
    }];
  }

  /**
   * Holes tapped for the metric `thread` (`M6`) at `points`, `depth` deep (through when `through`), named `<prefix><k>` from
   * 1: drilled at the thread's tap drill and carrying the thread, all from the screw catalogue.
   */
  public static function tapped(points:Array<{x:Float, y:Float}>, thread:String, depth:Float, through:Bool = true,
      prefix:String = "bolt"):Array<HoleSpec> {
    if (!(depth > 0)) throw "Mounting tapped holes need a positive depth";
    final kind = tappedKind(thread), drill = tapDrill(thread);
    return [for (k => p in points) {
      frame: AssemblyFrames.identity(),
      x: p.x,
      y: p.y,
      diameter: drill,
      depth: depth,
      through: through,
      kind: kind,
      name: prefix + (k + 1)
    }];
  }

  /**
   * One blind hole tapped for the metric `thread`, `depth` deep, its mouth at (`x`, `y`, `z`) on a face whose outward normal is
   * `normal` (a unit axis): drilled along -`normal` at the catalogue tap drill.
   */
  public static function tappedAt(name:String, thread:String, depth:Float, x:Float, y:Float, z:Float,
      normal:cadkit.modeling.Vector):HoleSpec {
    final along = [-normal.x, -normal.y, -normal.z];
    final up = Math.abs(normal.z) < 0.9 ? [0.0, 0, 1] : [1.0, 0, 0];
    final side = [
      up[1] * along[2] - up[2] * along[1],
      up[2] * along[0] - up[0] * along[2],
      up[0] * along[1] - up[1] * along[0]
    ];
    final frame = AssemblyFrames.fromRotationMatrix(x, y, z, [
      side[0],
      up[0],
      along[0],
      side[1],
      up[1],
      along[1],
      side[2],
      up[2],
      along[2]
    ]);
    final hole = placed(tapped([{x: 0, y: 0}], thread, depth, false), frame)[0];
    return {
      frame: hole.frame,
      x: hole.x,
      y: hole.y,
      diameter: hole.diameter,
      depth: hole.depth,
      through: hole.through,
      kind: hole.kind,
      fit: hole.fit,
      name: name,
      nominal: hole.nominal,
      recess: hole.recess
    };
  }

  /**
   * The kind of a hole tapped for the metric `thread` (`M6`), from the screw catalogue: the thread cut `length` mm from the
   * mouth (the whole bore when absent), holding a screw that needs `engagement` mm of it (unchecked when absent).
   */
  public static function tappedKind(thread:String, ?length:Float, ?engagement:Float):HoleKind {
    final screw = machinekit.catalog.MetricThreadCatalog.catalog().get(thread);
    if (screw == null) throw 'No catalogue thread "$thread" for tapped holes';
    final spec = cadkit.threads.ThreadSpec(thread, screw.diameter, screw.pitch, 1, RightHand, true);
    return Tapped({spec: spec.data(), length: length, engagement: engagement});
  }

  /** The catalogue tap drill for the metric `thread` (`M6`), mm. */
  public static function tapDrill(thread:String):Float {
    final screw = machinekit.catalog.MetricThreadCatalog.catalog().get(thread);
    if (screw == null) throw 'No catalogue thread "$thread" for tapped holes';
    return screw.tapDrill;
  }

  /** `holes` in the frame of a host that holds their face at `at`. */
  public static function placed(holes:Array<HoleSpec>, at:materia.assembly.AssemblyRecord.AssemblyFrame):Array<HoleSpec>
    return [for (h in holes) {
      frame: AssemblyFrames.compose(at, h.frame),
      x: h.x,
      y: h.y,
      diameter: h.diameter,
      depth: h.depth,
      through: h.through,
      kind: h.kind,
      fit: h.fit,
      name: h.name,
      nominal: h.nominal,
      recess: h.recess
    }];

  /** The holes' cutting tools fused into one solid in the face frame (each from 1 mm outside the face); the caller closes it. */
  public static function tool(holes:Array<HoleSpec>):Part {
    final tools = cadkit.parametric.features.HolesFeature.tools(holes);
    if (tools.length == 1) return tools[0];
    defer {
      for (part in tools) part.close();
    }
    final fused = Part.fuseAll(tools);
    return fused;
  }
}
