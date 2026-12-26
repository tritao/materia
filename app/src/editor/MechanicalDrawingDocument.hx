package app.editor;

import app.editor.MechanicalDrawingSession.DrawingAssocDim;
import app.editor.MechanicalDrawingSession.DrawingBalloon;
import app.editor.MechanicalDrawingSession.DrawingDetailSpec;
import app.editor.MechanicalDrawingSession.DrawingDiameterDim;
import app.editor.MechanicalDrawingSession.DrawingGdtFrame;
import app.editor.MechanicalDrawingSession.DrawingLinearDim;
import std.document.Block;
import std.document.Document;
import std.expression.Expression;
import std.text.StringBuilder;

/** Plain declarative snapshot of a 2D mechanical engineering drawing sheet (`.drawing.hxon`). */
typedef MechanicalDrawingState = {
  final sheetNumber:String;
  final format:String;
  final portrait:Bool;
  final scaleFactor:Float;
  final sectionAxis:Int;
  final includeFront:Bool;
  final includeTop:Bool;
  final includeRight:Bool;
  final includeIso:Bool;
  final includeSection:Bool;
  final showHiddenLines:Bool;
  final showDimensions:Bool;
  final showBom:Bool;
  final showBalloons:Bool;
  final drawnBy:String;
  final checkedBy:String;
  final revisionCode:String;
  final viewportOffsets:Array<{id:String, dx:Float, dy:Float}>;
  final balloons:Array<DrawingBalloon>;
  final gdtFrames:Array<DrawingGdtFrame>;
  final dimensions:Array<DrawingLinearDim>;
  final assocDimensions:Array<DrawingAssocDim>;
  final diameterDims:Array<DrawingDiameterDim>;
  final detailViews:Array<DrawingDetailSpec>;
}

/**
 * Declarative `.drawing.hxon` serializer & parser backed by `std.document.Document`.
 * Drives both on-disk persistence and exact undo/redo snapshots for `MechanicalDrawingSession`.
 */
class MechanicalDrawingDocument {
  /** Serialize a `MechanicalDrawingState` to canonical `.drawing.hxon` source text. */
  public static function toHxon(s:MechanicalDrawingState):String {
    final out = new StringBuilder();
    out.append('drawing ${quote(s.sheetNumber)} {\n');
    out.append('  format = ${quote(s.format)}\n');
    out.append('  portrait = ${s.portrait}\n');
    out.append('  scale = ${fmt(s.scaleFactor)}\n');
    out.append('  section_axis = ${s.sectionAxis}\n');
    out.append('  front = ${s.includeFront}\n');
    out.append('  top = ${s.includeTop}\n');
    out.append('  right = ${s.includeRight}\n');
    out.append('  iso = ${s.includeIso}\n');
    out.append('  section = ${s.includeSection}\n');
    out.append('  hidden_lines = ${s.showHiddenLines}\n');
    out.append('  dimensions = ${s.showDimensions}\n');
    out.append('  bom = ${s.showBom}\n');
    out.append('  auto_balloons = ${s.showBalloons}\n');
    out.append('  drawn_by = ${quote(s.drawnBy)}\n');
    out.append('  checked_by = ${quote(s.checkedBy)}\n');
    out.append('  revision = ${quote(s.revisionCode)}\n');

    final offsets = s.viewportOffsets.copy();
    offsets.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (o in offsets) {
      if (Math.abs(o.dx) < 1e-4 && Math.abs(o.dy) < 1e-4) continue;
      out.append('  offset ${quote(o.id)} { dx = ${fmt(o.dx)}mm dy = ${fmt(o.dy)}mm }\n');
    }
    for (b in s.balloons) {
      out.append('  balloon ${quote(b.itemNumber)} #${safeId(b.id)} { '
        + 'x = ${fmt(b.x)}mm y = ${fmt(b.y)}mm target_x = ${fmt(b.targetX)}mm target_y = ${fmt(b.targetY)}mm }\n');
    }
    for (g in s.gdtFrames) {
      out.append('  gdt #${safeId(g.id)} { '
        + 'symbol = ${quote(g.symbol)} tolerance = ${quote(g.tolerance)} '
        + 'datum_a = ${quote(g.datumA)} datum_b = ${quote(g.datumB)} '
        + 'x = ${fmt(g.x)}mm y = ${fmt(g.y)}mm target_x = ${fmt(g.targetX)}mm target_y = ${fmt(g.targetY)}mm }\n');
    }
    for (d in s.dimensions) {
      out.append('  dim #${safeId(d.id)} { '
        + 'x1 = ${fmt(d.x1)}mm y1 = ${fmt(d.y1)}mm x2 = ${fmt(d.x2)}mm y2 = ${fmt(d.y2)}mm '
        + 'offset = ${fmt(d.offsetMm)}mm label = ${quote(d.label)} }\n');
    }
    for (ad in s.assocDimensions) {
      out.append('  assoc_dim ${quote(ad.viewId)} #${safeId(ad.id)} { '
        + 'x1 = ${fmt(ad.x1Model)}mm y1 = ${fmt(ad.y1Model)}mm x2 = ${fmt(ad.x2Model)}mm y2 = ${fmt(ad.y2Model)}mm '
        + 'offset = ${fmt(ad.offsetMm)}mm }\n');
    }
    for (dd in s.diameterDims) {
      out.append('  diameter_dim ${quote(dd.viewId)} #${safeId(dd.id)} { '
        + 'cx = ${fmt(dd.cxModel)}mm cy = ${fmt(dd.cyModel)}mm r = ${fmt(dd.radiusModel)}mm '
        + 'diameter = ${dd.isDiameter} dx = ${fmt(dd.leaderDx)}mm dy = ${fmt(dd.leaderDy)}mm }\n');
    }
    for (dv in s.detailViews) {
      out.append('  detail ${quote(dv.label)} #${safeId(dv.id)} { '
        + 'parent = ${quote(dv.parentViewId)} cx = ${fmt(dv.cxModel)}mm cy = ${fmt(dv.cyModel)}mm '
        + 'r = ${fmt(dv.radiusModel)}mm mag = ${fmt(dv.magnification)} }\n');
    }
    out.append("}\n");
    return out.toString();
  }

