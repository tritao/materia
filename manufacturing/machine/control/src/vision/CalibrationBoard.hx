package materia.machine.control.vision;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PrintedPattern;
import materia.machine.component.PrintedPattern.PrintedPatterns;
import std.thread.Once;

/**
 * A ChArUco calibration board printed on a rigid plate: `columns` x `rows` squares of `squareMm`, with markers of
 * `markerMm` from VisionKit dictionary `dictionary`, filling the top face (+Z). The printed image reads with its
 * right along +X. Origin at the centre of the plate's underside; `mount` there.
 */
class CalibrationBoard extends MachineComponent {
  static final recipe = Once<ComponentType>();

  public function new(public final columns:Int,
      public final rows:Int,
      public final squareMm:Float,
      public final markerMm:Float,
      public final dictionary:Int = 1,
      public final thicknessMm:Float = 3) {
    if (columns < 3 || rows < 3 || !(squareMm > 0) || !(markerMm > 0 && markerMm < squareMm) || dictionary < 1
      || dictionary > 3 || !(thicknessMm > 0)) {
      throw "Calibration board needs 3 or more squares a side and markers smaller than its squares";
    }
    super('CHARUCO-${columns}x$rows-${squareMm}MM', "ChArUco calibration board", "aluminium 6061");
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final width = columns * squareMm;
    final height = rows * squareMm;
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
    return recipe.get(() -> ComponentType("machinekit.vision.calibration-board",
      [
        ComponentRecipeSupport.count("columns", 5),
        ComponentRecipeSupport.count("rows", 4),
        ComponentRecipeSupport.length("square", 20),
        ComponentRecipeSupport.length("marker", 15),
        ComponentRecipeSupport.count("dictionary", 1),
        ComponentRecipeSupport.length("thickness", 3)
      ],
      v -> CalibrationBoard(v.integer("columns"), v.integer("rows"), v.number("square"), v.number("marker"),
      v.integer("dictionary"), v.number("thickness")),
      false)
      .numbered(v -> 'CHARUCO-${v.integer("columns")}x${v.integer("rows")}-${Dimension.format(v.number("square"))}MM')
      .procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setInteger("columns", columns)
    .setInteger("rows", rows).setNumber("square", squareMm).setNumber("marker", markerMm)
    .setInteger("dictionary", dictionary).setNumber("thickness", thicknessMm).setToken("material", materialSpec());
}
