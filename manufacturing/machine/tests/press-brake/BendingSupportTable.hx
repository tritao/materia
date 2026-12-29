import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartNumbers;
import materia.machine.milling.MillPanel;

/** Fabricated stock support with a clear underside and seats on its actual top plate. */
class BendingSupportTable extends MachineAssembly {
  public static inline final TOP_THICKNESS:Float = 10;
  public static inline final LEG_SIZE:Float = 40;

  /** Dimensions and the stock-origin seat are table-local millimetres. */
  public function new(public final width:Float, public final depth:Float, public final height:Float, seatX:Float,
      seatY:Float) {
    super();
    if (!Math.isFinite(width + depth + height + seatX + seatY) || width <= 0 || depth <= 0 || height <= TOP_THICKNESS
      || Math.abs(seatX) > width / 2 || Math.abs(seatY) > depth / 2) {
      throw "Bending support needs positive dimensions and a stock seat on its top plate";
    }
    group("Support table");
    final legHeight = height - TOP_THICKNESS;
    addComponent("top", BendingTableTop(width, depth, TOP_THICKNESS, seatX, seatY),
      AssemblyFrames.translation(0, 0, legHeight));
    final legWidth = Math.min(LEG_SIZE, width);
    final legDepth = Math.min(LEG_SIZE, depth);
    final centres:Array<{x:Float, y:Float}> = [];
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
      final point = centres[i];
      final id = 'leg${i + 1}';
      final seat = 'legSeat${i + 1}';
      addComponent(id, MillPanel(legWidth, legDepth, legHeight), AssemblyFrames.translation(point.x, point.y, 0));
      addMemberConnector("top", seat, AssemblyFrames.axial(point.x, point.y, 0));
      addMate('top-$id', "fixed", "top", seat, id, "top");
    }
  }
}

/** The stock-origin seat belongs to this top plate, including its location in the part identity. */
private class BendingTableTop extends MachineComponent {

  public function new(final width:Float, final depth:Float, final thickness:Float, seatX:Float, seatY:Float) {
    super(PartNumbers.bounded('BENDING-TOP-${width}x${depth}x${thickness}-SEAT-${seatX}-${seatY}'),
      "Stock support top plate", "steel", true);
    addConnector("seat", Mount, AssemblyFrames.translation(seatX, seatY, thickness));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, thickness), "top");
}
