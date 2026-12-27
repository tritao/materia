package framingkit;

import bimkit.core.Building;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallNetwork.WallJunction;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.WallSheathing.SheathingPiece;

struct ResolvedWallFraming {
  public final storey:Storey;
  public final wall:Wall;
  public final rivets:Array<ConnectionPattern.Rivet>;
  public final schedule:Array<MemberSchedule>;
  public final sheathing:Array<SheathingPiece>;
  public final junctions:Array<WallJunction>;
  public final blockFixings:Array<WallBlocking.BlockFixing>;
}

struct ResolvedFloorFraming {
  public final storey:Storey;
  public final panel:bimkit.core.Slab;
  public final foundations:Array<FloorAnchor>;
  public final rivets:Array<ConnectionPattern.Rivet>;
  public final schedule:Array<MemberSchedule>;
  public final finishes:Array<SheathingPiece> = [];
}

/** Discriminated host assembly backing a `ResolvedHost` entry. */
enum ResolvedHostSource {
  WallHost(wall:ResolvedWallFraming);
  FloorHost(floor:ResolvedFloorFraming);
  CassetteHost(cassette:RoofCassette);
  GeneralRoofHost(roof:GeneralRoofFraming);
}

/** Unified view over one framed host assembly (wall, floor/ceiling, roof cassette, or general roof). */
struct ResolvedHost {
  public final level:String;
  public final id:String;
  public final label:String;
  public final source:ResolvedHostSource;
  public final schedule:Array<MemberSchedule>;

  public function isWall():Bool return source.match(WallHost(_));

  public function isFloor():Bool return source.match(FloorHost(_));

  public function isRoof():Bool return source.match(CassetteHost(_) | GeneralRoofHost(_));

  public function kind():String return switch source {
    case WallHost(_): "Wall";
    case FloorHost(f): f.panel.ceiling == null ? "Floor" : "Ceiling";
    case CassetteHost(_): "Roof cassette";
    case GeneralRoofHost(_): "General roof";
  }

  public function floorPanel():Null<bimkit.core.Slab> return switch source {
    case FloorHost(f): f.panel;
    case WallHost(_) | CassetteHost(_) | GeneralRoofHost(_): null;
  }

  public function fastenerCount():Int return switch source {
    case WallHost(w): w.rivets.length;
    case FloorHost(f): f.rivets.length + f.foundations.length;
    case CassetteHost(u): u.rivets.length;
    case GeneralRoofHost(rf): rf.connections.length;
  }
}

/** Framing and finishes resolved once for an accepted building snapshot. */
class ResolvedFraming {
  public final bearings:Array<FrameBearing> = [];
  public final bearingCounts:Map<String, Int> = [];
  public final dowels:Array<ConcreteJoint>;
  public final anchors:Array<BaseAnchor> = [];
  public static function connected(building:Building):Bool
    return building.storeys.exists(l -> l.walls.exists(w -> w.assembly.wallContribution == SteelFraming.ID)
      || l.ceilings.length > 0 || l.slabs.exists(p -> p.floorProfile != ""))
      || building.roofs.exists(r -> GeneralRoofFraming.shouldAutoResolve(r))
      || requiresValidation(building);

  public static function requiresValidation(building:Building):Bool
    return building.storeys.exists(l -> l.walls.exists(w -> w.bracing?.active() == true
      || w.openings.exists(o -> o.steelReinforced)))
      || building.roofs.exists(r -> r.spec.purlins != null) || LatticeJoist.present(building)
      || BaseAnchor.present(building)
      || building.storeys.exists(l -> l.frameFixings.length > 0 || l.ceilings.length > 1
      || l.slabs.exists(p -> p.floorFoundation > 0 || p.subdivided));

  public final building:Building;
  public final foundationSupport:Null<FoundationSupport>;
  public final walls:Array<ResolvedWallFraming> = [];

  public final floors:Array<ResolvedFloorFraming>;
  public final cassettes:Array<RoofCassette>;
  public final generalRoofs:Array<GeneralRoofFraming>;
  public final purlins:Array<PurlinRoof>;
  public final serviceFrames:Array<ServiceFrameSteel>;

  public static function resolveCassettes(building:Building):Array<RoofCassette>
    return [for (roof in building.roofs) for (unit in RoofCassette.resolve(roof, building)) unit];

  public static function resolveGeneralRoofs(building:Building):Array<GeneralRoofFraming>
    return GeneralRoofFraming.resolveBuilding(building);

  public static function resolveFloors(building:Building):Array<ResolvedFloorFraming>
    return [for (storey in building.storeys) for (panel in storey.horizontalPanels()) if (panel.floorProfile != "")
      {
        final schedule = FloorFraming.machining(panel);
        new ResolvedFloorFraming(storey, panel, [], [], schedule, finishes: CeilingLining.pieces(panel, schedule));
      }];

  public function requireSnapshot(source:Building):Void {
    if (source != building) throw new Exception("Resolved framing belongs to a different building snapshot");
  }

