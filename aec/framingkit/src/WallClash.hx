package framingkit;

/** Component IDs are wall-local. Fastener IDs already include the wall ID. */
struct JunctionPart {
  public final host:String;
  public final member:String;
  public final pin:String = "";
  public function id():String return pin == "" ? host + "/" + member : pin;
}

struct WallClash {
  public final a:JunctionPart;
  public final b:JunctionPart;
  public final volume:Float;
  public function key():String return a.id() + " vs " + b.id();
  public function detail():String return key() + " (" + Math.fround(volume * 1000.0) / 1000.0 + " mm³)";
}
