package machinekit.structural;

import cadkit.threads.ThreadSpec;
import machinekit.standard.FastenerThreads;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Nominal right-hand metric foot hardware. These dimensions do not qualify a load rating. */
enum FootStemEnvelope {
  Nominal;
  ThreadRoot;
}

enum FootCollar {
  NoCollar;
  RoundCollar(diameter:Float, height:Float, bottom:Float);
}

enum FootNutProfile {
  Round(diameter:Float);
  Hexagon(acrossFlats:Float);
}

/** A complete purchased foot remains one BOM item; loose plates and nuts are separate items.
 * All local solids start at Z=0. Foot mountHeight is an assembly datum, not stem length.
 */
enum LevelingFootSpec {
  Foot(padDiameter:Float,
    padHeight:Float,
    thread:ThreadSpec,
    stemBottom:Float,
    stemTop:Float,
    mountHeight:Float,
    envelope:FootStemEnvelope,
    collar:FootCollar);
  Pad(diameter:Float, height:Float);
  Screw(thread:ThreadSpec, length:Float, envelope:FootStemEnvelope);
  Plate(width:Float, depth:Float, thickness:Float, clearanceDiameter:Float);
  Nut(profile:FootNutProfile, height:Float, thread:ThreadSpec);
}

/** One strict saved representation; previous machine-specific foot recipes are not read. */
class LevelingFootCodec {
  public static inline final VERSION = 1;

  public static function encode(spec:LevelingFootSpec):String {
    var record:JsonValue = switch spec {
      case Foot(d, h, thread, bottom, top, mount, envelope, collar):
        positive([d, h, top, mount]);
        if (!Math.isFinite(bottom) || bottom < 0
          || bottom > h || top <= h || mount > top) {
          throw "Foot stem must meet the pad and contain the mounting datum";
        }
        if (thread.majorDiameter >= d) throw "Foot stem must be smaller than its pad";
        var c:JsonValue = switch collar {
          case NoCollar:
            JsonValue.Object(JsonObject.of([new std.json.JsonField("kind", JsonValue.Text("none"))]));
          case RoundCollar(cd, ch, z):
            positive([cd, ch]);
            if (!Math.isFinite(z)
              || z < h || z + ch > top || cd <= thread.majorDiameter) {
              throw "Foot collar must surround the stem";
            }
            JsonValue.Object(JsonObject.of([
              new std.json.JsonField("kind", JsonValue.Text("round")),
              new std.json.JsonField("diameter", JsonValue.Number(cd)),
              new std.json.JsonField("height", JsonValue.Number(ch)),
              new std.json.JsonField("bottom", JsonValue.Number(z))
            ]));
        };
        JsonValue.Object(JsonObject.of([
          new std.json.JsonField("kind", JsonValue.Text("foot")),
          new std.json.JsonField("diameter", JsonValue.Number(d)),
          new std.json.JsonField("height", JsonValue.Number(h)),
          new std.json.JsonField("thread", threadJson(thread)),
          new std.json.JsonField("stemBottom", JsonValue.Number(bottom)),
          new std.json.JsonField("stemTop", JsonValue.Number(top)),
          new std.json.JsonField("mountHeight", JsonValue.Number(mount)),
          new std.json.JsonField("envelope", JsonValue.Text(envelopeToken(envelope))),
          new std.json.JsonField("collar", c)
        ]));
      case Pad(d, h):
        positive([d, h]);
        JsonValue.Object(JsonObject.of([
          new std.json.JsonField("kind", JsonValue.Text("pad")),
          new std.json.JsonField("diameter", JsonValue.Number(d)),
          new std.json.JsonField("height", JsonValue.Number(h))
        ]));
      case Screw(thread, length, envelope):
        positive([length]);
        JsonValue.Object(JsonObject.of([
          new std.json.JsonField("kind", JsonValue.Text("screw")),
          new std.json.JsonField("thread", threadJson(thread)),
          new std.json.JsonField("length", JsonValue.Number(length)),
          new std.json.JsonField("envelope", JsonValue.Text(envelopeToken(envelope)))
        ]));
      case Plate(w, d, h, bore):
        positive([w, d, h, bore]);
        if (bore >= Math.min(w, d)) throw "Foot plate bore must leave a bearing land";
        JsonValue.Object(JsonObject.of([
          new std.json.JsonField("kind", JsonValue.Text("plate")),
          new std.json.JsonField("width", JsonValue.Number(w)),
          new std.json.JsonField("depth", JsonValue.Number(d)),
          new std.json.JsonField("thickness", JsonValue.Number(h)),
          new std.json.JsonField("clearanceDiameter", JsonValue.Number(bore))
        ]));
      case Nut(profile, height, thread):
        positive([height]);
        var nutSize:Float;
        var nutKind:String;
        switch profile {
          case Round(d):
            positive([d]);
            nutKind = "round";
            nutSize = d;
          case Hexagon(af):
            positive([af]);
            nutKind = "hexagon";
            nutSize = af;
        }
        if (nutSize <= thread.majorDiameter) throw "Foot nut must leave material around its thread";
        JsonValue.Object(JsonObject.of([
          new std.json.JsonField("kind", JsonValue.Text("nut")),
          new std.json.JsonField("profile", JsonValue.Object(JsonObject.of([
            new std.json.JsonField("kind", JsonValue.Text(nutKind)),
            new std.json.JsonField("size", JsonValue.Number(nutSize))
          ]))),
          new std.json.JsonField("height", JsonValue.Number(height)),
          new std.json.JsonField("thread", threadJson(thread))
        ]));
    };
    return materia.project.CanonicalJson.write(JsonValue.Object(JsonObject.of([
      new std.json.JsonField("version", JsonValue.Integer(std.Int64.ofInt(VERSION))),
      new std.json.JsonField("part", record)
    ])));
  }

