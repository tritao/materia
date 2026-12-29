package materia.process.screwdriving;

/** Program codes are commissioned explicitly; no slot-to-bit or reverse/start convention is guessed. */
typedef ScrewdriverIoProgram = {
  var slot:Int;
  var code:Int;
}

/** Commissioned pinout, program table and timing for `ScrewdriverIoProfile`. */
typedef ScrewdriverIoProfileSpec = {
  programBits:Array<Int>,
  programs:Array<ScrewdriverIoProgram>,
  start:Int,
  reverse:Int,
  vacuum:Int,
  ready:Int,
  ok:Int,
  nok:Int,
  reverseNeedsStart:Bool,
  clockId:String,
  maximumAge:Float
};

/** Active-high, binary program pins in least-significant-bit order.
    Each controller's physical polarity conversion belongs in its I/O implementation. */
class ScrewdriverIoProfile {
  public final programBits:Array<Int>;
  public final programs:Array<ScrewdriverIoProgram>;
  public final start:Int;
  public final reverse:Int;
  public final vacuum:Int;
  public final ready:Int;
  public final ok:Int;
  public final nok:Int;
  /** Commissioned reverse may require the start output as well. */
  public final reverseNeedsStart:Bool;
  public final clockId:String;
  public final maximumAge:Float;
  public function new(spec:ScrewdriverIoProfileSpec) {
    if (spec == null || spec.programBits == null || spec.programBits.length < 1 || spec.programBits.length > 16
      || spec.programs == null || spec.programs.length == 0 || spec.clockId == null || spec.clockId.trim() == ""
      || !Math.isFinite(spec.maximumAge) || spec.maximumAge <= 0) {
      throw "Screwdriver I/O needs commissioned program bits, slots, clock and feedback age";
    }
    final outputs = spec.programBits.copy();
    outputs.push(spec.start);
    outputs.push(spec.reverse);
    outputs.push(spec.vacuum);
    distinct(outputs, "output");
    distinct([spec.ready, spec.ok, spec.nok], "input");
    final copied:Array<ScrewdriverIoProgram> = [];
    for (program in spec.programs) {
      if (program == null || program.slot <= 0 || program.code < 0 || program.code
        >= (1 << spec.programBits.length)) {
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
    programBits = spec.programBits.copy();
    programs = copied;
    start = spec.start;
    reverse = spec.reverse;
    vacuum = spec.vacuum;
    ready = spec.ready;
    ok = spec.ok;
    nok = spec.nok;
    reverseNeedsStart = spec.reverseNeedsStart;
    clockId = spec.clockId;
    maximumAge = spec.maximumAge;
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
  public function copy():ScrewdriverIoProfile return ScrewdriverIoProfile({
    programBits: programBits,
    programs: programs,
    start: start,
    reverse: reverse,
    vacuum: vacuum,
    ready: ready,
    ok: ok,
    nok: nok,
    reverseNeedsStart: reverseNeedsStart,
    clockId: clockId,
    maximumAge: maximumAge
  });
}
