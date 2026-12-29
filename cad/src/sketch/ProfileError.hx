package materia.cad.sketch;

class ProfileError extends Exception {
  public final entityIds:Array<String>;
  public function new(public final kind:String, entityIds:Array<String>, message:String) {
    this.entityIds = entityIds.copy();
    super(message);
  }
}