  public static function decode(text:String):LevelingFootSpec {
    var root = JsonText.parse(text, "leveling foot record").asObject();
    if (root == null) throw "Foot record must be an object";
    fields(root, ["version", "part"]);
    if (number(root, "version") != VERSION) throw "Unsupported leveling-foot schema version";
    var p = requireObject(root, "part");
    var spec:LevelingFootSpec = switch token(p, "kind") {
      case "foot":
        fields(p,
          ["kind", "diameter", "height", "thread", "stemBottom", "stemTop", "mountHeight", "envelope", "collar"]);
        var c = requireObject(p, "collar");
        var collar:FootCollar = switch token(c, "kind") {
          case "none":
            fields(c, ["kind"]);
            NoCollar;
          case "round":
            fields(c, ["kind", "diameter", "height", "bottom"]);
            RoundCollar(number(c, "diameter"), number(c, "height"), number(c, "bottom"));
          default:
            throw "Unknown foot collar";
        };
        Foot(number(p, "diameter"),
          number(p, "height"),
          readThread(requireObject(p, "thread")),
          number(p, "stemBottom"),
          number(p, "stemTop"),
          number(p, "mountHeight"),
          readEnvelope(p),
          collar);
      case "pad":
        fields(p, ["kind", "diameter", "height"]);
        Pad(number(p, "diameter"), number(p, "height"));
      case "screw":
        fields(p, ["kind", "thread", "length", "envelope"]);
        Screw(readThread(requireObject(p, "thread")), number(p, "length"), readEnvelope(p));
      case "plate":
        fields(p, ["kind", "width", "depth", "thickness", "clearanceDiameter"]);
        Plate(number(p, "width"), number(p, "depth"), number(p, "thickness"), number(p, "clearanceDiameter"));
      case "nut":
        fields(p, ["kind", "profile", "height", "thread"]);
        var profileObj = requireObject(p, "profile");
        fields(profileObj, ["kind", "size"]);
        var profile:FootNutProfile = switch token(profileObj, "kind") {
          case "round":
            Round(number(profileObj, "size"));
          case "hexagon":
            Hexagon(number(profileObj, "size"));
          default:
            throw "Unknown foot nut profile";
        };
        Nut(profile, number(p, "height"), readThread(requireObject(p, "thread")));
      default:
        throw "Unknown leveling-foot part";
    };
    encode(spec);
    return spec;
  }

  static function threadJson(t:ThreadSpec):JsonValue {
    if (t == null || t.internal || t.profile != Metric || t.hand != RightHand || t.starts != 1
      || t.toleranceClass != "6g") {
      throw "Foot hardware requires a single-start right-hand metric external thread";
    }
    if (t.externalMinorDiameter() <= 0) throw "Foot thread must have a positive root diameter";
    return JsonValue.Object(JsonObject.of([
      new std.json.JsonField("diameter", JsonValue.Number(t.majorDiameter)),
      new std.json.JsonField("pitch", JsonValue.Number(t.pitch))
    ]));
  }
  static function readThread(p:JsonObject):ThreadSpec {
    fields(p, ["diameter", "pitch"]);
    return FastenerThreads.metric(number(p, "diameter"), number(p, "pitch"));
  }
  static function envelopeToken(e:FootStemEnvelope):String return switch e {
    case Nominal:
      "nominal";
    case ThreadRoot:
      "thread-root";
  };
  static function readEnvelope(p:JsonObject):FootStemEnvelope return switch token(p, "envelope") {
    case "nominal":
      Nominal;
    case "thread-root":
      ThreadRoot;
    default:
      throw "Unknown foot stem envelope";
  };
  static function positive(values:Array<Float>):Void {
    for (v in values) {
      if (!Math.isFinite(v) || v <= 0) throw "Foot dimensions must be finite and positive";
    }
  }
  static function requireObject(p:JsonObject, key:String):JsonObject {
    var obj = p.object(key);
    if (obj == null) throw "Foot record must be an object";
    return obj;
  }
  static function fields(obj:JsonObject, names:Array<String>):Void {
    if (obj.length != names.length) throw "Unexpected leveling-foot fields";
    for (n in names) {
      if (!obj.has(n)) throw 'Missing leveling-foot field $n';
    }
  }
  static function token(obj:JsonObject, key:String):String {
    var value = obj.string(key);
    if (value == null) throw 'Foot $key must be a token';
    return value;
  }
  static function number(obj:JsonObject, key:String):Float {
    var value = obj.number(key);
    if (value == null || !Math.isFinite(value)) throw 'Foot $key must be a finite number';
    return value;
  }
}
