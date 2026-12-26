package machinekit.structural;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Mounting plate, centred in X/Y with its bottom at Z=0. */
class MachinedPlate extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final motor:Null<MachineComponent>;
  public final motorFace:Null<AssemblyFrame>;
  public function new(drawing:Null<String>,
      name:String,
      width:Float,
      depth:Float,
      height:Float,
      ?motor:MachineComponent,
      ?motorFace:AssemblyFrame) {
    for (value in [width,
      depth, height]) if (!Math.isFinite(value) || value <= 0) throw "Gantry plate dimensions must be positive";
    if ((motor == null) != (motorFace == null)) throw "A motor mounting plate needs its motor face";
    var dimensions = [width, depth, height];
    if (motorFace != null) for (value in [
      motorFace.x,
      motorFace.y,
      motorFace.z,
      motorFace.qx,
      motorFace.qy,
      motorFace.qz,
      motorFace.qw
    ]) dimensions.push(value);
    var identity:Array<Null<String>> = [
      dimensions.map(machinekit.component.ComponentNumberKey.encode).join(":"),
      motor == null ? "none" : motor.designation,
      motor == null ? "none" : motor.bom.fingerprint
    ];
    var key = materia.project.CanonicalJson.write(identity);
    super(drawing == null ? machinekit.component.PartNumbers.geometry("GANTRY", name, key) : drawing,
      "Gantry " + name,
      "aluminium 6061",
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.motor = motor;
    this.motorFace = motorFace;
    if (drawing != null) declareDrawingNumber(drawing);
    if (isExactly(MachinedPlate)) {
      addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
      addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
  }
  public static function number(value:Float):String return machinekit.component.ComponentNumberKey.encode(value);
  public static function frameKey(frame:AssemblyFrame):String return [
    number(frame.x),
    number(frame.y),
    number(frame.z),
    number(frame.qx),
    number(frame.qy),
    number(frame.qz),
    number(frame.qw)
  ].join(",");
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    var values = [drawingNumber, materialSpec(), number(width), number(depth), number(height)];
    if (motor != null && motorFace != null) {
      var motorRevision = motor.bom.fingerprint;
      if (motorRevision == null) return null;
      values.push(motorRevision);
      values.push(frameKey(motorFace));
    }
    return machinekit.component.BomRevision.fingerprint(values.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var plate = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate");
    var mounted = motor, face = motorFace;
    if (mounted == null || face == null || detail == Envelope) return plate;
    var holes = machinekit.component.MountingHoles
      .placed(machinekit.motion.AxisMotor.of(mounted).mountingHoles(width + depth + height), face);
    return b.label(b.holes(plate, holes), "Motor mounting");
  }
}
