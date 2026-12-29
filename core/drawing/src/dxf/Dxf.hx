package materia.drawing.dxf;

import std.bytes.Bytes;
import std.text.StringBuilder;
/** ASCII R12 drawing writer. Curves remain exact; clockwise arcs use the negative-Z OCS. */
class Dxf {
  public static function tryRead(source:String,
      ?options:materia.drawing
    .dxf.DxfReader.DxfReadOptions):Result<materia.drawing.dxf.DxfReader.DxfDocument, DxfError> return DxfReader.tryRead(source,
    options);
  public static function read(source:String,
      ?options:materia.drawing.dxf.DxfReader.DxfReadOptions):materia.drawing
    .dxf.DxfReader.DxfDocument return DxfReader.read(source,
    options);
  static function curve(output:StringBuilder, layer:DrawingLayer, segment:Segment):Void {
    if (segment.isLine()) {
      DxfR12.pair(output, 0, "LINE");
      DxfR12.pair(output, 8, Drawing2D.layerName(layer));
      DxfR12.number(output, 10, segment.start.x);
      DxfR12.number(output, 20, segment.start.y);
      DxfR12.number(output, 30, 0);
      DxfR12.number(output, 11, segment.end.x);
      DxfR12.number(output, 21, segment.end.y);
      DxfR12.number(output, 31, 0);
      return;
    }
    final circle = Math.abs(Math.abs(segment.sweep) - 2 * Math.PI) < 1e-10;
    final clockwise = segment.sweep < 0;
    final center = segment.arcCenter();
    DxfR12.pair(output, 0, circle ? "CIRCLE" : "ARC");
    DxfR12.pair(output, 8, Drawing2D.layerName(layer));
    // Autodesk's arbitrary-axis rule gives OCS X=-world X, Y=world Y for normal -Z.
    DxfR12.number(output, 10, clockwise ? -center.x : center.x);
    DxfR12.number(output, 20, center.y);
    DxfR12.number(output, 30, 0);
    DxfR12.number(output, 40, segment.radius);
    if (!circle) {
      final start = clockwise ? Math.PI - segment.startAngle : segment.startAngle;
      final end = clockwise ? Math.PI - segment.startAngle - segment.sweep : segment.startAngle + segment.sweep;
      DxfR12.number(output, 50, DxfR12.radiansToDegrees(start));
      DxfR12.number(output, 51, DxfR12.radiansToDegrees(end));
    }
    if (clockwise) {
      DxfR12.number(output, 210, 0);
      DxfR12.number(output, 220, 0);
      DxfR12.number(output, 230, -1);
    }
  }
  public static function write(drawing:Drawing2D):String {
    final output = StringBuilder();
    DxfR12.pair(output, 999, "Materia exact drawing; coordinates in millimetres");
    DxfR12.pair(output, 0, "SECTION");
    DxfR12.pair(output, 2, "HEADER");
    DxfR12.pair(output, 9, "$ACADVER");
    DxfR12.pair(output, 1, "AC1009");
    DxfR12.pair(output, 0, "ENDSEC");
    DxfR12.pair(output, 0, "SECTION");
    DxfR12.pair(output, 2, "TABLES");
    DxfR12.pair(output, 0, "TABLE");
    DxfR12.pair(output, 2, "LAYER");
    DxfR12.pair(output, 70, '${drawing.usedLayers().length}');
    for (layer in drawing.usedLayers()) DxfR12.layer(output, Drawing2D.layerName(layer));
    DxfR12.pair(output, 0, "ENDTAB");
    DxfR12.pair(output, 0, "ENDSEC");
    DxfR12.pair(output, 0, "SECTION");
    DxfR12.pair(output, 2, "ENTITIES");
    for (entity in drawing.entities()) {
      switch (entity) {
        case Curve(layer, segment):
          curve(output, layer, segment);
        case Label(layer, position, height, value):
          if (!Math.isFinite(height) || height <= 0) throw "DXF text height must be positive millimetres";
          final bytes = Bytes.ofString(value);
          for (i in 0...bytes.length) {
            if (bytes.get(i) < 32
              || bytes.get(i) > 126) {
              throw "R12 ASCII text must contain printable ASCII characters";
            }
          }
          DxfR12.pair(output, 0, "TEXT");
          DxfR12.pair(output, 8, Drawing2D.layerName(layer));
          DxfR12.number(output, 10, position.x);
          DxfR12.number(output, 20, position.y);
          DxfR12.number(output, 30, 0);
          DxfR12.number(output, 40, height);
          DxfR12.pair(output, 1, value);
      }
    }
    DxfR12.pair(output, 0, "ENDSEC");
    DxfR12.pair(output, 0, "EOF");
    return output.toString();
  }
}
