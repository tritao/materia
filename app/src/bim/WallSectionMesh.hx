package app.bim;

import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.scene.CadSceneGeometry;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.geometry.MachinedProfile;
import nativekit.scene.GeometryData;

class WallSectionMesh {
  public static function panel(piece:framingkit.WallSheathing.SheathingPiece, vertical:Bool):GeometryData {
    final half = piece.component.depth / 2;
    final stock = Part.prism([for (p in piece.outline()) new Vector(p[0], p[1])], -half, half);
    defer stock.close();
    final plane = new Plane(new Vector(), vertical ? Vector.Y() : Vector.X(),
      vertical ? Vector.X() : new Vector(0, -1, 0));
    final placed = stock.placed(plane.location());
    defer placed.close();
    final shape = placed.shape;
    return CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape);
  }

  public static function machined(entry:MemberSchedule, verticalWall:Bool, turned:Bool = false):GeometryData {
    final part = MachinedProfile.forMember(entry);
    defer part.close();
    final local = MachinedProfile.placementFor(entry.member, verticalWall);
    final plane = turned ? framingkit.geometry.HorizontalPlacement.axes(local) : local;
    final placed = part.placed(plane.location());
    defer placed.close();
    final shape = placed.shape;
    return CadSceneGeometry.fromMesh(shape.tessellate(0.5, 0.75), shape);
  }

  /** Tessellate the nominal lipped channel, centred on the component bounds. */
  public static function build(item:WallComponent, section:WallSection, verticalWall:Bool):GeometryData {
    final flange = section.horizontal ? item.height : item.width;
    final length = section.horizontal ? item.width : item.height;
    final polygon = [for (point in section.outline(flange, item.depth)) new Vector(point[0], point[1])];
    final prism = Part.prism(polygon, -length / 2, length / 2);
    defer prism.close();
    final along = verticalWall ? new Vector(0, 1, 0) : new Vector(1, 0, 0);
    final up = new Vector(0, 0, 1);
    final placed = prism.placed(new Location(new Plane(new Vector(), section.horizontal ? up : along,
      section.horizontal ? along : up)));
    defer placed.close();
    final shape = placed.shape;
    final mesh = shape.tessellate(0.5, 0.75);
    return CadSceneGeometry.fromMesh(mesh, shape);
  }
}
