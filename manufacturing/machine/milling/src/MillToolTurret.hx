package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;

/** A swing turret tool changer (DRILL_TAP_PLAN.md DT-D4, DT5): a pocket disc on a carrier that swings about a
 * vertical pivot on the column. Swung in, pocket 0 at index 0 lies on the spindle axis at the pocket plane, the
 * BT30 V-flange's top face; parked, the disc and its tools stand clear of the head's Z path.
 *
 * Frame: origin on the pivot axis at the pocket plane, Z up; the spindle meets the plane at (`spindleX`, `spindleY`)
 * and `MillTurretPart.geometryOf` places the disc from it. Joints:
 * - `swing` (rad): 0 parked, `swingAngle` swung in; it turns the carrier about -Z.
 * - `index` (rad): turns the disc about +Z; pocket k reaches the spindle at index -k·2π/pockets.
 * A production turret drives the swing from Z through a cam; the model sequences it as its own joint.
 */
class MillToolTurret extends MachineAssembly {
  public final values:ComponentValues;
  public final pockets:Int;
  public final pitchRadius:Float;
  public final centreX:Float;
  public final centreY:Float;
  public final swingAngle:Float;
  public final disc:MillTurretPart;

  public final base:Float;

  public function new(?values:ComponentValues) {
    super();
    disc = MillTurretPart(values?.copy()?.setToken("role", "disc"));
    this.values = disc.values().copy();
    pockets = this.values.integer("pockets");
    pitchRadius = this.values.number("pitchRadius");
    swingAngle = this.values.number("swingAngle");
    final g = MillTurretPart.geometryOf(this.values);
    centreX = g.centreX;
    centreY = g.centreY;
    base = g.base;
    addComponent("bracket", part("bracket"));
    addComponent("carrier", part("carrier"), turn(swingAngle));
    addMemberConnector("bracket", "pivot", F.identity());
    // The carrier's own pivot frame carries the parked offset, so joint 0 is parked and `swingAngle` is swung in.
    addMemberConnector("carrier", "pivot", turn(-swingAngle));
    addMateOnAxis("swing", Revolute, "bracket", "pivot", "carrier", "pivot", {
      axis: AssemblyVector(0, 0, -1),
      value: 0,
      limits: {lower: 0, upper: swingAngle, velocity: null, effort: null}
    });
    final centre = F.compose(F.translation(centreX, centreY, 0), turn(base));
    addComponent("disc", disc, F.compose(turn(swingAngle), centre));
    addMemberConnector("carrier", "discAxis", centre);
    addMemberConnector("disc", "axis", F.identity());
    addMateOnAxis("index", Continuous, "carrier", "discAxis", "disc", "axis", {
      axis: AssemblyVector(0, 0, 1),
      value: 0,
      limits: {
        lower: null,
        upper: null,
        velocity: 2 * Math.PI,
        effort: null,
        assumptions: [{quantity: "speed limit", label: "assumed one turn per second index drive"}]
      }
    });
    for (k in 0...pockets) addMemberConnector("disc", 'pocket$k', pocketInDisc(k));
    exposeConnector("mount", "bracket", "mount");
  }

  function part(role:String):MillTurretPart return MillTurretPart(values.copy().setToken("role", role));

  static function turn(a:Float):AssemblyFrame {
    final c = Math.cos(a);
    final s = Math.sin(a);
    return F.fromRotationMatrix(0, 0, 0, [c, -s, 0, s, c, 0, 0, 0, 1]);
  }

  /** Pocket k's centre on the pocket plane, in the disc frame. */
  public function pocketInDisc(k:Int):AssemblyFrame {
    final a = k * 2 * Math.PI / pockets;
    return F.compose(turn(a), F.translation(pitchRadius, 0, 0));
  }

  /** Pocket k in the turret frame at `swing` and `index`. */
  public function pocket(k:Int, swing:Float, index:Float):AssemblyFrame
    return F.compose(turn(swingAngle - swing), F.compose(F.translation(centreX, centreY, 0),
      F.compose(turn(base + index), pocketInDisc(k))));

  /** The index angle that brings pocket k to the spindle. */
  public function indexFor(k:Int):Float return -k * 2 * Math.PI / pockets;

  /** Where the spindle axis meets the pocket plane, in the turret frame. */
  public function exchange():{x:Float, y:Float} return {x: values.number("spindleX"), y: values.number("spindleY")};

  /** Members carried by the swing and the index (for clearance sweeps). */
  public static function swinging(id:String):Bool return id == "carrier" || id == "disc";
}
