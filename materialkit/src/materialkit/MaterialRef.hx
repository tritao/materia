package materialkit;

enum abstract MaterialOrigin(String) {
  var Project = "project";
  var Catalog = "catalog";
}

/** Identity belongs to the reference, separate from portable material properties. */
struct MaterialRef {
  public final origin:MaterialOrigin;
  public final id:String;

  public function key():String return '${origin}' + ":" + id;

  /** Unqualified legacy references resolve locally first. */
  public static function resolve(value:String, local:Bool):MaterialRef {
    if (value.startsWith("project:")) return new MaterialRef(Project, value.substr(8));
    if (value.startsWith("catalog:")) return new MaterialRef(Catalog, value.substr(8));
    return new MaterialRef(local ? Project : Catalog, value);
  }
}
