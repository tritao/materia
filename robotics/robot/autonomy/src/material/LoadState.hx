package materia.robot.material;

/** Immutable observed load condition; unknown is distinct from a confirmed empty fork. */
class LoadState {

  public function new(public final payload:Null<Payload>, public final observed:Bool, public final secured:Bool) {
    if (!observed && (payload != null || secured)) throw "An unobserved load state cannot claim payload or restraint";
    if (secured && payload == null) throw "A secured load state requires a payload";
  }

  public static function unknown():LoadState return LoadState(null, false, false);
  public static function empty():LoadState return LoadState(null, true, false);
  public static function detected(payload:Payload):LoadState {
    if (payload == null) throw "Detected load state requires a payload";
    return LoadState(payload, true, false);
  }

  public static function carried(payload:Payload):LoadState {
    if (payload == null) throw "Carried load state requires a payload";
    return LoadState(payload, true, true);
  }
}
