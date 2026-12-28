package materia.tooling.casting;

import materia.casting.BoxAlgebra;
import materia.casting.InsertSpec.InsertBodyCodec as InsertBodies;

import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.CastingMoldPlan.CastingMoldOptions;
import materia.tooling.casting.CastingMoldPlan.HandlingPlan;

/** Exact box moments retain their algebraic path. Non-box source geometry
 * uses the application kernel, with results expressed in mm/kg. */
class CastHandling {
  /** Resin quantity of the complete source casting. Cavities retain their exact
   * regions; anchor hardware outside the steel blank displaces mix as well.
   * Stock/layout bounds never enter this material calculation.
   */
  public static function resinVolume(d:ToolingDocument):Float {
    final region = materia.casting.CastingRegion.Difference(MoldRegions.envelope(d),
      [for (feature in d.input.features) MoldRegions.feature(d, feature.id)]);
    var volume = MoldRegions.volume(region, d.input.id);
    for (insert in d.input.inserts) {
      final spec:materia.casting.InsertSpec = {
        body: insert.body,
        holes: insert.holes,
        origin: insert.origin,
        interfaces: insert.interfaces,
        anchorage: insert.anchorage
      };
      volume -= materia.casting.InsertAnchorage.EmbeddedAnchors.moments(spec, true).volume;
    }
    if (!Math.isFinite(volume) || volume <= 0) throw "Casting requires positive resin volume: " + d.input.id;
    return volume;
  }

  /** Existing source mass calculation shared by handling and lifting proposals. */
  public static function moments(d:ToolingDocument):{massKg:Float,
    centerOfMassMoldMm:{x:Float, y:Float, z:Float}} {
    final unsupported = CastingBoxSupport.check(d.input, "tooling.handling.geometry",
      false).filter(check -> check.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported);
    if (unsupported.length > 0) {
      final kernel = CastingMoldPlanner.geometry;
      if (kernel == null) {
        throw "Unsupported exact handling geometry: "
          + [for (check in unsupported) check.affectedIds.join(", ")].join("; ");
      }
      final exact = kernel.castingMass(d), center = exact.centerOfMassMoldMm;
      for (value in [exact.massKg,
        center.x, center.y, center.z]) {
        if (!Math.isFinite(value)) throw "Nonfinite exact casting mass: " + d.input.id;
      }
      if (exact.massKg <= 0) throw "Casting handling requires positive mass";
      return exact;
    }
    final body = MoldRegions.boxes(MoldRegions.envelope(d));
    if (body == null) throw "Exact box handling requires a box source envelope: " + d.input.id;
    final resin = BoxAlgebra.subtract(body, [for (f in d.input.features) CastingMoldPlanner.featureBox(d, f)]);
    var mass = 0.0, mx = 0.0, my = 0.0, mz = 0.0;
    for (b in resin) {
      final kg = b.width * b.depth * b.height * d.recipe.mixDensityKgM3 * 1e-9;
      mass += kg;
      mx += kg * (b.x + b.width / 2);
      my += kg * (b.y + b.depth / 2);
      mz += kg * (b.z + b.height / 2);
    }
    for (i in d.input.inserts) {
      final dimensions = InsertBodies.box(i.body, i.id);
      final steel = materia.casting.InsertHoleGeometry.massProperties(dimensions.width,
        dimensions.depth,
        dimensions.height,
        InsertFixturePlanner.holes(i));
      final kg = steel.volume * d.recipe.steelDensityKgM3 * 1e-9;
      final center = F.transformPoint(F.compose(d.setup.sourceToMold, i.pose),
        steel.center.x,
        steel.center.y,
        steel.center.z);
      mass += kg;
      mx += kg * center.x;
      my += kg * center.y;
      mz += kg * center.z;
      final spec:materia.casting.InsertSpec = {
        body: i.body,
        holes: i.holes,
        origin: i.origin,
        interfaces: i.interfaces,
        anchorage: i.anchorage
      };
      for (exposedOnly in [true, false]) {
        final hardware = materia.casting.InsertAnchorage.EmbeddedAnchors.moments(spec, exposedOnly);
        final delta = hardware.volume * (exposedOnly ? -d.recipe.mixDensityKgM3 : d.recipe.steelDensityKgM3) * 1e-9;
        final point = F.transformPoint(F.compose(d.setup.sourceToMold, i.pose),
          hardware.center.x,
          hardware.center.y,
          hardware.center.z);
        mass += delta;
        mx += delta * point.x;
        my += delta * point.y;
        mz += delta * point.z;
      }
    }
    if (!Math.isFinite(mass) || !Math.isFinite(mx)
      || !Math.isFinite(my) || !Math.isFinite(mz) || mass <= 0) {
      throw "Casting handling requires positive mass";
    }
    return {massKg: mass, centerOfMassMoldMm: {x: mx / mass, y: my / mass, z: mz / mass}};
  }

  public static function plan(d:ToolingDocument, o:CastingMoldOptions):HandlingPlan {
    final source = moments(d);
    final relative = F.compose(o.serviceOrientation, F.inverse(d.setup.sourceToMold));
    final vertical = F.transformVector(relative, 0, 0, 1);
    return {
      liftingPoints: materia.casting.CastingLiftingPoint.CastingLiftingPoints
        .snapshot(materia.project.CanonicalJson.toJsonValue(materia.casting.CastingLiftingPoint.CastingLiftingPoints
        .records(d.input.liftingPoints))),
      requiresFlip: vertical.z < 1 - 1e-8,
      moldToService: relative,
      castingMassKg: source.massKg,
      centerOfMassMoldMm: source.centerOfMassMoldMm
    };
  }

  /** Source attachment declarations are distinct from equipment qualification.
   * Anchor holes are occupied and post-cast holes do not yet exist at the lift. */
  public static function liftingIds(d:ToolingDocument):Array<String> {
    final ids:Array<String> = [];
    for (point in d.input.liftingPoints) {
      final inserts = d.input.inserts.filter(insert -> insert.id == point.insertId);
      if (inserts.length == 1 && InsertFixturePlanner.holes(inserts[0]).count(hole -> hole.id == point.holeId
        && hole.thread != null) == 1) {
        ids.push(point.id);
      }
    }
    std.Comparison.sort(ids);
    return ids;
  }

  public static function sourceDeclared(d:ToolingDocument):Bool {
    final minimum = d.recipe.designReview.minimumLiftingPoints;
    return liftingIds(d).length >= (minimum == null || minimum < 1 ? 1 : minimum);
  }

  public static function qualified(d:ToolingDocument, o:CastingMoldOptions, p:HandlingPlan):Bool {
    for (q in o.liftingEvidence) {
      if (q.capacityKg < p.castingMassKg * d.recipe.handlingLoadFactor
        || q.verifiedMassKg < p.castingMassKg || q.attachmentIds.length == 0) {
        continue;
      }
      final c = p.centerOfMassMoldMm;
      final dx = c.x - q.centerOfMass.x;
      final dy = c.y - q.centerOfMass.y;
      final dz = c.z - q.centerOfMass.z;
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) > q.positionToleranceMm) continue;
      var valid = true;
      final seen = Map<String, Bool>();
      for (id in q.attachmentIds) {
        if (seen.exists(id)) valid = false;
        seen.set(id, true);
        if (q.method == CastInPoints) {
          if (!liftingIds(d).contains(id)) valid = false;
        } else if (d.input.envelope.count(e -> e.id == id) != 1) valid = false;
      }
      if (valid) return true;
    }
    return false;
  }
}
