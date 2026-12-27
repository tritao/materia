package materia.tooling.panel;

import materia.casting.CastingPrism.CastingPoint2;
import materia.casting.CastingProfile.CastingCurveKind;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingRecordCodec;
import materia.project.CanonicalJson;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingEnums.CoatedFace;
import materia.tooling.ToolingEnums.ContactFace;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.ToolingEnums.StockDirection;
import materia.tooling.panel.PanelPlan.PanelOperation;
import materia.tooling.panel.PanelPlan.PanelOperationKind;
import std.json.JsonObject;
import std.json.JsonValue;

/** Strict exact local-part recipe, separate from occurrence placement and qualification. */
class PanelCodec {
  public static inline final LABEL_WIDTH_MM = 30.0;
  public static inline final LABEL_HEIGHT_MM = 8.0;

  public static function encode(panel:PanelPlan):String {
    final text = ToolingCodec.canonical({format: "materia.tooling-panel", version: 3, panel: copy(panel)}) + "\n";
    if (std.bytes.Bytes.ofString(text).length > 262144) throw "Panel record exceeds size limit";
    return text;
  }

  public static function fingerprint(panel:PanelPlan):String
    return ToolingCodec.digest({format: "materia.tooling-panel", version: 3, panel: copy(panel)});

  public static function decode(text:String):PanelPlan {
    if (text == null || std.bytes.Bytes.ofString(text).length > 262144) throw "Panel record exceeds size limit";
    final r = CastingRecordCodec.parseJsonValue(text).asObject();
    if (r == null) throw "Expected panel object";
    obj(r, ["format", "version", "panel"]);
    if (s(r, "format") != "materia.tooling-panel" || n(r, "version") != 3) throw "Unsupported panel format/version";
    final panelVal = CastingRecordCodec.jsonField(r, "panel");
    final panel = panelVal?.asObject();
    if (panel == null) throw "Expected panel object";
    if (panel.array("contactOpenings") == null) throw "Missing/invalid panel contactOpenings";
    return read(panel);
  }

  public static function copy(panel:PanelPlan):PanelPlan
    return read(CastingRecordCodec.requireObject(CanonicalJson.toJsonValue(panel), "panel"));

  public static function snapshot(raw:JsonValue):PanelPlan
    return read(CastingRecordCodec.requireObject(raw, "panel"));

  public static function side(v:String):MachiningSide return switch v {
    case "positive-z":
      MachiningSide.PositiveZ;
    case "negative-z":
      MachiningSide.NegativeZ;
    default:
      throw "Invalid machining side";
  };

  public static function contact(v:String):ContactFace return switch v {
    case "none":
      ContactFace.None;
    case "positive-z":
      ContactFace.PositiveZ;
    case "negative-z":
      ContactFace.NegativeZ;
    default:
      throw "Invalid contact face";
  };

  public static function kind(v:String):PanelOperationKind return switch v {
    case "outside-profile":
      OutsideProfile;
    case "inside-profile":
      InsideProfile;
    case "pocket":
      Pocket;
    case "rebate":
      Rebate;
    case "drill":
      Drill;
    default:
      throw "Unsupported panel operation kind";
  };

