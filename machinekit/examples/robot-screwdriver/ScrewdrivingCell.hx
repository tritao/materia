import RobotArm.ArmBlock;
import RobotArm.ArmTable;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Sketch;
import cadkit.modeling.Vector;
import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.milling.FixtureBlock;
import machinekit.pneumatic.VacuumGenerator;
import machinekit.screwdriving.ArmScrewdrivingTool;
import machinekit.screwdriving.FlangeBearingMount;
import machinekit.screwdriving.ScrewPresenter;
import machinekit.screwdriving.ScrewdriverBit;
import machinekit.screwdriving.TighteningController;
import machinekit.standard.DeepGrooveBearing;
import materia.assembly.AssemblyFrames;
/** Equipment cell for the SD3 flange workpiece; screws remain seated until the driving step exists. */
class ScrewdrivingCell extends MachineAssembly {
  public final work:FlangeBearingMount;
  public final tool:ArmScrewdrivingTool;
  public final arm:RobotArm;
  public final controller:TighteningController;
  public final presenter:ScrewPresenter;
  public final fieldHeads:Bool;
  public final workSeatZMm:Float;
  static inline final DATUM_STOP_WIDTH = 80.0;
  @:allow(ScrewdrivingDatumStop) static inline final DATUM_BEVEL_RUN = 60.0;
  @:allow(ScrewdrivingDatumStop) static inline final DATUM_BEVEL_DROP = 35.0;
  public function new(?bit:ScrewdriverBit,
      workX:Float = 0,
      ?bearing:DeepGrooveBearing,
      automaticSupply:Bool = false,
      blowSupply:Bool = false,
      plateEdgeMargin:Float = 10,
      fixtureHeight:Float = 15,
      presenterX:Float = 180,
      presenterY:Float = -450,
      registrationDatums:Bool = false,
      bearingFitted:Bool = true,
      fieldHeads:Bool = false,
      workSeatLiftMm:Float = 0) {
    super();
    this.fieldHeads = fieldHeads;
    if (!Math.isFinite(workSeatLiftMm) || workSeatLiftMm < 0) throw "Fixture lift must be finite and nonnegative";
    workSeatZMm = RobotArm.TABLE_TOP + workSeatLiftMm;
    work = new FlangeBearingMount(bearing == null ? DeepGrooveBearing.metric("608") : bearing,
      plateEdgeMargin,
      bearingFitted);
    var fitted = bit == null ? new ScrewdriverBit(work.flange.screw.screwDrive()) : bit;
    tool = blowSupply ? new machinekit.screwdriving.BlowFeedTool(fitted,
      work.flange.screw, 14, 18, 200, 2500) : new ArmScrewdrivingTool(fitted);
    arm = new RobotArm(false, tool);
    controller = new TighteningController();
    presenter = automaticSupply
      || blowSupply
      ? new machinekit.screwdriving.AutomaticScrewPresenter(work.flange.screw) : new ScrewPresenter(work.flange.screw,
      fieldHeads);
    group("Robot");
    include("arm", arm);
    group("Workholding");
    addComponent("table", new ArmTable(700, 400, RobotArm.TABLE_TOP), AssemblyFrames.translation(0, -520, 0));
    group("Tool services");
    addComponent("controller", controller, AssemblyFrames.translation(-800, 200, 0));
    addComponent("vacuum",
      new VacuumGenerator(60, null, machinekit.screwdriving.ScrewdrivingInterfaces.vacuum()),
      AssemblyFrames.translation(-800, 350, 0));
    group("Workholding");
    include("work", work);
    // The table constrains the tapped plate, not any screw or housing inferred from radius.
    addMemberConnector("table", "workSeat", AssemblyFrames.axial(workX, 20, workSeatZMm));
    // Included members are snapshots, so add the cell's base connector explicitly.
    addMemberConnector("work/plate", "base", AssemblyFrames.axial(0, 0, 0));
    addMate("work-mount", "fixed", "table", "workSeat", "work/plate", "base");
    if (workSeatLiftMm > 0) {
      addComponent("workSupport", new FixtureBlock(work.flange.housing.face, work.flange.housing.face, workSeatLiftMm));
      addMemberConnector("table", "supportSeat", AssemblyFrames.axial(workX, 20, RobotArm.TABLE_TOP));
      addMate("work-support-mount", "fixed", "table", "supportSeat", "workSupport", "mount");
    }
    if (!Math.isFinite(fixtureHeight)
      || fixtureHeight <= 0) throw "Screwdriving fixture stops need a positive finite height";
    var fixtureWidth = registrationDatums ? DATUM_STOP_WIDTH : 20.0;
    var stop = work.plate.width / 2 + fixtureWidth / 2 + (registrationDatums ? 10.0 : 0.0);
    for (side in [-1, 1]) {
      var name = side < 0 ? "fixtureLeft" : "fixtureRight";
      var fixture = registrationDatums ? new ScrewdrivingDatumStop(fixtureWidth,
        work.plate.width,
        fixtureHeight + workSeatLiftMm,
        "steel",
        "Fixture",
        side < 0) : new ArmBlock(fixtureWidth,
        work.plate.width,
        fixtureHeight + workSeatLiftMm,
        "steel",
        "Fixture", true);
      addComponent(name, fixture);
      addMemberConnector("table", name, AssemblyFrames.axial(workX + side * stop, 20, RobotArm.TABLE_TOP));
      addMate(name + "-mount", "fixed", "table", name, name, "base");
    }
    group("Screw supply");
    include("presenter", presenter, AssemblyFrames.translation(presenterX, presenterY, RobotArm.TABLE_TOP));
    // One cable carries distinct electrical and signal services.
    connectPorts("tool-power", "controller", "toolPower", "arm/tool/driver/body", "power");
    connectPorts("tool-cable", "controller", "tool", "arm/tool/driver/body", "control");
    connectPorts("vacuum-hose", "vacuum", "vacuum", "arm/tool/driver/body", "vacuum");
    exposePort("mains", "controller", "mains");
    exposePort("control", "controller", "control");
    exposePort("air", "vacuum", "air");
    exposePort("presenterControl", "presenter/escapement", "control");
  }
  public function readyPose():Array<Float> return [
    0.0,
    0.25,
    Math.PI / 2 - 1.4,
    0.0,
    Math.PI / 2 - 0.25 + Math.PI / 2 - 1.4,
    0.0
  ];
  /** Compose cabinet wiring after the optional primary and reserve presenters have been installed. */
  public function configureSupplies():Void {}
  public function initializeState(state:cadkit.modeling.AssemblyState):Void {
    var q = readyPose();
    for (i in 0...q.length) state.setJoint('arm/j${i+1}', q[i]);
  }
}

