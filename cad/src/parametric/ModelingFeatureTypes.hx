package materia.cad.parametric;

import materia.cad.modeling.Vector;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.DraftFeature;
import materia.cad.parametric.features.GridFeature;
import materia.cad.parametric.features.HoleFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.parametric.features.OffsetFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.PolylineFeature;
import materia.cad.parametric.features.ProjectFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.SweepFeature;
import materia.cad.parametric.features.WireFeature;
import materia.cad.threads.ThreadSpec;
import materia.project.ThreadSpecData;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;

/** Codecs for CadKit's wire, sweep, loft, offset, shell, projection, pattern and hole features. */
class ModelingFeatureTypes {
  public static function codecs():Array<FeatureCodec> return [
    WireCodec(),
    PolylineCodec(),
    LoftCodec(),
    SweepCodec(),
    OffsetCodec(),
    ShellCodec(),
    DraftCodec(),
    ProjectCodec(),
    GridCodec(),
    LinearPatternCodec(),
    PolarPatternCodec(),
    HoleCodec()
  ];
}

/** Shared parts: no owned references, the row named by the type. */
private class ModelingCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class WireCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "wire";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final wire = feature as? WireFeature
      ?? throw ParametricError('expected wire feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(wire.source))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return WireFeature(context.feature(context.integer(data, "source")));
}

private class PolylineCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "polyline";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? PolylineFeature
      ?? throw ParametricError('expected polyline feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("points", JsonValue.List([for (point in value.points())
        JsonValue.Object(context.encodeVector(point))])),
      JsonField("closed", JsonValue.Bool(value.closed))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return PolylineFeature([for (point in context.array(data, "points")) context.decodeVector(point)],
      context.boolean(data, "closed"));
}

private class LoftCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "loft";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? LoftFeature
      ?? throw ParametricError('expected loft feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("sections", JsonValue.List([for (section in value.sectionFeatures())
        JsonValue.Integer(Int64.ofInt(context.featureId(section)))])),
      JsonField("ruled", JsonValue.Bool(value.ruled)),
      JsonField("spine",
        value.spine == null ? JsonValue.Null : JsonValue.Integer(Int64.ofInt(context.featureId(value.spine))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final sections = [for (id in context.array(data, "sections"))
      context.feature(context.integerValue(id, "sections"))];
    final id = context.optionalField(data, "spine");
    final spine = id == null ? null
      : context.feature(context.integerValue(id, "spine")) as? ConstrainedSketchFeature
      ?? throw ParametricError("a loft's spine must be an open path");
    return LoftFeature(sections, context.boolean(data, "ruled"), spine);
  }
}

private class SweepCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "sweep";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? SweepFeature
      ?? throw ParametricError('expected sweep feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("profile", JsonValue.Integer(Int64.ofInt(context.featureId(value.profile)))),
      JsonField("path", JsonValue.Integer(Int64.ofInt(context.featureId(value.path)))),
      JsonField("pathEdge", context.encodeSelection(value.pathEdge))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return SweepFeature(context.feature(context.integer(data, "profile")),
      context.feature(context.integer(data, "path")),
      context.optionalField(data, "pathEdge") == null
      ? null : context.decodeSelection(context.field(data, "pathEdge")));
}

private class OffsetCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "offset";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? OffsetFeature
      ?? throw ParametricError('expected offset feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("distance", JsonValue.Number(value.distance.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return OffsetFeature(context.feature(context.integer(data, "source")), context.number(data, "distance"));
}