  static function read(r:JsonObject):PanelPlan {
    obj(r,
      [
        "id",
        "revision",
        "stock",
        "operations",
        "minimumLigament",
        "contactFace",
        "contactOpenings",
        "labelSide",
        "labelX",
        "labelY"
      ]);
    final openings:Array<String> = [];
    for (v in arr(r, "contactOpenings", 128)) {
      final id = v.asText();
      if (id == null) throw "Invalid contact opening";
      identifier(id);
      if (openings.contains(id)) throw "Duplicate contact opening";
      openings.push(id);
    }
    std.Comparison.sort(openings);
    final raw = requireObj(r, "stock");
    obj(raw,
      [
        "materialSpec",
        "nominalThickness",
        "measuredThickness",
        "thicknessVariation",
        "width",
        "height",
        "coatedFace",
        "allowedRotations",
        "directionConstraint"
      ]);
    final rotations:Array<Int> = [];
    for (v in arr(raw, "allowedRotations", 2)) {
      final a = numberValue(v, "v");
      if (a != 0 && a != 90) throw "Invalid panel rotation";
      if (rotations.contains(a.toInt())) throw "Duplicate panel rotation";
      rotations.push(a.toInt());
    }
    std.Comparison.sort(rotations);
    final t = pos(raw, "measuredThickness");
    final variation = nonneg(raw, "thicknessVariation");
    final coating = ToolingCodec.coatedFace(s(raw, "coatedFace"));
    final direction = ToolingCodec.stockDirection(s(raw,
      "directionConstraint"));
    if (variation >= t || rotations.length == 0
      || (direction == StockDirection.WidthAligned && rotations.contains(90))) {
      throw "Invalid panel stock";
    }
    final revision = pos(r, "revision");
    if (revision != Math.floor(revision) || revision > 1000000000) throw "Invalid panel revision";
    final p:PanelPlan = {
      id: s(r, "id"),
      revision: revision.toInt(),
      stock: {
        materialSpec: s(raw, "materialSpec"),
        nominalThickness: pos(raw, "nominalThickness"),
        measuredThickness: t,
        thicknessVariation: variation,
        width: pos(raw, "width"),
        height: pos(raw, "height"),
        coatedFace: coating,
        allowedRotations: rotations,
        directionConstraint: direction
      },
      operations: [],
      contactOpenings: openings,
      minimumLigament: pos(r, "minimumLigament"),
      contactFace: contact(s(r, "contactFace")),
      labelSide: side(s(r, "labelSide")),
      labelX: n(r, "labelX"),
      labelY: n(r, "labelY")
    };
    identifier(p.id);
    if (p.contactFace != ContactFace.None
      && coating != CoatedFace.Both && (p.contactFace:String) != (coating:String)) {
      throw "Uncoated contact face";
    }
    final ids = Map<String, Bool>();
    final setups = Map<String, String>();
    for (item in arr(r, "operations", 128)) {
      final op = readOperation(CastingRecordCodec.requireObject(item, "panel"));
      identifier(op.id);
      identifier(op.setupId);
      if (setups.exists(op.setupId)
        && setups.get(op.setupId) != (op.side:String)) {
        throw "Setup contains opposite machining faces";
      }
      setups.set(op.setupId, (op.side:String));
      if (ids.exists(op.id)) throw "Duplicate panel operation";
      ids.set(op.id, true);
      PanelContours.operation(op);
      if (op.depth > t
        || (op.through && op.depth != t) || (!op.through && op.depth >= t)) {
        throw "Invalid cut depth/through";
      }
      if ((op.kind == OutsideProfile
        || op.kind == InsideProfile) && !op.through) {
        throw "Profile operation must be through";
      }
      if ((op.kind == Pocket || op.kind == Rebate)
        && (op.through || t - op.depth < p.minimumLigament)) {
        throw "Pocket leaves insufficient shelf";
      }
      if (op.kind != OutsideProfile && p.contactFace != ContactFace.None && (op.through
        || (op.side:String) == (p.contactFace:String)) && !openings.contains(op.id)) {
        throw "Cut pierces contact skin";
      }

      p.operations.push(op);
    }
    for (op in p.operations) {
      if (op.accessVia != null) {
        final parents = p.operations.filter(v -> v.id == op.accessVia);
        if (parents.length != 1) throw "Unknown operation access pocket";
        final parent = parents[0];
        final bounds = CastingProfileGeometry.bounds(op.contour);
        if ((parent.kind != Pocket && parent.kind != Rebate)
          || parent.through || parent.side != op.side || op.depth <= parent.depth
          || !CastingProfileGeometry.containsRect(parent.contour,
          bounds.x,
          bounds.y,
          bounds.width,
          bounds.height)) {
          throw "Invalid operation access pocket";
        }
      }
    }
    for (id in openings) {
      if (!ids.exists(id)
        || p.operations.count(o -> o.id == id && o.kind != OutsideProfile) != 1) {
        throw "Unknown contact opening";
      }
    }
    p.operations.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final outline = PanelContours.outside(p);
    final b = CastingProfileGeometry.bounds(outline);
    if (Math.abs(b.x) > 1e-7 || Math.abs(b.y) > 1e-7) throw "Panel blank origin must be lower-left";
    if (!((b.width <= p.stock.width && b.height <= p.stock.height && rotations.contains(0)) || (b.width
      <= p.stock.height && b.height <= p.stock.width && rotations.contains(90)))) {
      throw "Panel exceeds stock";
    }
    for (op in p.operations) {
      if (op.kind != OutsideProfile) {
        final q = CastingProfileGeometry.bounds(op.contour);
        final m = p.minimumLigament;
        if (op.kind == InsideProfile || op.kind == Pocket || op.kind == Rebate) cutterFit(op, outline);
        if (op.kind == Rebate) {
          var meets = false;
          for (a in outline) {
            for (c in op.contour) {
              if (CastingProfileGeometry.intersections(a,
                c).length > 0) {
                meets = true;
              }
            }
          }
          if (!meets) throw "Rebate must have an open side";
        } else if (!CastingProfileGeometry.containsRect(outline,
          q.x - m, q.y - m, q.width + 2 * m, q.height + 2 * m)) {
          throw "Insufficient panel edge ligament";
        }
        for (other in p.operations) {
          if (other.id < op.id
            && other.kind != OutsideProfile && op.accessVia != other.id && other.accessVia != op.id) {
            final a = CastingProfileGeometry.bounds(other.contour);
            final dx = Math.max(0,
              Math.max(a.x - q.x - q.width, q.x - a.x - a.width));
            final dy = Math.max(0, Math.max(a.y - q.y - q.height, q.y - a.y - a.height));
            if (Math.sqrt(dx * dx + dy * dy) < m && CastingProfileGeometry.distanceBetween(op.contour, other.contour)
              < m - 1e-7) {
              throw "Insufficient ligament between cuts: " + p.id + "/" + other.id + ", " + op.id;
            }
          }
        }
      }
    }
    if (p.contactFace != ContactFace.None
      && (p.contactFace:String) == (p.labelSide:String)) {
      throw "Label zone on contact face";
    }
    if (!CastingProfileGeometry.containsRect(outline,
      p.labelX - LABEL_WIDTH_MM / 2,
      p.labelY - LABEL_HEIGHT_MM / 2,
      LABEL_WIDTH_MM,
      LABEL_HEIGHT_MM)) {
      throw "Label zone outside panel";
    }
    for (op in p.operations) {
      if (op.kind != OutsideProfile) {
        final q = CastingProfileGeometry.bounds(op.contour);
        if (q.x < p.labelX + LABEL_WIDTH_MM / 2 && q.x + q.width > p.labelX - LABEL_WIDTH_MM / 2 && q.y < p.labelY
          + LABEL_HEIGHT_MM / 2 && q.y + q.height > p.labelY - LABEL_HEIGHT_MM / 2) {
          throw "Label zone intersects cut";
        }
      }
    }
    return p;
  }

