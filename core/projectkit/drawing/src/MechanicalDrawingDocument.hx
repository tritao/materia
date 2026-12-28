package projectkit.drawing;

import drawingkit.Sheet;
import drawingkit.Sheet.DrawingRevision;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.SheetDetails;
import drawingkit.Sheet.Viewport;
import drawingkit.SheetAnnotations;
import drawingkit.SheetAnnotations.AssocDimSpec;
import drawingkit.SheetAnnotations.AutoBalloonAnchor;
import drawingkit.SheetAnnotations.BalloonSpec;
import drawingkit.SheetAnnotations.DatumSpec;
import drawingkit.SheetAnnotations.DetailCalloutSpec;
import drawingkit.SheetAnnotations.DiameterDimSpec;
import drawingkit.SheetAnnotations.GdtSpec;
import drawingkit.SheetAnnotations.LinearDimSpec;
import drawingkit.SheetAnnotations.SectionCutSpec;
import drawingkit.SheetAnnotations.SurfaceFinishSpec;
import drawingkit.SheetSnap;
import drawingkit.SheetSnap.SheetSnapTarget;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;
import projectkit.drawing.DrawingSvgExporter;
import projectkit.drawing.DrawingSvgExporter.DrawingBomRow;
import projectkit.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import std.document.Block as DocumentBlock;
import std.document.Document;
import std.expression.Context;
import std.fs.Files;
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
  @:rename("datum_c")
  @:Doc("Optional tertiary datum reference.")
  public final datumC:String = "";
  @:Doc("Optional material condition modifier (e.g. Ⓜ, Ⓛ, Ⓢ).")
  public final modifier:String = "";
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

/** Typed schema contract for one ISO 1302 `surface_finish` child block inside `.drawing.hxon`. */
struct DrawingSurfaceFinishInput {
  public final header:BlockHeader;
  @:Doc("Surface roughness specification (e.g. Ra 1.6).")
  public final ra:String = "Ra 1.6";
  @:Choice("machined,cast,unmachined,any")
  @:Doc("Material removal requirement for the ISO 1302 symbol.")
  public final process:String = "machined";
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

/** Typed schema contract for one ISO 5459 `datum` feature triangle child block inside `.drawing.hxon`. */
struct DrawingDatumInput {
  public final header:BlockHeader;
  @:Doc("Fallback datum letter when omitted from the block label.")
  public final label:String = "A";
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

/** Typed schema contract for one explicit ISO 128-40 `section_view` cutting plane inside `.drawing.hxon`. */
struct DrawingSectionViewInput {
  public final header:BlockHeader;
  @:Doc("Parent orthographic viewport ID hosting the cutting-plane line.")
  public final parent:String = "Top";
  @:Quantity("length", "mm")
  public final x1:Float = 0.0;
  @:Quantity("length", "mm")
  public final y1:Float = 0.0;
  @:Quantity("length", "mm")
  public final x2:Float = 0.0;
  @:Quantity("length", "mm")
  public final y2:Float = 0.0;
  @:rename("look_x")
  public final lookX:Float = 0.0;
  @:rename("look_y")
  public final lookY:Float = 1.0;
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
  @:Doc("Optional relative or absolute path to the source .part.hxon, .assembly.hxon, or .mtrg file.")
  public final source:String = "";
  @:Range(0.0, 1.0)
  @:Doc("Optional radial explode factor (0.0 .. 1.0) for assembly drawings.")
  public final explode:Float = 0.0;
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
  @:Doc("Render automatic centermarks and bolt-circle pitch circles.")
  public final centerlines:Bool = true;
  @:Doc("Render automatic engineering hole and thread callouts.")
  public final callouts:Bool = true;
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
  @:rename("surface_finish")
  public final surfaceFinish:Array<DrawingSurfaceFinishInput>;
  public final datum:Array<DrawingDatumInput>;
  public final dim:Array<DrawingDimInput>;
  @:rename("assoc_dim")
  public final assocDim:Array<DrawingAssocDimInput>;
  @:rename("diameter_dim")
  public final diameterDim:Array<DrawingDiameterDimInput>;
  @:rename("section_view")
  public final sectionView:Array<DrawingSectionViewInput>;
  public final detail:Array<DrawingDetailInput>;
}

/** Plain declarative snapshot of a 2D mechanical engineering drawing sheet (`.drawing.hxon`). */
typedef MechanicalDrawingState = {
  final sheetNumber:String;
  final source:String;
  final explodeFactor:Float;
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
  @:optional final showCenterlines:Bool;
  @:optional final showCallouts:Bool;
  final showBom:Bool;
  final showBalloons:Bool;
  final drawnBy:String;
  final checkedBy:String;
  final revisionCode:String;
  final viewportOffsets:Array<{id:String, dx:Float, dy:Float}>;
  final balloons:Array<BalloonSpec>;
  final gdtFrames:Array<GdtSpec>;
  @:optional final surfaceFinishes:Array<SurfaceFinishSpec>;
  @:optional final datums:Array<DatumSpec>;
  final dimensions:Array<LinearDimSpec>;
  final assocDimensions:Array<AssocDimSpec>;
  final diameterDims:Array<DiameterDimSpec>;
  @:optional final sectionViews:Array<SectionCutSpec>;
  final detailViews:Array<DetailCalloutSpec>;
}

/** Output of `MechanicalDrawingDocument.composeSheet`. */
typedef ComposedMechanicalSheet = {
  final sheet:Sheet;
  final scale:Float;
  final sectionCutParentViewId:Null<String>;
  final snapTargets:Array<SheetSnapTarget>;
}

/**
 * Declarative `.drawing.hxon` serializer, schema-validated parser, and shared `drawingkit.Sheet`
 * composer backed by `std.schema.Schema.fromType<MechanicalDrawingInput>()` and `SheetAnnotations`.
 * Shared across the desktop app, `DrawingCommandHandler` (MCP), and direct headless CLI.
 */
class MechanicalDrawingDocument {
  @:processWide("immutable compiled schema constant, never mutated")
  static final parsedSchema = switch Schema.fromType<MechanicalDrawingInput>("drawing") {
    case Ok(s): s;
    case Err(error): throw Exception('Invalid MechanicalDrawingInput schema: $error');
  };

