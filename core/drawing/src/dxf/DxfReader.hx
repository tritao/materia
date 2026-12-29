package materia.drawing.dxf;

import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DxfError.DxfErrors;
import materia.spatial.Vec2;

struct DxfCurve {
  public final layer:String;
  public final segment:Segment;
  public final entity:String;
}
struct DxfLabel {
  public final layer:String;
  public final position:Vec2;
  public final height:Float;
  public final text:String;
  public final angle:Float;
}
typedef DxfReadOptions = {
  /** Output is millimetres. Overrides $INSUNITS; unitless R12 defaults to 1 with assumedUnits=true. */
  @:optional var millimetresPerUnit:Float;
  @:optional var tolerance:Float;
  @:optional var allowUnsupported:Bool;
}
typedef DxfDocument = {
  curves:Array<DxfCurve>,
  labels:Array<DxfLabel>,
  warnings:Array<String>,
  millimetresPerUnit:Float,
  assumedUnits:Bool,
  tolerance:Float
}
private struct Pair {
  public final code:Int;
  public final value:String;
  public final line:Int;
}
private typedef Entity = {kind:String, fields:Array<Pair>, vertices:Array<Entity>, line:Int};
private typedef Block = {base:Vec2, entities:Array<Entity>};
private typedef Transform = {a:Float, b:Float, c:Float, d:Float, x:Float, y:Float};

