package materia.machine.motion.transmission;

import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.BomItem;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.ProcurementIntent;

/** Machined spring adjuster, M10x1.5 stem. Threads have a nominal envelope;
 * the unverified disc-stack ratings are carried separately by the carrier spec. */
class PinionPreloadAdjuster extends MachineComponent {
  public static inline final WRENCH_AF = 20.0;
  public static inline final HEAD_HEIGHT = 4.0;
  public function new(drawing:String) {
    super("PINION-SPRING-ADJUSTER-M10X1.5", "M10 pinion spring seat adjuster", "steel C45");
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("machining")));
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> return BomRevision.fingerprint([
    drawingNumber,
    materialSpec()
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  /** The threaded stem below the head, the head with real 20 mm wrench flats (a plain round seat cannot set preload), the guide pilot. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final stem = materia.cad.parametric.recording.Outline(0, -30).line(5, -30).to("stem", 5, 0).line(0,
      0).close().turned(b);
    final threaded = b.thread(stem, materia.cad.parametric.recording.DocumentBuilder.sweptFace(stem, "stem"),
      materia.machine.standard.FastenerThreads.coarse(10),
      AxisMaximum, 30);
    final head = b.extrude(b.polygonSketch(materia.cad.modeling.Polygon.regular(6, WRENCH_AF)), HEAD_HEIGHT);
    return b.label(b.unionAll([
      b.label(threaded, "Threaded stem"),
      b.label(head, "Hex head"),
      b.label(b.cylinderZ(4, 4, 17), "Pilot")
    ]), "Adjuster");
  }
}

/** Assumed disc-spring pack envelope, OD22/ID10, loaded height12 mm.
 * Supplier curve, fatigue and solid-height confirmation remain open sourcing inputs. */
class PinionDiscSpringPack extends MachineComponent {
  public function new(public final loadedHeight:Float = 12) {
    if (!Math.isFinite(loadedHeight)
      || loadedHeight < 11.5 || loadedHeight > 12.1375) {
      throw "Disc pack outside assumed working range";
    }
    super("PINION-DISC-PACK-ASSUMED-" + loadedHeight, "Assumed preloaded disc-spring pack", "spring steel");
    addFacet(ProcurementIntent(Buy(null, null, null), [
      ProcurementCodec.requirement("outerDiameter", "mm", null, null, 22),
      ProcurementCodec.requirement("innerDiameter", "mm", null, null, 10),
      ProcurementCodec.requirement("loadedHeight", "mm", null, null, loadedHeight)
    ]));
    addFacet(EngineeringMetadata.assumed(""));
  }
  override function get_bom():BomItem {
    final item = super.get_bom();
    return {
      partNumber: "PINION-DISC-PACK-ASSUMED-" + Dimension.format(loadedHeight),
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }
  override public function revisionFingerprint():Null<String> return BomRevision.fingerprint([
    "PINION-DISC-PACK",
    materialSpec(),
    ComponentNumberKey.encode(loadedHeight)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(materia.cad.parametric.recording.Outline(5, 0).line(11, 0).to("outside", 11, loadedHeight).line(5,
      loadedHeight).close("bore").turned(b),
      "Disc pack");
}

/** Upper spring cup fixed to the carrier's rear lug. The centre clears the
 * adjuster's guide pilot, so it does not bypass the spring's axial compliance. */
class PinionSpringCup extends MachineComponent {
  public function new(drawing:String) {
    super("PINION-SPRING-CUP-24X3", "Machined pinion spring cup", "steel C45");
    declareDrawingNumber(drawing);
    addFacet(ProcurementIntent(Make("machining")));
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
  }
  override public function revisionFingerprint():Null<String> return BomRevision.fingerprint([
    drawingNumber,
    materialSpec()
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(materia.cad.parametric.recording.Outline(4.25, 0).line(12, 0).to("outside", 12, 3).line(4.25,
      3).close("bore").turned(b), "Spring cup");
}
