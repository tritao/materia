import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ProcurementIntent;

/** Three-millimetre steel pan with upward 30 mm edge returns. Upward returns
 * retain the flat underside's clearance while stiffening the wider ATC lid.
 * The fabricator supplies bend radii/development for the selected tooling.
 */
class SheetRouterAtcCover extends MachineComponent {
  public final depth:Float = 300;
  public final web:Float = 3;
  public final returnHeight:Float = 30;
  public function new(drawing:String, public final width:Float) {
    super('SHEET-ROUTER-COVER-$width', "Stiffened ATC rack cover", "steel", true);
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("sheet metal bending")));
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> return BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    ComponentNumberKey.encode(width)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):materia.cad.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z,
      z + h);
    final parts:Array<materia.cad.parametric.Feature> = [b.label(box(width, depth, web, 0, 0, 0), "Web")];
    for (sign in [-1, 1]) {
      parts.push(b.label(box(width, web, returnHeight, 0, sign * (depth - web) / 2, web),
        sign < 0 ? "Front return" : "Back return"));
    }
    return b.label(b.unionAll(parts), "Cover");
  }
}