/** Planar ASCII DXF import. Unsupported cutting entities fail unless the caller requests diagnostics. */
class DxfReader {
  static inline final TAU = 6.283185307179586;
  static function value(e:Entity, code:Int, ?fallback:String):String {
    for (p in e.fields) {
      if (p.code == code) return p.value;
    }
    if (fallback == null) throw 'DXF ${e.kind} at line ${e.line} lacks group $code';
    return fallback;
  }
  static function number(e:Entity, code:Int, ?fallback:Float):Float {
    final raw = value(e, code, fallback == null ? null : '$fallback');
    return numeric(raw, e.line);
  }
  static function isDigits(text:String):Bool {
    final bytes = text.utf8Bytes();
    if (bytes.length == 0) return false;
    for (i in 0...bytes.length) {
      final c = bytes.get(i);
      if (c < 48 || c > 57) return false;
    }
    return true;
  }
  static function isDxfNumber(text:String):Bool {
    final bytes = text.utf8Bytes();
    var i = 0;
    final len = bytes.length;
    if (len == 0) return false;
    var c = bytes.get(i);
    if (c == 43 || c == 45) i++;
    var digits = 0;
    while (i < len) {
      c = bytes.get(i);
      if (c >= 48 && c <= 57) {
        digits++;
        i++;
      } else {
        break;
      }
    }
    if (i < len && bytes.get(i) == 46) {
      i++;
      while (i < len) {
        c = bytes.get(i);
        if (c >= 48 && c <= 57) {
          digits++;
          i++;
        } else {
          break;
        }
      }
    }
    if (digits == 0) return false;
    if (i < len && (bytes.get(i) == 101 || bytes.get(i) == 69)) {
      i++;
      if (i < len && (bytes.get(i) == 43 || bytes.get(i) == 45)) i++;
      var expDigits = 0;
      while (i < len) {
        c = bytes.get(i);
        if (c >= 48 && c <= 57) {
          expDigits++;
          i++;
        } else {
          break;
        }
      }
      if (expDigits == 0) return false;
    }
    return i == len;
  }
  static function numeric(raw:String, line:Int):Float {
    final trimmed = raw.trim();
    final n = Float.parse(trimmed).unwrapOr(Float.NaN);
    if (!isDxfNumber(trimmed) || !Math.isFinite(n)) throw 'DXF invalid number at line $line';
    return n;
  }
  static function integer(e:Entity, code:Int, fallback:Int):Int {
    final n = number(e, code, fallback);
    if (n != Math.floor(n) || Math.abs(n) > 2147483647) throw 'DXF invalid integer at line ${e.line}';
    return n.toInt();
  }
  static function point(e:Entity, base:Int):Vec2 {
    if (Math.abs(number(e, base + 20, 0)) > 1e-9) throw 'DXF nonplanar coordinate at line ${e.line}';
    return Vec2(number(e, base, 0), number(e, base + 10, 0));
  }
  static function apply(t:Transform, p:Vec2):Vec2 return Vec2(t.a * p.x + t.b * p.y + t.x,
    t.c * p.x + t.d * p.y + t.y);
  static function compose(t:Transform, s:Transform):Transform return {
    a: t.a * s.a + t.b * s.c,
    b: t.a * s.b + t.b * s.d,
    c: t.c * s.a + t.d * s.c,
    d: t.c * s.b + t.d * s.d,
    x: t.a * s.x + t.b * s.y + t.x,
    y: t.c * s.x + t.d * s.y + t.y
  };
  static function extrusion(e:Entity):Transform {
    if (Math.abs(number(e, 210, 0)) > 1e-12 || Math.abs(number(e, 220, 0)) > 1e-12 || Math.abs(Math.abs(number(e,
      230,
      1)) - 1) > 1e-12) {
      throw 'DXF tilted extrusion is not a sheet at line ${e.line}';
    }
    return {a: number(e, 230, 1) < 0 ? -1 : 1, b: 0, c: 0, d: 1, x: 0, y: 0};
  }
  static function emit(out:DxfDocument, t:Transform, segment:Segment, layer:String, source:String):Void {
    function push(s:Segment):Void {
      if (out.curves.length >= 1000000) throw "DXF expanded curve limit exceeded";
      out.curves.push(DxfCurve(layer, s, source));
    }
    if (segment.isLine()) {
      push(Segment.line(apply(t, segment.start), apply(t, segment.end)));
      return;
    }
    final u = t.a * t.a + t.c * t.c;
    final v = t.b * t.b + t.d * t.d;
    final dot = t.a * t.b + t.c * t.d;
    if (Math.abs(u - v) <= 1e-12 * Math.max(u, v) && Math.abs(dot) <= 1e-12 * Math.max(u, v)) {
      final center = apply(t, segment.arcCenter());
      final start = apply(t, segment.start);
      push(Segment.arc(center,
        segment.radius * Math.sqrt(u),
        Math.atan2(start.y - center.y, start.x - center.x),
        segment.sweep * (t.a * t.d - t.b * t.c < 0 ? -1 : 1)));
    } else {
      // ||C''|| <= radius * ||A||F; linear interpolation error <= bound * dt²/8.
      final bound = segment.radius * Math.sqrt(u + v);
      var count = Math.ceil(Math.abs(segment.sweep) * Math.sqrt(bound / (8 * out.tolerance)));
      count = Math.max(2, count).toInt();
      if (count > 1000000) throw "DXF ellipse subdivision limit exceeded";
      var previous = apply(t, segment.start);
      for (i in 1...count + 1) {
        final next = apply(t, segment.point(i / count));
        push(Segment.line(previous, next));
        previous = next;
      }
    }
  }
  static function bulge(a:Vec2, b:Vec2, value:Float):Segment {
    if (Math.abs(value) < 1e-14) return Segment.line(a, b);
    final chord = a.distanceTo(b);
    if (chord <= 1e-9) throw "DXF bulge has coincident vertices";
    final offset = (1 - value * value) / (4 * value);
    final center = Vec2((a.x + b.x) / 2 - (b.y - a.y) * offset, (a.y + b.y) / 2 + (b.x - a.x) * offset);
    return Segment.arc(center,
      chord * (1 + value * value) / (4 * Math.abs(value)),
      Math.atan2(a.y - center.y, a.x - center.x),
      4 * Math.atan(value));
  }
  static function polyline(out:DxfDocument, e:Entity, t:Transform, layer:String):Void {
    final vertices:Array<{p:Vec2, bulge:Float}> = [];
    final flags = integer(e, 70, 0);
    if ((flags & ~129) != 0) throw 'DXF unsupported fitted/3D/polyface polyline at line ${e.line}';
    if (e.kind == "LWPOLYLINE") {
      if (Math.abs(number(e, 38, 0)) > 1e-9) throw "DXF nonzero polyline elevation";
      var current:Null<Entity> = null;
      for (p in e.fields) {
        if (p.code == 10) {
          if (current != null) vertices.push({p: point(current, 10), bulge: number(current, 42, 0)});
          current = {kind: "VERTEX", fields: [], vertices: [], line: p.line};
        }
        if (current != null && (switch p.code {
          case 10 | 20 | 30 | 40 | 41 | 42: true;
          default: false;
        })) {
          current.fields.push(p);
        }
      }
      if (current != null) vertices.push({p: point(current, 10), bulge: number(current, 42, 0)});
      if (integer(e, 90, vertices.length) != vertices.length) throw "DXF polyline vertex count mismatch";
    } else {
      point(e, 10);
      for (vertex in e.vertices) {
        if (integer(vertex, 70, 0) != 0) throw "DXF only ordinary 2D polyline vertices are supported";
        vertices.push({p: point(vertex, 10), bulge: number(vertex, 42, 0)});
      }
    }
    if (vertices.length < 2) throw "DXF polyline needs two vertices";
    final closed = (flags & 1) != 0;
    for (i in 0...(closed ? vertices.length : vertices.length - 1)) {
      final a = vertices[i];
      final b = vertices[(i + 1) % vertices.length];
      emit(out, t, bulge(a.p, b.p, a.bulge), layer, e.kind + ":" + e.line);
    }
  }
  static function expand(out:DxfDocument,
      entities:Array<Entity>,
      blocks:Map<String, Block>,
      t:Transform,
      inherited:String,
      stack:Array<String>):Void {
    for (e in entities) {
      var layer = value(e, 8, "0");
      if (layer == "0") layer = inherited;
      final id = e.kind + ":" + e.line;
      switch (e.kind) {
        case "LINE":
          emit(out, t, Segment.line(point(e, 10), point(e, 11)), layer, id);
        case "ARC", "CIRCLE":
          final center = point(e,
            10);
          final radius = number(e, 40);
          final start = e.kind == "CIRCLE" ? 0 : number(e, 50) * Math.PI / 180;
          var sweep = e.kind == "CIRCLE" ? TAU : (number(e, 51) * Math.PI / 180 - start) % TAU;
          if (sweep <= 0) sweep += TAU;
          emit(out, compose(t, extrusion(e)), Segment.arc(center, radius, start, sweep), layer, id);
        case "LWPOLYLINE", "POLYLINE":
          polyline(out, e, compose(t, extrusion(e)), layer);
        case "INSERT":
          final name = value(e, 2);
          final block = blocks.get(name);
          if (block == null || stack.contains(name)
            || stack.length >= 32) {
            throw 'DXF unresolved or recursive block "$name" at ${e.line}';
          }
          final origin = point(e, 10);
          final angle = number(e, 50, 0) * Math.PI / 180;
          final sx = number(e, 41, 1);
          final sy = number(e,
            42,
            1);
          if (sx == 0 || sy == 0) throw "DXF singular INSERT scale";
          final columns = integer(e, 70, 1);
          final rows = integer(e, 71, 1);
          if (columns < 1 || rows < 1 || columns * rows > 100000) throw "DXF INSERT array limit exceeded";
          final c = Math.cos(angle);
          final s = Math.sin(angle);
          final base:Transform = {
            a: c * sx,
            b: -s * sy,
            c: s * sx,
            d: c * sy,
            x: origin.x,
            y: origin.y
          };
          for (row in 0...rows) {
            for (column in 0...columns) {
              // Array spacing is rotated with the insert, independent of its scale.
              final item:Transform = {
                a: base.a,
                b: base.b,
                c: base.c,
                d: base.d,
                x: base.x + c * column * number(e,
                  44, 0) - s * row * number(e, 45, 0) - base.a * block.base.x - base.b * block.base.y,
                y: base.y + s * column * number(e,
                  44, 0) + c * row * number(e, 45, 0) - base.c * block.base.x - base.d * block.base.y
              };
              expand(out, block.entities, blocks, compose(t, compose(extrusion(e), item)), layer, stack.concat([name]));
            }
          }
        case "SPLINE":
          final points:Array<Vec2> = [];
          final knots:Array<Float> = [];
          var weights:Array<Float> = [];
          var current:Null<Entity> = null;
          for (p in e.fields) {
            if (p.code == 40) knots.push(numeric(p.value, p.line));
            if (p.code == 41) weights.push(numeric(p.value, p.line));
            if (p.code == 10) {
              if (current != null) points.push(point(current, 10));
              current = {kind: "CONTROL", fields: [], vertices: [], line: p.line};
            }
            if (current != null && (switch p.code {
              case 10 | 20 | 30: true;
              default: false;
            })) {
              current.fields.push(p);
            }
          }
          if (current != null) points.push(point(current, 10));
          if (integer(e, 72, knots.length) != knots.length || integer(e,
            73, points.length) != points.length) {
            throw "DXF spline control count mismatch";
          }
          if (weights.length == 0) weights = [for (_ in points) 1.0];
          final norm = Math.sqrt(t.a * t.a + t.b * t.b + t.c * t.c + t.d * t.d);
          for (segment in DxfSpline.sample(points, weights, knots, integer(e, 71, 3), out.tolerance / norm)) {
            emit(out,
              t,
              segment,
              layer,
              id);
          }
        case "TEXT":
          final height = number(e, 40);
          final angle = number(e, 50, 0) * Math.PI / 180;
          final textFrame = compose(t, extrusion(e));
          out.labels.push(DxfLabel(layer:,
            position: apply(textFrame, point(e, 10)),
            height: height * Math.sqrt(textFrame.a * textFrame.a + textFrame.c * textFrame.c),
            text: value(e, 1, ""),
            angle: Math.atan2(textFrame.c, textFrame.a) + angle));
        case "ATTRIB", "ATTDEF":
          out.warnings.push('Ignored block annotation ${e.kind} at line ${e.line}');
        case "SEQEND":
        case _:
          out.warnings.push('Unsupported DXF ${e.kind} at line ${e.line}');
      }
    }
  }
  public static function tryRead(source:String, ?options:DxfReadOptions):Result<DxfDocument, DxfError> {
    if (source == null || source.byteLength() > 64000000) return Err(InvalidDocument("DXF input exceeds 64 MB"));
    final lines = source.split("\n");
    final pairs:Array<Pair> = [];
    while (lines.length > 0 && lines[lines.length - 1].trim() == "") lines.pop();
    if (lines.length % 2 != 0) return Err(InvalidDocument("DXF must contain code/value pairs"));
    for (i in 0...(lines.length / 2).toInt()) {
      final codeText = lines[i * 2].trim();
      final code = (switch Int.parse(codeText.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (code == null || !isDigits(codeText)) return Err(InvalidDocument('Invalid DXF group at line ${i*2+1}'));
      pairs.push(Pair(code:, value: lines[i * 2 + 1].trim(), line: i * 2 + 1));
    }
    var cursor = 0;
    function record():Entity {
      final head = pairs[cursor++];
      if (head.code != 0) throw 'DXF entity expected at line ${head.line}';
      final fields:Array<Pair> = [];
      while (cursor < pairs.length && pairs[cursor].code != 0) fields.push(pairs[cursor++]);
      return {kind: head.value, fields: fields, vertices: [], line: head.line};
    }
    final entities:Array<Entity> = [];
    final blocks:Map<String, Block> = Map();
    var section = "";
    var blockName:Null<String> = null;
    var blockBase = Vec2(0,
      0);
    var blockEntities:Array<Entity> = [];
    var units = 0;
    var eof = false;
    try {
      while (cursor < pairs.length) {
        if (pairs[cursor].code == 9 && section == "HEADER") {
          final variable = pairs[cursor++].value;
          if (variable == "$INSUNITS" && cursor < pairs.length) {
            final raw = pairs[cursor++];
            final n = (switch Int.parse(raw.value.trim()) {
              case Ok(v): v;
              case Err(_): null;
            });
            if (raw.code != 70 || n == null || !isDigits(raw.value)) return Err(InvalidDocument("Invalid $INSUNITS"));
            units = n;
          } else {
            while (cursor < pairs.length && pairs[cursor].code != 0 && pairs[cursor].code != 9) cursor++;
          }
          continue;
        }
        if (pairs[cursor].code == 999) {
          cursor++;
          continue;
        }
        final e = record();
        switch (e.kind) {
          case "SECTION":
            section = value(e, 2);
            if (section == "HEADER") {
              for (i in 0...e.fields.length - 1) {
                if (e.fields[i].code == 9
                  && e.fields[i].value == "$INSUNITS") {
                  final raw = e.fields[i + 1];
                  final n = (switch Int.parse(raw.value.trim()) {
                    case Ok(v): v;
                    case Err(_): null;
                  });
                  if (raw.code != 70 || n == null || !isDigits(raw.value))
                    return Err(InvalidDocument("Invalid $INSUNITS"));
                  units = n;
                }
              }
            }
          case "ENDSEC":
            section = "";
          case "EOF":
            eof = true;
          case "BLOCK":
            if (section != "BLOCKS" || blockName != null) return Err(InvalidDocument("Malformed DXF BLOCK"));
            blockName = value(e, 2);
            blockBase = point(e, 10);
            blockEntities = [];
          case "ENDBLK":
            if (blockName == null || blocks.exists(blockName))
              return Err(InvalidDocument("Malformed or duplicate DXF BLOCK"));
            blocks.set(blockName, {base: blockBase, entities: blockEntities});
            blockName = null;
          case _:
            if (section != "ENTITIES" && section != "BLOCKS") continue;
            if (e.kind == "POLYLINE") {
              while (cursor < pairs.length && pairs[cursor].value == "VERTEX") e.vertices.push(record());
              if (cursor >= pairs.length || pairs[cursor].value != "SEQEND")
                return Err(InvalidDocument("DXF POLYLINE lacks SEQEND"));
              record();
            }
            if (section == "ENTITIES") entities.push(e);
            else if (blockName != null) blockEntities.push(e);
        }
      }
      if (!eof || blockName != null) return Err(InvalidDocument("Incomplete DXF document"));
      final scales:Map<Int, Float> = [
        1 => 25.4,
        2 => 304.8,
        3 => 1609344.0,
        4 => 1.0,
        5 => 10.0,
        6 => 1000.0,
        7 => 1000000.0,
        8 => 0.0000254,
        9 => 0.0254,
        10 => 914.4,
        11 => 1e-7,
        12 => 1e-6,
        13 => 0.001,
        14 => 100.0,
        15 => 10000.0,
        16 => 100000.0
      ];
      final unitOverride = options?.millimetresPerUnit;
      if (unitOverride == null && units != 0 && !scales.exists(units)) return Err(UnsupportedUnits(units));
      var scale:Float = 1.0;
      if (unitOverride != null) scale = unitOverride;
      else if (units != 0) {
        final unitScale = scales.get(units);
        if (unitScale == null) return Err(UnsupportedUnits(units));
        scale = unitScale;
      }
      final tolerance:Float = options == null || options.tolerance == null ? 0.01 : options.tolerance;
      if (!Math.isFinite(scale) || scale <= 0 || !Math.isFinite(tolerance) || tolerance <= 0)
        return Err(InvalidDocument("Invalid DXF unit scale or tolerance"));
      final out:DxfDocument = {
        curves: [],
        labels: [],
        warnings: [],
        millimetresPerUnit: scale,
        assumedUnits: units == 0 && unitOverride == null,
        tolerance: tolerance
      };
      expand(out, entities, blocks, {a: scale, b: 0, c: 0, d: scale, x: 0, y: 0}, "0", []);
      if ([for (w in out.warnings) if (w.startsWith("Unsupported DXF")) w].length > 0
        && (options == null || options.allowUnsupported != true)) {
        return Err(UnsupportedContent(out.warnings.join("; ")));
      }
      return Ok(out);
    } catch (error:Exception) {
      return Err(InvalidDocument(error.message));
    }
  }
  public static function read(source:String, ?options:DxfReadOptions):DxfDocument return switch tryRead(source,
    options) {
      case Ok(doc): doc;
      case Err(error): throw DxfErrors.format(error);
    };
  public static function tryDrawing(document:DxfDocument):Result<Drawing2D, DxfError> {
    function layer(name:String):DrawingLayer return switch (name) {
      case "OUTLINE":
        Outline;
      case "ETCH":
        Etch;
      case "BEND_UP":
        BendUp;
      case "BEND_DOWN":
        BendDown;
      case "TEXT":
        Text;
      case _:
        Process(name);
    };
    final entities:Array<DrawingEntity> = [for (curve in document.curves) Curve(layer(curve.layer), curve.segment)];
    for (label in document.labels) {
      if (Math.abs(label.angle) > 1e-10) return Err(UnsupportedContent("Drawing2D cannot represent rotated DXF text"));
      entities.push(Label(layer(label.layer), label.position, label.height, label.text));
    }
    return Ok(Drawing2D(entities));
  }
  public static function drawing(document:DxfDocument):Drawing2D return switch tryDrawing(document) {
    case Ok(drawing): drawing;
    case Err(error): throw DxfErrors.format(error);
  };
}
