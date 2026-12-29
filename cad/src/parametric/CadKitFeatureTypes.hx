package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BoxBetweenFeature;
import materia.cad.parametric.features.CutAllFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.FaceDetailFeature;
import materia.cad.parametric.features.FaceDetailFeature.FaceDetail;
import materia.cad.parametric.features.HolesFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.PolygonFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.ProfileFeature.ProfileDimension;
import materia.cad.parametric.features.ProfileFeature.ProfileEdge;
import materia.cad.parametric.features.SphereFeature;
import materia.cad.parametric.features.StrokeTextFeature;
import materia.cad.parametric.features.UnionAllFeature;
import materia.cad.threads.SurfaceDetail;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.WireFailure;

/**
 * The feature types CadKit itself adds through `FeatureTypeRegistry`: everything new goes this way, so a type is one class
 * and one codec, not a branch in `DocumentCodec`. `FeatureTypeRegistry` registers this list before its first lookup; other
 * packages register their own types explicitly.
 */
class CadKitFeatureTypes {
  /** Registers CadKit's built-in non-sheet-metal feature codecs lazily with `FeatureTypeRegistry`. */
  public static function register():Void {
    FeatureTypeRegistry.registerProvider("cadkit", codecs);
  }

  public static function codecs():Array<FeatureCodec> {
    final list:Array<FeatureCodec> = [
      PlaceCodec(),
      BlockCodec(),
      PolygonCodec(),
      ProfileCodec(),
      BoxBetweenCodec(),
      CylinderAlongCodec(),
      SphereCodec(),
      UnionAllCodec(),
      CutAllCodec(),
      HolesCodec(),
      StrokeTextCodec(),
      FaceDetailCodec()
    ];
    for (codec in ModelingFeatureTypes.codecs()) list.push(codec);
    for (codec in SolidFeatureTypes.codecs()) list.push(codec);
    return list;
  }
}

/** Shared parts: no owned references, the row named by the type. */
private class CoreCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class PlaceCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "place";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final place = feature as? PlaceFeature
      ?? throw ParametricError('expected place feature, got ${feature.serializationType()}');
    final fields:Array<JsonField> = [
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(place.source)))),
      JsonField("x", JsonValue.Number(place.x.value)),
      JsonField("y", JsonValue.Number(place.y.value)),
      JsonField("z", JsonValue.Number(place.z.value)),
      JsonField("xDirection", JsonValue.Object(context.encodeVector(place.xDirection))),
      JsonField("normal", JsonValue.Object(context.encodeVector(place.normal)))
    ];
    if (place.datum != null) {
      fields.push(JsonField("datum",
        JsonValue.Object(context.encodeElementReference(place.datum))));
    }
    return JsonObject.of(fields);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final datum = context.optionalField(data, "datum");
    return PlaceFeature(context.feature(context.integer(data, "source")),
      Plane(Vector(context.number(data, "x"), context.number(data, "y"), context.number(data, "z")),
      context.decodeVector(context.field(data, "xDirection")), context.decodeVector(context.field(data, "normal"))),
      datum == null ? null : context.decodeElementReference(datum));
  }
}

