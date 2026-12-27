package cadkit.parametric;

class DefinitionOutput {
  public static inline final Geometry:String = "geometry";
  public static inline final Tool:String = "tool";
  public final name:String;
  public final purpose:String;

  public function new(name:String, purpose:String) {
    if (name == null
      || name.trim() == "") {
      throw new ParametricError("definition output name must not be empty");
    }
    switch purpose {
      case "geometry", "tool":
      default:
        throw new ParametricError("unsupported definition output purpose: " + purpose);
    }
    this.name = name;
    this.purpose = purpose;
  }
}
