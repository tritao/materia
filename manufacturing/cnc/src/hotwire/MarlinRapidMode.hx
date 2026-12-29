package materia.cnc.hotwire;

/**
  The actual Marlin G0_FEEDRATE / VARIABLE_G0_FEEDRATE build contract.
  Speeds are metres per second measured at the faster tower.
 **/
enum MarlinRapidMode {
  SharedFeed;
  FixedFeed(speed:Float);
  SeparateFeed(initialSpeed:Float);
}
