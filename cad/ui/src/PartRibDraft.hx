package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartRib;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import std.collections.ReadonlyArray;
import std.json.Json;

/** What one `block "rib"` authors; `depthMm` is null for a closed gusset, which takes its height from the profile. */
typedef PartRibSpec = {
  final thicknessMm:Float;
  final depthMm:Null<Float>;
  final draftAngleDeg:Float;
  final side:String;
}

/** World frame of the rib's section: a point on it (mm), its plane normal and the direction the web runs in. */
typedef PartRibFrame = {
  final originMm:Vector;
  final normal:Vector;
  final tangent:Vector;
  /** Length of a path that is one straight segment centred on the origin; 0 for every other section. */
  final straightMm:Float;
}

/** Creation callback and section placement for a new `PartRibDraft`. */
typedef PartRibDraftOptions = {
  ?create:(PartRibSpec) -> Result<String, String>,
  ?targetId:String,
  ?frame:PartRibFrame,
  ?openWeb:Bool,
  ?thicknessMm:Float,
  ?depthMm:Float,
  ?draftAngleDeg:Float,
  ?side:String
}

/**
 * Interactive live draft for a `.part.hxon` `block "rib"` feature: `thickness`, `depth` (the web height of an open
 * path), `draft` angle and `side` (`"both"` | `"positive"` | `"negative"`).
 */
class PartRibDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public static final SIDES:ReadonlyArray<String> = ["both", "positive", "negative"];

  public final kind:String = "rib";
  public final targetId:String;
  /** True for a web grown from an open path; false for a gusset thickened from a closed profile. */
  public final openWeb:Bool;
  public final frame:PartRibFrame;
  /** Grows the web against its sketch normal; authored only in HXON. */
  public final reversed:Bool;
  public var thicknessText:String;
  public var depthText:String;
  public var draftAngleText:String;
  public var side:String;
  public final thicknessEditable:Bool;
  public final depthEditable:Bool;
  public final draftAngleEditable:Bool;
  public final sideEditable:Bool;
  final originalThicknessText:String;
  final originalDepthText:String;
  final originalDraftAngleText:String;
  final originalSide:String;
  final create:Null<(PartRibSpec) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, ?options:PartRibDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    create = options?.create;
    if (create != null) {
      targetId = options?.targetId ?? "";
      openWeb = options?.openWeb ?? true;
      frame = options?.frame ?? {originMm: Vector(), normal: Vector.Z(), tangent: Vector.X(), straightMm: 0.0};
      reversed = false;
      thicknessText = PartDraftFields.lengthText(options?.thicknessMm ?? 3.0);
      depthText = PartDraftFields.lengthText(options?.depthMm ?? 10.0);
      draftAngleText = PartDraftFields.angleText(options?.draftAngleDeg ?? 0.0);
      side = options?.side ?? "both";
      thicknessEditable = true;
      depthEditable = openWeb;
      draftAngleEditable = true;
      sideEditable = true;
    } else {
      final block = doc.blockById(id);
      final data = findHxonRib(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the rib feature first");
      targetId = data.target ?? "";
      final section = doc.featureByBlockId(data.path ?? data.profile ?? data.source ?? "");
      openWeb = section is ConstrainedSketchFeature && section.openPath;
      frame = sectionFrame(doc, section);
      reversed = data.reversed;
      thicknessText = PartDraftFields.lengthText(data.thickness.value);
      depthText = PartDraftFields.lengthText(data.depth?.value ?? 0.0);
      draftAngleText = PartDraftFields.angleText(data.draft.value * 180.0 / Math.PI);
      side = switch data.side {
        case "positive" | "left": "positive";
        case "negative" | "right": "negative";
        default: "both";
      };
      thicknessEditable = PartDraftFields.isLiteral(block, "thickness");
      depthEditable = openWeb && PartDraftFields.isLiteral(block, "depth");
      draftAngleEditable = PartDraftFields.isLiteral(block, "draft");
      sideEditable = PartDraftFields.isLiteral(block, "side");
    }
    originalThicknessText = thicknessText;
    originalDepthText = depthText;
    originalDraftAngleText = draftAngleText;
    originalSide = side;
  }

  /** The placement of a section feature: the first straight segment of a sketch, or its plane's own axes. */
  public static function sectionFrame(doc:DocumentHxon, section:Null<materia.cad.parametric.Feature>):PartRibFrame {
    final mm = doc.document.metresPerUnit * 1000.0;
    if (section is ConstrainedSketchFeature) {
      final plane = section.workplane();
      final solved = section.solvedSketch();
      final authored = section.sketch();
      final scale = materia.spatial.LengthUnit.millimetresPerUnit(authored.units);
      if (solved != null) {
        final drawn = authored.viewEntities().count(entity -> !entity.construction && entity.kind != "point");
        for (entity in authored.viewEntities()) {
          final second = entity.second;
          if (entity.construction || entity.kind != "line" || second == null) continue;
          final a = solved.point(entity.first);
          final b = solved.point(second);
          final start = plane.toWorld(Vector(a[0] * scale / mm, a[1] * scale / mm, 0.0));
          final end = plane.toWorld(Vector(b[0] * scale / mm, b[1] * scale / mm, 0.0));
          return {
            originMm: start.add(end).scale(0.5 * mm),
            normal: plane.normal.normalized(),
            tangent: end.subtract(start).normalized(),
            straightMm: drawn == 1 ? end.subtract(start).length() * mm : 0.0
          };
        }
      }
      return {
        originMm: plane.origin.scale(mm),
        normal: plane.normal.normalized(),
        tangent: plane.xDirection.normalized(),
        straightMm: 0.0
      };
    }
    final plane = if (section is ProfileFeature) section.plane else if (section is SketchFeature) section.plane
      else null;
    return plane == null ? {originMm: Vector(), normal: Vector.Z(), tangent: Vector.X(), straightMm: 0.0}
      : {
        originMm: plane.origin.scale(mm),
        normal: plane.normal.normalized(),
        tangent: plane.xDirection.normalized(),
        straightMm: 0.0
      };
  }

  public function setInput(thicknessText:String, ?depthText:String, ?draftAngleText:String, ?side:String):Void {
    this.thicknessText = thicknessText;
    if (depthText != null) this.depthText = depthText;
    if (draftAngleText != null) this.draftAngleText = draftAngleText;
    if (side != null) this.side = side;
  }

  /** Move the material to the other side of the section; a rib grown on both sides starts at the positive one. */
  public function flipSide():Void side = side == "positive" ? "negative" : "positive";

  public function thicknessMm(unit:String = "mm"):Float
    return PartDraftFields.lengthMm(thicknessText, unit) ?? 1.0;

  public function depthMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(depthText, unit) ?? 1.0;

  public function draftAngleDeg():Float return PartDraftFields.angleDeg(draftAngleText) ?? 0.0;

  /** The unit direction the thickness is measured along. */
  public function thicknessAxis():Vector
    return openWeb ? frame.normal.cross(frame.tangent).normalized() : frame.normal;

  /** The unit direction an open web grows in. */
  public function depthAxis():Vector return reversed ? frame.normal.scale(-1.0) : frame.normal;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final unit = doc.part.length_unit;
    final refused = PartDraftFields.refusal(thicknessEditable, thicknessText != originalThicknessText, "thickness")
      ?? PartDraftFields.refusal(depthEditable, depthText != originalDepthText, "depth")
      ?? PartDraftFields.refusal(draftAngleEditable, draftAngleText != originalDraftAngleText, "draft")
      ?? PartDraftFields.refusal(sideEditable, side != originalSide, "side");
    if (refused != null) return Err(refused);
    if (!SIDES.contains(side)) return Err('Rib side must be "both", "positive" or "negative"');
    final thickness = PartDraftFields.lengthMm(thicknessText, unit);
    if (thickness == null || thickness <= 0.0) return Err("Enter a positive rib thickness");
    final depth = openWeb ? PartDraftFields.lengthMm(depthText, unit) : null;
    if (openWeb && (depth == null || depth <= 0.0)) return Err("Enter a positive rib height");
    final angle = PartDraftFields.angleDeg(draftAngleText);
    if (angle == null || Math.abs(angle) >= 85.0) return Err("Rib draft angle must be between -85° and 85°");
    final insert = create;
    if (insert != null) {
      return insert({
        thicknessMm: thickness,
        depthMm: depth,
        draftAngleDeg: angle.roundTo(4),
        side: side
      });
    }
    var next = doc.hxon;
    if (thicknessText != originalThicknessText) next = try next.setField(id, "thickness", thickness + "mm");
    if (depthText != originalDepthText && depth != null) next = try next.setField(id, "depth", depth + "mm");
    if (draftAngleText != originalDraftAngleText) next = try next.setField(id, "draft", angle.roundTo(4) + "deg");
    if (side != originalSide) next = try next.setField(id, "side", Json.print(Text(side)));
    return Ok(next.source);
  }

  static function findHxonRib(doc:DocumentHxon, id:String):Null<HxonPartRib> {
    for (item in doc.part.rib) {
      if (item.header.id == id) return item;
    }
    for (body in doc.part.body) {
      for (item in body.rib) {
        if (item.header.id == id) return item;
      }
    }
    return null;
  }
}
