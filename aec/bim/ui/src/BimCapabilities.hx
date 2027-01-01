package materia.bim.ui;

import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.WorkbenchRegistry;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import materia.arch.BuildingExtension;
import materia.arch.FramingExtension;
import materia.arch.MepExtension;
import materia.arch.Plan;
import materia.bim.core.Building;
import materia.bim.core.CabinetRun;
import materia.bim.core.Roof;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.bim.geometry.LiveModel;
import materia.building.BuildingDomains;
import materia.building.BuildingWarnings.BuildingWarning;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.Block;

/** Wall contributions that a kit adds to every building: named systems and layers on top of any wall. */
interface WallContributionCapability extends WorkbenchCapability {
  /** Contributions that an assembly asks for by id. */
  function namedWallContributions():ReadonlyMap<String, WallContribution>;

  /** Contributions drawn on every wall that has something for them. */
  function additiveWallContributions():ReadonlyArray<WallContribution>;
}

/** The buffers of one scene projection, which contributors add their records and meshes to. */
typedef ArchitectureSceneTarget = {
  final records:Array<SceneObjectData>;
  final meshes:Map<String, GeometryData>;
  final sectionCache:Map<String, GeometryData>;
  final nextSections:Map<String, GeometryData>;
}

/** Draws a kit's detailed construction into the exact scene of a building. */
interface ArchitectureSceneContributor extends WorkbenchCapability {
  function project(building:Building, target:ArchitectureSceneTarget):ArchitectureSceneProjection;
}

/** One contributor's work on one projection of a building, called in the order the scene is drawn. */
interface ArchitectureSceneProjection {
  function appendRoof(roof:Roof):Void;
  /** Structure drawn after every roof. */
  function appendRoofStructure():Void;
  /** Whether this projection draws its own solid in place of the element's. */
  function replacesPad(id:String):Bool;
  function replacesBeam(id:String):Bool;
  function replacesColumn(id:String):Bool;
  function replacesSlab(id:String):Bool;
  /** Runs after the foundations have records, which it may change. */
  function appendFoundation():Void;
  function appendStorey(storey:Storey):Void;
  function appendFloor(storey:Storey, panel:Slab):Void;
  /** `contribution` is the wall's named contribution and `detailedWall` the wall shown with its machining. */
  function appendWall(storey:Storey, wall:Wall, contribution:Null<WallContribution>, detailedWall:Null<String>):Void;
  /** Keeps what was resolved in the slots of the geometry that shows it. */
  function publish(slots:ExtensionMap):Void;
}

/** Audits of a building that add warnings to the editor's checks. */
interface ArchitectureAuditContributor extends WorkbenchCapability {
  function warnings(building:Building, geometry:ArchitectureGeometry):Array<BuildingWarning>;
}

/** What a kit knows about the Inspector's fields. */
interface BimFieldPolicyContributor extends WorkbenchCapability {
  /** The choices of a field the kit owns, or null to leave the field to others. */
  function fieldChoices(plan:Plan, block:Block, name:String):Null<Array<PropertyOption>>;

  /** Whether the field does not apply to the element `id`. */
  function hidesField(plan:Plan, block:Block, name:String, id:String):Bool;

  /** Whether an assembly naming this steel system has layers that are edited freely around a steel core. */
  function isCustomSteelAssembly(name:String):Bool;
}

/** Adds what a kit knows about buildings to the checks: its country's rules, its steel or its cabinetry. */
interface BuildingDomainContributor extends WorkbenchCapability {
  function contribute(domains:BuildingDomains):BuildingDomains;
}

/** IFC export of a building's exact solids with its structural framing. */
interface BuildingIfcContributor extends WorkbenchCapability {
  /** Whether the building has framing that an IFC file can carry. */
  function hasFraming(building:Building):Bool;

  /** The IFC text of the model, with the framing members when `framed`. Exports call this on a worker. */
  function encode(live:LiveModel, timestamp:String, framed:Bool):String;
}

