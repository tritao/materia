package tests;

import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventPump;

/** Owns the native event runtime for a test that supplies host services without a window. */
class TestEventRuntime {
  public static function withEvents<T>(run:EventPump->T):T {
    var runtime = Runtime.start();
    var result:T;
    try {
      result = run(runtime.events);
    } catch (error:Exception) {
      runtime.dispose();
      throw error;
    }
    runtime.dispose();
    return result;
  }
}
