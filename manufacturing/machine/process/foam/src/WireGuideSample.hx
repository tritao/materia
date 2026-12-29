package materia.machine.process.foam;

/** Sampled physical hot-wire guide endpoints and velocity in world metres. */
typedef WireGuideSample = {
  /** Actual left XYZ followed by right XYZ, world metres. */
  final positions:Array<Float>;
  /** Mean endpoint velocity since the preceding sample, world m/s. */
  final velocities:Array<Float>;
  final time:Float;
  final seconds:Float;
}
