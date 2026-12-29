package materia.machine.milling;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.PartRecordings;
import materia.machine.motion.ServoMotor;
import std.thread.Once;

/** Assumed compact 2.2 kW / 8000 rpm motor, including its mounting flange.
 * This is not the much larger motor in the Automation Technology kit. */
class Bt30SpindleMotor extends ServoMotor {
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.milling.bt30-spindle-motor-study",
      [],
      v -> Bt30SpindleMotor()).numbered(_ -> "BT30-MOTOR-ASSUMED-2200W-8000RPM"));
  }
  public function new() {
    final speed = 8000 * 2 * Math.PI / 60;
    final torque = 2200 / speed;
    super({
      designation: "ASSUMED-BT30-MOTOR-2200W",
      ratedTorque: torque,
      peakTorque: 2 * torque,
      ratedSpeed: speed,
      maxSpeed: speed,
      rotorInertia: 0.002,
      encoderCounts: 4096,
      bodyDiameter: 90,
      bodyLength: 160,
      shaftDiameter: 20,
      shaftLength: 30,
      electrical: ServoMotor.acWinding(torque, speed)
    },
      Assumed);
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());
  override public function mounting():Null<materia.machine.motion.MotorFlange> return flange();

  static function flange():materia.machine.motion.MotorFlange return {
    face: 110,
    flangeThickness: 10,
    pilotDiameter: 40,
    pilotHeight: 2,
    holeDiameter: 5.5,
    holes: [{x: -30, y: -30}, {x: 30, y: -30}, {x: 30, y: 30}, {x: -30, y: 30}]
  };
  /** Continuous axial envelope, retaining the narrower body above its flange. */
  override public function axialEnvelope(minOffset:Float, maxOffset:Float, includeShaft:Bool = false):Part {
    if (!Math.isFinite(minOffset)
      || !Math.isFinite(maxOffset) || minOffset > maxOffset) {
      throw "Invalid motor axial envelope";
    }
    final side = 110 / 2;
    return PartRecordings.evaluate(b -> {
      final parts:Array<Feature> = [
        b.label(b.cylinderZ(rating.bodyDiameter / 2, -rating.bodyLength + minOffset, maxOffset), "Body"),
        b.label(b.boxBetween(-side, side, -side, side, -10 + minOffset, maxOffset), "Flange"),
        b.label(b.cylinderZ(20, minOffset, 2 + maxOffset), "Pilot")
      ];
      if (includeShaft) {
        parts.push(b.label(b.cylinderZ(rating.shaftDiameter / 2, minOffset,
          rating.shaftLength + maxOffset), "Shaft"));
      }
      b.unionAll(parts);
    });
  }

  /**
   * A round body behind a square mounting flange with a pilot boss on its face; the envelope fills the clearance holes and the
   * pilot bore. The drawn body is the motor's mass model.
   */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final flange = flange();
    final side = flange.face;
    final t = flange.flangeThickness;
    final pilot = flange.pilotDiameter / 2;
    final axis = Vector.Z();
    final origin = Vector(0, 0, 0);
    final body = b.label(b.cylinderAlong(origin, axis, rating.bodyDiameter / 2, -rating.bodyLength, -t), "Body");
    final plate = b.label(b.boxBetween(-side / 2, side / 2, -side / 2, side / 2, -t, 0), "Flange");
    final boss = b.label(b.cylinderAlong(origin, axis, pilot, 0, flange.pilotHeight), "Pilot");
    final motor = b.label(b.unionAll([body, plate, boss]), "Motor");
    if (detail == Envelope) return motor;
    final tools:Array<Feature> = [b.cylinderAlong(origin, axis, rating.shaftDiameter / 2 + 0.5, -1,
      flange.pilotHeight + 1)];
    final labels = ["shaft bore"];
    for (h in flange.holes) {
      tools.push(b.cylinderAlong(Vector(h.x, h.y, 0), axis, flange.holeDiameter / 2, -t - 1, 1));
      labels.push("flange hole " + (h.y < 0 ? "front " : "back ") + (h.x < 0 ? "left" : "right"));
    }
    return b.label(b.cutAll(motor, tools, labels), "Shaft bore and flange holes");
  }

  override public function massGeometry():Null<Part> return null;
}
