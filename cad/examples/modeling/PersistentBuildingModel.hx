import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.PlaceFeature;

/** Geometry and placement of a single building wall. */
private typedef WallSpec = {
  name:String,
  width:Float,
  depth:Float,
  height:Float,
  x:Float,
  y:Float
}

/** Small multi-output model demonstrating identity independently of regenerated geometry. */
class PersistentBuildingModel {
  public final document:Document;
  public final walls:Array<Element>;
  public final slab:Element;
  private final wallBoxes:Array<BlockFeature>;

  public function new() {
    document = Document();
    walls = [];
    wallBoxes = [];
    addWall(document, walls, wallBoxes, {name: "North wall", width: 8000, depth: 200, height: 3000, x: 0, y: 5800});
    addWall(document, walls, wallBoxes, {name: "South wall", width: 8000, depth: 200, height: 3000, x: 0, y: 0});
    addWall(document, walls, wallBoxes, {name: "East wall", width: 200, depth: 5600, height: 3000, x: 7800, y: 200});
    addWall(document, walls, wallBoxes, {name: "West wall", width: 200, depth: 5600, height: 3000, x: 0, y: 200});
    final slabBox = document.add(BlockFeature.corner(8000, 6000, 200));
    slab = document.createElement("Ground slab", slabBox);
    document.setOutput(slabBox);
    document.recompute();
  }

  private static function addWall(document:Document,
      walls:Array<Element>,
      wallBoxes:Array<BlockFeature>,
      spec:WallSpec):Void {
    final box = document.add(BlockFeature.corner(spec.width, spec.depth, spec.height));
    final positioned:Feature = document.add(PlaceFeature.offset(box, spec.x, spec.y, 200));
    wallBoxes.push(box);
    walls.push(document.createElement(spec.name, positioned));
  }

  public function resizeWall(index:Int, width:Float):Void {
    wallBoxes[index].x.set(width);
    document.recompute();
  }

  public function replaceWallOutput(index:Int, output:Feature):Void {
    walls[index].setOutput(output);
    document.recompute();
  }

  public function duplicateWall(index:Int, name:String):Element {
    return document.duplicateElement(walls[index], name);
  }

  public function close():Void document.close();
}