  /** Struct-derived HXON schema for `.drawing.hxon` files (supports `HxonAssist` completion & hover). */
  public static function schema():Schema return parsedSchema;

  /** Enabled standard view names for a parsed drawing state. */
  public static function enabledViews(s:MechanicalDrawingState):Array<String> {
    final views:Array<String> = [];
    if (s.includeFront) views.push("Front");
    if (s.includeTop) views.push("Top");
    if (s.includeRight) views.push("Right");
    if (s.includeIso) views.push("Isometric");
    if (s.includeSection) views.push("Section A-A");
    final secViews = s.sectionViews;
    if (secViews != null) {
      for (sv in secViews) views.push('Section ${sv.label}-${sv.label}');
    }
    for (dv in s.detailViews) views.push(dv.id);
    return views;
  }

  /** Total count of explicit annotations and detail callouts authored in the sheet. */
  public static function annotationCount(s:MechanicalDrawingState):Int {
    final sfCount = s.surfaceFinishes == null ? 0 : s.surfaceFinishes.length;
    final dtCount = s.datums == null ? 0 : s.datums.length;
    final svCount = s.sectionViews == null ? 0 : s.sectionViews.length;
    return s.balloons.length + s.gdtFrames.length + sfCount + dtCount + s.dimensions.length
      + s.assocDimensions.length + s.diameterDims.length + svCount + s.detailViews.length;
  }

