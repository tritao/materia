package materia.cad.sketch.edit;

/** A reference from outside a pattern to one of its generated instances. */
class PatternDependency {

  public function new(public final id:String, public final kind:String, public final constraint:Bool,
      public final instance:Int, public final target:String) {}

  public function describe():String return 'Instance $instance · $kind $id uses $target';
}
