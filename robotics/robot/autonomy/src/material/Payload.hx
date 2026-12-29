package materia.robot.material;

/** Physical payload dimensions and center of mass, expressed in metres and kilograms. */
class Payload {

  public function new(public final massKg:Float,
      public final lengthMeters:Float,
      public final widthMeters:Float,
      public final heightMeters:Float,
      public final centerOfMassForwardMeters:Float,
      public final centerOfMassLateralMeters:Float = 0.0,
      public final centerOfMassAboveBaseMeters:Float = 0.0) {
    for (value in [
      massKg,
      lengthMeters,
      widthMeters,
      heightMeters,
      centerOfMassForwardMeters,
      centerOfMassLateralMeters,
      centerOfMassAboveBaseMeters
    ]) {
      if (!Math.isFinite(value)) throw "Payload values must be finite";
    }
    if (massKg <= 0.0 || lengthMeters <= 0.0
      || widthMeters <= 0.0 || heightMeters <= 0.0 || centerOfMassForwardMeters < 0.0 || centerOfMassAboveBaseMeters
      < 0.0) {
      throw "Payload mass, dimensions, and center of mass must be physically valid";
    }
  }
}