  /** Serialize a `MechanicalDrawingState` to canonical `.drawing.hxon` source text. */
  public static function toHxon(s:MechanicalDrawingState):String {
    final out = StringBuilder();
    out.append('drawing ${quote(s.sheetNumber)} {\n');
    if (s.source != "") out.append('  source = ${quote(s.source)}\n');
    if (s.explodeFactor > 1e-6) out.append('  explode = ${fmt(s.explodeFactor)}\n');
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
    if (s.showCenterlines == false) out.append('  centerlines = false\n');
    if (s.showCallouts == false) out.append('  callouts = false\n');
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
        + (g.datumC != "" ? 'datum_c = ${quote(g.datumC)} ' : "")
        + (g.modifier != "" ? 'modifier = ${quote(g.modifier)} ' : "")
        + 'x = ${fmt(g.x)}mm y = ${fmt(g.y)}mm target_x = ${fmt(g.targetX)}mm target_y = ${fmt(g.targetY)}mm }\n');
    }
    final sfList = s.surfaceFinishes;
    if (sfList != null) {
      for (sf in sfList) {
        out.append('  surface_finish #${safeId(sf.id)} { '
          + 'ra = ${quote(sf.ra)} process = ${quote(sf.process)} '
          + 'x = ${fmt(sf.x)}mm y = ${fmt(sf.y)}mm target_x = ${fmt(sf.targetX)}mm target_y = ${fmt(sf.targetY)}mm }\n');
      }
    }
    final dtList = s.datums;
    if (dtList != null) {
      for (dt in dtList) {
        out.append('  datum ${quote(dt.label)} #${safeId(dt.id)} { '
          + 'x = ${fmt(dt.x)}mm y = ${fmt(dt.y)}mm target_x = ${fmt(dt.targetX)}mm target_y = ${fmt(dt.targetY)}mm }\n');
      }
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
    final svList = s.sectionViews;
    if (svList != null) {
      for (sv in svList) {
        out.append('  section_view ${quote(sv.label)} { '
          + 'parent = ${quote(sv.parentViewId)} x1 = ${fmt(sv.startModelX)}mm y1 = ${fmt(sv.startModelY)}mm '
          + 'x2 = ${fmt(sv.endModelX)}mm y2 = ${fmt(sv.endModelY)}mm '
          + 'look_x = ${fmt(sv.lookDirX)} look_y = ${fmt(sv.lookDirY)} }\n');
      }
    }
    for (dv in s.detailViews) {
      out.append('  detail ${quote(dv.label)} #${safeId(dv.id)} { '
        + 'parent = ${quote(dv.parentViewId)} cx = ${fmt(dv.cxModel)}mm cy = ${fmt(dv.cyModel)}mm '
        + 'r = ${fmt(dv.radiusModel)}mm mag = ${fmt(dv.magnification)} }\n');
    }
    out.append("}\n");
    return out.toString();
  }

  /** Read, parse, and schema-validate a `.drawing.hxon` file from disk. */
  public static function parseFile(path:String):Result<MechanicalDrawingState, String> {
    final text = try Files.readText(path).mapErr(e -> 'Cannot read "$path": ${e.describe()}');
    return parseHxon(text);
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
      balloons.push(BalloonSpec(id, item, b.x, b.y, b.targetX, b.targetY));
    }

    final gdtFrames:Array<GdtSpec> = [];
    for (g in input.gdt) {
      final id = g.header.id ?? ("gdt-" + (seq++));
      gdtFrames.push(GdtSpec(id, g.symbol, g.tolerance, g.datumA, g.datumB, g.x, g.y, g.targetX, g.targetY,
        g.datumC, g.modifier));
    }

    final surfaceFinishes:Array<SurfaceFinishSpec> = [];
    for (sf in input.surfaceFinish) {
      final id = sf.header.id ?? ("sf-" + (seq++));
      surfaceFinishes.push(SurfaceFinishSpec(id, sf.ra, sf.process, sf.x, sf.y, sf.targetX, sf.targetY));
    }

    final datums:Array<DatumSpec> = [];
    for (dt in input.datum) {
      final label = dt.header.labels.length > 0 ? dt.header.labels[0] : dt.label;
      final id = dt.header.id ?? ("datum-" + (seq++));
      datums.push(DatumSpec(id, label, dt.x, dt.y, dt.targetX, dt.targetY));
    }

    final dimensions:Array<LinearDimSpec> = [];
    for (d in input.dim) {
      final id = d.header.id ?? ("dim-" + (seq++));
      dimensions.push(LinearDimSpec(id, d.x1, d.y1, d.x2, d.y2, d.offset, d.label));
    }

