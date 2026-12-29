package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Stationary envelope of the purchased RobotDigg D80 BT30 cartridge. The
 * purchase includes its rotor, bearings and drawbar. Only diameter, taper type,
 * speed and bearing family are verified; axial envelope and mass are ASSUMED. */
class SpindleHousing extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", Bt30SpindleData.OUTSIDE, "mm"),
    P.quantity("height", Bt30SpindleData.GAUGE_Z, "mm")
  ]);
  public static inline final CLAMP_FROM = Bt30SpindleData.CLAMP_FROM;
  public static inline final CLAMP_TO = Bt30SpindleData.CLAMP_TO;
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(
      () -> ComponentType("machinekit.hobbing.spindle-housing", parameters(), v -> SpindleHousing(v))
        .versioned(2).numbered(_ -> Bt30SpindleData.DESIGNATION)
        .procured(_ -> Buy("RobotDigg", "2049 option A",
        "MAS BT30")) // What a replacement cartridge must match: the MAS BT30 taper, the 80 mm housing it clamps in, at least its speed.
        .requiring(_ -> [
          materia.machine.component.Procurement.ProcurementCodec.choice("taper", "MAS BT30"),
          materia.machine.component.Procurement.ProcurementCodec.requirement("outsideDiameter", "mm", null, null,
            Bt30SpindleData.OUTSIDE),
          materia.machine.component.Procurement.ProcurementCodec.requirement("maximumSpeed", "rpm",
            Bt30SpindleData.MAX_RPM)
        ])
    );
  }
  public static function catalog():materia.machine.catalog.Catalog<ComponentValues> return Bt30SpindleData.catalog();
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    v.setToken("source", Bt30SpindleData.SOURCE
      + "; verified: D80, BT30, 6000 rpm, HTD5M, 7008+7006. ASSUMED: axial geometry, registers, mass, runout and belt-load allowance; linked NT30 drawing not used.");
    super(Bt30SpindleData.DESIGNATION, "RobotDigg D80 BT30 belt spindle, 6000 rpm (axial envelope assumed)", "steel",
      false, v);
    if (parameterNumber("outside") != Bt30SpindleData.OUTSIDE || parameterNumber("height") != Bt30SpindleData.GAUGE_Z)
      throw "BT30 spindle envelope differs from the selected purchase configuration";
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, Bt30SpindleData.GAUGE_Z));
    addFacet(EngineeringMetadata(v));
    addFacet(materia.machine.motion.PrecisionErrors.fromValues(v, []));
  }
  override public function carriesJournal():Bool return true;
  override public function componentType():Null<ComponentType> return recipeType();
  public function interfaceName():String return "BT30";
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // The annulus stands for the complete bought stationary assembly, not a
    // specified race/shaft design. The fixed/rotating partitions touch at the
    // included bearing interface: an air gap would sever the support graph.
    final top = Bt30SpindleData.GAUGE_Z;
    final body = b.unionAll([
      b.label(b.cylinderZ(Bt30SpindleData.OUTSIDE / 2, 0, top), "Body"),
      b.label(b.cylinderZ(Bt30SpindleData.FLANGE_DIAMETER / 2, Bt30SpindleData.FLANGE_FROM, top), "Flange")
    ]);
    return b.label(b.cutAll(b.label(body, "Housing"),
      [b.cylinderZ(Bt30SpindleData.ROTOR_DIAMETER / 2, -1, top + 1)], ["Rotor bore"]), "Bored housing");
  }
}
