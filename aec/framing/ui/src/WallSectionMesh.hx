package materia.framing.ui;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.cad.modeling.Location;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.scene.CadSceneGeometry;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.geometry.MachinedProfile;
import materia.scene.GeometryData;

class WallSectionMesh {
  public static function panel(piece:materia.framing.WallSheathing.SheathingPiece, vertical:Bool):GeometryData {
    final half = piece.component.depth / 2;
    final stock = Part.prism([for (p in piece.outline()) Vector(p[0], p[1])], -half, half);
    defer stock.close();
    final plane = Plane(Vector(), vertical ? Vector.Y() : Vector.X(),
      vertical ? Vector.X() : Vector(0, -1, 0));
    final placed = stock.placed(plane.location());
    defer placed.close();
    final shape = placed.shape;
    return CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape);
  }

  public static function machined(entry:MemberSchedule, verticalWall:Bool, turned:Bool = false):GeometryData {
    final part = MachinedProfile.forMember(entry);
    defer part.close();
    final local = MachinedProfile.placementFor(entry.member, verticalWall);
    final plane = turned ? materia.framing.geometry.HorizontalPlacement.axes(local) : local;
    final placed = part.placed(plane.location());
    defer placed.close();
    final shape = placed.shape;
    return CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape);
  }

  /** Tessellate the nominal lipped channel, centred on the component bounds. */
  public static function build(item:WallComponent, section:WallSection, verticalWall:Bool):GeometryData {
    final flange = section.horizontal ? item.height : item.width;
    final length = section.horizontal ? item.width : item.height;
    final polygon = [for (point in section.outline(flange, item.depth)) Vector(point[0], point[1])];
    final prism = Part.prism(polygon, -length / 2, length / 2);
    defer prism.close();
    final along = verticalWall ? Vector(0, 1, 0) : Vector(1, 0, 0);
    final up = Vector(0, 0, 1);
    final placed = prism.placed(Location(Plane(Vector(), section.horizontal ? up : along,
      section.horizontal ? along : up)));
    defer placed.close();
    final shape = placed.shape;
    final mesh = shape.tessellate(0.5, 0.75);
    return CadSceneGeometry.fromMesh(mesh, shape);
  }
}
