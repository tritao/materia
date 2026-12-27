import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetBuilder;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetDrawing;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.WallOutline;
import drawingkit.dxf.Drawing2D;
import drawingkit.dxf.DrawingEntity;
import drawingkit.dxf.DrawingLayer;
import drawingkit.dxf.Dxf;
import drawingkit.dxf.Segment;
import drawingkit.dxf.Svg;
import spatialkit.Vec2;

/** Independent R12 entity decoding checks exact curves, winding, layers and shared export data. */
class SheetDrawingSmoke {
  static var checks:Int = 0;

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void {
    check(Math.abs(a - b) < 1e-8, label + ": " + a + " != " + b);
  }

  static function layer(name:String):DrawingLayer {
    return switch (name) {
      case "OUTLINE":
        Outline;
      case "BEND_UP":
        BendUp;
      case "BEND_DOWN":
        BendDown;
      case "ETCH":
        Etch;
      case "TEXT":
        Text;
      case "POCKET":
        Process("POCKET");
      case _:
        throw "Unknown DXF layer " + name;
    };
  }

  static function value(fields:Map<Int, String>, code:Int):String {
    final found = fields.get(code);
    if (found == null) throw "Missing DXF group " + code;
    return found;
  }

  static function number(fields:Map<Int, String>, code:Int):Float {
    final result = Float.parse(value(fields, code).trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(result)) throw "Invalid DXF number";
    return result;
  }

  static function point(fields:Map<Int, String>, x:Int, y:Int):Vec2 {
    return Vec2(number(fields, x), number(fields, y));
  }

