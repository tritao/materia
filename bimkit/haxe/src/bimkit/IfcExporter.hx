package bimkit;

import cadkit.parametric.Document;

/** IFC4 STEP export for the BIM object, type, spatial, containment, and hosting subset. */
class IfcExporter {
  public static function encode(document:Document,
      ?timestamp:String):String return new Ifc4Document(document).encode(timestamp);

  public static function save(document:Document, path:String, ?timestamp:String):Void {
    if (path == null || path.trim() == "") throw new BimError("IFC export path must not be empty");
    std.fs.Files.writeText(path, encode(document, timestamp)).unwrap();
  }
}
