package app.editor;

import drawingkit.SheetAnnotations.AssocDimSpec;
import drawingkit.SheetAnnotations.BalloonSpec;
import drawingkit.SheetAnnotations.DetailCalloutSpec;
import drawingkit.SheetAnnotations.DiameterDimSpec;
import drawingkit.SheetAnnotations.GdtSpec;
import drawingkit.SheetAnnotations.LinearDimSpec;
import std.document.Block as DocumentBlock;
import std.document.Document;
import std.expression.Context;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Doc;
import std.schema.meta.Quantity;
import std.schema.meta.Range;
import std.text.StringBuilder;

/** Typed schema contract for one `offset` child block inside `.drawing.hxon`. */
struct DrawingOffsetInput {
  public final header:BlockHeader;
  @:Quantity("length", "mm")
  @:Doc("Horizontal viewport offset in paper mm.")
  public final dx:Float = 0.0;
  @:Quantity("length", "mm")
  @:Doc("Vertical viewport offset in paper mm.")
  public final dy:Float = 0.0;
}

/** Typed schema contract for one `balloon` child block inside `.drawing.hxon`. */
struct DrawingBalloonInput {
  public final header:BlockHeader;
  @:Doc("Fallback item number when omitted from the block label.")
  public final item:String = "1";
  @:Quantity("length", "mm")
  public final x:Float = 0.0;
  @:Quantity("length", "mm")
  public final y:Float = 0.0;
  @:rename("target_x")
  @:Quantity("length", "mm")
  public final targetX:Float = 0.0;
  @:rename("target_y")
  @:Quantity("length", "mm")
  public final targetY:Float = 0.0;
}

/** Typed schema contract for one `gdt` child block inside `.drawing.hxon`. */
struct DrawingGdtInput {
  public final header:BlockHeader;
  @:Doc("ISO 1101 geometric characteristic symbol.")
  public final symbol:String = "⌖";
  @:Doc("Tolerance zone specification (e.g. ∅0.1).")
  public final tolerance:String = "∅0.1";
  @:rename("datum_a")
  @:Doc("Primary datum reference.")
  public final datumA:String = "A";
  @:rename("datum_b")
  @:Doc("Optional secondary datum reference.")
  public final datumB:String = "";
  @:Quantity("length", "mm")
  public final x:Float = 0.0;
  @:Quantity("length", "mm")
  public final y:Float = 0.0;
  @:rename("target_x")
  @:Quantity("length", "mm")
  public final targetX:Float = 0.0;
  @:rename("target_y")
  @:Quantity("length", "mm")
  public final targetY:Float = 0.0;
}

/** Typed schema contract for one paper-space `dim` child block inside `.drawing.hxon`. */
struct DrawingDimInput {
  public final header:BlockHeader;
  @:Quantity("length", "mm")
  public final x1:Float = 0.0;
  @:Quantity("length", "mm")
  public final y1:Float = 0.0;
  @:Quantity("length", "mm")
  public final x2:Float = 0.0;
  @:Quantity("length", "mm")
  public final y2:Float = 0.0;
  @:Quantity("length", "mm")
  public final offset:Float = 8.0;
  public final label:String = "";
}

/** Typed schema contract for one model-space associative `assoc_dim` child block inside `.drawing.hxon`. */
struct DrawingAssocDimInput {
  public final header:BlockHeader;
  @:Doc("Fallback target viewport ID when omitted from the block label.")
  public final view:String = "Front";
  @:Quantity("length", "mm")
  public final x1:Float = 0.0;
  @:Quantity("length", "mm")
  public final y1:Float = 0.0;
  @:Quantity("length", "mm")
  public final x2:Float = 0.0;
  @:Quantity("length", "mm")
  public final y2:Float = 0.0;
  @:Quantity("length", "mm")
  public final offset:Float = 8.0;
}

/** Typed schema contract for one associative `diameter_dim` child block inside `.drawing.hxon`. */
struct DrawingDiameterDimInput {
  public final header:BlockHeader;
  @:Doc("Fallback target viewport ID when omitted from the block label.")
  public final view:String = "Top";
  @:Quantity("length", "mm")
  public final cx:Float = 0.0;
  @:Quantity("length", "mm")
  public final cy:Float = 0.0;
  @:Quantity("length", "mm")
  public final r:Float = 5.0;
  @:Doc("True for diameter (∅), false for radius (R).")
  public final diameter:Bool = true;
  @:Quantity("length", "mm")
  public final dx:Float = 12.0;
  @:Quantity("length", "mm")
  public final dy:Float = -10.0;
}

