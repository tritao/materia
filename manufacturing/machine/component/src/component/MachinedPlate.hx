package materia.machine.component;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;

/** Mounting plate, centred in X/Y with its bottom at Z=0. */
class MachinedPlate extends MachineComponent {
  public final motor:Null<MachineComponent>;
  public final motorFace:Null<AssemblyFrame>;
  public function new(drawing:Null<String>,
      name:String,
      public final width:Float,
      public final depth:Float,
      public final height:Float,
      ?motor:MachineComponent,
      ?motorFace:AssemblyFrame) {
    for (value in [width,
      depth, height]) {
      if (!Math.isFinite(value) || value <= 0) throw "Gantry plate dimensions must be positive";
    }
    if ((motor == null) != (motorFace == null)) throw "A motor mounting plate needs its motor face";
    final dimensions = [width, depth, height];
    if (motorFace != null) {
      for (value in [
        motorFace.x,
        motorFace.y,
        motorFace.z,
        motorFace.qx,
        motorFace.qy,
        motorFace.qz,
        motorFace.qw
      ]) {
        dimensions.push(value);
      }
    }
    final identity:Array<Null<String>> = [
      dimensions.map(materia.machine.component.ComponentNumberKey.encode).join(":"),
      motor?.designation ?? "none",
      motor?.bom?.fingerprint ?? "none"
    ];
    final key = materia.project.CanonicalJson.write(identity);
    super(drawing ?? materia.machine.component.PartNumbers.geometry("GANTRY", name, key),
      "Gantry " + name,
      "aluminium 6061",
      true);
    this.motor = motor;
    this.motorFace = motorFace;
    if (drawing != null) declareDrawingNumber(drawing);
    if (isExactly(MachinedPlate)) {
      addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
  }
  public static function number(value:Float):String return materia.machine.component.ComponentNumberKey.encode(value);
  public static function frameKey(frame:AssemblyFrame):String return materia.machine.component.FrameMath
    .frameKey(frame);
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    final values = [drawingNumber, materialSpec(), number(width), number(depth), number(height)];
    if (motor != null && motorFace != null) {
      final motorRevision = motor.bom.fingerprint;
      if (motorRevision == null) return null;
      values.push(motorRevision);
      values.push(frameKey(motorFace));
    }
    return materia.machine.component.BomRevision.fingerprint(values.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final plate = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate");
    final mounted = motor;
    final face = motorFace;
    if (mounted == null || face == null || detail == Envelope) return plate;
    final holes = materia.machine.component.MountingHoles
      .placed(materia.machine.contracts.AxisMotor.of(mounted).mountingHoles(width + depth + height), face);
    return b.label(b.holes(plate, holes), "Motor mounting");
  }
}
