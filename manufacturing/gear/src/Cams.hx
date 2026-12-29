package materia.gear;

/** Cam lookup by name: cosine, ellipse, four-roller, resal. */
class Cams {
  public static function make(name:String, neutralRadius:Float, w0:Float):Cam {
    return switch name {
      case "cosine": CosineCam(w0);
      case "ellipse": EllipseCam(neutralRadius, w0);
      case "four-roller": FourRollerCam(neutralRadius, w0);
      case "resal": ResalCam(w0);
      default: throw 'unknown cam "$name"';
    };
  }
}