private class DraftCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "draft";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? DraftFeature
      ?? throw ParametricError('expected draft feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("selection", context.encodeSelection(value.selection)),
      JsonField("pull", JsonValue.Object(context.encodeVector(value.pull))),
      JsonField("offset", JsonValue.Number(value.offset.value)),
      JsonField("angle", JsonValue.Number(value.angle.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return DraftFeature(context.feature(context.integer(data, "source")),
      context.decodeSelection(context.field(data, "selection")),
      context.decodeVector(context.field(data, "pull")), context.number(data, "offset"), context.number(data, "angle"));
}

private class ShellCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "shell";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? ShellFeature
      ?? throw ParametricError('expected shell feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("thickness", JsonValue.Number(value.thickness.value)),
      JsonField("selection", context.encodeSelection(value.selection))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return ShellFeature(context.feature(context.integer(data, "source")), context.number(data, "thickness"),
      context.decodeSelection(context.field(data, "selection")));
}

private class ProjectCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "project";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? ProjectFeature
      ?? throw ParametricError('expected project feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(value.target)))),
      JsonField("direction",
        JsonValue.Object(context.encodeVector(Vector(value.x.value, value.y.value, value.z.value))))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return ProjectFeature(context.feature(context.integer(data, "source")),
      context.feature(context.integer(data, "target")),
      context.decodeVector(context.field(data, "direction")));
}

private class GridCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "grid";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? GridFeature
      ?? throw ParametricError('expected grid feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("columns", JsonValue.Integer(Int64.ofInt(value.columns))),
      JsonField("rows", JsonValue.Integer(Int64.ofInt(value.rows))),
      JsonField("spacingX", JsonValue.Number(value.spacingX.value)),
      JsonField("spacingY", JsonValue.Number(value.spacingY.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return GridFeature(context.feature(context.integer(data, "source")), context.integer(data, "columns"),
      context.integer(data, "rows"),
      context.number(data, "spacingX"), context.number(data, "spacingY"));
}

private class LinearPatternCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "linear-pattern";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? LinearPatternFeature
      ?? throw ParametricError('expected linear-pattern feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("count", JsonValue.Number(value.count.value)),
      JsonField("spacing", JsonValue.Number(value.spacing.value)),
      JsonField("direction", JsonValue.Object(context.encodeVector(value.direction))),
      JsonField("secondCount", JsonValue.Number(value.secondCount.value)),
      JsonField("secondSpacing", JsonValue.Number(value.secondSpacing.value)),
      JsonField("secondDirection", value.secondDirection == null ? JsonValue.Null
        : JsonValue.Object(context.encodeVector(value.secondDirection)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final second = context.optionalField(data, "secondDirection");
    return LinearPatternFeature(context.feature(context.integer(data, "source")), context.number(data, "count"),
      context.number(data, "spacing"), context.decodeVector(context.field(data, "direction")),
      context.number(data, "secondCount"),
      context.number(data, "secondSpacing"), second == null ? null : context.decodeVector(second));
  }
}

private class PolarPatternCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "polar-pattern";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? PolarPatternFeature
      ?? throw ParametricError('expected polar-pattern feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("count", JsonValue.Number(value.count.value)),
      JsonField("radius", JsonValue.Number(value.radius.value)),
      JsonField("startAngle", JsonValue.Number(value.startAngle.value)),
      JsonField("angularSpan", JsonValue.Number(value.angularSpan.value)),
      JsonField("axisOrigin", JsonValue.Object(context.encodeVector(value.axisOrigin))),
      JsonField("axisDirection", JsonValue.Object(context.encodeVector(value.axisDirection))),
      JsonField("radialDirection", JsonValue.Object(context.encodeVector(value.radialDirection))),
      JsonField("orientInstances", JsonValue.Bool(value.orientInstances))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return PolarPatternFeature(context.feature(context.integer(data, "source")), context.number(data, "count"),
      context.number(data, "radius"), context.number(data, "angularSpan"), {
        origin: context.decodeVector(context.field(data, "axisOrigin")),
        direction: context.decodeVector(context.field(data, "axisDirection")),
        radialDirection: context.decodeVector(context.field(data, "radialDirection")),
        orientInstances: context.boolean(data, "orientInstances"),
        startAngle: context.number(data, "startAngle")
      });
}

private class HoleCodec extends ModelingCodec {
  public function new() super();

  override public function type():String return "hole";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? HoleFeature
      ?? throw ParametricError('expected hole feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(value.target)))),
      JsonField("selection", context.encodeSelection(value.selection)),
      JsonField("xDirection", JsonValue.Object(context.encodeVector(value.xDirection))),
      JsonField("offset", JsonValue.Number(value.offset)),
      JsonField("flipped", JsonValue.Bool(value.flipped)),
      JsonField("style", JsonValue.Text(value.style)),
      JsonField("mode", JsonValue.Text(value.mode)),
      JsonField("x", JsonValue.Number(value.x.value)),
      JsonField("y", JsonValue.Number(value.y.value)),
      JsonField("diameter", JsonValue.Number(value.diameter.value)),
      JsonField("depth", JsonValue.Number(value.depth.value)),
      JsonField("recessDiameter", JsonValue.Number(value.recessDiameter.value)),
      JsonField("recessDepth", JsonValue.Number(value.recessDepth.value)),
      JsonField("includedAngle", JsonValue.Number(value.includedAngle.value)),
      JsonField("thread", value.thread == null ? JsonValue.Null
        : DocumentCodec.parseJsonValue(JsonWire.encode(value.thread.data()))),
      JsonField("threadDepth", JsonValue.Number(value.threadDepth.value))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    if (!context.has(data, "thread")) throw ParametricError("document field is missing: thread");
    final rawThread = context.optionalField(data, "thread");
    final thread:Null<ThreadSpecData> = rawThread == null
      ? null : switch JsonWire.decode<ThreadSpecData>(DocumentCodec.wireText(rawThread)) {
        case Ok(value): value;
        case Err(error): throw ParametricError('document field is invalid: thread ($error)');
      }
    return HoleFeature(context.feature(context.integer(data, "target")),
      {
        selection: context.decodeSelection(context.field(data, "selection")),
        xDirection: context.decodeVector(context.field(data, "xDirection")),
        x: context.number(data, "x"),
        y: context.number(data, "y"),
        offset: context.number(data, "offset"),
        flipped: context.boolean(data, "flipped")
      },
      context.string(data, "style"),
      context.string(data, "mode"),
      context.number(data, "diameter"),
      {
        depth: context.number(data, "depth"),
        recessDiameter: context.number(data, "recessDiameter"),
        recessDepth: context.number(data, "recessDepth"),
        includedAngle: context.number(data, "includedAngle"),
        thread: thread == null ? null : ThreadSpec.fromData(thread),
        threadDepth: context.number(data, "threadDepth")
      });
  }
}
