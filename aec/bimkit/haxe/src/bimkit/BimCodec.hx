package bimkit;

import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import std.json.Json;
import std.json.JsonValue;

/** BIM documents share CadKit's current document schema. */
class BimCodec {
  public static inline var FORMAT:String = DocumentCodec.FORMAT;
  public static inline var VERSION:Int = DocumentCodec.VERSION;

  public static function encode(model:BimDocument):String return DocumentCodec.encode(model.cad);
  public static function decode(text:String):BimDocument {
    var parsed = Json.parse(text);
    var root = switch parsed {
      case Ok(value):
        value.asObject();
      case Err(error):
        throw new BimError("CadKit BIM document decode failed: " + '$error');
    };
    var versionField = root == null ? null : root.field("version");
    var version = root == null ? null : root.int("version");
    if (version != VERSION) {
      var label = versionField == null ? "null" : Json.print(versionField);
      throw new BimError('schema v$label is unsupported; expected v$VERSION');
    }
    return decodeCurrent(text);
  }

  private static function decodeCurrent(text:String):BimDocument {
    var document:Null<Document> = null;
    var model:Null<BimDocument> = null;
    try {
      document = DocumentCodec.decode(text, false, false);
      model = new BimDocument(document);
      document.recompute();
      return model;
    } catch (error:Exception) {
      if (model != null) model.close();
      else if (document != null) document.close();
      throw new BimError("CadKit BIM document decode failed: " + errorText(error));
    }
  }

  private static function errorText(error:Exception):String {
    if ((error is BimError)) return (cast error:BimError).message;
    if ((error is cadkit.parametric.ParametricError)) return (cast error:cadkit.parametric.ParametricError).message;
    if ((error is Exception)) return (cast error:Exception).message;
    return '$error';
  }
}
