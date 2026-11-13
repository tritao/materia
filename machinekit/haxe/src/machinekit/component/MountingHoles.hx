package machinekit.component;

import cadkit.modeling.Part;
import cadkit.parametric.HoleSpec;
import materia.assembly.AssemblyFrames;

/**
 * The holes a host is cut with to take a flanged part, as hole records in the face frame (origin on the flange face, +Z into
 * the host): a pilot or bore on the axis and the bolt holes round it. A recording host cuts them with `DocumentBuilder.holes`
 * (they become its hole table); a check or a host that does not record yet takes their tools as one solid with `tool`.
 */
class MountingHoles {
  /** A bore of `diameter` on the face's axis, `depth` into the host, through it unless `through` is false. */
  public static function bore(name:String, diameter:Float, depth:Float, through:Bool = true):HoleSpec {
    if (!(diameter > 0) || !(depth > 0)) throw 'Mounting bore "$name" needs a positive diameter and depth';
    return {frame: AssemblyFrames.identity(), x: 0, y: 0, diameter: diameter, depth: depth, through: through, kind: "bore", name: name};
  }

  /** Clearance holes of `diameter` through `depth` at `points`, named `<prefix><k>` from 1. */
  public static function clearance(points:Array<{x:Float, y:Float}>, diameter:Float, depth:Float, prefix:String = "bolt"):Array<HoleSpec> {
    if (!(diameter > 0) || !(depth > 0)) throw "Mounting clearance holes need a positive diameter and depth";
    return [for (k => p in points) {frame: AssemblyFrames.identity(), x: p.x, y: p.y, diameter: diameter, depth: depth, through: true,
      kind: "clearance", name: prefix + (k + 1)}];
  }

  /** Tap-drill holes for `thread` at `points`, `depth` deep (through when `through`), named `<prefix><k>` from 1. */
  public static function tapped(points:Array<{x:Float, y:Float}>, drill:Float, depth:Float, thread:String, through:Bool = true,
      prefix:String = "bolt"):Array<HoleSpec> {
    if (!(drill > 0) || !(depth > 0)) throw "Mounting tapped holes need a positive drill and depth";
    return [for (k => p in points) {frame: AssemblyFrames.identity(), x: p.x, y: p.y, diameter: drill, depth: depth, through: through,
      kind: "tapped", thread: thread, name: prefix + (k + 1)}];
  }

  /** `holes` in the frame of a host that holds their face at `at`. */
  public static function placed(holes:Array<HoleSpec>, at:materia.assembly.AssemblyRecord.AssemblyFrame):Array<HoleSpec>
    return [for (h in holes) {frame: AssemblyFrames.compose(at, h.frame), x: h.x, y: h.y, diameter: h.diameter, depth: h.depth, through: h.through,
      kind: h.kind, thread: h.thread, fit: h.fit, name: h.name, nominal: h.nominal, recess: h.recess}];

  /** The holes' cutting tools fused into one solid in the face frame (each from 1 mm outside the face); the caller closes it. */
  public static function tool(holes:Array<HoleSpec>):Part {
    var tools = cadkit.parametric.features.HolesFeature.tools(holes);
    if (tools.length == 1) return tools[0];
    try {
      var fused = Part.fuseAll(tools);
      for (part in tools) part.close();
      return fused;
    } catch (error:Dynamic) {
      for (part in tools) part.close();
      throw error;
    }
  }
}
