package materia.vision;

import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Deployment calibration data, independent of RobotKit. */
class CameraCalibration {
  public static inline final VERSION = 1;

  public function new(public final model:CameraModel,
      public final rmsReprojectionError:Float,
      public final calibrationTime:String,
      public final boardDescription:String,
      public final source:String) {
    if (model == null || !Math.isFinite(rmsReprojectionError)
      || rmsReprojectionError < 0 || calibrationTime == null || calibrationTime == "" || boardDescription == null
      || boardDescription == "" || source == null || source == "") {
      throw "Invalid camera calibration";
    }
  }

  public function toJson():String {
    return Json.print(Object(JsonObject.of([
      JsonField("version", Integer(Int64.ofInt(VERSION))),
      JsonField("cameraModel", Object(JsonObject.of([
        JsonField("width", Integer(Int64.ofInt(model.width))),
        JsonField("height", Integer(Int64.ofInt(model.height))),
        JsonField("fx", Number(model.fx)),
        JsonField("fy", Number(model.fy)),
        JsonField("cx", Number(model.cx)),
        JsonField("cy", Number(model.cy)),
        JsonField("distortionModel", Integer(Int64.ofInt(model.distortionModel))),
        JsonField("k1", Number(model.k1)),
        JsonField("k2", Number(model.k2)),
        JsonField("p1", Number(model.p1)),
        JsonField("p2", Number(model.p2)),
        JsonField("k3", Number(model.k3))
      ]))),
      JsonField("rmsReprojectionError", Number(rmsReprojectionError)),
      JsonField("calibrationTime", Text(calibrationTime)),
      JsonField("boardDescription", Text(boardDescription)),
      JsonField("source", Text(source))
    ])));
  }

  static function number(value:JsonObject, field:String):Float {
    final parsed = switch value.field(field) {
      case Integer(v): v.toFloat();
      case Number(v): v;
      case _: throw 'Invalid numeric calibration field $field';
    };
    if (!Math.isFinite(parsed)) throw 'Invalid numeric calibration field $field';
    return parsed;
  }

  static function integer(value:JsonObject, field:String):Int {
    return switch value.field(field) {
      case Integer(v): v.toInt();
      case _: throw 'Invalid integer calibration field $field';
    };
  }

  static function string(value:JsonObject, field:String):String {
    final fieldValue = value.string(field);
    if (fieldValue == null || fieldValue == "") throw 'Invalid text calibration field $field';
    return fieldValue;
  }

  public static function fromJson(text:String):CameraCalibration {
    final parsed = switch Json.parse(text) {
      case Ok(v): v;
      case Err(error): throw 'Invalid camera calibration JSON: $error';
    };
    final root = parsed.asObject();
    if (root == null) throw "Unsupported camera calibration version";
    final version = switch root.field("version") {
      case Integer(v): v.toInt();
      case _: -1;
    };
    if (version != VERSION) throw "Unsupported camera calibration version";
    final m = switch root.field("cameraModel") {
      case Object(v): v;
      case _: throw "Missing camera model";
    };
    final model = CameraModel(integer(m, "width"),
      integer(m, "height"),
      number(m, "fx"),
      number(m, "fy"),
      number(m, "cx"),
      number(m, "cy"),
      {
        model: integer(m, "distortionModel"),
        k1: number(m, "k1"),
        k2: number(m, "k2"),
        p1: number(m, "p1"),
        p2: number(m, "p2"),
        k3: number(m, "k3")
      });
    return CameraCalibration(model,
      number(root, "rmsReprojectionError"),
      string(root, "calibrationTime"),
      string(root, "boardDescription"),
      string(root, "source"));
  }
}
