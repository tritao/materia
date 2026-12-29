package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingBounds;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;
import materia.tooling.casting.CastingToolingInput.CastingToolingInsert;

typedef InsertDrawingReview = {
  var drawing:Drawing2D;
  var validation:materia.tooling.ToolingValidation;
}

/** Nominal orthographic body views and source hole-entry projections, not CAM
 * contours. The hole schedule retains entry frames, depth, thread and route.
 * CadKit's existing exporters render the same Drawing2D in both formats.
 */
class InsertDrawing {
  public static function review(insert:CastingToolingInsert):InsertDrawingReview {
    final entities:Array<DrawingEntity> = [];
    final dimensions = switch insert.body {
      case Primitive(solid):
        switch solid {
          case Box(w, d, h):
            {width: w, depth: d, height: h, round: false};
          case Cylinder(d, h):
            {width: d, depth: d, height: h, round: true};
        };
      case CrimpedSocket(_, _):
        throw "Catalogue retention-body drawings use the supplier document: " + insert.id;
    };
    final views = [
      {axis: 2, x: 0.0, y: 0.0, name: "XY entry projection"},
      {axis: 1, x: dimensions.width + 20, y: 0.0, name: "XZ entry projection"},
      {axis: 0, x: 2 * dimensions.width + dimensions.depth + 40, y: 0.0, name: "YZ entry projection"}
    ];
    function line(layer:DrawingLayer, x1:Float, y1:Float, x2:Float, y2:Float):Void entities.push(Curve(layer,
      Segment.line(Vec2(x1, y1), Vec2(x2, y2))));
    function circle(layer:DrawingLayer, x:Float, y:Float, radius:Float):Void {
      entities.push(Curve(layer, Segment.arc(Vec2(x, y), radius, 0, Math.PI)));
      entities.push(Curve(layer, Segment.arc(Vec2(x, y), radius, Math.PI, Math.PI)));
    }
    for (view in views) {
      final width = view.axis == 0 ? dimensions.depth : dimensions.width;
      final height = view.axis == 2 ? dimensions.depth : dimensions.height;
      final x = view.x - width / 2;
      final y = view.axis == 2 ? -height / 2 : 0.0;
      if (dimensions.round && view.axis == 2) {
        circle(Outline, view.x, view.y, width / 2);
      }
      else {
        line(Outline, x, y, x + width, y);
        line(Outline, x + width, y, x + width, y + height);
        line(Outline, x + width, y + height, x, y + height);
        line(Outline, x, y + height, x, y);
      }
      entities.push(Label(Text, Vec2(x, y - 6), 2.5, view.name + " / " + width + " x " + height + " mm"));
    }
    var row = 0;
    final ymax = Math.max(dimensions.depth / 2, dimensions.height) + 10;
    function note(text:String):Void entities.push(Label(Text,
      Vec2(-dimensions.width / 2, ymax + 5 * row++),
      2.5,
      text));
    note(insert.id + " / " + insert.material.grade + " / nominal raw insert / mm / review drawing");
    note(dimensions.round ? "Datums: cylinder axis at XY=0; back face Z=0."
      : "Datums: left edge X=-W/2, end Y=-D/2, back Z=0. Entry offsets below are from these datums.");
    note("Raw views exclude post-cast or undecided holes; the schedule includes the complete service hole pattern.");
    final precastHoles = materia.casting.InsertStages.holes({
      body: insert.body,
      holes: insert.holes,
      origin: insert.origin,
      anchorage: insert.anchorage,
      interfaces: insert.interfaces
    },
      materia.casting.InsertStages.InsertStage.BeforeCasting);
    final unsupported:Array<String> = [];
    final manufacturing = switch insert.origin {
      case Fabricated(plan):
        plan;
      case Catalogue(_):
        throw "Catalogue drawing is not a made-insert drawing";
    };
    for (hole in insert.holes) {
      final physical = precastHoles.filter(candidate -> candidate.id == hole.id);
      if (physical.length == 1) {
        final cut = physical[0];
        note(cut.id + " PRE-CAST machining entry XYZ=" + cut.frame.x + ","
          + cut.frame.y + "," + cut.frame.z + " / drill depth=" + cut.depth + " / thread endpoint=" + cut.threadDepth);
        if (cut.counterbore
          != null) {
          note(cut.id + " PRE-CAST counterbore D" + cut.counterbore.diameter + " x " + cut.counterbore.depth);
        }
        if (cut.relief
          != null) {
          note(cut.id + " PRE-CAST relief D" + cut.relief.diameter + " from depth=" + cut.relief.start);
        }
        final normal = F.transformVector(cut.frame, 0, 0, 1);
        final axis = CastingBounds.axis(normal);
        final diameter = cut.thread?.majorDiameter ?? cut.diameter;
        if (axis == null) unsupported.push(cut.id);
        else for (view in views) {
          if (view.axis == axis) {
            final x = view.x + (axis == 0 ? cut.frame.y : cut.frame.x);
            final y = axis == 2 ? cut.frame.y : cut.frame.z;
            circle(Process("HOLE_ENTRY"), x, y, diameter / 2);
            if (cut.thread != null) circle(Process("TAP_DRILL"), x, y, cut.diameter / 2);
            if (cut.counterbore != null) circle(Process("COUNTERBORE"), x, y, cut.counterbore.diameter / 2);
          }
        }
      }
      final normal = F.transformVector(hole.frame, 0, 0, 1);
      final routes = manufacturing.holeRoutes.filter(choice -> choice.holeId == hole.id);
      final datumX = dimensions.round ? hole.frame.x : hole.frame.x + dimensions.width / 2;
      final datumY = dimensions.round ? hole.frame.y : hole.frame.y + dimensions.depth / 2;
      note(hole.id + " datum offsets XYZ=" + datumX + "," + datumY + "," + hole.frame.z
        + " axis=" + normal.x + "," + normal.y + "," + normal.z + " / " + (hole.thread?.designation
        ?? "D" + hole.diameter) + " / depth=" + hole.depth + " / " + hole.extent + " / route=" + (routes.length
        == 0 ? "undecided" : (routes[0].route:String)));
      for (requirement in manufacturing.mountingRequirements) {
        if (requirement.holeId
          == hole.id) {
          note(hole.id + " derived from " + requirement.componentPath + "/" + requirement.connectorId);
        }
      }
      if (hole.thread != null) {
        note(hole.id + " tap drill="
          + hole.tapDrill + " / full-thread endpoint=" + hole.threadDepth + " / policy=" + hole.limits.policyId);
      }
      if (hole.counterbore
        != null) {
        note(hole.id + " counterbore D" + hole.counterbore.diameter + " x " + hole.counterbore.depth);
      }
      if (hole.relief
        != null) {
        note(hole.id + " bore relief D" + hole.relief.diameter + " from depth=" + hole.relief.start);
      }
    }
    for (requirement in insert.interfaces) {
      final frame = materia.casting.InterfaceRequirement.InterfaceRequirements.geometryFrame(requirement.geometry);
      note(requirement.id + " finished reference XYZ="
        + frame.x + "," + frame.y + "," + frame.z + " / " + requirement.route + " / stock or layer="
        + requirement.allowanceMm + " / finishing error allocation=" + (switch requirement.finishingProcessErrorMm {
          case Known(value):
            '$value';
          case Unresolved(_):
            "pending";
        }) + " / foundation datum=" + requirement.datumReference);
    }
    if (unsupported.length > 0) note("Oblique entry projections not rendered: " + unsupported.join(", "));
    return {
      drawing: Drawing2D(entities),
      validation: {
        rule: "fabrication.insert.drawing." + insert.id,
        affectedIds: [insert.id],
        status: unsupported.length > 0 ? materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported
          : materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending,
        severity: materia.tooling.ToolingDiagnostic.ToolingSeverity.Warning,
        message: unsupported.length > 0
          ? "Oblique hole entry views require exact ellipse projection: " + unsupported.join(", ")
          : "Review and release the nominal insert drawing, datum dimensions and inspection limits before making the insert.",
        evidence: []
      }
    };
  }
}
