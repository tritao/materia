package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.standard.SocketHeadCapScrew;

/** Custom bowl/track equipment; dimensions are explicit design assumptions, not vendor specifications. */
class ScrewBowlFeeder extends MachineAssembly {
  public final trackGap:Float;
  public final guideHeight:Float;
  public final source:String = "Custom SD9 bowl and track design; no vendor performance or dimensional claim";
  public function new(public final screw:SocketHeadCapScrew,
      public final bowlDiameter:Float = 120,
      bowlHeight:Float = 60,
      trackLength:Float = 115,
      clearance:Float = 0.5) {
    if (screw == null
      || !Math.isFinite(clearance) || clearance <= 0 || clearance >= (screw.spec.headDiameter - screw.diameter) / 2
      || !Math.isFinite(bowlDiameter) || bowlDiameter < 4 * screw.spec.headDiameter || !Math.isFinite(bowlHeight)
      || bowlHeight <= screw.length + screw.spec.headHeight || !Math.isFinite(trackLength) || trackLength <= screw.spec
      .headDiameter) {
      throw "Bowl tooling needs a compatible cap-screw recipe, head-supported track and positive envelope";
    }
    super();
    trackGap = screw.diameter + 2 * clearance;
    guideHeight = screw.spec.headHeight + clearance;
    addComponent("drive", FeederSolid("Vibration drive", 80, 80, 15));
    addComponent("bowl", FeederBowl(bowlDiameter, bowlHeight), AssemblyFrames.translation(0, 0, 15));
    final railWidth = 8.0;
    final headSeat = 15 + bowlHeight;
    final drop = bowlHeight - screw.length;
    final tilt = -Math.atan2(drop, trackLength);
    final distance = Math.sqrt(trackLength * trackLength + drop * drop);
    final qx = Math.sin(tilt / 2);
    final qw = Math.cos(tilt / 2);
    final centerY = bowlDiameter / 2 + trackLength / 2;
    final centerZ = headSeat - drop / 2;
    for (side in [-1, 1]) {
      addComponent(side < 0 ? "trackLeft" : "trackRight",
        FeederSolid("Head-supported guide rail", railWidth, distance, 8),
        AssemblyFrame(side * (trackGap + railWidth) / 2, centerY + 8 * Math.sin(tilt), centerZ - 8 * Math.cos(tilt),
        qx, 0, 0, qw));
    }
    addComponent("cover",
      FeederSolid("Single-layer track guide", trackGap + 2 * railWidth, distance, 3),
      AssemblyFrame(0, centerY - guideHeight * Math.sin(tilt), centerZ + guideHeight * Math.cos(tilt), qx, 0, 0,
      qw));
    exposeConnector("mount", "drive", "mount");
    addMemberConnector("trackLeft", "outlet", AssemblyFrames.translation((trackGap + railWidth) / 2, distance / 2, 8));
    exposeConnector("outlet", "trackLeft", "outlet");
    exposePort("control", "drive", "control");
  }
}
private class FeederSolid extends MachineComponent {
  public function new(label:String, final width:Float, final length:Float, final height:Float) {
    super(materia.machine.component.PartNumbers.bounded('CUSTOM-FEEDER-$label-$width-$length-$height'), label, "steel",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
    addPort({name: "control", kind: Signal, role: Consumer, iface: ScrewFeederInterfaces.control(), required: false});
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0, height), "Body");
}
private class FeederBowl extends MachineComponent {
  public function new(final diameter:Float, final height:Float) {
    super(materia.machine.component.PartNumbers.bounded('CUSTOM-FEEDER-BOWL-$diameter-$height'), "Bulk screw bowl",
      "steel",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Make("welding and machining")));
    final radius = diameter / 2;
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes([
      [-radius, -radius, 0.0, radius, radius, 4.0],
      [-radius, -radius, 4.0, -radius + 3, radius, height],
      [radius - 3, -radius, 4.0, radius, radius, height],
      [-radius + 3, -radius, 4.0, radius - 3, -radius + 3, height],
      [-radius + 3, radius - 3, 4.0, radius - 3, radius, height]
    ]));
    addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.cutAll(b.label(b.cylinderZ(diameter / 2, 0, height), "Bowl"),
      [b.cylinderZ(diameter / 2 - 3, 4, height + 0.1)], ["Hollow"]),
      "Hollow bowl");
}