  /** Parse `.drawing.hxon` source text via `std.document.Document.parse` into a `MechanicalDrawingState`. */
  public static function parseHxon(source:String):Result<MechanicalDrawingState, String> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != "drawing") {
      return Err('Expected a single root `drawing` HXON block');
    }
    final root = doc.roots[0];
    final sheetNumber = root.labels.length > 0 ? root.labels[0] : "M101";

    final offsets:Array<{id:String, dx:Float, dy:Float}> = [];
    final balloons:Array<DrawingBalloon> = [];
    final gdtFrames:Array<DrawingGdtFrame> = [];
    final dimensions:Array<DrawingLinearDim> = [];
    final assocDimensions:Array<DrawingAssocDim> = [];
    final diameterDims:Array<DrawingDiameterDim> = [];
    final detailViews:Array<DrawingDetailSpec> = [];
    var seq = 1;

    for (child in root.children) {
      switch child.kind {
        case "offset":
          final id = child.labels.length > 0 ? child.labels[0] : (child.id ?? "");
          if (id != "") offsets.push({id: id, dx: numField(child, "dx", 0.0), dy: numField(child, "dy", 0.0)});
        case "balloon":
          final item = child.labels.length > 0 ? child.labels[0] : strField(child, "item", "1");
          final id = child.id ?? ("balloon-" + (seq++));
          balloons.push({
            id: id,
            itemNumber: item,
            x: numField(child, "x", 0.0),
            y: numField(child, "y", 0.0),
            targetX: numField(child, "target_x", 0.0),
            targetY: numField(child, "target_y", 0.0)
          });
        case "gdt":
          final id = child.id ?? ("gdt-" + (seq++));
          gdtFrames.push({
            id: id,
            symbol: strField(child, "symbol", "⌖"),
            tolerance: strField(child, "tolerance", "∅0.1"),
            datumA: strField(child, "datum_a", "A"),
            datumB: strField(child, "datum_b", ""),
            x: numField(child, "x", 0.0),
            y: numField(child, "y", 0.0),
            targetX: numField(child, "target_x", 0.0),
            targetY: numField(child, "target_y", 0.0)
          });
        case "dim":
          final id = child.id ?? ("dim-" + (seq++));
          dimensions.push({
            id: id,
            x1: numField(child, "x1", 0.0),
            y1: numField(child, "y1", 0.0),
            x2: numField(child, "x2", 0.0),
            y2: numField(child, "y2", 0.0),
            offsetMm: numField(child, "offset", 8.0),
            label: strField(child, "label", "")
          });
        case "assoc_dim":
          final viewId = child.labels.length > 0 ? child.labels[0] : strField(child, "view", "Front");
          final id = child.id ?? ("adim_" + (seq++));
          assocDimensions.push({
            id: id,
            viewId: viewId,
            x1Model: numField(child, "x1", 0.0),
            y1Model: numField(child, "y1", 0.0),
            x2Model: numField(child, "x2", 0.0),
            y2Model: numField(child, "y2", 0.0),
            offsetMm: numField(child, "offset", 8.0)
          });
        case "diameter_dim":
          final viewId = child.labels.length > 0 ? child.labels[0] : strField(child, "view", "Top");
          final id = child.id ?? ("ddim_" + (seq++));
          diameterDims.push({
            id: id,
            viewId: viewId,
            cxModel: numField(child, "cx", 0.0),
            cyModel: numField(child, "cy", 0.0),
            radiusModel: numField(child, "r", 5.0),
            isDiameter: boolField(child, "diameter", true),
            leaderDx: numField(child, "dx", 12.0),
            leaderDy: numField(child, "dy", -10.0)
          });
        case "detail":
          final label = child.labels.length > 0 ? child.labels[0] : "B";
          final id = child.id ?? ("detail_" + (seq++));
          detailViews.push({
            id: id,
            label: label,
            parentViewId: strField(child, "parent", "Top"),
            cxModel: numField(child, "cx", 0.0),
            cyModel: numField(child, "cy", 0.0),
            radiusModel: numField(child, "r", 14.0),
            magnification: Math.max(1.5, numField(child, "mag", 2.5))
          });
        default:
      }
    }

    final rawAxis = Math.round(numField(root, "section_axis", 1.0));
    final axis = rawAxis < 0 ? 0 : (rawAxis > 2 ? 2 : rawAxis);
    return Ok({
      sheetNumber: sheetNumber,
      format: strField(root, "format", "A3"),
      portrait: boolField(root, "portrait", false),
      scaleFactor: Math.max(0.0, numField(root, "scale", 0.0)),
      sectionAxis: axis,
      includeFront: boolField(root, "front", true),
      includeTop: boolField(root, "top", true),
      includeRight: boolField(root, "right", true),
      includeIso: boolField(root, "iso", true),
      includeSection: boolField(root, "section", false),
      showHiddenLines: boolField(root, "hidden_lines", true),
      showDimensions: boolField(root, "dimensions", true),
      showBom: boolField(root, "bom", true),
      showBalloons: boolField(root, "auto_balloons", false),
      drawnBy: strField(root, "drawn_by", "Materia"),
      checkedBy: strField(root, "checked_by", ""),
      revisionCode: strField(root, "revision", "A"),
      viewportOffsets: offsets,
      balloons: balloons,
      gdtFrames: gdtFrames,
      dimensions: dimensions,
      assocDimensions: assocDimensions,
      diameterDims: diameterDims,
      detailViews: detailViews
    });
  }

  static function strField(block:Block, name:String, fallback:String):String {
    final f = block.field(name);
    if (f == null) return fallback;
    return switch f.expression {
      case Text(v): v;
      default: fallback;
    };
  }

  static function boolField(block:Block, name:String, fallback:Bool):Bool {
    final f = block.field(name);
    if (f == null) return fallback;
    return switch f.expression {
      case Boolean(v): v;
      default: fallback;
    };
  }

  static function numField(block:Block, name:String, fallback:Float):Float {
    final f = block.field(name);
    if (f == null) return fallback;
    return evalNum(f.expression) ?? fallback;
  }

  static function evalNum(expr:Expression):Null<Float> {
    return switch expr {
      case Decimal(spelling, _):
        switch Float.parse(spelling) {
          case Ok(v) if (Math.isFinite(v)): v;
          default: null;
        }
      case Negative(inner):
        final v = evalNum(inner);
        v == null ? null : -v;
      default: null;
    };
  }

  static function fmt(v:Float):String {
    final r = Math.fround(v * 100.0) / 100.0;
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }

  static function quote(text:String):String {
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"';
  }

  static function safeId(raw:String):String {
    final out = new StringBuilder();
    for (cp in raw.codePoints()) {
      final ok = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code) || cp == "_".code;
      out.append(ok ? String.fromCharCode(cp) : "_");
    }
    final res = out.toString();
    return res == "" ? "n1" : res;
  }
}
