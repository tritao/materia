package sensorkit.render;

import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import nativekit.scene.Transform;
import sensorkit.LaserDeliveryQueue;
import sensorkit.LaserDeliveryQueue.LaserDeliverySample;

/** One rendered sensor epoch, paced and delivered on the host's source clock. */
class SceneLaserSource<T> {
  public final sensor:SceneLaserProfiler;
  public final frame:String;
  public final clock:String;
  public final periodSeconds:Float;
  public final latencySeconds:Float;
  final queue:LaserDeliveryQueue<T>;
  var sequence:Int = 0;
  var nextCapture:Float = 0;
  var lastNow:Float = -1;

  public function new(sensor:SceneLaserProfiler, frame:String, clock:String, rateHz:Float, latencySeconds:Float,
      capacity:Int = 32) {
    if (frame == "" || !Math.isFinite(rateHz) || rateHz <= 0 || !Math.isFinite(latencySeconds)
      || latencySeconds < 0) {
      throw "Invalid rendered laser source configuration";
    }
    this.sensor = sensor;
    this.frame = frame;
    this.clock = clock;
    periodSeconds = 1 / rateHz;
    this.latencySeconds = latencySeconds;
    queue = new LaserDeliveryQueue<T>(clock, capacity);
  }

  /** A missed sample is not synthesized from a later plant pose. */
  public function captureDue(now:Float):Bool {
    checkTime(now);
    return now + 1e-9 >= nextCapture;
  }

  /** The host supplies camera, plant view and immutable context from this same instant. */
  public function capture(now:Float, renderer:SceneRenderer, snapshot:SceneSnapshot, cameraWorld:Transform,
      captureView:SceneView, context:T):Bool {
    if (!captureDue(now)) return false;
    if (context == null) throw "Rendered laser source needs capture-time plant view and context";
    var profile = sensor.capture(renderer, snapshot, cameraWorld, frame, sequence + 1, now, now + latencySeconds,
      clock, captureView);
    queue.enqueue(profile, context);
    sequence++;
    // Restart pacing at the actual capture instant; never replay missed history.
    nextCapture = now + periodSeconds;
    return true;
  }

  public function deliver(now:Float):Array<LaserDeliverySample<T>> {
    checkTime(now);
    return queue.deliver(now);
  }

  /** A reset of the source clock requires a new source epoch, not this method. */
  public function clear():Void queue.clear();

  function checkTime(now:Float):Void {
    if (!Math.isFinite(now) || now < 0 || now + 1e-9 < lastNow) throw "Rendered laser source clock moved backwards";
    lastNow = now;
  }
}
