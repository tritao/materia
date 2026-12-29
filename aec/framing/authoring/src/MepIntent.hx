package materia.framing.authoring;

import materia.arch.Plan;

/** Routing corridor policy governing elevation, lateral zone and obstacle clearance for an MEP run. */
enum RoutingCorridor {
  /** Perimeter hollow skirting channel at `heightMm` above storey datum (or finished floor when inside the skirting band),
      stepped `insetMm` into the skirting from the finished room wall face. */
  HollowSkirting(heightMm:Float, insetMm:Float);
  /** Overhead ceiling/loft trunk offset by `dropBelowCeilingMm` below the ceiling lining (negative rises above the ceiling
      into the loft void, matching `ServiceLayout` `drop`), maintaining at least `girderClearanceMm` around overhead steel. */
  LoftTrunk(dropBelowCeilingMm:Float, girderClearanceMm:Float);
  /** Dedicated vertical/horizontal service chase or workshop service frame hosted on `wallId`. */
  ServiceChase(wallId:String);
  /** Interior wall framing cavity, routed clear of wall openings and studs. */
  WallCavity;
  /** Below-slab horizontal distribution at `depthMm` below the storey datum. */
  UnderSlab(depthMm:Float);
}

/** Spatial anchor for an authored MEP endpoint. */
enum MepAnchor {
  /** Point on a straight wall at `alongMm` from wall start and `heightMm` above storey datum.
      `side` selects the positive (+1), negative (-1) or default interior (0) face; `offsetMm` steps outward from that face
      (negative recesses into the wall cavity); optional `spaceId` disambiguates the facing room. */
  OnWall(wallId:String, alongMm:Float, heightMm:Float, side:Int, offsetMm:Float, spaceId:Null<String>);
  /** Point inside a room relative to its primary rectangle south-west corner.
      When `fromCeiling` is true, `zMm` is measured downward from the room ceiling (negative rises into the loft). */
  InSpace(spaceId:String, xMm:Float, yMm:Float, zMm:Float, fromCeiling:Bool);
  /** Direct storey-grid coordinates in mm relative to the storey elevation. */
  AtPoint(levelId:String, xMm:Float, yMm:Float, zMm:Float);
  /** References an existing `ServicePoint` already authored in the `Plan`. */
  ExistingPoint(servicePointId:String);
}

/** Pinned 3D waypoint in building coordinates (mm) preserved verbatim along a routed path. */
struct MepWaypoint {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final id:String = "";
  public final level:String = "";

  public static function at(x:Float, y:Float, z:Float, id:String = "", level:String = ""):MepWaypoint
    return MepWaypoint(x, y, z, id, level);
}

/** Optional label, circuit, diameter, joint, and fixture metadata for `MepEndpoint` factories. */
typedef MepEndpointOptions = {
  ?label:String,
  ?circuit:String,
  ?diameterMm:Float,
  ?joint:String,
  ?fixture:String
}

/** Wall placement coordinates for `MepEndpoint.onWall`. */
typedef WallEndpointPlacement = {
  wallId:String,
  alongMm:Float,
  heightMm:Float,
  ?side:Int,
  ?offsetMm:Float,
  ?spaceId:String
}

/** Room-relative coordinates for `MepEndpoint.inSpace`. */
typedef SpaceEndpointPlacement = {
  spaceId:String,
  xMm:Float,
  yMm:Float,
  zMm:Float,
  ?fromCeiling:Bool
}

/** Storey-grid coordinates for `MepEndpoint.atPoint`. */
typedef PointEndpointPlacement = {
  levelId:String,
  xMm:Float,
  yMm:Float,
  zMm:Float
}

/** Authored MEP device or termination endpoint. */
struct MepEndpoint {
  public final id:String;
  public final system:String;
  public final device:String;
  public final anchor:MepAnchor;
  public final label:String = "";
  public final circuit:String = "";
  public final diameterMm:Float = 20.0;
  public final joint:String = "";
  public final fixture:String = "";

  public static function onWall(id:String, system:String, device:String, at:WallEndpointPlacement,
      ?options:MepEndpointOptions):MepEndpoint {
    final label = options?.label ?? "";
    return MepEndpoint(id, system, device,
      OnWall(at.wallId, at.alongMm, at.heightMm, at.side ?? 0, at.offsetMm ?? 0.0, at.spaceId),
      label == "" ? id : label, options?.circuit ?? "", options?.diameterMm ?? 20.0, options?.joint ?? "",
      options?.fixture ?? "");
  }

  public static function inSpace(id:String, system:String, device:String, at:SpaceEndpointPlacement,
      ?options:MepEndpointOptions):MepEndpoint {
    final label = options?.label ?? "";
    return MepEndpoint(id, system, device,
      InSpace(at.spaceId, at.xMm, at.yMm, at.zMm, at.fromCeiling ?? false),
      label == "" ? id : label, options?.circuit ?? "", options?.diameterMm ?? 20.0, options?.joint ?? "",
      options?.fixture ?? "");
  }

