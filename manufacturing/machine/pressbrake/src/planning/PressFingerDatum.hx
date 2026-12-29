package materia.machine.pressbrake.planning;

/** One physical finger contact connector at zero backgauge travel, in press-frame mm. */
class PressFingerDatum {
  public function new(public final id:String, public final x:Float, public final y:Float, public final z:Float) {
    if (id == null || id == "" || !Math.isFinite(x)
      || !Math.isFinite(y) || !Math.isFinite(z)) {
      throw "Finger contact datum needs an identity and finite coordinates";
    }
  }
}
