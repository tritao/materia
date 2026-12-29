package materia.machine.milling;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** ER20 cartridge, origin at its gauge line and body along +Z. Bearing and nose envelopes are
 * assumed reference dimensions; the gauge line is the controlled point for G43.
 */
class SpindleCartridge extends MachineComponent {
  public static inline final DIAMETER:Float = 70;
  public static inline final LENGTH:Float = 180;
  public static inline final MAX_RPM:Float = 10000;

  public function new() {
    super("SPINDLE-ER20-D70", "ER20 spindle cartridge (assumed envelope)", "steel");
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("gaugeLine", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("nose", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 30));
    addConnector("pulley", Axis, AssemblyFrames.axial(0, 0, LENGTH));
  }

  override public function hasGeometry():Bool return true;
  /** One turned section: the nose behind the holder, the body and the drive shaft. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final nose = Er20Holder.DIAMETER / 2;
    final body = DIAMETER / 2;
    return b.label(materia.cad.parametric.recording.Outline(0, Er20Holder.LENGTH).to("nose-end", nose,
      Er20Holder.LENGTH).to("nose", nose, 30).to("shoulder", body, 30)
      .to("body", body, LENGTH).to("rear", 10, LENGTH).to("drive-shaft", 10, LENGTH + 30).to("shaft-end", 0,
      LENGTH + 30).close("axis").turned(b),
      "Cartridge");
  }

  static final spindleRecipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return spindleRecipe.get(() -> ComponentType("machinekit.milling.spindle-cartridge",
      [],
      v -> SpindleCartridge()).numbered(_ -> "SPINDLE-CARTRIDGE-ASSUMED-ER20-D70")
      .procured(_ -> Buy(null, null, null)).requiring(_ -> [
        materia.machine.component.Procurement.ProcurementCodec.choice("collet", "ER20"),
        materia.machine.component.Procurement.ProcurementCodec.requirement("bodyDiameter", "mm", null, null, DIAMETER),
        materia.machine.component.Procurement.ProcurementCodec.requirement("maximumSpeed", "rpm", MAX_RPM)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());
}

/** ER20 collet nut and holder around the protruding tool shank, with a 6 mm tool bore.
 * Origin at the gauge line on the collet nut bottom; the holder extends along +Z.
 */
class Er20Holder extends MachineComponent {
  public static inline final LENGTH:Float = 25;
  public static inline final DIAMETER:Float = 34;
  public static inline final BORE_DIAMETER:Float = 6;
  public function new() {
    super("HOLDER-ER20-D6", "ER20 holder, 6 mm collet (assumed envelope)", "steel");
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("gaugeLine", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("tool", Axis, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  /** The collet nut with its four wrench notches, and the holder body above it. Envelope detail is the cylinder, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope) return envelope(b);
    final r = DIAMETER / 2;
    final bore = BORE_DIAMETER / 2;
    final nut = 10.0;
    final depth = r - 2.5;
    final body = b.label(materia.cad.parametric.recording.Outline(bore, 0).to("nut-face", r - 1, 0).to("nut-chamfer", r,
      1).to("nut", r, nut).to("nut-shoulder", 0.85 * r, nut + 1)
      .to("holder", 0.85 * r, LENGTH).to("top", bore, LENGTH).close("bore").turned(b), "Collet nut and holder");
    // A wrench notch across the nut's rim, 6 wide and 3.5 deep, turned to each quarter.
    final notches:Array<materia.cad.parametric.Feature> = [for (i in 0...4)
      b.rotate(b.boxBetween(-3, 3, depth, depth + 3.5, -0.1, nut + 0.1), materia.cad.modeling.Vector(0, 0, 0),
      materia.cad.modeling.Vector.Z(), Math.PI * i / 2)];
    return b.label(b.cutAll(body, notches, [for (i in 0...4) 'wrench notch ${i + 1}']), "Wrench notches");
  }

  override public function massGeometry():Null<Part>
    return materia.machine.component.PartRecordings
      .solid(materia.cad.parametric.recording.DocumentBuilder.build(b -> b.output(envelope(b))));

  function envelope(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature
    return b.label(materia.cad.parametric.recording.Outline(BORE_DIAMETER / 2, 0).to("nut-face", DIAMETER / 2,
      0).to("side", DIAMETER / 2, LENGTH).to("top", BORE_DIAMETER / 2, LENGTH)
      .close("bore").turned(b), "Envelope");
  static final holderRecipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return holderRecipe.get(() -> ComponentType("machinekit.milling.er20-holder",
      [],
      v -> Er20Holder()).numbered(_ -> "HOLDER-ASSUMED-ER20-D6").procured(_ -> NotSupplied).requiring(_ -> [
        materia.machine.component.Procurement.ProcurementCodec.choice("collet", "ER20"),
        materia.machine.component.Procurement.ProcurementCodec.requirement("toolDiameter", "mm", null, null,
          BORE_DIAMETER)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());
}
