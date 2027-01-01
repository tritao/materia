package materia.framing.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import materia.arch.BuildingExtension;
import materia.arch.Plan;
import materia.bim.core.Building;
import materia.bim.core.Roof;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.bim.core.WallNetwork;
import materia.bim.geometry.LiveModel;
import materia.bim.ifc.BuildingIfc;
import materia.bim.ui.ArchitectureGeometry;
import materia.bim.ui.BimCapabilities.ArchitectureAuditContributor;
import materia.bim.ui.BimCapabilities.ArchitectureSceneContributor;
import materia.bim.ui.BimCapabilities.ArchitectureSceneProjection;
import materia.bim.ui.BimCapabilities.ArchitectureSceneTarget;
import materia.bim.ui.BimCapabilities.BimFieldPolicyContributor;
import materia.bim.ui.BimCapabilities.BuildingDomainContributor;
import materia.bim.ui.BimCapabilities.BuildingIfcContributor;
import materia.bim.ui.BimCapabilities.PlanAuthoringContributor;
import materia.bim.ui.BimCapabilities.WallContributionCapability;
import materia.building.BuildingDomains;
import materia.building.BuildingWarnings;
import materia.building.BuildingWarnings.BuildingWarning;
import materia.building.delivery.FramingSteel;
import materia.framing.ConnectionAudit;
import materia.framing.LatticeJoist;
import materia.framing.ResolvedFraming;
import materia.framing.SteelAssembly;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import materia.framing.authoring.FramingAuthoring;
import materia.mep.MepAuthoring;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.Block;

/** Light-gauge steel framing as the building editor sees it: its walls, scene, audit, fields and source rules. */
class FramingBimCapability implements WallContributionCapability implements ArchitectureSceneContributor implements ArchitectureAuditContributor implements BimFieldPolicyContributor implements PlanAuthoringContributor implements BuildingDomainContributor implements BuildingIfcContributor {
  static final RESOLVED = ExtensionKey<ResolvedFraming>("materia.framing.resolved", raw -> raw as? ResolvedFraming);

  public function new() {}

  /** The framing resolved for the building that `geometry` shows, or null when it has none. */
  public static function resolved(geometry:ArchitectureGeometry):Null<ResolvedFraming>
    return geometry.extensions.get(RESOLVED);

  public function namedWallContributions():ReadonlyMap<String, WallContribution>
    return [SteelFraming.ID => SteelFraming()];

  public function additiveWallContributions():ReadonlyArray<WallContribution> return [];

  public function project(building:Building, target:ArchitectureSceneTarget):ArchitectureSceneProjection
    return FramingSceneProjection(building, ResolvedFraming.connected(building) ? ResolvedFraming(building) : null,
      target, RESOLVED);

  public function warnings(building:Building, geometry:ArchitectureGeometry):Array<BuildingWarning> {
    if (!ResolvedFraming.connected(building)) return [];
    final existing = resolved(geometry);
    final frame = existing != null && existing.building == building ? existing : ResolvedFraming(building);
    return BuildingWarnings.framingWarnings(building, FramingSteel.report(ConnectionAudit(frame)));
  }

  public function fieldChoices(plan:Plan, block:Block, name:String):Null<Array<PropertyOption>> {
    if (name == "floorProfile") {
      return [PropertyOption("none", "No framing")].concat([
        for (p in SteelPreset.floors()) PropertyOption(p.profile, p.profile)
      ]);
    }
    if (name == "latticePattern" || name == "cassettePattern") {
      return [PropertyOption("none", name == "cassettePattern" ? "No cassettes" : "Solid web")].concat([
        for (p in LatticeJoist.patterns()) PropertyOption(p, p)
      ]);
    }
    if (block.kind == "ceiling" && name == "profile")
      return [for (p in SteelPreset.floors()) PropertyOption(p.profile, p.profile)];
    if (block.kind == "assembly" && name == "steelAssembly") {
      // An assembly that does not name one yet offers none to pick from.
      return block.field(name) == null ? [] : [for (value in SteelAssembly.names()) PropertyOption(value, value)];
    }
    return null;
  }

  public function hidesField(plan:Plan, block:Block, name:String, id:String):Bool {
    if (name == "steelReinforced") {
      return !plan.building.storeys.exists(l -> l.walls.exists(w -> w.assembly.wallContribution == SteelFraming.ID
        && w.openings.exists(o -> o.id == id)));
    }
    if (name != "steelBase" && !materia.arch.Authoring.fasteningFields.contains(name)
      && !materia.arch.Authoring.bracingFields.contains(name)) {
      return false;
    }
    return !plan.building.storeys.exists(l -> l.walls.exists(w -> w.id == id
      && w.assembly.wallContribution == SteelFraming.ID));
  }

  public function isCustomSteelAssembly(name:String):Bool return name == SteelAssembly.CUSTOM;

  public function buildingExtensions():Array<BuildingExtension>
    return FramingAuthoring.extensions().concat(MepAuthoring.extensions());

  public function contribute(domains:BuildingDomains):BuildingDomains return domains with {steel: FramingSteel()};

  public function hasFraming(building:Building):Bool return BuildingIfc.hasFraming(building);

  public function encode(live:LiveModel, timestamp:String, framed:Bool):String
    return BuildingIfc.encode(live, timestamp:, withFraming: framed);
}

/** The framing of one projection of a building. */
private class FramingSceneProjection implements ArchitectureSceneProjection {
  var network:Null<{storey:String, value:WallNetwork}> = null;

  public function new(final building:Building, final connected:Null<ResolvedFraming>,
      final target:ArchitectureSceneTarget, final key:ExtensionKey<ResolvedFraming>) {}

  public function appendRoof(roof:Roof):Void {
    final frame = connected;
    if (frame != null) ArchitectureFramingGeometry.appendRoofCassettes(roof, frame, target);
  }

  public function appendRoofStructure():Void {
    final frame = connected;
    if (frame != null) ArchitectureFramingGeometry.appendSteelFrames(frame, target);
  }

  public function replacesPad(id:String):Bool return connected?.dowels?.exists(p -> p.target == id) == true;

  public function replacesBeam(id:String):Bool
    return connected?.bearings?.exists(a -> a.beam() && a.spec.target == id) == true;

  public function replacesColumn(id:String):Bool return connected?.dowels?.exists(p -> p.touches(id)) == true;

  public function replacesSlab(id:String):Bool
    return connected?.anchors?.exists(a -> a.supportId == id && a.concrete()) == true;

  public function appendFoundation():Void {
    final frame = connected;
    if (frame != null) ArchitectureFramingGeometry.applyDrilledFoundationSupport(frame, target);
  }

  public function appendStorey(storey:Storey):Void
    ArchitectureFramingGeometry.appendStoreyHardware(building, storey, connected, target);

  public function appendFloor(storey:Storey, panel:Slab):Void
    ArchitectureFramingGeometry.appendFloorFraming(storey, panel, connected, target);

  public function appendWall(storey:Storey, wall:Wall, contribution:Null<WallContribution>,
      detailedWall:Null<String>):Void {
    ArchitectureFramingGeometry.appendWallFraming({
      building: building,
      storey: storey,
      wall: wall,
      detailedWall: detailedWall,
      contribution: contribution
    }, connected, () -> {
      final cached = network;
      if (cached != null && cached.storey == storey.id) return cached.value;
      final value = storey.wallNetwork();
      network = {storey: storey.id, value: value};
      return value;
    }, target);
  }

  public function publish(slots:ExtensionMap):Void slots.set(key, connected);
}
