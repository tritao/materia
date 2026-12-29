package materia.bim.ifc;

import materia.bim.IfcExporter;
import materia.bim.core.Building;
import materia.bim.geometry.LiveModel;
import materia.framing.GeneralRoofFraming;
import materia.framing.ResolvedFraming;
import materia.framing.geometry.SolidInterference;

/**
 * IFC projection of the native architectural wall model and its catalog parts. It gathers machined solids as parts of
 * their hosts; `materia.bim.IfcExporter` writes every entity, property set, material and spatial relation.
 */
class BuildingIfc {
  /** Whether the building has steel framing or structural connections, which take most of the time of an export. */
  public static function hasFraming(building:Building):Bool
    return ResolvedFraming.connected(building) || building.roofs.exists(r -> GeneralRoofFraming.shouldAutoResolve(r));

  /**
   * The building as IFC4 text. `timestamp` is the export time as `YYYY-MM-DDTHH:MM:SS`; without it the text has the
   * start of 1970, so equal buildings give equal text. Without `withFraming` a framed element keeps its plain body, and the
   * members, boards, fixings and suspended ceilings of the steel structure are left out.
   */
  public static function encode(live:LiveModel, ?resolved:ResolvedFraming, ?timestamp:String,
      withFraming:Bool = true):String {
    final ctx = BuildingIfcContext(live.building);
    defer ctx.release();
    resolved?.requireSnapshot(ctx.building);
    BuildingIfcCourses.encodeRoomCourses(ctx);
    BuildingIfcCourses.encodeSlopedDecks(ctx);
    if (!withFraming) {
      return IfcExporter.encodeBuilding(ctx.building, live.ifcExportOptions(timestamp, ctx.parts));
    }
    final framing = resolved ?? ResolvedFraming(ctx.building);
    for (unit in framing.cassettes) BuildingIfcRoofs.encodeCassette(ctx, framing, unit);
    for (general in framing.generalRoofs) BuildingIfcRoofs.encodeGeneralRoof(ctx, general);
    for (steel in framing.purlins) BuildingIfcRoofs.encodePurlins(ctx, steel);
    ctx.release();
    final bases = SolidInterference();
    defer bases.close();
    for (floor in framing.floors) BuildingIfcFloors.encodeFloor(ctx, framing, floor, bases);
    for (run in framing.walls) BuildingIfcWalls.encodeWall(ctx, run, bases);
    BuildingIfcConcrete.encodeBaseAnchors(ctx, framing, bases);
    BuildingIfcConcrete.encodeConcreteJoints(ctx, framing, bases);
    return IfcExporter.encodeBuilding(ctx.building, live.ifcExportOptions(timestamp, ctx.parts, ctx.ceilings));
  }
}
