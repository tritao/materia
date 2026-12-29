package materia.framing.authoring;

import materia.arch.BuildingExtension;
import materia.arch.BuildingMepInput.MepCircuitInput;
import materia.arch.BuildingMepInput.MepPipeInput;
import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.FramingExtension.FloorProfileSpec;
import materia.arch.FramingExtension.ServiceRunSpec;
import materia.arch.FramingExtension;
import materia.arch.Plan;
import materia.arch.ServiceLayout.ResolvedServicePoint;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.OrientedBox as Box;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallFastening;
import materia.drawing.Sheet.Viewport;
import materia.framing.BaseAnchor;
import materia.framing.EaveBearing;
import materia.framing.FloorAnchor;
import materia.framing.FloorFraming;
import materia.framing.LatticeJoist;
import materia.framing.OpeningInstallation;
import materia.framing.OrientedBox;
import materia.framing.ResolvedFraming;
import materia.framing.ServiceFrameSteel;
import materia.framing.SteelAssembly;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import materia.framing.SteelRoofHead;
import materia.framing.WallFasteners;
import materia.framing.authoring.MepIntent.CircuitIntent;
import materia.framing.authoring.MepIntent.CircuitTopology;
import materia.framing.authoring.MepIntent.ManualRunIntent;
import materia.framing.authoring.MepIntent.MepEndpoint;
import materia.framing.authoring.MepIntent.MepPlanIntent;
import materia.framing.authoring.MepIntent.MepWaypoint;
import materia.framing.authoring.MepIntent.PipeIntent;
import materia.framing.authoring.MepIntent.RoutingCorridor;

/** Explicit structural framing implementation of `materia.arch.FramingExtension`. */
class FramingAuthoring implements FramingExtension {
  static final shared:FramingExtension = FramingAuthoring();

  /** Returns the stateless structural framing extension to pass explicitly to `materia.arch` entrypoints. */
  public static function extension():FramingExtension return shared;

  /** Returns the framing extension wrapped as a `BuildingExtension` list for `Plan.load`. */
  public static function extensions():Array<BuildingExtension> return [shared];

  public function new() {}

  public function id():String return "framing";

  public function customViewport(plan:Plan, view:ViewportInput):Null<Viewport>
    return serviceFrameViewport(plan, view);

  public function isLatticePattern(name:String):Bool return LatticeJoist.patterns().contains(name);

  public function floorProfile(name:String):Null<FloorProfileSpec> {
    final system = SteelPreset.floors().find(p -> p.profile == name);
    return system == null ? null : FloorProfileSpec(system.web, system.flange);
  }

  public function floorBaseMinDepth():Float return BaseAnchor.drillDepth + 20;

  public function floorAnchorClearance():Float return FloorAnchor.clearance;

  public function eaveBearingClearance():Float return EaveBearing.clearance;

  public function floorFramingProblem(panel:Slab):Null<String> return FloorFraming.problem(panel);

  public function wallFasteningProblem(rule:WallFastening):String return WallFasteners.problem(rule);

  public function openingInstallationProblem(wall:Wall, opening:Opening):Null<String>
    return OpeningInstallation.problem(wall, opening);

  public function resolveSteelAssembly(id:String, label:String, name:String, core:Float):Result<Assembly, String>
    return SteelAssembly.resolve(id, label, name, core);

  public function customSteelAssembly(id:String, label:String, core:Float,
      layers:Array<Layer>):Result<Assembly, String>
    return SteelAssembly.custom(id, label, core, layers);

