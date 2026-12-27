package humankit.job;

import humankit.HumanBody;
import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Validated target in a canonical job step. */
typedef HumanJobTarget = {
  @:optional var object:String;
  @:optional var point:Array<Float>;
  @:optional var anchor:String;
}

/** Typed canonical step. Action-specific requirements are enforced by parse. */
typedef HumanJobStep = {
  var action:String;
  @:optional var target:HumanJobTarget;
  @:optional var via:Array<Array<Float>>;
  @:optional var object:String;
  /** The surface a picked object rests on, so the worker stands clear of its edge. */
  @:optional var from:String;
  @:optional var onto:String;
  @:optional var offset:Array<Float>;
  @:optional var retreat:String;
  @:optional var hand:String;
  @:optional var seconds:Float;
  @:optional var clip:String;
}

/** Strict, versioned description of an editor-authored human job. */
class HumanJobSpec {
  public final version:Int = 1;
  public final loop:Bool;
  public final steps:Array<HumanJobStep>;

  function new(loop:Bool, steps:Array<HumanJobStep>) {
    this.loop = loop;
    this.steps = steps;
  }

  public static function parse(json:String):HumanJobSpec {
    var parsed = switch Json.parse(json) {
      case Ok(value): value;
      case Err(error): throw 'Invalid job JSON: $error';
    };
    var raw = object(parsed, "job");
    fields(raw, ["version", "loop", "steps"], "job");
    var version = raw.int("version");
    if (version == null) throw "job.version must be an integer";
    if (version != 1) throw 'Unsupported job version $version';
    var loop = raw.bool("loop");
    if (loop == null) throw "job.loop must be a boolean";
    var steps = raw.array("steps");
    if (steps == null) throw "job.steps must be an array";
    var held:Map<String, String> = new Map();
    var normalized:Array<HumanJobStep> = [];
    var index = 0;
    for (stepValue in steps) {
      var label = 'step $index';
      var step = object(stepValue, label);
      var action = string(step, "action", label);
      var clean:HumanJobStep = switch action {
        case "walkTo":
          fields(step, ["action", "target", "via"], label);
          var target = object(step.field("target"), '$label.target');
          fields(target, ["object", "point"], '$label.target');
          var hasObject = target.has("object");
          var hasPoint = target.has("point");
          if (hasObject == hasPoint) throw '$label.target needs exactly one of object or point';
          var walkTarget:HumanJobTarget = hasObject ? {
            object: string(target, "object", '$label.target')
          }
            : {point: point(target, "point", '$label.target')};
          if (step.has("via")) {
            var via = step.array("via");
            if (via == null) throw '$label.via must be an array';
            ({action: action, target: walkTarget, via: [for (p in via) pointValue(p, '$label.via point')]});
          } else {
            ({action: action, target: walkTarget});
          }
        case "pick":
          fields(step, ["action", "object", "hand", "from"], label);
          var id = string(step, "object", label);
          var from = step.has("from") ? string(step, "from", label) : null;
          var chosenHand = hand(step, label);
          for (h in hands(chosenHand)) {
            if (held.exists(h)) throw '$label: hand $h already holds an object';
          }
          for (h in hands(chosenHand)) held.set(h, id);
          if (from != null)({action: action, object: id, from: from, hand: chosenHand});
          else ({action: action, object: id, hand: chosenHand});
        case "place":
          fields(step, ["action", "onto", "offset", "hand", "retreat"], label);
          var onto = string(step, "onto", label);
          var chosenHand = hand(step, label);
          var part:Null<String> = null;
          for (h in hands(chosenHand)) {
            var picked = held.get(h);
            if (picked == null) throw '$label: place without a preceding pick for hand $h';
            if (part != null && part != picked) throw '$label: both hands must hold the same object';
            part = picked;
          }
          for (h in hands(chosenHand)) held.remove(h);
          var offset = step.has("offset") ? point(step, "offset", label) : null;
          var retreat = step.has("retreat") ? string(step, "retreat", label) : null;
          if (retreat != null && retreat != "backward" && retreat != "turn")
            throw '$label.retreat must be "backward" or "turn"';
          if (offset != null && retreat != null)
            ({action: action, onto: onto, offset: offset, retreat: retreat, hand: chosenHand});
          else if (offset != null)({action: action, onto: onto, offset: offset, hand: chosenHand});
          else if (retreat != null)({action: action, onto: onto, retreat: retreat, hand: chosenHand});
          else ({action: action, onto: onto, hand: chosenHand});
        case "press":
          fields(step, ["action", "target", "hand"], label);
          var target = object(step.field("target"), '$label.target');
          fields(target, ["object", "point", "anchor"], '$label.target');
          var hasObject = target.has("object");
          var hasPoint = target.has("point");
          if (hasObject == hasPoint) throw '$label.target needs exactly one of object or point';
          var anchorValue = target.field("anchor");
          var anchor:Null<String> = null;
          if (anchorValue != null && anchorValue != JsonValue.Null) {
            anchor = anchorValue.asText();
            if (anchor != "top" && anchor != "front"
              && anchor != "center") {
              throw '$label.target.anchor must be top, front, or center';
            }
          }
          if (hasPoint && anchor != null) throw '$label.target.anchor needs an object';
          var resolved:HumanJobTarget = if (hasObject) {
            var targetObject = string(target, "object", '$label.target');
            anchor != null ? {object: targetObject, anchor: anchor} : {object: targetObject};
          } else {
            {
              point: point3(target, "point", '$label.target')
            };
          };
          ({action: action, target: resolved, hand: hand(step, label)});
        case "wait":
          fields(step, ["action", "seconds"], label);
          ({action: action, seconds: nonnegative(step, "seconds", label)});
        case "playClip":
          fields(step, ["action", "clip", "seconds"], label);
          ({action: action, clip: string(step, "clip", label), seconds: nonnegative(step, "seconds", label)});
        default:
          throw '$label: unknown action "$action"';
      };
      normalized.push(clean);
      index++;
    }
    if (loop && normalized.length == 0) throw "A looping job needs at least one step";
    return new HumanJobSpec(loop, normalized);
  }