    final assocDimensions:Array<AssocDimSpec> = [];
    for (ad in input.assocDim) {
      final viewId = ad.header.labels.length > 0 ? ad.header.labels[0] : ad.view;
      final id = ad.header.id ?? ("adim_" + (seq++));
      assocDimensions.push(AssocDimSpec(id, viewId, ad.x1, ad.y1, ad.x2, ad.y2, ad.offset));
    }

    final diameterDims:Array<DiameterDimSpec> = [];
    for (dd in input.diameterDim) {
      final viewId = dd.header.labels.length > 0 ? dd.header.labels[0] : dd.view;
      final id = dd.header.id ?? ("ddim_" + (seq++));
      diameterDims.push(DiameterDimSpec(id, viewId, dd.cx, dd.cy, dd.r, dd.diameter, dd.dx, dd.dy));
    }

    final sectionViews:Array<SectionCutSpec> = [];
    for (sv in input.sectionView) {
      final label = sv.header.labels.length > 0 ? sv.header.labels[0] : "A";
      sectionViews.push(SectionCutSpec(label, sv.parent, sv.x1, sv.y1, sv.x2, sv.y2, sv.lookX, sv.lookY));
    }

    final detailViews:Array<DetailCalloutSpec> = [];
    for (dv in input.detail) {
      final label = dv.header.labels.length > 0 ? dv.header.labels[0] : "B";
      detailViews.push(DetailCalloutSpec("Detail " + label, label, dv.parent, dv.cx, dv.cy, dv.r,
        Math.max(1.5, dv.mag)));
    }

    final axis = if (input.sectionAxis < 0) 0 else if (input.sectionAxis > 2) 2 else input.sectionAxis;
    return Ok({
      sheetNumber: sheetNumber,
      source: input.source,
      explodeFactor: Math.max(0.0, Math.min(1.0, input.explode)),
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
      showCenterlines: input.centerlines,
      showCallouts: input.callouts,
      showBom: input.bom,
      showBalloons: input.autoBalloons,
      drawnBy: input.drawnBy,
      checkedBy: input.checkedBy,
      revisionCode: input.revision,
      viewportOffsets: offsets,
      balloons: balloons,
      gdtFrames: gdtFrames,
      surfaceFinishes: surfaceFinishes,
      datums: datums,
      dimensions: dimensions,
      assocDimensions: assocDimensions,
      diameterDims: diameterDims,
      sectionViews: sectionViews,
      detailViews: detailViews
    });
  }

  /** Return a copy of `state` with its paper sheet `format` replaced (e.g. `"A3"` -> `"A2"`). */
  public static function withFormat(state:MechanicalDrawingState, format:String):MechanicalDrawingState {
    return {
      sheetNumber: state.sheetNumber,
      source: state.source,
      explodeFactor: state.explodeFactor,
      format: format,
      portrait: state.portrait,
      scaleFactor: state.scaleFactor,
      sectionAxis: state.sectionAxis,
      includeFront: state.includeFront,
      includeTop: state.includeTop,
      includeRight: state.includeRight,
      includeIso: state.includeIso,
      includeSection: state.includeSection,
      showHiddenLines: state.showHiddenLines,
      showDimensions: state.showDimensions,
      showCenterlines: state.showCenterlines ?? true,
      showCallouts: state.showCallouts ?? true,
      showBom: state.showBom,
      showBalloons: state.showBalloons,
      drawnBy: state.drawnBy,
      checkedBy: state.checkedBy,
      revisionCode: state.revisionCode,
      viewportOffsets: state.viewportOffsets,
      balloons: state.balloons,
      gdtFrames: state.gdtFrames,
      surfaceFinishes: state.surfaceFinishes ?? [],
      datums: state.datums ?? [],
      dimensions: state.dimensions,
      assocDimensions: state.assocDimensions,
      diameterDims: state.diameterDims,
      sectionViews: state.sectionViews ?? [],
      detailViews: state.detailViews
    };
  }

