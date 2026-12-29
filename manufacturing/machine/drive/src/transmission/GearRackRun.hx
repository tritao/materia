package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Whole sourced sections, never a nominal extrusion with invented drilling.
 * Connectors retain section identity. Joint pitch setting is an assembly task. */
class GearRackRun extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final section:GearRack;
  public final count:Int;
  public final length:Float;
  /** Shop operation after pitch alignment, not a supplier pilot dimension. */
  public final finishPinDiameter:Float;
  static function inputs():Array<ComponentParameter> return [
    P.choice("designation", ["29-15-055", "29-15-105", "29-20-055", "29-20-105"], "29-15-055"),
    P.count("sections", 1),
    P.length("finishPinDiameter", 0)
  ];
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(inputs(), overrides);
    count = v.integer("sections");
    if (count < 1) throw "Rack run requires whole catalogue sections";
    section = GearRack.catalogue(v.token("designation"));
    length = count * section.spec.lengthMm;
    // Each section owns its source mounting and two pilot connectors,
    // plus two run datums. The 1000 mm rows have more mounting holes.
    final maximum = (98 / (section.spec.holeCount + 2)).toInt();
    if (count > maximum) throw "Rack run exceeds the assembly connector limit for " + section.spec.designation;
    finishPinDiameter = v.number("finishPinDiameter");
    if (finishPinDiameter != 0
      && finishPinDiameter != 6) {
      throw "Only the reviewed 6 H7 match-ream operation is supported";
    }
    if (finishPinDiameter > 0
      && section.spec.pinPilotMm >= finishPinDiameter) {
      throw "Locating pin needs reaming allowance";
    }
    super("RACK-RUN-" + section.spec.designation + "-" + count, "Joined catalogue rack sections", "steel", false, v);
    for (i in 0...count) {
      for (c in section.mountingConnectors()) {
        addConnector('section${i+1}-' + c.name,
          Mount,
          F.compose(F.translation(0, 0, i * section.spec.lengthMm), c.frame));
      }
    }
    for (i in 0...count) {
      for (pin in 1...3) {
        addConnector('section${i+1}-pinPilot$pin',
          Mount,
          F.compose(F.translation(0, 0, i * section.spec.lengthMm), section.connector('pinPilot$pin').frame));
      }
    }
    final removed = finishPinDiameter == 0 ? 0 : 2 * Math.PI / 4 * (finishPinDiameter
      * finishPinDiameter - section.spec.pinPilotMm * section.spec.pinPilotMm) * section.spec.faceWidthMm * 7.85e-6;
    final m = count * (section.spec.massKg - removed);
    final b = section.spec.faceWidthMm;
    final h = section.spec.overallHeightMm;
    declareMass(m,
      Vector(b / 2, -section.spec.pitchHeightMm + h / 2, length / 2),
      materia.cad.InertiaTensor(m * (h * h + length * length) / 12,
      0,
      0,
      m * (b * b + length * length) / 12,
      0,
      m * (b * b + h * h) / 12));
    addConnector("back", Mount, section.connector("back").frame);
    addConnector("referenceSide", Mount, section.connector("referenceSide").frame);
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType(
      "machinekit.transmission.gear-rack-run",
      inputs(),
      v -> GearRackRun(v),
      false,
      // Its BOM line is the catalogue section, whose material the catalogue fixes.
      {materialEditable: false}
    ));
  }
  /** Procurement remains catalogue sections; the run owns geometry/mass once.
   * Match reaming is a shop operation, not a new supplier purchase identity. */
  override function get_bom():BomItem {
    final source = section.bom;
    return {
      partNumber: source.partNumber,
      description: source.description,
      quantity: source.quantity * count,
      material: source.material,
      typeId: source.typeId,
      valuesKey: source.valuesKey,
      fingerprint: source.fingerprint,
      procurement: Buy(GearRack.SUPPLIER, section.spec.designation, null),
      maturity: source.maturity,
      requirements: materia.machine.component.Procurement.ProcurementCodec.copyRequirements(source.requirements),
      familyId: source.familyId,
      manufacturingVariant: source.manufacturingVariant,
      manufacturingProcess: source.manufacturingProcess,
      properties: source.properties, measure: source.measure, cuts: source.cuts
    };
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // A source section is identical along the run: it is recorded once, and placed for each section.
    final drawn = section.record(b, detail);
    if (drawn == null) return null;
    var body:Feature = drawn;
    if (finishPinDiameter > 0) {
      body = b.label(b.cutAll(body, [for (pin in 1...3) {
        final at = section.connector('pinPilot$pin').frame, axis = F.transformVector(at, 0, -1, 0);
        b.label(b.cylinderAlong(Vector(at.x, at.y, at.z), Vector(axis.x, axis.y, axis.z), finishPinDiameter / 2,
          -0.1, section.spec.faceWidthMm + 0.1), 'Finish pin $pin');
      }]), "Reamed section");
    }
    if (count == 1) return body;
    // Separate catalogue sections meet at adjustable joints; do not fuse
    // them into an unearned continuous structural bar.
    final pitch = section.spec.lengthMm;
    return b.label(b.translate(b.linearPattern(body, count, pitch, Vector.Z()), 0, 0, (count - 1) / 2 * pitch), "Run");
  }
  public function nominalRack():HelicalRack return HelicalRack(ComponentValues().setNumber("normalModule",
    section.spec.normalModule).setInteger("teeth",
    count * section.spec.teeth).setNumber("faceWidth",
    section.spec.faceWidthMm).setNumber("helixAngle",
    section.helixAngle()).setNumber("barHeight",
    section.spec.pitchHeightMm - 1.25 * section.spec.normalModule).setToken("hand",
    "right"));
}
