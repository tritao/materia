import materia.cad.parametric.Document;
import materia.cad.parametric.Element;
import materia.cad.parametric.ElementReference;
import materia.cad.parametric.LevelElement;
import materia.cad.parametric.features.LevelExtrudeFeature;
import materia.cad.parametric.features.SketchFeature;

class TwoLevelDatumBuilding {
  public final document:Document;
  public final ground:LevelElement;
  public final upper:LevelElement;
  public final walls:Array<Element>;
  public final slab:Element;
  public final roof:Element;
  public function new() {
    document = Document();
    ground = document.createLevel("Ground", 0);
    upper = document.createLevel("Upper", 3000);
    walls = [];
    final g = ElementReference(document.id, ground.id);
    final u = ElementReference(document.id, upper.id);
    for (i in 0...4) {
      final p = document.add(SketchFeature("rectangle", i < 2 ? 8000 : 200, i < 2 ? 200 : 5600));
      final wall = document.add(LevelExtrudeFeature(p, g, u, 200, 0));
      walls.push(document.createElement("Wall " + (i + 1), wall));
    }
    final sp = document.add(SketchFeature("rectangle", 8000, 6000));
    final sf = document.add(LevelExtrudeFeature(sp, g, g, 0, 200));
    slab = document.createElement("Slab", sf);
    final rp = document.add(SketchFeature("rectangle", 8200, 6200));
    final rf = document.add(LevelExtrudeFeature(rp, u, u, 0, 250));
    roof = document.createElement("Offset roof", rf);
    document.setOutput(rf);
    document.recompute();
  }
  public function setUpper(value:Float):Void {
    upper.setElevation(value);
    document.recompute();
  }
  public function close():Void document.close();
}
