package materia.robot.model;

import materia.hardware.ProcessVelocityDriveSpec;

/** Analog process channels selecting a signed velocity for one continuous joint. */
class ProcessVelocityDrive {
  /** Radians per second for one unit of the speed channel. */
  public final radiansPerSpeedUnit:Float;

  public function new(public final speedChannel:String, public final directionChannel:String,
      radiansPerSpeedUnit:Float) {
    if (speedChannel == null || speedChannel == "" || directionChannel == null
      || directionChannel == "" || speedChannel == directionChannel || !(radiansPerSpeedUnit > 0.0)
      || !Math.isFinite(radiansPerSpeedUnit)) {
      throw "Process velocity drive needs two analog channels and a positive finite speed scale";
    }
    this.radiansPerSpeedUnit = radiansPerSpeedUnit;
  }

  public static function fromSpec(spec:ProcessVelocityDriveSpec):ProcessVelocityDrive
    return ProcessVelocityDrive(spec.speedChannel, spec.directionChannel, spec.radiansPerSpeedUnit);

  public function toSpec():ProcessVelocityDriveSpec return {
    speedChannel: speedChannel,
    directionChannel: directionChannel,
    radiansPerSpeedUnit: radiansPerSpeedUnit
  };
}
