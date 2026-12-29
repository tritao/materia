import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.FoundationJoint;
import materia.casting.InterfaceRequirement;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;
import materia.machine.structural.AssemblyDesignChecks;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation;

/** Synthetic nominal joint, not a production gap or hardware selection. */
class FoundationJointDesignTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function joint():FoundationJoint return {
    id: "column-base",
    lowerBody: "lower/casting",
    upperBody: "upper/casting",
    route: FoundationJointRoute.Grouted,
    gapMm: 2,
    gapToleranceMm: 0.1,
    seats: [{id: "seat",
      lower: {member: "lower/seat", feature: "seat"}, upper: {member: "upper/seat", feature: "seat"}}],
    jacks: [{
      id: "jack",
      screw: "jack",
      receiver: {member: "block", feature: "fixing"},
      bearing: {member: "upper/seat", feature: "seat"}
    }],
    anchors: [{
      id: "anchor",
      screw: "anchor",
      target: {member: "lower/seat", feature: "fixing"},
      through: [{member: "upper/seat", feature: "fixing"}]
    }],
    cureBeforeTorque: true
  };
  static function seat(width:Float, holes:String):CastInsert {
    final requirement:InterfaceRequirement = {
      id: "seat",
      geometry: Plane(F.translation(0, 0, 20)),
      route: InterfaceRoute.AsSupplied,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("Finishing process error allocation"),
      permittedFinishes: [InterfaceFinish.AsSupplied],
      positionToleranceMm: 0.01,
      datumReference: "primary",
      relationshipIds: []
    };
    return CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, 40, 20), holes).setToken("role",
      materia.casting.InsertSpec.InsertRole.ColumnMount).setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied).setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([requirement]))));
  }
  static function fixture(definition:FoundationJoint, upperZ:Float = 42):MachineAssembly return model(definition,
    upperZ).assembly;
  static function model(definition:FoundationJoint,
      upperZ:Float = 42,
      jackX:Float = 70,
      flatJack:Bool = false,
      flatAnchor:Bool = false):{
        assembly:MachineAssembly,
        lower:MineralFoundation
      } {
    final thread = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(4).mating());
    final lower = MineralFoundation(ComponentValues().setNumber("width", 100).setNumber("depth",
      80).setNumber("height", 40),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.ColumnMount,
        part: seat(40, InsertHoles.tappedBlind(thread, 20)),
        pose: F.translation(0, 0, 20),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      }]);
    final upper = MineralFoundation(ComponentValues().setNumber("width", 180).setNumber("depth",
      80).setNumber("height", 40),
      [{
        id: "seat",
        purpose: materia.casting.InsertSpec.InsertRole.ColumnMount,
        part: seat(180, InsertHoles.through(thread.clearanceDiameter, 20)),
        pose: F.compose(F.translation(0, 0, 20), F.turnY(Math.PI)),
        openings: [
          materia.casting.CastingPatterns.face("body.z-min"),
          materia.casting.CastingPatterns.face("body.x-min"),
          materia.casting.CastingPatterns.face("body.x-max")
        ]
      }]);
    final blockThread = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(6).mating());
    final block = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(40, 40, 10),
      InsertHoles.tappedThrough(blockThread, 10)).setToken("role",
      materia.casting.InsertSpec.InsertRole.ColumnMount));
    final result = MachineAssembly();
    result.include("lower", lower);
    result.include("upper", upper, F.translation(0, 0, upperZ));
    result.addComponent("block", block, F.translation(jackX, 0, 20));
    final jack:materia.machine.component.MachineComponent = flatJack
      ? materia.machine.standard.SocketSetScrew.forThread(materia.machine.standard.FastenerThreads.coarse(6),
      30) : materia.machine.standard.SocketHeadCapScrew.metric("M6",
      30,
      materia.machine.standard.PropertyClass.Steel88);
    result.addComponent("jack", jack, F.compose(F.translation(jackX, 0, 12), F.turnY(Math.PI)));
    final anchor:materia.machine.component.MachineComponent = flatAnchor
      ? materia.machine.standard.SocketSetScrew.forThread(materia.machine.standard.FastenerThreads.coarse(4),
      30) : materia.machine.standard.SocketHeadCapScrew.metric("M4",
      30,
      materia.machine.standard.PropertyClass.Steel88);
    result.addComponent("anchor", anchor, F.translation(0, 0, 62));
    result.addDesignRequirement(FoundationConnection("joint-instance", definition));
    return {assembly: result, lower: lower};
  }
  static function hasCode(result:materia.machine.assembly.Diagnostics,
      code:String):Bool return result.items.any(item -> item.code == code);
  static function invalid(result:materia.machine.assembly.Diagnostics,
      message:String):Bool return result.items.count(item -> item.code == "design.invalid-requirement"
    && item.message.contains(message)) == 1;
  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (error:Exception) message = '$error';
    check(message.contains(expected), 'Expected "$expected", got "$message"');
  }
  /** One hash-integrity regression covers every listed package artifact. */
  static function packageIntegrity(directory:String):Void {
    final manifest =
      materia.cad.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText(directory + "/manifest.json").unwrap());
    check(manifest.int("version") == 16, "the package has one strict boundary format");
    final report = materia.cad.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText(directory + "/tooling-section-drawings.json").unwrap());
    final records = materia.casting.CastingRecordCodec.array(report, "drawings");
    final rendered = records.filter(record -> materia.casting.CastingRecordCodec
      .string(materia.casting.CastingRecordCodec.field(record, "validation"), "status") == "pass");
    check(rendered.length > 0, "the package includes finished tooling sections");
    final renderedId = materia.casting.CastingRecordCodec.string(rendered[0], "id");
    final path = directory + "/" + materia.machine.tooling.ToolingSectionReview.filename(renderedId) + ".svg";
    final original = std.fs.Files.readText(path).unwrap();
    try {
      std.fs.Files.writeText(path, original + "<!-- modified -->\n").unwrap();
      rejects(() -> materia.machine.tooling.ToolingPackageManifest.verify(directory), "Tooling artifact hash differs");
    } catch (error:Exception) {
      std.fs.Files.writeText(path, original).unwrap();
      throw error;
    }
    std.fs.Files.writeText(path, original).unwrap();
  }

  static function exportJoint(plan:materia.tooling.casting.CastingMoldPlan):Void {
    var fabrication = materia.tooling.export.ToolingFabrication.plan(plan, FoundationContextTests.fabricationSpec());
    final directory = std.fs.Files.workingDirectory().toString() + "/build/tooling/synthetic-foundation-joint-"
      + prefixChars(fabrication.fingerprint, 12);
    materia.machine.tooling.ToolingFiles.directory(directory);
    final checks = materia.machine.tooling.ToolingFabricationExport.write(plan, fabrication, directory);
    final validationBefore = materia.tooling.ToolingCodec.canonical(checks.concat(fabrication.validation));
    materia.machine.tooling.ToolingPackageManifest.write(directory, fabrication, checks, plan);
    materia.machine.tooling.ToolingPackageManifest.verify(directory);
    packageIntegrity(directory);
    final missing = materia.machine.tooling.ToolingPackageManifest.missingInputs(plan,
      fabrication,
      checks.concat(fabrication.validation));
    final reasons = [for (input in missing) input.reason];
    check(reasons.length > 0, "the package reports available missing inputs");
    final seen:Map<String, Bool> = [];
    for (input in missing) {
      check(!seen.exists(input.reason) && input.checks.length > 0,
        "each missing input appears once with the checks it blocks");
      seen.set(input.reason, true);
    }
    final status = std.fs.Files.readText(directory + "/START-HERE.md").unwrap();
    final missingAt = status.find("Missing inputs and evidence");
    final recordedAt = status.find("Recorded kit status");
    check(missingAt != null && recordedAt != null && missingAt.isBefore(recordedAt),
      "the kit leads with missing inputs before instance findings");
    check(materia.tooling.ToolingCodec.canonical(checks.concat(fabrication.validation)) == validationBefore,
      "the input summary preserves every detailed validation record");

    final manifest =
      materia.cad.parametric.DocumentCodec
      .parseJsonObject(std.fs.Files.readText(directory + "/manifest.json").unwrap());
    final rows = materia.cad.parametric.DocumentCodec.parseJsonValue(std.fs.Files.readText(directory + "/"
      + materia.casting.CastingRecordCodec.string(manifest, "validation")).unwrap()).asList()
      ?? throw "Validation report is not a list";
    check(rows.count(row -> materia.casting.CastingRecordCodec.string(row,
      "rule").startsWith("tooling.foundation-joint.")) == 18,
      "generation retains every source joint check in the detailed report");
    final synthetic = [
      materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.insert.anchorage.a.capacity.bearing",
        ["a"],
        "Missing bearing"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.insert.anchorage.b.capacity.bearing",
        ["b"],
        "Missing bearing"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.insert.anchorage.a.capacity.cone",
        ["a"],
        "Missing tensile"),
      materia.tooling.ToolingValidation.ToolingReadiness.pending("tooling.fixture.source-hole.a",
        ["a"],
        "Source thread absent")
    ];
    final savedBearing = fabrication.spec.mixBearingStressMPa;
    final savedTensile = fabrication.spec.mixTensileStrengthMPa;
    function withStrengths(base:materia.tooling.export.ToolingFabrication.FabricationPlan,
        bearing:Null<Float>, tensile:Null<Float>):materia.tooling.export.ToolingFabrication.FabricationPlan {
      final s = base.spec;
      return {
        lengthUnit: base.lengthUnit,
        sourceFingerprint: base.sourceFingerprint,
        fingerprint: base.fingerprint,
        spec: {
          revision: s.revision,
          sheetMaterialId: s.sheetMaterialId,
          solvent: s.solvent,
          adhesiveContainsEPS: s.adhesiveContainsEPS,
          resinReference: s.resinReference,
          mixBearingStressMPa: bearing,
          mixTensileStrengthMPa: tensile,
          compatibilityEvidence: s.compatibilityEvidence,
          gravityMps2: s.gravityMps2,
          loadFactor: s.loadFactor,
          compactionPressurePa: s.compactionPressurePa,
          compactionEvidence: s.compactionEvidence,
          plates: s.plates,
          braces: s.braces,
          fasteners: s.fasteners,
          coreRestraints: s.coreRestraints,
          rigidRestraints: s.rigidRestraints,
          blankMarginMm: s.blankMarginMm,
          blankKerfMm: s.blankKerfMm,
          couponClearancesMm: s.couponClearancesMm
        },
        panelRequirements: base.panelRequirements,
        sheetStock: base.sheetStock,
        blankPlacements: base.blankPlacements,
        coupon: base.coupon,
        locatorCoupon: base.locatorCoupon,
        loads: base.loads,
        validation: base.validation,
        fabrication: base.fabrication,
        replacementGroups: base.replacementGroups
      };
    }
    fabrication = withStrengths(fabrication, null, null);
    final grouped = materia.machine.tooling.ToolingPackageManifest.missingInputs(plan, fabrication, synthetic);
    check(grouped.length == 2 && grouped[0].reason == "Cured mix bearing strength"
      && grouped[0].checks.length == 2 && grouped[1].checks.length == 1,
      "shared strengths group instances without mixing bearing and cone dependencies");
    synthetic.reverse();
    check(materia.tooling.ToolingCodec.canonical(grouped)
      == materia.tooling.ToolingCodec.canonical(materia.machine.tooling.ToolingPackageManifest.missingInputs(plan,
      fabrication,
      synthetic)),
      "the missing-input list is independent of instance order");
    fabrication = withStrengths(fabrication, 100, fabrication.spec.mixTensileStrengthMPa);
    check(materia.machine.tooling.ToolingPackageManifest.missingInputs(plan, fabrication, synthetic).length == 1,
      "a supplied strength clears only its missing input, without clearing other dependencies");
    final sourceText = materia.machine.tooling.ToolingPackageManifest.statusText(synthetic, grouped, []);
    check(sourceText.contains("tooling.insert.anchorage.*.capacity.bearing") && sourceText.contains("2 checks"),
      "the opening list summarizes repeated instances while preserving their rule selector");
    final missingSourceAt = sourceText.find("tooling.fixture.source-hole.a");
    final kitStatusAt = sourceText.find("Recorded kit status");
    check(missingSourceAt != null && kitStatusAt != null && kitStatusAt.isBefore(missingSourceAt),
      "missing source threads remain source actions rather than workshop inputs");
    fabrication = withStrengths(fabrication, savedBearing, savedTensile);
    final inventory = std.fs.Files.readText(directory + "/foundation-joint-hardware.csv").unwrap();
    check(inventory.contains("anchor") && inventory.contains("jack") && inventory.contains("iso4762-8.8"),
      "fabrication inventory retains the source joint's real standard fasteners");
    final sequence = std.fs.Files.readText(directory + "/foundation-joint-sequence.csv").unwrap();
    final cureAt = sequence.find("cure evidence");
    final torqueAt = sequence.find("Apply and inspect the approved final torque");
    check(cureAt != null && torqueAt != null && cureAt.isBefore(torqueAt)
      && sequence.contains("pending"),
      "joint process sequence retains cure-before-final-torque without claiming physical evidence");
  }
  static function prefixChars(text:String, count:Int):String {
    final cursor = std.text.TextCursor(text);
    for (_ in 0...count) {
      if (cursor.advance() == null) break;
    }
    return text.slice(text.startIndex(), cursor.index());
  }

  static function threadLimits(source:materia.casting.FoundationJointSources, definition:FoundationJoint):Void {
    final original = materia.casting.FoundationJointSources.FoundationJointSourceCodec.copy(source);
    var facts = materia.casting.FoundationJointSources.FoundationJointSourceCodec.copy(original);
    final anchor = definition.anchors[0];
    final jack = definition.jacks[0];
    function measure(receiver:Bool = false):Array<materia.casting.FoundationJointAnalysis.FoundationJointFinding> {
      final subject = receiver ? "jack-" + jack.id : "anchor-" + anchor.id;
      return materia.casting.FoundationJointAnalysis.check(facts, definition).filter(f -> f.subject == subject);
    }
    function passes(code:String,
        receiver:Bool = false):Bool return measure(receiver).count(f -> f.code == code && f.passed) == 1;
    function reset():Void facts = materia.casting.FoundationJointSources.FoundationJointSourceCodec.copy(original);
    function screw():materia.casting.FoundationJointSources.FoundationJointScrew return materia.casting.FoundationJointAnalysis
      .screw(facts,
      anchor.screw);
    function setScrew(next:materia.casting.FoundationJointSources.FoundationJointScrew):Void {
      for (i in 0...facts.screws.length) {
        if (facts.screws[i].member == anchor.screw) facts.screws[i] = next;
      }
    }
    function setScrewShank(value:Float):Void {
      final s = screw();
      setScrew({
        member: s.member,
        kind: s.kind,
        partNumber: s.partNumber,
        thread: s.thread,
        shankLength: value,
        threadedLength: s.threadedLength,
        bearingFrame: s.bearingFrame
      });
    }
    function setScrewBearing(frame:AssemblyFrame):Void {
      final s = screw();
      setScrew({
        member: s.member,
        kind: s.kind,
        partNumber: s.partNumber,
        thread: s.thread,
        shankLength: s.shankLength,
        threadedLength: s.threadedLength,
        bearingFrame: frame
      });
    }
    function updateHole(ref:materia.casting.FoundationJoint.FoundationJointReference,
        fn:(materia.casting.InsertHole) -> materia.casting.InsertHole):Void {
      for (ii in 0...facts.inserts.length) {
        if (facts.inserts[ii].member == ref.member) {
          final ins = facts.inserts[ii];
          final nextHoles = [for (h in ins.spec.holes) h.id == ref.feature ? fn(h) : h];
          facts.inserts[ii] = {
            member: ins.member,
            pose: ins.pose,
            spec: {
              body: ins.spec.body,
              holes: nextHoles,
              origin: ins.spec.origin,
              anchorage: ins.spec.anchorage,
              interfaces: ins.spec.interfaces
            }
          };
        }
      }
    }
    function holeWith(h:materia.casting.InsertHole,
        ?counterbore:materia.casting.InsertHole.InsertCounterbore,
        ?relief:materia.casting.InsertHole.InsertBoreRelief,
        ?threadDepth:Float,
        setCounterbore:Bool = false,
        setRelief:Bool = false,
        setThreadDepth:Bool = false):materia.casting.InsertHole return {
          id: h.id,
          frame: h.frame,
          diameter: h.diameter,
          depth: h.depth,
          extent: h.extent,
          thread: h.thread,
          tapDrill: h.tapDrill,
          threadDepth: setThreadDepth ? threadDepth : h.threadDepth,
          clearanceDiameter: h.clearanceDiameter,
          counterbore: setCounterbore ? counterbore : h.counterbore,
          relief: setRelief ? relief : h.relief,
          limits: h.limits
        };
    check(!measure().any(f -> !f.passed), "the source anchor meets its own resolved thread limits");
    check(!measure(true).any(f -> !f.passed), "the through-tapped receiver permits reverse screw entry");
    setScrewShank(27.2);
    check(passes("thread-engagement"), "engagement at the source minimum is accepted");
    setScrewShank(27.19);
    check(!passes("thread-engagement"), "shorter full-thread overlap fails the actual source minimum");
    reset();
    setScrewShank(50);
    check(passes("thread-engagement") && !passes("thread-shank"),
      "adequate threaded overlap cannot hide a smooth shank inside tapped steel");
    reset();
    setScrewShank(38.9);
    check(passes("thread-tip-gap"), "tip clearance at the source policy minimum is accepted");
    setScrewShank(38.91);
    check(!passes("thread-tip-gap"), "a screw short of the drill floor can still violate usable-thread tip clearance");
    reset();
    final bf = screw().bearingFrame;
    setScrewBearing(AssemblyFrame(bf.x + 0.1, bf.y, bf.z, bf.qx, bf.qy, bf.qz, bf.qw));
    check(!passes("thread-axis"), "an offset screw cannot qualify by interval overlap alone");
    reset();
    setScrewBearing(F.compose(screw().bearingFrame, F.turnY(0.001)));
    check(!passes("thread-axis"), "a tilted screw does not share the source hole axis");
    reset();
    updateHole(anchor.target, h -> holeWith(h, {diameter: 8, depth: 5}, null, null, true));
    check(!passes("thread-engagement"), "counterbore depth does not contribute full thread engagement");
    updateHole(anchor.target, h -> holeWith(h, {diameter: 8, depth: 18}, null, null, true));
    check(!passes("thread-engagement"),
      "a counterbore consuming the usable thread cannot create a reversed phantom interval");
    reset();
    updateHole(anchor.target,
      h -> holeWith(h, null, {diameter: 6, start: materia.casting.InsertHole.InsertHoleCodec.threadDepth(h)}, null,
      false, true));
    setScrewShank(40);
    check(passes("thread-tip-gap"), "a declared enlarged blind relief admits the tip beyond the full-thread endpoint");
    setScrewShank(40.31);
    check(!passes("thread-tip-gap"), "a relief does not remove the source tip-gap requirement at the drill floor");
    reset();
    setScrewBearing(F.compose(screw().bearingFrame, F.turnY(Math.PI)));
    check(!passes("thread-entry"), "a blind source hole cannot be approached through its intact back wall");
    reset();
    updateHole(jack.receiver, h -> holeWith(h, null, null, 8, false, false, true));
    check(!passes("thread-entry", true),
      "reverse entry cannot pass an untapped tail of a partially tapped through bore");
    reset();
    final common = F.compose(F.translation(120, -80, 200), F.turnY(0.7));
    for (i in 0...facts.inserts.length) {
      final ins = facts.inserts[i];
      facts.inserts[i] = {member: ins.member, pose: F.compose(common, ins.pose), spec: ins.spec};
    }
    for (i in 0...facts.screws.length) {
      final fast = facts.screws[i];
      facts.screws[i] = {
        member: fast.member,
        kind: fast.kind,
        partNumber: fast.partNumber,
        thread: fast.thread,
        shankLength: fast.shankLength,
        threadedLength: fast.threadedLength,
        bearingFrame: F.compose(common, fast.bearingFrame)
      };
    }
    check(!measure().any(f -> !f.passed) && !measure(true).any(f -> !f.passed),
      "screw engagement and reverse receiver entry are invariant under common rigid placement");
  }
  static function finiteContact():Void {
    for (x in [70.0, 87.0, 89.0, 93.0, 0.0]) {
      final fixture = model(joint(), 42, x);
      final expected = x == 70 || x == 87;
      final diagnostics = AssemblyDesignChecks.check(fixture.assembly);
      check(hasCode(diagnostics, "design.foundation-joint.jack-finite-contact") != expected,
        "finite actual bearing coverage at jack x=" + x);
      check(!hasCode(diagnostics, "design.foundation-joint.jack-contact"),
        "infinite bearing-plane coincidence alone cannot detect an edge or the bearing hole");
      final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(fixture.assembly,
        "lower/casting",
        [{id: "seat", member: "lower/seat"}]);
      final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(fixture.lower, "joint-bearing-test", 1,
        context);
      final reports = materia.machine.tooling.FoundationJointCad.review(input);
      check(reports.length == 1
        && (reports[0].status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass) == expected,
        "fingerprinted source reconstruction agrees with actual assembly bearing contact");
    }
    final fixture = model(joint());
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(fixture.assembly,
      "lower/casting",
      [{id: "seat", member: "lower/seat"}]);
    final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(fixture.lower, "joint-hardware-check", 1,
      context);
    final facts = input.interfaceContext;
    if (facts == null) throw "Expected joint source context";
    final fs0 = facts.jointSources.screws[0];
    facts.jointSources.screws[0] = {
      member: fs0.member,
      kind: fs0.kind,
      partNumber: fs0.partNumber,
      thread: fs0.thread,
      shankLength: fs0.shankLength,
      threadedLength: fs0.threadedLength - 1,
      bearingFrame: fs0.bearingFrame
    };
    rejects(() -> materia.machine.tooling.FoundationJointCad.review(input),
      "Joint hardware differs from source standard component");
  }

  static function toolingSnapshot():Void {
    final fixture = model(joint());
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(fixture.assembly,
      "lower/casting",
      [{id: "seat", member: "lower/seat"}]);
    final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(fixture.lower, "joint-base", 1, context);
    check(context.foundationJoints.length == 1 && context.jointSources.bodies.length == 2
      && context.jointSources.inserts.length == 3 && context.jointSources.screws.length == 2,
      "tooling copies the scoped joint and de-duplicates actual source components");
    final encoded = materia.tooling.ToolingCodec.encodeInput(input);
    var copy = materia.tooling.ToolingCodec.decodeInput(encoded);
    check(materia.tooling.ToolingCodec.encodeInput(copy) == encoded,
      "source joint facts round trip with the foundation fingerprint");
    check(materia.tooling.casting.FoundationJointQualification.missingSource(copy) == null,
      "declared source joint resolves the mounting-interface definition request");
    var contextCopy = copy.interfaceContext;
    if (contextCopy == null) throw "Expected source context";
    final facts = contextCopy.jointSources;
    threadLimits(facts, contextCopy.foundationJoints[0].joint);
    final checks = materia.tooling.casting.FoundationJointQualification.analyze(copy, []);
    check(!checks.any(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
      "portable checks recompute the same nominal joint geometry as native design checks");
    check(checks.count(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending) == 1
      && checks.count(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported) == 1,
      "source declarations never qualify cure evidence, finite contacts or restraint");
    final unknown:Array<materia.tooling.casting.CastingMoldPlan.FoundationJointProcess> = [{
      jointId: "missing",
      materialReference: null,
      cureEvidence: []
    }];
    rejects(() -> materia.tooling.casting.FoundationJointQualification.analyze(copy, unknown),
      "Unknown source foundation joint process");
    for (ii in 0...facts.inserts.length) {
      if (facts.inserts[ii].member == "lower/seat") {
        final ins = facts.inserts[ii];
        final h0 = ins.spec.holes[0];
        facts.inserts[ii] = {
          member: ins.member,
          pose: ins.pose,
          spec: {
            body: ins.spec.body,
            holes: [{
              id: h0.id,
              frame: h0.frame,
              diameter: h0.diameter,
              depth: h0.depth,
              extent: h0.extent,
              thread: h0.thread,
              tapDrill: h0.tapDrill,
              threadDepth: (16.0: Null<Float>),
              clearanceDiameter: h0.clearanceDiameter,
              counterbore: h0.counterbore,
              relief: h0.relief,
              limits: h0.limits
            }].concat(ins.spec.holes.slice(1)),
            origin: ins.spec.origin,
            anchorage: ins.spec.anchorage,
            interfaces: ins.spec.interfaces
          }
        };
      }
    }
    rejects(() -> materia.tooling.ToolingCodec.copyInput(copy), "Joint context differs from source insert");
    copy = materia.tooling.ToolingCodec.decodeInput(encoded);
    contextCopy = copy.interfaceContext;
    if (contextCopy == null) throw "Expected source context";
    for (si in 0...contextCopy.jointSources.screws.length) {
      final sc = contextCopy.jointSources.screws[si];
      if (sc.member == "jack") {
        contextCopy.jointSources.screws[si] = {
          member: sc.member,
          kind: sc.kind,
          partNumber: sc.partNumber,
          thread: sc.thread,
          shankLength: sc.shankLength + 1,
          threadedLength: sc.threadedLength,
          bearingFrame: sc.bearingFrame
        };
      }
    }
    check(materia.tooling.ToolingCodec.inputFingerprint(copy) != materia.tooling.ToolingCodec.inputFingerprint(input),
      "source fastener dimensions enter the foundation fingerprint");
    check(materia.tooling.casting.FoundationJointQualification.analyze(copy,
      []).count(c -> c.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail) == 1,
      "changed screw geometry is rechecked rather than trusting an encoded native verdict");
    copy = materia.tooling.ToolingCodec.decodeInput(encoded);
    contextCopy = copy.interfaceContext;
    if (contextCopy == null) throw "Expected source context";
    copy = {
      id: copy.id,
      revision: copy.revision,
      lengthUnit: copy.lengthUnit,
      datumScheme: copy.datumScheme,
      interfaceContext: {
        bodyMember: contextCopy.bodyMember,
        inserts: contextCopy.inserts,
        relationships: contextCopy.relationships,
        sources: contextCopy.sources,
        foundationJoints: [],
        jointSources: materia.casting.FoundationJointSources.FoundationJointSourceCodec.empty()
      },
      interfaces: copy.interfaces,
      envelope: copy.envelope,
      features: copy.features,
      postCureInserts: copy.postCureInserts,
      inserts: copy.inserts,
      liftingPoints: copy.liftingPoints
    };
    check(materia.tooling.casting.FoundationJointQualification
      .missingSource(materia.tooling.ToolingCodec.copyInput(copy))
      != null,
      "removing the source declaration restores the mounting-interface request");
    final baseDocument = SinglePocketSetup.document();
    final ds = baseDocument.setup;
    var document:materia.tooling.ToolingDocument = {
      input: input,
      setup: {
        id: ds.id,
        revision: ds.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(input),
        sourceToMold: F.fromRotationMatrix(0, 0, 40, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        fillHeightMm: 40,
        freeboardMm: ds.freeboardMm
      },
      recipe: baseDocument.recipe
    };
    final options:materia.tooling.casting.CastingMoldPlan.CastingMoldOptions = {
      replicationJigs: [],
      foundationJointProcesses: [],
      precision: [{
        insertId: "seat",
        masterReference: null,
        jigReference: null,
        masterFlatnessMm: null,
        releaseSpec: null,
        holeProtectionReference: null,
        evidence: []
      }],
      compaction: {
        method: materia.tooling.casting.CastingMoldPlan.CompactionMethod.Undeclared,
        bedInterfaceReference: null,
        frequencyHz: null,
        amplitudeMm: null,
        durationSeconds: null,
        evidence: []
      },
      serviceOrientation: F.identity(),
      overlapRule: materia.tooling.casting.CastingMoldPlan.OverlapRule.ReservedThenPriority,
      liftingEvidence: []
    };
    var plan = materia.tooling.casting.CastingMoldPlanner.plan(document, options);
    check(!plan.changeRequests.any(c -> c.kind
      == materia.tooling.casting.CastingMoldPlan.DesignChangeKind.FoundationJointDefinition),
      "a declared source joint clears its design-change request in the mold planner");
    check(!plan.fabrication.ready, "mold planning keeps source joint physical qualification open");
    exportJoint(plan);
    plan = {
      construction: plan.construction,
      id: plan.id,
      document: plan.document,
      sourceFingerprint: plan.sourceFingerprint,
      options: plan.options,
      handling: plan.handling,
      envelope: plan.envelope,
      cavity: plan.cavity,
      panels: plan.panels,
      supportPanels: plan.supportPanels,
      cores: plan.cores,
      coreUnits: plan.coreUnits,
      formers: plan.formers,
      seals: plan.seals,
      fixtures: plan.fixtures,
      features: plan.features,
      openings: plan.openings,
      hardware: plan.hardware,
      changeRequests: plan.changeRequests,
      validation: plan.validation.filter(c -> !c.rule.startsWith("tooling.foundation-joint.")),
      fabrication: plan.fabrication
    };
    rejects(() -> materia.tooling.casting.CastingMoldPlanner.validate(plan), "Foundation joint validation differs");
    document = {
      input: copy,
      setup: {
        id: document.setup.id,
        revision: document.setup.revision,
        sourceFingerprint: materia.tooling.ToolingCodec.inputFingerprint(copy),
        sourceToMold: document.setup.sourceToMold,
        fillHeightMm: document.setup.fillHeightMm,
        freeboardMm: document.setup.freeboardMm
      },
      recipe: document.recipe
    };
    plan = materia.tooling.casting.CastingMoldPlanner.plan(document, options);
    check(plan.changeRequests.count(c -> c.kind
      == materia.tooling.casting.CastingMoldPlan.DesignChangeKind.FoundationJointDefinition) == 1,
      "removing the declaration restores the real source request in the mold planner");
    final old = materia.casting.CastingRecordCodec
      .withField(materia.casting.CastingRecordCodec.parseJsonValue(materia.tooling.ToolingCodec.canonical(options)),
      "groutedJoints", Array<std.json.JsonValue>());
    rejects(() -> materia.tooling.casting.CastingMoldPlan.MoldOptions.read(old), "Invalid mold process record");
  }
  static function headlessJack():Void {
    final row = model(joint(), 42, 70, true);
    check(!AssemblyDesignChecks.check(row.assembly).hasErrors(),
      "fully threaded flat-point jacks retain the checked source load path");
    final context = materia.machine.tooling.FoundationAssemblyContext.snapshot(row.assembly,
      "lower/casting",
      [{id: "seat", member: "lower/seat"}]);
    final input = materia.machine.tooling.FoundationToolingAdapter.snapshot(row.lower, "headless-jack", 1, context);
    final copied = materia.tooling.ToolingCodec.copyInput(input);
    final sources = copied.interfaceContext;
    if (sources == null) throw "Missing headless-jack context";
    check(sources.jointSources.screws.count(screw -> screw.member == "jack"
      && screw.kind == materia.casting.FoundationJointSources.FoundationJointScrewKind.Iso4026NominalSteel
      && screw.threadedLength == screw.shankLength) == 1,
      "portable source records retain actual fully threaded ISO 4026 hardware");
    check(!materia.machine.tooling.FoundationJointCad.review(copied).any(check -> check.status
      == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
      "native contact reconstructs the recorded flat-point standard component");
    final wrong = model(joint(), 42, 70, false, true).assembly;
    check(invalid(AssemblyDesignChecks.check(wrong), "headed class 8.8"),
      "a headless jack cannot become a clamping anchor");
  }

  public static function main():Void run();

  public static function run():Void {
    headlessJack();
    final source = fixture(joint());
    final saved = source.encode();
    final copy = MachineAssembly.decode(saved);
    check(copy.encode() == saved, "foundation joint source declaration survives typed assembly encoding");
    final declarations = copy.designRequirements();
    switch declarations[0] {
      case FoundationConnection(_, j):
        final modified:FoundationJoint = {
          id: j.id,
          lowerBody: j.lowerBody,
          upperBody: j.upperBody,
          route: j.route,
          gapMm: 900,
          gapToleranceMm: j.gapToleranceMm,
          seats: j.seats,
          jacks: j.jacks,
          anchors: j.anchors,
          cureBeforeTorque: j.cureBeforeTorque
        };
        check(modified.gapMm != j.gapMm, "defensive copy can be replaced independently");
      default:
        throw "Expected joint";
    }
    check(copy.encode() == saved, "returned source joint declarations are defensive copies");
    var result = AssemblyDesignChecks.check(copy);
    final errors = [for (item in result.items) if (item.severity
      == materia.machine.assembly.Diagnostics.DiagnosticSeverity.Error) item.message];
    check(!result.hasErrors(), "valid synthetic source references and nominal gap: " + errors.join("; "));
    check(hasCode(result, "design.foundation-joint.qualification"),
      "nominal joint checks cannot qualify physical grout, restraint or cure");
    result = AssemblyDesignChecks.check(fixture(joint(), 43));
    check(hasCode(result, "design.foundation-joint.gap"), "a declaration cannot hide the wrong source assembly gap");
    check(hasCode(result, "design.foundation-joint.jack-contact"),
      "a moved foundation leaves the fixed jack tip off its bearing plane");
    var baseBad = joint();
    final s0 = baseBad.seats[0];
    var bad:FoundationJoint = {
      id: baseBad.id,
      lowerBody: baseBad.lowerBody,
      upperBody: baseBad.upperBody,
      route: baseBad.route,
      gapMm: baseBad.gapMm,
      gapToleranceMm: baseBad.gapToleranceMm,
      seats: [{id: s0.id, lower: {member: s0.lower.member, feature: "missing"},
        upper: s0.upper}].concat(baseBad.seats.slice(1)),
      jacks: baseBad.jacks,
      anchors: baseBad.anchors,
      cureBeforeTorque: baseBad.cureBeforeTorque
    };
    check(invalid(AssemblyDesignChecks.check(fixture(bad)), "Unknown foundation joint precision interface"),
      "source joint seats must resolve to actual precision interfaces");
    baseBad = joint();
    var a0 = baseBad.anchors[0];
    bad = {
      id: baseBad.id,
      lowerBody: baseBad.lowerBody,
      upperBody: baseBad.upperBody,
      route: baseBad.route,
      gapMm: baseBad.gapMm,
      gapToleranceMm: baseBad.gapToleranceMm,
      seats: baseBad.seats,
      jacks: baseBad.jacks,
      anchors: [{
        id: a0.id,
        screw: a0.screw,
        target: {member: a0.target.member, feature: "seat"},
        through: a0.through
      }].concat(baseBad.anchors.slice(1)),
      cureBeforeTorque: baseBad.cureBeforeTorque
    };
    check(invalid(AssemblyDesignChecks.check(fixture(bad)), "Unknown hole"),
      "a named precision plane cannot substitute for a source threaded hole");
    baseBad = joint();
    final j0 = baseBad.jacks[0];
    bad = {
      id: baseBad.id,
      lowerBody: baseBad.lowerBody,
      upperBody: baseBad.upperBody,
      route: baseBad.route,
      gapMm: baseBad.gapMm,
      gapToleranceMm: baseBad.gapToleranceMm,
      seats: baseBad.seats,
      jacks: [{id: j0.id, screw: "block", bearing: j0.bearing, receiver: j0.receiver}].concat(baseBad.jacks.slice(1)),
      anchors: baseBad.anchors,
      cureBeforeTorque: baseBad.cureBeforeTorque
    };
    check(invalid(AssemblyDesignChecks.check(fixture(bad)), "screw is not an actual fastener"),
      "jack hardware must be an actual fastener component");
    baseBad = joint();
    a0 = baseBad.anchors[0];
    bad = {
      id: baseBad.id,
      lowerBody: baseBad.lowerBody,
      upperBody: baseBad.upperBody,
      route: baseBad.route,
      gapMm: baseBad.gapMm,
      gapToleranceMm: baseBad.gapToleranceMm,
      seats: baseBad.seats,
      jacks: baseBad.jacks,
      anchors: [{
        id: a0.id,
        screw: a0.screw,
        target: a0.target,
        through: [{member: "block", feature: "fixing"}]
      }].concat(baseBad.anchors.slice(1)),
      cureBeforeTorque: baseBad.cureBeforeTorque
    };
    check(invalid(AssemblyDesignChecks.check(fixture(bad)), "source through-clearance hole"),
      "an unrelated tapped bore cannot substitute for the opposite foundation's clearance hole");
    final outer = MachineAssembly();
    outer.include("station", source, F.compose(F.translation(100, -200, 300), F.turnY(0.4)));
    check(!AssemblyDesignChecks.check(MachineAssembly.decode(outer.encode())).hasErrors(),
      "joint checks preserve ownership and geometry under nested common rigid transforms");
    for (r in outer.designRequirements()) {
      switch r {
        case FoundationConnection(id, j):
          check(id == "station/joint-instance" && j.id == "column-base",
            "occurrence and design IDs retain separate scopes");
          check(j.lowerBody == "station/lower/casting"
            && j.jacks[0].receiver.member == "station/block" && j.anchors[0].through[0].member == "station/upper/seat",
            "nesting remaps all source joint references");
        default:
          throw "Expected joint";
      }
    }
    finiteContact();
    toolingSnapshot();
    println('FoundationJointDesignTests: $assertions assertions passed');
  }
}
