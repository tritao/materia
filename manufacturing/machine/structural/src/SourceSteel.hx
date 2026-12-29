package materia.machine.structural;

import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

/**
 * The placed source steel a candidate insert is checked against (`InsertAnchorGeometry.checkSourceClearance`): each
 * neighbouring insert's blank fused with its anchor hardware, at its pose, with its bounds. A sizing loop tries many
 * candidates against the same neighbours, and most are settled by the bounds alone: each neighbour's bounds are taken
 * when it is added (its blank's and its screws' boxes carried to the pose, which contain the fused solid), and its solid
 * is built the first time a candidate comes near it, then kept. The solids are native and belong to this object: close
 * it when the loop is done.
 */
class SourceSteel implements std.Disposable {
  public final rows:Array<CastInsertPlacement> = [];
  final solids:Array<Null<Part>> = [];
  final bounds:Array<PartBox> = [];
  /** Anchor screws by recipe: neighbours repeat a few screw sizes, so each solid is built once. */
  final screws = PosedParts();

  public function new(rows:Array<CastInsertPlacement>) {
    try {
      for (row in rows) add(row);
    } catch (error:Exception) {
      close();
      throw error;
    }
  }

  /** A neighbour placed after construction, such as a lifting insert just chosen. */
  public function add(row:CastInsertPlacement):Void {
    final blank = materia.machine.structural.InsertBodies.part(row.part.bodySpec());
    var own:PartBox;
    {
      defer blank.close();
      own = PosedParts.carried(PosedParts.boxOf(blank), row.pose);
    }
    for (hardware in InsertAnchorGeometry.components(row.part.insertSpec())) {
      final screw = screws.box(hardware.part, materia.assembly.AssemblyFrames.compose(row.pose, hardware.pose));
      own = PartBox(Math.min(own.minX, screw.minX), Math.min(own.minY, screw.minY),
        Math.min(own.minZ, screw.minZ), Math.max(own.maxX, screw.maxX), Math.max(own.maxY, screw.maxY),
        Math.max(own.maxZ, screw.maxZ));
    }
    rows.push(row);
    solids.push(null);
    bounds.push(own);
  }

  function build(row:CastInsertPlacement):Part {
    final owned:Array<Part> = [];
    function own(part:Part):Part {
      owned.push(part);
      return part;
    }
    var placed:Part;
    {
      defer {
        for (part in owned) part.close();
      }
      final blanks = [
        own(materia.machine.component.PartRecordings
          .evaluate(b -> b.placeFrame(materia.machine.structural.InsertBodies.record(b,
          row.part.bodySpec()), row.pose)))
      ];
      for (hardware in InsertAnchorGeometry.components(row.part.insertSpec())) {
        final screw = own(screws.posed(hardware.part,
          materia.assembly.AssemblyFrames.compose(row.pose, hardware.pose)));
        screw.shape.setThreadedFaces([]);
        blanks.push(screw);
      }
      placed = Part.fuseAll(blanks);
    }
    return placed;
  }

  /** Neighbour `index` (as in `rows`), placed: kept by this object, do not close it. */
  public function solid(index:Int):Part {
    var known = solids[index];
    if (known == null) {
      known = build(rows[index]);
      solids[index] = known;
    }
    return known;
  }

  /** Bounds containing `solid(index)`, including its anchor hardware. */
  public function box(index:Int):PartBox return bounds[index];

  public function close():Void {
    for (part in solids) part?.close();
    solids.truncate(0);
    screws.close();
  }

  public function dispose():Void {
    close();
  }
}