/** Registered examples use broad, top-accessible angled faces as explicit CAD datums. */
private class ScrewdrivingDatumStop extends ArmBlock {
  final innerX:Bool;
  public function new(width:Float, depth:Float, height:Float, material:String, name:String, innerX:Bool) {
    super(width, depth, height, material, name, true);
    if (width <= ScrewdrivingCell.DATUM_BEVEL_RUN || height <= ScrewdrivingCell.DATUM_BEVEL_DROP)
      throw "Screwdriver datum stop is too small for its chamfered reference face";
    this.innerX = innerX;
  }
  override function get_bom():machinekit.component.BomItem {
    var item = super.get_bom();
    return {
      partNumber: "WORK-FIXTURE-" + machinekit.component.Dimension.format(width) + "x"
        + machinekit.component.Dimension.format(depth) + "x" + machinekit.component.Dimension.format(height)
        + (innerX ? "-X" : "-Y"),
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }
  override public function revisionFingerprint():Null<String> {
    var parent = super.revisionFingerprint();
    if (parent == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      parent,
      '$innerX',
      machinekit.component.ComponentNumberKey.encode(ScrewdrivingCell.DATUM_BEVEL_RUN),
      machinekit.component.ComponentNumberKey.encode(ScrewdrivingCell.DATUM_BEVEL_DROP)
    ].join("|"), 1);
  }
  override public function geometry(detail:ComponentDetail = Preview):Part {
    var block = Part.box(width, depth, height);
    var plane = innerX ? new Plane(new Vector(0, depth / 2, 0), Vector.X(),
      new Vector(0, -1, 0)) : new Plane(new Vector(-width / 2, 0, 0),
      Vector.Y(),
      Vector.X());
    var run = ScrewdrivingCell.DATUM_BEVEL_RUN, drop = ScrewdrivingCell.DATUM_BEVEL_DROP;
    var points = innerX ? [
      new Vector(width / 2, height),
      new Vector(width / 2, height - drop),
      new Vector(width / 2 - run, height)
    ] : [
      new Vector(depth / 2, height),
      new Vector(depth / 2, height - drop),
      new Vector(depth / 2 - run, height)
    ];
    var sketch:Null<Sketch> = null, wedge:Null<Part> = null;
    try {
      sketch = Sketch.polygon(points, plane);
      wedge = sketch.extrude(innerX ? depth : width);
      sketch.close();
      sketch = null;
      var result = block.subtract(wedge);
      block.close();
      wedge.close();
      return result;
    } catch (error:Exception) {
      block.close();
      if (sketch != null) sketch.close();
      if (wedge != null) wedge.close();
      throw error;
    }
  }
}
