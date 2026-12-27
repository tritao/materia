import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.milling.MillPanel;
import machinekit.vision.FiducialMarker;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;

typedef PartTraySlot = {
  var name:String;
  var row:Int;
  var column:Int;
  var frame:AssemblyFrame;
}
typedef PartTrayPlaceTarget = {
  var occurrence:String;
  var connector:String;
}
typedef PartTrayCollisionPiece = {
  var id:String;
  var frame:AssemblyFrame;
  var width:Float;
  var depth:Float;
  var height:Float;
}

/**
 * A fixed grid tray built from separate seat rails and chamfered corner pads. When `firstMarkerId >= 0`,
 * it sits on a base plate that also carries four fiducial markers beyond the rails' ends, one at each corner,
 * for a camera to register the tray by; the base plate's top face is z = 0 of the rails.
 */
class PartTray extends MachineAssembly {
  public static inline final EDGE_MARGIN:Float = 20;
  /** The base plate under the rails and markers. */
  public static inline final BASE_THICKNESS:Float = 3;
  public static inline final BASE:String = "base";
  /** ArUco 4x4_50 markers, 20 mm with their border; their labels add a one-cell quiet zone. */
  public static inline final MARKER_DICTIONARY:Int = 1;
  public static inline final MARKER_MM:Float = 20;
  /** Gap between the rails' ends and a marker label. */
  public static inline final MARKER_GAP:Float = 4;
  public static inline final PAD_HEIGHT:Float = 6;
  public static inline final RAIL_HEIGHT:Float = 8;
  public static inline final SEAT_Z:Float = PAD_HEIGHT + RAIL_HEIGHT;
  public static inline final PAD_EDGE_WIDTH:Float = 12;
  public static inline final PAD_EDGE_DEPTH:Float = 1.5;
  public static inline final PAD_CHAMFER:Float = 1;

  public final rows:Int;
  public final columns:Int;
  public final partWidth:Float;
  public final partDepth:Float;
  public final pitchX:Float;
  public final pitchY:Float;
  /** Distinct pocket datums can share pad geometry when several stock sizes coexist. */
  public final seatConnector:String;
  public final width:Float;
  public final depth:Float;
  /** The base plate's footprint: the rails' frame plus a marker label and its gap at each end when marked. */
  public final footprintWidth:Float;
  public final footprintDepth:Float;
  /** The marker ids, corner by corner: (-x, -y), (+x, -y), (-x, +y), (+x, +y). Empty when unmarked. */
  public final markerIds:Array<Int>;
  final pieces:Array<PartTrayCollisionPiece> = [];

  public function new(rows:Int,
      columns:Int,
      partWidth:Float,
      partDepth:Float,
      pitchX:Float,
      pitchY:Float,
      firstMarkerId:Int = -1,
      seatConnector:String = "seat") {
    super();
    if (firstMarkerId >= 0 && firstMarkerId + 4 > 50)
      throw "Part tray markers need four ids of the 4x4_50 dictionary";
    if (rows < 1 || columns < 1 || !positive(partWidth) || !positive(partDepth)
      || !positive(pitchX) || !positive(pitchY) || pitchX < partWidth + PAD_EDGE_WIDTH || pitchY < partDepth
      + PAD_EDGE_DEPTH) {
      throw 'Part tray ${rows}x${columns} needs positive stock sizes and room for its chamfered seats';
    }
    if (seatConnector == null || seatConnector.trim() == "") throw "Tray seat needs a named connector";
    this.seatConnector = seatConnector;
    this.rows = rows;
    this.columns = columns;
    this.partWidth = partWidth;
    this.partDepth = partDepth;
    this.pitchX = pitchX;
    this.pitchY = pitchY;
    width = (columns - 1) * pitchX + partWidth + 2 * EDGE_MARGIN;
    depth = (rows - 1) * pitchY + partDepth + 2 * EDGE_MARGIN;
    if (firstMarkerId >= 0) {
      var label = new FiducialMarker(MARKER_DICTIONARY, firstMarkerId, MARKER_MM).sideMm();
      footprintWidth = width + 2 * (MARKER_GAP + label);
      footprintDepth = depth;
      markerIds = [for (index in 0...4) firstMarkerId + index];
      group("Parts storage");
      addBox(BASE, footprintWidth, footprintDepth, BASE_THICKNESS, 0, 0, -BASE_THICKNESS);
      for (index in 0...4) {
        var side = index % 2 == 0 ? -1 : 1, end = index < 2 ? -1 : 1;
        var marker = new FiducialMarker(MARKER_DICTIONARY, markerIds[index], MARKER_MM);
        var frame = AssemblyFrames.translation(side * (width / 2 + MARKER_GAP + label / 2),
          end * (depth / 2 - label / 2),
          0);
        addComponent(markerOccurrence(index), marker, frame);
        pieces.push({id: markerOccurrence(index), frame: frame, width: label, depth: label,
          height: marker.thicknessMm});
      }
    } else {
      footprintWidth = width;
      footprintDepth = depth;
      markerIds = [];
      group("Parts storage");
    }

    // The cross rails carry the four small seat pads in each pocket. The outer
    // rails tie the rows together into a rigid frame. Every piece remains a
    // separate convex collision body so the fingers can enter the seat.
    for (row in 0...rows) {
      var slotY = (row - (rows - 1) * 0.5) * pitchY;
      for (side in [-1, 1]) {
        var railY = slotY + side * (partDepth * 0.5 - PAD_EDGE_DEPTH * 0.5);
        addBox('rail-r$row-$side', width, PAD_EDGE_DEPTH, RAIL_HEIGHT, 0, railY, 0);
      }
    }
    for (side in [-1, 1]) {
      addBox('side-rail-$side',
        PAD_EDGE_WIDTH,
        depth,
        RAIL_HEIGHT,
        side * (width * 0.5 - PAD_EDGE_WIDTH * 0.5),
        0,
        0);
    }
    for (row in 0...rows) {
      for (column in 0...columns) {
        var slotX = (column - (columns - 1) * 0.5) * pitchX;
        var slotY = (row - (rows - 1) * 0.5) * pitchY;
        var padMember:Null<String> = null;
        for (sideX in [-1, 1]) {
          for (sideY in [-1, 1]) {
            var x = slotX + sideX * (partWidth * 0.5 - PAD_EDGE_WIDTH * 0.5);
            var y = slotY + sideY * (partDepth * 0.5 - PAD_EDGE_DEPTH * 0.5);
            var id = 'seat-r$row-c$column-x$sideX-y$sideY';
            addPad(id, x, y);
            if (sideX == -1 && sideY == -1) padMember = id;
          }
        }
        var member = padMember;
        if (member == null) throw 'Part tray slot $row-$column has no datum pad';
        var name = slot(row, column);
        addMemberConnector(member,
          seatConnector,
          new AssemblyFrame(partWidth * 0.5 - PAD_EDGE_WIDTH * 0.5, partDepth * 0.5 - PAD_EDGE_DEPTH * 0.5, PAD_HEIGHT,
          0,
          0, 0, 1));
        exposeConnector(name, member, seatConnector);
      }
    }
  }

