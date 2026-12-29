import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Model;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Vector;
import materia.casting.CastingDraftSections;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns as P;
import materia.machine.component.PartRecordings;

class DraftGeometryTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  public static function main():Void run();
  public static function run():Void {
    final body:Array<materia.casting.CastingPrism> = [{
      id: "body",
      profile: [{x: -60.0, y: -50.0}, {x: 60.0, y: -50.0}, {x: 60.0, y: 50.0}, {x: -60.0, y: 50.0}],
      height: 80,
      pose: F.identity()
    }];
    final baseFeature = P.box("drafted-former", ServiceOpening, [P.face("body.z-max")], 40, 30, 61, {z: 20});
    var feature:CastingFeature = {
      id: baseFeature.id,
      kind: baseFeature.kind,
      geometry: baseFeature.geometry,
      openings: baseFeature.openings,
      draft: {degrees: 2, axis: baseFeature.draft.axis},
      cornerRadius: baseFeature.cornerRadius,
      owner: baseFeature.owner,
      adjustable: baseFeature.adjustable
    };
    final sections = CastingDraftSections.derive(body, feature);
    final offset = 60 * Math.tan(2 * Math.PI / 180);
    Scope.run(scope -> {
      final former = scope.own(materia.machine.structural.CastingProfileCad.drafted(sections));
      final cavity =
        scope.own(materia.machine.structural.CastingCavityCad.part(materia.casting.CastingCavities.derive(body,
        [feature])[0]));
      final missing = scope.own(former.subtractAll([cavity])), extra = scope.own(cavity.subtractAll([former]));
      check(missing.volume() + extra.volume() < 1e-7,
        "authoritative source cavity realizes the same drafted section geometry");
      final expression = materia.casting.CastingCavities.region(materia.casting.CastingCavities.derive(body,
        [feature])[0]);
      final restored = scope.own(materia.machine.structural.CastingRegionCad
        .part(materia.casting.CastingRegion.CastingRegionCodec
        .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(materia.project.CanonicalJson
        .write(materia.casting.CastingRegion.CastingRegionCodec.record(expression))))));
      final lost = scope.own(cavity.subtractAll([restored])), added = scope.own(restored.subtractAll([cavity]));
      check(lost.volume() + added.volume() < 1e-7,
        "serialized finished-region expression reconstructs the source cavity exactly");
      final volume:materia.tooling.casting.CastingMoldPlan.MoldVolume = {
        id: "drafted-former",
        material: materia.tooling.casting.CastingMoldPlan.MoldPartMaterial.FormerStock,
        pieces: [],
        profiles: [],
        cuts: [],
        regions: [expression]
      };
      final component = materia.machine.tooling.ToolingVolume.fromVolume(volume);
      final rebuilt = scope.own(component.geometry());
      final gap = scope.own(cavity.subtractAll([rebuilt])), excess = scope.own(rebuilt.subtractAll([cavity]));
      check(gap.volume() + excess.volume() < 1e-7,
        "portable tooling volume rebuilds its exact region without the source document");
      final expected = 60 * (40 * 30 - (40 + 30) * offset + 4 * offset * offset / 3);
      check(former.valid() && Math.abs(former.volume() - expected) < 1e-6,
        "drafted rectangular former has analytic wall-slope volume");
      final envelope = scope.own(PartRecordings.evaluate(b -> b.block(120, 100, 80))),
        resin = scope.own(envelope.subtractAll([former]));
      final sweep = scope.own(materia.machine.tooling.SweptRemoval.sweep(former, Vector(0, 0, 100)));
      final overlap = scope.own(Model(sweep.shape.common(resin.shape)));
      check(overlap.shape.volume() < 1e-7, "exact continuous sweep clears resin toward the declared opening");
      final reverse = scope.own(materia.machine.tooling.SweptRemoval.sweep(former, Vector(0, 0, -100)));
      final blocked = scope.own(Model(reverse.shape.common(resin.shape)));
      check(blocked.shape.volume() > 1, "reverse withdrawal is blocked by actual casting material");
      return former;
    }).close();
    final roundedFeature:CastingFeature = {
      id: feature.id,
      kind: feature.kind,
      geometry: feature.geometry,
      openings: feature.openings,
      draft: feature.draft,
      cornerRadius: 4,
      owner: feature.owner,
      adjustable: feature.adjustable
    };
    feature = roundedFeature;
    Scope.run(scope -> {
      final rounded =
        scope.own(materia.machine.structural.CastingProfileCad.drafted(CastingDraftSections.derive(body,
        feature)));
      final squareVolume = 60 * (1200 - 70 * offset + 4 * offset * offset / 3);
      final expected = squareVolume - (4 - Math.PI) * 60 * (16 - 4 * offset + offset * offset / 3);
      check(rounded.valid() && Math.abs(rounded.volume() - expected) < 1e-5,
        "rounded draft loft retains exact changing corner radii");
      final swept = scope.own(materia.machine.tooling.SweptRemoval.sweep(rounded, Vector(0, 0, 100)));
      final openingArea = 1200 - (4 - Math.PI) * 16;
      check(Math.abs(swept.volume() - expected - 100 * openingArea) < 1e-4,
        "rounded draft uses an exact conical sweep with the analytic nested-section volume");
      final transverse = scope.own(materia.machine.tooling.SweptRemoval.sweep(rounded, Vector(100, 0, 0)));
      final projectedArea = 60 * (30 - offset);
      check(transverse.valid() && Math.abs(transverse.volume() - expected - 100 * projectedArea) < 1e-4,
        "transverse conical sweep matches the analytic convex projection volume");
      var failure = "";
      try {
        final oblique = materia.machine.tooling.SweptRemoval.sweep(rounded, Vector(100, 0, 100));
        oblique.close();
      } catch (error:Exception) failure = '$error';
      final unsupportedAt = failure.find("Unsupported removal boundary surface");
      check(failure.startsWith("Boundary face ") && unsupportedAt != null
        && !unsupportedAt.equals(failure.startIndex()),
        "unimplemented oblique cone sweeps remain explicit: " + failure);
      return rounded;
    }).close();
    Scope.run(scope -> {
      var twisted = scope.own(PartRecordings.evaluate(b -> b.loft([
        b.polyline([
          Vector(-20, -15, 0),
          Vector(20, -15, 0),
          Vector(20, 15, 0),
          Vector(-20, 15, 0)
        ], true),
        b.polyline([
          Vector(-19, -15, 60),
          Vector(20, -15, 60),
          Vector(20, 15, 60),
          Vector(-20, 15, 60)
        ], true)
      ], true))),
        nonplanar = 0;
      for (index in 0...twisted.shape.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = twisted.shape.subshape(CadKit.ShapeKind.Face, index);
        if (face.surfaceKind() == CadKit.SurfaceKind.BSpline) nonplanar++;
        face.close();
      }
      check(twisted.valid() && nonplanar > 0,
        "twisted bilinear patches cannot be classified as planes from corner normals");
      var failure = "";
      try scope.own(materia.machine.tooling.SweptRemoval.sweep(twisted,
        Vector(0, 0, 100))) catch (error:Exception) failure = '$error';
      check(failure.contains("Unsupported removal boundary surface"),
        "unsupported curved sweep still rejects a twisted loft");
      return twisted;
    }).close();
    Scope.run(scope -> {
      final a = materia.casting.CastingRegion.Placed({
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(20, 20, 20)),
        pose: F.identity()
      });
      final b = materia.casting.CastingRegion.Placed({
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(20, 20, 20)),
        pose: F.translation(0, 0, 20)
      });
      final contact =
        scope.own(materia.machine.structural.CastingRegionCad.part(materia.casting.CastingRegion.Intersection([
          a,
          b
        ])));
      check(contact.isEmpty() && contact.volume() == 0, "face-only region intersection is empty solid material");
      final remainder = scope.own(materia.machine.structural.CastingRegionCad.part(materia.casting.CastingRegion.Union([
        materia.casting.CastingRegion.Difference(a, [a]),
        b
      ])));
      check(Math.abs(remainder.volume() - 8000) < 1e-7,
        "empty subtraction operands do not invent material in a region union");
      return remainder;
    }).close();
    println("DraftGeometryTests: " + assertions + " assertions passed");
  }
}
