import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.PartNumbers;
import machinekit.milling.MillPanel;
import materia.assembly.AssemblyFrames;

/** Fabricated stock support with a clear underside and seats on its actual top plate. */
class BendingSupportTable extends MachineAssembly {
  public static inline final TOP_THICKNESS:Float = 10;
  public static inline final LEG_SIZE:Float = 40;
  public final width:Float;
  public final depth:Float;
  public final height:Float;

  /** Dimensions and the stock-origin seat are table-local millimetres. */
  public function new(width:Float, depth:Float, height:Float, seatX:Float, seatY:Float) {
    super();
    if (!Math.isFinite(width + depth + height + seatX + seatY) || width <= 0 || depth <= 0 || height <= TOP_THICKNESS
      || Math.abs(seatX) > width / 2 || Math.abs(seatY) > depth / 2) {
      throw "Bending support needs positive dimensions and a stock seat on its top plate";
    }
    this.width = width;
    this.depth = depth;
    this.height = height;
    group("Support table");
    var legHeight = height - TOP_THICKNESS;
    addComponent("top", new BendingTableTop(width, depth, TOP_THICKNESS, seatX, seatY),
      AssemblyFrames.translation(0, 0, legHeight));
    var legWidth = Math.min(LEG_SIZE, width), legDepth = Math.min(LEG_SIZE, depth);
    var centres:Array<{x:Float, y:Float}> = [];
    // A narrow outfeed supports the root wall while the bent flange overhangs it.
    if (width < 2 * LEG_SIZE || depth < 2 * LEG_SIZE) centres.push({x: 0.0, y: 0.0});
    else for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        centres.push({
          x: x * (width - legWidth) / 2,
          y: y * (depth - legDepth) / 2
        });
      }
    }
    for (i in 0...centres.length) {
      var point = centres[i], id = 'leg${i + 1}', seat = 'legSeat${i + 1}';
      addComponent(id, new MillPanel(legWidth, legDepth, legHeight), AssemblyFrames.translation(point.x, point.y, 0));
      addMemberConnector("top", seat, AssemblyFrames.axial(point.x, point.y, 0));
      addMate('top-$id', "fixed", "top", seat, id, "top");
    }
  }
}

/** The stock-origin seat belongs to this top plate, including its location in the part identity. */
private class BendingTableTop extends MachineComponent {
  final width:Float;
  final depth:Float;
  final thickness:Float;

  public function new(width:Float, depth:Float, thickness:Float, seatX:Float, seatY:Float) {
    super(PartNumbers.bounded('BENDING-TOP-${width}x${depth}x${thickness}-SEAT-${seatX}-${seatY}'),
      "Stock support top plate", "steel", true);
    this.width = width;
    this.depth = depth;
    this.thickness = thickness;
    addConnector("seat", Mount, AssemblyFrames.translation(seatX, seatY, thickness));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, thickness), "top");
}