  static function read(source:String):Drawing2D {
    final lines = source.split("\n");
    var cursor = 0;
    var inEntities = false;
    final entities:Array<DrawingEntity> = [];
    while (cursor + 1 < lines.length) {
      final code = (switch Int.parse(lines[cursor].trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      final text = lines[cursor + 1];
      cursor += 2;
      if (code == 9 && text == "$ACADVER") {
        check(lines[cursor] == "1" && lines[cursor + 1] == "AC1009", "R12 header");
      }
      if (code == 2 && text == "ENTITIES") {
        inEntities = true;
        continue;
      }
      if (!inEntities || code != 0) continue;
      if (text == "ENDSEC") {
        inEntities = false;
        continue;
      }
      final fields:Map<Int, String> = [];
      while (cursor + 1 < lines.length && lines[cursor] != "0") {
        final group = (switch Int.parse(lines[cursor].trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (group == null) throw "Invalid DXF group";
        fields.set(group, lines[cursor + 1]);
        cursor += 2;
      }
      final owner = layer(value(fields, 8));
      switch (text) {
        case "LINE":
          entities.push(Curve(owner, Segment.line(point(fields, 10, 20), point(fields, 11, 21))));
        case "ARC", "CIRCLE":
          final negative = fields.get(230) == "-1";
          var center = point(fields, 10, 20);
          if (negative) center = Vec2(-center.x, center.y);
          var start = 0.0;
          var sweep = 2 * Math.PI;
          if (text == "ARC") {
            start = number(fields, 50) * Math.PI / 180;
            final end = number(fields, 51) * Math.PI / 180;
            sweep = end - start;
            if (sweep <= 0) sweep += 2 * Math.PI;
            if (negative) start = Math.PI - start;
          }
          if (negative) sweep = -sweep;
          entities.push(Curve(owner, Segment.arc(center, number(fields, 40), start, sweep)));
        case "TEXT":
          entities.push(Label(owner, point(fields, 10, 20), number(fields, 40), value(fields, 1)));
        case _:
          throw "Unexpected non-R12 entity " + text;
      }
    }
    return Drawing2D(entities);
  }

  static function compare(original:Drawing2D, decoded:Drawing2D):Void {
    final before = original.entities();
    final after = decoded.entities();
    near(after.length, before.length, "entity count");
    for (i in 0...before.length) {
      switch (before[i]) {
        case Curve(owner, expected):
          switch (after[i]) {
            case Curve(actualOwner, actual):
              check(Drawing2D.layerName(actualOwner) == Drawing2D.layerName(owner), "curve layer");
              near(actual.length(), expected.length(), "exact curve length");
              if (!expected.isLine() && Math.abs(expected.sweep) > 2 * Math.PI - 1e-10) {
                near(actual.arcCenter().distanceTo(expected.arcCenter()), 0, "circle center");
                near(actual.sweep, expected.sweep, "circle winding");
              } else {
                near(actual.start.distanceTo(expected.start), 0, "curve start");
                near(actual.end.distanceTo(expected.end), 0, "curve end");
                near(actual.point(0.5).distanceTo(expected.point(0.5)), 0, "arc midpoint");
              }
            case _:
              throw "Curve became label";
          }
        case Label(owner, position, height, text):
          switch (after[i]) {
            case Label(actualOwner, actualPosition, actualHeight, actualText):
              check(owner == actualOwner && text == actualText, "text content and layer");
              near(position.distanceTo(actualPosition), 0, "text placement");
              near(height, actualHeight, "text height");
            case _:
              throw "Label became curve";
          }
      }
    }
  }

  public static function run():Int {
    checks = 0;
    for (sheet in [
      SheetDemoParts.p1(),
      SheetDemoParts.p2(),
      SheetDemoParts.p3(),
      SheetDemoParts.p4(),
      SheetDemoParts.p5()
    ]) {
      final flat = FlatPattern.of(sheet);
      final drawing = SheetDrawing.of(flat);
      compare(drawing, read(Dxf.write(drawing)));
      final svg = Svg.write(drawing);
      for (owner in Drawing2D.layers()) {
        check(svg.contains('id="' + Drawing2D.layerName(owner) + '"'),
          "SVG manufacturing layer");
      }
      check(svg.contains("mm\""), "SVG dimensions in millimetres");
    }
    final curves:Array<DrawingEntity> = [];
    for (sweep in [Math.PI / 3,
      -Math.PI / 3, 4 * Math.PI / 3, -4 * Math.PI / 3, 2 * Math.PI, -2 * Math.PI]) {
      curves.push(Curve(Outline,
        Segment.arc(Vec2(17, -23), 4, 5.8, sweep)));
    }
    final curved = Drawing2D(curves);
    compare(curved, read(Dxf.write(curved)));
    final process = Drawing2D([
      Curve(Process("POCKET"), Segment.line(Vec2(0, 0), Vec2(10, 0))),
      Curve(Process("POCKET"), Segment.arc(Vec2(10, 5), 5, -Math.PI / 2, Math.PI))
    ]);
    compare(process, read(Dxf.write(process)));
    check(process.usedLayers().length == 6, "named layers are deduplicated by name");
    check(Svg.write(process).contains('id="POCKET"'), "named process layer in SVG");
    for (name in [
      "OUTLINE",
      "outline",
      "Etch",
      "TEXT",
      "BEND_UP",
      "BEND_DOWN",
      "1bad",
      "bad:colon",
      "abcdefghijklmnopqrstuvwxyzabcdef"
    ]) {
      var rejected = false;
      try Drawing2D.layerName(Process(name)) catch (_:Exception) rejected = true;
      check(rejected, "invalid process layer rejected: " + name);
    }
    final collision = Drawing2D([
      Label(Process("Pocket"), Vec2(0, 0), 3, "one"),
      Label(Process("POCKET"), Vec2(0, 0), 3, "two")
    ]);
    var rejected = false;
    try collision.usedLayers() catch (_:Exception) rejected = true;
    check(rejected, "process names are case-insensitively unique");
    final annotated = Drawing2D([Label(Text, Vec2(0, 0), 3, "A<&\"'>")]);
    check(Svg.write(annotated).contains("A&lt;&amp;&quot;&apos;&gt;"), "SVG escapes authored text");
    compare(annotated, read(Dxf.write(annotated)));
    final stock = SheetDemoParts.materialA();
    final part = SheetBuilder(SheetMaterial(stock.id,
      stock.thickness,
      {
        kFactors: stock.kFactors,
        process: stock.process,
        mechanical: stock.mechanical,
        defaultRadiusRatio: stock.defaultRadiusRatio,
        minRadiusRatio: stock.minRadiusRatio,
        grainAngle: Math.PI / 4
      }));
    final grained = part.sheet;
    part.wall(WallOutline.rectangle(40, 20).withHole([Segment.arc(Vec2(10, 10),
      2,
      0,
      -2 * Math.PI)]));
    final pattern = FlatPattern.of(grained);
    final drawing = SheetDrawing.of(pattern);
    final decoded = read(Dxf.write(drawing));
    compare(drawing, decoded);
    final boundary:Array<Segment> = [];
    var etches = 0;
    for (entity in decoded.entities()) {
      switch (entity) {
        case Curve(owner, segment):
          if (owner == Outline) boundary.push(segment);
          if (owner == Etch) {
            if (etches == 0) {
              check(segment.start.y == segment.end.y && segment.end.x > segment.start.x,
                "grain arrow follows exported X");
            }
            etches++;
          }
        case _:
          {}
      }
    }
    near(etches, 3, "authored grain arrow uses etch layer");
    final outer = boundary.slice(0, 4);
    final holes = [boundary.slice(4)];
    final restored = WallOutline(outer, holes);
    near(restored.area(), pattern.area(), "decoded outer and hole loops preserve exact material area");
    check(Svg.write(drawing).contains("<circle"), "SVG preserves a circular hole");
    var refused = false;
    try {
      Dxf.write(Drawing2D([Label(Text, Vec2(0, 0), 3, "line\nbreak")]));
    } catch (error:Exception) {
      refused = '$error'.contains("ASCII");
    }
    check(refused, "DXF refuses text that would break its group records");
    return checks;
  }

  static function main():Void {
    trace("Sheet drawing smoke passed (" + run() + " assertions)");
  }
}
