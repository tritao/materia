package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.MoldRegions.MoldVolumeRecords;
import std.thread.Once;

/** Rebuildable exact finished tooling volume, in mold coordinates (mm). */
class ToolingVolume extends MachineComponent {
  static final recipe = Once<ComponentType>();

  internal final volume:MoldVolume;

  static function parameters():Array<materia.machine.component.ComponentParameter> return [
    P.text("stockMaterial", "coated particleboard"),
    P.text("volume",
      ToolingCodec.canonical(MoldVolumeRecords.record({
        id: "former",
        material: materia.tooling.casting.CastingMoldPlan.MoldPartMaterial.FormerStock,
        cuts: [],
        regions: [],
        profiles: [],
        pieces: [{x: 0, y: 0, z: 0, width: 20, depth: 20, height: 20}]
      })))
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.tooling.volume",
      parameters(), v -> ToolingVolume(v)).numbered(v -> {
        final volume =
          MoldVolumeRecords.snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("volume")));
        return materia.machine.component.PartNumbers.bounded('MOLD-${volume.id.toUpperCase()}');
      }));
  }

  public static function fromVolume(v:MoldVolume, ?materialSpec:String):ToolingVolume {
    final material = materialSpec ?? switch v.material {
      case EPSStock:
        "EPS tooling";
      case SteelStock:
        "steel";
      case FormerStock:
        "coated particleboard";
      case SealantStock:
        throw "Closure material must come from the recipe";
      default:
        throw "Unknown tooling volume material";
    };
    return ToolingVolume(ComponentValues().setToken("volume",
      ToolingCodec.canonical(MoldVolumeRecords.record(v))).setToken("stockMaterial",
      material));
  }

  /** Realize finished foam, never the rectangular cutting blank. Placement is
   * the record's stockToMold frame, supplied by the assembly caller.
   */
  public static function fromCoreCutting(id:String,
      cutting:materia.tooling.casting.CoreSupport.CoreCutting):ToolingVolume return fromVolume({
        id: id,
        material: EPSStock,
        pieces: [],
        profiles: [],
        cuts: [],
        regions: [materia.casting.CastingRegion.CastingRegionCodec.copy(cutting.solid)]
      });

  public function new(?input:ComponentValues) {
    final v = P.resolve(parameters(), input);
    final record = MoldVolumeRecords.snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("volume")));
    final material = v.token("stockMaterial");
    final digest = ToolingCodec.digest({
      volume: MoldVolumeRecords.record(record),
      materialSpec: material
    });
    super(materia.machine.component.PartNumbers.bounded("MOLD-" + record.id + "-"
      + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(12))),
      "Tooling " + record.id,
      record.material == SealantStock ? "unspecified" : material,
      false,
      v);
    // Seal chemistry is a recipe/shop input, not a material-library key.
    // Keep its full reference in stockMaterial and the identity above. The
    // generic scene material supplies no seal strength or compatibility.

    volume = record;
    addConnector("mount", Mount, F.identity());
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return geometryOf(volume);

  public static function geometryOf(v:MoldVolume):Part return materia.machine.structural.CastingRegionCad
    .part(materia.tooling.casting.MoldRegions.tooling(v));
}
