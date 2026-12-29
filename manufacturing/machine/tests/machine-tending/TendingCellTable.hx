import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.structural.TSlotTable;

/** Two reusable extrusion tables supporting the tray banks. */
class TendingCellTable extends MachineAssembly {
  public static inline final TOP_THICKNESS:Float = 10;
  public static inline final LEG_SIZE:Float = 40;
  public final tables:Array<TSlotTable> = [];

  public function new(public final bankWidth:Float, public final depth:Float, public final topHeight:Float,
      public final bankOffsetX:Float) {
    super();
    if (!Math.isFinite(bankOffsetX) || bankOffsetX <= bankWidth / 2) throw "Table banks must be separate";
    group("Support tables");
    for (bank in [-1, 1]) {
      // Expand outwards from the central robot corridor and forward from the rear
      // top edge. Only the low base extends; the tray and upright locations stay fixed.
      final baseWidth = Math.max(bankWidth, Math.ceil(topHeight * 0.7 / 10) * 10);
      final baseDepth = Math.max(depth, Math.ceil(topHeight * 0.65 / 10) * 10);
      final table = TSlotTable(bankWidth,
        depth,
        topHeight,
        "HFS5-4040",
        {
          topThickness: TOP_THICKNESS,
          frontInset: 100,
          footHeight: 30,
          lowerRailHeight: 220,
          rearBrace: true,
          footprint: {
            width: baseWidth,
            depth: baseDepth,
            offsetX: bank * (baseWidth - bankWidth) / 2,
            offsetY: (depth - baseDepth) / 2
          }
        });
      tables.push(table);
      include(bank < 0 ? "left-table" : "right-table", table, AssemblyFrames.translation(bank * bankOffsetX, 0, 0));
    }
  }

  public function collisionPieces():Array<{id:String, frame:AssemblyFrame, vertices:Array<Float>}> {
    final result = [];
    for (i in 0...tables.length) {
      for (piece in tables[i].collisionPieces()) {
        final bank = i == 0 ? -1 : 1;
        result.push({
          id: (bank < 0 ? "left-table/" : "right-table/") + piece.id,
          frame: AssemblyFrames.compose(AssemblyFrames.translation(bank * bankOffsetX, 0, 0), piece.frame),
          vertices: piece.vertices
        });
      }
    }
    return result;
  }
}
