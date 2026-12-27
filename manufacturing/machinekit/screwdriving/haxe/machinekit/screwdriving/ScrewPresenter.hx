package machinekit.screwdriving;

import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;

/** Hand-loaded single-size presenter, with a sliding escapement and a physical presence volume. */
class ScrewPresenter extends MachineAssembly {
  public final screw:SocketHeadCapScrew;

  /** Hand-loaded nests may omit the escapement; `fieldHead` keeps main's argument position. */
  public function new(screw:SocketHeadCapScrew, fieldHead:Bool = false, withEscapement:Bool = true) {
    super();
    this.screw = screw;
    addComponent("nest", new PresenterNest(screw, "SCREW-PRESENTER-NEST"));
    if (withEscapement) {
      addComponent("escapement", new PresenterGate("SCREW-PRESENTER-GATE"));
      addMateOnAxis("escapement-slide",
        "prismatic",
        "nest",
        "gate",
        "escapement",
        "mount",
        new AssemblyVector(1, 0, 0),
        0,
        {lower: 0, upper: 15, velocity: 50, effort: 10});
      exposePort("escapement", "escapement", "control");
    }
    addComponent("screw", screw);
    addMate("presented-screw", "fixed", "nest", "seat", "screw", "head");
    exposeConnector("mount", "nest", "mount");
    exposeConnector("pick", "screw", "head");
    addPresence("part-present", "nest/sense", screw.spec.headHeight + 2);
    if (fieldHead) {
      addComponent("part-present",
        new machinekit.control.DigitalSensor("presence"),
        AssemblyFrames.translation(35, 0, screw.length + 5));
      exposePort("presence", "part-present", "signal");
    }
  }
}
private class PresenterNest extends MachineComponent {
  final screw:SocketHeadCapScrew;
  static inline final BORE_FLOOR:Float = 14;
  final height:Float;

  public function new(screw:SocketHeadCapScrew, drawing:String) {
    super("CUSTOM-SCREW-PRESENTER-NEST-" + screw.designation,
      "Hand-loaded screw presenter nest",
      "aluminium 6061",
      true);
    this.screw = screw;
    height = screw.length + 15;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("gate", Mount, AssemblyFrames.translation(20, 0, 10));
    addConnector("seat", Mount, AssemblyFrames.axial(0, 0, screw.length + 15));
    addConnector("sense", Mount, AssemblyFrames.translation(0, 0, screw.length + 15));
    var radius = boreRadius();
    // Conservative solid supports outside the circular bore. Axis-aligned
    // boxes also retain the opening on the deterministic OBB backend.
    addFacet(machinekit.component.CollisionHullFacet.fromBoxes([
      [-25.0, -25.0, 0.0, 25.0, 25.0, BORE_FLOOR],
      [-25.0, -25.0, BORE_FLOOR, -radius, 25.0, height],
      [radius, -25.0, BORE_FLOOR, 25.0, 25.0, height],
      [-radius, -25.0, BORE_FLOOR, radius, -radius, height],
      [-radius, radius, BORE_FLOOR, radius, 25.0, height]
    ]));
  }
  override public function revisionFingerprint():Null<String> return machinekit.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    machinekit.component.ComponentNumberKey.encode(screw.diameter),
    machinekit.component.ComponentNumberKey.encode(screw.length)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.cutAll(b.label(b.boxBetween(-25, 25, -25, 25, 0, height), "Nest"),
      [b.cylinderZ(boreRadius(), BORE_FLOOR, height + 0.1)],
      ["Screw bore"]), "Bored nest");
  function boreRadius():Float return screw.diameter / 2 + 0.3;
}
private class PresenterGate extends MachineComponent {
  public function new(drawing:String) {
    super("CUSTOM-SCREW-PRESENTER-GATE", "Presenter escapement", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
    addPort({name: "control", kind: Signal, role: Consumer, iface: ScrewdrivingInterfaces.control(), required: true});
  }
  override public function revisionFingerprint():Null<String> return machinekit.component.BomRevision.fingerprint([
    "screw-presenter-gate",
    materialSpec(),
    "10x20x5"
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.boxBetween(-5, 5, -10, 10, 0, 5), "Gate");
}