/** The building extensions that a building's source is loaded and validated with. */
interface PlanAuthoringContributor extends WorkbenchCapability {
  function buildingExtensions():Array<BuildingExtension>;
}

/** How much room the cabinets have from the services of the building. */
enum ClearanceLevel implements Equatable {
  Clear;
  Tight;
  Clash;
}

/** A clearance badge for cabinets, with the worst finding's message when there is one. */
struct PlanClearance {
  public final label:String;
  public final level:ClearanceLevel;
  public final message:Null<String> = null;
}

/** What the Cabinets tool places next. */
interface CabinetPlacementSettings {
  public var countText:String;
  public var side:String;

  /** The typed number of cabinets, or zero when it is not a positive whole number. */
  function count():Int;
}

/** One panel to cut for a cabinet run. */
struct CabinetCutPanel {
  public final label:String;
  public final length:Float;
  public final width:Float;
  public final thickness:Float;
  public final material:String;
}

/** The cabinetry parts of the building editor. Without one the editor places and lists no cabinets. */
interface CabinetUiContributor extends WorkbenchCapability {
  function placementSettings(state:ArchitectureSession):CabinetPlacementSettings;

  /** The clearance of the pending run when it starts `along` the wall. */
  function clearance(state:ArchitectureSession, storey:Storey, wall:Wall, along:Int):PlanClearance;

  /** Adds the Inspector rows of the cabinet runs on a selected wall. */
  function inspectWall(ctx:ArchitectureInspector.InspectContext, selected:String, storey:Storey, wall:Wall,
      id:String):Void;

  function cutPanels(storey:Storey, wall:Wall, run:CabinetRun):Array<CabinetCutPanel>;

  /** The cut list of every run, as CSV. Exports call this on a worker. */
  function cutList(building:Building):String;
}

/** The capabilities of a document's workbenches that the building editor reads. */
class BimCapabilities {
  public static function of<T>(workbenches:WorkbenchRegistry, match:(WorkbenchCapability) -> Null<T>):Array<T> {
    final out:Array<T> = [];
    for (bench in workbenches.all()) {
      for (capability in bench.capabilities()) {
        final found = match(capability);
        if (found != null) out.push(found);
      }
    }
    return out;
  }

  public static function cabinets(workbenches:WorkbenchRegistry):Null<CabinetUiContributor> {
    final found = of(workbenches, cap -> cap as? CabinetUiContributor);
    return found.length == 0 ? null : found[0];
  }

  /** The extensions of every kit, to load building sources with. */
  public static function buildingExtensions(workbenches:WorkbenchRegistry):Array<BuildingExtension> {
    final out:Array<BuildingExtension> = [];
    for (contributor in of(workbenches, cap -> cap as? PlanAuthoringContributor)) {
      for (extension in contributor.buildingExtensions()) out.push(extension);
    }
    return out;
  }

  /** The framing, MEP, codes, steel and cabinetry that the building is checked and priced with. */
  public static function domains(workbenches:WorkbenchRegistry):BuildingDomains {
    var framing:Null<FramingExtension> = null;
    var mep:Null<MepExtension> = null;
    for (extension in buildingExtensions(workbenches)) {
      if (framing == null && extension is FramingExtension) framing = extension;
      if (mep == null && extension is MepExtension) mep = extension;
    }
    var found = BuildingDomains(framing, mep);
    for (contributor in of(workbenches, cap -> cap as? BuildingDomainContributor))
      found = contributor.contribute(found);
    return found;
  }

  public static function ifcEncoder(workbenches:WorkbenchRegistry):Null<BuildingIfcContributor> {
    final found = of(workbenches, cap -> cap as? BuildingIfcContributor);
    return found.length == 0 ? null : found[0];
  }

  public static function fieldPolicies(workbenches:WorkbenchRegistry):Array<BimFieldPolicyContributor>
    return of(workbenches, cap -> cap as? BimFieldPolicyContributor);
}
