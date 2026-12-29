import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyModel;
import materia.gear.GearSpec;
import materia.gear.Involute;
import materia.machine.assembly.PosedParts;
import materia.machine.hobbing.ExpandingMandrel;
import materia.machine.hobbing.MandrelRadialSupport;
import materia.machine.structural.FoundationIntegrity;
import materia.stock.hobbing.HobbingAxes;

private typedef SupportSensitivityInput = {
  final meanForceBound:Float;
  final rangeForceBound:Float;
  final peakForce:Float;
  final basis:String;
  final meanMeasured:Bool;
  @:optional final history:Null<std.json.JsonValue>;
  @:optional final forceValidated:Bool;
  @:optional final forceSettings:Null<std.json.JsonValue>;
}

class FlexsplineHobberChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, e:Float, label:String):Void check(Math.abs(a - b) <= e, '$label: $a vs $b');
  static function modelForRuntime(machine:FlexsplineHobber):materia.robot.model.RobotModel {
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 0.001,
      parts: [for (part in machine.components()) {
        id: part.id, materialId: "steel", volume: 1000.0, centerOfMass: [
          0.0,
          0,
          0
        ], inertia: [
          100000.0,
          0,
          0,
          0,
          100000.0,
          0,
          0,
          0,
          100000.0
        ], density: 7850.0
      }]
    };
    return materia.cadbridge.AssemblySimulationBridge.toRobotModel(model.definition("hobber"), physical).model;
  }
  /** Physical inventory is invariant under the RF1–RF7 restructuring; geometry
   * fingerprints and poses deliberately permit floating-point round-off. */
  static function checkRefactorInventory(machine:FlexsplineHobber):Void {
    final groups = machine.functionalGroups();
    final members =
      [for (m in machine.components()) m.id + "\t" + groups.get(m.id) + "\t" + m.component.bom.partNumber];
    std.Comparison.sort(members);
    final lines = [for (b in machine.billOfMaterials().lines())
      [
        b.partNumber,
        b.description,
        b.material,
        '${b.quantity}',
        b.familyId,
        b.manufacturingVariant,
        b.manufacturingProcess
      ].join("\t")];
    std.Comparison.sort(lines);
    final hardware = machine.derivedFasteners();
    if (hardware == null) throw "Missing refactor fastener inventory";
    final inventory = members.join("\n") + "\nBOM\n" + lines.join("\n")
      + "\n" + hardware.count() + "\t" + hardware.dowelCount();
    final digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(inventory)).toHex();
    check(digest == "16cb128aac473240fa073009e1b7432432d3c3ff6587a183059a994997ea4959",
      "refactor preserves members, groups, part numbers, BOM lines and hardware: " + digest);
    println("Refactor inventory: " + digest + "; " + members.length + " members, "
      + lines.length + " BOM lines, " + hardware.count() + " screws, " + hardware.dowelCount() + " pins");
  }

  public static function run():Void {
    final machine = FlexsplineHobber();
    checkRefactorInventory(machine);
    machine.validate();
    for (role in materia.casting.InsertSpec.InsertRoles.tokens())
      check(materia.machine.structural.MineralFoundation.purposeGroup(role) != "", "foundation purpose group " + role);
    final foundations:Array<materia.machine.structural.MineralFoundation> = [machine.bed, machine.column];
    for (foundation in foundations) {
      check(!FoundationIntegrity.checkGroups(foundation).hasErrors(), "foundation members all declare a purpose");
      final groups = foundation.functionalGroups();
      check(groups.get("casting") == "casting", "casting has its own group");
      var anchorCount = 0;
      for (insert in foundation.insertLocations()) {
        // Anchors stay under their insert purpose; large patterns may use physical-side subfolders.
        final anchored =
          [for (member in foundation.components()) if (member.id.startsWith(insert.id + "-bolt")) member].length > 0;
        final expected = materia.machine.structural.MineralFoundation.purposeGroup(insert.purpose)
          + (anchored ? "/" + insert.id : "");
        check(groups.get(insert.id) == expected, "insert belongs to its declared purpose " + insert.id);
        for (member in foundation.components()) {
          if (member.id.startsWith(insert.id + "-bolt")) {
            anchorCount++;
            final actual = groups.get(member.id);
            check(actual == expected || (actual != null && actual.startsWith(expected + "/")),
              "anchor shares insert purpose " + member.id);
          }
        }
      }
      check(anchorCount > 0, "foundation grouping test exercises actual anchor hardware");
      for (insert in foundation.postCureLocations()) {
        check(groups.get(insert.id) == materia.machine.structural.MineralFoundation.purposeGroup(insert.purpose),
          "post-cure insert belongs to its installation purpose " + insert.id);
      }
    }
    final groupingProbe = materia.machine.structural.MineralFoundation(materia.machine.component.ComponentValues(), []);
    groupingProbe.addComponent("unassignedProbe", groupingProbe.body);
    check(FoundationIntegrity.checkGroups(groupingProbe).hasErrors(),
      "ungrouped appended foundation member is rejected");

    check(machine.checkGroups().items.length == 0, "every hobber member has authored functional ownership");
    final ownership = machine.functionalGroups();
    var count = 0;
    for (_ in ownership.keys()) count++;
    check(count == machine.components().length, "hobber ownership is total and single-valued");
    for (id in [
      "railXLeft",
      "Xbridge",
      "XdriveFixedBar",
      "XdriveFloatingBar",
      "Xfixed",
      "Xnut",
      "Xscale",
      "XscaleHead",
      "Xskirt"
    ]) {
      final group = ownership.get(id);
      check(group != null && group.startsWith("X axis"), "X function includes fixed and moving " + id);
    }
    final selections = machine.sets();
    final movesX = selections.filter(s -> s.id == "moves:X")[0].members;
    check(movesX.contains("Xbridge") && movesX.contains("column/casting")
      && !movesX.contains("railXLeft"), "moves-with X follows joint descendants across functional groups");
    final covers = selections.filter(s -> s.id == "kind:Covers and wipers")[0].members;
    check(covers.contains("Xskirt") && covers.contains("ZbellowsLeftLower-fixed"),
      "covers set derives from component metadata");
    println("Hobber groups: " + count + " members, no ungrouped members; " + selections.length + " derived sets");
    assertions += HobberXAssembly.check(machine);
    assertions += HobberAssemblyTooling.check(machine);
    for (line in HobberFrameChecks.zBellowsTools(machine)) {
      println(line);
      assertions++;
    }
    assertions += HobberDesignChecks.run(machine);
    assertions += HobberFrameChecks.run(machine);
    assertions += HobberCastingMassChecks.run(machine);
    final runtimeModel = modelForRuntime(machine);
    // The hob drive is bound on the servo's own joint (the belt couples it to B); the table's on C.
    for (joint in [FlexsplineHobber.B_MOTOR, FlexsplineHobber.C]) {
      final drive = runtimeModel.actuators.filter(a -> switch a.transmission {
        case SimpleTransmission(id, _, _):
          id == joint;
      })[0];
      check(runtimeModel.encoderFor(drive) != null && drive.positionLoopRate == 4000,
        "hobber gear drive has explicitly bound installed encoder and loop rate");
    }
    for (joint in [FlexsplineHobber.A, FlexsplineHobber.C]) {
      check(runtimeModel.coupledLimits(joint).requireAcceleration() > 0,
        "auxiliary rotary positioning acceleration is stated");
    }
    final compiled = materia.robot.runtime.RobotRuntimeCompiler.compile(runtimeModel,
      materia.robot.profile.RobotProfile());
    final tilt = [for (i in 0...runtimeModel.joints.length) if (runtimeModel.joints[i].id == FlexsplineHobber.A) i][0];
    // The eRob states no loop gains or bandwidth, and drive defaults are not a model of its servo (`MotorHold`): the swivel
    // keeps the generic position law until the maker's figures are entered.
    check(compiled.joints[tilt].servoStiffness == 0, "a swivel without authored servo gains claims no physical hold");
    final cam = FlexsplineHobberCam.job(machine);
    check(cam.passes.length == 1 && cam.tableRpm > 0, "HB8 CAM fits installed travel and drive limits");
    final support = MandrelRadialSupport(machine.mandrel, machine.spec.faceWidth);
    check(support.stiffness > 0
      && support.stiffness < support.sleeveStiffness && support.stiffness < support.contactStiffness,
      "sleeve/contact series stiffness below each constituent");
    final installed = installedSupport(machine);
    check(installed.supportsRim && installed.bandStart >= installed.sleeveStart
      && installed.bandEnd <= installed.sleeveEnd,
      "assembled toothed band lies entirely on designed expansion sleeve");
    near(installed.radialGap, FlexsplineHobber.LOADING_CLEARANCE / 2, 1e-9,
      "assembled bore/sleeve radial clearance matches design");
    final rated = machine.mandrel;
    near(rated.parameterNumber("contactPressureMin"), 0.5e6, 1, "contact pressure window starts at 0.5 MPa");
    near(rated.parameterNumber("contactPressureMax"), 1.5e6, 1, "contact pressure window ends at 1.5 MPa");
    near(rated.parameterNumber("holdingTorque"), 3.0, 1e-12, "holding torque is 2 x the 1.49 N m bound, rounded");
    check(rated.oilPressure > rated.parameterNumber("contactPressureMax"), "oil pressure is not the contact pressure");
    near(rated.eccentricity, 0.0015, 1e-12, "clamped runout is 3 um TIR");
    check(rated.pressesBand(rated.parameterNumber("workSeat"), machine.spec.faceWidth),
      "pressure starts at the open edge and covers band + 8 mm");
    final unsupported = MandrelRadialSupport(machine.mandrel, machine.spec.faceWidth, 0);
    check(!unsupported.supportsRim && unsupported.stiffness == 0,
      "rim outside sleeve gets no mandrel radial stiffness");
    final wide = MandrelRadialSupport(machine.mandrel, 20);
    check(!wide.supportsRim && wide.stiffness == 0, "rim wider than sleeve also falls back to wall stiffness");
    final oilValues = machine.mandrel.values().copy();
    oilValues.setNumber("oilBulkModulus", 3000);
    final oilSupport = MandrelRadialSupport(ExpandingMandrel(oilValues), machine.spec.faceWidth);
    near(oilSupport.stiffness, support.stiffness, 1e-9, "oil bulk modulus does not stiffen first-order ovalisation");
    near(oilSupport.uniformOilStiffness,
      2 * support.uniformOilStiffness,
      1e-6,
      "uniform oil compression scales with bulk modulus");
    final ring = materia.stock.hobbing.errors.RingCompliance(machine.spec.rootRadius() - 0.3,
      0.6,
      machine.spec.faceWidth,
      210000,
      1000,
      "explicit test fixture stiffness");
    final sync = materia.stock.hobbing.errors.HobbingErrorSource("sync",
      "runtime observations",
      "test zero measured following error",
      (t, a) -> a);
    final errors = FlexsplineHobberErrors.sources(machine, t -> 20, ring, sync);
    check(errors.length == 21, "HB11 installed parts expose independently selectable error sources");
    final mandrelError = errors.filter(e -> e.id == "mandrel")[0];
    near(mandrelError.apply(0, HobbingAxes(46, 0, 4, 0, 0, 0)).pose().get_translation(0),
      46 - machine.mandrel.eccentricity,
      1e-12,
      "part eccentricity controls physical work offset");
    check(errors.filter(e -> e.id == "wall")[0].basis.contains("explicit test fixture stiffness"),
      "wall support assumption stays in budget provenance");
    final forceStock = materia.stock.ring.RingStock.annulus(materia.stock.ring.RingGrid(29, 30, 0, 1, 1, 1));
    final forces = materia.stock.hobbing.forces.HobbingForces(forceStock, 30, 20 * Math.PI / 180, 1);
    {
      defer {
        forces.dispose();
        forceStock.dispose();
      }
      forceStock.cutRegion([materia.stock.ring.RingCut(0, 0, 1, 0, 0.001, 0, 0)]);
      forces.afterPass(materia.stock.hobbing.GashPass(0, 0, 0, 0.5, 1),
        HobbingAxes(46, 0, 0, 0, 0, 0),
        HobbingAxes(46, 0, 0, 0, 0.625, 0),
        16);
      check(FlexsplineHobberLoads.fits(machine, cam, forces),
        "HB10 installed ratings accept modest measured chip load with reserve");
      final options = FlexsplineHobberLoads.planOptions(forces);
      check(options.resistingEfforts.get("X") == forces.maxRadial, "radial load reaches PlanCheck");
      check(options.resistingEfforts.get(FlexsplineHobber.C) == forces.maxTableTorqueBound,
        "table reaction reaches PlanCheck");
      forceStock.cutRegion([materia.stock.ring.RingCut(0, 0, 1, 0.001, 1, 0, 1)]);
      forces.afterPass(materia.stock.hobbing.GashPass(0, 1, 1, 1.5, 2),
        HobbingAxes(46, 0, 0, 0, 0, 0),
        HobbingAxes(46, 0, 0, 0, 0.625, 0),
        16);
      check(!FlexsplineHobberLoads.fits(machine,
        cam, forces), "HB10 installed ratings reject heavy measured chip load");
    }
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    final parts = PosedParts();
    {
      defer parts.close();
      for (x in [machine.travel[0].lower,
        machine.travel[0].upper]) {
        for (y in [-10.0, 10]) {
          for (z in [-10.0, 190]) {
            for (a in [
              -Math.PI / 12,
              Math.PI / 12
            ]) {
              final b = 0.73;
              final c = 1.13;
              state.setJoint("X", x);
              state.setJoint(FlexsplineHobber.Y, y);
              state.setJoint("Z", z);
              state.setJoint(FlexsplineHobber.A, a);
              state.setJoint(FlexsplineHobber.B, b);
              state.setJoint(FlexsplineHobber.C, c);
              state.forwardKinematics();
              final actual = machine.hobToWork(state);
              final expected = HobbingAxes(x, y, z, a, b, c).pose();
              near(actual.x, expected.get_translation(0), 1e-8, "mechanical hob/work frame X");
              near(actual.y, expected.get_translation(1), 1e-8, "mechanical hob/work frame Y");
              near(actual.z, expected.get_translation(2), 1e-8, "mechanical hob/work frame Z");
              for (j in 0...3) {
                final v = F.transformVector(actual, j == 0 ? 1 : 0, j == 1 ? 1 : 0, j == 2 ? 1 : 0);
                near(v.x, expected.get_rotation(j), 1e-8, "mechanical rotation X");
                near(v.y, expected.get_rotation(3 + j), 1e-8, "mechanical rotation Y");
                near(v.z, expected.get_rotation(6 + j), 1e-8, "mechanical rotation Z");
              }
              final cutter = parts.posed(machine.hob, state.worldPose("hob"));
              defer cutter.close();
              for (id in ["mandrel", "table/platen"]) {
                final p = machine.components().filter(m -> m.id == id)[0].component;
                final fixture = parts.posed(p, state.worldPose(id));
                defer fixture.close();
                final volume = PosedParts.sharedVolume(cutter, fixture);
                final gap = cutter.distance(fixture);
                check(volume < 1e-6, 'hob intersects $id at travel corner: $volume mm3');
                check(gap > 0.05, 'hob clearance from $id at travel corner: $gap mm');
              }
            }
          }
        }
      }
      final joint = model.definition("hobber").joints;
      check(joint.count(j -> j.id == FlexsplineHobber.C) == 1, "independent table C joint");
      final definition = model.definition("hobber");
      final couplings = definition.couplings;
      if (couplings == null) throw "missing couplings";
      check(!couplings.any(k -> (k.source == FlexsplineHobber.B && k.target == FlexsplineHobber.C)
        || (k.source == FlexsplineHobber.C && k.target == FlexsplineHobber.B))
        && couplings.count(k -> k.source == FlexsplineHobber.B) == 1,
        "B/C have no mechanical gear coupling (B's only coupling is the belt to its servo)");
      for (axis in ["X", "Y", "Z"]) {
        final matching = joint.filter(k -> k.id == hobber.HobberDrives.jointId(axis));
        check(matching.length == 1, "one physical linear joint for " + axis);
        final j = matching[0];
        check(j.limits.lower != null && j.limits.upper != null, "bounded linear travel");
      }
      check(!FoundationIntegrity.checkMounts(machine,
        machine.precisionMounts,
        [for (mount in machine.precisionMounts) mount.name => mount.name]).hasErrors(),
        "foundation precision mounts all land on inserts");
      for (axis in ["X", "Y", "Z"]) {
        final matching = couplings.filter(k -> k.id == hobber.HobberDrives.member(axis, "lead"));
        check(matching.length == 1, "one physical screw coupling for " + axis);
        final coupling = matching[0];
        near(Math.abs(coupling.ratio), 2 * Math.PI / 5, 1e-12, "ball screw derives rad/mm coupling");
        final drive = machine.actuatorFor(axis + "drive");
        check(drive.maxRate > 0 && drive.maxEffort > 0, "installed servo supplies finite drive limits");
      }
      final actuators = definition.actuators;
      if (actuators == null) throw "missing drives";
      check(actuators.length == 6, "six powered drives exported");
      final bDrive = actuators.filter(a -> a.joint == FlexsplineHobber.B_MOTOR)[0];
      check(bDrive.processVelocity != null, "B is a process velocity spindle");
      final aDrive = actuators.filter(a -> a.joint == FlexsplineHobber.A)[0];
      check(aDrive.brake != null, "A has a spring-applied static clamp with release feedback");
      check(machine.billOfMaterials().lines().length > 30, "machine BOM contains mechanical and drive hardware");
      check(machine.encode() != "", "complete mechanical description serializes");
    }
    for (s in [
      GearSpec(1, 40, 10, Involute(20 * Math.PI / 180)),
      GearSpec(0.5, 100, 15, Involute(20 * Math.PI / 180))
    ]) {
      final other = FlexsplineHobber(s);
      final depth = s.pitchRadius() + other.hob.design.pitchDiameter / 2 + s.profileShift * s.module;
      check(depth >= other.travel[0].lower && depth <= other.travel[0].upper,
        "small/comparison blank reaches full depth with matching fixture");
    }
    println('FlexsplineHobberChecks: $assertions assertions passed');
  }
  /** Small physical integration fixture, separate from reference-budget acceptance. */
  static function wallCuts():Void {
    final machine = FlexsplineHobber();
    final support = MandrelRadialSupport(machine.mandrel, machine.spec.faceWidth);
    final spec = GearSpec(1, 20, 2, Involute(20 * Math.PI / 180));
    final hob = materia.gear.HobDesign(materia.gear.ConjugateRack.of(spec.profile()), 1, 32, 4);
    final motion = materia.stock.hobbing.IdealHobbingJob(spec, hob, 3000, 1.1, 0, 1);
    final grid = materia.stock.ring.RingStock.fromGearBlank(spec, 0.6, 0.1, 0.2);
    final passes = motion.schedule(grid.grid);
    grid.dispose();
    final force = 100 * Math.tan(spec.form.pressureAngle());
    final rows:Array<{factor:Float, thicknessChangeUm:Float, profileUm:Float}> = [];
    final inspection = materia.gear.GearInspection(spec, spec.pitchRadius());
    final baseline = materia.stock.hobbing.errors.HobbingErrorJob({
      spec: spec,
      hob: hob,
      at: motion.axesAt,
      passes: passes,
      sources: [],
      wall: 0.6,
      radialStep: 0.1,
      axialStep: 0.2,
      firstTooth: -6,
      lastTooth: 6,
      tolerance: 0.0001,
      inspection: inspection
    }).run([]);
    for (factor in [0.3, 1.0, 3.0]) {
      final ring = materia.stock.hobbing.errors.RingCompliance(machine.spec.rootRadius() - 0.3,
        0.6,
        machine.spec.faceWidth,
        210000,
        support.stiffness * factor,
        support.basis);
      final job = materia.stock.hobbing.errors.HobbingErrorJob({
        spec: spec,
        hob: hob,
        at: motion.axesAt,
        passes: passes,
        sources: [ring.source("assumed reference support", t -> force)],
        wall: 0.6,
        radialStep: 0.1,
        axialStep: 0.2,
        firstTooth: -6,
        lastTooth: 6,
        tolerance: 0.0001,
        inspection: inspection
      });
      final measured = job.run(["wall"]);
      var delta = 0.0;
      for (i in 0...measured.thickness.length) {
        delta = Math.max(delta,
          Math.abs(measured.thickness[i] - baseline.thickness[i]) * 1000);
      }
      check(measured.thickness.length == spec.teeth && delta > 0, "physical wall-source cut changes thickness");
      rows.push({factor: factor, thicknessChangeUm: delta, profileUm: measured.value("Falpha")});
    }
    check(rows[0].thicknessChangeUm > rows[1].thicknessChangeUm
      && rows[1].thicknessChangeUm > rows[2].thicknessChangeUm,
      "physical support sensitivity decreases thickness error");
    println("WALL_CUT_SENSITIVITY " + materia.project.CanonicalJson.write({
      rows: rows,
      forceN: force,
      scope: "m1 z20 face2 coarse integration fixture using reference support estimates; constant conservative force; not reference inspection or complete budget"
    }));
  }
  public static function installedSupport(machine:FlexsplineHobber):MandrelRadialSupport {
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    state.forwardKinematics();
    final pose = F.compose(F.inverse(state.worldPose("mandrel")), state.worldPose("blank"));
    final blank = cast(machine.components().filter(m -> m.id
      == "blank")[0].component, materia.machine.hobbing.FlexsplineCupBlank);
    // The authored cup tooth band and mandrel share +Z and the table axis.
    check(Math.abs(pose.x) + Math.abs(pose.y) < 1e-8, "rim and mandrel axes coincide");
    return MandrelRadialSupport(machine.mandrel, machine.spec.faceWidth, pose.z, blank.parameterNumber("bore") / 2);
  }
  static function supportSensitivity(input:SupportSensitivityInput):Void {
    final meanForceBound = input.meanForceBound;
    final rangeForceBound = input.rangeForceBound;
    final peakForce = input.peakForce;
    final basis = input.basis;
    final meanMeasured = input.meanMeasured;
    final history = input.history;
    final forceValidated = input.forceValidated ?? true;
    final forceSettings = input.forceSettings;
    final machine = FlexsplineHobber();
    final estimate = installedSupport(machine);
    final s = machine.spec;
    final profileLimit = materia.gear.Iso1328.tolerance(s, "Falpha", 6);
    final pitchLimit = materia.gear.Iso1328.tolerance(s,
      "fp",
      6);
    // Explicit physical design allocations. Numerical HB3 tolerance is unrelated.
    final profileBudget = profileLimit * 0.2;
    final pitchBudget = pitchLimit * 0.2;
    final thicknessTolerance = 5.0;
    final bare = materia.stock.hobbing.errors.RingCompliance(s.rootRadius() - 0.3,
      0.6,
      s.faceWidth,
      210000,
      0,
      "unsupported reference ring");
    final seated = estimate.supportsRim && estimate.contactPressure
      > peakForce / (Math.PI * (machine.mandrel.parameterNumber("outside") / 2) * s.faceWidth);
    final rows = [];
    for (factor in [0.3, 1.0, 3.0]) {
      final support = seated ? estimate.stiffness * factor : 0;
      final ring = materia.stock.hobbing.errors.RingCompliance(bare.radius,
        0.6,
        s.faceWidth,
        210000,
        support,
        estimate.basis);
      final mean = ring.deflection(meanForceBound) * 1000;
      final variation = ring.deflection(rangeForceBound) * 1000;
      final profile = 2 * variation;
      final pitch = 2 * Math.tan(s.form.pressureAngle()) * variation;
      final thickness = 2 * Math.tan(s.form.pressureAngle()) * mean;
      rows.push({
        factor: factor,
        supportNPerMm: support,
        meanDeflectionUm: mean,
        varyingDeflectionRangeBoundUm: variation,
        meanThicknessErrorBoundUm: thickness,
        xCompensationMagnitudeUm: mean,
        peakRadialDeflectionUm: ring.deflection(peakForce) * 1000,
        radialStdDevDeflectionUm: history == null
          ? null : ring.deflection(materia.casting.CastingRecordCodec.number(history, "radialStdDevN")) * 1000,
        perPassMaxStepDeflectionUm: history == null
          ? null : ring.deflection(materia.casting.CastingRecordCodec.number(history, "perPassRadialMaxStepN")) * 1000,
        perPassRmsStepDeflectionUm: history == null
          ? null : ring.deflection(materia.casting.CastingRecordCodec.number(history, "perPassRadialRmsStepN")) * 1000,
        varyingProfileBoundUm: profile,
        varyingPitchBoundUm: pitch,
        passes: thickness <= thicknessTolerance && profile <= profileBudget && pitch <= pitchBudget
      });
    }
    final requiredTotal = Math.max(meanForceBound * 1000 * 2 * Math.tan(s.form.pressureAngle()) / thicknessTolerance,
      Math.max(rangeForceBound * 2000 / profileBudget,
      rangeForceBound * 1000 * 2 * Math.tan(s.form.pressureAngle()) / pitchBudget));
    final required = Math.max(0, requiredTotal - bare.ringStiffness);
    println("MANDREL_SENSITIVITY " + materia.project.CanonicalJson.write({
      basis: estimate.basis,
      forceBasis: basis,
      forceSettings: forceSettings,
      meanRadialForceN: meanMeasured ? meanForceBound : null,
      meanRadialForceUpperBoundN: meanForceBound,
      varyingRadialRangeBoundN: rangeForceBound,
      peakRadialN: peakForce,
      radialStatistics: history,
      forceValidated: forceValidated,
      forceComponents: "all displacement/stiffness inputs are radial N; tangential Fc is used only for cutting load/power checks",
      supportsToothedRim: estimate.supportsRim,
      bandStartMm: estimate.bandStart,
      bandEndMm: estimate.bandEnd,
      sleeveStartMm: estimate.sleeveStart,
      sleeveEndMm: estimate.sleeveEnd,
      actualRadialFitGapMm: estimate.radialGap,
      supportApplied: seated,
      seatingScreen: seated,
      unsupportedRingNPerMm: bare.ringStiffness,
      estimatedNPerMm: estimate.stiffness,
      profileAllocationUm: profileBudget,
      pitchAllocationUm: pitchBudget,
      toothThicknessTolerancePlusMinusUm: thicknessTolerance,
      thicknessBasis: "Assumed physical flexspline tolerance +/-5 um; mean compensable by X infeed; no ISO thickness class",
      varyingBasis: "geometry bounds on the load range about its time mean, in the 20 percent wall share of HB11 class-6 profile and single-pitch limits",
      outsideIsoScope: materia.gear.Iso1328.outsideScope(s),
      rows: rows,
      sufficientEffectiveSupportNPerMm: required,
      sufficientNominalFor03RangeNPerMm: required / 0.3,
      acceptance: if (!forceValidated) "provisional: force-study acceptance or measured force data pending"
        else if (!rows.any(r -> !r.passes))
        "wall allocation passed, dependent on assumed support/contact and force bounds"
        else "open: sufficient stiffness requirement; justify design or measure stiffness",
      scope: "wall-only quasistatic mean/variation bounds; full HB11 combined-source budget and physical reference inspection remain open"
    }));
    check(rows.length == 3, "three stiffness sensitivity factors reported");
    if (seated) {
      check(rows[0].meanDeflectionUm > rows[1].meanDeflectionUm
        && rows[1].meanDeflectionUm > rows[2].meanDeflectionUm,
        "support sensitivity decreases mean deflection");
    }
    else {
      check(rows[0].supportNPerMm == 0 && rows[2].supportNPerMm == 0,
        "unseated or unsupported rim uses only cup wall ring stiffness");
    }
  }
  /** Recheck the measured full-stroke envelope against installed continuous ratings.
      This is a static process-load reserve check, not a loaded dynamics simulation. */
  static function referenceLoads(path:String):Void {
    final report = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(path).unwrap());
    function number(key:String):Float {
      final value = materia.casting.CastingRecordCodec.optionalNumber(report, key);
      if (value == null || !Math.isFinite(value) || value < 0) throw 'invalid reference load $key';
      return value;
    }
    final machine = FlexsplineHobber();
    final cam = FlexsplineHobberCam.job(machine);
    final reserve = 0.8;
    check(report.string("scope") == "complete ideal HB8 reference feed stroke, coarse ring grid",
      "loads came from full reference stroke");
    near(number("seconds"), cam.cuttingSeconds, 1e-6, "load stroke matches reference CAM duration");
    final mean = materia.casting.CastingRecordCodec.optionalNumber(report, "meanRadialN");
    final meanKnown = mean != null && Math.isFinite(mean) && mean >= 0;
    var history = materia.casting.CastingRecordCodec.rawField(report, "radialVariation");
    if (history == std.json.JsonValue.Null) history = null;
    var range = number("radialN");
    if (history != null) {
      final measuredRange = materia.casting.CastingRecordCodec.optionalNumber(history, "radialRangeN");
      if (measuredRange == null
        || !Math.isFinite(measuredRange) || measuredRange < 0) {
        throw "invalid measured radial variation";
      }
      range = measuredRange;
    }
    // X compensation concerns the material-engaged mean. Retain the whole-stroke
    // mean separately for energy/global comparison, including entry/exit air.
    var thicknessMean:Null<Float> = mean;
    var thicknessMeanBasis = '${report.string("meanBasis")}';
    if (history != null) {
      final activeMean = materia.casting.CastingRecordCodec.optionalNumber(history, "activeMeanRadialN");
      if (activeMean == null || !Math.isFinite(activeMean) || activeMean < 0) throw "invalid active radial mean";
      thicknessMean = activeMean;
      thicknessMeanBasis =
        "radial time mean over material-engaged windows; full-stroke mean including air retained separately";
    }
    final tolerance = materia.casting.CastingRecordCodec.optionalNumber(report, "sweepToleranceMm");
    final fineValidated = materia.casting.CastingRecordCodec.optionalBool(report, "fineFullStrokeValidated") == true;
    final validated = (tolerance != null && tolerance <= 0.00005) || fineValidated
      || (materia.casting.CastingRecordCodec.optionalBool(report, "referenceForceAccepted") == true
      && materia.casting.CastingRecordCodec.optionalBool(report, "forceToleranceValidated") == true);
    final threads = materia.casting.CastingRecordCodec.rawField(report, "threads");
    final acceptanceBasis = materia.casting.CastingRecordCodec.rawField(report, "acceptanceBasis");
    final settings = {
      threads: threads,
      sweepToleranceMm: tolerance,
      pathToleranceMm: materia.casting.CastingRecordCodec.rawField(report, "pathToleranceMm"),
      historyCsv: materia.casting.CastingRecordCodec.rawField(report, "historyCsv"),
      fineFullStrokeValidated: fineValidated,
      forceStudyValidated: validated,
      acceptanceBasis: acceptanceBasis
    };
    println("REFERENCE_FORCE_INPUTS " + materia.project.CanonicalJson.write({
      peakTangentialN: number("forceN"),
      peakRadialN: number("radialN"),
      meanRadialN: meanKnown ? mean : null,
      meanForThicknessRadialN: meanKnown ? thicknessMean : null,
      meanForThicknessBasis: thicknessMeanBasis,
      radialVariation: history,
      variationBasis: history == null ? "legacy run has no per-pass record: retain conservative 0..peak radial range"
        : "measured radial window statistics and successive per-gash steps",
      sweepToleranceMm: tolerance,
      threads: threads,
      fineFullStrokeValidated: fineValidated,
      forceStudyValidated: validated,
      acceptanceBasis: acceptanceBasis
    }));
    supportSensitivity({
      meanForceBound: meanKnown && thicknessMean != null ? thicknessMean : number("radialN"),
      rangeForceBound: range,
      peakForce: number("radialN"),
      basis: meanKnown ? thicknessMeanBasis
        : "legacy peak-only report: mean and varying range conservatively bounded by radial peak; actual mean unavailable",
      meanMeasured: meanKnown,
      history: history,
      forceValidated: validated,
      forceSettings: materia.project.CanonicalJson.toJsonValue(settings)
    });
    final b = machine.spindle.motor.rating;
    final c = machine.tableSpec;
    final bTorque = machine.spindle.jointTorque(b.ratedTorque) * reserve;
    final bPower = b.ratedTorque * b.ratedSpeed * reserve;
    final cTorque = c.continuousTorque
      * reserve - c.number("sealDrag") - c.number("sealDragRipple") - c.number("coggingTorque");
    check(cam.rpm * 2 * Math.PI / 60 <= machine.spindle.maxSpeed() && cam.tableRpm * 2 * Math.PI / 60 <= c.maxSpeed,
      "reference process speeds within installed limits");
    check(number("torqueNm") <= bTorque && number("powerW") <= bPower,
      "measured reference spindle loads retain 20 percent reserve");
    check(number("tableTorqueBoundNm") <= cTorque, "measured reference table torque bound retains 20 percent reserve");
    final members = machine.components();
    final motor = cast(members.filter(m -> m.id == "Xmotor")[0].component, materia.machine.motion.ServoMotor);
    final screw = cast(members.filter(m -> m.id == "Xscrew")[0].component, materia.machine.motion.LeadScrew);
    final nut = cast(members.filter(m -> m.id == "Xnut")[0].component, materia.machine.motion.BallNut);
    final xForce = motor.rating.ratedTorque * 2 * Math.PI / (screw.thread.lead * 0.001) * nut.efficiency() * reserve;
    check(number("radialN") <= xForce, "measured reference radial load retains X continuous thrust reserve");
    println("REFERENCE_RATINGS " + materia.project.CanonicalJson.write({
      spindleTorqueLimitNm: bTorque,
      spindlePowerLimitW: bPower,
      tableTorqueLimitNm: cTorque,
      xThrustLimitN: xForce,
      reserve: 0.2,
      forceSettings: settings,
      scope: "installed assumed continuous ratings; static process loads only, inertia/gravity and tooth peaks excluded"
    }));
    println('Reference load ratings: $assertions checks passed');
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("casting-mass")) {
      println('casting mass: ${HobberCastingMassChecks.run(new FlexsplineHobber())} assertions passed');
      return;
    }
    if (std.process.Environment.arguments().contains("z-drive-checks")) {
      HobberZDriveChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("casting-support")) {
      HobberDriveSupportChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("foot-checks")) {
      HobberFootChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("purchased-table")) {
      HobberPurchasedTableChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("loading-sizing")) {
      HobberLoadingSizing.run();
      return;
    }
    if (std.process.Environment.arguments().contains("table-tilt-checks")) {
      HobberTableTiltChecks.run();
      return;
    }
    if (std.process.Environment.arguments().contains("base-report")) {
      println(materia.project.CanonicalJson.write(FlexsplineHobberBaseReport.measure(FlexsplineHobber())));
      return;
    }
    if (std.process.Environment.arguments().contains("loading-checks")) {
      HobberLoadingChecks.run();
      return;
    }
    if (std.process.Environment.arguments().length > 1 && std.process.Environment.arguments()[0] == "layout-section") {
      FlexsplineHobberLayoutReport.writeSection(FlexsplineHobber(), std.process.Environment.arguments()[1]);
      return;
    }
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "ge-range") {
      HobberGERangeChecks.run();
      return;
    }
    if (std.process.Environment.arguments().length > 1 && std.process.Environment.arguments()[0] == "scene-bounds") {
      println(materia.project.CanonicalJson
        .write(FlexsplineHobberLayoutReport.sceneBounds(std.process.Environment.arguments()[1])));
      return;
    }
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "ge-frame") {
      HobberGEFrameChecks.run();
      return;
    }
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "layout-metrics") {
      println(materia.project.CanonicalJson.write(FlexsplineHobberLayoutReport.measure(FlexsplineHobber())));
      return;
    }
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "installation") {
      HobberInstallationChecks.run();
      return;
    }
    if (std.process.Environment.arguments().length > 0 && std.process.Environment.arguments()[0] == "interferences") {
      HobberInterferenceChecks.run();
      return;
    }
    if (std.process.Environment.arguments().length > 0
      && std.process.Environment.arguments()[0] == "reference-budget") {
      FlexsplineHobberBudget.run(std.process.Environment.arguments().slice(1));
      return;
    }
    if (std.process.Environment.arguments().length == 1 && std.process.Environment.arguments()[0] == "wall-cuts") {
      wallCuts();
      return;
    }
    if (std.process.Environment.arguments().length == 1
      && std.process.Environment.arguments()[0] == "support-sensitivity") {
      final designRadial = 100 * Math.tan(20 * Math.PI / 180);
      supportSensitivity({
        meanForceBound: designRadial,
        rangeForceBound: designRadial,
        peakForce: designRadial,
        basis: "provisional assumed Fc=100 N design load; not a safe bound on the running cut; radial components conditional on this assumption",
        meanMeasured: false,
        forceValidated: false
      });
      return;
    }
    if (std.process.Environment.arguments().length == 2
      && std.process.Environment.arguments()[0] == "reference-loads") {
      referenceLoads(std.process.Environment.arguments()[1]);
      return;
    }
    if (std.process.Environment.arguments().length > 0
      && (std.process.Environment.arguments()[0] == "scene" || std.process.Environment.arguments()[0] == "cutting")) {
      final cutting = std.process.Environment.arguments()[0] == "cutting";
      final data = materia.project.SceneArtifact.decode(HobberEnclosurePreview.scene());
      if (cutting) {
        final moving = data.machineMotion;
        if (moving == null || moving.hobbing == null) throw "cutting job missing from artifact";
        check(moving.hobbing.teeth == 40 && moving.hobbing.gashes == 4,
          "coarse cutting job round-trips typed wire metadata");
      }
      final definition = data.assemblyDefinition;
      if (definition == null) throw "preview missing definition";
      final actuators = definition.actuators;
      if (actuators == null) throw "missing preview drives";
      check(actuators.length == 7 && data.parts.length > 30,
        "project preview exports complete mechanical scene and drives");
      println('FlexsplineHobber scene: $assertions assertions passed, ${data.parts.length} definitions');
    } else {
      run();
    }
  }
}