  /** Unified ordered view of all framed shop hosts: walls, floors/ceilings, roof cassettes and general roofs. */
  public function hosts():Array<ResolvedHost> {
    final result:Array<ResolvedHost> = [];
    for (wall in walls)
      result.push(new ResolvedHost(wall.storey.id, wall.wall.id, wall.wall.label, WallHost(wall), wall.schedule));
    for (floor in floors) {
      result.push(new ResolvedHost(floor.storey.id, floor.panel.id,
        floor.storey.label + " / " + floor.panel.space.label, FloorHost(floor), floor.schedule));
    }
    for (unit in cassettes) {
      result.push(new ResolvedHost(unit.roof.spec.level, unit.id,
        unit.roof.spec.label + " / Cassette " + unit.index, CassetteHost(unit), unit.schedule));
    }
    for (roofFrame in generalRoofs) {
      result.push(new ResolvedHost(roofFrame.roof.spec.level, roofFrame.id, roofFrame.roof.spec.label,
        GeneralRoofHost(roofFrame), [for (m in roofFrame.members) m.toMemberSchedule()]));
    }
    return result;
  }

  /** Unified view of all framed roof assemblies (rectangular cassettes and general roofs). */
  public function roofs():Array<ResolvedHost> return hosts().filter(h -> h.isRoof());

  /** Find a resolved host by ID (and optional storey level). */
  public function hostById(id:String, ?level:String):Null<ResolvedHost>
    return hosts().find(h -> h.id == id && (level == null || h.level == level));

  /** Hardware description indexed by fastener/anchor/bearing ID across every framed host. */
  public function hardwareById():Map<String, String> {
    final map:Map<String, String> = [];
    for (r in walls) {
      for (pin in r.rivets) map.set(pin.id, pin.code);
    }
    for (r in floors) {
      for (pin in r.rivets) map.set(pin.id, pin.code);
      for (anchor in r.foundations) map.set(anchor.id, anchor.description());
    }
    for (r in cassettes) {
      for (pin in r.rivets) map.set(pin.id, pin.code);
    }
    for (rf in generalRoofs) {
      for (conn in rf.connections) map.set(conn.id, generalRoofHardware(conn));
    }
    for (a in anchors) map.set(a.id, a.description());
    for (b in bearings) map.set(b.id, b.description());
    return map;
  }

  public static function generalRoofHardware(conn:GeneralRoofFraming.RoofConnection):String {
    if (Math.abs(conn.diameter - ConnectionPattern.hole) < 1e-6) return "R48";
    if (Math.abs(conn.diameter - 4.3) < 1e-6) return "R40";
    final hole = conn.diameter.roundTo(3);
    return 'Rivet hole $hole mm';
  }

  public function new(building:Building, preferCentredFeet:Bool = false) {
    this.building = building;
    foundationSupport = FoundationSupport.from(building);
    dowels = ConcreteJoint.layout(building);
    floors = resolveFloors(building);
    cassettes = resolveCassettes(building);
    generalRoofs = resolveGeneralRoofs(building);
    purlins = PurlinRoof.resolve(building);
    serviceFrames = ServiceFrameSteel.resolve(building);
    for (storey in building.storeys) {
      final walls = storey.walls.filter(wall -> wall.assembly.wallContribution == SteelFraming.ID);
      if (walls.length == 0) continue;
      final network = storey.wallNetwork();
      for (wall in walls) {
        final head = SteelRoofHead.resolve(building, wall, storey);
        final schedule = SteelFraming.machining(wall, storey, network, head, true);
        final skin = WallSheathing.faces(wall, storey, network, head);
        this.walls.push(new ResolvedWallFraming(storey, wall, [], schedule, skin, network.along(wall.id), []));
      }
    }
    for (floor in floors) LatticeConnections.braces(floor.panel.id, floor.schedule, floor.rivets);
    BaseAnchor.resolve(this);
    for (floor in floors) {
      if (floor.panel.floorFoundation != 0) FloorAnchor.resolve(building, floor);
    }
    for (unit in cassettes) {
      final other = unit.neighbor == 0
        ? null : cassettes.find(u -> u.roof.spec.id == unit.roof.spec.id && u.index == unit.neighbor)
        ?? throw new Exception("Missing opposite cassette");
      ConnectionPattern.apply(unit, other, walls, preferCentredFeet);
      LatticeConnections.braces(unit.id, unit.schedule, unit.rivets);
      LatticeConnections.straps(unit);
      FlangeConnections.apply(unit.id, unit.schedule, unit.rivets);
    }
    for (run in walls) {
      FlangeConnections.apply(run.wall.id, run.schedule, run.rivets, run.wall.fastening);
      PanelConnections.apply(run);
      OpeningReinforcement.apply(run);
    }
    WallConnections.apply(walls);
    for (run in walls) WallStraps.apply(run);
    for (run in walls) {
      WallBlocking.apply(run);
      // Blocking and its angle clips occupy the same cavity as the batts.
      final cavity = run.wall.assembly.cavity;
      if (cavity != null) {
        final head = SteelRoofHead.resolve(building, run.wall, run.storey);
        WallInfill.append(run.sheathing, run.wall, cavity, WallSheathing.heightAtPeak(run.wall, run.storey, head),
          run.schedule.map(e -> e.member),
          WallSheathing.joints(run.wall, cavity, run.junctions), head);
      }
    }
    for (floor in floors) FlangeConnections.apply(floor.panel.id, floor.schedule, floor.rivets);
    BayConnections.apply(floors);
    FrameBearing.resolve(this);
  }
}
