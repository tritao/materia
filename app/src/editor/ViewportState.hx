package app.editor;

import materia.project.JsonText;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * A perspective viewport's frame as data: what is open, the camera, the viewport
 * size and inspection lens, and the presentation cursor. Copying it from the
 * editor and replaying it headlessly reproduces the same view, so a view found
 * by hand can become a regression check.
 */
typedef ViewportState = {
  /** Always `materia.viewport-state`; other values are rejected. */
  var format:String;
  /** Project reference as the editor opened it, when a project is open. */
  @:optional var project:String;
  /** Selected project configuration, study or demo. */
  @:optional var variant:String;
  /** Scene document path, when a plain document (not a project) is open. */
  @:optional var document:String;
  /** Orbit target in world metres. */
  var target:Array<Float>;
  var yaw:Float;
  var pitch:Float;
  var distance:Float;
  /** Viewport size in layout pixels. */
  var width:Float;
  var height:Float;
  /** Inspection lens zoom; 1 unless the viewport is a read-only inspection camera. */
  var inspectionZoom:Float;
  @:optional var presentation:ViewportPresentationState;
}

/** The presentation cursor: view, explode amount and procedure position. */
typedef ViewportPresentationState = {
  var view:String;
  var explode:Float;
  @:optional var procedure:String;
  var step:Int;
  var progress:Float;
}

class ViewportStates {
  public static inline var FORMAT = "materia.viewport-state";

  /** Readable JSON with named fields, so a copied state can be read and tweaked by hand. */
  public static function encode(state:ViewportState):String {
    var fields:Array<JsonField> = [
      new JsonField("format", JsonValue.Text(state.format)),
      new JsonField("target", JsonValue.List([for (v in state.target) JsonValue.Number(v)])),
      new JsonField("yaw", JsonValue.Number(state.yaw)),
      new JsonField("pitch", JsonValue.Number(state.pitch)),
      new JsonField("distance", JsonValue.Number(state.distance)),
      new JsonField("width", JsonValue.Number(state.width)),
      new JsonField("height", JsonValue.Number(state.height)),
      new JsonField("inspectionZoom", JsonValue.Number(state.inspectionZoom))
    ];
    if (state.project != null) fields.push(new JsonField("project", JsonValue.Text(state.project)));
    if (state.variant != null) fields.push(new JsonField("variant", JsonValue.Text(state.variant)));
    if (state.document != null) fields.push(new JsonField("document", JsonValue.Text(state.document)));
    var p = state.presentation;
    if (p != null) {
      var cursor:Array<JsonField> = [
        new JsonField("view", JsonValue.Text(p.view)),
        new JsonField("explode", JsonValue.Number(p.explode)),
        new JsonField("step", JsonValue.Integer(Int64.ofInt(p.step))),
        new JsonField("progress", JsonValue.Number(p.progress))
      ];
      if (p.procedure != null) cursor.push(new JsonField("procedure", JsonValue.Text(p.procedure)));
      fields.push(new JsonField("presentation", JsonValue.Object(JsonObject.of(cursor))));
    }
    return Json.print(JsonValue.Object(JsonObject.of(fields)), "  ");
  }

  public static function decode(source:String):ViewportState {
    var data = JsonText.parse(source, "the viewport state").asObject();
    if (data == null || data.string("format") != FORMAT) throw 'Viewport state format must be $FORMAT';
    var target = data.array("target");
    if (target == null || target.length != 3) throw "Viewport state target needs three coordinates";
    var distance = number(data.field("distance"), "distance");
    var width = number(data.field("width"), "width");
    var height = number(data.field("height"), "height");
    if (!(distance > 0.0) || !(width >= 1.0) || !(height >= 1.0))
      throw "Viewport state needs a positive distance and size";
    var project = string(data, "project"), variant = string(data, "variant"), document = string(data, "document");
    var cursor = data.object("presentation");
    var recorded:Null<ViewportPresentationState> = null;
    if (cursor != null) {
      var view = string(cursor, "view");
      if (view == null) throw "Viewport state presentation needs a view";
      recorded = {
        view: view,
        explode: number(cursor.field("explode"), "presentation.explode"),
        procedure: string(cursor, "procedure"),
        step: number(cursor.field("step"), "presentation.step").toInt(),
        progress: number(cursor.field("progress"), "presentation.progress")
      };
    }
    return {
      format: FORMAT,
      project: project,
      variant: variant,
      document: document,
      target: [for (value in target) number(value, "target")],
      yaw: number(data.field("yaw"), "yaw"),
      pitch: number(data.field("pitch"), "pitch"),
      distance: distance,
      width: width,
      height: height,
      inspectionZoom: number(data.field("inspectionZoom"), "inspectionZoom"),
      presentation: recorded
    };
  }

  public static function withSource(state:ViewportState, project:Null<String>, variant:Null<String>,
      document:Null<String>):ViewportState return {
        format: state.format,
        project: project,
        variant: variant,
        document: document,
        target: state.target,
        yaw: state.yaw,
        pitch: state.pitch,
        distance: state.distance,
        width: state.width,
        height: state.height,
        inspectionZoom: state.inspectionZoom,
        presentation: state.presentation
      };

  static function number(value:Null<JsonValue>, name:String):Float {
    var result = value == null ? null : value.asNumber();
    if (result == null) throw 'Viewport state $name must be a number';
    if (!Math.isFinite(result)) throw 'Viewport state $name must be finite';
    return result;
  }

  static function string(data:JsonObject, name:String):Null<String> {
    var value = data.field(name);
    if (value == null || value.match(Null)) return null;
    var text = value.asText();
    if (text == null) throw 'Viewport state $name must be a string';
    return text;
  }
}
