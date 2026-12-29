package materia.toolpath.setup;

import materia.toolpath.path.Provenance;

/** One toolpath point outside the configured machine travel bounds. */
class TravelViolation {

  public function new(public final axis:Int, public final value:Float, public final lower:Float,
      public final upper:Float, public final provenance:Provenance) {}

  public function message():String return '${["X", "Y", "Z"][axis]} travel $value m outside [$lower, $upper] m';
}
