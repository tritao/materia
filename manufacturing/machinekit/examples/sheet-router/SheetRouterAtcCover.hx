import machinekit.component.BomRevision;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.ComponentValues;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import machinekit.component.ProcurementIntent;

/** Three-millimetre steel pan with upward 30 mm edge returns. Upward returns
 * retain the flat underside's clearance while stiffening the wider ATC lid.
 * The fabricator supplies bend radii/development for the selected tooling.
 */
class SheetRouterAtcCover extends MachineComponent {
  public final width:Float;
  public final depth:Float = 300;
  public final web:Float = 3;
  public final returnHeight:Float = 30;
  public function new(drawing:String, width:Float) {
    super('SHEET-ROUTER-COVER-$width', "Stiffened ATC rack cover", "steel", true);
    this.width = width;
    declareDrawingNumber(drawing);
    addFacet(new ProcurementIntent(Make("sheet metal bending")));
    addFacet(new EngineeringMetadata(new ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> return BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    ComponentNumberKey.encode(width)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var parts:Array<cadkit.parametric.Feature> = [b.label(box(width, depth, web, 0, 0, 0), "Web")];
    for (sign in [-1, 1]) {
      parts.push(b.label(box(width, web, returnHeight, 0, sign * (depth - web) / 2, web),
        sign < 0 ? "Front return" : "Back return"));
    }
    return b.label(b.unionAll(parts), "Cover");
  }
}