  /** Positive curvature is an internal stock corner for a CCW removed region.
   * Rebate corners on/outside the blank are open approach boundaries.
   */
  public static function cutterFit(op:PanelOperation, outline:Array<CastingSegment>):Void {
    final bounds = CastingProfileGeometry.bounds(op.contour);
    final sign = op.kind == OutsideProfile ? -1 : 1;
    if (op.kind != OutsideProfile && Math.min(bounds.width,
      bounds.height) + 1e-7 < op.toolDiameter) {
      throw "Cutter does not fit slot: " + op.id;
    }
    for (i in 0...op.contour.length) {
      final seg = op.contour[i];
      final next = op.contour[(i + 1) % op.contour.length];
      final c = seg.center;
      if (c != null && seg.sweep * sign > 0 && 2 * PanelContours.distance(c,
        seg.start) + 1e-7 < op.toolDiameter) {
        throw "Cutter exceeds internal radius: " + op.id;
      }
      final a = CastingProfileGeometry.tangent(seg, true);
      final b = CastingProfileGeometry.tangent(next, false);
      final cross = a.x * b.y - a.y * b.x;
      if (cross * sign <= 1e-8 * Math.sqrt((a.x * a.x + a.y * a.y) * (b.x * b.x + b.y * b.y))) continue;
      var open = false;
      if (op.kind == Rebate) {
        for (edge in outline) {
          if (CastingProfileGeometry.on(edge, seg.end)) open = true;
        }
        if (!CastingProfileGeometry.inside(outline, seg.end.x, seg.end.y)) open = true;
      }
      if (!open) throw "Cutter cannot cut sharp internal corner: " + op.id;
    }
  }

  public static function operationSnapshot(o:JsonValue):PanelOperation
    return readOperation(CastingRecordCodec.requireObject(o, "panel"));

  static function readOperation(o:JsonObject):PanelOperation {
    obj(o,
      [
        "id",
        "kind",
        "contour",
        "side",
        "setupId",
        "depth",
        "through",
        "toolDiameter",
        "reliefToolDiameter",
        "accessVia"
      ]);
    final rawContour = CastingRecordCodec.jsonField(o, "contour");
    final contour = readContour(rawContour ?? JsonValue.Null);
    final relief = CastingRecordCodec.jsonField(o, "reliefToolDiameter");
    final op:PanelOperation = {
      id: s(o, "id"),
      kind: kind(s(o, "kind")),
      contour: contour,
      side: side(s(o, "side")),
      setupId: s(o, "setupId"),
      depth: pos(o, "depth"),
      through: flag(o, "through"),
      toolDiameter: pos(o, "toolDiameter"),
      reliefToolDiameter: relief == null ? null : pos(o, "reliefToolDiameter"),
      accessVia: CastingRecordCodec.jsonField(o, "accessVia") == null ? null : s(o, "accessVia")
    };
    identifier(op.id);
    identifier(op.setupId);
    validateToolGeometry(op);
    if (op.kind == InsideProfile || op.kind == Pocket) cutterFit(op, []);
    return op;
  }

