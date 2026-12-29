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
 * A fiducial marker label on a thin plate: the marker, `markerMm` square with its black border, centred on the top
 * face (+Z) inside a white margin of one marker cell's width on each side, the quiet zone detectors need. The image
 * reads with its right along +X. Origin at the centre of the plate's underside; `mount` there.
 */
class FiducialMarker extends MachineComponent {
  /** VisionKit's dictionary codes: 1 ArUco 4x4_50, 2 ArUco 5x5_100, 3 AprilTag 36h11. */
  public final dictionary:Int;
  static final recipe = Once<ComponentType>();

  public function new(dictionary:Int, public final markerId:Int, public final markerMm:Float,
      public final thicknessMm:Float = 1.0) {
    if (dictionary < 1 || dictionary > 3 || markerId < 0 || !(markerMm > 0) || !(thicknessMm > 0))
      throw "Fiducial marker needs a VisionKit dictionary, an id and a positive size";
    super('FIDUCIAL-$dictionary-$markerId-${markerMm}MM', "Fiducial marker label", "plastic");
    this.dictionary = dictionary;
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  /** Side of the plate: the marker and its quiet zone. */
  public function sideMm():Float return markerMm + 2 * markerMm / cells(dictionary);

  /** A dictionary's marker side in cells, its border included. */
  public static function cells(dictionary:Int):Int return switch dictionary {
    case 1: 6;
    case 2: 7;
    case _: 8;
  };

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final half = sideMm() / 2;
    return b.label(b.boxBetween(-half, half, -half, half, 0, thicknessMm), "Label");
  }

  override public function printedPatterns():Array<PrintedPattern>
    return [{
      frame: PrintedPatterns.onTopFace(0, 0, thicknessMm),
      widthMm: markerMm,
      heightMm: markerMm,
      marker: {dictionary: dictionary, id: markerId}
    }];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.vision.fiducial-marker",
      [
        ComponentRecipeSupport.count("dictionary", 1),
        ComponentRecipeSupport.count("id", 0),
        ComponentRecipeSupport.length("marker", 20),
        ComponentRecipeSupport.length("thickness", 1)
      ],
      v -> FiducialMarker(v.integer("dictionary"), v.integer("id"), v.number("marker"), v.number("thickness")),
      false)
      .numbered(v -> 'FIDUCIAL-${v.integer("dictionary")}-${v.integer("id")}-${Dimension.format(v.number("marker"))}MM')
      .procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setInteger("dictionary", dictionary)
    .setInteger("id", markerId).setNumber("marker", markerMm).setNumber("thickness", thicknessMm)
    .setToken("material", materialSpec());
}
