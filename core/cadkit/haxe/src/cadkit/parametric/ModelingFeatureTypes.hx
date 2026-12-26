package cadkit.parametric;

import cadkit.modeling.Vector;
import cadkit.parametric.features.DraftFeature;
import cadkit.parametric.features.GridFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.OffsetFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.PolylineFeature;
import cadkit.parametric.features.ProjectFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.parametric.features.WireFeature;
import cadkit.threads.ThreadSpec;
import materia.project.ThreadSpecData;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;

/** Codecs for CadKit's wire, sweep, loft, offset, shell, projection, pattern and hole features. */
class ModelingFeatureTypes {
  public static function codecs():Array<FeatureCodec> return [
    new WireCodec(),
    new PolylineCodec(),
    new LoftCodec(),
    new SweepCodec(),
    new OffsetCodec(),
    new ShellCodec(),
    new DraftCodec(),
    new ProjectCodec(),
    new GridCodec(),
    new LinearPatternCodec(),
    new PolarPatternCodec(),
    new HoleCodec()
  ];
}

/** Shared parts: no owned references, the row named by the type. */
private class ModelingCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw new ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw new ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw new ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class WireCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "wire";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var wire = feature as? WireFeature
      ?? throw new ParametricError('expected wire feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(wire.source))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new WireFeature(context.feature(context.integer(data, "source")));
}

private class PolylineCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "polyline";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? PolylineFeature
      ?? throw new ParametricError('expected polyline feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("points", JsonValue.List([for (point in value.points())
        JsonValue.Object(context.encodeVector(point))])),
      new JsonField("closed", JsonValue.Bool(value.closed))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new PolylineFeature([for (point in context.array(data, "points")) context.decodeVector(point)],
      context.boolean(data, "closed"));
}

private class LoftCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "loft";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? LoftFeature
      ?? throw new ParametricError('expected loft feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("sections", JsonValue.List([for (section in value.dependencyFeatures())
        JsonValue.Integer(Int64.ofInt(context.featureId(section)))])),
      new JsonField("ruled", JsonValue.Bool(value.ruled))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new LoftFeature([for (id in context.array(data, "sections"))
      context.feature(context.integerValue(id, "sections"))],
      context.boolean(data, "ruled"));
}

private class SweepCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "sweep";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? SweepFeature
      ?? throw new ParametricError('expected sweep feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("profile", JsonValue.Integer(Int64.ofInt(context.featureId(value.profile)))),
      new JsonField("path", JsonValue.Integer(Int64.ofInt(context.featureId(value.path)))),
      new JsonField("pathEdge", context.encodeSelection(value.pathEdge))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new SweepFeature(context.feature(context.integer(data, "profile")),
      context.feature(context.integer(data, "path")),
      context.optionalField(data, "pathEdge") == null
      ? null : context.decodeSelection(context.field(data, "pathEdge")));
}

private class OffsetCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "offset";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? OffsetFeature
      ?? throw new ParametricError('expected offset feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("distance", JsonValue.Number(value.distance.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new OffsetFeature(context.feature(context.integer(data, "source")), context.number(data, "distance"));
}