  /** The occurrence of the marker at corner `index` (see `markerIds`). */
  public static function markerOccurrence(index:Int):String return 'marker$index';

  public function slot(row:Int, column:Int):String {
    if (row < 0 || row >= rows
      || column < 0 || column >= columns) {
      throw 'Part tray slot $row-$column is outside ${rows}x${columns}';
    }
    return 'slot-$row-$column';
  }

  /** The fixed datum pad that carries this pocket's seat connector. */
  public function placeTarget(row:Int, column:Int):PartTrayPlaceTarget {
    slot(row, column);
    return {occurrence: 'seat-r$row-c$column-x-1-y-1', connector: seatConnector};
  }

  /** Blank bottom datum at the top of the four chamfered support pads. */
  public function seat(row:Int, column:Int):AssemblyFrame {
    slot(row, column);
    return new AssemblyFrame((column - (columns - 1) * 0.5) * pitchX, (row - (rows - 1) * 0.5) * pitchY, SEAT_Z, 0, 0,
      0, 1);
  }

  public function seatFrames():Array<PartTraySlot> {
    var result:Array<PartTraySlot> = [];
    for (row in 0...rows) {
      for (column in 0...columns) {
        result.push({
          name: slot(row, column),
          row: row,
          column: column,
          frame: seat(row, column)
        });
      }
    }
    return result;
  }

  /** Outer corners of the four marker labels on their printed plane, in the tray's frame (mm). */
  public function markerFootprintCorners():Array<{x:Float, y:Float, z:Float}> {
    var z = new FiducialMarker(MARKER_DICTIONARY, markerIds.length == 0 ? 0 : markerIds[0], MARKER_MM).thicknessMm;
    return [for (x in [-footprintWidth / 2, footprintWidth / 2]) for (y in [-footprintDepth / 2, footprintDepth / 2])
      {x: x, y: y, z: z}];
  }

  /** The four top corners of each marker label, in tray coordinates (mm). */
  public function markerLabelCorners():Array<Array<Float>> {
    var labels = [for (index in 0...4) markerOccurrence(index)], result:Array<Array<Float>> = [];
    for (piece in pieces) {
      if (labels.contains(piece.id)) {
        for (x in [-piece.width / 2, piece.width / 2]) {
          for (y in [-piece.depth / 2, piece.depth / 2]) {
            var point = AssemblyFrames.transformPoint(piece.frame, x, y, piece.height);
            result.push([point.x, point.y, point.z]);
          }
        }
      }
    }
    return result;
  }

