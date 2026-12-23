import machinekit.gantry.Gantry;
import machinekit.gantry.GantrySpec;
import machinekit.gantry.GantrySpec.GantryDrive;
import machinekit.gantry.GantrySpec.GantryHead;
import machinekit.transmission.TimingBeltProfile;
import machinekit.robotics.RobotFlange;
import machinekit.robotics.SuctionTool;
import machinekit.component.MachineComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.Solids;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import materia.assembly.AssemblyFrames;

/** Six cartons move from the infeed to a two-row pallet pattern. */
class GantryPicker extends Gantry {
  public static inline var TABLE_TOP:Float = 200;
  public static inline var PAD_HEIGHT:Float = 10;
  public static inline var BOX_WIDTH:Float = 70;
  public static inline var BOX_HEIGHT:Float = 50;
  public static inline var BOX_COUNT:Int = 6;
  public final tool:SuctionTool;

  public function new(?headKind:GantryHead = GantryHead.None) {
    var belt:GantryDrive = Belt(TimingBeltProfile.GT2, 20, 9);
    var driveBus = headKind
      == GantryHead.None ? new machinekit.power.DcVoltage(24) : machinekit.motion.ServoMotor.LOW_VOLTAGE_BUS;
    // The suction tool projects in front of the slide. Keep the front crossbar
    // beyond its vertical sweep, including the guide's homing overtravel.
    // A rotating carton needs its diagonal reach, preserving the original
    // clearance to the Z switch mount during turns at the home height.
    super(new GantrySpec(1500,
      1000,
      500,
      belt,
      belt,
      belt,
      true,
      "MGN12C",
      23,
      "HFS5-4040",
      "HFS5-4040",
      false,
      headKind,
      0.5,
      driveBus,
      16,
      200,
      100,
      50,
      headKind == GantryHead.None ? 60 : 60 + BOX_WIDTH * (Math.sqrt(2) - 1) / 2), "GPK");
    var flange:RobotFlange = head == null ? new RobotFlange(50) : head.flange;
    tool = new SuctionTool(flange);
    if (head == null && component("flange").designation != flange.designation) throw "Gantry flange mismatch";
    group("Vacuum grip");
    include("tool", tool);
    var output = connector("toolFlange");
    addMate("tool-mount", "fixed", output.instanceId, output.connectorName, "tool/plate", "robot");
    exposeConnector("toolContact", "tool/cup", "contact");
    exposePort("compressedAir", "tool/ejector", "air");
    group("Material handling");
    addComponent("infeed", new PickerTable(400, 300, TABLE_TOP), AssemblyFrames.translation(250, 200, 0));
    addComponent("palletTable", new PickerTable(500, 350, TABLE_TOP), AssemblyFrames.translation(1100, 650, 0));
    var pad = new PickerBlock(90, 90, PAD_HEIGHT, "rubber", "seat");
    var box = new PickerBlock(BOX_WIDTH, BOX_WIDTH, BOX_HEIGHT, "birch plywood", "carton");
    for (index in 0...BOX_COUNT) {
      var column = index % 3, row = (index / 3).toInt();
      addComponent("box" + index,
        box,
        AssemblyFrames.translation(150 + 100 * column, 150 + 100 * row, TABLE_TOP + PAD_HEIGHT));
      addComponent("infeedSeat" + index,
        pad,
        AssemblyFrames.translation(150 + 100 * column, 150 + 100 * row, TABLE_TOP));
      addComponent("slot" + index, pad, AssemblyFrames.translation(1000 + 100 * column, 600 + 100 * row, TABLE_TOP));
    }
  }
}

/** Table top and four physically connected legs; all dimensions are authored assumptions. */
class PickerTable extends MachineComponent {
  final width:Float;
  final depth:Float;
  final height:Float;
  public function new(width:Float, depth:Float, height:Float) {
    super("PICKER-TABLE-" + Dimension.format(width) + "x" + Dimension.format(depth) + "x" + Dimension.format(height),
      "Gantry picker table",
      "steel",
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, width),
      machinekit.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, null, depth),
      machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, height),
      machinekit.component.Procurement.ProcurementCodec.choice("material", "steel")
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
  }
  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    var inputs = ["PickerTable", materialSpec(), number(width), number(depth), number(height)];
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part {
    return Solids.building([], owned -> {
      var parts:Array<Part> = [];
      var top = Part.box(width, depth, 20);
      owned.push(top);
      var slab = top.translated(new Vector(0, 0, height - 20));
      owned.push(slab);
      top.close();
      parts.push(slab);
      for (sx in [-1, 1]) for (sy in [-1, 1]) {
        var leg = Part.box(30, 30, height - 20);
        owned.push(leg);
        var placed = leg.translated(new Vector(sx * (width / 2 - 30), sy * (depth / 2 - 30), 0));
        owned.push(placed);
        leg.close();
        parts.push(placed);
      }
      return Solids.union(parts);
    });
  }
}

/** Carton or landing pad, standing on local Z=0 with its grasp/seat at the top. */
class PickerBlock extends MachineComponent {
  final width:Float;
  final depth:Float;
  final height:Float;
  public function new(width:Float, depth:Float, height:Float, material:String, name:String) {
    super("PICKER-" + name + "-" + Dimension.format(width) + "x" + Dimension.format(depth) + "x"
      + Dimension.format(height),
      name,
      material,
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    addFacet(new machinekit.component.ProcurementIntent(NotSupplied));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", machinekit.component.ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", machinekit.component.ConnectorRole.Mount, AssemblyFrames.axial(0, 0, height));
  }
  override function get_bom():machinekit.component.BomItem {
    var item = super.get_bom();
    return {
      partNumber: "PICKER-" + description.toUpperCase().replace(" ", "-") + "-"
        + Dimension.format(width) + "x" + Dimension.format(depth) + "x" + Dimension.format(height),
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
    return machinekit.component.BomRevision.fingerprint([
      materialSpec(),
      machinekit.component.ComponentNumberKey.encode(width),
      machinekit.component.ComponentNumberKey.encode(depth),
      machinekit.component.ComponentNumberKey.encode(height)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part return Part.box(width, depth, height);
}
