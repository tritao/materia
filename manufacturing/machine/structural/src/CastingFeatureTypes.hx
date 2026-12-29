package materia.machine.structural;

import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureCodec;
import materia.cad.parametric.FeatureCodecContext;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.FeatureTypeRegistry;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.TopologyReference;
import materia.casting.CastingCavities;
import materia.casting.CastingCavities.FinishedCastingCavity;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;
import materia.casting.CastingPrism;
import materia.casting.CastingRecordCodec;
import std.Int64;
import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * A mineral casting's geometry as document steps, evaluated by the casting kit's own geometry: the envelope (`casting-body`,
 * which also holds the casting features), one `casting-cavity` per casting feature, the embedded anchor hardware
 * (`casting-anchors`) and the post-cure receivers (`casting-receivers`). Registered with CadKit's feature-type registry.
 */
class CastingFeatureTypes {
  static final codecs:ReadonlyArray<FeatureCodec> = [
    BodyCodec(),
    CavityCodec(),
    AnchorsCodec(),
    ReceiversCodec()
  ];

  /** Safe to call again, from any thread: it registers the same codecs each time, and they are there when it returns. */
  public static function register():Void {
    for (codec in codecs) FeatureTypeRegistry.register(codec);
  }
}

/** The casting's envelope prisms, fused; it holds the casting features its cavities are cut from. */
class CastingBodyFeature extends Feature {
  public final envelope:Array<CastingPrism>;
  public final features:Array<CastingFeature>;
  var finished:Null<Array<FinishedCastingCavity>> = null;

  public function new(envelope:Array<CastingPrism>, features:Array<CastingFeature>) {
    super();
    if (envelope.length == 0) throw ParametricError("a casting needs an envelope");
    this.envelope = envelope.copy();
    this.features = features.copy();
  }

  override public function serializationType():String return "casting-body";

  /** Every feature's finished cavity, derived once (a cavity's shape depends on the envelope and the features it opens into). */
  public function cavities():Array<FinishedCastingCavity> {
    final known = finished;
    if (known != null) return known;
    final derived = CastingCavities.derive(envelope, features);
    finished = derived;
    return derived;
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final parts = [for (prism in envelope) CastingCavityCad.prism(prism)];
    defer {
      for (part in parts) part.close();
    }
    final body = materia.cad.modeling.Part.fuseAll(parts);
    defer body.close();
    return EvaluationResult.fromShape(body.shape.cloneShape());
  }
}

/** One casting feature's finished cavity, as a cutting tool named by the feature. */
class CastingCavityFeature extends Feature {

  public function new(public final body:CastingBodyFeature, public final featureId:String) {
    super();
  }

  override public function serializationType():String return "casting-cavity";

  override public function dependencies():Array<FeatureId> return [body.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [body];

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    for (cavity in body.cavities()) {
      if (cavity.featureId == featureId) {
        final raw = CastingCavityCad.part(cavity);
        defer raw.close();
        final part = raw.named(featureId);
        defer part.close();
        return EvaluationResult.fromShape(part.shape.cloneShape());
      }
    }
    throw ParametricError("casting has no feature " + featureId);
  }
}

/** The embedded anchor hardware the casting is poured round, as one tool. */
class CastingAnchorsFeature extends Feature {
  public final anchors:Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors>;

  public function new(anchors:Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors>) {
    super();
    this.anchors = anchors.copy();
  }

  override public function serializationType():String return "casting-anchors";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final parts = InsertAnchorGeometry.embeddedParts(anchors);
    if (parts.length == 0) throw ParametricError("no embedded anchors");
    defer {
      for (part in parts) part.close();
    }
    final all = materia.cad.modeling.Part.fuseAll(parts);
    defer all.close();
    return EvaluationResult.fromShape(all.shape.cloneShape());
  }
}

/** The receivers drilled after curing for bonded inserts, as one tool. */
class CastingReceiversFeature extends Feature {
  public final bonds:Array<materia.casting.PostCureBond>;

  public function new(bonds:Array<materia.casting.PostCureBond>) {
    super();
    if (bonds.length == 0) throw ParametricError("no post-cure receivers");
    this.bonds = bonds.copy();
  }

