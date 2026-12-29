import std.text.StringBuilder;
import materia.gear.ErrorBudget;
import materia.gear.ErrorBudget.BudgetSource;
import materia.gear.GearInspection;
import materia.gear.GearMeasurement;
import materia.gear.Iso1328;
import materia.stock.ring.RingGrid;
import materia.stock.ring.RingStock;
import materia.stock.hobbing.HobbingSweep;
import materia.stock.hobbing.IdealHobbingJob;
import materia.stock.hobbing.errors.FaceEndpointStock;
import materia.stock.hobbing.errors.HobbingErrorJob;
import materia.stock.hobbing.errors.HobbingErrorSource;
import materia.stock.hobbing.errors.InspectionRingStock;
import materia.stock.hobbing.errors.RingCompliance;

/** Reproducible physical source studies. Ideal baseline, independent simulated
    HB7 sync residual, and frozen HB10 radial loads: neither is injected twice. */
class FlexsplineHobberBudget {
  static function lookup(rows:Array<Array<Float>>, column:Int, t:Float):Float {
    if (t <= rows[0][0]) return rows[0][column];
    final last = rows.length - 1;
    if (t >= rows[last][0]) return rows[last][column];
    var lo = 0;
    var hi = last;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (rows[mid][0] <= t) lo = mid;
      else hi = mid;
    }
    return rows[lo][column] + (rows[hi][column] - rows[lo][column]) * (t - rows[lo][0]) / (rows[hi][0] - rows[lo][0]);
  }
  /** The `[time, value]` rows of the input field `name`. */
  static function history(inputs:std.json.JsonObject, name:String):Array<Array<Float>> {
    final rows = inputs.array(name);
    if (rows == null) throw "missing sync or radial history";
    return [for (row in rows) {
      final values = row.asList();
      if (values == null) throw 'invalid $name history row';
      [for (value in values) value.asNumber() ?? throw 'invalid $name history value'];
    }];
  }
  static function measurement(m:GearMeasurement):std.json.JsonValue {
    final values = std.json.JsonValue.Object(std.json.JsonObject.of([for (key in m.values.keys())
      std.json.JsonField(key, materia.project.CanonicalJson.toJsonValue(m.value(key)))]));
    final grades = std.json.JsonValue.Object(std.json.JsonObject.of([for (key in m.grades.keys())
      std.json.JsonField(key, materia.project.CanonicalJson.toJsonValue(m.grades.get(key)))]));
    return materia.project.CanonicalJson.toJsonValue({
      values: values,
      grades: grades,
      isoClass: m.isoClass,
      overallGrade: m.overallGrade,
      warnings: m.warnings,
      extrapolation: m.extrapolation,
      profileSourcePoints: m.profileSourcePoints,
      helixSourcePoints: m.helixSourcePoints,
      thicknessMm: m.thickness,
      profile: [for (t in m.profiles) t.filtered],
      lead: [for (t in m.helices) t.filtered],
      pitch: m.cumulativePitch,
      runoutMm: m.radialMeasurements
    });
  }
  public static function run(args:Array<String>):Void {
    if (args.length != 3) throw "reference-budget INPUTS.json OUTPUT_DIRECTORY pilot|engaged|baseline|SOURCE|all";
    final inputs = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(args[0]).unwrap());
    final output = args[1];
    final mode = args[2];
    final machine = FlexsplineHobber();
    final s = machine.spec;
    final cam = FlexsplineHobberCam.job(machine);
    final path = cam.passes[0];
    final forceInputs = inputs.object("force");
    if (forceInputs == null || forceInputs.bool("referenceForceAccepted") != true
      || forceInputs.bool("forceToleranceValidated") != true) {
      throw "HB10 accepted full-reference force inputs required";
    }
    if (Math.abs(materia.casting.CastingRecordCodec.number(forceInputs, "seconds") - cam.cuttingSeconds) > 1e-6
      || forceInputs.number("teeth") != s.teeth || forceInputs.number("moduleMm") != s.module
      || forceInputs.number("faceWidthMm") != s.faceWidth) {
      throw "force history does not match reference CAM";
    }
    final sync = history(inputs, "sync");
    final force = history(inputs, "radial");
    for (rows in [sync, force]) {
      if (rows.length < 2
        || rows[0][0] > 0 || rows[rows.length - 1][0] < cam.cuttingSeconds) {
        throw "incomplete history";
      }
      for (i in 0...rows.length) {
        for (v in rows[i]) {
          if (!Math.isFinite(v)) throw "non-finite history";
        }
        if (i > 0 && rows[i][0] <= rows[i - 1][0]) throw "history times must increase";
      }
    }
    if (inputs.number("masterCounts") != machine.spindle.encoder.countsPerRevolution)
      throw "sync trace master encoder differs from installed part";
    final support = FlexsplineHobberChecks.installedSupport(machine);
    if (!support.supportsRim) throw "reference sleeve does not support tooth band";
    final wall = RingCompliance(s.rootRadius() - 0.3,
      0.6,
      s.faceWidth,
      210000,
      support.stiffness,
      "Assumed sleeve/contact estimate; supported rim checked; oil n=2 stiffness zero");
    final syncBasis = inputs.string("syncBasis");
    if (syncBasis == null) throw "missing syncBasis";
    final syncSource = HobbingErrorSource.measuredSync("HB7 electronic gearbox",
      t -> lookup(sync, 1, t),
      syncBasis);
    final sources = FlexsplineHobberErrors.sources(machine, t -> Math.max(0, lookup(force, 1, t)), wall, syncSource);
    final motion = IdealHobbingJob(s, machine.hob.design, cam.rpm, path.revolutions, 0.5, path.zStart);
    final profile = s.profile();
    final inspection = GearInspection(s,
      profile.rootJoinRadius() + 0.01 * (profile.tipJoinRadius() - profile.rootJoinRadius()));
    final radialStep = 0.0015;
    final axialStep = 0.04;
    final tolerance = 0.000025;
    var threads = 8;
    final configuredThreads = std.process.Environment.variable("HOBBER_BUDGET_THREADS");
    if (configuredThreads != null) {
      final parsed = (switch Int.parse(configuredThreads.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (parsed == null || parsed < 1 || parsed > 20) throw "threads must be 1..20";
      threads = parsed;
    }
    final faceEndpoints = std.process.Environment.variable("HOBBER_BUDGET_LEGACY_ENDS") != "1";
    final grid = RingStock.fromGearBlank(s, wall.wall, radialStep, axialStep);
    final passes = motion.schedule(grid.grid);
    grid.dispose();
    final knots = [for (row in sync) row[0]].concat([for (row in force) row[0]]);
    final metadata = {
      tableSignature: machine.tableSpec.signature(),
      tableFields: machine.tableSpec.report(),
      tableScope: "Installed rotary data; syncBasis identifies the independent assumed plant, not measured bought-table servo response",
      moduleMm: s.module,
      teeth: s.teeth,
      faceWidthMm: s.faceWidth,
      threads: threads,
      sweepToleranceMm: tolerance,
      pathToleranceMm: tolerance / 16,
      radialStepMm: radialStep,
      axialStepMm: axialStep,
      windows: passes.length,
      sourceIds: [for (source in sources) source.id],
      forceSettings: forceInputs,
      forceInterpolation: inputs.field("forceInterpolation"),
      syncBasis: syncBasis,
      supportStiffnessNPerMm: support.stiffness,
      scope: "complete HB8 feed stroke; fixed baseline HB10 load history; simulated HB7 servo, assumed plant; m0.3 ISO extrapolation only"
    };
    std.fs.Files.writeText(output + "/" + (mode == "all" ? "settings" : mode + "-settings") + ".json",
      materia.project.CanonicalJson.write(metadata)).unwrap();
    println("REFERENCE_BUDGET_SETTINGS " + materia.project.CanonicalJson.write(metadata));
    _ = std.io.Stdio.stdout().flush();
    if (mode == "geometry-speed") {
      final reference = InspectionRingStock.create(RingGrid(s.rootRadius() - wall.wall, s.tipRadius(), 0, s.faceWidth,
        radialStep, axialStep),
        inspection);
      final candidate = InspectionRingStock.create(RingGrid(s.rootRadius() - wall.wall, s.tipRadius(), 0, s.faceWidth,
        radialStep, axialStep),
        inspection);
      if (reference == null || candidate == null) throw "reference inspection domains unavailable";
      final a = FaceEndpointStock(reference,
        reference.stocks, reference.grid, s.faceWidth);
      final b = FaceEndpointStock(candidate,
        candidate.stocks,
        candidate.grid,
        s.faceWidth);
      for (part in a.stocks.concat(b.stocks)) part.setThreads(threads);
      final previous = std.process.Environment.variable("STOCKKIT_RAKE_BATCH_DOMAINS");
      std.process.Environment.setVariable("STOCKKIT_RAKE_BATCH_DOMAINS", "1");
      final span = Math.ceil(machine.hob.parameterNumber("height") / (2 * machine.hob.design.axialPitch)) + 2;
      final seed = HobbingSweep(machine.hob.design,
        -span, span, 0.002);
      final first = 30000;
      final count = 100;
      final started = std.time.Clock.unixTime();
      for (pass in passes.slice(first - 2400, first)) seed.cutPassMany(a.stocks, motion.axesAt, pass, 0.002 / 16);
      seed.dispose();
      for (i in 0...a.stocks.length) {
        final saved = a.stocks[i].snapshot();
        b.stocks[i].restore(saved);
        saved.dispose();
      }
      println("GEOMETRY_SEED_SECONDS " + (std.time.Clock.unixTime() - started));
      _ = std.io.Stdio.stdout().flush();
      std.process.Environment.setVariable("STOCKKIT_RAKE_BATCH_DOMAINS", "0");
      final baselineSweep = HobbingSweep(machine.hob.design, -span, span, tolerance);
      std.process.Environment.setVariable("STOCKKIT_RAKE_BATCH_DOMAINS", "1");
      final candidateSweep = HobbingSweep(machine.hob.design, -span, span, tolerance);
      std.process.Environment.setVariable("STOCKKIT_RAKE_BATCH_DOMAINS", previous ?? "");
      final sorted:Array<Float> = [];
      var i = 0;
      var j = 0;
      while (i < sync.length || j < force.length) {
        final t = j >= force.length || (i < sync.length && sync[i][0] < force[j][0]) ? sync[i++][0] : force[j++][0];
        if (sorted.length == 0 || t > sorted[sorted.length - 1]) sorted.push(t);
      }
      var baselineSeconds = 0.0;
      var candidateSeconds = 0.0;
      var baselinePoses = 0;
      var candidatePoses = 0;
      var index = 0;
      for (pass in passes.slice(first, first + count)) {
        var lo = 0;
        var hi = sorted.length;
        while (lo < hi) {
          final mid = (lo + hi) >> 1;
          if (sorted[mid] <= pass.start) lo = mid + 1;
          else hi = mid;
        }
        final local:Array<Float> = [];
        while (lo < sorted.length && sorted[lo] < pass.end) local.push(sorted[lo++]);
        function baseline():Void {
          final begin = std.time.Clock.unixTime();
          baselinePoses += baselineSweep.cutPassMany(a.stocks, motion.axesAt, pass, tolerance / 16, 0.001, local);
          baselineSeconds += std.time.Clock.unixTime() - begin;
        }
        function trial():Void {
          final begin = std.time.Clock.unixTime();
          candidatePoses += candidateSweep.cutPassMany(b.stocks, motion.axesAt, pass, tolerance / 16, 0.001, local);
          candidateSeconds += std.time.Clock.unixTime() - begin;
        }
        if (index++ % 2 == 0) {
          baseline();
          trial();
        } else {
          trial();
          baseline();
        }
      }
      var exact = true;
      var maxArc = 0.0;
      for (stockIndex in 0...a.stocks.length) {
        final left = a.stocks[stockIndex];
        final right = b.stocks[stockIndex];
        final difference = left.compareStock(right);
        for (z in 0...left.grid.axialCount) {
          for (r in 0...left.grid.radialCount) {
            final k = z * left.grid.radialCount + r;
            maxArc = Math.max(maxArc, (difference.leftover[k] + difference.gouge[k]) * left.grid.radius(r));
            final aa = left.circle(r, z);
            final bb = right.circle(r, z);
            if (aa.length != bb.length) {
              exact = false;
              continue;
            }
            for (seg in 0...aa.length) {
              if (aa[seg].lo != bb[seg].lo
                || aa[seg].hi != bb[seg].hi || aa[seg].loGash != bb[seg].loGash || aa[seg].hiGash != bb[seg].hiGash
                || aa[seg].loPass != bb[seg].loPass || aa[seg].hiPass != bb[seg].hiPass) {
                exact = false;
              }
            }
          }
        }
      }
      reference.assertOverlap();
      candidate.assertOverlap();
      if (!exact || maxArc != 0) throw "shared geometry changes sampled stock/provenance";
      final report = {
        mode: mode,
        firstWindow: first,
        windows: count,
        threads: threads,
        sweepToleranceMm: tolerance,
        pathToleranceMm: tolerance / 16,
        radialStepMm: radialStep,
        axialStepMm: axialStep,
        faceEndpoints: true,
        baselineSeconds: baselineSeconds,
        candidateSeconds: candidateSeconds,
        speedup: baselineSeconds / candidateSeconds,
        baselinePoses: baselinePoses,
        candidatePoses: candidatePoses,
        exactEndpointsAndProvenance: exact,
        maxArcDifferenceMm: maxArc,
        scope: "paired interleaved engaged reference-geometry fixture with common coarse-precut seed; all inspected domains and physical ends; not full-stroke acceptance"
      };
      std.fs.Files.writeText(output + "/" + mode + ".json", materia.project.CanonicalJson.write(report)).unwrap();
      println("GEOMETRY_SPEED " + materia.project.CanonicalJson.write(report));
      baselineSweep.dispose();
      candidateSweep.dispose();
      for (part in a.stocks.concat(b.stocks)) part.dispose();
      return;
    }
    if (mode == "lead-ends" || mode.startsWith("lead-")) {
      // Only the two radius samples needed by lead/pitch metrology. Complete
      // stroke and source physics remain unchanged; profile is intentionally absent.
      final blank = RingStock.fromGearBlank(s, wall.wall, radialStep, axialStep);
      final cross = InspectionRingStock.create(blank.grid, inspection);
      if (cross == null) {
        blank.dispose();
        throw "exact reference lead sampling unavailable";
      }
      final leadGrid = cross.stocks[1].grid;
      cross.dispose();
      blank.dispose();
      final span = Math.ceil(machine.hob.parameterNumber("height") / (2 * machine.hob.design.axialPitch)) + 2;
      final endJob = HobbingErrorJob({
        spec: s,
        hob: machine.hob.design,
        at: motion.axesAt,
        passes: passes,
        sources: sources,
        wall: wall.wall,
        radialStep: radialStep,
        axialStep: axialStep,
        firstTooth: -span,
        lastTooth: span,
        tolerance: tolerance,
        inspection: inspection,
        motionKnots: knots,
        threads: threads,
        inspectionCross: false,
        faceEndpoints: true,
        stockGrid: leadGrid
      });
      if (mode != "lead-ends") {
        final label = mode.removePrefix("lead-");
        final ids = if (label == "baseline") [] else if (label == "combined") [for (source in sources) source.id]
          else [label];
        final lead = endJob.run(ids);
        std.fs.Files.writeText(output + "/lead-" + label + ".json",
          materia.project.CanonicalJson.write(measurement(lead))).unwrap();
        return;
      }
      final base = endJob.run([]);
      std.fs.Files.writeText(output + "/face-end-baseline.json",
        materia.project.CanonicalJson.write(measurement(base))).unwrap();
      final combined = endJob.run([for (source in sources) source.id]);
      std.fs.Files.writeText(output + "/face-end-combined.json",
        materia.project.CanonicalJson.write(measurement(combined))).unwrap();
      for (m in [base, combined]) {
        if (m.warnings.contains("Face endpoints not sampled; end excess material unchecked"))
          throw "face-end coverage was not measured";
      }
      final leadKeys = ["Fbeta",
        "ffbeta", "fHbeta"];
      final failed = [for (key in leadKeys) if (combined.value(key) > Iso1328.tolerance(s,
        key,
        6)) key];
      std.fs.Files.writeText(output + "/face-end-result.json",
        materia.project.CanonicalJson.write({
          baseline: measurement(base),
          combined: measurement(combined),
          failedClass6LeadParameters: failed,
          threads: threads,
          sweepToleranceMm: tolerance,
          pathToleranceMm: tolerance / 16,
          endpointZMm: [0.0,
            s.faceWidth],
          scope: "complete HB8 stroke; lead-only baseline and combined physical inspections with exact face-end samples; profile budget and per-source end superposition are separate"
        })).unwrap();
      println("FACE_END_ACCEPTANCE " + materia.project.CanonicalJson.write({
        failedClass6LeadParameters: failed,
        baselineFbetaUm: base.value("Fbeta"),
        combinedFbetaUm: combined.value("Fbeta"),
        scope: "lead-only physical face-end coverage; no profile regrading"
      }));
      return;
    }
    if (mode == "engaged" || mode == "engaged-cross") {
      // Common pre-cut stock for a performance/equality fixture. This is NOT
      // a substitute for the complete HB8 history or a metrology acceptance.
      final stock = RingStock.fromGearBlank(s, wall.wall, radialStep, axialStep);
      stock.setThreads(threads);
      final span = Math.ceil(machine.hob.parameterNumber("height") / (2 * machine.hob.design.axialPitch)) + 2;
      final seed = HobbingSweep(machine.hob.design, -span, span, 0.002);
      final cross = mode == "engaged-cross" ? InspectionRingStock.create(stock.grid, inspection) : null;
      if (mode == "engaged-cross" && cross == null) throw "reference grid has no exact inspection cross";
      final domains = cross == null ? [stock] : [stock].concat(cross.stocks);
      if (cross != null) {
        for (part in cross.stocks) part.setThreads(threads);
      }
      final first = 8400;
      final count = 100;
      var started = std.time.Clock.unixTime();
      try {
        for (pass in passes.slice(first - 2400, first)) seed.cutPassMany(domains, motion.axesAt, pass, 0.002 / 16);
      } catch (e:Exception) {
        seed.dispose();
        stock.dispose();
        cross?.dispose();
        throw e;
      }
      seed.dispose();
      println("ENGAGED_SEED_SECONDS " + (std.time.Clock.unixTime() - started));
      _ = std.io.Stdio.stdout().flush();
      final sorted:Array<Float> = [];
      var i = 0;
      var j = 0;
      while (i < sync.length || j < force.length) {
        final t = j >= force.length || (i < sync.length && sync[i][0] < force[j][0]) ? sync[i++][0] : force[j++][0];
        if (sorted.length == 0 || t > sorted[sorted.length - 1]) sorted.push(t);
      }
      final sweep = HobbingSweep(machine.hob.design, -span, span, tolerance);
      started = std.time.Clock.unixTime();
      var denseSeconds = 0.0;
      var crossSeconds = 0.0;
      try {
        for (pass in passes.slice(first, first + count)) {
          var lo = 0;
          var hi = sorted.length;
          while (lo < hi) {
            final mid = (lo + hi) >> 1;
            if (sorted[mid] <= pass.start) lo = mid + 1;
            else hi = mid;
          }
          final local:Array<Float> = [];
          while (lo < sorted.length && sorted[lo] < pass.end) {
            local.push(sorted[lo]);
            lo++;
          }
          var began = std.time.Clock.unixTime();
          sweep.cutPass(stock, motion.axesAt, pass, tolerance / 16, 0.001, local);
          denseSeconds += std.time.Clock.unixTime() - began;
          if (cross != null) {
            began = std.time.Clock.unixTime();
            sweep.cutPassMany(cross.stocks, motion.axesAt, pass, tolerance / 16, 0.001, local);
            crossSeconds += std.time.Clock.unixTime() - began;
          }
        }
      } catch (e:Exception) {
        sweep.dispose();
        stock.dispose();
        cross?.dispose();
        throw e;
      }
      final elapsed = std.time.Clock.unixTime() - started;
      final hashes = StringBuilder();
      for (r in 0...stock.grid.radialCount) {
        final row = StringBuilder();
        for (z in 0...stock.grid.axialCount) {
          if (cross != null && !cross.contains(r, z)) continue;
          final circles = stock.circle(r, z);
          if (cross != null) {
            final other = cross.circle(r, z);
            if (circles.length != other.length) throw "reference inspection cross topology differs";
            for (k in 0...circles.length) {
              final a = circles[k];
              final b = other[k];
              if (a.lo != b.lo || a.hi != b.hi || a.loGash != b.loGash || a.hiGash != b.hiGash || a.loPass != b.loPass
                || a.hiPass != b.hiPass) {
                throw "reference inspection cross endpoint/provenance differs";
              }
            }
          }
          row.append('$z:${circles.length};');
          for (a in circles) row.append('${a.lo},${a.hi},${a.loGash},${a.loPass},${a.hiGash},${a.hiPass};');
        }
        hashes.append(std.crypto.Sha256.digest(std.bytes.Bytes.ofString(row.toString())).toHex());
      }
      final report = {
        firstWindow: first,
        windows: count,
        wallSeconds: elapsed,
        threads: threads,
        sweepToleranceMm: tolerance,
        pathToleranceMm: tolerance / 16,
        radialStepMm: radialStep,
        axialStepMm: axialStep,
        denseSeconds: denseSeconds,
        crossSeconds: crossSeconds,
        crossExact: cross != null,
        hashScope: cross == null ? "all circles" : "all inspected circles verified against dense stock",
        stockHash: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(hashes.toString())).toHex(),
        intervalCount: stock.intervalCount(),
        scope: "common-precut entry band on full fine grid; all endpoints/provenance hashed; performance/equality fixture, not complete-stroke acceptance"
      };
      std.fs.Files.writeText(output + "/engaged.json", materia.project.CanonicalJson.write(report)).unwrap();
      println("ENGAGED_RESULT " + materia.project.CanonicalJson.write(report));
      if (cross != null) {
        cross.assertOverlap();
        cross.dispose();
      }
      sweep.dispose();
      stock.dispose();
      return;
    }
    if (mode == "pilot") {
      // First 100 actual full-stroke windows on the SAME fine grid, no inspection
      // or source acceptance inferred from incomplete tooth coverage.
      final stock = RingStock.fromGearBlank(s, wall.wall, radialStep, axialStep);
      stock.setThreads(threads);
      final sweep = HobbingSweep(machine.hob.design, -24, 24, tolerance);
      final started = std.time.Clock.unixTime();
      final pilotKnots = [for (t in knots) if (t >= 0 && t <= passes[99].end) t];
      {
        defer {
          sweep.dispose();
          stock.dispose();
        }
        for (pass in passes.slice(0, 100)) sweep.cutPass(stock, motion.axesAt, pass, tolerance / 16, 0.001, pilotKnots);
        println("REFERENCE_BUDGET_PILOT " + materia.project.CanonicalJson.write({
          windows: 100,
          totalWindows: passes.length,
          wallSeconds: std.time.Clock.unixTime() - started,
          scope: "timing only; entry windows; no acceptance or full-run extrapolation"
        }));
      }
      return;
    }
    final span = Math.ceil(machine.hob.parameterNumber("height") / (2 * machine.hob.design.axialPitch)) + 2;
    final useCross = std.process.Environment.variable("HOBBER_BUDGET_DENSE") != "1";
    final job = HobbingErrorJob({
      spec: s,
      hob: machine.hob.design,
      at: motion.axesAt,
      passes: passes,
      sources: sources,
      wall: wall.wall,
      radialStep: radialStep,
      axialStep: axialStep,
      firstTooth: -span,
      lastTooth: span,
      tolerance: tolerance,
      inspection: inspection,
      motionKnots: knots,
      threads: threads,
      inspectionCross: useCross,
      faceEndpoints: faceEndpoints
    });
    function runCut(ids:Array<String>):GearMeasurement {
      final label = if (ids.length == 0) "baseline" else if (ids.length == 1) ids[0] else "combined";
      final measured = job.run(ids);
      std.fs.Files.writeText(output + "/" + label + ".json",
        materia.project.CanonicalJson.write(measurement(measured))).unwrap();
      _ = std.io.Stdio.stdout().flush();
      return measured;
    }
    if (mode != "all") {
      runCut(if (mode == "baseline") [] else if (mode == "combined") [for (source in sources) source.id] else [mode]);
      return;
    }
    final budget = ErrorBudget([for (source in sources) BudgetSource(id: source.id, part: source.part,
      basis: source.basis)], runCut);
    std.fs.Files.writeText(output + "/budget.txt", budget.report()).unwrap();
    final dominant = std.json.JsonValue.Object(std.json.JsonObject.of([for (k in budget.dominant.keys())
      std.json.JsonField(k, materia.project.CanonicalJson.toJsonValue(budget.dominant.get(k)))]));
    final interaction = std.json.JsonValue.Object(std.json.JsonObject.of([for (k in budget.interaction.keys())
      std.json.JsonField(k, materia.project.CanonicalJson.toJsonValue(budget.interaction.get(k)))]));
    final failures = [for (k in Iso1328.parameters) if (budget.combined.value(k) > Iso1328.tolerance(s, k, 6)) k];
    std.fs.Files.writeText(output + "/result.json",
      materia.project.CanonicalJson.write({
        additive: budget.additive,
        dominant: dominant,
        interactionUm: interaction,
        warnings: budget.warnings,
        failedClass6Parameters: failures,
        combined: measurement(budget.combined),
        scope: metadata.scope,
        acceptance: failures.length
          == 0 ? "extrapolated class-6 parameter limits fit; qualification warnings and assumptions remain"
          : "open: combined parameters exceed class-6 limits"
      })).unwrap();
    println(budget.report());
  }
}
