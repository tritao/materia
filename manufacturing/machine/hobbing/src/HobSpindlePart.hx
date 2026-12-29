package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.IncludedInPurchase;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement;
import std.thread.Once;

/** Rotating envelope included in the bought BT30 cartridge. No internal bearing
 * design or separately made shaft is implied. The taper is MAS BT30; rotor,
 * rear stub, drawbar/gripper envelope and mass partition are ASSUMED. */
class HobSpindlePart extends MachineComponent {
  static final recipe = Once<ComponentType>();
  static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters()
    .concat([ComponentRecipeSupport.text("role", "rotor")]);
  public static function recipeType():ComponentType {
    return recipe.get(
      () -> ComponentType("machinekit.hobbing.bt30-spindle-rotor", parameters(),
        v -> HobSpindlePart(v)).numbered(v -> v.token("role") == "rotor"
        ? "BT30-D80-INCLUDED-ROTOR" : "BT30-M12-45-PULL-STUD-ASSUMED")
        .procured(v -> v.token("role") == "rotor" ? NotSupplied : Buy(null, null,
        "MAS BT30 45 degree; head geometry assumed")) // The pull stud is bought to the standard; the rotor comes inside the cartridge purchase.
        .requiring(v -> v.token("role") == "rotor" ? [] : [
          Procurement.ProcurementCodec.choice("standard", "MAS BT30 45 degree"),
          Procurement.ProcurementCodec.choice("thread", "M12")
        ])
    );
  }
  public function new(?overrides:ComponentValues) {
    final v = ComponentRecipeSupport.resolve(parameters(), overrides);
    super(v.token("role") == "rotor" ? "BT30-D80-INCLUDED-ROTOR" : "BT30-M12-45-PULL-STUD-ASSUMED",
      v.token("role") == "rotor" ? "BT30 cartridge rotor (included; assumed envelope)"
      : "BT30 M12 45-degree pull stud (head envelope assumed)", "steel", false, v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addFacet(EngineeringMetadata(v));
    addFacet(materia.machine.motion.PrecisionErrors.fromValues(v, []));
    if (v.token("role") == "rotor") addFacet(IncludedInPurchase(Bt30SpindleData.DESIGNATION));
    else if (v.token("role") != "pullStud") throw "unknown BT30 cartridge hardware";
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function fastensByForm():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (values().token("role") == "pullStud") {
      return b.label(b.unionAll([
        b.label(b.cylinderZ(6, -60, -33.4), "Stud"),
        b.label(b.cylinderZ(7, -64, -60), "Head")
      ]), "Pull stud");
    }
    final g = Bt30SpindleData.GAUGE_Z;
    final rear = Bt30SpindleData.STUB_REAR;
    // Bought spindle drive dogs: width/radial envelope fit MAS holder slots;
    // axial projection is assumed until the cartridge drawing is received.
    function dog(x:Float, name:String):Feature
      return b.label(b.boxBetween(x - 3.3, x + 3.3, -8, 8, g, g + Bt30SpindleData.DRIVE_DOG_LENGTH), name);
    final body = b.label(b.unionAll([
      b.label(b.cylinderZ(Bt30SpindleData.STUB_DIAMETER / 2, rear, 0), "Stub"),
      b.label(b.cylinderZ(Bt30SpindleData.ROTOR_DIAMETER / 2, 0, g), "Rotor"),
      dog(19.65, "Drive dog +X"),
      dog(-19.65, "Drive dog -X")
    ]), "Rotor body");
    // The bought drawbar is inside this envelope. A rear axial access bore is
    // reserved; its actuation/retention forces remain supplier assumptions.
    return b.label(b.cutAll(body, [
      Bt30SpindleData.recordTaper(b, g),
      b.cylinderZ(8, rear - 1, g - Bt30SpindleData.TAPER_LENGTH)
    ], [
      "Taper",
      "Drawbar bore"
    ]), "Bored rotor");
  }
}
