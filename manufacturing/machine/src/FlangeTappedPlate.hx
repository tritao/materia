package materia.machine.assembly;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.FlangeBearingHousing;
import materia.machine.standard.SocketHeadCapScrew;

/** Aluminium fixture plate with four independently named taps on the housing's bolt square. */
class FlangeTappedPlate extends MachineComponent {
  public final width:Float;
  public final thread:ThreadSpec;

  public function new(public final housing:FlangeBearingHousing,
      public final screw:SocketHeadCapScrew,
      public final thickness:Float = 20,
      public final tapDepth:Float = 16,
      public final holeShift:Float = 0,
      thread:Null<ThreadSpec> = null,
      edgeMargin:Float = 10) {
    if (!Math.isFinite(thickness) || !Math.isFinite(tapDepth)
      || !Math.isFinite(holeShift) || !Math.isFinite(edgeMargin) || thickness <= 0 || tapDepth <= 0
      || tapDepth > thickness || edgeMargin < 10) {
      throw "Fixture tap depth and edge margin must fit its plate";
    }
    final nominal = thread ?? screw.thread.mating();
    if (!nominal.internal) throw "Fixture plate requires an internal thread";
    final key = materia.project.CanonicalJson.write([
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
      ].map(materia.machine.component.ComponentNumberKey.encode).join(":")
    ]);
    super(materia.machine.component.PartNumbers.geometry("FLANGEPLATE", "TAPPED", key),
      "Tapped flange fixture plate",
      "aluminium 6061",
      true);
    this.width = housing.face + 2 * edgeMargin;
    this.thread = nominal;
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, thickness));
    // Keep each tapped opening clear of the simulation hull. Circumscribed
    // square cutouts are a compact proxy that slightly enlarges each round
    // drill opening; the lower unthreaded web remains a solid box.
    final radialClearance = (screw.spec.tapDrill - screw.thread.externalMinorDiameter()) / 2;
    if (!Math.isFinite(radialClearance)
      || radialClearance <= 0) {
      throw "Tapped-plate collision needs positive screw-to-bore clearance";
    }
    final centers = [for (point in housing.boltPattern()) Vector(point.x + holeShift, point.y)];
    var pieces = materia.machine.component.CollisionHullFacet.aroundCircularOpenings(width,
      width,
      thickness - tapDepth,
      thickness,
      centers,
      screw.spec.tapDrill / 2).hulls;
    if (thickness > tapDepth) {
      pieces = materia.machine.component.CollisionHullFacet.fromBoxes([[
        -width / 2,
        -width / 2,
        0,
        width / 2,
        width / 2,
        thickness - tapDepth
      ]]).hulls.concat(pieces);
    }
    addFacet(materia.machine.component.CollisionHullFacet(pieces));
  }

  override function get_bom():materia.machine.component.BomItem {
    final item = super.get_bom();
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
    final housingRevision = housing.bom.fingerprint;
    final screwRevision = screw.bom.fingerprint;
    if (housingRevision == null || screwRevision == null) return null;
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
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
    final half = width / 2;
    final body = b.label(b.boxBetween(-half, half, -half, half, 0, thickness), "Plate");
    if (detail == Envelope) return body;
    final taps:Array<Feature> = [for (k => point in housing.boltPattern()) {
      final bore = b.label(b.cylinderZ(screw.spec.tapDrill / 2, thickness - tapDepth, thickness, point.x + holeShift,
        point.y), 'Bolt ${k + 1}');
      b.thread(bore, "cyl.side", thread, AxisMaximum, tapDepth);
    }];
    return b.label(b.cutAll(body, taps), "Tapped holes");
  }
}
