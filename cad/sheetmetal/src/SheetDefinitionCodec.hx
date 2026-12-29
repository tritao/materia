package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;
import materia.drawing.dxf.SegmentError;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.sheetmetal.SheetDefinition;
import materia.sheetmetal.SheetDefinition.SheetAttachmentDefinition;
import materia.sheetmetal.SheetDefinition.SheetDefinitions;
import materia.sheetmetal.SheetDefinition.SheetOutlineDefinition;
import materia.sheetmetal.SheetDefinition.SheetPointDefinition;
import materia.sheetmetal.SheetDefinition.SheetSegmentDefinition;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Restore authored seams and cuts exactly; never recover sheet semantics from tessellated faces. */
class SheetDefinitionCodec {
  public static function describe(sheet:Sheet):SheetDefinition {
    final plane = sheet.placement.plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return {
      version: SheetDefinitions.VERSION,
      thickness: sheet.thickness(),
      material: SheetStockCodec.describe(sheet.material),
      placement: AssemblyFrames.fromRotationMatrix(p.x, p.y, p.z,
        [x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]),
      walls: [for (wall in sheet.walls()) {id: wall.id, outline: outline(wall.outline)}],
      bends: [for (bend in sheet.bends()) {
        id: bend.id,
        wallA: bend.wallA,
        edgeA: attachment(bend.edgeA),
        wallB: bend.wallB,
        edgeB: attachment(bend.edgeB),
        angle: bend.angle,
        radius: bend.radius,
        cuts: [for (cut in bend.cutTools()) {region: outline(cut.region), owner: cut.owner, origin: cut.origin}]
      }],
      rips: [for (rip in sheet.rips()) rip.bend]
    };
  }

  public static function restore(record:SheetDefinition):Sheet {
    SheetDefinitions.validateVersion(record);
    final sheet = Sheet(SheetStockCodec.restore(record.material, record.thickness), location(record.placement));
    for (wall in record.walls) {
      sheet.addWall(wall.id, restoreOutline(wall.outline));
    }
    for (bend in record.bends) {
      final cuts = [for (cut in bend.cuts) BendCut(restoreOutline(cut.region), cut.owner, cut.origin)];
      sheet.insertConnection(Bend(bend.id, {wall: bend.wallA, edge: restoreAttachment(bend.edgeA)},
        {wall: bend.wallB, edge: restoreAttachment(bend.edgeB)}, bend.angle, bend.radius, cuts));
    }
    for (rip in record.rips) {
      sheet.rip(rip);
    }
    sheet.evaluate(sheet.flat());
    return sheet;
  }

  static function point(value:Vec2):SheetPointDefinition return {x: value.x, y: value.y};

  static function restorePoint(value:SheetPointDefinition):Vec2 return Vec2(value.x, value.y);

  static function segment(value:Segment):SheetSegmentDefinition
    return value.isLine() ? Line(point(value.start), point(value.end))
      : Arc(point(value.arcCenter()), value.radius, value.startAngle, value.sweep);

  static function restoreSegment(value:SheetSegmentDefinition):Segment return try switch value {
    case Line(start, end): Segment.line(restorePoint(start), restorePoint(end));
    case Arc(center, radius, startAngle, sweep): Segment.arc(restorePoint(center), radius, startAngle, sweep);
  } catch (error:SegmentError) {
    final code = switch error.kind {
      case NotAnArc: "sheet.not-an-arc";
      case NonFinitePoint | ZeroLengthLine | InvalidArc | FractionOutOfRange: "sheet.invalid-outline";
    };
    throw SheetDiagnosis(code, error.message);
  }

  static function outline(value:WallOutline):SheetOutlineDefinition return {
    loops: [for (loop in value.loops()) [for (edge in loop) segment(edge)]],
    identities: value.identities(),
    origins: value.origins()
  };

  static function restoreOutline(value:SheetOutlineDefinition):WallOutline {
    if (value.loops.length == 0)
      throw SheetDiagnosis("sheet.invalid-outline", "A saved wall region needs an outer loop");
    final loops = [for (loop in value.loops) [for (edge in loop) restoreSegment(edge)]];
    return WallOutline(loops[0], loops.slice(1), value.identities, value.origins);
  }

  static function attachment(value:BendAttachment):SheetAttachmentDefinition
    return {identity: value.identity, span: segment(value.span)};

  static function restoreAttachment(value:SheetAttachmentDefinition):BendAttachment
    return BendAttachment(value.identity, restoreSegment(value.span));

  static function location(frame:AssemblyFrame):Location {
    for (value in [frame.x, frame.y, frame.z, frame.qx, frame.qy, frame.qz, frame.qw]) {
      if (!Math.isFinite(value))
        throw SheetDiagnosis("sheet.invalid-placement", "Saved sheet placement must be finite");
    }
    final norm = frame.qx * frame.qx + frame.qy * frame.qy + frame.qz * frame.qz + frame.qw * frame.qw;
    if (Math.abs(norm - 1) > 1e-8)
      throw SheetDiagnosis("sheet.invalid-placement", "Saved sheet rotation must be a unit quaternion");
    final matrix = AssemblyFrames.toRotationMatrix(frame);
    return Location(Plane(Vector(frame.x, frame.y, frame.z),
      Vector(matrix[0], matrix[1], matrix[2]), Vector(matrix[6], matrix[7], matrix[8])));
  }
}
