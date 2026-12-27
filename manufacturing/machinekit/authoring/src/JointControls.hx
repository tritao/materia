package machinekit.authoring;

import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import componentkit.ComponentContract;
import std.document.Block;

/** One declared motion, in authored units: millimetres for a slide, degrees for a turn. */
typedef JointControl = {
  var id:String;
  var mate:CoaxialMate;
  var prismatic:Bool;
  var value:Float;
  var lower:Null<Float>;
  var upper:Null<Float>;
}

/** Source edits for the travel limits and removal of prismatic and revolute declarations. */
class JointControls {
  /** The joint declared on the part that concentric mate `mateId` places, or null. */
  public static function forMate(source:RecipeDocument, mateId:String):Null<JointControl>
    return all(source).find(joint -> joint.mate.id == mateId);

  /** The joint that moves occurrence `child`, or null. */
  public static function forChild(source:RecipeDocument, child:String):Null<JointControl>
    return all(source).find(joint -> joint.mate.child == child);

  public static function all(source:RecipeDocument):Array<JointControl> {
    final result:Array<JointControl> = [for (joint in source.prismaticJoints()) {
      id: joint.id,
      mate: joint.mate,
      prismatic: true,
      value: joint.position,
      lower: joint.lower,
      upper: joint.upper
    }];
    for (joint in source.revoluteJoints()) {
      result.push({
        id: joint.id,
        mate: joint.mate,
        prismatic: false,
        value: joint.angle,
        lower: joint.lower,
        upper: joint.upper
      });
    }
    return result;
  }

  public static function clamp(joint:JointControl, value:Float):Float {
    final lower = joint.lower;
    final upper = joint.upper;
    if (lower != null && value < lower) return lower;
    return upper != null && value > upper ? upper : value;
  }

  public static function within(joint:JointControl, value:Float):Bool return clamp(joint, value) == value;

  /** False when an HXON expression drives the coordinate. */
  public static function editableValue(source:RecipeDocument, joint:JointControl):Bool
    return source.literalQuantity(joint.id, joint.prismatic ? "position" : "angle");

  public static function editableLimit(source:RecipeDocument, joint:JointControl, key:String):Bool
    return source.literalQuantity(joint.id, key);

  public static function setValue(source:RecipeDocument, joint:JointControl,
      value:Float):Result<RecipeDocument, String> {
    for (slide in source.prismaticJoints()) {
      if (slide.id == joint.id) return source.setJointPosition(slide, value);
    }
    for (turn in source.revoluteJoints()) {
      if (turn.id == joint.id) return source.setJointAngle(turn, value);
    }
    return Err("Stale joint");
  }

  /** Set or, with null, remove one limit. A limit which excludes the current coordinate is refused. */
  public static function setLimit(source:RecipeDocument, joint:JointControl, key:String,
      value:Null<Float>):Result<RecipeDocument, String> {
    final block = source.document.byId(joint.id);
    final current = forMate(source, joint.mate.id);
    if (block == null || current == null || current.id != joint.id) return Err("Stale joint");
    if (key != "lower" && key != "upper") return Err("Unknown joint limit " + key);
    if (!editableLimit(source, current, key)) return Err('Edit the $key expression in HXON.');
    if (value != null && !Math.isFinite(value)) return Err('Enter a finite $key limit.');
    if (value == (key == "lower" ? current.lower : current.upper)) return Ok(source);
    final change = if (value == null) {
      final field = block.field(key);
      if (field == null) return Ok(source);
      source.document.removeField(field);
    } else {
      source.document.setField(block, key, value + (current.prismatic ? "mm" : "deg"));
    }
    return switch change {
      case Ok(next): RecipeDocument.validate(source.binding, next);
      case Err(problem): Err(problem.describe(source.document.source));
    };
  }

  /**
   * Delete a joint declaration and keep its concentric mate. Unless `reset`, the part stays at `pose`, its
   * current placement: the edit authors the coordinates which the joint supplied, or is refused when an
   * expression drives one of them. With `reset` the part returns to the joint's zero, where the mate alone puts it.
   */
  public static function remove(source:RecipeDocument, joint:JointControl, pose:Placement,
      reset:Bool):Result<RecipeDocument, String> {
    final block = source.document.byId(joint.id);
    final current = forMate(source, joint.mate.id);
    if (block == null || current == null || current.id != joint.id) return Err("Stale joint");
    final key = current.prismatic ? "position" : "angle";
    if (!editableValue(source, current))
      return Err('The $key of joint #${current.id} is driven by an expression. Edit or remove the joint in HXON.');
    var free = switch source.document.restructure([Delete(block)], ComponentContract.path) {
      case Ok(next): try RecipeDocument.validate(source.binding, next);
      case Err(problem): return Err(problem.describe(source.document.source));
    };
    if (reset || current.value == 0) return Ok(free);
    final child = current.mate.child;
    final refused = 'Cannot keep the pose of #$child: an HXON expression drives its placement. '
      + 'Remove and reset returns it to the joint zero.';
    final plane = pose.location.plane;
    if (current.prismatic) {
      final axis = current.mate.axis;
      final origin = if (axis == "x") plane.origin.x else if (axis == "y") plane.origin.y else plane.origin.z;
      if (free.placementValue(child, axis) == null) return Err(refused);
      free = try free.setPlacement(child, axis, origin);
    } else {
      free = switch free.withOrientation(child, plane) {
        case Ok(next): next;
        case Err(_): return Err(refused);
      };
    }
    // Publish only a source which really reproduces the accepted pose.
    final built = try free.projectAssembly();
    final cad = built.cad;
    defer cad.close();
    for (element in cad.allElements()) {
      if (element is InstanceElement) {
        final property = element.property(RecipeDocument.occurrenceProperty);
        if (property == null || property.value.asString() != child) continue;
        final actual = cad.worldPlacement(element).location.plane;
        for (pair in [
          [actual.origin, plane.origin],
          [actual.xDirection, plane.xDirection],
          [actual.normal, plane.normal]
        ]) {
          if (Math.abs(pair[0].x - pair[1].x) > 1e-6 || Math.abs(pair[0].y - pair[1].y) > 1e-6
            || Math.abs(pair[0].z - pair[1].z) > 1e-6) {
            return Err('Removing the joint would move #$child. Remove and reset returns it to the joint zero.');
          }
        }
        return Ok(free);
      }
    }
    return Err("Missing occurrence #" + child);
  }

  /** Read optional limits for the assembly builder. The authored coordinate must lie inside them. */
  internal static function limits(block:Block, id:String, value:Float, unit:String,
      number:(String) -> Float):{
        lower:Null<Float>,
        upper:Null<Float>
      } {
    function read(key:String):Null<Float> {
      if (block.field(key) == null) return null;
      final limit = number(key);
      if (!Math.isFinite(limit)) throw RecipeFailure("assembly.joint", id, 'Joint #$id: $key must be finite');
      return limit;
    }
    final lower = read("lower"), upper = read("upper");
    if (lower != null && upper != null && lower >= upper) {
      throw RecipeFailure("assembly.joint", id,
        'Joint #$id: the lower limit must be below the upper limit');
    }
    if ((lower != null && value < lower) || (upper != null && value > upper)) {
      throw RecipeFailure("assembly.joint", id, 'Joint #$id: $value $unit is outside its travel limits. '
        + "Move it inside the range first; limits never move a part.");
    }
    return {lower: lower, upper: upper};
  }
}
