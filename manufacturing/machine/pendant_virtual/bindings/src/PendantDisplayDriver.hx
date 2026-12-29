package materia.machine.pendant.device;

import materia.machine.operator.PendantDisplaySignals;
import materia.project.LiveDisplay;
import std.bytes.Bytes;

/**
 * Fills a pendant's OLED with what the pendant firmware's own core draws. The pendant itself is a `PendantDevice`, shared with the
 * other outputs of the same pendant; this is the view of its screen.
 */
class PendantDisplayDriver implements LiveDisplaySource implements std.Disposable {
  /** The module's colour: lit pixels in a cool white, scaled down when the core dims the display. */
  static inline final RED:Int = 200;
  static inline final GREEN:Int = 230;
  static inline final BLUE:Int = 255;

  final device:PendantDevice;
  var released = false;
  var lastChecksum:Int = 0;
  var lastPower:Int = -1;
  var started = false;

  /** Makes this driver available to the editor under `PendantDisplaySignals.SOURCE`. */
  public static function register():Void {
    LiveDisplays.register(PendantDisplaySignals.SOURCE, config -> PendantDisplayDriver(config));
  }

  public function new(config:LiveDisplayConfig) {
    device = PendantDevice.acquire(config);
  }

  public function width():Int return VirtualPendant.WIDTH;

  public function height():Int return VirtualPendant.HEIGHT;

  public function takeJogs():Array<LiveJog> return device.takeJogs();

  public function release():Void {
    if (released) return;
    released = true;
    device.release();
  }

  public function dispose():Void {
    release();
  }

  public function advance(nowMs:Int, inputs:LiveInputs):Null<Bytes> {
    device.update(nowMs, inputs);
    final power = device.displayPower(nowMs);
    final checksum = device.checksum(nowMs);
    if (started && power == lastPower && checksum == lastChecksum) return null;
    started = true;
    lastPower = power;
    lastChecksum = checksum;
    final pixels = device.pixels(nowMs);
    final scale = power == VirtualPendant.POWER_DIM ? 0.3 : 1.0;
    final out = Bytes.alloc(pixels.length * 4);
    for (i in 0...pixels.length) {
      final lit = pixels.get(i) != 0;
      out.set(i * 4, lit ? (RED * scale).toInt() : 0);
      out.set(i * 4 + 1, lit ? (GREEN * scale).toInt() : 0);
      out.set(i * 4 + 2, lit ? (BLUE * scale).toInt() : 0);
      out.set(i * 4 + 3, 255);
    }
    return out;
  }
}
