package materia.arch;

/** A round model distance and its exact span in pixels or paper millimetres. */
struct PlanScale {
  public final mm:Float;
  public final span:Float;

  public static function fit(unitsPerMM:Float, limit:Float):PlanScale {
    final capacity = limit / unitsPerMM;
    if (capacity <= 0 || !capacity.isFinite()) throw Exception("Invalid drawing scale");
    var step = 1.0;
    while (step * 10 <= capacity) step *= 10;
    while (step > capacity) step /= 10;
    final mm = step * (if (step * 5 <= capacity) 5 else if (step * 2 <= capacity) 2 else 1);
    return PlanScale(mm, mm * unitsPerMM);
  }

  public function label():String {
    if (mm >= 1000000) return '${mm / 1000000} km';
    if (mm >= 1000) return '${mm / 1000} m';
    return '$mm mm';
  }
}
