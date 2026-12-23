package materia.project;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.json.JsonObject;
import std.json.JsonValue;

/** Nominal polygonal CAD patches, including fixtures; lengths are metres in the named work frame. */
@:wire typedef SceneContactFace = {
  @:id(1) var member:String;
  @:id(2) var face:String;
  @:id(3) var target:Bool;
  @:id(4) var normal:Array<Float>;
  @:id(5) var centre:Array<Float>;
  @:id(6) var chords:Array<Array<Array<Float>>>;
}

/** Contact registration after parking. Nominal is assembly_T_work; uncertainty rotates about the chassis origin. */
@:wire typedef SceneContactWork = {
  @:id(1) var frame:String;
  @:id(2) var nominal:AssemblyFrame;
  @:id(3) var translation:Array<Float>;
  @:id(4) var rotation:Array<Float>;
  /** Maximum total observation uncertainty after calibration and clock-age error, in metres. */
  @:id(5) var measurementError:Float;
  /** Commissioned sensor-threshold uncertainty before acquisition-age error, in metres. */
  @:id(6) var calibratedError:Float;
  @:id(7) var contactOffset:Float;
  @:id(8) var faces:Array<SceneContactFace>;
}

/** Strict saved-data boundary; execution and uncertainty policies belong to ProcessKit. */
class SceneContactRegistration {
  static function fail():Void throw "Scene artifact contact registration is invalid";
  static function object(value:Null<JsonValue>):JsonObject {
    var result = value == null ? null : value.asObject();
    if (result == null) throw "Scene artifact contact registration is invalid";
    return result;
  }
  static function array(value:Null<JsonValue>):Array<JsonValue> {
    var result = value == null ? null : value.asList();
    if (result == null) throw "Scene artifact contact registration is invalid";
    return result;
  }
  static function number(value:Null<JsonValue>):Float {
    var result = value == null ? null : value.asNumber();
    if (result == null) throw "Scene artifact contact registration is invalid";
    return result;
  }
  static function text(value:Null<JsonValue>):String {
    var result = value == null ? null : value.asText();
    if (result == null) throw "Scene artifact contact registration is invalid";
    return result;
  }
  static function vector(value:Null<JsonValue>):Array<Float> {
    var values = array(value);
    if (values.length != 3) fail();
    return [for (item in values) number(item)];
  }
  public static function decode(raw:JsonValue):SceneContactWork {
    var obj = object(raw);
    var pose = object(obj.field("nominal"));
    var nominal:AssemblyFrame = {
      x: number(pose.field("x")),
      y: number(pose.field("y")),
      z: number(pose.field("z")),
      qx: number(pose.field("qx")),
      qy: number(pose.field("qy")),
      qz: number(pose.field("qz")),
      qw: number(pose.field("qw"))
    };
    var faces:Array<SceneContactFace> = [for (faceValue in array(obj.field("faces"))) {
      var face = object(faceValue);
      var target = face.bool("target");
      if (target == null) fail();
      {
        member:text(face.field("member")),
          face:text(face.field("face")),
          target:target == true,
          normal:vector(face.field("normal")),
          centre:vector(face.field("centre")),
          chords:[for (edge in array(face.field("chords")))[for (point in array(edge)) vector(point)]]
      };
    }];
    return {
      frame: text(obj.field("frame")),
      nominal: nominal,
      translation: vector(obj.field("translation")),
      rotation: vector(obj.field("rotation")),
      measurementError: number(obj.field("measurementError")),
      calibratedError: number(obj.field("calibratedError")),
      contactOffset: number(obj.field("contactOffset")),
      faces: faces
    };
  }
  static function finiteVector(value:Array<Float>):Bool {
    if (value == null || value.length != 3) return false;
    for (item in value) if (!Math.isFinite(item)) return false;
    return true;
  }
  static function square(value:Array<Float>):Float return value[0] * value[0] + value[1] * value[1] + value[2]
    * value[2];
  public static function validate(work:SceneContactWork, occurrences:Array<String>):Void {
    if (work == null || occurrences == null || occurrences.indexOf(work.frame) < 0 || work.nominal == null
      || !finiteVector(work.translation) || !finiteVector(work.rotation) || !Math.isFinite(work.measurementError)
      || !(work.measurementError > 0) || !Math.isFinite(work.calibratedError) || work.calibratedError < 0
      || work.calibratedError >= work.measurementError || !Math.isFinite(work.contactOffset) || work.contactOffset < 0
      || work.contactOffset > 0.002 || work.faces == null || work.faces.length < 3 || work.faces.length > 256) fail();
    for (i in 0...3) if (work.translation[i] < 0 || work.rotation[i] < 0 || work.rotation[i] >= Math.PI / 2) fail();
    var pose = work.nominal;
    for (value in [pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw]) if (!Math.isFinite(value)) fail();
    if (Math.abs(pose.qx * pose.qx + pose.qy * pose.qy + pose.qz * pose.qz + pose.qw * pose.qw - 1) > 1e-8) fail();
    var seen:Map<String, Bool> = new Map();
    var normals:Array<Array<Float>> = [];
    for (face in work.faces) {
      if (face == null || occurrences.indexOf(face.member) < 0 || face.face == null || face.face.length == 0
        || !finiteVector(face.normal) || Math.abs(square(face.normal) - 1) > 1e-8 || !finiteVector(face.centre)
        || face.chords == null || face.chords.length < 3 || face.chords.length > 512) fail();
      var key = face.member + ":" + face.face;
      if (seen.exists(key)) fail();
      seen.set(key, true);
      if (face.target) normals.push(face.normal);
      var endpoints:Array<Array<Float>> = [];
      for (edge in face.chords) {
        if (edge == null || edge.length != 2 || !finiteVector(edge[0]) || !finiteVector(edge[1])) fail();
        var length = 0.0;
        for (i in 0...3) length += (edge[0][i] - edge[1][i]) * (edge[0][i] - edge[1][i]);
        if (!(length > 1e-20)) fail();
        for (point in edge) {
          var residual = 0.0;
          for (i in 0...3) residual += face.normal[i] * (point[i] - face.centre[i]);
          if (Math.abs(residual) > 1e-8) fail();
          endpoints.push(point);
        }
      }
      // Every contour vertex must meet exactly two edges, including hole contours.
      for (point in endpoints) {
        var degree = 0;
        for (other in endpoints) {
          var distance = 0.0;
          for (i in 0...3) distance += (point[i] - other[i]) * (point[i] - other[i]);
          if (distance < 1e-20) degree++;
        }
        if (degree != 2) fail();
      }
    }
    var independent = false;
    for (i in 0...normals.length) for (j in i + 1...normals.length) for (k in j + 1...normals.length) {
      var a = normals[i], b = normals[j], c = normals[k];
      var determinant = (a[1]
        * b[2] - a[2] * b[1]) * c[0] + (a[2] * b[0] - a[0] * b[2]) * c[1] + (a[0] * b[1] - a[1] * b[0]) * c[2];
      if (Math.abs(determinant) > 1e-3) independent = true;
    }
    if (!independent) fail();
  }
}