  public static function atPoint(id:String, system:String, device:String, at:PointEndpointPlacement,
      ?options:MepEndpointOptions):MepEndpoint {
    final label = options?.label ?? "";
    return MepEndpoint(id, system, device, AtPoint(at.levelId, at.xMm, at.yMm, at.zMm),
      label == "" ? id : label, options?.circuit ?? "", options?.diameterMm ?? 20.0, options?.joint ?? "",
      options?.fixture ?? "");
  }

  public static function existing(id:String, system:String, device:String, servicePointId:String,
      ?options:MepEndpointOptions):MepEndpoint {
    final label = options?.label ?? "";
    return MepEndpoint(id, system, device, ExistingPoint(servicePointId),
      label == "" ? id : label, options?.circuit ?? "", options?.diameterMm ?? 20.0, options?.joint ?? "",
      options?.fixture ?? "");
  }
}

/** Distribution topology for an electrical or telecom circuit. */
enum CircuitTopology {
  /** Telecom defaults to dedicated star conduits; electrical defaults to trunk-and-branch / skirting chains. */
  Auto;
  /** Independent unbroken conduit from source cabinet/board to every target (ITED star). */
  Star;
  /** Shared loft trunk with orthogonal wall drops and perimeter skirting chains. */
  TrunkAndBranch;
}

/** Authored intent for an electrical or telecom distribution circuit. */
struct CircuitIntent {
  public final id:String;
  public final system:String;
  public final sourceId:String;
  public final targetIds:Array<String>;
  public final diameterMm:Float;
  public final corridor:RoutingCorridor;
  public final label:String = "";
  public final circuit:String = "";
  public final maxPointsPerCircuit:Null<Int> = null;
  public final via:Array<MepWaypoint> = [];
  public final topology:CircuitTopology = Auto;
  public final loftTrunk:Null<RoutingCorridor> = null;
}

/** Authored intent for a plumbing or HVAC pipe/duct run. */
struct PipeIntent {
  public final id:String;
  public final system:String;
  public final fromId:String;
  public final toId:String;
  public final diameterMm:Float;
  public final corridor:RoutingCorridor;
  public final label:String = "";
  public final minSlopePercent:Null<Float> = null;
  public final via:Array<MepWaypoint> = [];
}

/** Explicit manual override run preserved verbatim and audited alongside derived routes. */
struct ManualRunIntent {
  public final id:String;
  public final label:String;
  public final system:String;
  public final diameterMm:Float;
  public final level:String;
  public final points:Array<MepWaypoint>;
  public final startEndpointId:String = "";
  public final endEndpointId:String = "";
}

/** Complete authored MEP routing intent for a building plan. */
struct MepPlanIntent {
  public final endpoints:Array<MepEndpoint> = [];
  public final circuits:Array<CircuitIntent> = [];
  public final pipes:Array<PipeIntent> = [];
  public final manualRuns:Array<ManualRunIntent> = [];

  /** Return a copy with the listed endpoint IDs removed and pruned cleanly from circuits and pipes. */
  public function withoutEndpoints(removedIds:Array<String>):MepPlanIntent {
    final dropped:Map<String, Bool> = [];
    for (id in removedIds) dropped.set(id, true);
    final nextEndpoints = endpoints.filter(e -> !dropped.exists(e.id));
    final nextCircuits:Array<CircuitIntent> = [];
    for (c in circuits) {
      if (dropped.exists(c.sourceId)) continue;
      final keptTargets = c.targetIds.filter(t -> !dropped.exists(t));
      if (keptTargets.length == 0) continue;
      nextCircuits.push(c.with(targetIds: keptTargets));
    }
    final nextPipes = pipes.filter(p -> !dropped.exists(p.fromId) && !dropped.exists(p.toId));
    final nextManual = manualRuns.filter(m -> (m.startEndpointId == "" || !dropped.exists(m.startEndpointId))
      && (m.endEndpointId == "" || !dropped.exists(m.endEndpointId)));
    return MepPlanIntent(nextEndpoints, nextCircuits, nextPipes, nextManual);
  }

  /** Return a copy with all endpoints hosted by `spaceId` removed (including wall endpoints facing `spaceId`). */
  public function withoutSpace(spaceId:String, ?plan:Plan):MepPlanIntent {
    final removed:Array<String> = [];
    for (e in endpoints) {
      final matches = switch e.anchor {
        case InSpace(s, _, _, _, _): s == spaceId;
        case OnWall(wallId, _, _, side, _, explicitSpace):
          if (explicitSpace != null) explicitSpace == spaceId;
          else if (plan != null) wallFacesSpace(plan, wallId, side, spaceId);
          else false;
        case AtPoint(_, _, _, _), ExistingPoint(_): false;
      };
      if (matches) removed.push(e.id);
    }
    return withoutEndpoints(removed);
  }

  static function wallFacesSpace(plan:Plan, wallId:String, side:Int, spaceId:String):Bool {
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id != wallId && plan.wallBlock(w.id)?.id != wallId) continue;
        final defaultPositive = w.owner == "" ? !w.exteriorPositive : (w.face == "east" || w.face == "south");
        final defaultSide = defaultPositive ? 1 : -1;
        final activeSide = if (side == 0) defaultSide else if (side > 0) 1 else -1;
        final hostedSpace = activeSide == defaultSide ? w.owner : w.neighbor;
        return hostedSpace == spaceId;
      }
    }
    return false;
  }
}
