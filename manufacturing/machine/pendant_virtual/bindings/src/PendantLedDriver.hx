package materia.machine.pendant.device;

import materia.machine.operator.PendantDisplaySignals;
import materia.project.LiveDisplay;
import std.bytes.Bytes;

/**
 * Lights a key's cap: the picture is one colour, the key's own, bright while the pendant's core says the key's LED is on and
 * dim (the cap's colour showing through) while it is off. A view of the shared `PendantDevice`, like the OLED.
 */
class PendantLedDriver implements LiveDisplaySource implements std.Disposable {
  /** The picture is a single colour; the cap's face is a disc that shows it. */
  static inline final SIZE:Int = 4;
  /** The share of the colour an unlit cap keeps. */
  static inline final OFF:Float = 0.25;

  final device:PendantDevice;
  final bit:Int;
  final colour:Array<Int>;
  var released = false;
  var shown = -1;

  /** Makes this driver available to the editor under `PendantDisplaySignals.LED_SOURCE`. */
  public static function register():Void {
    LiveDisplays.register(PendantDisplaySignals.LED_SOURCE, config -> PendantLedDriver(config));
  }

  public function new(config:LiveDisplayConfig) {
    bit = PendantDisplaySignals.keys().indexOf(config.channel);
    if (bit < 0) throw 'The pendant has no key LED called "${config.channel}"';
    colour = PendantDisplaySignals.ledColour(config.channel);
    device = PendantDevice.acquire(config);
  }

  public function width():Int return SIZE;

  public function height():Int return SIZE;

  public function takeJogs():Array<LiveJog> return [];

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
    final on = (device.leds(nowMs) >> bit) & 1;
    if (on == shown) return null;
    shown = on;
    final scale = on == 1 ? 1.0 : OFF;
    final out = Bytes.alloc(SIZE * SIZE * 4);
    for (i in 0...SIZE * SIZE) {
      out.set(i * 4, (colour[0] * scale).toInt());
      out.set(i * 4 + 1, (colour[1] * scale).toInt());
      out.set(i * 4 + 2, (colour[2] * scale).toInt());
      out.set(i * 4 + 3, 255);
    }
    return out;
  }
}
