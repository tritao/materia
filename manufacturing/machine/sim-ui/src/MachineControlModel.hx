package materia.machine.sim.ui;

import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.JointDetents;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.project.Patterns;
import materia.spatial.Metres;
import materia.spatial.Radians;

typedef MachineControlAxis = {
  var id:String;
  var value:Float;
  var minimum:Null<Float>;
  var maximum:Null<Float>;
  var initial:Float;
  var unit:String;
  var step:Float;
  var factor:Float;
  var follows:Null<String>;
  /** Positions the joint clicks into, in the axis's display units; empty for a joint that moves freely. */
  var detents:Array<Float>;
}

/** Joint controls use the document's validated kinematics and undo, in human-facing units. */
class MachineControlModel {
  public static function axes(session:MachineDocumentSurface):Array<MachineControlAxis> {
    final definition = session.projectAssemblyDefinition;
    final state = session.liveAssemblyState;
    if (definition == null || state == null) return [];
    final positions:Map<String, Float> = [];
    for (coordinate in state.jointCoordinates) positions.set(coordinate.joint, coordinate.value);
    final coupled:Map<String, String> = [];
    if (definition.couplings != null) {
      for (coupling in definition.couplings) {
        coupled.set(coupling.target,
          coupling.source);
      }
    }
    final result:Array<MachineControlAxis> = [];
    for (joint in definition.joints) {
      if (joint.role == Tree && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        final linear = joint.type == Prismatic;
        final factor = linear
          ? Metres.of(session.assemblyUnitMetres()).toMillimetres().value : Radians.of(1.0).toDegrees()
          .value;
        final value = positions.get(joint.id);
        result.push({
          id: joint.id,
          value: (value ?? joint.defaultValue) * factor,
          minimum: joint.limits.lower == null ? null : joint.limits.lower * factor,
          maximum: joint.limits.upper == null ? null : joint.limits.upper * factor,
          initial: session.initialJointCoordinate(joint.id, joint.defaultValue) * factor,
          unit: linear ? "mm" : "deg",
          step: linear ? 0.1 : 1.0,
          factor: factor,
          detents: joint.limits.detents == null ? [] : [for (d in joint.limits.detents) d * factor],
          follows: if (coupled.exists(joint.id)) coupled.get(joint.id)
            else if (session.assemblyJointIsDependent(joint.id)) "closure" else null
        });
      }
    }
    return result;
  }

  public static function wrapsAngle(axis:MachineControlAxis):Bool return axis.unit == "deg"
    && axis.minimum == null && axis.maximum == null;

  /** Orientation is displayed in [0, 360); coordinates retain their accumulated turns. */
  public static function wrapDegrees(value:Float):Float return ((value % 360) + 360) % 360;

  /** Numeric orientation edits choose the closest equivalent continuous coordinate. */
  public static function enteredPosition(axis:MachineControlAxis, value:Float):Float {
    if (!wrapsAngle(axis) || !Math.isFinite(value)) return value;
    var delta = wrapDegrees(value) - wrapDegrees(axis.value);
    if (delta > 180) delta -= 360;
    else if (delta < -180) delta += 360;
    return axis.value + delta;
  }

  public static function parsePosition(text:String):Float {
    final clean = text.trim();
    if (!Patterns.compile("^[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$")
      .isMatch(clean)) {
      throw "Enter a numeric axis position";
    }
    final value = Float.parse(clean.trim()).unwrapOr(Math.NaN);
    if (!Math.isFinite(value)) throw "Enter a finite axis position";
    return value;
  }

  /** `free` lets a joint that has detents rest between them; by default it is placed at the nearest one. */
  public static function set(session:MachineDocumentSurface,
      id:String, value:Float, editable:Bool, free:Bool = false):Bool return session.setAssemblyJointCoordinate(id,
    nativePosition(session, id, value, editable, free));

  public static function nativePosition(session:MachineDocumentSurface,
      id:String,
      value:Float,
      editable:Bool,
      free:Bool = false):Float {
    if (!editable || session.hasScriptOwnership()) throw "Machine controls are currently locked";
    if (!Math.isFinite(value)) throw "Enter a finite axis position";
    for (axis in axes(session)) {
      if (axis.id == id) {
        if (axis.follows != null) throw 'Axis "$id" follows ${axis.follows}';
        if ((axis.minimum != null && value < axis.minimum - 1e-8)
          || (axis.maximum != null && value > axis.maximum + 1e-8)) {
          throw 'Position is outside the travel limits for $id';
        }
        // Clamp only rounding error introduced by conversion at the exact stops.
        var native = value / axis.factor;
        final definition = session.projectAssemblyDefinition;
        if (definition != null) {
          for (joint in definition.joints) {
            if (joint.id == id) {
              if (joint.limits.lower != null) native = Math.max(native, joint.limits.lower);
              if (joint.limits.upper != null) native = Math.min(native, joint.limits.upper);
              if (!free) native = JointDetents.snap(joint.limits, native);
            }
          }
        }
        return native;
      }
    }
    throw 'Unknown machine axis "$id"';
  }

  /** Human-readable title for a rotary joint id (e.g. `"gantry/rotor-turn"` → `"gantry · Rotor rotation"`). */
  public static function rotaryTitle(id:String):String {
    final path = id.split("/");
    final leaf = path.pop();
    if (leaf == null) return "Rotation";
    var stem = leaf == "rotor-turn" && path.length > 0 ? path[path.length - 1] : leaf.replace("-turn", "");
    stem = stem.replace("-", " ").replace("_", " ");
    final title = capitalize(stem) + " rotation";
    final scope = leaf == "rotor-turn" ? path.slice(0, path.length - 1) : path;
    return scope.length == 0 ? title : scope.join(" / ") + " · " + title;
  }

  static function capitalize(text:String):String {
    final trimmed = text.trim();
    if (trimmed == "") return "";
    final start = trimmed.startIndex();
    final next = trimmed.indexAfter(start);
    return trimmed.slice(start, next).toUpperCase() + trimmed.slice(next);
  }
}