  /** Exact convex box hulls for the independent rail and seat members, in tray coordinates. */
  public function collisionPieces():Array<{id:String, frame:AssemblyFrame,
    vertices:Array<Float>}> return [for (piece in pieces) {
      var vertices:Array<Float> = [];
      for (x in [-piece.width * 0.5, piece.width * 0.5]) {
        for (y in [-piece.depth * 0.5, piece.depth * 0.5]) {
          for (z in [
            0.0,
            piece.height
          ]) {
            vertices.push(x);
            vertices.push(y);
            vertices.push(z);
          }
        }
      }
      {
        id: piece.id, frame: piece.frame, vertices: vertices
      };
    }];

  public function collisionFrames():ReadonlyArray<PartTrayCollisionPiece> return pieces;

  function addBox(id:String, boxWidth:Float, boxDepth:Float, boxHeight:Float, x:Float, y:Float, z:Float):Void {
    var frame = AssemblyFrames.translation(x, y, z);
    addComponent(id, new MillPanel(boxWidth, boxDepth, boxHeight, "steel"), frame);
    pieces.push({id: id, frame: frame, width: boxWidth, depth: boxDepth, height: boxHeight});
  }

  function addPad(id:String, x:Float, y:Float):Void {
    var frame = AssemblyFrames.translation(x, y, RAIL_HEIGHT);
    addComponent(id, new PartTraySeatPad(PAD_EDGE_WIDTH, PAD_EDGE_DEPTH, PAD_HEIGHT, PAD_CHAMFER), frame);
    pieces.push({id: id, frame: frame, width: PAD_EDGE_WIDTH, depth: PAD_EDGE_DEPTH, height: PAD_HEIGHT});
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
}

/** A shallow chamfered seat land with its own convex envelope for contact and clearance. */
class PartTraySeatPad extends MachineComponent {
  final width:Float;
  final depth:Float;
  final height:Float;
  final chamfer:Float;

  public function new(width:Float, depth:Float, height:Float, chamfer:Float) {
    super('Tray seat pad ${width}x${depth}x${height}', "Chamfered blank seat land", "steel", true);
    if (!(width > 2 * chamfer)
      || !(depth > 0) || !(height > chamfer)) {
      throw "Tray seat chamfer must fit inside its pad";
    }
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.chamfer = chamfer;
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    // The loft is a convex eight-vertex solid. Preserve the exact seat datum
    // rather than adding a mesh-hull offset at intended stock contact.
    var vertices:Array<Float> = [];
    for (z in [0.0, height]) {
      for (x in [-1.0, 1.0]) {
        for (y in [-1.0, 1.0]) {
          vertices.push(x * (z == 0 ? width : width - 2 * chamfer) * 0.5);
          vertices.push(y * depth * 0.5);
          vertices.push(z);
        }
      }
    }
    addFacet(new machinekit.component.CollisionHullFacet([vertices]));
  }

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function section(z:Float, x:Float, y:Float):cadkit.parametric.Feature {
      var hx = x * 0.5, hy = y * 0.5;
      return b.wire(b.polygon([
        new cadkit.modeling.Vector(-hx, -hy),
        new cadkit.modeling.Vector(hx, -hy),
        new cadkit.modeling.Vector(hx, hy),
        new cadkit.modeling.Vector(-hx, hy)
      ],
        new cadkit.modeling.Plane(new cadkit.modeling.Vector(0, 0, z), cadkit.modeling.Vector.X(),
        cadkit.modeling.Vector.Z())));
    }
    return b.label(b.loft([section(0, width, depth), section(height, width - 2 * chamfer, depth)], true), "Seat pad");
  }
}

class PartTrayChecks {
  public static function run():Void {
    var tray = new PartTray(2, 3, 60, 60, 80, 80, 0);
    if (tray.width != 260 || tray.depth != 180 || tray.connectorNames().length != 6 || tray.collisionPieces().length
      != 35) {
      throw 'Part tray frame, seats or separate collision pieces changed: ${tray.width}x${tray.depth}, '
        + '${tray.connectorNames().length} seats, ${tray.collisionPieces().length} bodies';
    }
    var first = tray.seat(0, 0), last = tray.seat(1, 2);
    if (first.x != -80 || first.y != -40 || first.z != 14 || last.x != 80
      || last.y != 40 || last.z != 14) {
      throw 'Part tray seat datums do not follow the configured grid: $first / $last';
    }
    for (piece in tray.collisionPieces()) {
      if (piece.vertices.length
        != 24) {
        throw 'Part tray piece "${piece.id}" is not an independent convex box';
      }
    }
    var unmarked = new PartTray(2, 3, 60, 60, 80, 80);
    if (unmarked.collisionPieces().length != 30) throw "Unmarked part tray lost its 30 rail/seat bodies";
    var rejected = false;
    try new PartTray(2, 2, 60, 60, 71, 80, 0) catch (_:Exception) rejected = true;
    if (!rejected) throw "Part tray accepted overlapping seat frames";
  }
}
