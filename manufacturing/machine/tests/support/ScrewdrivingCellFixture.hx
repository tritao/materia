package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.milling.FixtureBlock;
import materia.machine.screwdriving.ArmScrewdrivingTool;
import materia.machine.screwdriving.FlangeBearingMount;
import materia.machine.screwdriving.ScrewPresenter;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.screwdriving.TighteningController;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.testing.RobotArmFixture.ArmBlock;
import materia.machine.testing.RobotArmFixture.ArmTable;

/** Optional overrides for constructing a `ScrewdrivingCellFixture`. */
typedef ScrewdrivingCellFixtureOptions = {
  ?bit:ScrewdriverBit,
  ?workX:Float,
  ?bearing:DeepGrooveBearing,
  ?automaticSupply:Bool,
  ?blowSupply:Bool,
  ?plateEdgeMargin:Float,
  ?fixtureHeight:Float,
  ?presenterX:Float,
  ?presenterY:Float,
  ?registrationDatums:Bool,
  ?bearingFitted:Bool,
  ?fieldHeads:Bool,
  ?workSeatLiftMm:Float
}

/** Equipment cell fixture for the SD3 flange workpiece; screws remain seated until the driving step exists. */
class ScrewdrivingCellFixture extends MachineAssembly {
  public final work:FlangeBearingMount;
  public final tool:ArmScrewdrivingTool;
  public final arm:RobotArmFixture;
  public final controller:TighteningController;
  public final presenter:ScrewPresenter;
  public final workSeatZMm:Float;
  public final fieldHeads:Bool;
  static inline final DATUM_STOP_WIDTH = 80.0;
  public static inline final DATUM_BEVEL_RUN = 60.0;
  public static inline final DATUM_BEVEL_DROP = 35.0;