  public function toJson():String {
    var values:Array<JsonValue> = [];
    for (step in steps) {
      var stepFields:Array<JsonField> = [new JsonField("action", Text(step.action))];
      switch step.action {
        case "walkTo", "press":
          var source = step.target;
          if (source == null) throw '${step.action} step is missing target';
          var targetFields:Array<JsonField> = [];
          var targetObject = source.object;
          var targetPoint = source.point;
          if (targetObject != null) targetFields.push(new JsonField("object", Text(targetObject)));
          else if (targetPoint != null) targetFields.push(new JsonField("point", pointJson(targetPoint)));
          else throw '${step.action} target needs object or point';
          var targetAnchor = source.anchor;
          if (targetAnchor != null) targetFields.push(new JsonField("anchor", Text(targetAnchor)));
          stepFields.push(new JsonField("target", Object(JsonObject.of(targetFields))));
          if (step.action == "walkTo") {
            var via = step.via;
            if (via != null) stepFields.push(new JsonField("via", List([for (p in via) pointJson(p)])));
          } else {
            var chosenHand = step.hand ?? "right";
            stepFields.push(new JsonField("hand", Text(chosenHand)));
          }
        case "pick":
          var object = step.object;
          if (object == null) throw "pick step is missing object";
          stepFields.push(new JsonField("object", Text(object)));
          stepFields.push(new JsonField("hand", Text(step.hand ?? "right")));
        case "place":
          var onto = step.onto;
          if (onto == null) throw "place step is missing onto";
          stepFields.push(new JsonField("onto", Text(onto)));
          stepFields.push(new JsonField("hand", Text(step.hand ?? "right")));
          var offset = step.offset;
          if (offset != null) stepFields.push(new JsonField("offset", pointJson(offset)));
          var retreat = step.retreat;
          if (retreat != null) stepFields.push(new JsonField("retreat", Text(retreat)));
        case "wait":
          var seconds = step.seconds;
          if (seconds == null) throw "wait step is missing seconds";
          stepFields.push(new JsonField("seconds", Number(seconds)));
        case "playClip":
          var clip = step.clip;
          var seconds = step.seconds;
          if (clip == null || seconds == null) throw "playClip step is missing clip or seconds";
          stepFields.push(new JsonField("clip", Text(clip)));
          stepFields.push(new JsonField("seconds", Number(seconds)));
      }
      values.push(Object(JsonObject.of(stepFields)));
    }
    return Json.print(Object(JsonObject.of([
      new JsonField("version", Integer(Int64.ofInt(version))),
      new JsonField("loop", Bool(loop)),
      new JsonField("steps", List(values))
    ])));
  }

