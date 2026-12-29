package materia.cad.parametric.features;

import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;
import std.collections.ReadonlyArray;

/** Face attachment and local 2D hole centre for `HoleFeature`. */
typedef HoleFacePlacement = {
  selection:SelectionRecipe,
  xDirection:Vector,
  x:Float,
  y:Float,
  ?offset:Float,
  ?flipped:Bool
}

/** Optional depth, recess, countersink angle, and internal thread settings for `HoleFeature`. */
typedef HoleDetailOptions = {
  ?depth:Float,
  ?recessDiameter:Float,
  ?recessDepth:Float,
  ?includedAngle:Float,
  ?thread:ThreadSpec,
  ?threadDepth:Float
}

/** Face-attached cutting tool for plain, recessed and tapped holes. */
class HoleFeature extends Feature {
  public final selection:SelectionRecipe;
  public final xDirection:Vector;
  public final offset:Float;
  public final flipped:Bool;
  public final thread:Null<ThreadSpec>;
  public var x:Parameter {
    get return parameter("hole.x");
  }
  public var y:Parameter {
    get return parameter("hole.y");
  }
  public var diameter:Parameter {
    get return parameter("hole.diameter");
  }
  public var depth:Parameter {
    get return parameter("hole.depth");
  }
  public var recessDiameter:Parameter {
    get return parameter("hole.recessDiameter");
  }
  public var recessDepth:Parameter {
    get return parameter("hole.recessDepth");
  }
  public var includedAngle:Parameter {
    get return parameter("hole.includedAngle");
  }
  public var threadDepth:Parameter {
    get return parameter("hole.threadDepth");
  }

