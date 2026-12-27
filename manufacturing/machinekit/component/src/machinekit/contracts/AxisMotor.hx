package machinekit.contracts;

import machinekit.component.MachineComponent;
import machinekit.component.MountingHoles;

import cadkit.modeling.Part;
import machinekit.contracts.ElectricalRatings.MotorFlange;

/** Mechanical interface of an axis motor: its mounting flange, its shaft, and the holes a plate is cut with to receive it. */
class AxisMotor {
  public final part:MachineComponent;
  public final flange:MotorFlange;
  public final face:Float;
  public final shaftDiameter:Float;
  public final shaftLength:Float;
  final holes:(Float) -> Array<cadkit.parametric.HoleSpec>;
  final tappedHoles:Null<(Float) -> Array<cadkit.parametric.HoleSpec>>;

  public function new(part:MachineComponent,
      flange:MotorFlange,
      shaftDiameter:Float,
      shaftLength:Float,
      holes:(Float) -> Array<cadkit.parametric.HoleSpec>,
      ?tappedHoles:(Float) -> Array<cadkit.parametric.HoleSpec>) {
    this.tappedHoles = tappedHoles;
    if (part.motorDrive() == null) throw 'Axis motor ' + part.designation + ' has no drive ratings';
    var face = flange.face;
    for (value in [face,
      shaftDiameter, shaftLength]) {
      if (!Math.isFinite(value) || value <= 0) throw 'Invalid axis motor interface';
    }
    this.part = part;
    this.flange = flange;
    this.face = face;
    this.shaftDiameter = shaftDiameter;
    this.shaftLength = shaftLength;
    this.holes = holes;
  }

  /** The holes a plate `depth` thick ahead of the flange is cut with: the pilot and the bolt clearances. */
  public function mountingHoles(depth:Float):Array<cadkit.parametric.HoleSpec> return holes(depth);

  /** Those holes' tools as one owned solid in the flange frame; the caller closes it. */
  public function mountingCutout(depth:Float):Part return MountingHoles.tool(holes(depth));

  /** The holes for a tapped host (tap-drill holes), where the flange has clearance holes; null otherwise. */
  public function tappedHostHoles():Null<(Float) -> Array<cadkit.parametric.HoleSpec>> return tappedHoles;

  public static function of(part:MachineComponent):AxisMotor {
    var result = part.axisMotor();
    if (result == null) throw 'Component ' + part.designation + ' does not declare an axis motor interface';
    return result;
  }
}