private class DraftCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "draft";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? DraftFeature
      ?? throw new ParametricError('expected draft feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("selection", context.encodeSelection(value.selection)),
      new JsonField("pull", JsonValue.Object(context.encodeVector(value.pull))),
      new JsonField("offset", JsonValue.Number(value.offset.value)),
      new JsonField("angle", JsonValue.Number(value.angle.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new DraftFeature(context.feature(context.integer(data, "source")),
      context.decodeSelection(context.field(data, "selection")),
      context.decodeVector(context.field(data, "pull")), context.number(data, "offset"), context.number(data, "angle"));
}

private class ShellCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "shell";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? ShellFeature
      ?? throw new ParametricError('expected shell feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("thickness", JsonValue.Number(value.thickness.value)),
      new JsonField("selection", context.encodeSelection(value.selection))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new ShellFeature(context.feature(context.integer(data, "source")), context.number(data, "thickness"),
      context.decodeSelection(context.field(data, "selection")));
}

private class ProjectCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "project";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? ProjectFeature
      ?? throw new ParametricError('expected project feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(value.target)))),
      new JsonField("direction",
        JsonValue.Object(context.encodeVector(new Vector(value.x.value, value.y.value, value.z.value))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new ProjectFeature(context.feature(context.integer(data, "source")),
      context.feature(context.integer(data, "target")),
      context.decodeVector(context.field(data, "direction")));
}

private class GridCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "grid";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? GridFeature
      ?? throw new ParametricError('expected grid feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("columns", JsonValue.Integer(Int64.ofInt(value.columns))),
      new JsonField("rows", JsonValue.Integer(Int64.ofInt(value.rows))),
      new JsonField("spacingX", JsonValue.Number(value.spacingX.value)),
      new JsonField("spacingY", JsonValue.Number(value.spacingY.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new GridFeature(context.feature(context.integer(data, "source")), context.integer(data, "columns"),
      context.integer(data, "rows"),
      context.number(data, "spacingX"), context.number(data, "spacingY"));
}

private class LinearPatternCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "linear-pattern";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? LinearPatternFeature
      ?? throw new ParametricError('expected linear-pattern feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("count", JsonValue.Number(value.count.value)),
      new JsonField("spacing", JsonValue.Number(value.spacing.value)),
      new JsonField("direction", JsonValue.Object(context.encodeVector(value.direction))),
      new JsonField("secondCount", JsonValue.Number(value.secondCount.value)),
      new JsonField("secondSpacing", JsonValue.Number(value.secondSpacing.value)),
      new JsonField("secondDirection", value.secondDirection == null ? JsonValue.Null
        : JsonValue.Object(context.encodeVector(value.secondDirection)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    var second = context.optionalField(data, "secondDirection");
    return new LinearPatternFeature(context.feature(context.integer(data, "source")), context.number(data, "count"),
      context.number(data, "spacing"), context.decodeVector(context.field(data, "direction")),
      context.number(data, "secondCount"),
      context.number(data, "secondSpacing"), second == null ? null : context.decodeVector(second));
  }
}

private class PolarPatternCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "polar-pattern";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? PolarPatternFeature
      ?? throw new ParametricError('expected polar-pattern feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("count", JsonValue.Number(value.count.value)),
      new JsonField("radius", JsonValue.Number(value.radius.value)),
      new JsonField("startAngle", JsonValue.Number(value.startAngle.value)),
      new JsonField("angularSpan", JsonValue.Number(value.angularSpan.value)),
      new JsonField("axisOrigin", JsonValue.Object(context.encodeVector(value.axisOrigin))),
      new JsonField("axisDirection", JsonValue.Object(context.encodeVector(value.axisDirection))),
      new JsonField("radialDirection", JsonValue.Object(context.encodeVector(value.radialDirection))),
      new JsonField("orientInstances", JsonValue.Bool(value.orientInstances))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new PolarPatternFeature(context.feature(context.integer(data, "source")), context.number(data, "count"),
      context.number(data, "radius"), context.number(data, "angularSpan"),
      context.decodeVector(context.field(data, "axisOrigin")),
      context.decodeVector(context.field(data, "axisDirection")),
      context.decodeVector(context.field(data, "radialDirection")),
      context.boolean(data, "orientInstances"), context.number(data, "startAngle"));
}

private class HoleCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "hole";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? HoleFeature
      ?? throw new ParametricError('expected hole feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(value.target)))),
      new JsonField("selection", context.encodeSelection(value.selection)),
      new JsonField("xDirection", JsonValue.Object(context.encodeVector(value.xDirection))),
      new JsonField("offset", JsonValue.Number(value.offset)),
      new JsonField("flipped", JsonValue.Bool(value.flipped)),
      new JsonField("style", JsonValue.Text(value.style)),
      new JsonField("mode", JsonValue.Text(value.mode)),
      new JsonField("x", JsonValue.Number(value.x.value)),
      new JsonField("y", JsonValue.Number(value.y.value)),
      new JsonField("diameter", JsonValue.Number(value.diameter.value)),
      new JsonField("depth", JsonValue.Number(value.depth.value)),
      new JsonField("recessDiameter", JsonValue.Number(value.recessDiameter.value)),
      new JsonField("recessDepth", JsonValue.Number(value.recessDepth.value)),
      new JsonField("includedAngle", JsonValue.Number(value.includedAngle.value)),
      new JsonField("thread", value.thread == null ? JsonValue.Null
        : DocumentCodec.parseJsonValue(JsonWire.encode(value.thread.data()))),
      new JsonField("threadDepth", JsonValue.Number(value.threadDepth.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    if (!context.has(data, "thread")) throw new ParametricError("document field is missing: thread");
    var rawThread = context.optionalField(data, "thread");
    var thread:Null<ThreadSpecData> = rawThread == null
      ? null : switch JsonWire.decode<ThreadSpecData>(DocumentCodec.wireText(rawThread)) {
        case Ok(value): value;
        case Err(error): throw new ParametricError('document field is invalid: thread ($error)');
      }
    return new HoleFeature(context.feature(context.integer(data, "target")),
      context.decodeSelection(context.field(data, "selection")),
      context.decodeVector(context.field(data, "xDirection")), context.string(data, "style"),
      context.string(data, "mode"),
      context.number(data, "x"), context.number(data, "y"), context.number(data, "diameter"),
      context.number(data, "depth"),
      context.number(data, "recessDiameter"), context.number(data, "recessDepth"), context.number(data, "offset"),
      context.boolean(data, "flipped"), context.number(data, "includedAngle"),
      thread == null ? null : ThreadSpec.fromData(thread),
      context.number(data, "threadDepth"));
  }
}