  /**
   * Compose a `drawingkit.Sheet` via `composeSheet`, automatically falling back from `"A3"` to `"A2"`
   * when auto-fit scaling (`scaleFactor <= 0`) overflows an A3 sheet.
   */
  public static function composeSheetWithFallback(state:MechanicalDrawingState,
      views:Array<ProjectedDrawingView>, boundsCenter:Array<Float>, title:String,
      bomRows:Array<DrawingBomRow>, ?sheetTitleSuffix:String,
      ?revisionNote:String):Result<ComposedMechanicalSheet, String> {
    return switch composeSheet(state, views, boundsCenter, title, bomRows, sheetTitleSuffix, revisionNote) {
      case Ok(res): Ok(res);
      case Err(reason):
        if (state.scaleFactor <= 0.0 && state.format == "A3") {
          switch composeSheet(withFormat(state, "A2"), views, boundsCenter, title, bomRows, sheetTitleSuffix,
            revisionNote) {
            case Ok(res): Ok(res);
            case Err(_): Err(reason);
          }
        } else {
          Err(reason);
        }
    };
  }

  /**
   * Compose a complete `drawingkit.Sheet` from projected views and a `MechanicalDrawingState`,
   * applying persisted viewport offsets, section cut arrows, circular detail views, snap extraction,
   * auto-balloons, and all user annotations via `drawingkit.SheetAnnotations`.
   */
  public static function composeSheet(state:MechanicalDrawingState, views:Array<ProjectedDrawingView>,
      boundsCenter:Array<Float>, title:String, bomRows:Array<DrawingBomRow>,
      ?sheetTitleSuffix:String, ?revisionNote:String):Result<ComposedMechanicalSheet, String> {
    final opts = MechanicalSheetOptions(sheetId: state.sheetNumber,
      project: title,
      title: title + (sheetTitleSuffix ?? " · Engineering Drawing"),
      number: state.sheetNumber,
      format: state.format,
      portrait: state.portrait,
      scale: state.scaleFactor > 0.0 ? state.scaleFactor : null,
      details: SheetDetails(state.drawnBy, state.checkedBy, "Issued"),
      revision: DrawingRevision(state.revisionCode, "Current", revisionNote ?? "Associative 2D drawing"),
      bomTitle: "PARTS LIST",
      bomRows: state.showBom ? bomRows : null,
      showDimensions: state.showDimensions,
      showCenterlines: state.showCenterlines ?? true,
      showCallouts: state.showCallouts ?? true);

    final built = try DrawingSvgExporter.toSheetWithScale(views, opts);
    final sheet = built.sheet;
    final offsetMap = Map<String, {dx:Float, dy:Float}>();
    for (o in state.viewportOffsets) offsetMap.set(o.id, {dx: o.dx, dy: o.dy});

    for (i in 0...sheet.views.length) {
      final v = sheet.views[i];
      final off = offsetMap.get(v.id);
      if (off == null || (Math.abs(off.dx) < 1e-6 && Math.abs(off.dy) < 1e-6)) continue;
      final nx = Math.max(10.0, Math.min(sheet.width - 10.0 - v.width, v.x + off.dx));
      final ny = Math.max(10.0, Math.min(sheet.height - 32.0 - v.height, v.y + off.dy));
      final content = PaperContent(v.width, v.height, v.marks.copy(), v.markStyles);
      sheet.views[i] = Viewport.paper(v.id, nx, ny, content, v.transform);
    }

    final sectionCutParentViewId = state.includeSection
      ? appendSectionCut(sheet, views, boundsCenter, state.sectionAxis) : null;

    final customSections = state.sectionViews;
    if (customSections != null) {
      for (sv in customSections) {
        _ = SheetAnnotations.appendSectionCut(sheet, sv);
      }
    }

    for (dv in state.detailViews) {
      final off = offsetMap.get(dv.id);
      final detailVp = SheetAnnotations.buildDetailViewport(sheet, dv, off?.dx, off?.dy);
      if (detailVp != null) sheet.views.push(detailVp);
    }

    final snapTargets = SheetSnap.extract(sheet);

    if (state.showBalloons && bomRows.length > 0 && sheet.views.length > 0) {
      final primary = pickBalloonTargetViewport(sheet);
      if (primary != null) {
        final primaryProj = views.find(v -> v.viewId == primary.id);
        final anchorMap = Map<String, {x:Float, y:Float}>();
        final projAnchors = primaryProj?.componentAnchors;
        if (projAnchors != null) {
          for (pa in projAnchors) {
            final mapped = primary.modelToPaper(pa.x, pa.y);
            if (mapped != null) anchorMap.set(pa.componentId, mapped);
          }
        }
        final autoAnchors:Array<AutoBalloonAnchor> = [];
        for (i in 0...bomRows.length) {
          final row = bomRows[i];
          final hit = anchorMap.get(row.partId);
          final tx = hit != null ? hit.x : primary.x + primary.width * (0.2 + 0.6 * ((i + 0.5) / bomRows.length));
          final ty = hit != null ? hit.y : primary.y + primary.height * (0.3 + 0.35 * ((i % 3) * 0.5));
          autoAnchors.push(AutoBalloonAnchor(row.item, tx, ty));
        }
        for (balloon in SheetAnnotations.layoutAutoBalloons(sheet, primary, autoAnchors)) {
          SheetAnnotations.appendBalloon(sheet, balloon);
        }
      }
    }

    for (b in state.balloons) SheetAnnotations.appendBalloon(sheet, b);
    for (g in state.gdtFrames) SheetAnnotations.appendGdtFrame(sheet, g);
    final sfList = state.surfaceFinishes;
    if (sfList != null) {
      for (sf in sfList) SheetAnnotations.appendSurfaceFinish(sheet, sf);
    }
    final dtList = state.datums;
    if (dtList != null) {
      for (dt in dtList) SheetAnnotations.appendDatum(sheet, dt);
    }
    for (d in state.dimensions) SheetAnnotations.appendLinearDim(sheet, d, built.scale);
    for (ad in state.assocDimensions) _ = SheetAnnotations.appendAssocDim(sheet, ad);
    for (dd in state.diameterDims) _ = SheetAnnotations.appendDiameterDim(sheet, dd);

    return Ok({
      sheet: sheet,
      scale: built.scale,
      sectionCutParentViewId: sectionCutParentViewId,
      snapTargets: snapTargets
    });
  }

