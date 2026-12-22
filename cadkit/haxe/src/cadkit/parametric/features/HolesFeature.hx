package cadkit.parametric.features;

import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.HoleSpec;
import cadkit.parametric.HoleSpec.HoleKinds;
import cadkit.parametric.ParametricError;
import materia.assembly.AssemblyFrames;
import cadkit.threads.ThreadedFace.ThreadStart;

/** One cylinder a hole is cut with, in the hole's face frame: along +Z from `from` to `to` at the hole's x/y. */
typedef HoleCut = {name:Null<String>, diameter:Float, from:Float, to:Float, recess:Bool};

/**
 * A set of holes cut into a solid in one step: one tool per hole (and one per recess), its faces named by the hole, all
 * subtracted by one native cut. The specs are exact (a joint derives them), so the feature holds them as data.
 *
 * A tool starts `LEAD` mm outside the mouth and runs `LEAD` mm past a through hole's exit (and past the far face for a
 * recess), so no sliver of the face is left where the cutter enters or leaves.
 */
class HolesFeature extends Feature {
  public static inline final LEAD = 1.0;

  public final source:Feature;
  public final holes:Array<HoleSpec>;

  public function new(source:Feature, holes:Array<HoleSpec>) {
    super();
    if (holes.length == 0) throw new ParametricError("a holes feature needs at least one hole");
    for (hole in holes) validate(hole);
    this.source = source;
    this.holes = holes.copy();
  }

  public static function validate(hole:HoleSpec):Void {
    if (!(hole.diameter > 0)
      || !(hole.depth > 0)) throw new ParametricError('hole ${hole.name ?? "?"} needs a positive diameter and depth');
    var recess = hole.recess;
    if (recess != null && (hole.through != true || !(recess.diameter > hole.diameter) || !(recess.depth > 0)
      || recess.depth >= hole.depth))
      throw new ParametricError('hole ${hole.name ?? "?"}: a recess needs a through hole and a wider, shallower counterbore');
  }

  override public function serializationType():String return "holes";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():Array<Feature> return [source];

  /** The cylinders a hole is cut with: the hole itself, then its recess. */
  public static function cuts(hole:HoleSpec):Array<HoleCut> {
    validate(hole);
    var exit = hole.through == true ? hole.depth + LEAD : hole.depth;
    var result:Array<HoleCut> = [{name: hole.name, diameter: hole.diameter, from: -LEAD, to: exit, recess: false}];
    var recess = hole.recess;
    if (recess != null) result.push({
      name: recess.name,
      diameter: recess.diameter,
      from: hole.depth - recess.depth,
      to: exit,
      recess: true
    });
    return result;
  }

  /** Every tool for `holes`, placed in the part frame and named; an unnamed cut is numbered `cut1`, `cut2`, ... in order. */
  public static function tools(holes:Array<HoleSpec>):Array<Part> {
    var result:Array<Part> = [], names = cutNames(holes), k = 0;
    try {
      for (hole in holes) for (cut in cuts(hole)) result.push(tool(hole.frame, hole.x, hole.y, cut, names[k++]));
    } catch (error:Exception) {
      for (part in result) part.close();
      throw error;
    }
    return result;
  }

  /** The name each of `holes`' cuts is given, in `tools`' order: its own, or `cut<k>` numbered over the unnamed ones. */
  static function cutNames(holes:Array<HoleSpec>):Array<String> {
    var index = 0;
    return [for (hole in holes) for (cut in cuts(hole)) cut.name != null ? cut.name : 'cut${++index}'];
  }

  /** The internal thread a tapped hole is marked with; null for any other kind. */
  public static function threadOf(hole:HoleSpec):Null<cadkit.threads.ThreadSpec> {
    var thread = HoleKinds.thread(hole.kind);
    if (thread == null) return null;
    var spec = cadkit.threads.ThreadSpec.fromData(thread.spec);
    if (!spec.internal) throw new ParametricError('tapped hole ${hole.name ?? "?"} needs an internal thread');
    return spec;
  }

  static function tool(pose:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float, y:Float, cut:HoleCut,
      name:String):Part {
    var cylinder = Part.cylinderSpan(cut.diameter / 2, cut.from, cut.to, x, y);
    var named = cylinder.named(name);
    cylinder.close();
    var px = AssemblyFrames.transformVector(pose, 1, 0, 0), pz = AssemblyFrames.transformVector(pose, 0, 0, 1);
    var placed = new Part(new Location(new Plane(new Vector(pose.x, pose.y, pose.z), new Vector(px.x, px.y, px.z),
      new Vector(pz.x, pz.y, pz.z))).apply(named.shape));
    named.close();
    return placed;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    var body = new Part(context.shape(source).cloneShape());
    var cutters:Array<Part> = [];
    try {
      cutters = tools(holes);
      var cut = body.subtractAll(cutters);
      var shape = cut.shape.cloneShape();
      cut.close();
      // Each tapped hole's bore, the face its own cut leaves, carries its thread from the mouth; what survives of it (a bore
      // that breaks into a cavity keeps less) must still hold the screw.
      var names = cutNames(holes), k = 0;
      for (hole in holes) {
        var name = names[k];
        k += cuts(hole).length;
        var spec = threadOf(hole), thread = HoleKinds.thread(hole.kind);
        if (spec == null || thread == null) continue;
        var face = name + ":cyl.side";
        var threaded = try cadkit.threads.Threads.attach(shape, face, spec, AxisMinimum,
          thread.length) catch (error:Exception) {
            shape.close();
            throw error;
          }
        shape.close();
        shape = threaded;
        var needed = thread.engagement;
        if (needed != null) {
          var kept = cadkit.threads.Threads.boundLength(shape, face);
          if (kept + 1e-6 < needed) {
            shape.close();
            throw new ParametricError('tapped hole $name keeps ${Math.round(kept * 10) / 10} mm of ${spec.designation} thread; its screw needs '
              + '${Math.round(needed * 10) / 10} mm');
          }
        }
      }
      body.close();
      for (t in cutters) t.close();
      return EvaluationResult.fromShape(shape);
    } catch (error:Exception) {
      body.close();
      for (t in cutters) t.close();
      throw error;
    }
  }
}
