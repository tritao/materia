package materia.cad.parametric.features;

import materia.cad.parametric.Document;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.ParametricError;
import materia.cad.threads.Details;
import materia.cad.threads.SurfaceDetail;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;
import std.collections.ReadonlyArray;

/** What a `FaceDetailFeature` puts on its face. */
enum FaceDetail {
  /** A cosmetic thread from `start`, over `length` (the whole face when null), `offset` in from that end. */
  Thread(spec:ThreadSpec, start:ThreadStart, length:Null<Float>, offset:Float);
  /** Knurling, a scale or a display (`Details`). */
  Surface(detail:SurfaceDetail);
}

/**
 * A cosmetic detail on one face that `source` made, named as `source` names it (`cyl.side`, `side(seg.2)`): the solid is unchanged,
 * the face carries the attribute and keeps it through later steps, and a viewer draws it. Threads on studs, knurling on a grip,
 * a scale on a skirt and a display on a glass are recorded this way, in the part's history.
 */
class FaceDetailFeature extends Feature {

  public function new(public final source:Feature, public final face:String, public final detail:FaceDetail) {
    super();
    if (face == "") throw ParametricError("a face detail names its face");
  }

  override public function serializationType():String return "face-detail";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  /** The face's full name in `source`'s result: a detail makes no faces, so the maker is the first source that is not a detail. */
  public function faceName():String {
    var maker = source;
    while ((maker is FaceDetailFeature)) maker = maker.source;
    return Document.tagOf(maker) + ":" + face;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final shape = context.shape(source);
    return EvaluationResult.fromShape(switch detail {
      case Thread(spec, start, length, offset): Threads.attach(shape, faceName(), spec, start, length, offset);
      case Surface(surface): Details.attach(shape, faceName(), surface);
    });
  }
}