  public function validateSteelSystem(assembly:Assembly, profile:String, track:String,
      spacing:Int):Result<Void, String> {
    try {
      final section = SteelFraming.selectTrack(assembly.id, assembly, profile, track);
      if (spacing < 2 * section.flange) return Err('Stud spacing on #${assembly.id} must allow two flanges');
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateWallSteel(wall:Wall, linked:Bool):Result<Void, String> {
    try {
      final section = SteelFraming.track(wall);
      if (wall.studSpacing < 2 * section.flange) return Err('Stud spacing on #${wall.id} must allow two flanges');
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateWallOverrides(wall:Wall, storey:Storey):Result<Void, String> {
    try {
      SteelFraming.machining(wall, storey);
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateServiceFrames(building:Building):Result<Void, String>
    return ServiceFrameSteel.check(building);

  public function validateBuilding(building:Building):Result<Void, String> {
    if (ResolvedFraming.requiresValidation(building)) {
      // Validate both halves of every connection before accepting the edit.
      try {
        ResolvedFraming(building);
      } catch (error:Exception) return Err(error.message);
      return Ok();
    }
    for (storey in building.storeys) {
      for (wall in storey.walls) {
        if (wall.steelRoofHead) {
          try {
            final head = SteelRoofHead.resolve(building, wall, storey);
            SteelFraming.machining(wall, storey, head:);
          } catch (error:Exception) return Err(error.message);
        }
      }
    }
    return Ok();
  }

  public function canJoinWalls(left:Wall, right:Wall):Result<Void, String> {
    if (left.assembly.wallContribution == SteelFraming.ID
      && (SteelFraming.preset(left).profile != SteelFraming.preset(right).profile
      || SteelFraming.track(left).profile != SteelFraming.track(right).profile)) {
      return Err("Match the stud and track profiles before joining");
    }
    return Ok();
  }

  public function collectServiceClashes(building:Building, boxes:Array<Box>, clashes:Array<ServiceClash>):Void {
    final frame = ResolvedFraming(building);
    for (box in OrientedBox.steel(frame)) boxes.push(box);
    for (box in OrientedBox.anchors(frame)) boxes.push(box);
    for (made in frame.serviceFrames) {
      for (p in made.parts) {
        final box = ServiceFrameSteel.box(p);
        boxes.push(Box.aligned(p.id, box.low, box.size));
      }
    }
    // A box has to fit between the wall members. Braces are measured along their centre line.
    for (run in frame.walls) {
      for (box in frame.building.serviceBoxes) {
        if (run.storey.id != box.level) continue;
        final wall = run.wall;
        final vertical = wall.vertical;
        // Offsets run along the left normal, which points west on a vertical wall.
        final near = (vertical ? wall.x - box.x - box.width : box.y - wall.y) * 1.0;
        final reach = near + (vertical ? box.width : box.depth);
        final start = (vertical ? box.y - wall.y : box.x - wall.x) * 1.0 - wall.startTrim;
        final end = start + (vertical ? box.depth : box.width);
        final low = box.z - run.storey.elevation * 1.0;
        final high = low + box.height;
        for (entry in run.schedule) {
          final m = entry.member;
          final c = m.component;
          if (c.offset - c.depth / 2 >= reach || c.offset + c.depth / 2 <= near) continue;
          var overlap = 0.0;
          if (m.braceRise == 0) {
            overlap = Math.min(Math.min(end, c.along + c.width) - Math.max(start, c.along),
              Math.min(high, c.base + c.height) - Math.max(low, c.base));
          }
          else {
            for (i in 0...101) {
              final x = m.centerX() + m.braceRun() * (i / 100 - 0.5);
              final z = m.centerZ() + m.braceRise * (i / 100 - 0.5);
              overlap = Math.max(overlap,
                c.width / 2 - Math.max(Math.max(start - x, x - end), Math.max(low - z, z - high)));
            }
          }
          if (overlap > 0.001) {
            clashes.push(ServiceClash(box.id, 0, wall.id + "/" + c.id,
              overlap.roundTo(3)));
          }
        }
      }
    }
  }

  public function serviceFrameViewport(plan:Plan, view:ViewportInput):Null<Viewport> {
    final steel = ServiceFrameSteel.resolve(plan.building).find(f -> f.spec.id == view.view);
    return steel == null ? null : WorkshopFrame(plan, steel).drawing(view);
  }

  public function routeMepIntent(plan:Plan):Result<Array<ServiceRunSpec>, String> {
    final input = plan.binding.value;
    final rawCircuits:Array<MepCircuitInput> = input.mepCircuit.copy();
    final rawPipes:Array<MepPipeInput> = input.mepPipe.copy();
    for (lvl in input.level) {
      for (c in lvl.mepCircuit) rawCircuits.push(c);
      for (p in lvl.mepPipe) rawPipes.push(p);
    }
    if (rawCircuits.length == 0 && rawPipes.length == 0) return Ok([]);

    final authored = try ServiceLayout.authoredPoints(plan);
    final byId:Map<String, ResolvedServicePoint> = [];
    for (item in authored) byId.set(item.point.id, item);

    final levelElev:Map<String, Int> = [];
    for (lvl in plan.levels) levelElev.set(lvl.id, lvl.elevation);

    final usedSys:Map<String, String> = [];
    final usedDia:Map<String, Float> = [];
    final usedCircuit:Map<String, String> = [];
    final usedOrder:Array<String> = [];
    function markPoint(id:String, system:String, dia:Float, circuitCode:String):Void {
      if (!usedSys.exists(id)) {
        usedSys.set(id, system);
        usedDia.set(id, dia);
        usedOrder.push(id);
      }
      if (circuitCode != "" && !usedCircuit.exists(id)) usedCircuit.set(id, circuitCode);
    }

    final circuits:Array<CircuitIntent> = [];
    for (c in rawCircuits) {
      final id = try Plan.identity(c.header);
      final dia = (try Plan.mm(c.diameter, id, true)) * 1.0;
      markPoint(c.source, c.system, dia, "");
      for (tid in c.targets) markPoint(tid, c.system, dia, c.circuit);
      final drop = c.loftDrop != null ? (try Plan.mm(c.loftDrop, '#$id.loftDrop')) * 1.0 : -230.0;
      final clearance = c.girderClearance != null ? (try Plan.mm(c.girderClearance, '#$id.girderClearance')) * 1.0
        : 30.0;
      final corridor:RoutingCorridor = switch c.corridor {
        case "loft": LoftTrunk(drop, clearance);
        default:
          final skHeight = c.skirtingHeight != null ? (try Plan.mm(c.skirtingHeight, '#$id.skirtingHeight')) * 1.0
            : 190.0;
          HollowSkirting(skHeight, 10.0);
      };
      final loftTrunk:Null<RoutingCorridor> = (c.corridor == "skirting"
        && (c.loftDrop != null || c.girderClearance != null)) ? LoftTrunk(drop, clearance) : null;
      final topology:CircuitTopology = switch c.topology {
        case "star": Star;
        case "trunk": TrunkAndBranch;
        default: Auto;
      };
      final maxPts:Null<Int> = c.maxPoints > 0 ? c.maxPoints : null;
      circuits.push(CircuitIntent(id, c.system, c.source, c.targets, dia, corridor, c.header.labels[0], c.circuit,
        maxPts, [], topology, loftTrunk));
    }

    final pipes:Array<PipeIntent> = [];
    for (p in rawPipes) {
      final id = try Plan.identity(p.header);
      final dia = (try Plan.mm(p.diameter, id, true)) * 1.0;
      markPoint(p.from, p.system, dia, "");
      markPoint(p.to, p.system, dia, "");
      final fromDetail = byId.get(p.from);
      final toDetail = byId.get(p.to);
      final corridor:RoutingCorridor = switch p.corridor {
        case "chase":
          final wallId = p.wall ?? fromDetail?.wallId ?? toDetail?.wallId ?? "";
          ServiceChase(wallId);
        case "cavity": WallCavity;
        case "underSlab":
          final depth = p.underSlabDepth != null ? (try Plan.mm(p.underSlabDepth, '#$id.underSlabDepth')) * 1.0
            : 250.0;
          UnderSlab(depth);
        default:
          final drop = p.loftDrop != null ? (try Plan.mm(p.loftDrop, '#$id.loftDrop')) * 1.0 : -230.0;
          LoftTrunk(drop, 30.0);
      };
      final slope:Null<Float> = p.minSlope > 0 ? p.minSlope : null;
      pipes.push(PipeIntent(id, p.system, p.from, p.to, dia, corridor, p.header.labels[0], slope));
    }

    final manualRuns:Array<ManualRunIntent> = [];
    for (run in input.serviceRun) {
      final id = try Plan.identity(run.header);
      final dia = (try Plan.mm(run.diameter, id, true)) * 1.0;
      final waypoints:Array<MepWaypoint> = [];
      var lvl = "";
      for (pid in run.path) {
        final detail = byId.get(pid);
        if (detail == null) return Err('Unknown service point #$pid on #$id');
        markPoint(pid, run.system, dia, "");
        lvl = detail.point.level;
        waypoints.push(MepWaypoint.at(detail.point.x, detail.point.y, detail.point.z, detail.point.id, lvl));
      }
      if (waypoints.length >= 2) {
        manualRuns.push(ManualRunIntent(id, run.header.labels[0], run.system, dia, lvl, waypoints, run.path[0],
          run.path[run.path.length - 1]));
      }
    }

    final endpoints:Array<MepEndpoint> = [];
    for (id in usedOrder) {
      final detail = byId.get(id);
      if (detail == null) return Err('Unknown service point #$id');
      final pt = detail.point;
      final sys = usedSys.get(id) ?? "";
      final dia = usedDia.get(id) ?? 20.0;
      final effCircuit = if (pt.circuit != "") pt.circuit else if (pt.device != "board" && pt.device != "spare")
        (usedCircuit.get(id) ?? "") else "";
      final elev = levelElev.get(pt.level) ?? 0;
      final wallId = detail.wallId;
      if (wallId != null) {
        endpoints.push(MepEndpoint.onWall(pt.id, sys, pt.device, {
          wallId: wallId,
          alongMm: detail.wallAlong,
          heightMm: pt.z - elev,
          side: detail.wallSide,
          offsetMm: detail.wallOffset,
          spaceId: detail.spaceId
        }, {
          label: pt.label,
          circuit: effCircuit,
          diameterMm: dia,
          joint: pt.joint,
          fixture: pt.fixture
        }));
      }
      else {
        endpoints.push(MepEndpoint.atPoint(pt.id, sys, pt.device, {
          levelId: pt.level,
          xMm: pt.x,
          yMm: pt.y,
          zMm: pt.z - elev
        }, {
          label: pt.label,
          circuit: effCircuit,
          diameterMm: dia,
          joint: pt.joint,
          fixture: pt.fixture
        }));
      }
    }

    final routed = try MepRouter.route(plan, MepPlanIntent(endpoints, circuits, pipes, manualRuns));
    final specs:Array<ServiceRunSpec> = [];
    for (r in routed.runs) {
      if (!r.manual) {
        specs.push(ServiceRunSpec(r.id, r.label, r.system, Math.round(r.diameterMm),
          [for (pt in r.points) pt.toServicePoint()]));
      }
    }
    return Ok(specs);
  }
}
