package cnckit.hotwire;

/**
  FOAMCUTTER_XYUV, no extruder, nonrotating I/J named by the wire letters,
  INCH_MODE_SUPPORT, ordinary static spindle output, and pause support.
  Initial feed and startup S must match the firmware configuration.
 **/
class MarlinFoamSettings {
  public final initialFeed:Float;
  public final startupS:Float;
  public final rapid:MarlinRapidMode;

  public function new(initialFeed:Float, startupS:Float, rapid:MarlinRapidMode = SharedFeed) {
    if (!Math.isFinite(initialFeed) || initialFeed <= 0 || !Math.isFinite(startupS) || startupS < 0)
      throw "Marlin foam needs explicit initial feed, startup S and G0 configuration";
    switch rapid {
      case FixedFeed(speed), SeparateFeed(speed):
        if (!Math.isFinite(speed) || speed <= 0) throw "Marlin G0 speed must be finite and positive";
      case SharedFeed:
    }
    this.initialFeed = initialFeed;
    this.startupS = startupS;
    this.rapid = rapid;
  }
}