  public function new(?options:ScrewdrivingCellFixtureOptions) {
    super();
    final bit = options?.bit;
    final workX = options?.workX ?? 0.0;
    final bearing = options?.bearing;
    final automaticSupply = options?.automaticSupply ?? false;
    final blowSupply = options?.blowSupply ?? false;
    final plateEdgeMargin = options?.plateEdgeMargin ?? 10.0;
    final fixtureHeight = options?.fixtureHeight ?? 15.0;
    final presenterX = options?.presenterX ?? 180.0;
    final presenterY = options?.presenterY ?? -450.0;
    final registrationDatums = options?.registrationDatums ?? false;
    final bearingFitted = options?.bearingFitted ?? true;
    final fieldHeads = options?.fieldHeads ?? false;
    final workSeatLiftMm = options?.workSeatLiftMm ?? 0.0;
    this.fieldHeads = fieldHeads;
    if (!Math.isFinite(workSeatLiftMm) || workSeatLiftMm < 0) throw "Fixture lift must be finite and nonnegative";
    workSeatZMm = RobotArmFixture.TABLE_TOP + workSeatLiftMm;
    work = FlangeBearingMount(bearing ?? DeepGrooveBearing.metric("608"),
      plateEdgeMargin,
      bearingFitted);
    final fitted = bit ?? ScrewdriverBit(work.flange.screw.screwDrive());
    tool = blowSupply ? materia.machine.screwdriving.BlowFeedTool(fitted,
      work.flange.screw, 14, 18, 200, 2500) : ArmScrewdrivingTool(fitted);
    arm = RobotArmFixture(false, tool);
    controller = TighteningController();
    presenter = (automaticSupply
      || blowSupply)
      ? materia.machine.screwdriving.AutomaticScrewPresenter(work.flange.screw) : ScrewPresenter(work.flange.screw,
      fieldHeads);
    group("Robot");
    include("arm", arm);
    group("Workholding");
    addComponent("table", ArmTable(700, 400, RobotArmFixture.TABLE_TOP), AssemblyFrames.translation(0, -520, 0));
    group("Tool services");
    addComponent("controller", controller, AssemblyFrames.translation(-800, 200, 0));
    addComponent("vacuum",
      VacuumGenerator(60, null, materia.machine.screwdriving.ScrewdrivingInterfaces.vacuum()),
      AssemblyFrames.translation(-800, 350, 0));
    group("Workholding");
    include("work", work);
    addMemberConnector("table", "workSeat", AssemblyFrames.axial(workX, 20, workSeatZMm));
    addMemberConnector("work/plate", "base", AssemblyFrames.axial(0, 0, 0));
    addMate("work-mount", "fixed", "table", "workSeat", "work/plate", "base");
    if (workSeatLiftMm > 0) {
      addComponent("workSupport", FixtureBlock(work.flange.housing.face, work.flange.housing.face, workSeatLiftMm));
      addMemberConnector("table", "supportSeat", AssemblyFrames.axial(workX, 20, RobotArmFixture.TABLE_TOP));
      addMate("work-support-mount", "fixed", "table", "supportSeat", "workSupport", "mount");
    }
    if (!Math.isFinite(fixtureHeight)
      || fixtureHeight <= 0) {
      throw "Screwdriving fixture stops need a positive finite height";
    }
    final fixtureWidth = registrationDatums ? DATUM_STOP_WIDTH : 20.0;
    final stop = work.plate.width / 2 + fixtureWidth / 2 + (registrationDatums ? 10.0 : 0.0);
    for (side in [-1, 1]) {
      final name = side < 0 ? "fixtureLeft" : "fixtureRight";
      final fixture = registrationDatums ? ScrewdrivingDatumStop(fixtureWidth,
        work.plate.width,
        fixtureHeight + workSeatLiftMm,
        "steel",
        "Fixture",
        side < 0) : ArmBlock(fixtureWidth,
        work.plate.width,
        fixtureHeight + workSeatLiftMm,
        "steel",
        "Fixture", true);
      addComponent(name, fixture);
      addMemberConnector("table", name, AssemblyFrames.axial(workX + side * stop, 20, RobotArmFixture.TABLE_TOP));
      addMate(name + "-mount", "fixed", "table", name, name, "base");
    }
    group("Screw supply");
    include("presenter", presenter, AssemblyFrames.translation(presenterX, presenterY, RobotArmFixture.TABLE_TOP));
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

  public function configureSupplies():Void {}

  public function initializeState(state:materia.cad.modeling.AssemblyState):Void {
    final q = readyPose();
    for (i in 0...q.length) state.setJoint('arm/j${i + 1}', q[i]);
  }
}

/** Registered examples use broad, top-accessible angled faces as explicit CAD datums. */
private class ScrewdrivingDatumStop extends ArmBlock {
  public function new(width:Float, depth:Float, height:Float, material:String, name:String, final innerX:Bool) {
    super(width, depth, height, material, name, true);
    if (width <= ScrewdrivingCellFixture.DATUM_BEVEL_RUN || height <= ScrewdrivingCellFixture.DATUM_BEVEL_DROP)
      throw "Screwdriver datum stop is too small for its chamfered reference face";
  }
  override function get_bom():materia.machine.component.BomItem {
    final item = super.get_bom();
    return {
      partNumber: "WORK-FIXTURE-" + materia.machine.component.Dimension.format(width) + "x"
        + materia.machine.component.Dimension.format(depth) + "x" + materia.machine.component.Dimension.format(height)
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
    final parent = super.revisionFingerprint();
    if (parent == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      parent,
      '$innerX',
      materia.machine.component.ComponentNumberKey.encode(ScrewdrivingCellFixture.DATUM_BEVEL_RUN),
      materia.machine.component.ComponentNumberKey.encode(ScrewdrivingCellFixture.DATUM_BEVEL_DROP)
    ].join("|"), 1);
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final block = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Block");
    if (detail == Envelope) return block;
    final plane = innerX ? Plane(Vector(0, depth / 2, 0), Vector.X(),
      Vector(0, -1, 0)) : Plane(Vector(-width / 2, 0, 0),
      Vector.Y(),
      Vector.X());
    final run = ScrewdrivingCellFixture.DATUM_BEVEL_RUN;
    final drop = ScrewdrivingCellFixture.DATUM_BEVEL_DROP;
    final points = innerX ? [
      Vector(width / 2, height),
      Vector(width / 2, height - drop),
      Vector(width / 2 - run, height)
    ] : [
      Vector(depth / 2, height),
      Vector(depth / 2, height - drop),
      Vector(depth / 2 - run, height)
    ];
    final wedge = b.label(b.extrude(b.polygon(points, plane), innerX ? depth : width), "Bevel");
    return b.label(b.subtract(block, wedge), "Datum stop");
  }
}
