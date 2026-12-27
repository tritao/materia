import cadkit.modeling.AssemblyState;
import machinekit.assembly.PosedParts;
import machinekit.screwdriving.ScrewdriverBit;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** Native B-rep checks of the selected tool, not a vacuum performance claim. */
class CabinetScrewToolChecks {
  public static function main():Void {
    run();
    var args = std.process.Environment.arguments();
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
    var product = new CabinetProduct(), work = product.controllerMountingAssembly([1]);
    var state = new AssemblyState(work.definition());
    var screw = cast(product.member("controller-screw1").component, SocketHeadCapScrew);
    var bit = ScrewdriverBit.forSocketScrew(screw, 45, 4, 0.03);
    var wide = ScrewdriverBit.forSocketScrew(screw, 45, 6, 0.03);
    var socket = AssemblyFrames.compose(state.worldPose("controller-screw1"), screw.driveFrame());
    var bitPose = AssemblyFrames.compose(socket, AssemblyFrames.inverse(bit.connector("tcp").frame));
    near(AssemblyFrames.transformPoint(bitPose, 0, 0, bit.sleeveEnd).z,
      state.worldPose("controller-screw1").z + screw.spec.headHeight,
      "The sealing nose must end at the screw head plane");
    var noseBore = bit.noseBoreRadius;
    check(noseBore != null && noseBore < screw.spec.headDiameter / 2,
      "The M3 nose needs an annular land on the screw head");
    PosedParts.scope(parts -> {
      var module = product.member("controller").component, pose = state.worldPose("controller");
      var narrowOverlap = parts.overlap(bit, bitPose, module, pose);
      var wideOverlap = parts.overlap(wide, bitPose, module, pose);
      check(narrowOverlap < 1e-3, 'The selected M3 sleeve hits the controller housing: $narrowOverlap mm3');
      check(wideOverlap > 1, 'The wider sleeve must expose the actual controller access obstruction: $wideOverlap mm3');
      var screwOverlap = parts.overlap(bit, bitPose, screw, state.worldPose("controller-screw1"));
      check(screwOverlap < 1e-3, 'The bit or rigid nose penetrates the actual screw head: $screwOverlap mm3');
      println('M3 tool CAD: narrow housing overlap $narrowOverlap mm3, wide $wideOverlap mm3, socket $screwOverlap mm3');
    });
    var authored = new MutableNoseSpec(2.5, 2.75, 1.3);
    var copied = new ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, authored);
    authored.boreRadius = 100;
    authored.socketDepth = 100;
    near(copied.sleeveEnd, 43.7, "Authored nose edits must not change a constructed tool");
    near(copied.noseBoreRadius ?? throw new Exception("Missing nose bore radius"), 2.5,
      "Nose dimensions must be copied");
    rejects(() -> {
      new ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, {boreRadius: 2.75, headRadius: 2.75, socketDepth: 1.3});
    },
      "A nose with no sealing land must be refused");
    rejects(() -> {
      new ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, {boreRadius: 1, headRadius: 2.75, socketDepth: 1.3});
    },
      "A nose that blocks the hex bit must be refused");
    var legacy = new ScrewdriverBit(screw.screwDrive(), 45, 6, 0.03);
    near(legacy.sleeveEnd, 37, "Legacy bit envelopes must retain their original length");
    var m6 = SocketHeadCapScrew.metric("M6", 20), m6bit = ScrewdriverBit.forSocketScrew(m6, 45, null, 0.05);
    near(m6bit.sleeveEnd, 42, "The same factory must use the M6 socket depth");

    // Main assigns passive process joints by their physical carrying chain.
    // The scene/tool binding validates device references separately.
    var cell = new CabinetScrewdrivingCell(), model = new cadkit.modeling.AssemblyModel("mm");
    cell.addTo(model, "");
    var definition = model.definition("screwdriver-ownership");
    var wiring = machinekit.assembly.ControllerWiring.of(cell, definition);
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
    var feed = definition.joints[feedIndex];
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
    var renamed = machinekit.assembly.ControllerWiring.of(cell, definition);
    if (renamed == null) throw "Renamed physical process joint lost its carrying controller";
    check(renamed.controllers[0].joints.contains("unrelated-feed")
      && !renamed.controllers[0].joints.contains("arm/tool/driver/feed"),
      "Physical process ownership must follow the actual joint rather than its name prefix");
    var scene = CabinetScrewdrivingCell.scene();
    var robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length == 0) throw "Tool binding test needs its actual robot tools";
    var firstTool = robotTools[0];
    var capacity = firstTool.screwdriver;
    if (capacity == null) throw "Tool binding test needs its actual screwdriver packet";
    var badScrewdriver:materia.project.SceneArtifact.SceneArtifactScrewdriver = {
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
    var badTools = robotTools.copy();
    badTools[0] = {
      kind: firstTool.kind,
      controller: firstTool.controller,
      members: firstTool.members,
      contact: firstTool.contact,
      channel: firstTool.channel,
      sensor: firstTool.sensor,
      gripper: firstTool.gripper,
      torch: firstTool.torch,
      screwdriver: badScrewdriver,
      suction: firstTool.suction,
      suctionContacts: firstTool.suctionContacts
    };
    var badScene:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: scene.sheets,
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
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    rejects(() -> {
      materia.project.SceneArtifact.encode(badScene);
    },
      "Exported screwdriver binding must reject an absent process joint");
    println("Screwdriver process ownership: actual mounting chain and wired presence passed.");
  }
}

private class MutableNoseSpec {
  public var boreRadius:Float;
  public var headRadius:Float;
  public var socketDepth:Float;
  public function new(boreRadius:Float, headRadius:Float, socketDepth:Float) {
    this.boreRadius = boreRadius;
    this.headRadius = headRadius;
    this.socketDepth = socketDepth;
  }
}
