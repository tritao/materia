package materia.mep;

import materia.arch.BuildingExtension;
import materia.arch.BuildingMepInput.MepCircuitInput;
import materia.arch.BuildingMepInput.MepPipeInput;
import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.MepExtension;
import materia.arch.MepExtension.ServiceRunSpec;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ResolvedServicePoint;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.Building;
import materia.bim.core.OrientedBox;
import materia.drawing.Sheet.Viewport;
import materia.mep.MepIntent.CircuitIntent;
import materia.mep.MepIntent.CircuitTopology;
import materia.mep.MepIntent.ManualRunIntent;
import materia.mep.MepIntent.MepEndpoint;
import materia.mep.MepIntent.MepPlanIntent;
import materia.mep.MepIntent.MepWaypoint;
import materia.mep.MepIntent.PipeIntent;
import materia.mep.MepIntent.RoutingCorridor;

/** Explicit MEP routing implementation of `materia.arch.MepExtension`. */
class MepAuthoring implements MepExtension {
  static final shared:MepExtension = MepAuthoring();

  /** Returns the stateless MEP extension to pass explicitly to `materia.arch` entrypoints. */
  public static function extension():MepExtension return shared;

  /** Returns the MEP extension wrapped as a `BuildingExtension` list for `Plan.load`. */
  public static function extensions():Array<BuildingExtension> return [shared];

  public function new() {}

  public function id():String return "mep";

  public function validateBuilding(building:Building):Result<Void, String> return Ok();

  public function collectServiceClashes(building:Building, boxes:Array<OrientedBox>,
      clashes:Array<ServiceClash>):Void {}

  public function customViewport(plan:Plan, view:ViewportInput):Null<Viewport> return null;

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