  static function pointJson(coords:Array<Float>):JsonValue return List([for (c in coords) Number(c)]);

  public static function check(spec:HumanJobSpec, targets:HumanJobTargets, body:HumanBody):Array<String> {
    var warnings:Array<String> = [];
    var heldByHand:Map<String, String> = new Map();
    for (index in 0...spec.steps.length) {
      var step = spec.steps[index];
      var action = step.action;
      var id:Null<String> = null;
      switch action {
        case "walkTo", "press":
          id = step.target?.object;
        case "pick":
          id = step.object;
        case "place":
          id = step.onto;
        case "playClip":
          var clip = step.clip;
          if (clip != null && body.character.asset.clipIndex(clip) < 0)
            warnings.push('step $index: character lacks clip "$clip"');
        default:
      }
      if (id != null) {
        var box = targets.box(id);
        if (box == null) warnings.push('step $index: unknown object "$id"');
        else if (action == "pick" || action == "place" || action == "press") {
          var z = box.center[2] + (action
            == "pick" ? box.halfExtents[2] + 0.01 : action == "place" ? box.halfExtents[2] : 0.0);
          if (action == "place") {
            var chosenHand = step.hand ?? "right";
            var heldId = heldByHand.get(chosenHand == "both" ? "left" : chosenHand);
            var held = heldId == null ? null : targets.box(heldId);
            if (held != null) z += held.halfExtents[2];
          }
          var shoulder = body.character.pose.bonePosition(UpperArmR);
          if (shoulder != null) {
            var reach = 0.8 * (body.description.upperArm + body.description.forearm);
            if (z - shoulder[2] >= reach) warnings.push('step $index: target above reach');
            if (shoulder[2] - z >= reach) warnings.push('step $index: target below standing arm reach');
          }
        }
      }
      if (action == "pick" && id != null) {
        var chosenHand = step.hand ?? "right";
        if (chosenHand == "both") {
          heldByHand.set("left", id);
          heldByHand.set("right", id);
        } else {
          heldByHand.set(chosenHand, id);
        }
      } else if (action == "place") {
        var chosenHand = step.hand ?? "right";
        if (chosenHand == "both") {
          heldByHand.remove("left");
          heldByHand.remove("right");
        } else {
          heldByHand.remove(chosenHand);
        }
      }
    }
    return warnings;
  }

  static function object(value:Null<JsonValue>, label:String):JsonObject {
    var result = value?.asObject();
    if (result == null) throw '$label must be an object';
    return result;
  }

  static function fields(value:JsonObject, allowed:Array<String>, label:String):Void {
    for (entry in value) {
      if (!allowed.contains(entry.name)) throw '$label has unknown field "${entry.name}"';
    }
  }

  static function string(value:JsonObject, field:String, label:String):String {
    var result = value.string(field);
    if (result == null || result == "") throw '$label.$field needs a nonempty string';
    return result;
  }

  static function number(value:Null<JsonValue>, label:String):Float {
    var result = value?.asNumber();
    if (result == null || !Math.isFinite(result)) throw '$label must be a finite number';
    return result;
  }

  static function nonnegative(value:JsonObject, field:String, label:String):Float {
    var result = number(value.field(field), '$label.$field');
    if (result < 0.0) throw '$label.$field cannot be negative';
    return result;
  }

  static function point(value:JsonObject, field:String,
      label:String):Array<Float> return pointValue(value.field(field), '$label.$field');

  static function point3(value:JsonObject, field:String, label:String):Array<Float> {
    var values = value.array(field);
    if (values == null || values.length != 3) throw '$label.$field needs [x, y, z]';
    return [for (index in 0...3) number(values[index], '$label.$field[$index]')];
  }

  static function pointValue(value:Null<JsonValue>, label:String):Array<Float> {
    var pair = value?.asList();
    if (pair == null || pair.length != 2) throw '$label needs [x, y]';
    return [number(pair[0], '$label[0]'), number(pair[1], '$label[1]')];
  }

  static function hand(value:JsonObject, label:String):String {
    if (!value.has("hand")) return "right";
    var result = value.string("hand");
    if (result == null
      || (result != "right" && result != "left" && result != "both")) {
      throw '$label.hand must be right, left, or both';
    }
    return result;
  }

  static function hands(hand:String):Array<String> return hand == "both" ? ["left", "right"] : [hand];
}
