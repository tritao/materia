package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.RobotFlange;
import materia.machine.standard.SocketHeadCapScrew;

/** Custom receiving envelope and local tube route; external dress-pack routing is commissioned separately. */
class BlowFeedTool extends ArmScrewdrivingTool {
  public function new(bit:ScrewdriverBit,
      public final screw:SocketHeadCapScrew,
      public final innerDiameter:Float,
      public final outerDiameter:Float,
      public final minimumBendRadius:Float,
      public final externalTubeLength:Float) {
    if (screw == null || bit == null
      || !bit.matches(screw.screwDrive())) {
      throw "Blow-feed tooling needs the actual compatible screw drive";
    }
    for (value in [innerDiameter, outerDiameter, minimumBendRadius, externalTubeLength]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Blow-feed tube dimensions must be finite and positive";
      }
    }
    final gap = (innerDiameter - screw.spec.headDiameter) / 2;
    final span = screw.length + screw.spec.headHeight;
    if (externalTubeLength <= 2 * Math.PI * minimumBendRadius || gap <= 0
      || outerDiameter <= innerDiameter || innerDiameter / 2 <= bit.sleeveRadius || minimumBendRadius <= span / 2
      || minimumBendRadius - Math.sqrt(minimumBendRadius * minimumBendRadius - span * span / 4)
      > gap) {
      throw "Blow-feed tube cannot clear the commissioned screw envelope, sleeve or rigid-span bend";
    }
    super(bit);
  }
  override public function build(flange:RobotFlange):EndEffector {
    final result = super.build(flange);
    final nose = ReceivingNose(screw, innerDiameter, outerDiameter);
    result.addComponent("receiver", nose);
    final spindlePoses = spindle.solvedPoses();
    final slide = spindlePoses.get("slide");
    final carrier = spindlePoses.get("carrier");
    if (slide == null || carrier == null) throw "Blow-feed receiver cannot resolve the fitted slide and carrier poses";
    final tcp = AssemblyFrames.compose(carrier, spindle.memberConnectorFrame("carrier", "tcp"));
    final receiverMount = AssemblyFrames.compose(AssemblyFrames.inverse(slide),
      AssemblyFrames.compose(tcp, AssemblyFrames.inverse(nose.connector("receipt").frame)));
    // The named receipt datum meets the fitted bit TCP, including the slide's end connector offset.
    result.addMemberConnector("driver/slide", "receiverMount", receiverMount);
    result.addMate("receiver-mount", "fixed", "driver/slide", "receiverMount", "receiver", "mount");
    // This straight local section is carried by the non-rotating feed slide.
    result.addComponent("feedTube",
      materia.machine.fluid.pneumatic.RoutedHose("CUSTOM-SCREW-FEED-TUBE",
      [Vector(50, 0, -100), Vector(50, 0, 10)],
      outerDiameter,
      innerDiameter,
      0.08,
      {serviceKind: materia.machine.component.PortKind.ScrewFeed}));
    result.addMate("tube-mount", "fixed", "receiver", "mount", "feedTube", "mount");
    result.connectPorts("tube-to-nose", "feedTube", "output", "receiver", "feed");
    result.addPresence("screw-receipt", "receiver/receipt", screw.spec.headHeight + 4);
    result.exposePort("screwFeed", "feedTube", "input");
    return result;
  }
  override public function expose(arm:MachineAssembly):Void {
    super.expose(arm);
    arm.exposePort("screwFeed", "tool/feedTube", "input");
  }
}
private class ReceivingNose extends MachineComponent {
  public function new(screw:SocketHeadCapScrew, final inner:Float, final outer:Float) {
    super("CUSTOM-BLOW-FEED-NOSE-" + screw.designation, "Receiving nosepiece", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
    addConnector("receipt", Mount, AssemblyFrames.translation(0, 0, 20));
    addConnector("inlet", Mount, AssemblyFrames.translation(50, 0, 10));
    addPort({name: "feed", kind: ScrewFeed, role: Consumer, iface: PushIn(outer), required: true, connector: "inlet"});
    final r = inner / 2;
    final o = outer / 2;
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([
      [-o, -o, 0.0, -r, o, 12.0],
      [r, -o, 0.0, o, o, 12.0],
      [-r, -o, 0.0, r, -r, 12.0],
      [-r, r, 0.0, r, o, 12.0],
      [o, -o, 0.0, 58.0, o, 12.0]
    ]));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final x0 = 29 - outer / 4 - (58 + outer / 2) / 2;
    final body = b.label(b.boxBetween(x0, x0 + 58 + outer / 2, -outer / 2, outer / 2, 0, 12), "Nose");
    return b.label(b.cutAll(body, [b.cylinderZ(inner / 2, -0.1, 12.1)], ["Receipt bore"]), "Bored nose");
  }
}