  static function validateToolGeometry(op:PanelOperation):Void {
    final contour = op.contour;
    if (op.reliefToolDiameter != null) {
      if (op.reliefToolDiameter != op.toolDiameter) throw "Relief cutter must match operation tool";
      for (seg in contour) {
        final c = seg.center;
        if (c != null && Math.abs(2 * PanelContours.distance(c,
          seg.start) - op.toolDiameter) > 1e-7) {
          throw "Relief radius does not match cutter";
        }
      }
    }
    if (op.kind == Drill) {
      final first = contour[0];
      final c = first.center;
      if (c == null) throw "Drill needs an exact circle";
      final diameter = 2 * PanelContours.distance(c, first.start);
      for (seg in contour) {
        final center = seg.center;
        if (center == null || PanelContours.distance(center, c) > 1e-7 || Math.abs(2 * PanelContours.distance(center,
          seg.start) - diameter) > 1e-7) {
          throw "Drill needs an exact circle";
        }
      }
      if (Math.abs(op.toolDiameter - diameter) > 1e-7 || Math.abs(CastingProfileGeometry.area(contour)
        - Math.PI * diameter * diameter / 4) > 1e-6) {
        throw "Drill tool does not match circle";
      }
    }
  }

  public static function contourSnapshot(raw:JsonValue):Array<CastingSegment>
    return readContour(raw);

  static function readContour(raw:JsonValue):Array<CastingSegment> {
    final list = raw.asList();
    if (list == null) throw "Expected panel array contour";
    if (list.length > 512) throw "Panel record count exceeded";
    final result:Array<CastingSegment> = [];
    for (item in list) {
      final seg = CastingRecordCodec.requireObject(item, "panel");
      obj(seg, ["kind", "start", "end", "center", "sweep"]);
      final curve:CastingCurveKind = switch s(seg, "kind") {
        case "line":
          CastingCurveKind.Line;
        case "arc":
          CastingCurveKind.Arc;
        default:
          throw "Unsupported panel curve kind";
      };
      final c = CastingRecordCodec.jsonField(seg, "center");
      final start = CastingRecordCodec.jsonField(seg, "start");
      final end = CastingRecordCodec.jsonField(seg, "end");
      result.push({
        kind: curve,
        start: point(start ?? JsonValue.Null),
        end: point(end ?? JsonValue.Null),
        center: c == null ? null : point(c),
        sweep: n(seg, "sweep")
      });
    }
    CastingProfileGeometry.validate(result);
    return result;
  }

  static function point(v:JsonValue):CastingPoint2 {
    final o = CastingRecordCodec.requireObject(v, "panel");
    obj(o, ["x", "y"]);
    return {x: n(o, "x"), y: n(o, "y")};
  }

  public static function identifier(v:String):Void materia.tooling.ToolingIds.validate(v);

  static function requireObj(r:JsonObject, k:String):JsonObject {
    final v = CastingRecordCodec.jsonField(r, k);
    final o = v?.asObject();
    if (o == null) throw "Expected panel object";
    return o;
  }

  static function obj(r:JsonObject, fields:Array<String>):Void {
    for (entry in r) {
      if (!fields.contains(entry.name)) throw 'Unknown panel field ${entry.name}';
    }
    for (k in fields) {
      if (!r.has(k)) throw 'Missing panel field $k';
    }
  }

  static function s(r:JsonObject, k:String):String {
    final value = r.string(k);
    if (value == null) throw 'Expected panel text $k';
    if (value.trim() == ""
      || value.byteLength() > 2048 || materia.assembly.AssemblyCodec.containsNul(value)) {
      throw "Invalid panel text";
    }
    return value;
  }

  static function numberValue(v:JsonValue, k:String):Float {
    final num = v.asNumber();
    if (num == null || !Math.isFinite(num)) throw 'Expected finite panel number $k';
    return num;
  }

  static function n(r:JsonObject, k:String):Float {
    final v = r.number(k);
    if (v == null || !Math.isFinite(v)) throw 'Expected finite panel number $k';
    return v;
  }

  static function pos(r:JsonObject, k:String):Float {
    final v = n(r, k);
    if (v <= 0) throw 'Expected positive panel number $k';
    return v;
  }

  static function nonneg(r:JsonObject, k:String):Float {
    final v = n(r, k);
    if (v < 0) throw 'Expected nonnegative panel number $k';
    return v;
  }

  static function flag(r:JsonObject, k:String):Bool {
    final v = r.bool(k);
    if (v == null) throw 'Expected panel flag $k';
    return v;
  }

  static function arr(r:JsonObject, k:String, limit:Int):Array<JsonValue> {
    final a = r.array(k);
    if (a == null) throw 'Expected panel array $k';
    if (a.length > limit) throw "Panel record count exceeded";
    return a;
  }
}
