package materia.machine.assembly;

/** A slash-separated occurrence path; each segment is a local instance name. */
abstract InstancePath(String) to String {
  /** `path` as it is: its segments are checked by the caller. */
  inline function new(path:String) this = path;

  public static function of(path:String):InstancePath {
    if (path == null || path == "") throw "Instance path needs a name";
    for (part in path.split("/")) segment(part);
    return InstancePath(path);
  }

  public static function segment(name:String):String {
    if (name == null || name == ""
      || name.contains("/")) {
      throw 'Instance name "$name" must be nonempty and cannot contain "/"';
    }
    return name;
  }

  public function segments():Array<String> return (this:String).split("/");

  public function parent():Null<InstancePath> {
    final value:String = this;
    final split = value.splitOnceLast("/");
    return split == null ? null : of(split.before);
  }

  public function child(name:String):InstancePath return of((this:String) + "/" + segment(name));
}