  override public function serializationType():String return "casting-receivers";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final all = materia.machine.component.PartRecordings.evaluate(b -> b.unionAll([for (bond in bonds)
      CastingCavityCad.recordReceiver(b, bond.receiver)]));
    defer all.close();
    return EvaluationResult.fromShape(all.shape.cloneShape());
  }
}

private class CastingCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class BodyCodec extends CastingCodec {
  public function new() super();

  override public function type():String return "casting-body";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final body = feature as? CastingBodyFeature
      ?? throw ParametricError('expected casting-body feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("envelope", JsonValue.List([for (p in body.envelope) JsonValue.Object(JsonObject.of([
        JsonField("id", JsonValue.Text(p.id)),
        JsonField("profile", JsonValue.List([for (q in p.profile) JsonValue.Object(JsonObject.of([
          JsonField("x", JsonValue.Number(q.x)),
          JsonField("y", JsonValue.Number(q.y))
        ]))])),
        JsonField("height", JsonValue.Number(p.height)),
        JsonField("pose", DocumentCodec.toJsonValue(p.pose))
      ]))])),
      JsonField("features", JsonValue.Text(CastingPatterns.encode(body.features)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final envelope:Array<CastingPrism> = [for (rawPrism in context.array(data, "envelope")) {
      final p = context.requireObject(rawPrism, "envelope");
      {id: context.string(p, "id"),
        profile: [for (rawPoint in context.array(p, "profile")) {
          final q = context.requireObject(rawPoint, "profile");
          {
            x: context.number(q, "x"), y: context.number(q, "y")
          };
        }],
          height: context.number(p, "height"),
          pose: CastingRecordCodec.frame(context.field(p, "pose"))};
    }];
    return CastingBodyFeature(envelope, CastingPatterns.decode(context.string(data, "features")));
  }

  override public function defaultLabel(feature:Feature):String return "Casting envelope";
}

private class CavityCodec extends CastingCodec {
  public function new() super();

  override public function type():String return "casting-cavity";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final cavity = feature as? CastingCavityFeature
      ?? throw ParametricError('expected casting-cavity feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("body", JsonValue.Integer(Int64.ofInt(context.featureId(cavity.body)))),
      JsonField("feature", JsonValue.Text(cavity.featureId))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final body = context.feature(context.integer(data, "body")) as? CastingBodyFeature;
    if (body == null) throw ParametricError("a casting cavity's body must be a casting body");
    return CastingCavityFeature(body, context.string(data, "feature"));
  }

  override public function defaultLabel(feature:Feature):String
    return (feature as? CastingCavityFeature
      ?? throw ParametricError('expected casting-cavity feature, got ${feature.serializationType()}')).featureId;
}

private class AnchorsCodec extends CastingCodec {
  public function new() super();

  override public function type():String return "casting-anchors";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final anchorsFeature = feature as? CastingAnchorsFeature
      ?? throw ParametricError('expected casting-anchors feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("anchors", JsonValue.Text(materia.project.CanonicalJson
        .write(materia.casting.InsertAnchorage.EmbeddedAnchors
        .records(anchorsFeature.anchors))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return CastingAnchorsFeature(materia.casting.InsertAnchorage.EmbeddedAnchors
      .snapshot(DocumentCodec.parseJsonValue(context.string(data, "anchors"))));

  override public function defaultLabel(feature:Feature):String return "Embedded anchors";
}

private class ReceiversCodec extends CastingCodec {
  public function new() super();

  override public function type():String return "casting-receivers";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final receiversFeature = feature as? CastingReceiversFeature
      ?? throw ParametricError('expected casting-receivers feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("bonds", JsonValue.Text(materia.project.CanonicalJson
        .write(materia.casting.PostCureBond.PostCureBonds
        .records(receiversFeature.bonds))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return CastingReceiversFeature(materia.casting.PostCureBond.PostCureBonds
      .snapshot(DocumentCodec.parseJsonValue(context.string(data, "bonds"))));

  override public function defaultLabel(feature:Feature):String return "Post-cure receivers";
}