/** Typed schema contract for one circular magnified `detail` child block inside `.drawing.hxon`. */
struct DrawingDetailInput {
  public final header:BlockHeader;
  @:Doc("Parent orthographic viewport ID.")
  public final parent:String = "Top";
  @:Quantity("length", "mm")
  public final cx:Float = 0.0;
  @:Quantity("length", "mm")
  public final cy:Float = 0.0;
  @:Quantity("length", "mm")
  public final r:Float = 14.0;
  @:Range(1.1, 20.0)
  @:Doc("Detail view magnification factor relative to the parent view.")
  public final mag:Float = 2.5;
}

/** Root typed schema contract for `.drawing.hxon` mechanical engineering drawing sheets. */
@:Block("drawing")
struct MechanicalDrawingInput {
  public final header:BlockHeader;
  @:Choice("A0,A1,A2,A3,A4,A5")
  @:Doc("ISO 216 paper format.")
  public final format:String = "A3";
  @:Doc("Portrait orientation (false = landscape).")
  public final portrait:Bool = false;
  @:Range(0.0, 1000.0)
  @:Doc("Explicit scale factor (0 = automatic best fit).")
  public final scale:Float = 0.0;
  @:rename("section_axis")
  @:Range(0, 2)
  @:Doc("Section cut plane axis: 0 = X, 1 = Y, 2 = Z.")
  public final sectionAxis:Int = 1;
  @:Doc("Include orthographic Front view.")
  public final front:Bool = true;
  @:Doc("Include orthographic Top view.")
  public final top:Bool = true;
  @:Doc("Include orthographic Right view.")
  public final right:Bool = true;
  @:Doc("Include Isometric view.")
  public final iso:Bool = true;
  @:Doc("Include Section A-A cut view.")
  public final section:Bool = false;
  @:rename("hidden_lines")
  @:Doc("Render dashed hidden edges.")
  public final hiddenLines:Bool = true;
  @:Doc("Render automatic overall view dimensions.")
  public final dimensions:Bool = true;
  @:Doc("Include PARTS LIST bill of materials table.")
  public final bom:Bool = true;
  @:rename("auto_balloons")
  @:Doc("Automatically place BOM callout balloons.")
  public final autoBalloons:Bool = false;
  @:rename("drawn_by")
  @:Doc("Title block author name.")
  public final drawnBy:String = "Materia";
  @:rename("checked_by")
  @:Doc("Title block reviewer name.")
  public final checkedBy:String = "";
  @:Doc("Title block revision code.")
  public final revision:String = "A";
  public final offset:Array<DrawingOffsetInput>;
  public final balloon:Array<DrawingBalloonInput>;
  public final gdt:Array<DrawingGdtInput>;
  public final dim:Array<DrawingDimInput>;
  @:rename("assoc_dim")
  public final assocDim:Array<DrawingAssocDimInput>;
  @:rename("diameter_dim")
  public final diameterDim:Array<DrawingDiameterDimInput>;
  public final detail:Array<DrawingDetailInput>;
}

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
  final balloons:Array<BalloonSpec>;
  final gdtFrames:Array<GdtSpec>;
  final dimensions:Array<LinearDimSpec>;
  final assocDimensions:Array<AssocDimSpec>;
  final diameterDims:Array<DiameterDimSpec>;
  final detailViews:Array<DetailCalloutSpec>;
}

/**
 * Declarative `.drawing.hxon` serializer & schema-validated parser backed by
 * `std.schema.Schema.fromType<MechanicalDrawingInput>()` and `std.schema.Hxon.bindDocument`.
 * Drives on-disk persistence, undo/redo snapshots, and `HxonAssist` code intelligence.
 */
class MechanicalDrawingDocument {
  static final parsedSchema = switch Schema.fromType<MechanicalDrawingInput>("drawing") {
    case Ok(s): s;
    case Err(error): throw new Exception('Invalid MechanicalDrawingInput schema: $error');
  };

  /** Struct-derived HXON schema for `.drawing.hxon` files (supports `HxonAssist` completion & hover). */
  public static function schema():Schema return parsedSchema;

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

