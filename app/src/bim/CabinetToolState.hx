package app.bim;

import std.Observable;

/** What the Cabinets tool places next. Every open building shares it, so it keeps its values between uses. */
class CabinetToolState implements Observable {
  public static final shared = new CabinetToolState();

  public var countText:String = "3";
  public var side:String = "positive";

  function new() {}

  /** The typed number of cabinets, or zero when it is not a positive whole number. */
  public function count():Int {
    final typed = Int.parse(countText.trim()).unwrapOr(0);
    return typed > 0 ? typed : 0;
  }
}
