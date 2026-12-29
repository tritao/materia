import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.casting.Box3;
import materia.casting.BoxAlgebra;
import materia.casting.CastingRecordCodec as R;
import materia.project.FileAccess;

/** One X position of the beam screen; relative deflections are radial then vertical, in micrometres. */
typedef FoundationBeamSample = {
  var xMm:Float;
  var movingLoadWorkXMm:Float;
  var oldRelativeRadialVerticalUm:Array<Float>;
  var newRelativeRadialVerticalUm:Null<Array<Float>>;
  var footReactionN:Array<Float>;
}

/** Preliminary assumed-stiffness evidence, not FEA or a structural certification. */
class FlexsplineHobberBaseReport {
  static function beam(x:Float, a:Float, force:Float, ei:Float, l:Float = 860):Array<Float> {
    final b = l - a;
    return x <= a ? [
      force * b * x * (l * l - b * b - x * x) / (6 * l * ei),
      force * b * (l * l - b * b - 3 * x * x) / (6 * l * ei)
    ] : [
      force * a * (l - x) * (l * l - a * a - (l - x) * (l - x)) / (6 * l * ei),
      -force * a * (l * l - a * a - 3 * (l - x) * (l - x)) / (6 * l * ei)
    ];
  }
  public static function measure(machine:FlexsplineHobber) {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root
      + "/machines/flexspline-hobber/checks/evidence/BASELINE_FOUNDATIONS.json").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Cannot find typed foundation baseline";
      root = parent;
    }
    final raw = R.parseJsonObject(FileAccess.readText(root
      + "/machines/flexspline-hobber/checks/evidence/BASELINE_FOUNDATIONS.json"));
    if (raw.string("format") != "machinekit.foundation-baseline"
      || raw.int("version") != 3) {
      throw "Unsupported foundation baseline format/version";
    }
    final oldMoving = R.jsonNumber(raw, "movingXKg");
    final oldColumn = R.jsonNumber(R.requireFieldObject(raw, "column", "foundation baseline"), "massKg");
    final oldInserts = R.jsonNumber(raw, "columnInsertMassKg");
    final body = machine.bed.body;
    final unsupported =
      body.finishedCavities().filter(cavity -> !materia.casting.CastingCavities.supportsBoxes(cavity));
    final cells = unsupported.length == 0 ? body.materialBoxes() : null;
    final oldCells:Array<Box3> =
      [for (cell in R.jsonArray(R.requireFieldObject(raw, "base", "foundation baseline"), "cells")) {
        final row = R.requireObject(cell, "foundation cell");
        {
          x: R.jsonNumber(row, "x"),
          y: R.jsonNumber(row, "y"),
          z: R.jsonNumber(row, "z"),
          width: R.jsonNumber(row, "width"),
          depth: R.jsonNumber(row, "depth"),
          height: R.jsonNumber(row, "height")
        };
      }];
    final nativeBody = body.geometry();
    final nativeVolume = nativeBody.volume();
    nativeBody.close();
    if (cells != null && Math.abs(BoxAlgebra.volume(cells) - nativeVolume)
      > nativeVolume * 1e-9) {
      throw "Casting collision/beam cells disagree with exact CAD volume";
    }
    final span = HobberSkeleton.reference().xNominal().footSpan;
    final half = span / 2;
    final oldI = BoxAlgebra.minimumIy(oldCells, -430, 430);
    final e = 35000.0;
    final newI:Null<Float> = cells == null ? null : BoxAlgebra.minimumIy(cells, -half, half);
    var baseKg = 0.0;
    var columnKg = 0.0;
    var total = 0.0;
    for (m in machine.components()) {
      final mass = m.component.massProperties().mass;
      total += mass;
      if (m.id.startsWith("bed/")) baseKg += mass;
      if (m.id.startsWith("column/")) columnKg += mass;
    }
    final def = machine.definition();
    function group(axis:String):Map<String, Bool> {
      final result:Map<String, Bool> = [];
      final key = axis;
      result.set(def.joints.filter(j -> j.id == key)[0].child, true);
      var changed = true;
      while (changed) {
        changed = false;
        for (j in def.joints) {
          if (result.exists(j.parent) && !result.exists(j.child)) {
            result.set(j.child, true);
            changed = true;
          }
        }
      }
      return result;
    }
    final ids = group("X");
    final ys = group("Y");
    final zs = group("Z");
    var movingY = 0.0;
    var movingZ = 0.0;
    for (m in machine.components()) {
      final mass = m.component.massProperties().mass;
      if (ys.exists(m.id)) movingY += mass;
      if (zs.exists(m.id)) movingZ += mass;
    }
    var moving = 0.0;
    for (m in machine.components()) {
      if (ids.exists(m.id)) moving += m.component.massProperties().mass;
    }
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    final canonical = F.inverse(HobberSkeleton.reference().workFrame());
    final samples:Array<FoundationBeamSample> = [];
    final oldLo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final oldHi = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    final newLo = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final newHi = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    var worstFoot = 0.0;
    for (i in 0...21) {
      final x = HobberSkeleton.reference().xMin
        + (HobberSkeleton.reference().xRetract - HobberSkeleton.reference().xMin) * i / 20;
      final legalX = Math.max(machine.travel[0].lower,
        x);
      state.setJoint("X", legalX);
      state.forwardKinematics();
      var loadX = 0.0;
      var allX = 0.0;
      var allY = 0.0;
      for (m in machine.components()) {
        final mass = m.component.massProperties();
        final p = F.compose(canonical, state.worldPose(m.id));
        final c = F.transformPoint(p, mass.centreOfMass.x, mass.centreOfMass.y, mass.centreOfMass.z);
        var cx = c.x;
        if (ids.exists(m.id)) {
          cx += x - legalX;
          loadX += mass.mass * cx;
        }
        allX += mass.mass * cx;
        allY += mass.mass * c.y;
      }
      loadX /= moving;
      final a = loadX + 180;
      if (a <= 0 || a >= span) throw "Moving weight lies outside beam support span";
      final ov = beam(a, a, oldMoving * 9.80665, e * oldI);
      final ot = beam(180, a, oldMoving * 9.80665, e * oldI);
      final oldError = [(121 * ov[1] - 233 * ot[1]) * 1000, (ov[0] - ot[0]) * 1000];
      var newError:Null<Array<Float>> = null;
      final sectionI = newI;
      if (sectionI != null) {
        final nv = beam(a, a, moving * 9.80665, e * sectionI, span);
        final nt = beam(180,
          a,
          moving * 9.80665,
          e * sectionI,
          span);
        newError = [
          (121 * nv[1] - (363 - HobberSkeleton.reference().nativeTableSeat) * nt[1]) * 1000,
          (nv[0] - nt[0]) * 1000
        ];
        for (k in 0...2) {
          newLo[k] = Math.min(newLo[k], newError[k]);
          newHi[k] = Math.max(newHi[k], newError[k]);
        }
      }
      for (k in 0...2) {
        oldLo[k] = Math.min(oldLo[k], oldError[k]);
        oldHi[k] = Math.max(oldHi[k], oldError[k]);
      }
      final rear = (allX / total + 180) / span;
      final front = 1 - rear;
      final skew = (allY / total) / 330;
      final reactions = [(front - skew) / 2, (front + skew) / 2, rear];
      for (r in reactions) {
        if (r <= 0) throw "Machine centre of mass leaves three-foot support triangle";
        worstFoot = Math.max(worstFoot, r * total * 9.80665);
      }
      samples.push({
        xMm: x,
        movingLoadWorkXMm: loadX,
        oldRelativeRadialVerticalUm: oldError,
        newRelativeRadialVerticalUm: newError,
        footReactionN: [for (r in reactions) r * total * 9.80665]
      });
    }
    final oldRange = Math.sqrt(Math.pow(oldHi[0] - oldLo[0], 2) + Math.pow(oldHi[1] - oldLo[1], 2));
    final newRange:Null<Float> = newI == null
      ? null : Math.sqrt(Math.pow(newHi[0] - newLo[0], 2) + Math.pow(newHi[1] - newLo[1],
      2));
    final allocation = materia.gear.Iso1328.tolerance(machine.spec, "Falpha", 6) * 0.2;
    if (body.massProperties().mass / moving < 5) throw "Base-to-X moving mass ratio below 5:1";
    if (newRange != null
      && 2 * newRange > allocation) {
      throw "Base needs resizing: assumed 0.5x E deflection exceeds profile allocation";
    }
    final work = machine.workOrigin.z;
    if (work < 950 || work > 1100) throw "Work height outside target";
    if (worstFoot > 15000) throw "Levelling foot exceeds assumed 15 kN design target";
    return {
      baseCastingKg: body.massProperties().mass,
      baseAssemblyKg: baseKg,
      machineKg: total,
      baseToMovingMassRatio: {
        X: body.massProperties().mass / moving,
        Y: body.massProperties().mass / movingY,
        Z: body.massProperties().mass / movingZ
      },
      column: {
        beforeCastingKg: oldColumn,
        afterCastingKg: machine.column.body.massProperties().mass,
        beforeAssemblyKg: oldColumn + oldInserts,
        afterAssemblyKg: columnKg
      },
      beforeLoadingRevision: raw.field("beforeLoadingRevision"),
      dimensionsMm: [body.parameterNumber("width"), body.parameterNumber("depth"),
        body.parameterNumber("height")],
      workingHeightMm: work,
      feet: {
        count: 3,
        radialSpacingMm: span,
        frontTangentialSpacingMm: 660,
        heightMm: 47,
        floorClearanceMm: 47,
        overallFootEnvelopeMm: 232,
        pocketRoofAboveCastingBottomMm: 160,
        removableSeat: true,
        worstReactionN: worstFoot,
        assumedTargetPerFootN: 15000,
        vibrationMounts: false
      },
      table: {
        form: (machine.table is materia.machine.assembly.PurchasedRotaryTable) ? "purchased" : "built",
        faceDiameterMm: machine.tableSpec.number("faceDiameter"),
        heightMm: machine.tableSpec.number("height"),
        throughBoreMm: machine.tableSpec.number("bore"),
        seatWorkZMm: HobberSkeleton.reference().nativeTableSeat,
        fieldValues: machine.tableSpec.report(),
        basis: "per-field catalog/measured/assumed data; face/flange/centering provisional; bearing construction not claimed"
      },
      coolantReservedLitres: 7.92,
      castingVolumeMm3: nativeVolume,
      beam: {
        status: newI == null ? "unsupported" : "pass",
        rule: "foundation.beam.nonbox",
        sourceFeatureIds: [for (cavity in unsupported) cavity.featureId],
        youngsNPerMm2: e,
        spanMm: span,
        oldMinimumIyMm4: oldI,
        newMinimumIyMm4: newI,
        oldChangeBoundUm: oldRange,
        newChangeBoundUm: newRange,
        atHalfModulusChangeBoundUm: newRange == null ? null : 2 * newRange,
        assumedProfileAllocationUm: allocation,
        passed: newI != null,
        samples: samples,
        basis: "Simply supported Euler-Bernoulli beam; minimum net orthogonal casting section over foot span, steel ignored; X-group weight lumped at its measured CAD mass centre; full mechanism X25..retract evaluated by exact prismatic COM translation, reference moving mass; old 210 mm bed uses its original 860 mm support span over the new X range; previous heavy-plinth/full-stroke result is retained separately; 121 mm guide Abbe height; current work-to-table-seat lever follows TABLE_SEAT; old table lever233 mm; bound combines radial and vertical peak-to-peak changes. Assumed E sensitivity 0.5x..2x. Excludes floor/foot compliance, torsion, joints, local contact and modes; external FEA remains open."
      }
    };
  }
}
