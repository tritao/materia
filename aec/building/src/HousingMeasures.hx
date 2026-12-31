package materia.building;

import materia.bim.core.Building;
import materia.building.BuildingSteel.BuildingRoofPanels;
import materia.supply.SupplyAccounting.QuantityBasis;

/** Snapshot of a building's geometry, framing, enclosure, fitout, and service takeoffs. No live plan references. */
class HousingMeasures {
  public var panels:Null<BuildingRoofPanels> = null;
  final values:Map<String, Float> = [];
  public final keys:Array<String> = [];
  public function get(key:String):Float return values.get(key) ?? 0.0;

  /** Measurement basis of one named measure so net and ordered quantities stay distinct. */
  public static function basis(key:String):QuantityBasis return switch key {
    case "fixed": QuantityBasis.Lot;
    case "panel_order_m2", "panel_60_m2", "panel_80_m2", "panel_100_m2", "panel_order_kg": QuantityBasis.Ordered;
    default: QuantityBasis.Net;
  }

  /** Whether a building represents a framed residential dwelling eligible for the Pataias housing rate sheet. */
  public static function isResidential(building:Building):Bool {
    var hasLivingOrBedroom = false;
    var hasSteelWall = false;
    for (level in building.storeys) {
      for (space in level.spaces) {
        if (space.use == "living" || space.use == "bedroom") hasLivingOrBedroom = true;
      }
      for (wall in level.walls) {
        if (wall.assembly.coreThickness > 0) hasSteelWall = true;
      }
    }
    final hasFoundation = building.raft != null || building.foundation != null || building.pads.length > 0;
    return hasLivingOrBedroom && hasSteelWall && hasFoundation && building.roofs.length > 0;
  }

  public function add(key:String, n:Float):Void {
    if (!values.exists(key)) keys.push(key);
    values.set(key, get(key) + n);
  }

  public function new() {}
}
