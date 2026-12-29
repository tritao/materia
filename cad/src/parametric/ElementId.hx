package materia.cad.parametric;

class ElementId {
  public final value:String;

  public function new(?value:String) {
    this.value = value == null ? PersistentId.create("element") : PersistentId.validate(value, "element ID");
  }

  public function toString():String return value;
}