  /** Parse and schema-validate `.drawing.hxon` source text into a `MechanicalDrawingState`. */
  public static function parseHxon(source:String):Result<MechanicalDrawingState, String> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    final bound = try Hxon.bindDocument<MechanicalDrawingInput>(doc, parsedSchema, units(), blockPath);
    final input = bound.value;
    final sheetNumber = input.header.labels.length > 0 ? input.header.labels[0] : "M101";

    final offsets:Array<{id:String, dx:Float, dy:Float}> = [];
    for (o in input.offset) {
      final id = o.header.labels.length > 0 ? o.header.labels[0] : (o.header.id ?? "");
      if (id != "") offsets.push({id: id, dx: o.dx, dy: o.dy});
    }

    var seq = 1;
    final balloons:Array<BalloonSpec> = [];
    for (b in input.balloon) {
      final item = b.header.labels.length > 0 ? b.header.labels[0] : b.item;
      final id = b.header.id ?? ("balloon-" + (seq++));
      balloons.push(new BalloonSpec(id, item, b.x, b.y, b.targetX, b.targetY));
    }

    final gdtFrames:Array<GdtSpec> = [];
    for (g in input.gdt) {
      final id = g.header.id ?? ("gdt-" + (seq++));
      gdtFrames.push(new GdtSpec(id, g.symbol, g.tolerance, g.datumA, g.datumB, g.x, g.y, g.targetX, g.targetY));
    }

    final dimensions:Array<LinearDimSpec> = [];
    for (d in input.dim) {
      final id = d.header.id ?? ("dim-" + (seq++));
      dimensions.push(new LinearDimSpec(id, d.x1, d.y1, d.x2, d.y2, d.offset, d.label));
    }

    final assocDimensions:Array<AssocDimSpec> = [];
    for (ad in input.assocDim) {
      final viewId = ad.header.labels.length > 0 ? ad.header.labels[0] : ad.view;
      final id = ad.header.id ?? ("adim_" + (seq++));
      assocDimensions.push(new AssocDimSpec(id, viewId, ad.x1, ad.y1, ad.x2, ad.y2, ad.offset));
    }

    final diameterDims:Array<DiameterDimSpec> = [];
    for (dd in input.diameterDim) {
      final viewId = dd.header.labels.length > 0 ? dd.header.labels[0] : dd.view;
      final id = dd.header.id ?? ("ddim_" + (seq++));
      diameterDims.push(new DiameterDimSpec(id, viewId, dd.cx, dd.cy, dd.r, dd.diameter, dd.dx, dd.dy));
    }

    final detailViews:Array<DetailCalloutSpec> = [];
    for (dv in input.detail) {
      final label = dv.header.labels.length > 0 ? dv.header.labels[0] : "B";
      detailViews.push(new DetailCalloutSpec("Detail " + label, label, dv.parent, dv.cx, dv.cy, dv.r,
        Math.max(1.5, dv.mag)));
    }

    final axis = input.sectionAxis < 0 ? 0 : (input.sectionAxis > 2 ? 2 : input.sectionAxis);
    return Ok({
      sheetNumber: sheetNumber,
      format: input.format,
      portrait: input.portrait,
      scaleFactor: Math.max(0.0, input.scale),
      sectionAxis: axis,
      includeFront: input.front,
      includeTop: input.top,
      includeRight: input.right,
      includeIso: input.iso,
      includeSection: input.section,
      showHiddenLines: input.hiddenLines,
      showDimensions: input.dimensions,
      showBom: input.bom,
      showBalloons: input.autoBalloons,
      drawnBy: input.drawnBy,
      checkedBy: input.checkedBy,
      revisionCode: input.revision,
      viewportOffsets: offsets,
      balloons: balloons,
      gdtFrames: gdtFrames,
      dimensions: dimensions,
      assocDimensions: assocDimensions,
      diameterDims: diameterDims,
      detailViews: detailViews
    });
  }

  static function units():Context {
    final ctx = new Context();
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("in", {factor: 25.4, dimension: "length"});
    return ctx;
  }

  static function blockPath(block:DocumentBlock):String {
    final id = block.id;
    return id == null ? '${block.kind}_${block.start}' : '${block.kind}.id_$id';
  }

  static function fmt(v:Float):String {
    final r = v.roundTo(2);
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
