package materia.machine.transmission;

/** Parts are valid individually but cannot work together in this transmission. */
class TransmissionDesignError extends Exception {
  public function new(message:String) super(message);
}
