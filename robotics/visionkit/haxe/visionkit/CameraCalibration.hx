package visionkit;

import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Deployment calibration data, independent of RobotKit. */
class CameraCalibration {
  public static inline final VERSION = 1;

  public final model:CameraModel;
  public final rmsReprojectionError:Float;
  public final calibrationTime:String;
  public final boardDescription:String;
  public final source:String;

  public function new(model:CameraModel,
      rmsReprojectionError:Float,
      calibrationTime:String,
      boardDescription:String,
      source:String) {
    if (model == null || !Math.isFinite(rmsReprojectionError)
      || rmsReprojectionError < 0 || calibrationTime == null || calibrationTime == "" || boardDescription == null
      || boardDescription == "" || source == null || source == "") {
      throw "Invalid camera calibration";
    }
    this.model = model;
    this.rmsReprojectionError = rmsReprojectionError;
    this.calibrationTime = calibrationTime;
    this.boardDescription = boardDescription;
    this.source = source;
  }

  public function toJson():String {
    return Json.print(Object(JsonObject.of([
      new JsonField("version", Integer(Int64.ofInt(VERSION))),
      new JsonField("cameraModel", Object(JsonObject.of([
        new JsonField("width", Integer(Int64.ofInt(model.width))),
        new JsonField("height", Integer(Int64.ofInt(model.height))),
        new JsonField("fx", Number(model.fx)),
        new JsonField("fy", Number(model.fy)),
        new JsonField("cx", Number(model.cx)),
        new JsonField("cy", Number(model.cy)),
        new JsonField("distortionModel", Integer(Int64.ofInt(model.distortionModel))),
        new JsonField("k1", Number(model.k1)),
        new JsonField("k2", Number(model.k2)),
        new JsonField("p1", Number(model.p1)),
        new JsonField("p2", Number(model.p2)),
        new JsonField("k3", Number(model.k3))
      ]))),
      new JsonField("rmsReprojectionError", Number(rmsReprojectionError)),
      new JsonField("calibrationTime", Text(calibrationTime)),
      new JsonField("boardDescription", Text(boardDescription)),
      new JsonField("source", Text(source))
    ])));
  }

  static function number(value:JsonObject, field:String):Float {
    var parsed = switch value.field(field) {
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
    var fieldValue = value.string(field);
    if (fieldValue == null || fieldValue == "") throw 'Invalid text calibration field $field';
    return fieldValue;
  }

  public static function fromJson(text:String):CameraCalibration {
    var parsed = switch Json.parse(text) {
      case Ok(v): v;
      case Err(error): throw 'Invalid camera calibration JSON: $error';
    };
    var root = parsed.asObject();
    if (root == null) throw "Unsupported camera calibration version";
    var version = switch root.field("version") {
      case Integer(v): v.toInt();
      case _: -1;
    };
    if (version != VERSION) throw "Unsupported camera calibration version";
    var m = switch root.field("cameraModel") {
      case Object(v): v;
      case _: throw "Missing camera model";
    };
    var model = new CameraModel(integer(m, "width"),
      integer(m, "height"),
      number(m, "fx"),
      number(m, "fy"),
      number(m, "cx"),
      number(m, "cy"),
      integer(m, "distortionModel"),
      number(m, "k1"),
      number(m, "k2"),
      number(m, "p1"),
      number(m, "p2"),
      number(m, "k3"));
    return new CameraCalibration(model,
      number(root, "rmsReprojectionError"),
      string(root, "calibrationTime"),
      string(root, "boardDescription"),
      string(root, "source"));
  }
}
