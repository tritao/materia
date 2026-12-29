package materia.drawing.dxf;

/** Typed parse and conversion failures returned by `DxfReader.tryRead` and `DxfReader.tryDrawing`. */
enum DxfError {
  InvalidDocument(message:String);
  UnsupportedUnits(code:Int);
  UnsupportedContent(message:String);
}

/** Human-readable formatting helpers for `DxfError`. */
class DxfErrors {
  public static function format(error:DxfError):String return switch error {
    case InvalidDocument(message): message;
    case UnsupportedUnits(code): 'Unsupported DXF unit code $code; supply millimetresPerUnit';
    case UnsupportedContent(message): message;
  };
}
