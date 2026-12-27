package machinekit.authoring;

import machinekit.authoring.JointControls.JointControl;
import std.collections.ReadonlyArray;

/** One coordinate that no mate on the part drives. Axes are world axes. */
enum MateFreedom {
  Translate(axis:String);
  Rotate(axis:String);
  /** Travel along the cylinder of concentric mate `mate`. `axis` is its independent coordinate, not its direction. */
  Slide(mate:String, axis:String);
  /** Turn about the cylinder of concentric mate `mate`. */
  Turn(mate:String, axis:String);
}

/** What supplies one placement coordinate. */
enum HandleState {
  /** `setEditablePlacement` accepts it. The value is the authored one: millimetres, or degrees for yaw. */
  Editable(value:Float);
  /** Face or concentric mate `mate` supplies it, from a literal or an expression. */
  MateDriven(mate:String);
  /** It is part of the zero of joint `joint`, which moves the part instead. */
  JointZero(joint:String);
  /** An HXON expression in the placement supplies it. */
  Formula;
}

struct PlacementHandle {
  /** `x`, `y`, `z` or `yaw`. */
  public final axis:String;
  public final state:HandleState;
}

struct JointMotion {
  public final control:JointControl;
  /** False when an HXON expression drives the joint coordinate. */
  public final editable:Bool;
}

/**
 * How one linked part can still move, read from the rules authored on it.
 *
 * This counts coordinates that the directed mates leave undriven, relative to the parents. It is not the rank of a
 * constraint system: contact, collisions, joint limits and motion of the parents are not considered. A face mate
 * drives one translation only, so rotations stay listed although a turn can leave it without a flat face to measure.
 *
 * Freedoms and handles do not correspond one to one. A formula removes a handle but no freedom. A concentric mate
 * without twist leaves one turn, yet yaw stays editable: the mate realigns the part after applying it.
 */
class PlacementFreedom {
  static final HANDLES = ["x", "y", "z", "yaw"];

  /** Freedoms left by the mates, without the one that `joint` controls. Empty for a jointed part. */
  public final freedoms:ReadonlyArray<MateFreedom>;
  /** Always `x`, `y`, `z` and `yaw`, in that order. */
  public final handles:ReadonlyArray<PlacementHandle>;
  public final joint:Null<JointMotion>;

  function new(freedoms:Array<MateFreedom>, handles:Array<PlacementHandle>, joint:Null<JointMotion>) {
    this.freedoms = freedoms;
    this.handles = handles;
    this.joint = joint;
  }

  /** Null unless `id` is a directly linked part. Pattern copies, nested parts and linked assemblies have no mates. */
  public static function describe(source:RecipeDocument, id:String):Null<PlacementFreedom> {
    if (source.document.byId(id)?.kind != "linkedPart") return null;
    // Two concentric mates always share a driven coordinate, so an accepted part has at most one.
    final line = source.coaxialMates().find(mate -> mate.child == id);
    final control = JointControls.forChild(source, id);

    final mounted = source.placementParent(id) != null;
    function driver(axis:String):Null<String> return source.placementDriver(id, axis);
    function state(axis:String):HandleState {
      final mate = mounted ? null : driver(axis);
      if (mate != null) return MateDriven(mate);
      if (control != null) return JointZero(control.id);
      final value = source.editablePlacementValue(id, axis);
      return value == null ? Formula : Editable(value);
    }

    final freedoms:Array<MateFreedom> = [];
    // A joint is accepted only on a mate that leaves exactly the motion it controls.
    if (control == null && !mounted) {
      if (line != null) {
        if (driver(line.axis) == null) freedoms.push(Slide(line.id, line.axis));
        if (line.twist == null) freedoms.push(Turn(line.id, line.axis));
      } else {
        for (axis in ["x", "y", "z"]) {
          if (driver(axis) == null) freedoms.push(Translate(axis));
        }
        for (axis in ["x", "y", "z"]) freedoms.push(Rotate(axis));
      }
    }
    final motion = control == null ? null : new JointMotion(control, JointControls.editableValue(source, control));
    return new PlacementFreedom(freedoms, [for (axis in HANDLES) new PlacementHandle(axis, state(axis))], motion);
  }
}
