package materia.bim.core;

struct FrameFixing {
  public final id:String;
  public final frame:String;
  public final rim:String;
  public final target:String;
  public final mode:String;
}

struct Storey {
  public final id:String;
  public final label:String;
  public final elevation:Int;
  public final height:Int;
  public final clearHeight:Int;
  public final spaces:Array<Space>;
  public final boundaries:Array<Boundary>;
  public final slabs:Array<Slab>;
  public final walls:Array<Wall>;
  public final polygons:Array<PolygonRoom> = [];
  public final ceilings:Array<Slab> = [];

  public final frameFixings:Array<FrameFixing> = [];
  public final decks:Array<ExteriorDeck> = [];

  public function horizontalPanels():Array<Slab> return ceilings.length == 0 ? slabs : slabs.concat(ceilings);

  public function openingHosts():Array<{id:String, openings:Array<Opening>}> {
    final result = [for (wall in walls) {id: wall.id, openings: wall.openings}];
    for (room in polygons) {
      for (part in room.parts) {
        if (!part.floor) {
          result.push({
            id: part.start.id,
            openings: part.openings
          });
        }
      }
    }
    return result;
  }

  public function perimeters():Result<Array<Perimeter>, String> return Perimeter.trace(boundaries);

  public function wallNetwork():WallNetwork return WallNetwork(walls);

  public function areaM2():Float {
    var area = 0.0;
    for (space in spaces) area += space.areaM2();
    for (p in polygons) area += p.areaM2;
    return area;
  }

  public function boundaryMetres(shared:Bool):Float {
    var total = 0.0;
    for (edge in boundaries) {
      if ((edge.neighbor != null) == shared) total += edge.lengthMm();
    }
    return total / 1000.0;
  }
}
