package materia.cam;

import CadKit;
import materia.cad.Edge;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PartHxonExtension;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sheetmetal.SheetTolerance;
import materia.drawing.dxf.Segment;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPolygon;
import materia.sheet.SheetPolygon.SheetPoint;
import materia.material.MaterialLibrary;
import materia.spatial.LengthUnit;
import std.Result;

/** A part's flat blank as a nesting requirement; its `shape` (mm) starts at the origin. */
struct CamBlank {
  public final requirement:SheetPartRequirement;
  public final warnings:Array<String>;
}

typedef CamBlankOrder = {
  final id:String;
  final quantity:Int;
  /** A body of a multi-body plate; sheet-metal parts have none. */
  final ?body:String;
  final ?extensions:Array<PartHxonExtension>;
}

/**
 * Derives the blank to cut from a `.part.hxon`. A sheet-metal part gives its developed flat pattern. A plate modelled
 * flat in XY gives the outline of its underside and the openings that go through it.
 */
class CamNestBlank {
  static inline final CHORD_TOLERANCE_MM:Float = 0.1;

  public static function of(source:String, order:CamBlankOrder):Result<CamBlank, String> {
    try {
      final document = try DocumentHxon.parse(source, extensions: order.extensions)
        .mapErr(error -> 'Invalid part: $error');
      defer document.close();
      final flat = SheetHxon.flatPattern(document);
      if (flat == null) return plate(document, order);
      if (order.body != null) return Err("A sheet-metal part is nested as a whole: leave body out");
      return sheet(flat, order);
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function sheet(flat:FlatPattern, order:CamBlankOrder):Result<CamBlank, String> {
    final regions = flat.regions();
    if (regions.length != 1) return Err('The flat pattern has ${regions.length} separate outlines');
    final exact = SheetTolerance(0, 0);
    final base = SheetBlank.requirement(flat, {
      id: order.id,
      revision: 1,
      partId: order.id,
      partRevision: 1,
      quantity: order.quantity,
      thicknessTolerance: exact,
      widthTolerance: exact,
      heightTolerance: exact
    });
    final requirement = withRequirement(base, materialId: try materialId(base.materialId));
    return Ok(shaped(requirement, [for (loop in regions[0].loops()) sampled(loop)], []));
  }

  /** The library ID that stock of `material` is matched by. */
  static function materialId(material:String):Result<String, String> {
    final found = MaterialLibrary.resolve(material);
    return found == null ? Err('Unknown material "$material"') : Ok(found.id);
  }

  static function sampled(loop:Array<Segment>):Array<SheetPoint> {
    final points:Array<SheetPoint> = [];
    for (segment in loop) {
      var steps = 1;
      if (!segment.isLine()) {
        final angle = 2 * Math.acos(Math.max(-1.0, 1 - CHORD_TOLERANCE_MM / segment.radius));
        steps = Math.max(2, Math.ceil(Math.abs(segment.sweep) / angle)).toInt();
      }
      for (step in 0...steps) {
        final point = segment.point(step / steps);
        points.push(SheetPolygon.point(point.x, point.y));
      }
    }
    return points;
  }

  static function plate(document:DocumentHxon, order:CamBlankOrder):Result<CamBlank, String> {
    var shape:Null<Shape> = null;
    final bodyName = order.body;
    if (bodyName == null) {
      shape = document.result();
    } else {
      final body = document.bodies.find(item -> item.name == bodyName);
      if (body == null) return Err('The part has no body "$bodyName"');
      shape = body.output.currentShape();
    }
    if (shape == null) return Err("The part has no solid");
    final unit = document.part.length_unit;
    final mmPerUnit = LengthUnit.metresPerUnit(unit) * 1000.0;
    final box = shape.bounds();
    final bottom = box.get_min().get_z();
    final top = box.get_max().get_z();
    final under = facesAt(shape, unit, bottom, -1.0);
    if (under.length != 1) return Err('A plate needs one flat underside, but this solid has ${under.length}');
    final openings = [for (face in facesAt(shape, unit, top, 1.0)) for (i in 1...face.length) face[i]];
    final loops = [under[0][0]];
    final warnings:Array<String> = [];
    for (i in 1...under[0].length) {
      final hole = under[0][i];
      if (openings.exists(opening -> surrounds(opening, hole))) loops.push(hole);
      else warnings.push("An opening in the underside does not go through and is not cut");
    }
    final material = document.part.material;
    if (material == null) return Err('A plate needs a material: set "material" on the part');
    final thickness = (top - bottom) * mmPerUnit;
    final requirement:SheetPartRequirement = {
      id: order.id,
      revision: 1,
      partId: order.id,
      partRevision: 1,
      quantity: order.quantity,
      materialId: try materialId(material),
      lengthUnit: "mm",
      thickness: thickness,
      thicknessToleranceMinus: 0,
      thicknessTolerancePlus: 0,
      blankWidth: 0,
      blankHeight: 0,
      widthToleranceMinus: 0,
      widthTolerancePlus: 0,
      heightToleranceMinus: 0,
      heightTolerancePlus: 0,
      allowedRotations: [0, 90],
      directionConstraint: "free"
    };
    return Ok(shaped(requirement, loops, warnings));
  }

  /** The boundaries (mm, outer first) of each flat face at height `z` whose normal points along `direction` Z. */
  static function facesAt(shape:Shape, unit:String, z:Float, direction:Float):Array<Array<Array<SheetPoint>>> {
    final result:Array<Array<Array<SheetPoint>>> = [];
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane
        || Vector.fromNative(face.faceNormal()).normalized().z * direction < 1.0 - 1e-6
        || Math.abs(face.center().get_z() - z) > 1e-6) {
        continue;
      }
      final contours:Array<CamContour> = [];
      for (wireIndex in 0...face.subshapeCount(CadKit.ShapeKind.Wire)) {
        final wire = face.subshape(CadKit.ShapeKind.Wire, wireIndex);
        final edges = [for (i in 0...wire.subshapeCount(CadKit.ShapeKind.Edge))
          Edge(wire.subshape(CadKit.ShapeKind.Edge, i))];
        defer {
          for (edge in edges) edge.close();
          wire.close();
        }
        contours.push(CamContour.fromEdges(edges, unit, LengthUnit.mmToMetres(CHORD_TOLERANCE_MM)));
      }
      contours.sort((a, b) -> std.Comparison.compare(Math.abs(b.signedArea), Math.abs(a.signedArea)));
      result.push([for (contour in contours) [for (v in contour.vertices)
        SheetPolygon.point(v.x * 1000.0, v.y * 1000.0)]]);
    }
    return result;
  }

