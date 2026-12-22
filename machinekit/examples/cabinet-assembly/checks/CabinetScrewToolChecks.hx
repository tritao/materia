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
  static function rejects(action:Void->Void, message:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, message);
  }
  public static function run():Void {
    var product = new CabinetProduct(), work = product.controllerMountingAssembly([1]);
    var state = new AssemblyState(work.definition());
    var screw:SocketHeadCapScrew = cast product.member("controller-screw1").component;
    var bit = ScrewdriverBit.forSocketScrew(screw, 45, 4, 0.03);
    var wide = ScrewdriverBit.forSocketScrew(screw, 45, 6, 0.03);
    var socket = AssemblyFrames.compose(state.worldPose("controller-screw1"), screw.driveFrame());
    var bitPose = AssemblyFrames.compose(socket, AssemblyFrames.inverse(bit.connector("tcp").frame));
    near(AssemblyFrames.transformPoint(bitPose, 0, 0, bit.sleeveEnd).z,
      state.worldPose("controller-screw1").z + screw.spec.headHeight,
      "The sealing nose must end at the screw head plane");
    check((cast bit.noseBoreRadius:Float) < screw.spec.headDiameter / 2,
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
    var authored = {boreRadius: 2.5, headRadius: 2.75, socketDepth: 1.3};
    var copied = new ScrewdriverBit(screw.screwDrive(), 45, 4, 0.03, authored);
    authored.boreRadius = 100;
    authored.socketDepth = 100;
    near(copied.sleeveEnd, 43.7, "Authored nose edits must not change a constructed tool");
    near(cast copied.noseBoreRadius, 2.5, "Nose dimensions must be copied");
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
      check(wiring.controllers[0].joints.indexOf(id) >= 0, 'The carrying controller must own process joint $id');
    check(wiring.controllers[0].sensors.indexOf("presenter/part-present") >= 0,
      "Presenter presence must be wired to its actual controller");
    var feeds = [for (joint in definition.joints) if (joint.id == "arm/tool/driver/feed") joint];
    check(feeds.length == 1, "Screwdriver ownership test needs its actual feed");
    feeds[0].id = "unrelated-feed";
    var renamed = machinekit.assembly.ControllerWiring.of(cell, definition);
    if (renamed == null) throw "Renamed physical process joint lost its carrying controller";
    check(renamed.controllers[0].joints.indexOf("unrelated-feed") >= 0
      && renamed.controllers[0].joints.indexOf("arm/tool/driver/feed") < 0,
      "Physical process ownership must follow the actual joint rather than its name prefix");
    var scene = CabinetScrewdrivingCell.scene();
    var robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length == 0) throw "Tool binding test needs its actual robot tools";
    var capacity = robotTools[0].screwdriver;
    if (capacity == null) throw "Tool binding test needs its actual screwdriver packet";
    capacity.feedJoint = "missing-feed";
    rejects(() -> {
      materia.project.SceneArtifact.encode(scene);
    },
      "Exported screwdriver binding must reject an absent process joint");
    println("Screwdriver process ownership: actual mounting chain and wired presence passed.");
  }
}
