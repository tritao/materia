package materia.cad.parametric;

class DefinitionOutput {
  public static inline final Geometry:String = "geometry";
  public static inline final Tool:String = "tool";

  public function new(public final name:String, public final purpose:String) {
    if (name == null
      || name.trim() == "") {
      throw ParametricError("definition output name must not be empty");
    }
    switch purpose {
      case "geometry", "tool":
      default:
        throw ParametricError("unsupported definition output purpose: " + purpose);
    }
  }
}
