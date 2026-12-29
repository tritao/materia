import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.motion.BallScrew;
import materia.machine.motion.HzMotionDrawingScrew;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.MotorMount;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuNut;
import materia.machine.motion.ShaftCoupling;
import materia.machine.standard.SocketHeadCapScrew;

/** What the check report says of one catalogue model. */
typedef HzMotionCatalogNote = {model:String, status:String};

/** Worked Y-drive stack, not installed in the mill. Uses an explicitly ordered
 * HZMotion screw-end profile; the existing Vallder screw is not modified.
 */
class HzMotionAxis extends MachineAssembly {
  public final mount = MotorMount.of("M60D-BK12-C", null, "hzmotion");
  public final motor = LeadshineServo.model("ELM2H-0400LA60F");
  public final screw = HzMotionDrawingScrew(400);
  public final nut = SfuNut("SFU1605", BallScrew.RACE_ROOT_DIAMETER);
  public final coupling = ShaftCoupling(14, 10, 25, 32);
  public function new(supplierFloating:Bool = true) {
    super();
    group("Linear axis");
    addComponent("mount", mount);
    addComponent("motor", motor);
    addMate("motor-seat", "fixed", "mount", "motor", "motor", "mountFace");
    final tip = mount.connector("screwShoulder").frame.z - HzMotionDrawingScrew.FIXED_END;
    addComponent("screw", screw, F.translation(0, 25, tip));
    addMemberConnector("mount", "screwSeat", F.axial(0, 25, tip));
    addMateOnAxis("screw-turn", "continuous", "mount", "screwSeat", "screw", "input", {axis: AssemblyVector(0, 1, 0)});
    attach("motorShaft", motor.shaft(), F.translation(0, 25, 0), "screw");
    attach("coupling", coupling, F.translation(0, 25, 16), "screw");
    final floating = tip + screw.totalLength - 11;
    // BF12's 6000 bearing is 8 mm wide, centered in its 20 mm housing; its DIN 471 ring holds it on the journal.
    final support = ScrewSupportUnit.model("BF12", supplierFloating ? "hzmotion" : ScrewSupportUnit.NOMINAL);
    final supportPose = F.compose(F.translation(0, 0, floating - 6), support.supportInFootFrame());
    attach("floating", support, supportPose, "mount");
    final seat = support.ringSeatZ();
    if (seat == null) throw "BF12 has no reviewed ring seat";
    attach("floatingRing",
      materia.machine.standard.RetainingRing.forShaft(support.boreDiameter),
      F.compose(supportPose, F.translation(0, 0, seat)),
      "floating");
    addComponent("nut", nut, F.translation(0, 25, 120));
    addMemberConnector("mount", "nutTravel", F.translation(0, 25, 120));
    addMemberConnector("nut", "travelSeat", F.identity());
    addMateOnAxis("travel",
      "prismatic",
      "mount",
      "nutTravel",
      "nut",
      "travelSeat",
      {axis: AssemblyVector(0, 0, 1), value: 0, limits: {lower: 0, upper: 200, velocity: null, effort: null}});
    addCoupling("screw-lead", "travel", "screw-turn", 2 * Math.PI / screw.thread.signedLead());
    var i = 0;
    for (p in motor.boltPattern()) {
      attach('motorBolt${++i}',
        SocketHeadCapScrew.metric("M5", 12),
        F.fromRotationMatrix(p.x, 25 + p.y, -motor.spec.flangeThickness, [1, 0, 0, 0, -1, 0, 0, 0, -1]),
        "mount");
    }
  }
  function attach(id:String, part:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    final parentPose = solvedPoses().get(parent);
    if (parentPose == null) throw "Missing parent pose " + parent;
    addComponent(id, part, pose);
    addMemberConnector(parent, 'to-$id', F.compose(F.inverse(parentPose), pose));
    addMemberConnector(id, "attachment", F.identity());
    addMate('attach-$id', "fixed", parent, 'to-$id', id, "attachment");
  }
  static function assert(ok:Bool, label:String):Void {
    if (!ok) throw label;
  }
  public static function checkAndWrite(catalogRows:Array<HzMotionCatalogNote>):Void {
    final axis = HzMotionAxis();
    axis.validate();
    final report:Array<{a:String, b:String, intersectionMm3:Float}> = [];
    final poses:Map<String, AssemblyFrame> = axis.solvedPoses();
    final cache = PosedParts();
    final pairs = [
      ["mount", "motor"],
      ["mount", "motorShaft"],
      ["mount", "coupling"],
      ["mount", "screw"],
      ["screw", "coupling"],
      ["motorShaft", "coupling"],
      ["motor", "motorShaft"],
      ["floating", "screw"],
      ["floatingRing", "screw"]
    ];
    for (pair in pairs) {
      final a = axis.components().filter(m -> m.id == pair[0])[0];
      final b = axis.components().filter(m -> m.id == pair[1])[0];
      final poseA = poses.get(a.id);
      final poseB = poses.get(b.id);
      if (poseA == null || poseB == null) throw 'Missing pose for ${a.id}/${b.id}';
      final v = cache.overlap(a.component, poseA, b.component, poseB);
      report.push({a: a.id, b: b.id, intersectionMm3: v});
      assert(v < 1e-5, 'Drive stack clash ${a.id}/${b.id}: $v');
    }
    cache.close();
    assert(axis.screw.designation != BallScrew(400).designation,
      "Required machining profile has a distinct BOM identity");
    final saved = axis.encode();
    final rebuilt = MachineAssembly.decode(saved, MachineKitComponents.standard());
    final before = axis.billOfMaterials().lines();
    final after = rebuilt.billOfMaterials().lines();
    before.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    after.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    assert(materia.project.CanonicalJson.write(before) == materia.project.CanonicalJson.write(after),
      "Complete drive BOM survives saved reconstruction");
    assert(LeadScrew(BallScrew.race(), 400).componentType() != null, "Default base screw recipe remains available");
    assert(LeadScrew(BallScrew.race(), 400, "CUSTOM-END").componentType() == null,
      "Code-only base screw identity cannot silently reconstruct as generic");
    final rebuiltModel = AssemblyModel("mm");
    rebuilt.addTo(rebuiltModel, "");
    final reopened = AssemblyState(rebuiltModel.definition("saved-y-drive"));
    for (travel in [0.0, 100, 200]) {
      reopened.setJoint("travel", travel);
      reopened.forwardKinematics();
      assert(Math.abs(reopened.joint("screw-turn") + travel * 2 * Math.PI / 5) < 1e-7, "Saved screw lead retained");
      final p = reopened.worldPose("nut");
      assert(Math.abs(p.z - 120 - travel) < 1e-6, "Nut follows travel");
      assert(p.z > axis.mount.connector("screwShoulder").frame.z
        && p.z + axis.nut.bodyLength < 34 + axis.screw.totalLength - 11,
        "Nut stays on race");
    }
    final tip = axis.mount.connector("screwShoulder").frame.z - HzMotionDrawingScrew.FIXED_END;
    assert(Math.abs(tip - 34) < 1e-6, "HZMotion prescribed end locates coupling tip");
    assert(tip - axis.motor.rating.shaftLength == 4, "Four mm shaft-end gap");
    final couplingPose = poses.get("coupling");
    final shaftPose = poses.get("motorShaft");
    if (couplingPose == null || shaftPose == null) throw "Missing coupling or motorShaft pose";
    final couplingStart = couplingPose.z;
    final motorEnd = shaftPose.z + axis.motor.rating.shaftLength;
    final motorEngagement = Math.min(motorEnd, couplingStart + axis.coupling.length / 2) - couplingStart;
    final screwEngagement = couplingStart + axis.coupling.length - Math.max(tip,
      couplingStart + axis.coupling.length / 2);
    assert(Math.abs(motorEngagement - 14) < 1e-6 && Math.abs(screwEngagement - 14) < 1e-6,
      "Actual shafts engage their respective coupling halves");
    for (hole in axis.coupling.setScrews) {
      final station = couplingStart + hole.z;
      assert(station < couplingStart + axis.coupling.length / 2 ? station < motorEnd : station > tip,
        "Each clamp acts on a shaft, not the end gap");
    }
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT to the repository root";
    final dir = root + "/build/suppliers/hzmotion";
    if (!std.fs.Files.metadata(dir).isOk()) std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/y-drive.assembly.json", saved).unwrap();
    std.fs.Files.writeText(dir + "/y-drive.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(axis.billOfMaterials().lines()),
      "  ")).unwrap();
    std.fs.Files.writeText(dir + "/checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "nominal drawing-based geometry checks only; procurement and manufacturing not qualified",
        catalog: catalogRows,
        driveClearances: report,
        travelChecksMm: [0,
          100, 200],
        shaftEndGapMm: 4,
        motorEngagementMm: 14,
        screwEngagementMm: 14,
        screwRequiredProfile: {
          source: "Motor_Bracket.pdf p10",
          fixedEndMm: 51,
          bearingJournalMm: 12,
          couplingSeatMm: 10,
          couplingSeatLengthMm: 15,
          lockThread: "M12x1",
          threadLengthMm: 12
        },
        vallderCompatibility: {
          dropIn: false,
          fixedEndMm: 54,
          reason: "Different prescribed end stack; no Vallder model was changed"
        },
        unresolved: [
          "Supplier BK12-C/BF12 geometry; BF12 housing and bearing from the STEP, its DIN 471 ring a separate installed part",
          "Webs, bearing internals, pilot recess and external fillets are simplified",
          "M5 engagement is nominal 5.4 mm; bracket effective thread depth is unpublished",
          "Coupling D25 L32 14/10 is a custom reference geometry, not a selected supplier SKU",
          "Supplier locknut/collars and bearing preload are included metadata, not independently articulated parts",
          "First Y stack has no mill frame attachment or guide/carriage structure",
          "BF12 mass and adapter masses are unknown; no axis sizing result uses guessed masses"
        ]
      }),
      "  ")).unwrap();
  }
}
