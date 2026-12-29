package materia.cad.sheetmetal;

import CadKit;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.modeling.Align;
import materia.cad.modeling.Axis;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Owning solids derived from the graph. Native history maps authored outline segments to extrusion faces. */
class SheetSolid {
  public static function build(sheet:Sheet, state:SheetState):Shape {
    final evaluation = sheet.evaluate(state);
    final pieces:Array<Shape> = [];
    final radialCuts:Array<Shape> = [];
    var result:Null<Shape> = null;
    try {
      for (wall in sheet.walls()) {
        final local = wallSolid(wall, sheet.thickness());
        defer local.close();
        pieces.push(evaluation.wall(wall.id).apply(local));
      }
      for (bend in sheet.bends()) {
        final zone = evaluation.bend(bend.id);
        final collapsed = bend.hasCuts() && zone.angle != 0 && zone.curvedInnerRadius() == 0;
        final local = bendSolid(bend, zone, collapsed);
        {
          defer local.close();
          pieces.push(zone.frame.apply(local));
        }
        if (collapsed) {
          for (region in BendRadialCuts.regions(bend, zone.allowance)) {
            final cutter = bendRegionSolid(bend, zone, region, true);
            defer cutter.close();
            radialCuts.push(zone.frame.apply(cutter));
          }
        }
      }
      var current:Shape = pieces[0].cloneShape();
      result = current;
      for (i in 1...pieces.length) {
        final combined = current.fuse(pieces[i]);
        current.close();
        current = combined;
        result = current;
      }
      // Axis contact is interior only after the hem and walls are united. Cut sectors
      // derive from graph material; no feature edits or reuses a predecessor solid.
      for (cutter in radialCuts) {
        final trimmed = current.cut(cutter);
        current.close();
        current = trimmed;
        result = current;
      }
      if (CadKit.shapeValidChecked(current.borrowHandle()) == 0) {
        throw SheetDiagnosis("sheet.invalid-solid",
          "Fusing the evaluated wall and bend solids produced an invalid shape");
      }
      for (piece in pieces) piece.close();
      for (cutter in radialCuts) cutter.close();
      return current;
    } catch (error:Exception) {
      result?.close();
      for (piece in pieces) piece.close();
      for (cutter in radialCuts) cutter.close();
      throw error;
    }
  }

  /** One exact face; named input edges carry authored loop/segment identity through the native operation. */
  static function profile(wall:Wall, sources:Map<String, String>):Sketch {
    return regionProfile(wall.outline, "wall:" + wall.id + ":edge:", sources);
  }
  static function regionProfile(outline:WallOutline, prefix:String, sources:Map<String, String>):Sketch {
    return Scope.run((scope:Scope) -> {
      final wires:Array<Curve> = [];
      final loops = outline.loops();
      for (i in 0...loops.length) {
        final curves:Array<Curve> = [];
        for (j in 0...loops[i].length) {
          final segment = loops[i][j];
          var curve:Curve;
          if (segment.isLine()) curve = Curve.line(vector(segment.start), vector(segment.end));
          else if (Math.abs(segment.sweep) >= 2 * Math.PI - 1e-12) {
            final center = segment.arcCenter();
            curve = Curve.circle(segment.radius, Plane(vector(center), Vector.X(), Vector.Z()));
          } else {
            curve = Curve.arc(vector(segment.start), vector(segment.point(0.5)), vector(segment.end));
          }
          final id = prefix + outline.identity(i, j);
          final named = scope.own(Curve.named(curve, id));
          sources.set(named.shape.elementName(CadKit.ShapeKind.Edge, 0), id);
          curves.push(named);
        }
        wires.push(scope.own(Curve.wire(curves)));
      }
      return scope.own(Sketch.face(wires[0], wires.slice(1), Plane.XY()));
    });
  }
  static function vector(point:Vec2):Vector {
    return Vector(point.x, point.y, 0);
  }

