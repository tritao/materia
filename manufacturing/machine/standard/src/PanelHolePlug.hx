package materia.machine.standard;
import materia.assembly.AssemblyFrames as F;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingFace;
import materia.machine.component.MountingHoles;
import std.thread.Once;

/** Assumed procurement envelope, not a vendor claim. A moulded NBR push-in
 * plug closes a 10 mm tool-access port in 2 mm sheet. Compliant retention
 * barbs are omitted from the nominal collision envelope. */
class PanelHolePlug extends MachineComponent {
  public static inline final HOLE = 10.0;
  public static inline final PANEL = 2.0;
  public static inline final FLANGE = 12.0;
  public static inline final FLANGE_THICKNESS = 1.5;
  public static inline final STEM = 9.8;
  public static inline final STEM_LENGTH = 3.0;
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.standard.panel-hole-plug", parameters(),
      v -> PanelHolePlug(v), false, {materialEditable: false})
      .numbered(_ -> "HOLE-PLUG-ASSUMED-D10-P2-NBR").procured(_ -> Buy(null, null, null)).requiring(_ -> {
        final out = [for (p in [
          {name: "holeDiameter", value: HOLE},
          {name: "panelThickness", value: PANEL},
          {name: "flangeDiameter", value: FLANGE},
          {name: "flangeThickness", value: FLANGE_THICKNESS},
          {name: "stemDiameter", value: STEM},
          {name: "stemLength", value: STEM_LENGTH}
        ])
          materia.machine.component.Procurement.ProcurementCodec.requirement(p.name, "mm", null, null, p.value)];
        out.push(materia.machine.component.Procurement.ProcurementCodec.choice("material",
          "NBR, oil-compatible grade to qualify"));
        return out;
      }));
  }
  public function new(?overrides:ComponentValues) {
    final v = materia.machine.component.ComponentRecipeSupport.resolve(parameters(), overrides);
    v.setToken("ratingsBasis", "Assumed").setToken("errorsBasis", "Assumed").setToken("source",
      "FRAME_PLAN P4: assumed panel-plug procurement envelope");
    super("HOLE-PLUG-ASSUMED-D10-P2-NBR", "Push-in NBR tool-port plug, assumed D10 / panel 2", "nitrile rubber NBR",
      false, v);
    addFacet(EngineeringMetadata(v));
    addConnector("mount", Mount, F.axial(0, 0, 0));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function fastensByForm():Bool return true;
  override public function mountingFace():Null<MountingFace> return MountingFace(FLANGE, FLANGE,
    depth -> [MountingHoles.bore("hole", HOLE, depth)],
    F.fromRotationMatrix(0, 0, 0, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]));
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.label(b.unionAll([
    b.label(b.cylinderZ(STEM / 2, -STEM_LENGTH, 0), "Stem"),
    b.label(b.cylinderZ(FLANGE / 2, 0, FLANGE_THICKNESS), "Flange")
  ]), "Plug");
}
