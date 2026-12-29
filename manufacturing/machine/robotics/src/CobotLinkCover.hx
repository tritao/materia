package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Separate service lid or its nominal uncompressed NBR gasket. No ingress rating is implied. */
class CobotLinkCover extends MachineComponent {
  public static inline final GAP:Float = 0.25;
  public static inline final THICKNESS:Float = 2;
  public function new(drawing:String, public final length:Float, public final width:Float,
      public final gasket:Bool = false) {
    if (!Math.isFinite(length) || !Math.isFinite(width)
      || length < 40 || width < 30) {
      throw "Link service cover has no room for its opening and four fasteners";
    }
    super(drawing,
      gasket ? "Arm service-cover gasket" : "Removable arm service cover",
      gasket ? "nitrile rubber NBR" : "aluminium 6061",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make(gasket ? "gasket cutting" : "CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("back", Mount, AssemblyFrames.axial(0, 0, 0));
    var index = 1;
    for (p in boltPoints(length, width)) {
      addConnector('bolt${index++}', Mount,
        AssemblyFrames.axial(p.x, p.y, GAP + THICKNESS));
    }
  }
  public static function boltPoints(length:Float, width:Float):Array<Vector> return [for (x in [-1, 1]) for (y in [
    -1,
    1
  ]) Vector(x * (length / 2 - 4),
    y * (width / 2 - 4),
    0)];
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(length),
      materia.machine.component.ComponentNumberKey.encode(width),
      gasket ? "gasket" : "cover"
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.label(CobotArmLink.recordRoundedPlate(b, length, width, gasket ? GAP : THICKNESS, 4,
      gasket ? 0 : GAP),
      gasket ? "Gasket" : "Cover");
    final cuts:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    if (gasket) {
      cuts.push(CobotArmLink.recordRoundedPlate(b, length - 16 + 0.4, width - 16 + 0.4, GAP + 0.2, 3, -0.1));
      labels.push("Opening");
    }
    if (detail != Envelope) {
      for (k => p in boltPoints(length, width)) {
        cuts.push(b.cylinderZ(1.7, -0.1, GAP + THICKNESS + 0.1, p.x, p.y));
        labels.push('Bolt ${k + 1}');
      }
    }
    return cuts.length == 0 ? body : b.label(b.cutAll(body, cuts, labels), gasket ? "Cut gasket" : "Drilled cover");
  }
}