  /** Own one exact wall-region extrusion, including holes, without evaluating the whole sheet. */
  public static function wallSolid(wall:Wall, thickness:Float):Shape {
    if (wall == null || !Math.isFinite(thickness) || thickness <= 0) {
      throw SheetDiagnosis("sheet.invalid-thickness",
        "Wall extrusion needs a region and positive thickness");
    }
    final sources:Map<String, String> = Map();
    final sketch = profile(wall, sources);
    var part:Null<Part> = null;
    try {
      part = sketch.extrude(-thickness);
      final raw = part.shape;
      final ids = [for (_ in 0...raw.subshapeCount(CadKit.ShapeKind.Face)) ""];
      for (i in 0...ids.length) {
        final face = raw.subshape(CadKit.ShapeKind.Face, i);
        defer face.close();
        if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
          final normal = Vector.fromNative(face.faceNormal());
          final center = Vector.fromNative(face.center());
          if (Math.abs(normal.z) > 1 - 1e-9) {
            if (Math.abs(center.z) < 1e-7) ids[i] = "wall:" + wall.id + ":a";
            else if (Math.abs(center.z + thickness) < 1e-7) ids[i] = "wall:" + wall.id + ":b";
          }
        }
      }
      final op = part.operation;
      if (op == null) {
        throw SheetDiagnosis("sheet.solid-history",
          "Wall extrusion did not produce operation history",
          ["wall:" + wall.id]);
      }
      for (i in 0...op.historyCount(CadKit.HistoryRelation.Generated)) {
        final source = op.historySourceAt(CadKit.HistoryRelation.Generated, i);
        defer source.close();
        final target = op.historyTargetAt(CadKit.HistoryRelation.Generated, i);
        defer target.close();
        if (source.kind() == CadKit.ShapeKind.Edge && target.kind() == CadKit.ShapeKind.Face) {
          final id = sourceId(source, sketch.shape, sources);
          if (id != null) assignTarget(raw, target, ids, id);
        }
      }
      final result = seeded(raw, ids, "wall:" + wall.id);
      sketch.close();
      part.close();
      return result;
    } catch (error:Exception) {
      sketch.close();
      part?.close();
      throw error;
    }
  }
  /** History accessors return bare topology; match it to the still-owned named input by IsSame. */
  static function sourceId(source:Shape, profile:Shape, sources:Map<String, String>):Null<String> {
    for (i in 0...profile.subshapeCount(CadKit.ShapeKind.Edge)) {
      final candidate = profile.subshape(CadKit.ShapeKind.Edge, i);
      try {
        final matches = candidate.sameAs(source);
        final id = matches ? sources.get(candidate.elementName(CadKit.ShapeKind.Edge, 0)) : null;
        candidate.close();
        if (matches) return id;
      } catch (error:Exception) {
        candidate.close();
        throw error;
      }
    }
    return null;
  }
  static function assignTarget(raw:Shape, target:Shape, ids:Array<String>, id:String):Void {
    for (i in 0...ids.length) {
      final candidate = raw.subshape(CadKit.ShapeKind.Face, i);
      var matches:Bool;
      {
        defer candidate.close();
        matches = candidate.sameAs(target);
      }
      if (matches) {
        if (ids[i] != "" && ids[i] != id) {
          throw SheetDiagnosis("sheet.solid-naming",
            "Two authored segments generated the same face",
            [ids[i], id]);
        }
        ids[i] = id;
        return;
      }
    }
    throw SheetDiagnosis("sheet.solid-naming", "A generated face is missing from the extrusion", [id]);
  }

  static function bendSolid(bend:Bend, zone:BendZone, fullStrip:Bool = false):Shape {
    if (bend.hasCuts() && !fullStrip) return trimmedBendSolid(bend, zone);
    if (zone.allowance <= 0) {
      throw SheetDiagnosis("sheet.zero-bend-allowance",
        "The rule gives zero neutral length for a nonzero bend",
        ["bend:" + bend.id]);
    }
    var sketch:Sketch;
    if (zone.angle == 0) sketch = Sketch.rectangle(zone.allowance, zone.width, Plane.XY(), Align.Min, Align.Min);
    else sketch = Sketch.polygon([
      Vector(0, -zone.thickness),
      Vector(zone.width, -zone.thickness),
      Vector(zone.width, 0),
      Vector(0, 0)
    ],
      Plane.YZ());
    var part:Null<Part> = null;
    try {
      if (zone.angle == 0) {
        part = sketch.extrude(-zone.thickness);
      }
      else {
        final axis = zone.frame.plane.toLocal(zone.axis());
        part = sketch.revolve(Axis(axis, Vector.Y()), -zone.angle);
      }
      sketch.close();
      final raw = part.shape;
      final ids:Array<String> = [];
      for (i in 0...raw.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = raw.subshape(CadKit.ShapeKind.Face, i);
        defer face.close();
        final role = bendRole(face, bend, zone);
        ids.push("bend:" + bend.id + ":" + role);
      }
      final result = seeded(raw, ids, "bend:" + bend.id);
      part.close();
      return result;
    } catch (error:Exception) {
      sketch.close();
      part?.close();
      throw error;
    }
  }
  /** Each disconnected strip patch remains connected to its neighbouring wall material. */
  static function trimmedBendSolid(bend:Bend, zone:BendZone):Shape {
    final regions = bend.materialRegions(zone.allowance);
    final pieces:Array<Shape> = [];
    var result:Null<Shape> = null;
    try {
      for (region in regions) pieces.push(bendRegionSolid(bend, zone, region, regions.length > 1));
      var current:Shape = pieces[0].cloneShape();
      result = current;
      for (i in 1...pieces.length) {
        final combined = current.fuse(pieces[i]);
        current.close();
        current = combined;
        result = current;
      }
      for (piece in pieces) piece.close();
      return current;
    } catch (error:Exception) {
      result?.close();
      for (piece in pieces) piece.close();
      throw error;
    }
  }
  static function bendRegionSolid(bend:Bend, zone:BendZone, region:WallOutline, multiple:Bool):Shape {
    final prefix = "bend:" + bend.id;
    final sources:Map<String, String> = Map();
    final sketch = regionProfile(region, prefix + ":edge:", sources);
    var operation:Null<Operation> = null;
    var raw:Null<Shape> = null;
    try {
      if (zone.angle == 0) {
        operation = Operation(CadKit.shapeExtrudeOperationChecked(sketch.shape.borrowHandle(),
          Vector(0, 0, -zone.thickness).native()));
      }
      else {
        try {
          operation = Operation(CadKit.sheetBendRegionOperationChecked(sketch.shape.borrowHandle(),
            zone.thickness,
            zone.angle,
            zone.allowance,
            zone.curvedInnerRadius()));
        } catch (error:Exception) {
          throw SheetDiagnosis("sheet.bend-cut-solid", "Mapped bend region failed: " + '$error', [prefix]);
        }
      }
      raw = operation.resultShape();
      final ids = [for (_ in 0...raw.subshapeCount(CadKit.ShapeKind.Face)) ""];
      var suffix = "";
      if (multiple) {
        final identities = region.identities()[0];
        std.Comparison.sort(identities);
        suffix = ":patch:" + identities[0];
      }
      for (i in 0...ids.length) {
        final face = raw.subshape(CadKit.ShapeKind.Face, i);
        defer face.close();
        var role:Null<String> = null;
        if (zone.angle == 0 && face.surfaceKind() == CadKit.SurfaceKind.Plane) {
          final normal = Vector.fromNative(face.faceNormal());
          final center = Vector.fromNative(face.center());
          if (Math.abs(normal.z) > 1 - 1e-9) {
            if (Math.abs(center.z) < 1e-7) role = bend.angle > 0 ? "inner" : "outer";
            else if (Math.abs(center.z + zone.thickness) < 1e-7) role = bend.angle > 0 ? "outer" : "inner";
          }
        } else if (zone.angle != 0 && face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
          final radius = face.faceAxis().get_radius();
          final inner = zone.curvedInnerRadius();
          if (Math.abs(radius - inner) < 1e-7) role = "inner";
          else if (Math.abs(radius - inner - zone.thickness) < 1e-7) role = "outer";
        }
        if (role != null) ids[i] = prefix + ":" + role + suffix;
      }
      for (i in 0...operation.historyCount(CadKit.HistoryRelation.Generated)) {
        final source = operation.historySourceAt(CadKit.HistoryRelation.Generated, i);
        defer source.close();
        final target = operation.historyTargetAt(CadKit.HistoryRelation.Generated, i);
        defer target.close();
        if (source.kind() == CadKit.ShapeKind.Edge && target.kind() == CadKit.ShapeKind.Face) {
          final identity = sourceId(source, sketch.shape, sources);
          if (identity == null) {
            throw SheetDiagnosis("sheet.solid-naming",
              "Mapped bend boundary lost its authored identity",
              [prefix]);
          }
          assignTarget(raw, target, ids, identity);
        }
      }
      final named = seeded(raw, ids, prefix);
      raw.close();
      operation.close();
      sketch.close();
      return named;
    } catch (error:Exception) {
      raw?.close();
      operation?.close();
      sketch.close();
      throw error;
    }
  }
  static function bendRole(face:Shape, bend:Bend, zone:BendZone):String {
    if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder && zone.angle != 0) {
      final radius = face.faceAxis().get_radius();
      final inner = zone.curvedInnerRadius();
      if (Math.abs(radius - inner) < 1e-7) return "inner";
      if (Math.abs(radius - inner - zone.thickness) < 1e-7) return "outer";
    } else if (face.surfaceKind() == CadKit.SurfaceKind.Plane) {
      final center = Vector.fromNative(face.center());
      if (Math.abs(center.y) < 1e-7) return "end:0";
      if (Math.abs(center.y - zone.width) < 1e-7) return "end:1";
      if (zone.angle == 0) {
        if (Math.abs(center.z) < 1e-7) return bend.angle > 0 ? "inner" : "outer";
        if (Math.abs(center.z + zone.thickness) < 1e-7) return bend.angle > 0 ? "outer" : "inner";
      }
      final start = Vector(0, zone.width / 2, -zone.thickness / 2);
      final end = zone.frame.plane.toLocal(zone.point(1, zone.width / 2, zone.thickness / 2));
      if (center.subtract(start).length() < 1e-7) return "join:a";
      if (center.subtract(end).length() < 1e-7) return "join:b";
    }
    throw SheetDiagnosis("sheet.solid-naming",
      "Bend face does not match an analytic strip surface",
      ["bend:" + bend.id]);
  }
  static function seeded(raw:Shape, ids:Array<String>, prefix:String):Shape {
    for (id in ids) {
      if (id == "") {
        throw SheetDiagnosis("sheet.solid-naming",
          "Native history left a face unnamed",
          [prefix]);
      }
    }
    final faces = raw.withElementNames(CadKit.ShapeKind.Face, ids);
    defer faces.close();
    final result = faces.withElementNames(CadKit.ShapeKind.Solid, [prefix + ":solid"]);
    return result;
  }
}
