package machinekit.testing;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.motion.NemaStepper;

/**
 * A printable L bracket for a NEMA stepper, in the orientation it prints in: the motor plate lies on the bed (the
 * pilot and the bolt pattern are vertical holes through it) and a wall rises from its rear edge, drilled for two
 * screws. Centred on its origin in x and y, standing on z = 0. The demo print of the printer example.
 */
class NemaMountBracketFixture extends MachineComponent {
  public final motor:NemaStepper;
  public final plate:Float;
  public final wallHeight:Float;
  public final wallScrewDiameter:Float;

  public function new(motor:NemaStepper, plate:Float = 4.0, wallHeight:Float = 30.0, wallScrewDiameter:Float = 4.4) {
    super('MOTOR-BRACKET-${motor.designation}', 'Printable bracket for ${motor.designation}', "plastic", true);
    this.motor = motor;
    this.plate = plate;
    this.wallHeight = wallHeight;
    this.wallScrewDiameter = wallScrewDiameter;
    addFacet(new machinekit.component.ProcurementIntent(Make("3D printing")));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var face = motor.spec.face;
    var base = b.label(b.boxBetween(-face / 2, face / 2, -face / 2, face / 2, 0, plate), "Plate");
    var wall = b.label(b.boxBetween(-face / 2, face / 2, face / 2 - plate, face / 2, 0, wallHeight), "Wall");
    var body = b.label(b.unionAll([base, wall]), "Bracket");
    if (detail == Envelope) return body;
    var tools:Array<cadkit.parametric.Feature> = [b.cylinderZ(motor.spec.pilotDiameter / 2 + 0.1, -1, plate + 1)],
      labels = ["Pilot"];
    for (k => point in motor.boltPattern()) {
      tools.push(b.cylinderZ(1.7, -1, plate + 1, point.x, point.y));
      labels.push('Motor bolt ${k + 1}');
    }
    for (k => side in [-1, 1]) {
      tools.push(b.cylinderAlong(new Vector(side * face / 4, 0, wallHeight / 2),
        Vector.Y(), wallScrewDiameter / 2, face / 2 - plate - 1, face / 2 + 1));
      labels.push('Wall screw ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Drilled bracket");
  }
}
