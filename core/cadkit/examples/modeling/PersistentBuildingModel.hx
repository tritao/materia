import cadkit.parametric.Document;
import cadkit.parametric.Element;
import cadkit.parametric.Feature;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.PlaceFeature;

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
    addWall(document, walls, wallBoxes, "North wall", 8000, 200, 3000, 0, 5800);
    addWall(document, walls, wallBoxes, "South wall", 8000, 200, 3000, 0, 0);
    addWall(document, walls, wallBoxes, "East wall", 200, 5600, 3000, 7800, 200);
    addWall(document, walls, wallBoxes, "West wall", 200, 5600, 3000, 0, 200);
    final slabBox = document.add(BlockFeature.corner(8000, 6000, 200));
    slab = document.createElement("Ground slab", slabBox);
    document.setOutput(slabBox);
    document.recompute();
  }

  private static function addWall(document:Document,
      walls:Array<Element>,
      wallBoxes:Array<BlockFeature>,
      name:String,
      width:Float,
      depth:Float,
      height:Float,
      x:Float,
      y:Float):Void {
    final box = document.add(BlockFeature.corner(width, depth, height));
    final positioned:Feature = document.add(PlaceFeature.offset(box, x, y, 200));
    wallBoxes.push(box);
    walls.push(document.createElement(name, positioned));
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