private class PolygonCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "polygon";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final polygon = feature as? PolygonFeature
      ?? throw ParametricError('expected polygon feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("points", JsonValue.List([for (p in polygon.points) JsonValue.Object(JsonObject.of([
        JsonField("x", JsonValue.Number(p.x)),
        JsonField("y", JsonValue.Number(p.y))
      ]))])),
      JsonField("origin", JsonValue.Object(context.encodeVector(polygon.plane.origin))),
      JsonField("xDirection", JsonValue.Object(context.encodeVector(polygon.plane.xDirection))),
      JsonField("normal", JsonValue.Object(context.encodeVector(polygon.plane.normal)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return PolygonFeature([for (item in context.array(data, "points")) {
      final p = context.requireObject(item, "points");
      Vector(context.number(p, "x"), context.number(p, "y"), 0);
    }],
      Plane(context.decodeVector(context.field(data, "origin")),
      context.decodeVector(context.field(data, "xDirection")),
      context.decodeVector(context.field(data, "normal"))));
}

private class ProfileCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "profile";

  static function point2(x:Float, y:Float):JsonValue
    return JsonValue.Object(JsonObject.of([
      JsonField("x", JsonValue.Number(x)),
      JsonField("y", JsonValue.Number(y))
    ]));

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final profile = feature as? ProfileFeature
      ?? throw ParametricError('expected profile feature, got ${feature.serializationType()}');
    final edges:Array<JsonValue> = [for (edge in profile.edges) switch edge.edge {
      case Straight(from, to):
        JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(edge.name)),
          JsonField("kind", JsonValue.Text("line")),
          JsonField("from", point2(from.x, from.y)),
          JsonField("to", point2(to.x, to.y))
        ]));
      case Arc(centre, radius, start, end, clockwise):
        JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(edge.name)),
          JsonField("kind", JsonValue.Text("arc")),
          JsonField("centre", point2(centre.x, centre.y)),
          JsonField("radius", JsonValue.Number(radius)),
          JsonField("start", JsonValue.Number(start)),
          JsonField("end", JsonValue.Number(end)),
          JsonField("clockwise", JsonValue.Bool(clockwise))
        ]));
      case Spline(points):
        JsonValue.Object(JsonObject.of([
          JsonField("name", JsonValue.Text(edge.name)),
          JsonField("kind", JsonValue.Text("spline")),
          JsonField("points", JsonValue.List([for (point in points) point2(point.x, point.y)]))
        ]));
      case Named(_, _):
        throw ParametricError('profile edge "${edge.name}" is named twice');
    }];
    final dimensions:Array<JsonValue> = [for (dimension in profile.dimensions) JsonValue.Object(JsonObject.of([
      JsonField("name", JsonValue.Text(dimension.name)),
      JsonField("value", JsonValue.Number(dimension.value))
    ]))];
    return JsonObject.of([
      JsonField("edges", JsonValue.List(edges)),
      JsonField("dimensions", JsonValue.List(dimensions)),
      JsonField("origin", JsonValue.Object(context.encodeVector(profile.plane.origin))),
      JsonField("xDirection", JsonValue.Object(context.encodeVector(profile.plane.xDirection))),
      JsonField("normal", JsonValue.Object(context.encodeVector(profile.plane.normal)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    function at(value:JsonValue):Vector {
      final obj = context.requireObject(value, "point");
      return Vector(context.number(obj, "x"), context.number(obj, "y"), 0);
    }
    final edges:Array<ProfileEdge> = [for (rawRow in context.array(data, "edges")) {
      final row = context.requireObject(rawRow, "edges");
      final name = context.string(row, "name");
      Named(name, switch context.string(row, "kind") {
        case "line": Straight(at(context.field(row, "from")), at(context.field(row, "to")));
        case "arc": Arc(at(context.field(row, "centre")), context.number(row, "radius"), context.number(row, "start"),
          context.number(row, "end"),
          context.boolean(row, "clockwise"));
        case "spline": Spline([for (point in context.array(row, "points")) at(point)]);
        case other: throw ParametricError('unknown profile edge "$other"');
      });
    }];
    final dimensions:Array<ProfileDimension> = [for (rawRow in context.array(data, "dimensions")) {
      final row = context.requireObject(rawRow, "dimensions");
      {
        name: context.string(row, "name"),
        value: context.number(row, "value")
      };
    }];
    return ProfileFeature(edges, Plane(context.decodeVector(context.field(data, "origin")),
      context.decodeVector(context.field(data, "xDirection")), context.decodeVector(context.field(data, "normal"))),
      dimensions);
  }
}

private class BlockCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "block";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final block = feature as? BlockFeature
      ?? throw ParametricError('expected block feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("x", JsonValue.Number(block.x.value)),
      JsonField("y", JsonValue.Number(block.y.value)),
      JsonField("z", JsonValue.Number(block.z.value)),
      JsonField("align", JsonValue.List([for (a in block.align) JsonValue.Text(a)]))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return BlockFeature(context.number(data, "x"), context.number(data, "y"), context.number(data, "z"),
      [for (a in context.array(data, "align")) context.stringValue(a, "align")]);
}

private class BoxBetweenCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "box-between";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final box = feature as? BoxBetweenFeature
      ?? throw ParametricError('expected box-between feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("x0", JsonValue.Number(box.x0.value)),
      JsonField("x1", JsonValue.Number(box.x1.value)),
      JsonField("y0", JsonValue.Number(box.y0.value)),
      JsonField("y1", JsonValue.Number(box.y1.value)),
      JsonField("z0", JsonValue.Number(box.z0.value)),
      JsonField("z1", JsonValue.Number(box.z1.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return BoxBetweenFeature(context.number(data, "x0"),
    context.number(data, "x1"), context.number(data, "y0"), context.number(data, "y1"),
    context.number(data, "z0"), context.number(data, "z1"));
}

private class CylinderAlongCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "cylinder-along";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final cylinder = feature as? CylinderAlongFeature
      ?? throw ParametricError('expected cylinder-along feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("origin", JsonValue.Object(context.encodeVector(cylinder.origin))),
      JsonField("axis", JsonValue.Object(context.encodeVector(cylinder.axis))),
      JsonField("radius", JsonValue.Number(cylinder.radius.value)),
      JsonField("from", JsonValue.Number(cylinder.from.value)),
      JsonField("to", JsonValue.Number(cylinder.to.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return CylinderAlongFeature(context.decodeVector(context.field(data,
    "origin")), context.decodeVector(context.field(data, "axis")), context.number(data, "radius"),
    context.number(data, "from"), context.number(data, "to"));
}

private class SphereCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "sphere";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final sphere = feature as? SphereFeature
      ?? throw ParametricError('expected sphere feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("centre", JsonValue.Object(context.encodeVector(sphere.centre))),
      JsonField("radius", JsonValue.Number(sphere.radius.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return SphereFeature(context.decodeVector(context.field(data, "centre")),
    context.number(data, "radius"));
}

private class UnionAllCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "union-all";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final union = feature as? UnionAllFeature
      ?? throw ParametricError('expected union-all feature, got ${feature.serializationType()}');
    final fields = [
      JsonField("parts",
        JsonValue.List([for (part in union.parts) JsonValue.Integer(Int64.ofInt(context.featureId(part)))]))
    ];
    if (union.refine) fields.push(JsonField("refine", JsonValue.Bool(true)));
    return JsonObject.of(fields);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return UnionAllFeature([for (id in context.array(data, "parts"))
      context.feature(context.integerValue(id, "parts"))], context.optionalBool(data, "refine"));
}

private class CutAllCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "cut-all";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final cut = feature as? CutAllFeature
      ?? throw ParametricError('expected cut-all feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(cut.target)))),
      JsonField("tools",
        JsonValue.List([for (tool in cut.tools) JsonValue.Integer(Int64.ofInt(context.featureId(tool)))]))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return CutAllFeature(context.feature(context.integer(data, "target")),
      [for (id in context.array(data, "tools")) context.feature(context.integerValue(id, "tools"))]);
}

private class HolesCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "holes";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final drilled = feature as? HolesFeature
      ?? throw ParametricError('expected holes feature, got ${feature.serializationType()}');
    final specs:Array<HoleSpec> = drilled.holes;
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(drilled.source)))),
      JsonField("holes", DocumentCodec.parseJsonValue(JsonWire.encode(specs)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final specs:Array<HoleSpec> = switch JsonWire.decode<Array<HoleSpec>>(DocumentCodec.wireText(context.field(data,
      "holes"))) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    return HolesFeature(context.feature(context.integer(data, "source")), specs);
  }
}

private class StrokeTextCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "stroke-text";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final text = feature as? StrokeTextFeature
      ?? throw ParametricError('expected stroke-text feature, got ${feature.serializationType()}');
    return JsonObject.of([
      JsonField("text", JsonValue.Text(text.text)),
      JsonField("height", JsonValue.Number(text.height.value)),
      JsonField("stroke", JsonValue.Number(text.stroke.value)),
      JsonField("z0", JsonValue.Number(text.z0.value)),
      JsonField("z1", JsonValue.Number(text.z1.value)),
      JsonField("mirror", JsonValue.Bool(text.mirror)),
      JsonField("x", JsonValue.Number(text.x.value)),
      JsonField("y", JsonValue.Number(text.y.value)),
      JsonField("rotation", JsonValue.Number(text.rotation.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return StrokeTextFeature(context.string(data, "text"),
    context.number(data, "height"), context.number(data, "stroke"), context.number(data, "z0"),
    context.number(data, "z1"), {
      mirror: context.optionalBool(data, "mirror", false),
      x: context.number(data, "x"),
      y: context.number(data, "y"),
      rotation: context.number(data, "rotation")
    });
}

private class FaceDetailCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "face-detail";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? FaceDetailFeature
      ?? throw ParametricError('expected face-detail feature, got ${feature.serializationType()}');
    final detail:JsonValue = switch value.detail {
      case Thread(spec, start, length, offset):
        JsonValue.Object(JsonObject.of([
          JsonField("kind", JsonValue.Text("thread")),
          JsonField("thread", DocumentCodec.parseJsonValue(JsonWire.encode(spec.data()))),
          JsonField("start", JsonValue.Text(start == AxisMinimum ? "minimum" : "maximum")),
          JsonField("length", length == null ? JsonValue.Null : JsonValue.Number(length)),
          JsonField("offset", JsonValue.Number(offset))
        ]));
      case Surface(Knurl(teeth, depth)):
        JsonValue.Object(JsonObject.of([
          JsonField("kind", JsonValue.Text("knurl")),
          JsonField("teeth", JsonValue.Integer(Int64.ofInt(teeth))),
          JsonField("depth", JsonValue.Number(depth))
        ]));
      case Surface(Graduation(divisions, every, slant, endRadius)):
        JsonValue.Object(JsonObject.of([
          JsonField("kind", JsonValue.Text("graduation")),
          JsonField("divisions", JsonValue.Integer(Int64.ofInt(divisions))),
          JsonField("every", JsonValue.Integer(Int64.ofInt(every))),
          JsonField("slant", JsonValue.Number(slant)),
          JsonField("endRadius", JsonValue.Number(endRadius))
        ]));
      case Surface(Display(spec)):
        JsonValue.Object(JsonObject.of([
          JsonField("kind", JsonValue.Text("display")),
          JsonField("width", JsonValue.Number(spec.width)),
          JsonField("height", JsonValue.Number(spec.height)),
          JsonField("offsetX", JsonValue.Number(spec.offsetX)),
          JsonField("offsetY", JsonValue.Number(spec.offsetY)),
          JsonField("source", JsonValue.Text(spec.source)),
          JsonField("profile", JsonValue.Text(spec.profile)),
          JsonField("channel", JsonValue.Text(spec.channel)),
          JsonField("round", JsonValue.Bool(spec.round)),
          JsonField("bindings", JsonValue.List([for (binding in spec.bindings) JsonValue.Object(JsonObject.of([
            JsonField("signal", JsonValue.Text(binding.signal)),
            JsonField("joint", JsonValue.Text(binding.joint))
          ]))]))
        ]));
    };
    return JsonObject.of([
      JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      JsonField("face", JsonValue.Text(value.face)),
      JsonField("detail", detail)
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    final d = context.object(data, "detail");
    final detail:FaceDetail = switch context.string(d, "kind") {
      case "thread":
        final length = context.optionalNumber(d, "length");
        final threadData:materia.project.ThreadSpecData =
          switch JsonWire.decode<materia.project.ThreadSpecData>(DocumentCodec.wireText(context.field(d, "thread"))) {
            case Ok(value): value;
            case Err(error): throw WireFailure(error);
          };
        Thread(ThreadSpec.fromData(threadData),
          context.string(d, "start") == "minimum" ? AxisMinimum : AxisMaximum, length, context.number(d, "offset"));
      case "knurl":
        Surface(Knurl(context.integer(d, "teeth"), context.number(d, "depth")));
      case "graduation":
        Surface(Graduation(context.integer(d, "divisions"), context.integer(d, "every"), context.number(d, "slant"),
          context.number(d, "endRadius")));
      case "display":
        final rows = context.array(d, "bindings");
        Surface(Display(materia.cad.threads.SurfaceDetail.DisplaySpec(context.number(d, "width"),
          context.number(d, "height"),
          context.string(d, "source"),
          context.string(d, "profile"),
          [for (rawRow in rows) {
            final row = context.requireObject(rawRow, "bindings");
            materia.cad.threads.SurfaceDetail.DisplayBinding(context.string(row, "signal"),
              context.string(row, "joint"));
          }],
            {
              offsetX: context.number(d, "offsetX"),
              offsetY: context.number(d, "offsetY"),
              channel: context.string(d, "channel"),
              round: context.boolean(d, "round")
            })));
      case other:
        throw ParametricError('unknown face detail "$other"');
    };
    return FaceDetailFeature(context.feature(context.integer(data, "source")), context.string(data, "face"),
      detail);
  }
}