  public function new(public final target:Feature,
      placement:HoleFacePlacement,
      public final style:String,
      public final mode:String,
      diameterValue:Float,
      ?details:HoleDetailOptions) {
    super();
    this.selection = placement.selection;
    this.xDirection = placement.xDirection;
    this.offset = placement.offset ?? 0.0;
    this.flipped = placement.flipped ?? false;
    final thread = details?.thread;
    this.thread = thread;
    final depthValue = details?.depth ?? 1.0;
    final recessDiameterValue = details?.recessDiameter ?? 1.0;
    final recessDepthValue = details?.recessDepth ?? 1.0;
    final includedAngleValue = details?.includedAngle ?? (Math.PI / 2);
    // Zero on a tapped hole threads the whole bore.
    final untappedDepth = style == "tapped" ? 0.0 : 1.0;
    final threadDepthValue = details?.threadDepth ?? untappedDepth;
    if (style != "plain" && style != "counterbore" && style != "countersink"
      && style != "tapped") {
      throw ParametricError("hole style must be plain, counterbore, countersink, or tapped");
    }
    if (mode != "blind" && mode != "through-all") throw ParametricError("hole mode must be blind or through-all");
    if (!Math.isFinite(offset)) throw ParametricError("hole attachment offset must be finite");
    if ((style == "tapped") != (thread
      != null)) {
      throw ParametricError("only a tapped hole accepts a thread; recessed tapped holes are unsupported");
    }
    if (thread != null
      && !thread.internal) {
      throw ParametricError("tapped hole needs an internal thread");
    }
    Parameter(this, "hole.threadDepth", threadDepthValue, -1, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "hole.x", placement.x, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "hole.y", placement.y, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "hole.diameter", diameterValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "hole.depth", depthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this,
      "hole.recessDiameter",
      recessDiameterValue,
      0,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    Parameter(this, "hole.recessDepth", recessDepthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    Parameter(this, "hole.includedAngle", includedAngleValue, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
  }

  public static function plain(target:Feature,
      placement:HoleFacePlacement,
      mode:String,
      diameter:Float,
      depth:Float = 1):HoleFeature {
    return HoleFeature(target, placement, "plain", mode, diameter, {depth: depth});
  }

  /** The tap drill cuts the bore; nominal thread dimensions and depth remain semantic. */
  public static function tapped(target:Feature,
      placement:HoleFacePlacement,
      mode:String,
      tapDrill:Float,
      depth:Float,
      thread:ThreadSpec,
      threadDepth:Float):HoleFeature {
    return HoleFeature(target, placement, "tapped", mode, tapDrill, {
      depth: depth,
      thread: thread,
      threadDepth: threadDepth
    });
  }

  public static function counterbore(target:Feature,
      placement:HoleFacePlacement,
      mode:String,
      diameter:Float,
      depth:Float,
      recessDiameter:Float,
      recessDepth:Float):HoleFeature {
    return HoleFeature(target, placement, "counterbore", mode, diameter, {
      depth: depth,
      recessDiameter: recessDiameter,
      recessDepth: recessDepth
    });
  }

  public static function countersink(target:Feature,
      placement:HoleFacePlacement,
      mode:String,
      diameter:Float,
      depth:Float,
      mouthDiameter:Float,
      includedAngle:Float):HoleFeature {
    return HoleFeature(target, placement, "countersink", mode, diameter, {
      depth: depth,
      recessDiameter: mouthDiameter,
      includedAngle: includedAngle
    });
  }

  override public function serializationType():String {
    return "hole";
  }

  override public function dependencies():Array<FeatureId> {
    return [target.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [target];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    if (style == "counterbore") {
      if (recessDiameter.value
        <= diameter.value) {
        throw ParametricError("counterbore recess diameter must exceed the bore diameter");
      }
      if (mode == "blind" && recessDepth.value
        >= depth.value) {
        throw ParametricError("counterbore recess depth must be less than the blind hole depth");
      }
    }
    final targetShape = context.shape(target);
    final plane = FaceWorkplane.resolve(targetShape, selection, xDirection, offset, flipped, context);
    final span = projectedSpan(targetShape, plane.normal);
    final margin = Math.max(1e-7 * Math.max(1, span), 1e-7);
    final boreLength = mode == "blind" ? depth.value + margin : span + 2 * margin;
    // Each body is named, so the bore and its recess keep separate face names (plans/TOPOLOGICAL_NAMING.md).
    final bore = Shape.instance(cylinderAt(plane, diameter.value / 2, boreLength, margin), "bore");
    if (style == "tapped") {
      final spec = thread ?? throw ParametricError("tapped hole requires a thread specification");
      defer bore.close();
      if (diameter.value >= spec.majorDiameter || threadDepth.value < 0
        || (mode == "blind" && threadDepth.value > depth.value)) {
        throw ParametricError("tap drill must be below major diameter and thread depth must fit the bore");
      }
      final length:Null<Float> = threadDepth.value > 0 ? threadDepth.value + margin : null;
      final threaded = Threads.attach(bore, "bore:cyl.side", spec, AxisMinimum, length);
      return EvaluationResult.fromShape(threaded);
    }
    if (style == "plain") return EvaluationResult.fromShape(bore);
    if (style == "countersink") {
      if (recessDiameter.value <= diameter.value) {
        throwInvalidCountersink(bore,
          "countersink mouth diameter must exceed the bore diameter");
      }
      if (includedAngle.value <= 0 || includedAngle.value >= Math.PI) {
        throwInvalidCountersink(bore,
          "countersink included angle must be between zero and pi radians");
      }
      final sinkDepth = (recessDiameter.value - diameter.value) / 2 / Math.tan(includedAngle.value / 2);
      final availableDepth = mode == "blind" ? depth.value : span;
      if (!Math.isFinite(sinkDepth) || sinkDepth <= 0 || sinkDepth >= availableDepth) {
        throwInvalidCountersink(bore,
          "countersink dimensions must define a recess shallower than the hole");
      }
      var sink:Null<Shape> = null;
      try {
        sink = Shape.instance(countersinkAt(plane, diameter.value / 2, recessDiameter.value / 2, sinkDepth, margin),
          "countersink");
        final result = bore.fuse(sink);
        bore.close();
        sink.close();
        return EvaluationResult.fromShape(result);
      } catch (error:Exception) {
        bore.close();
        sink?.close();
        throw error;
      }
    }
    var recess:Null<Shape> = null;
    try {
      recess = Shape.instance(cylinderAt(plane, recessDiameter.value / 2, recessDepth.value + margin, margin),
        "counterbore");
      final result = bore.fuse(recess);
      bore.close();
      recess.close();
      return EvaluationResult.fromShape(result);
    } catch (error:Exception) {
      bore.close();
      recess?.close();
      throw error;
    }
  }

  private static function throwInvalidCountersink(bore:Shape, message:String):Void {
    bore.close();
    throw ParametricError(message);
  }

  private function countersinkAt(plane:Plane,
      boreRadius:Float, mouthRadius:Float, sinkDepth:Float, margin:Float):Shape {
    var profile:Null<Sketch> = null;
    var revolved:Null<Part> = null;
    try {
      profile = Sketch.polygon([
        Vector(0, 0),
        Vector(mouthRadius, 0),
        Vector(mouthRadius, margin),
        Vector(boreRadius, sinkDepth + margin),
        Vector(0, sinkDepth + margin)
      ],
        Plane.XZ());
      revolved = profile.revolve(Axis.Z());
      final localOrigin = plane.toWorld(Vector(x.value, y.value, 0)).add(plane.normal.scale(margin));
      final placed = Location(Plane(localOrigin, plane.xDirection, plane.normal.scale(-1))).apply(revolved.shape);
      revolved.close();
      profile.close();
      return placed;
    } catch (error:Exception) {
      revolved?.close();
      profile?.close();
      throw error;
    }
  }

  private function cylinderAt(plane:Plane, radius:Float, length:Float, margin:Float):Shape {
    final localOrigin = plane.toWorld(Vector(x.value, y.value, 0)).add(plane.normal.scale(margin));
    final cylinder = Shape.cylinder(radius, length);
    defer cylinder.close();
    final placed = Location(Plane(localOrigin, plane.xDirection, plane.normal.scale(-1))).apply(cylinder);
    return placed;
  }

  private static function projectedSpan(shape:Shape, direction:Vector):Float {
    final bounds = shape.bounds();
    final minimum = bounds.get_min();
    final maximum = bounds.get_max();
    return Math.abs(direction.x) * (maximum.get_x() - minimum.get_x()) + Math.abs(direction.y)
      * (maximum.get_y() - minimum.get_y()) + Math.abs(direction.z) * (maximum.get_z() - minimum.get_z());
  }
}
