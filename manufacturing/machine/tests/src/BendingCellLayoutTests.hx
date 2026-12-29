import BendingCell;
import BendingPartPlan;
import BendingVacuumTool;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.robotics.CobotClass;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.sheetmetal.ir.SceneArtifactBend;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactPressBending;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactRegrip;
import materia.cad.sheetmetal.ir.SceneArtifactSheet;
import materia.cad.sheetmetal.ir.SceneBending;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.wire.JsonWire;

/** Actual assembly connectors verify the trial cell's support interfaces and process reference frames. */
class BendingCellLayoutTests {
  public static function main():Void run();

  public static function run():Void {
    final part = BendingPartPlan(1);
    final cell = BendingCell(part, Reach1300, 450, 550);
    cell.addStock(SheetGrip(part.sheet.walls()[0].id, Vec2(9, 9), false));
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition("bending-cell-layout"));
    state.checkClosures();
    final stock = state.worldConnector(cell.stockSeat.occurrence, cell.stockSeat.connector);
    final outfeed = state.worldConnector(cell.outfeedSeat.occurrence, cell.outfeedSeat.connector);
    position(stock, -650, -500, 800, "source stock seat retains the accepted handling placement");
    position(outfeed, 950, -500, 800, "narrow outfeed retains the accepted handling placement");
    position(state.worldPose("blank"), stock.x, stock.y, stock.z, "stock comes from its support seat");
    if (cell.baseFromPress.translation().sub(Vec3(0, 0.550, -0.450)).norm() > 1e-9
      || cell.baseFromPress.rotation().angularDistance(Quat.identity()) > 1e-7) {
      throw "Solved cell placements changed the accepted press-to-arm transform";
    }
    final origin = transform(state.worldConnector(cell.pressFrame.occurrence, cell.pressFrame.connector));
    if (origin.translation().sub(cell.cellFromPress.translation()).norm() > 1e-9
      || origin.rotation().angularDistance(cell.cellFromPress.rotation()) > 1e-7) {
      throw "The press process frame disagrees with its actual installed assembly";
    }
    final tool = cell.arm.tool;
    if (tool == null || tool.primaryFrame == null) throw "Cell layout lost its tool";
    final contact = tool.workingFrameReference(tool.primaryFrame);
    final tcp = transform(state.worldConnector("arm/tool/" + contact.instanceId, contact.connectorName));
    final grip = transform(state.worldConnector(cell.bendToolFrame.occurrence, cell.bendToolFrame.connector))
      .compose(BendingVacuumTool.gripFromTcp());
    if (grip.translation().sub(tcp.translation()).norm() > 1e-9
      || grip.rotation().angularDistance(tcp.rotation()) > 1e-7) {
      throw "The sheet grip datum must preserve the mounted tool's declared contact transform";
    }
    final encoded = JsonWire.encode(cell.bendingRecord());
    final restored:SceneArtifactPressBending = JsonWire.decode<SceneArtifactPressBending>(encoded).unwrap();
    if (restored.frame.occurrence != cell.pressFrame.occurrence || restored.frame.connector != cell.pressFrame.connector
      || restored.carrier != cell.pressCarrier || restored.stations.length != part.press.toolLayout.stations().length) {
      throw "The typed press binding lost its process frame, carrier or installed stations";
    }
    for (station in restored.stations) {
      final installed = part.press.toolLayout.stations();
      final matches = [for (item in installed) if (item.id == station.id) item];
      if (matches.length != 1) throw "The process binding names no unique installed station";
      final tooling = matches[0].processTooling();
      if (station.tooling.punchId != tooling.punchId || station.tooling.dieId != tooling.dieId)
        throw "The process binding changed the installed punch or die identity";
    }
    checkSavedReferences(cell, part, restored);
    for (joint in model.definition("bending-cell-layout").joints) {
      if (!joint.id.contains("top-leg")) continue;
      final parent = state.worldConnector(joint.parent, joint.parentConnector);
      final child = state.worldConnector(joint.child, joint.childConnector);
      if (transform(parent).translation().sub(transform(child).translation()).norm() > 1e-9)
        throw 'Support interface "${joint.id}" does not meet at its physical top and leg';
      final leg = state.worldPose(joint.child);
      if (Math.abs(leg.z) > 1e-6 || transform(leg).rotation().angularDistance(Quat.identity()) > 1e-7)
        throw 'Support leg "${joint.child}" is not vertical with its foot on the floor';
    }
    println("Bending cell support interfaces and process frames passed");
  }

  static function checkSavedReferences(cell:BendingCell,
      part:BendingPartPlan,
      binding:SceneArtifactPressBending):Void {
    final members = cell.components();
    function validatePress():Void SceneBending.validatePress(binding,
      at -> cell.hasMemberConnector(at.occurrence, at.connector),
      id -> [for (member in members) if (member.id == id) member].length == 1);
    validatePress();
    final stock:SceneArtifactSheet = {
      occurrence: "blank",
      graph: SheetDefinitionCodec.describe(part.sheet),
      initialAngles: [],
      maximumErrorMm: 0.05
    };
    final bend:SceneArtifactBend = {
      stock: "blank",
      bend: part.sheet.bends()[0].id,
      programStep: 0,
      orientation: {faceAUp: true, reverse: false, bedCenterMm: 0},
      grip: {wall: part.sheet.walls()[0].id, xMm: 9, yMm: 9, faceA: false, rotation: 0},
      registrationAxis: [0, 1, 0],
      registrationEntry: [0, 0, 0],
      withdrawalTranslation: [0, -0.05, 0.02],
      control: {
        creepSpeedMetresPerSecond: 0.001,
        maximumCreepMetres: 0.003,
        phaseTimeoutSeconds: 90,
        gain: 20,
        maximumLinearSpeed: 0.1,
        maximumAngularSpeed: 0.5,
        maximumFollowDeviationMetres: 0.001,
        registrationDistanceMetres: 0.00005,
        registrationAngleRadians: 0.0001
      }
    };
    SceneBending.validateBend(bend, stock, 1);
    bend.registrationEntry = [0, 0];
    rejected("incomplete registration entry", () -> SceneBending.validateBend(bend, stock, 1),
      "three press-frame coordinates");
    bend.registrationEntry = [0, 0, 0];
    final regrip:SceneArtifactRegrip = {stock: bend.stock, grip: bend.grip, toolFrame: cell.bendToolFrame};
    SceneBending.validateRegrip(regrip, stock);
    bend.stock = "missing";
    rejected("unknown stock", () -> SceneBending.validateBend(bend, stock, 1), "stock identity");
    bend.stock = "blank";
    final wall = bend.grip.wall;
    bend.grip.wall = 0;
    rejected("unknown wall", () -> SceneBending.validateRegrip(regrip, stock), "stock wall");
    bend.grip.wall = wall;
    bend.programStep = 1;
    rejected("unknown program step", () -> SceneBending.validateBend(bend, stock, 1), "program step");
    bend.programStep = 0;
    stock.graph.rips.push(bend.bend);
    rejected("ripped bend", () -> SceneBending.validateBend(bend, stock, 1), "ripped bend");
    stock.graph.rips = [];
    bend.registrationAxis = [0, 0, 0];
    rejected("zero creep direction", () -> SceneBending.validateBend(bend, stock, 1), "unit length");
    bend.registrationAxis = [0, 1, 0];
    bend.control.gain = 0;
    rejected("zero follow gain", () -> SceneBending.validateBend(bend, stock, 1), "follow gain");
    bend.control.gain = 20;
    final shoulder = binding.stations[0].tooling.shoulderRadius;
    binding.stations[0].tooling.shoulderRadius = -1;
    rejected("invalid installed die contact", validatePress, "shoulder radius");
    binding.stations[0].tooling.shoulderRadius = shoulder;
    binding.stations.push(binding.stations[0]);
    rejected("repeated station", validatePress, "identity is missing or repeated");
    _ = binding.stations.pop();
    validatePress();
    SceneBending.validateBend(bend, stock, 1);
  }

  static function rejected(label:String, action:() -> Void, reason:String):Void {
    var observed:Null<String> = null;
    try action() catch (failure:Exception) observed = '$failure';
    if (observed == null || !observed.contains(reason))
      throw 'Saved bending $label did not produce its named diagnosis: $observed';
  }

  static function position(frame:AssemblyFrame, x:Float, y:Float, z:Float, message:String):Void {
    if (Math.abs(frame.x - x) > 1e-6 || Math.abs(frame.y - y) > 1e-6 || Math.abs(frame.z - z) > 1e-6)
      throw message;
  }

  static function transform(frame:AssemblyFrame):Transform3 return Transform3.from(Vec3(frame.x * 0.001,
    frame.y * 0.001, frame.z * 0.001), Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
