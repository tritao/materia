package processkit.screwdriving;

/** Program codes are commissioned explicitly; no slot-to-bit or reverse/start convention is guessed. */
typedef ScrewdriverIoProgram = {
  var slot:Int;
  var code:Int;
}

/** Active-high, binary program pins in least-significant-bit order.
    Each controller's physical polarity conversion belongs in its I/O implementation. */
class ScrewdriverIoProfile {
  public final programBits:Array<Int>;
  public final programs:Array<ScrewdriverIoProgram>;
  /** Commissioned reverse may require the start output as well. */
  public final reverseNeedsStart:Bool;
  public function new(programBits:Array<Int>,
      programs:Array<ScrewdriverIoProgram>,
      public final start:Int,
      public final reverse:Int,
      public final vacuum:Int,
      public final ready:Int,
      public final ok:Int,
      public final nok:Int,
      reverseNeedsStart:Bool,
      public final clockId:String,
      public final maximumAge:Float) {
    if (programBits == null || programBits.length < 1 || programBits.length > 16 || programs == null
      || programs.length == 0 || clockId == null || clockId.trim() == "" || !Math.isFinite(maximumAge)
      || maximumAge <= 0) {
      throw "Screwdriver I/O needs commissioned program bits, slots, clock and feedback age";
    }
    final outputs = programBits.copy();
    outputs.push(start);
    outputs.push(reverse);
    outputs.push(vacuum);
    distinct(outputs, "output");
    distinct([ready, ok, nok], "input");
    final copied:Array<ScrewdriverIoProgram> = [];
    for (program in programs) {
      if (program == null || program.slot <= 0 || program.code < 0 || program.code
        >= (1 << programBits.length)) {
        throw "Screwdriver I/O program code does not fit its commissioned bits";
      }
      for (prior in copied) {
        if (prior.slot == program.slot
          || prior.code == program.code) {
          throw "Screwdriver I/O needs distinct slots and program codes";
        }
      }
      copied.push({slot: program.slot, code: program.code});
    }
    this.programBits = programBits.copy();
    this.programs = copied;
    this.reverseNeedsStart = reverseNeedsStart;
  }
  static function distinct(pins:Array<Int>, kind:String):Void {
    for (i in 0...pins.length) {
      if (pins[i] < 0 || pins[i] > 65535) throw 'Screwdriver I/O $kind pin is outside 0..65535';
      for (j in 0...i) {
        if (pins[i] == pins[j]) throw 'Screwdriver I/O $kind pins must be distinct';
      }
    }
  }
  public function code(slot:Int):Int {
    for (program in programs) {
      if (program.slot == slot) return program.code;
    }
    throw 'Screwdriver I/O has no commissioned program slot $slot';
  }
  public function copy():ScrewdriverIoProfile return ScrewdriverIoProfile(programBits,
    programs,
    start,
    reverse,
    vacuum,
    ready,
    ok,
    nok,
    reverseNeedsStart,
    clockId,
    maximumAge);
}
