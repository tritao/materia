package materia.process.screwdriving.feeding;

/** Commissioned pins and timing for `ScrewFeederIoProfile`; omit uninstalled diagnostic inputs. */
typedef ScrewFeederIoProfileSpec = {
  enablePin:Int,
  requestPin:Int,
  readyPin:Int,
  presentPin:Int,
  ?emptyPin:Int,
  ?jamPin:Int,
  clockId:String,
  maximumAge:Float,
  deliveryTimeout:Float
};

/** Commissioned pins and timing; an uninstalled diagnostic input has no pin. */
class ScrewFeederIoProfile {
  public final enablePin:Int;
  public final requestPin:Int;
  public final readyPin:Int;
  public final presentPin:Int;
  public final emptyPin:Null<Int>;
  public final jamPin:Null<Int>;
  public final clockId:String;
  public final maximumAge:Float;
  public final deliveryTimeout:Float;
  public function new(spec:ScrewFeederIoProfileSpec) {
    if (spec == null || spec.clockId == null || spec.clockId.trim() == ""
      || !Math.isFinite(spec.maximumAge) || spec.maximumAge <= 0 || !Math.isFinite(spec.deliveryTimeout)
      || spec.deliveryTimeout <= spec.maximumAge) {
      throw "Screw feeder needs a source clock, feedback age and longer delivery timeout";
    }
    distinct([spec.enablePin, spec.requestPin]);
    final inputs = [spec.readyPin, spec.presentPin];
    final emptyValue = spec.emptyPin;
    final jamValue = spec.jamPin;
    if (emptyValue != null) inputs.push(emptyValue);
    if (jamValue != null) inputs.push(jamValue);
    distinct(inputs);
    enablePin = spec.enablePin;
    requestPin = spec.requestPin;
    readyPin = spec.readyPin;
    presentPin = spec.presentPin;
    emptyPin = emptyValue;
    jamPin = jamValue;
    clockId = spec.clockId;
    maximumAge = spec.maximumAge;
    deliveryTimeout = spec.deliveryTimeout;
  }
  static function distinct(pins:Array<Int>):Void {
    for (i in 0...pins.length) {
      if (pins[i] < 0 || pins[i] > 65535) throw "Screw feeder pin is outside 0..65535";
      for (j in 0...i) {
        if (pins[i] == pins[j]) throw "Screw feeder pins must be distinct in their direction";
      }
    }
  }
  public function copy():ScrewFeederIoProfile return ScrewFeederIoProfile({
    enablePin: enablePin,
    requestPin: requestPin,
    readyPin: readyPin,
    presentPin: presentPin,
    emptyPin: emptyPin,
    jamPin: jamPin,
    clockId: clockId,
    maximumAge: maximumAge,
    deliveryTimeout: deliveryTimeout
  });
}