  static function pickBalloonTargetViewport(sheet:Sheet):Null<Viewport> {
    for (preferred in ["Isometric", "Front", "Top", "Right"]) {
      final vp = sheet.viewportById(preferred);
      if (vp != null) return vp;
    }
    return sheet.views.find(v -> v.id != "bom");
  }

  static function appendSectionCut(sheet:Sheet, views:Array<ProjectedDrawingView>, boundsCenter:Array<Float>,
      sectionAxis:Int):Null<String> {
    final candidates = if (sectionAxis == 1) ["Top", "Right"];
    else if (sectionAxis == 0) ["Front", "Top"];
    else ["Front", "Right"];

    var parentId:Null<String> = null;
    for (cid in candidates) {
      if (sheet.viewportById(cid)?.transform != null) {
        parentId = cid;
        break;
      }
    }
    if (parentId == null) return null;
    final proj = views.find(v -> v.viewId == parentId);
    if (proj == null) return null;

    final isHorizontal = (sectionAxis == 1 && parentId == "Top") || sectionAxis == 2;
    final spec = if (isHorizontal) {
      final cutY = sectionAxis == 1 ? boundsCenter[1] : boundsCenter[2];
      SectionCutSpec("A", parentId, proj.bounds.minX, cutY, proj.bounds.maxX, cutY, 0.0, 1.0);
    } else {
      final cutX = sectionAxis == 0 ? boundsCenter[0] : boundsCenter[1];
      SectionCutSpec("A", parentId, cutX, proj.bounds.minY, cutX, proj.bounds.maxY, 1.0, 0.0);
    };
    return SheetAnnotations.appendSectionCut(sheet, spec) ? parentId : null;
  }

  static function units():Context {
    final ctx = Context();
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
    final out = StringBuilder();
    for (cp in raw.codePoints()) {
      final ok = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code) || cp == "_".code;
      out.append(ok ? String.fromCharCode(cp) : "_");
    }
    final res = out.toString();
    return res == "" ? "n1" : res;
  }
}
