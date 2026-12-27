package machinekit.vision;

import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.PrintedPattern;
import machinekit.component.PrintedPattern.PrintedPatterns;
import materia.assembly.AssemblyFrames;

/**
 * A ChArUco calibration board printed on a rigid plate: `columns` x `rows` squares of `squareMm`, with markers of
 * `markerMm` from VisionKit dictionary `dictionary`, filling the top face (+Z). The printed image reads with its
 * right along +X. Origin at the centre of the plate's underside; `mount` there.
 */
class CalibrationBoard extends MachineComponent {
  public final columns:Int;
  public final rows:Int;
  public final squareMm:Float;
  public final markerMm:Float;
  public final dictionary:Int;
  public final thicknessMm:Float;
  static final recipe = new machinekit.cache.Once<ComponentType>();

  public function new(columns:Int,
      rows:Int,
      squareMm:Float,
      markerMm:Float,
      dictionary:Int = 1,
      thicknessMm:Float = 3) {
    if (columns < 3 || rows < 3 || !(squareMm > 0) || !(markerMm > 0 && markerMm < squareMm) || dictionary < 1
      || dictionary > 3 || !(thicknessMm > 0)) {
      throw "Calibration board needs 3 or more squares a side and markers smaller than its squares";
    }
    super('CHARUCO-${columns}x$rows-${squareMm}MM', "ChArUco calibration board", "aluminium 6061");
    this.columns = columns;
    this.rows = rows;
    this.squareMm = squareMm;
    this.markerMm = markerMm;
    this.dictionary = dictionary;
    this.thicknessMm = thicknessMm;
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var width = columns * squareMm, height = rows * squareMm;
    return b.label(b.boxBetween(-width / 2, width / 2, -height / 2, height / 2, 0, thicknessMm), "Board");
  }

  override public function printedPatterns():Array<PrintedPattern>
    return [{
      frame: PrintedPatterns.onTopFace(0, 0, thicknessMm),
      widthMm: columns * squareMm,
      heightMm: rows * squareMm,
      board: {
        columns: columns,
        rows: rows,
        squareMm: squareMm,
        markerMm: markerMm,
        dictionary: dictionary
      }
    }];

  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType("machinekit.vision.calibration-board",
      [
        ComponentRecipeSupport.count("columns", 5),
        ComponentRecipeSupport.count("rows", 4),
        ComponentRecipeSupport.length("square", 20),
        ComponentRecipeSupport.length("marker", 15),
        ComponentRecipeSupport.count("dictionary", 1),
        ComponentRecipeSupport.length("thickness", 3)
      ],
      v -> new CalibrationBoard(v.integer("columns"), v.integer("rows"), v.number("square"), v.number("marker"),
      v.integer("dictionary"), v.number("thickness")),
      false,
      false)
      .numbered(v -> 'CHARUCO-${v.integer("columns")}x${v.integer("rows")}-${Dimension.format(v.number("square"))}MM')
      .procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return new ComponentValues().setInteger("columns", columns)
    .setInteger("rows", rows).setNumber("square", squareMm).setNumber("marker", markerMm)
    .setInteger("dictionary", dictionary).setNumber("thickness", thicknessMm).setToken("material", materialSpec());
}
