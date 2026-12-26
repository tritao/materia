package materialkit;

import std.text.TextCursor;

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
    final cursor = new TextCursor(value);
    if (cursor.skipText("project:")) return new MaterialRef(Project, value.slice(cursor.index()));
    if (cursor.skipText("catalog:")) return new MaterialRef(Catalog, value.slice(cursor.index()));
    return new MaterialRef(local ? Project : Catalog, value);
  }
}