  /** Whether the centre of `hole` lies within the box of `opening`. */
  static function surrounds(opening:Array<SheetPoint>, hole:Array<SheetPoint>):Bool {
    final outer = SheetPolygon.bounds([opening]);
    final inner = SheetPolygon.bounds([hole]);
    final x = (inner.minX + inner.maxX) / 2;
    final y = (inner.minY + inner.maxY) / 2;
    return x >= outer.minX && x <= outer.maxX && y >= outer.minY && y <= outer.maxY;
  }

  /** Returns a copy of `base` with any supplied fields replaced (avoiding in-place typedef mutation). */
  public static function withRequirement(base:SheetPartRequirement, ?materialId:String, ?thickness:Float,
      ?blankWidth:Float, ?blankHeight:Float, ?shape:Array<Array<SheetPoint>>):SheetPartRequirement {
    return {
      id: base.id,
      revision: base.revision,
      partId: base.partId,
      partRevision: base.partRevision,
      quantity: base.quantity,
      materialId: materialId ?? base.materialId,
      lengthUnit: base.lengthUnit,
      thickness: thickness ?? base.thickness,
      thicknessToleranceMinus: base.thicknessToleranceMinus,
      thicknessTolerancePlus: base.thicknessTolerancePlus,
      blankWidth: blankWidth ?? base.blankWidth,
      blankHeight: blankHeight ?? base.blankHeight,
      widthToleranceMinus: base.widthToleranceMinus,
      widthTolerancePlus: base.widthTolerancePlus,
      heightToleranceMinus: base.heightToleranceMinus,
      heightTolerancePlus: base.heightTolerancePlus,
      allowedRotations: base.allowedRotations,
      directionConstraint: base.directionConstraint,
      shape: shape ?? base.shape,
      allowedAngles: base.allowedAngles
    };
  }

  /** `requirement` with `loops` moved to the origin as its outline and blank size. */
  static function shaped(requirement:SheetPartRequirement, loops:Array<Array<SheetPoint>>,
      warnings:Array<String>):CamBlank {
    final box = SheetPolygon.bounds(loops);
    final updated = withRequirement(requirement,
      blankWidth: SheetPolygon.snap(box.maxX - box.minX),
      blankHeight: SheetPolygon.snap(box.maxY - box.minY),
      shape: [for (loop in loops)
      [for (p in loop) SheetPolygon.point(p.x - box.minX, p.y - box.minY)]]);
    return CamBlank(updated, warnings);
  }
}
