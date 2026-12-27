import gearkit.GearSpec;
import hobber.HobberChipTray;
import hobber.HobberSkeleton;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PrecisionRotaryAxis;
import machinekit.component.ComponentValues;
import machinekit.design.DesignRequirement;
import machinekit.hobbing.ExpandingMandrel;
import machinekit.hobbing.FlexsplineCupBlank;
import machinekit.hobbing.MandrelSleeve;
import machinekit.motion.RotaryAxisSpec;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;

class HobberTableWork extends HobberUnit {
  public final table:MachineAssembly;
  public final tableSpec:RotaryAxisSpec;
  public final mandrel:ExpandingMandrel;
  public final workOrigin:AssemblyFrame;
  public function new(skeleton:HobberSkeleton, spec:GearSpec, ?rotaryAxis:PrecisionRotaryAxis) {
    super("tableWork", skeleton);
    var installed:PrecisionRotaryAxis = rotaryAxis
      ?? new machinekit.assembly.PurchasedRotaryTable();
    table = installed.assembly();
    tableSpec = installed.specification();
    var diameter = 2 * (spec.rootRadius() - 0.6), workSeat = layout.nativeHobCentreZ - layout.nativeTableFace;
    mandrel = new ExpandingMandrel(new ComponentValues().setNumber("outside",
      diameter - FlexsplineHobber.LOADING_CLEARANCE).setNumber("radialFitGap",
      FlexsplineHobber.LOADING_CLEARANCE / 2).setNumber("pressedMargin",
      FlexsplineHobber.PRESSED_MARGIN).setNumber("workSeat",
      workSeat).setNumber("height",
      workSeat + Math.max(16, spec.faceWidth + FlexsplineHobber.PRESSED_MARGIN) + 2).setNumber("sleeveStart",
      workSeat).setNumber("sleeveLength",
      Math.max(16, spec.faceWidth + FlexsplineHobber.PRESSED_MARGIN)).setNumber("stopDiameter",
      diameter + 0.6).setBoolean("separateSleeve",
      true).setNumber("baseDiameter",
      Math.max(tableSpec.number("facePcd") + 30, diameter + 10)).setNumber("baseHeight",
      25).setNumber("baseBore",
      40).setNumber("baseBoreDepth",
      20).setNumber("basePilotDiameter",
      tableSpec.number("centeringDiameter")).setNumber("basePilotDepth",
      tableSpec.number("centeringDiameter") > 0 ? 3 : 0).setNumber("baseBoltPcd",
      tableSpec.number("facePcd")));
    workOrigin = layout.alignedAt(0, 0, heights.hobCentreZ);
    var tableBase = layout.nativeTableFace - tableSpec.number("height"), seat = layout.nativeTableSeat;
    if (tableBase
      < seat) {
      throw "Rotary-axis height exceeds reserved table well; resize foundation seat before installation";
    }
    var tableParent = "bed/tablePlate";
    if (tableBase > seat) {
      externalPart("tableAdapter",
        new machinekit.motion.PurchasedRotaryPart(new ComponentValues().setToken("variant",
        "adapter").setNumber("adapterHeight",
        tableBase - seat).setNumber("adapterOutside",
        tableSpec.number("housingDiameter"))),
        layout.alignedAt(0, 0, layout.workDatumZ + seat),
        "foundation", "bed-tablePlate", null, true);
      tableParent = "tableAdapter";
    }
    include("table", table, layout.alignedAt(0, 0, layout.workDatumZ + tableBase));
    if (tableParent == "tableAdapter") {
      fixed("table-mount", tableParent, "top", "table/" + tableSpec.mountPart,
        "mount");
    }
    else {
      externalNativeMate("table-mount", "table/" + tableSpec.mountPart, "mount", "foundation", "bed-tablePlate",
        true);
    }
    for (name in table.portNames()) {
      var port = table.port(name, "table");
      exposePort("table." + name, port.instanceId, port.portName);
    }
    fixedPart("mandrel",
      mandrel,
      layout.alignedAt(0, 0, layout.workDatumZ + layout.nativeTableFace),
      "table/" + tableSpec.workPart,
      F.alongY(-20, 0, layout.workDatumZ + layout.nativeTableFace, 0, 0, 1));
    fixedPart("mandrelSleeve",
      new MandrelSleeve(new ComponentValues().setNumber("outside",
      diameter - FlexsplineHobber.LOADING_CLEARANCE).setNumber("wall",
      mandrel.parameterNumber("sleeveWall")).setNumber("height",
      mandrel.parameterNumber("sleeveLength"))),
      layout.alignedAt(0, 0,
      layout.workDatumZ + (layout.nativeTableFace + mandrel.parameterNumber("sleeveStart"))),
      "mandrel");
    var blank = new FlexsplineCupBlank(new ComponentValues().setNumber("outside",
      2 * spec.tipRadius()).setNumber("bore",
      diameter).setNumber("bodyOutside",
      2 * spec.rootRadius()).setNumber("bandWidth",
      spec.faceWidth));
    fixedPart("blank", blank, layout.alignedAt(0, 0, heights.hobCentreZ), "mandrel");
    externalPart("chipTray",
      new HobberChipTray(new ComponentValues().setNumber("tableFaceDiameter",
      tableSpec.number("faceDiameter")).setNumber("tableHousingDiameter",
      tableSpec.number("housingDiameter")).setNumber("tableFaceHeight",
      layout.nativeTableFace).setNumber("tableSeatHeight",
      tableBase)),
      layout.inMachine(HobberChipTray.frameFor(tableBase)),
      "foundation", "bed-tablePlate");
    exposeConnector("work", "mandrel", "work");

  }

}
