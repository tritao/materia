package materia.cad.parametric.features;

import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.HoleSpec.HoleKinds;
import materia.cad.parametric.ParametricError;
import materia.assembly.AssemblyFrames;
import materia.cad.threads.ThreadedFace.ThreadStart;
import std.collections.ReadonlyArray;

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

  public final holes:Array<HoleSpec>;

  public function new(public final source:Feature, holes:ReadonlyArray<HoleSpec>) {
    super();
    if (holes.length == 0) throw ParametricError("a holes feature needs at least one hole");
    for (hole in holes) validate(hole);
    this.holes = holes.copy();
  }

  public static function validate(hole:HoleSpec):Void {
    if (!(hole.diameter > 0)
      || !(hole.depth > 0)) {
      throw ParametricError('hole ${hole.name ?? "?"} needs a positive diameter and depth');
    }
    final recess = hole.recess;
    if (recess != null && (hole.through != true || !(recess.diameter > hole.diameter) || !(recess.depth > 0)
      || recess.depth >= hole.depth)) {
      throw ParametricError('hole ${hole.name ?? "?"}: a recess needs a through hole and a wider, shallower counterbore');
    }
  }

  override public function serializationType():String return "holes";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  /** The cylinders a hole is cut with: the hole itself, then its recess. */
  public static function cuts(hole:HoleSpec):Array<HoleCut> {
    validate(hole);
    final exit = hole.through == true ? hole.depth + LEAD : hole.depth;
    final result:Array<HoleCut> = [{name: hole.name, diameter: hole.diameter, from: -LEAD, to: exit, recess: false}];
    final recess = hole.recess;
    if (recess != null) {
      result.push({
        name: recess.name,
        diameter: recess.diameter,
        from: hole.depth - recess.depth,
        to: exit,
        recess: true
      });
    }
    return result;
  }

  /** Every tool for `holes`, placed in the part frame and named; an unnamed cut is numbered `cut1`, `cut2`, ... in order. */
  public static function tools(holes:Array<HoleSpec>):Array<Part> {
    final result:Array<Part> = [];
    final names = cutNames(holes);
    var k = 0;
    try {
      for (hole in holes) {
        for (cut in cuts(hole)) result.push(tool(hole.frame, hole.x, hole.y, cut, names[k++]));
      }
    } catch (error:Exception) {
      for (part in result) part.close();
      throw error;
    }
    return result;
  }

  /** The name each of `holes`' cuts is given, in `tools`' order: its own, or `cut<k>` numbered over the unnamed ones. */
  static function cutNames(holes:Array<HoleSpec>):Array<String> {
    var index = 0;
    return [for (hole in holes) for (cut in cuts(hole)) cut.name ?? 'cut${++index}'];
  }

  /** The internal thread a tapped hole is marked with; null for any other kind. */
  public static function threadOf(hole:HoleSpec):Null<materia.cad.threads.ThreadSpec> {
    final thread = HoleKinds.thread(hole.kind);
    if (thread == null) return null;
    final spec = materia.cad.threads.ThreadSpec.fromData(thread.spec);
    if (!spec.internal) throw ParametricError('tapped hole ${hole.name ?? "?"} needs an internal thread');
    return spec;
  }

  static function tool(pose:materia.assembly.AssemblyRecord.AssemblyFrame, x:Float, y:Float, cut:HoleCut,
      name:String):Part {
    final cylinder = Part.cylinderSpan(cut.diameter / 2, cut.from, cut.to, x, y);
    defer cylinder.close();
    final named = cylinder.named(name);
    defer named.close();
    final px = AssemblyFrames.transformVector(pose, 1, 0, 0);
    final pz = AssemblyFrames.transformVector(pose, 0, 0, 1);
    return Part(Location(Plane(Vector(pose.x, pose.y, pose.z), Vector(px.x, px.y, px.z),
      Vector(pz.x, pz.y, pz.z))).apply(named.shape));
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final body = Part(context.shape(source).cloneShape());
    var cutters:Array<Part> = [];
    defer {
      body.close();
      for (t in cutters) t.close();
    }
    cutters = tools(holes);
    final cut = body.subtractAll(cutters);
    defer cut.close();
    var shape = cut.shape.cloneShape();
    // Each tapped hole's bore, the face its own cut leaves, carries its thread from the mouth; what survives of it (a bore
    // that breaks into a cavity keeps less) must still hold the screw.
    final names = cutNames(holes);
    var k = 0;
    try {
      for (hole in holes) {
        final name = names[k];
        k += cuts(hole).length;
        final spec = threadOf(hole);
        final thread = HoleKinds.thread(hole.kind);
        if (spec == null || thread == null) continue;
        final face = name + ":cyl.side";
        final threaded = materia.cad.threads.Threads.attach(shape, face, spec, AxisMinimum, thread.length);
        shape.close();
        shape = threaded;
        final needed = thread.engagement;
        if (needed != null) {
          final kept = materia.cad.threads.Threads.boundLength(shape, face);
          if (kept + 1e-6 < needed) {
            throw ParametricError('tapped hole $name keeps ${kept.roundTo(1)} mm of ${spec.designation} thread; its screw needs '
              + '${needed.roundTo(1)} mm');
          }
        }
      }
      return EvaluationResult.fromShape(shape);
    } catch (error:Exception) {
      shape.close();
      throw error;
    }
  }
}
