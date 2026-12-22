package cadkit.sketch.edit;

/** A reference from outside a pattern to one of its generated instances. */
class PatternDependency {
  public final id:String;
  public final kind:String;
  public final constraint:Bool;
  public final instance:Int;
  public final target:String;

  public function new(id:String, kind:String, constraint:Bool, instance:Int, target:String) {
    this.id = id;
    this.kind = kind;
    this.constraint = constraint;
    this.instance = instance;
    this.target = target;
  }

  public function describe():String return 'Instance $instance · $kind $id uses $target';
}
