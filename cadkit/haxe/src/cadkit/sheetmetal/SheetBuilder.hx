package cadkit.sheetmetal;

import cadkit.modeling.Location;

/** A sheet authored in code: its ids come from its own ledger, as a document chain's come from its base feature. */
class SheetBuilder {
  public final sheet:Sheet;
  final identities:SheetIdentityLedger;

  public function new(material:SheetMaterial, ?placement:Location) {
    sheet = new Sheet(material, placement);
    identities = new SheetIdentityLedger();
  }

  /** Reserve the next wall or bend identity, for operations such as `SheetFlange.add` that derive a new graph. */
  public function nextWall():Int {
    return identities.reserveWalls("builder", 1)[0];
  }

  public function nextBend():Int {
    return identities.reserveBends("builder", 1)[0];
  }

  public function wall(outline:WallOutline):Wall {
    return sheet.addWall(nextWall(), outline);
  }

  public function bend(wallA:Int, edgeA:WallEdge, wallB:Int, edgeB:WallEdge, angle:Float, radius:Float):Bend {
    return sheet.addBend(nextBend(), wallA, edgeA, wallB, edgeB, angle, radius);
  }

  /** Add an edge-to-edge rectangular wall; dimensions are straight leg and bend radius. */
  public function flange(parent:Wall, edge:Int, leg:Float, angle:Float, radius:Float = SheetDemoParts.RADIUS):Wall {
    var width = parent.outline.segment(0, edge).length();
    var child = wall(WallOutline.rectangle(leg, width));
    var joined = bend(parent.id, new WallEdge(edge), child.id, new WallEdge(3), angle, radius);
    return child;
  }
}
