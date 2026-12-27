package machinekit.assembly;

import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.threads.ThreadSpec;
import cadkit.threads.ThreadedFace.ThreadStart;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.FlangeBearingHousing;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** Aluminium fixture plate with four independently named taps on the housing's bolt square. */
class FlangeTappedPlate extends MachineComponent {
  public final housing:FlangeBearingHousing;
  public final screw:SocketHeadCapScrew;
  public final thickness:Float;
  public final width:Float;
  public final tapDepth:Float;
  public final holeShift:Float;
  public final thread:ThreadSpec;

  public function new(housing:FlangeBearingHousing,
      screw:SocketHeadCapScrew,
      thickness:Float = 20,
      tapDepth:Float = 16,
      holeShift:Float = 0,
      thread:Null<ThreadSpec> = null,
      edgeMargin:Float = 10) {
    if (!Math.isFinite(thickness) || !Math.isFinite(tapDepth)
      || !Math.isFinite(holeShift) || !Math.isFinite(edgeMargin) || thickness <= 0 || tapDepth <= 0
      || tapDepth > thickness || edgeMargin < 10) {
      throw "Fixture tap depth and edge margin must fit its plate";
    }
    var nominal = thread ?? screw.thread.mating();
    if (!nominal.internal) throw "Fixture plate requires an internal thread";
    var key = materia.project.CanonicalJson.write([
      housing.designation,
      screw.designation,
      nominal.designation,
      '${nominal.starts}',
      '${nominal.hand}',
      '${nominal.profile}',
      nominal.toleranceClass,
      [
        housing.face,
        thickness,
        tapDepth,
        holeShift,
        edgeMargin,
        nominal.majorDiameter,
        nominal.pitch,
        screw.spec.tapDrill
      ].map(machinekit.component.ComponentNumberKey.encode).join(":")
    ]);
    super(machinekit.component.PartNumbers.geometry("FLANGEPLATE", "TAPPED", key),
      "Tapped flange fixture plate",
      "aluminium 6061",
      true);
    this.housing = housing;
    this.screw = screw;
    this.thickness = thickness;
    this.width = housing.face + 2 * edgeMargin;
    this.tapDepth = tapDepth;
    this.holeShift = holeShift;
    this.thread = nominal;
    addFacet(new machinekit.component.ProcurementIntent(NotSupplied));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, thickness));
    // Keep each tapped opening clear of the simulation hull. Circumscribed
    // square cutouts are a compact proxy that slightly enlarges each round
    // drill opening; the lower unthreaded web remains a solid box.
    var radialClearance = (screw.spec.tapDrill - screw.thread.externalMinorDiameter()) / 2;
    if (!Math.isFinite(radialClearance)
      || radialClearance <= 0) {
      throw "Tapped-plate collision needs positive screw-to-bore clearance";
    }
    var centers = [for (point in housing.boltPattern()) new Vector(point.x + holeShift, point.y)];
    var pieces = machinekit.component.CollisionHullFacet.aroundCircularOpenings(width,
      width,
      thickness - tapDepth,
      thickness,
      centers,
      screw.spec.tapDrill / 2).hulls;
    if (thickness > tapDepth) {
      pieces = machinekit.component.CollisionHullFacet.fromBoxes([[
        -width / 2,
        -width / 2,
        0,
        width / 2,
        width / 2,
        thickness - tapDepth
      ]]).hulls.concat(pieces);
    }
    addFacet(new machinekit.component.CollisionHullFacet(pieces));
  }

  override function get_bom():machinekit.component.BomItem {
    var item = super.get_bom();
    return {
      partNumber: "FIX-TAP-" + thread.designation.toUpperCase() + "-W" + Dimension.format(width)
        + "-T" + Dimension.format(thickness) + "-D" + Dimension.format(tapDepth) + "-X" + Dimension.format(holeShift),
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
  override public function revisionFingerprint():Null<String> {
    var housingRevision = housing.bom.fingerprint, screwRevision = screw.bom.fingerprint;
    if (housingRevision == null || screwRevision == null) return null;
    var number = machinekit.component.ComponentNumberKey.encode;
    return machinekit.component.BomRevision.fingerprint([
      "FlangeTappedPlate",
      materialSpec(),
      housingRevision,
      screwRevision,
      number(width),
      number(thickness),
      number(tapDepth),
      number(holeShift),
      thread.designation,
      number(thread.majorDiameter),
      number(thread.pitch),
      '${thread.starts}',
      '${thread.hand}',
      '${thread.profile}',
      thread.toleranceClass,
      number(screw.spec.tapDrill)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var half = width / 2;
    var body = b.label(b.boxBetween(-half, half, -half, half, 0, thickness), "Plate");
    if (detail == Envelope) return body;
    var taps:Array<Feature> = [for (k => point in housing.boltPattern()) {
      var bore = b.label(b.cylinderZ(screw.spec.tapDrill / 2, thickness - tapDepth, thickness, point.x + holeShift,
        point.y), 'Bolt ${k + 1}');
      b.thread(bore, "cyl.side", thread, AxisMaximum, tapDepth);
    }];
    return b.label(b.cutAll(body, taps), "Tapped holes");
  }
}
