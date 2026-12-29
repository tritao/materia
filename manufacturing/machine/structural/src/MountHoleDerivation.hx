package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.Box3;
import materia.casting.HoleClearanceBudget;
import materia.casting.HoleClearanceBudget.HoleClearanceBudgets;
import materia.casting.InsertHole;
import materia.casting.InsertManufacturing;
import materia.machine.component.MachineComponent;
import materia.machine.structural.InsertMountPattern.MountHoleErrorAllocation;

typedef DerivedMountHoles = {
  var holes:Array<InsertHole>;
  var requirements:Array<materia.casting.InsertMountHoleRequirement>;
  var routes:Array<{holeId:String, route:InsertHoleRoute}>;
}

typedef MountSourceSpec = {
  component:MachineComponent,
  path:String,
  fingerprint:String,
  placement:AssemblyFrame,
  connectors:Array<String>
}

typedef MountFastenerSpec = {
  thread:materia.cad.threads.ThreadSpec,
  ?clearanceDiameter:Float,
  ?clearanceReference:String,
  permitted:Array<InsertHoleRoute>,
  allocation:MountHoleErrorAllocation
}

/** Shared rail/rack/scale drilling, in the receiver steel's coordinates.
 * Local +Z is the receiver face normal. The receiver may be a cast-in insert
 * or a separate steel member on a welded host; casting is not assumed here.
 */
class MountHoleDerivation {
  public static function derive(stock:Box3,
      material:materia.casting.InsertMaterial,
      source:MountSourceSpec,
      fastener:MountFastenerSpec):DerivedMountHoles {
    final component = source.component;
    final path = source.path;
    final fingerprint = source.fingerprint;
    final placement = source.placement;
    final connectors = source.connectors;
    final thread = fastener.thread;
    final clearance = fastener.clearanceDiameter;
    final reference = fastener.clearanceReference;
    final permitted = fastener.permitted;
    final allocation = fastener.allocation;
    if (connectors.length == 0 || path.trim() == ""
      || fingerprint.trim() == "") {
      throw "Mount holes require placed-element identity and connectors";
    }
    for (value in [stock.x, stock.y, stock.z, stock.width,
      stock.depth, stock.height]) {
      if (!Math.isFinite(value)) throw "Receiver steel must have finite dimensions";
    }
    if (stock.width <= 0 || stock.depth <= 0 || stock.height <= 0) throw "Receiver steel must have positive dimensions";
    materia.machine.design.DesignGeometry.validateFrame(placement);
    final result:DerivedMountHoles = {holes: [], requirements: [], routes: []};
    final seen:Map<String, Bool> = [];
    final choice = InsertHoles.metricThread(thread);
    final drill = F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, -1, 0, 1, 0]);
    for (name in connectors) {
      if (seen.exists(name)) throw "Duplicate element mounting connector: " + path + "/" + name;
      seen.set(name, true);
      final connector = F.compose(placement, component.connector(name).frame);
      final axis = F.transformVector(connector, 0, 1, 0);
      if (Math.abs(axis.x) > 1e-9 || Math.abs(axis.y) > 1e-9 || Math.abs(axis.z - 1)
        > 1e-9) {
        throw "Mounting connector is not outward normal to receiver steel: " + path + "/" + name;
      }
      final baseHole = InsertHoles.records(InsertHoles.tappedBlind(choice, stock.height, material))[0];
      final holeFrame = F.compose(connector, drill);
      final hole:InsertHole = {
        id: "mount-" + name,
        frame: F.withTranslation(holeFrame, holeFrame.x, holeFrame.y, stock.z + stock.height),
        diameter: baseHole.diameter,
        depth: baseHole.depth,
        extent: baseHole.extent,
        thread: baseHole.thread,
        tapDrill: baseHole.tapDrill,
        threadDepth: baseHole.threadDepth,
        clearanceDiameter: baseHole.clearanceDiameter,
        counterbore: baseHole.counterbore,
        relief: baseHole.relief,
        limits: baseHole.limits
      };
      materia.casting.InsertStages.validateServiceHole(hole, stock);
      final budget:HoleClearanceBudget = {
        boltDiameterMm: thread.majorDiameter,
        clearanceDiameterMm: clearance == null ? materia.casting.CastingInput.Unresolved("Bought-part bolt clearance")
          : materia.casting.CastingInput.Known(clearance),
        distanceFromDatumMm: Math.sqrt(hole.frame.x * hole.frame.x + hole.frame.y * hole.frame.y),
        placementOffsetMm: allocation.placementOffsetMm,
        placementAngleRad: allocation.placementAngleRad,
        assemblyAdjustmentMm: allocation.assemblyAdjustmentMm,
        cureBowMm: allocation.cureBowMm,
        machiningErrorMm: allocation.machiningErrorMm,
        pitchAccumulationMm: allocation.pitchAccumulationMm,
        requiredMarginMm: allocation.requiredMarginMm
      };
      result.requirements.push({
        holeId: hole.id,
        componentPath: path,
        componentFingerprint: fingerprint,
        connectorId: name,
        connectorFrame: connector,
        clearanceReference: reference
          == null ? materia.casting.CastingInput.CastingTextInput.Unresolved("Bought-part bolt clearance source")
          : materia.casting.CastingInput.CastingTextInput.Known(reference),
        permittedRoutes: permitted.copy(),
        budget: budget
      });
      switch HoleClearanceBudgets.choose(budget, permitted) {
        case UsePreCast(_):
          result.routes.push({holeId: hole.id, route: InsertHoleRoute.BeforeCasting});
        case UseTransfer(_), ProposeTransfer(_):
          result.routes.push({holeId: hole.id, route: InsertHoleRoute.TransferAfterCasting});
        case AwaitInputs(_), ChangeDesign(_):
      }
      result.holes.push(hole);
    }
    // Apply the same lineage/budget schema on cast and welded receivers.
    materia.casting.InsertMountHoleRequirement.InsertMountHoleRequirements.copy(result.requirements);
    return result;
  }
}
