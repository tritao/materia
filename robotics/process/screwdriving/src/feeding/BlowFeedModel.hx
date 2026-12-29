package materia.process.screwdriving.feeding;

import materia.process.screwdriving.feeding.ScrewFeederDevice.ScrewFeederReading;

/** Commissioned buffering, transport/air timing, clock and receiver hooks for `BlowFeedModel`. */
typedef BlowFeedModelSpec = {
  inventory:Array<String>,
  capacity:Int,
  trackDelay:Float,
  deliveryDelay:Float,
  timeout:Float,
  airPulse:Float,
  clockId:String,
  receiverReady:() -> Bool,
  received:() -> Bool,
  deposit:(String) -> Void
};

/** Metered bulk transport into an idle tool; air pulse and receipt are separate observations. */
class BlowFeedModel implements ScrewFeederDevice {
  public final transport:ScrewFeederModel;
  final receiptTimeout:Float;
  final airPulse:Float;
  final receiverReady:() -> Bool;
  var now = -1.0;
  var requestedAt = -1.0;
  var inflight = false;
  var fault:Null<String> = null;
  var blocked = false;
  var noseJam = false;
  var transitLoss = false;
  public private(set) var airOn:Bool = false;
  public function new(spec:BlowFeedModelSpec) {
    if (spec == null || spec.receiverReady == null || !Math.isFinite(spec.airPulse) || spec.airPulse <= 0
      || spec.airPulse >= spec.timeout) {
      throw "Blow feed needs receiver readiness and a commissioned finite air pulse shorter than its timeout";
    }
    airPulse = spec.airPulse;
    receiverReady = spec.receiverReady;
    receiptTimeout = spec.timeout;
    final depositCallback = spec.deposit;
    transport = ScrewFeederModel({inventory: spec.inventory,
      capacity: spec.capacity,
      trackDelay: spec.trackDelay,
      deliveryDelay: spec.deliveryDelay,
      deliveryTimeout: spec.timeout,
      clockId: spec.clockId,
      occupied: spec.received,
      deposit: (identity) -> {
        if (!transitLoss) depositCallback(identity);
      }
    });
  }
  public function faultDetail():Null<String> return fault ?? transport.faultDetail();
  public function reading():Null<ScrewFeederReading> {
    final value = transport.reading();
    return value == null ? null : {
      sequence: value.sequence,
      acquiredAt: value.acquiredAt,
      clockId: value.clockId,
      ready: value.ready && fault == null && receiverReady(),
      present: value.present,
      empty: value.empty,
      jammed: blocked || noseJam || value.jammed == true
    };
  }
  public function enable(on:Bool):Void {
    if (!on) {
      safe();
      return;
    }
    final error = faultDetail();
    if (error != null) throw 'Blow-feed fault: $error';
    transport.enable(true);
  }
  public function request():Void {
    final value = reading();
    if (value == null || !value.ready) throw "Blow-feed request needs an idle receiving tool and fresh buffered supply";
    transport.request();
    requestedAt = now;
    airOn = true;
    inflight = true;
  }
  public function safe():Void {
    airOn = false;
    requestedAt = -1;
    inflight = false;
    transport.safe();
  }
  public function setTransitLoss(on:Bool):Void transitLoss = on;
  public function setBlocked(on:Bool):Void blocked = on;
  public function setNoseJam(on:Bool):Void noseJam = on;
  /** The host confirms the delivered identity installed or physically discarded clear of the receiver. */
  public function confirmConsumed(identity:String):Void transport.confirmPickup(identity);
  public function recover():Void {
    if (blocked || noseJam
      || airOn || !receiverReady()) {
      throw "Blow-feed recovery needs cleared tube/nosepiece and a safe idle receiver";
    }
    transport.recover();
    fault = null;
  }
  public function reset():Void {
    safe();
    transport.reset();
    fault = null;
    blocked = false;
    noseJam = false;
    transitLoss = false;
    now = -1;
  }
  public function poll(time:Float):Void {
    if (!Math.isFinite(time) || time < 0 || time < now) {
      fault = "Blow-feed owner clock regressed";
      safe();
      return;
    }
    now = time;
    if (fault == null && (blocked || noseJam)) {
      fault = blocked ? "Blow-feed tube is blocked" : "Blow-feed receiving nosepiece is jammed";
      safe();
    }
    if (inflight && !receiverReady() && transport.delivered == null) {
      fault = "Blow-feed receiver lost readiness during delivery";
      safe();
    }
    transport.poll(time);
    final received = transport.reading();
    if (inflight && received != null && received.present) {
      inflight = false;
      airOn = false;
    }
    if (requestedAt >= 0 && time - requestedAt >= airPulse) airOn = false;
    if (inflight
      && time - requestedAt > receiptTimeout) {
      fault = "Blow-feed receipt timed out: screw missing at nosepiece";
    }
    if (faultDetail() != null) safe();
  }
}
