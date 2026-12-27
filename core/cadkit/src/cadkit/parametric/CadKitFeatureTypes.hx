package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BoxBetweenFeature;
import cadkit.parametric.features.CutAllFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.FaceDetailFeature;
import cadkit.parametric.features.FaceDetailFeature.FaceDetail;
import cadkit.parametric.features.HolesFeature;
import cadkit.parametric.features.PlaceFeature;
import cadkit.parametric.features.PolygonFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileDimension;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.SphereFeature;
import cadkit.parametric.features.StrokeTextFeature;
import cadkit.parametric.features.UnionAllFeature;
import cadkit.threads.SurfaceDetail;
import cadkit.threads.ThreadSpec;
import cadkit.threads.ThreadedFace.ThreadStart;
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
    var list:Array<FeatureCodec> = [
      new PlaceCodec(),
      new BlockCodec(),
      new PolygonCodec(),
      new ProfileCodec(),
      new BoxBetweenCodec(),
      new CylinderAlongCodec(),
      new SphereCodec(),
      new UnionAllCodec(),
      new CutAllCodec(),
      new HolesCodec(),
      new StrokeTextCodec(),
      new FaceDetailCodec()
    ];
    for (codec in ModelingFeatureTypes.codecs()) list.push(codec);
    for (codec in SolidFeatureTypes.codecs()) list.push(codec);
    return list;
  }
}

/** Shared parts: no owned references, the row named by the type. */
private class CoreCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw new ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw new ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw new ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class PlaceCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "place";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var place = feature as? PlaceFeature
      ?? throw new ParametricError('expected place feature, got ${feature.serializationType()}');
    var fields:Array<JsonField> = [
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(place.source)))),
      new JsonField("x", JsonValue.Number(place.x.value)),
      new JsonField("y", JsonValue.Number(place.y.value)),
      new JsonField("z", JsonValue.Number(place.z.value)),
      new JsonField("xDirection", JsonValue.Object(context.encodeVector(place.xDirection))),
      new JsonField("normal", JsonValue.Object(context.encodeVector(place.normal)))
    ];
    if (place.datum != null) {
      fields.push(new JsonField("datum",
        JsonValue.Object(context.encodeElementReference(place.datum))));
    }
    return JsonObject.of(fields);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    var datum = context.optionalField(data, "datum");
    return new PlaceFeature(context.feature(context.integer(data, "source")),
      new Plane(new Vector(context.number(data, "x"), context.number(data, "y"), context.number(data, "z")),
      context.decodeVector(context.field(data, "xDirection")), context.decodeVector(context.field(data, "normal"))),
      datum == null ? null : context.decodeElementReference(datum));
  }
}

