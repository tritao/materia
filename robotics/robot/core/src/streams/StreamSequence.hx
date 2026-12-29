package materia.robot.streams;
/** Latest stream identity observed when a control snapshot was captured. */
class StreamSequence {
  public function new(public final streamId:String, public final kind:String, public final sequence:Int64,
      public final sourceClockId:String) {}
}
