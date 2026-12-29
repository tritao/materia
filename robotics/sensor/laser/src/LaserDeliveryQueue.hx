package materia.sensor.laser;

/** Measurement and its capture context travel together through delayed delivery. */
class LaserDeliverySample<T> {

  public function new(public final profile:LaserProfile, public final context:T) {}
}

/** Bounded source-clock delivery queue. It never recomputes a pose at delivery. */
class LaserDeliveryQueue<T> {
  var pending:Array<LaserDeliverySample<T>> = [];
  var sequence:Int = -1;
  var captureTime:Float = -1;
  var lastDeliveryTick:Float = -1;
  public var length:Int {
    get return pending.length;
  }

  public function new(public final clock:String, public final capacity:Int = 32) {
    if (clock == "" || capacity < 1) throw "Laser delivery needs a clock and queue capacity";
  }

  /** Context must be an immutable capture snapshot, supplied by the sensor host. */
  public function enqueue(profile:LaserProfile, context:T):Void {
    if (profile.clock != clock || context == null) throw "Laser delivery capture context or clock differs";
    if (profile.sequence <= sequence || profile.captureTime <= captureTime)
      throw "Laser delivery capture is replayed or out of order";
    if (pending.length >= capacity) throw "Laser delivery queue overflow";
    pending.push(LaserDeliverySample(profile, context));
    pending.sort((a, b) -> if (a.profile.deliveryTime < b.profile.deliveryTime) -1 else if (a.profile.deliveryTime
      > b.profile.deliveryTime) 1 else a.profile.sequence - b.profile.sequence);
    sequence = profile.sequence;
    captureTime = profile.captureTime;
  }

  public function deliver(now:Float):Array<LaserDeliverySample<T>> {
    if (!Math.isFinite(now) || now < 0 || now + 1e-9 < lastDeliveryTick)
      throw "Laser delivery source clock moved backwards";
    lastDeliveryTick = now;
    final ready:Array<LaserDeliverySample<T>> = [];
    while (pending.length > 0 && pending[0].profile.deliveryTime <= now) {
      final sample = pending.shift();
      if (sample != null) ready.push(sample);
    }
    return ready;
  }

  /** Clear queued observations when leaving a run, retaining source sequence checks. */
  public function clear():Void pending = [];
}
