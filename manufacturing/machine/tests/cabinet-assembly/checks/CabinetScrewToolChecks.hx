import materia.assembly.AssemblyFrames;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.standard.SocketHeadCapScrew;
import materia.process.screwdriving.ScrewdrivingArtifact;

/** Native B-rep checks of the selected tool, not a vacuum performance claim. */
class CabinetScrewToolChecks {
  public static function main():Void {
    run();
    final args = std.process.Environment.arguments();
    if (args.length > 1) throw "Usage: CabinetScrewToolChecks [SCENE.mtrg]";
    if (args.length == 1) std.fs.Files.write(args[0], CabinetScrewdrivingCell.preview()).unwrap();
  }
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6, message);
  static function rejects(action:() -> Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }
  public static function run():Void {
    final product = CabinetProduct();
    final work = product.controllerMountingAssembly([1]);
    final state = AssemblyState(work.definition());
    final screw = cast(product.member("controller-screw1").component, SocketHeadCapScrew);
    final bit = ScrewdriverBit.forSocketScrew(screw, 45, 4, 0.03);
    final wide = ScrewdriverBit.forSocketScrew(screw, 45, 6, 0.03);
    final socket = AssemblyFrames.compose(state.worldPose("controller-screw1"), screw.driveFrame());
    final bitPose = AssemblyFrames.compose(socket, AssemblyFrames.inverse(bit.connector("tcp").frame));
    near(AssemblyFrames.transformPoint(bitPose, 0, 0, bit.sleeveEnd).z,
      state.worldPose("controller-screw1").z + screw.spec.headHeight,
      "The sealing nose must end at the screw head plane");
    final noseBore = bit.noseBoreRadius;
    check(noseBore != null && noseBore < screw.spec.headDiameter / 2,
      "The M3 nose needs an annular land on the screw head");
    PosedParts.scope(parts -> {
      final module = product.member("controller").component, pose = state.worldPose("controller");
      final narrowOverlap = parts.overlap(bit, bitPose, module, pose);
      final wideOverlap = parts.overlap(wide, bitPose, module, pose);
      check(narrowOverlap < 1e-3, 'The selected M3 sleeve hits the controller housing: $narrowOverlap mm3');
      check(wideOverlap > 1, 'The wider sleeve must expose the actual controller access obstruction: $wideOverlap mm3');
      final screwOverlap = parts.overlap(bit, bitPose, screw, state.worldPose("controller-screw1"));
      check(screwOverlap < 1e-3, 'The bit or rigid nose penetrates the actual screw head: $screwOverlap mm3');
      println('M3 tool CAD: narrow housing overlap $narrowOverlap mm3, wide $wideOverlap mm3, socket $screwOverlap mm3');
    });
    final authored = MutableNoseSpec(2.5, 2.75, 1.3);
    final copied = ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, authored);
    authored.boreRadius = 100;
    authored.socketDepth = 100;
    near(copied.sleeveEnd, 43.7, "Authored nose edits must not change a constructed tool");
    near(copied.noseBoreRadius ?? throw Exception("Missing nose bore radius"), 2.5,
      "Nose dimensions must be copied");
    rejects(() -> {
      ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, {boreRadius: 2.75, headRadius: 2.75, socketDepth: 1.3});
    },
      "A nose with no sealing land must be refused");
    rejects(() -> {
      ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, {boreRadius: 1, headRadius: 2.75, socketDepth: 1.3});
    },
      "A nose that blocks the hex bit must be refused");
    final legacy = ScrewdriverBit(screw.screwDrive(), 45, 6, 0.03);
    near(legacy.sleeveEnd, 37, "Legacy bit envelopes must retain their original length");
    final m6 = SocketHeadCapScrew.metric("M6", 20);
    final m6bit = ScrewdriverBit.forSocketScrew(m6, 45, null, 0.05);
    near(m6bit.sleeveEnd, 42, "The same factory must use the M6 socket depth");

    // Main assigns passive process joints by their physical carrying chain.
    // The scene/tool binding validates device references separately.
    final cell = CabinetScrewdrivingCell();
    final model = materia.cad.modeling.AssemblyModel("mm");
    cell.addTo(model, "");
    final definition = model.definition("screwdriver-ownership");
    final wiring = materia.machine.assembly.ControllerWiring.of(cell, definition);
    if (wiring == null || wiring.controllers.length != 1) throw "Screw cell needs one explicitly wired controller";
    for (id in ["arm/tool/driver/feed", "arm/tool/driver/spindle"])
      check(wiring.controllers[0].joints.contains(id), 'The carrying controller must own process joint $id');
    check(wiring.controllers[0].sensors.contains("presenter/part-present"),
      "Presenter presence must be wired to its actual controller");
    var feedIndex = -1;
    for (i in 0...definition.joints.length) {
      if (definition.joints[i].id == "arm/tool/driver/feed") {
        feedIndex = i;
        break;
      }
    }
    check(feedIndex >= 0, "Screwdriver ownership test needs its actual feed");
    final feed = definition.joints[feedIndex];
    definition.joints[feedIndex] = {
      id: "unrelated-feed",
      type: feed.type,
      role: feed.role,
      parent: feed.parent,
      parentConnector: feed.parentConnector,
      child: feed.child,
      childConnector: feed.childConnector,
      axis: feed.axis,
      limits: feed.limits,
      defaultValue: feed.defaultValue,
      closureTolerance: feed.closureTolerance,
      driven: feed.driven,
      includePath: feed.includePath,
      passive: feed.passive,
      stop: feed.stop,
      biasForce: feed.biasForce
    };
    final renamed = materia.machine.assembly.ControllerWiring.of(cell, definition);
    if (renamed == null) throw "Renamed physical process joint lost its carrying controller";
    check(renamed.controllers[0].joints.contains("unrelated-feed")
      && !renamed.controllers[0].joints.contains("arm/tool/driver/feed"),
      "Physical process ownership must follow the actual joint rather than its name prefix");
    final scene = CabinetScrewdrivingCell.scene();
    final robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length == 0) throw "Tool binding test needs its actual robot tools";
    final firstTool = robotTools[0];
    final capacity = ScrewdrivingArtifact.screwdriver(firstTool);
    if (capacity == null) throw "Tool binding test needs its actual screwdriver packet";
    final badScrewdriver:materia.process.screwdriving.ScrewdrivingSceneTypes.SceneArtifactScrewdriver = {
      bit: capacity.bit,
      bitMember: capacity.bitMember,
      directionChannel: capacity.directionChannel,
      programChannel: capacity.programChannel,
      vacuumChannel: capacity.vacuumChannel,
      feedJoint: "missing-feed",
      spindleJoint: capacity.spindleJoint,
      strokeEncoder: capacity.strokeEncoder,
      maxTorque: capacity.maxTorque,
      maxSpeed: capacity.maxSpeed,
      strokeMm: capacity.strokeMm,
      springRate: capacity.springRate
    };
    final badTools = robotTools.copy();
    badTools[0] = {
      kind: firstTool.kind,
      controller: firstTool.controller,
      members: firstTool.members,
      contact: firstTool.contact,
      channel: firstTool.channel,
      sensor: firstTool.sensor,
      gripper: firstTool.gripper,
      torch: firstTool.torch,
      extensions: [ScrewdrivingArtifact.screwdriverExtension(badScrewdriver)]
    };
    final badScene:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: badTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing
    };
    rejects(() -> {
      ScrewdrivingArtifact.validate(badScene);
    },
      "Exported screwdriver binding must reject an absent process joint");
    println("Screwdriver process ownership: actual mounting chain and wired presence passed.");
  }
}

private class MutableNoseSpec {
  public function new(public var boreRadius:Float, public var headRadius:Float, public var socketDepth:Float) {}
}
