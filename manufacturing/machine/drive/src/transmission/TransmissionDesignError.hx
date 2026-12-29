package materia.machine.motion.transmission;

/** Parts are valid individually but cannot work together in this transmission. */
class TransmissionDesignError extends Exception {
  public function new(message:String) super(message);
}
