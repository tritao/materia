package machinekit.motion;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.parametric.recording.Outline;
import machinekit.component.BomItem;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MountingHoles;
import materia.assembly.AssemblyFrames;

/** Servo housing with its declared mounting flange and pilot. Existing generic
 * servo envelopes stay unchanged; this part is selected by the linear-axis builder.
 * The rotating steel shaft is a separate part on the driven joint. */
class AxisServoMotor extends ServoMotor {
  final source:ServoMotor;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public function new(designation:String) {
    final selected = ServoMotor.model(designation);
    if (selected.mounting() == null) throw 'Axis servo needs a declared flange: ' + designation;
    super(selected.rating, selected.ratingsBasis);
    source = selected;
  }
  override public function mounting():Null<MotorFlange> return source.mounting();
  /** The flange is another model of the selected motor, not a separate purchase. */
  override function get_bom():BomItem {
    final item = super.get_bom();
    final purchased = source.bom;
    return {
      partNumber: item.partNumber,
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: purchased.typeId,
      valuesKey: purchased.valuesKey,
      fingerprint: purchased.fingerprint,
      procurement: purchased.procurement,
      maturity: purchased.maturity,
      requirements: machinekit.component.Procurement.ProcurementCodec.copyRequirements(purchased.requirements),
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }
  /** The selected motor's body with this flange and pilot added in front of its face. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final motor = source.record(b, detail);
    if (motor == null) throw 'Axis servo lost its mounting interface';
    return withInterface(b, motor);
  }

  /** The base motor's mass body with this flange and pilot, as before the body was drawn in detail. */
  override public function massBody(b:DocumentBuilder):Feature return withInterface(b, source.massBody(b));

  /**
   * `body` with the flange in front of the motor face, its bolt holes drilled from the face that mates (z = 0, into the
   * flange along -Z), and the pilot turned round the shaft clearance.
   */
  function withInterface(b:DocumentBuilder, body:Feature):Feature {
    final face = source.mounting();
    if (face == null) throw 'Axis servo lost its mounting interface';
    final t = face.flangeThickness;
    final w = face.face / 2;
    final front = AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]);
    final flange = b.label(b.holes(b.label(b.boxBetween(-w, w, -w, w, -t, 0), "Mounting flange"),
      MountingHoles.placed(MountingHoles.clearance([for (hole in face.holes) {x: hole.x, y: -hole.y}],
      face.holeDiameter, t, "mount"), front)),
      "Mounting flange holes");
    final pilot = b.label(Outline((rating.shaftDiameter + 0.2) / 2, 0).line(face.pilotDiameter / 2, 0)
      .line(face.pilotDiameter / 2, face.pilotHeight).line((rating.shaftDiameter + 0.2) / 2,
      face.pilotHeight).close().turned(b), "Pilot");
    return b.label(b.unionAll([body, flange, pilot]), "Motor with mounting interface");
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.axis-servo-motor",
      [P.choice("designation", [for (row in ServoMotor.ratings()) row.designation], "GENERIC-HV-SERVO-750W")],
      v -> AxisServoMotor(v.token("designation"))).numbered(ServoMotor.partNumberFor)
      .procured(ServoMotor.procurementFor).requiring(ServoMotor.requirementsFor));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    source.rating.designation).setToken("material",
    materialSpec());
}