private class PolygonCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "polygon";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var polygon = feature as? PolygonFeature
      ?? throw new ParametricError('expected polygon feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("points", JsonValue.List([for (p in polygon.points) JsonValue.Object(JsonObject.of([
        new JsonField("x", JsonValue.Number(p.x)),
        new JsonField("y", JsonValue.Number(p.y))
      ]))])),
      new JsonField("origin", JsonValue.Object(context.encodeVector(polygon.plane.origin))),
      new JsonField("xDirection", JsonValue.Object(context.encodeVector(polygon.plane.xDirection))),
      new JsonField("normal", JsonValue.Object(context.encodeVector(polygon.plane.normal)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new PolygonFeature([for (item in context.array(data, "points")) {
      var p = context.requireObject(item, "points");
      new Vector(context.number(p, "x"), context.number(p, "y"), 0);
    }],
      new Plane(context.decodeVector(context.field(data, "origin")),
      context.decodeVector(context.field(data, "xDirection")),
      context.decodeVector(context.field(data, "normal"))));
}

private class ProfileCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "profile";

  static function point2(x:Float, y:Float):JsonValue
    return JsonValue.Object(JsonObject.of([
      new JsonField("x", JsonValue.Number(x)),
      new JsonField("y", JsonValue.Number(y))
    ]));

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var profile = feature as? ProfileFeature
      ?? throw new ParametricError('expected profile feature, got ${feature.serializationType()}');
    var edges:Array<JsonValue> = [for (edge in profile.edges) switch edge.edge {
      case Straight(from, to):
        JsonValue.Object(JsonObject.of([
          new JsonField("name", JsonValue.Text(edge.name)),
          new JsonField("kind", JsonValue.Text("line")),
          new JsonField("from", point2(from.x, from.y)),
          new JsonField("to", point2(to.x, to.y))
        ]));
      case Arc(centre, radius, start, end, clockwise):
        JsonValue.Object(JsonObject.of([
          new JsonField("name", JsonValue.Text(edge.name)),
          new JsonField("kind", JsonValue.Text("arc")),
          new JsonField("centre", point2(centre.x, centre.y)),
          new JsonField("radius", JsonValue.Number(radius)),
          new JsonField("start", JsonValue.Number(start)),
          new JsonField("end", JsonValue.Number(end)),
          new JsonField("clockwise", JsonValue.Bool(clockwise))
        ]));
      case Spline(points):
        JsonValue.Object(JsonObject.of([
          new JsonField("name", JsonValue.Text(edge.name)),
          new JsonField("kind", JsonValue.Text("spline")),
          new JsonField("points", JsonValue.List([for (point in points) point2(point.x, point.y)]))
        ]));
      case Named(_, _):
        throw new ParametricError('profile edge "${edge.name}" is named twice');
    }];
    var dimensions:Array<JsonValue> = [for (dimension in profile.dimensions) JsonValue.Object(JsonObject.of([
      new JsonField("name", JsonValue.Text(dimension.name)),
      new JsonField("value", JsonValue.Number(dimension.value))
    ]))];
    return JsonObject.of([
      new JsonField("edges", JsonValue.List(edges)),
      new JsonField("dimensions", JsonValue.List(dimensions)),
      new JsonField("origin", JsonValue.Object(context.encodeVector(profile.plane.origin))),
      new JsonField("xDirection", JsonValue.Object(context.encodeVector(profile.plane.xDirection))),
      new JsonField("normal", JsonValue.Object(context.encodeVector(profile.plane.normal)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    function at(value:JsonValue):Vector {
      var obj = context.requireObject(value, "point");
      return new Vector(context.number(obj, "x"), context.number(obj, "y"), 0);
    }
    var edges:Array<ProfileEdge> = [for (rawRow in context.array(data, "edges")) {
      var row = context.requireObject(rawRow, "edges");
      var name = context.string(row, "name");
      Named(name, switch context.string(row, "kind") {
        case "line": Straight(at(context.field(row, "from")), at(context.field(row, "to")));
        case "arc": Arc(at(context.field(row, "centre")), context.number(row, "radius"), context.number(row, "start"),
          context.number(row, "end"),
          context.boolean(row, "clockwise"));
        case "spline": Spline([for (point in context.array(row, "points")) at(point)]);
        case other: throw new ParametricError('unknown profile edge "$other"');
      });
    }];
    var dimensions:Array<ProfileDimension> = [for (rawRow in context.array(data, "dimensions")) {
      var row = context.requireObject(rawRow, "dimensions");
      {
        name: context.string(row, "name"),
        value: context.number(row, "value")
      };
    }];
    return new ProfileFeature(edges, new Plane(context.decodeVector(context.field(data, "origin")),
      context.decodeVector(context.field(data, "xDirection")), context.decodeVector(context.field(data, "normal"))),
      dimensions);
  }
}

private class BlockCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "block";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var block = feature as? BlockFeature
      ?? throw new ParametricError('expected block feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("x", JsonValue.Number(block.x.value)),
      new JsonField("y", JsonValue.Number(block.y.value)),
      new JsonField("z", JsonValue.Number(block.z.value)),
      new JsonField("align", JsonValue.List([for (a in block.align) JsonValue.Text(a)]))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new BlockFeature(context.number(data, "x"), context.number(data, "y"), context.number(data, "z"),
      [for (a in context.array(data, "align")) context.stringValue(a, "align")]);
}

private class BoxBetweenCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "box-between";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var box = feature as? BoxBetweenFeature
      ?? throw new ParametricError('expected box-between feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("x0", JsonValue.Number(box.x0.value)),
      new JsonField("x1", JsonValue.Number(box.x1.value)),
      new JsonField("y0", JsonValue.Number(box.y0.value)),
      new JsonField("y1", JsonValue.Number(box.y1.value)),
      new JsonField("z0", JsonValue.Number(box.z0.value)),
      new JsonField("z1", JsonValue.Number(box.z1.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return new BoxBetweenFeature(context.number(data, "x0"),
    context.number(data, "x1"), context.number(data, "y0"), context.number(data, "y1"),
    context.number(data, "z0"), context.number(data, "z1"));
}

private class CylinderAlongCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "cylinder-along";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var cylinder = feature as? CylinderAlongFeature
      ?? throw new ParametricError('expected cylinder-along feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("origin", JsonValue.Object(context.encodeVector(cylinder.origin))),
      new JsonField("axis", JsonValue.Object(context.encodeVector(cylinder.axis))),
      new JsonField("radius", JsonValue.Number(cylinder.radius.value)),
      new JsonField("from", JsonValue.Number(cylinder.from.value)),
      new JsonField("to", JsonValue.Number(cylinder.to.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return new CylinderAlongFeature(context.decodeVector(context.field(data,
    "origin")), context.decodeVector(context.field(data, "axis")), context.number(data, "radius"),
    context.number(data, "from"), context.number(data, "to"));
}

private class SphereCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "sphere";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var sphere = feature as? SphereFeature
      ?? throw new ParametricError('expected sphere feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("centre", JsonValue.Object(context.encodeVector(sphere.centre))),
      new JsonField("radius", JsonValue.Number(sphere.radius.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return new SphereFeature(context.decodeVector(context.field(data, "centre")),
    context.number(data, "radius"));
}

private class UnionAllCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "union-all";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var union = feature as? UnionAllFeature
      ?? throw new ParametricError('expected union-all feature, got ${feature.serializationType()}');
    final fields = [
      new JsonField("parts",
        JsonValue.List([for (part in union.parts) JsonValue.Integer(Int64.ofInt(context.featureId(part)))]))
    ];
    if (union.refine) fields.push(new JsonField("refine", JsonValue.Bool(true)));
    return JsonObject.of(fields);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new UnionAllFeature([for (id in context.array(data, "parts"))
      context.feature(context.integerValue(id, "parts"))], context.optionalBool(data, "refine"));
}

private class CutAllCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "cut-all";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var cut = feature as? CutAllFeature
      ?? throw new ParametricError('expected cut-all feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("target", JsonValue.Integer(Int64.ofInt(context.featureId(cut.target)))),
      new JsonField("tools",
        JsonValue.List([for (tool in cut.tools) JsonValue.Integer(Int64.ofInt(context.featureId(tool)))]))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    return new CutAllFeature(context.feature(context.integer(data, "target")),
      [for (id in context.array(data, "tools")) context.feature(context.integerValue(id, "tools"))]);
}

private class HolesCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "holes";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var drilled = feature as? HolesFeature
      ?? throw new ParametricError('expected holes feature, got ${feature.serializationType()}');
    var specs:Array<HoleSpec> = drilled.holes;
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(drilled.source)))),
      new JsonField("holes", DocumentCodec.parseJsonValue(JsonWire.encode(specs)))
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    var specs:Array<HoleSpec> = switch JsonWire.decode<Array<HoleSpec>>(DocumentCodec.wireText(context.field(data,
      "holes"))) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    return new HolesFeature(context.feature(context.integer(data, "source")), specs);
  }
}

private class StrokeTextCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "stroke-text";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var text = feature as? StrokeTextFeature
      ?? throw new ParametricError('expected stroke-text feature, got ${feature.serializationType()}');
    return JsonObject.of([
      new JsonField("text", JsonValue.Text(text.text)),
      new JsonField("height", JsonValue.Number(text.height.value)),
      new JsonField("stroke", JsonValue.Number(text.stroke.value)),
      new JsonField("z0", JsonValue.Number(text.z0.value)),
      new JsonField("z1", JsonValue.Number(text.z1.value)),
      new JsonField("mirror", JsonValue.Bool(text.mirror)),
      new JsonField("x", JsonValue.Number(text.x.value)),
      new JsonField("y", JsonValue.Number(text.y.value)),
      new JsonField("rotation", JsonValue.Number(text.rotation.value))
    ]);
  }

  override public function decode(data:JsonObject,
      context:FeatureCodecContext):Feature return new StrokeTextFeature(context.string(data, "text"),
    context.number(data, "height"), context.number(data, "stroke"), context.number(data, "z0"),
    context.number(data, "z1"), context.optionalBool(data, "mirror", false), context.number(data, "x"),
    context.number(data, "y"),
    context.number(data, "rotation"));
}

private class FaceDetailCodec extends CoreCodec {
  public function new() super();

  override public function type():String return "face-detail";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? FaceDetailFeature
      ?? throw new ParametricError('expected face-detail feature, got ${feature.serializationType()}');
    var detail:JsonValue = switch value.detail {
      case Thread(spec, start, length, offset):
        JsonValue.Object(JsonObject.of([
          new JsonField("kind", JsonValue.Text("thread")),
          new JsonField("thread", DocumentCodec.parseJsonValue(JsonWire.encode(spec.data()))),
          new JsonField("start", JsonValue.Text(start == AxisMinimum ? "minimum" : "maximum")),
          new JsonField("length", length == null ? JsonValue.Null : JsonValue.Number(length)),
          new JsonField("offset", JsonValue.Number(offset))
        ]));
      case Surface(Knurl(teeth, depth)):
        JsonValue.Object(JsonObject.of([
          new JsonField("kind", JsonValue.Text("knurl")),
          new JsonField("teeth", JsonValue.Integer(Int64.ofInt(teeth))),
          new JsonField("depth", JsonValue.Number(depth))
        ]));
      case Surface(Graduation(divisions, every, slant, endRadius)):
        JsonValue.Object(JsonObject.of([
          new JsonField("kind", JsonValue.Text("graduation")),
          new JsonField("divisions", JsonValue.Integer(Int64.ofInt(divisions))),
          new JsonField("every", JsonValue.Integer(Int64.ofInt(every))),
          new JsonField("slant", JsonValue.Number(slant)),
          new JsonField("endRadius", JsonValue.Number(endRadius))
        ]));
      case Surface(Display(spec)):
        JsonValue.Object(JsonObject.of([
          new JsonField("kind", JsonValue.Text("display")),
          new JsonField("width", JsonValue.Number(spec.width)),
          new JsonField("height", JsonValue.Number(spec.height)),
          new JsonField("offsetX", JsonValue.Number(spec.offsetX)),
          new JsonField("offsetY", JsonValue.Number(spec.offsetY)),
          new JsonField("source", JsonValue.Text(spec.source)),
          new JsonField("profile", JsonValue.Text(spec.profile)),
          new JsonField("channel", JsonValue.Text(spec.channel)),
          new JsonField("round", JsonValue.Bool(spec.round)),
          new JsonField("bindings", JsonValue.List([for (binding in spec.bindings) JsonValue.Object(JsonObject.of([
            new JsonField("signal", JsonValue.Text(binding.signal)),
            new JsonField("joint", JsonValue.Text(binding.joint))
          ]))]))
        ]));
    };
    return JsonObject.of([
      new JsonField("source", JsonValue.Integer(Int64.ofInt(context.featureId(value.source)))),
      new JsonField("face", JsonValue.Text(value.face)),
      new JsonField("detail", detail)
    ]);
  }

  override public function decode(data:JsonObject, context:FeatureCodecContext):Feature {
    var d = context.object(data, "detail");
    var detail:FaceDetail = switch context.string(d, "kind") {
      case "thread":
        var length = context.optionalNumber(d, "length");
        var threadData:materia.project.ThreadSpecData =
          switch JsonWire.decode<materia.project.ThreadSpecData>(DocumentCodec.wireText(context.field(d, "thread"))) {
            case Ok(value): value;
            case Err(error): throw new WireFailure(error);
          };
        Thread(ThreadSpec.fromData(threadData),
          context.string(d, "start") == "minimum" ? AxisMinimum : AxisMaximum, length, context.number(d, "offset"));
      case "knurl":
        Surface(Knurl(context.integer(d, "teeth"), context.number(d, "depth")));
      case "graduation":
        Surface(Graduation(context.integer(d, "divisions"), context.integer(d, "every"), context.number(d, "slant"),
          context.number(d, "endRadius")));
      case "display":
        var rows = context.array(d, "bindings");
        Surface(Display(new cadkit.threads.SurfaceDetail.DisplaySpec(context.number(d, "width"),
          context.number(d, "height"),
          context.number(d, "offsetX"), context.number(d, "offsetY"), context.string(d, "source"),
          context.string(d, "profile"),
          [for (rawRow in rows) {
            var row = context.requireObject(rawRow, "bindings");
            new cadkit.threads.SurfaceDetail.DisplayBinding(context.string(row, "signal"),
              context.string(row, "joint"));
          }],
            context.string(d, "channel"), context.boolean(d, "round"))));
      case other:
        throw new ParametricError('unknown face detail "$other"');
    };
    return new FaceDetailFeature(context.feature(context.integer(data, "source")), context.string(data, "face"),
      detail);
  }
}
