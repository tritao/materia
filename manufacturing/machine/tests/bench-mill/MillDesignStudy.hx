import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.motion.GuideSupport;
import materia.machine.motion.GuideSupport.GuideSupportWrench;
import materia.machine.milling.MillDrawbarLayout;
import materia.machine.milling.MillSpindleDrivePart;
import materia.machine.milling.MillSpindleMotorLayout;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillZAxisLayout;
import materia.assembly.AssemblyFrames as F;

/** One axis's moving mass and its guides' worst static capacity use over the travel ends and load cases. */
typedef GuideLoadResult = {
  axis:String,
  cadMovingMassKg:Float,
  worstStaticUtilization:Float
}

/** Review packet from actual component datums. Reference calculations explicitly
 * exclude foundation/joint compliance, preload, fatigue and modal qualification.
 */
class MillDesignStudy {
  static function descends(id:String, root:String, parents:Map<String, String>):Bool {
    final seen:Map<String, Bool> = [];
    var current:Null<String> = id;
    while (current != null && !seen.exists(current)) {
      if (current == root) return true;
      seen.set(current, true);
      current = parents.get(current);
    }
    return false;
  }

  static function add(w:GuideSupportWrench, fx:Float, fy:Float, fz:Float, x:Float, y:Float, z:Float):GuideSupportWrench
    return GuideSupportWrench(fx: w.fx + fx,
      fy: w.fy + fy,
      fz: w.fz + fz,
      mx: w.mx + (y * fz - z * fy),
      my: w.my + (z * fx - x * fz),
      mz: w.mz + (x * fy - y * fx));

  public static function guideLoads(assembly:MachineAssembly, frame:BenchMillFrame):Array<GuideLoadResult> {
    if (frame.xyAxis == null || frame.zAxis == null) throw "Design load study needs all three mechanical axes";
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("mill-reference-loads"));
    final l:MillXYStageLayout = frame.xyAxis;
    final z:MillZAxisLayout = frame.zAxis;
    final parents = assembly.mateParents();
    final members = assembly.components();
    final studies = [
      {
        id: "x",
        joint: "xyStage/x",
        rail: "xyStage/railXFront",
        screw: "xyStage/screwX",
        root: "xyStage/blockX0",
        blocks: ["xyStage/blockX0", "xyStage/blockX1", "xyStage/blockX2", "xyStage/blockX3"]
      },
      {
        id: "y",
        joint: "xyStage/y",
        rail: "xyStage/railYLeft",
        screw: "xyStage/screwY",
        root: "xyStage/blockY0",
        blocks: ["xyStage/blockY0", "xyStage/blockY1", "xyStage/blockY2", "xyStage/blockY3"]
      },
      {
        id: "z",
        joint: "zAxis/z",
        rail: "zAxis/railLeft",
        screw: "zAxis/screw",
        root: "zAxis/blockLeftLower",
        blocks: ["zAxis/blockLeftLower", "zAxis/blockLeftUpper", "zAxis/blockRightLower", "zAxis/blockRightUpper"]
      }
    ];
    final results:Array<GuideLoadResult> = [];
    for (study in studies) {
      final moving = members.filter(m -> descends(m.id, study.root, parents));
      final masses = [for (m in moving) m.component.massProperties()];
      var total = 0.0;
      for (mass in masses) total += mass.mass;
      var worst = 0.0;
      for (x in [-l.xHalfTravel, l.xHalfTravel]) {
        for (y in [-l.yHalfTravel, l.yHalfTravel]) {
          for (q in [z.lower, 0.0]) {
            state.setJoint("xyStage/x", x);
            state.setJoint("xyStage/y", y);
            state.setJoint("zAxis/z", q);
            state.forwardKinematics();
            final inverse = F.inverse(state.worldPose(study.rail));
            final points = [for (id in study.blocks) {
              final p = state.worldConnector(id, "top");
              F.transformPoint(inverse, p.x, p.y, p.z);
            }];
            var cx = 0.0;
            var cy = 0.0;
            var cz = 0.0;
            var minX = points[0].x;
            var maxX = minX;
            var minZ = points[0].z;
            var maxZ = minZ;
            for (p in points) {
              cx += p.x / 4;
              cy += p.y / 4;
              cz += p.z / 4;
              minX = Math.min(minX, p.x);
              maxX = Math.max(maxX, p.x);
              minZ = Math.min(minZ, p.z);
              maxZ = Math.max(maxZ, p.z);
            }
            final shaft = state.worldPose(study.screw);
            final drive = F.transformPoint(inverse, shaft.x, shaft.y, shaft.z);
            final support = GuideSupport((maxX - minX) * 0.001,
              (maxZ - minZ) * 0.001,
              (drive.x - cx) * 0.001,
              (drive.y - cy) * 0.001);
            final tool = state.worldConnector("spindle/tool", "tip");
            final tip = F.transformPoint(inverse, tool.x, tool.y, study.id == "z" ? tool.z : l.tableTop + 50);
            for (loadCase in 0...8) {
              var w:GuideSupportWrench = GuideSupportWrench(fx: 0, fy: 0, fz: 0, mx: 0, my: 0, mz: 0);
              final ax = (loadCase & 1) == 0 ? -1.0 : 1.0;
              final ay = (loadCase & 2) == 0 ? -1.0 : 1.0;
              final az = (loadCase & 4) == 0 ? -1.0 : 1.0;
              for (i in 0...moving.length) {
                final mass = masses[i];
                final c = mass.centreOfMass;
                final world = F.transformPoint(state.worldPose(moving[i].id), c.x, c.y, c.z);
                final p = F.transformPoint(inverse, world.x, world.y, world.z);
                final force = F.transformVector(inverse, -mass.mass * ax, -mass.mass * ay, mass.mass * (-9.80665 - az));
                w = add(w, force.x, force.y, force.z, (p.x - cx) * 0.001, (p.y - cy) * 0.001, (p.z - cz) * 0.001);
              }
              if (study.id != "z") {
                final p = F.transformPoint(inverse, 0, l.centreY, l.tableTop + 50);
                final force = F.transformVector(inverse, -20 * ax, -20 * ay, 20 * (-9.80665 - az));
                w = add(w, force.x, force.y, force.z, (p.x - cx) * 0.001, (p.y - cy) * 0.001, (p.z - cz) * 0.001);
              }
              for (cuttingCase in 0...8) {
                final force = F.transformVector(inverse,
                  (cuttingCase & 1) == 0 ? -500 : 500,
                  (cuttingCase & 2) == 0 ? -500 : 500,
                  (cuttingCase & 4) == 0 ? -500 : 500);
                final cut = add(w, force.x, force.y, force.z, (tip.x - cx) * 0.001, (tip.y - cy) * 0.001,
                  (tip.z - cz) * 0.001);
                worst = Math.max(worst,
                  support.requireCapacity(cut,
                  materia.machine.motion.LinearRailSystem.rating(study.id == "z"
                  ? z.block.spec : l.block.spec).staticLoad,
                  2));
              }
            }
          }
        }
      }
      results.push({axis: study.id, cadMovingMassKg: total, worstStaticUtilization: worst});
    }
    return results;
  }

  public static function write(assembly:MachineAssembly, frame:BenchMillFrame, directory:String):Void {
    final folder = directory + "/design-review";
    function member(id:String):materia.machine.component.MachineComponent return assembly.components()
      .filter(row -> row.id
      == id)[0].component;
    final drive = cast(member("spindle/motorCarrier"), MillSpindleDrivePart);
    final motor = drive.motor().rating;
    final belt = cast(member("spindle/belt"), materia.machine.motion.transmission.TimingBelt);
    if (!std.fs.Files.metadata(folder).isOk()) std.fs.Files.createDirectory(folder).unwrap();
    final ids = [
      "frame/base/casting",
      "frame/column/casting",
      "xyStage/saddle",
      "xyStage/nutBracketY",
      "xyStage/table",
      "xyStage/motorMountX",
      "zAxis/head",
      "zAxis/carriage",
      "spindle/spindle",
      "spindle/motorCarrier",
      "spindle/reactionFrame",
      "spindle/cylinder",
      "spindle/beltGuard"
    ];
    final cache = PosedParts();
    final bounds:Array<{member:String, localBoundsMm:materia.machine.assembly.PosedParts.PartBox}> = [];
    {
      defer cache.close();
      for (id in ids) {
        final m = assembly.components().filter(row -> row.id == id)[0];
        final local = cache.local(m.component);
        final box = PosedParts.boxOf(local);
        local.shape.exportStep(folder + "/" + id.replace("/", "-") + ".step");
        bounds.push({member: id, localBoundsMm: box});
      }
    }
    // Section-only comparison of the actual deck depth and two 34x48 ribs.
    final xy = frame.xyAxis;
    final zLayout = frame.zAxis;
    if (xy == null || zLayout == null) throw "Design review needs all three mechanical axes";
    final depth = xy.tableDepth;
    final area = depth * 40 + 2 * 34 * 48;
    final centroid = (depth * 40 * 20 + 2 * 34 * 48 * (-24)) / area;
    final deckI = depth * Math.pow(40, 3) / 12;
    final ribbedI = deckI + depth * 40 * Math.pow(20 - centroid,
      2) + 2 * (34 * Math.pow(48, 3) / 12 + 34 * 48 * Math.pow(
      -24 - centroid,
      2));
    final casting = materia.machine.tooling.FoundationToolingAdapter.castingReview(frame.base,
      MillMoldSetup.document(frame),
      MillMoldSetup.input(frame).interfaceContext);
    final report = {
      castingDesign: {
        metrics: casting.metrics,
        failures: casting.failures,
        pending: casting.pending,
        unsupported: casting.unsupported,
        validation: casting.validation,
        diagnostics: casting.diagnostics.items,
        proposals: casting.proposals
      },
      status: "concept review; manufacturing release blocked",
      units: "mm N kg",
      assumptions: {
        cuttingForcePerWorldAxisN: 500,
        payloadKg: 20,
        payloadHeightAboveTableMm: 50,
        accelerationEnvelopeMetresPerSecondSquared: 1,
        guideStaticSafetyFactor: 2,
        beltCordRigidityPerWidthNPerMm: 5000
      },
      guideLoads: guideLoads(assembly, frame),
      xyStructure: {
        yGuideSpacingMm: frame.layout.yRailSpacing,
        yBlockCentersMm: 2 * xy.yBlockSpan,
        xGuideSpacingMm: xy.xRailSpacing,
        saddleDepthMm: xy.saddleDepth
      },
      zHead: {
        rootExtensionMm: zLayout.headRootExtension,
        carriageHeightMm: zLayout.carriageHeight,
        carriageThicknessMm: zLayout.carriageThickness,
        guideBlockVerticalCentersMm: 2 * zLayout.blockSpan,
        rearFlangeWidthMm: zLayout.carriageWidth,
        noseWidthMm: 120,
        headFasteners: "4 x M6 x 16; nominal blind taps",
        releaseMechanism: {
          cylinderEnvelopeMm: [MillDrawbarLayout.WIDTH, MillDrawbarLayout.WIDTH, MillDrawbarLayout.HEIGHT],
          boreMm: MillDrawbarLayout.BORE,
          studyStrokeMm: MillDrawbarLayout.STUDY_STROKE,
          pressureBar: MillDrawbarLayout.PRESSURE_BAR,
          theoreticalPushForceN: MillDrawbarLayout.theoreticalPushForce(MillDrawbarLayout.PRESSURE_BAR),
          forceAllowance: MillDrawbarLayout.FORCE_ALLOWANCE,
          referenceReleaseForceN: MillDrawbarLayout.REFERENCE_RELEASE_FORCE,
          drawbarInspectionStrokeMm: 4.5,
          rodInspectionStrokeMm: 6.5,
          status: "modeled packaging study; all axial and release interfaces assumed"
        }
      },
      atc: {
        status: "BT30 packaging study; supplier interfaces unqualified",
        reference: "DAIYA BT30SP exterior diameters only",
        housingDiameterMm: 90,
        flangeDiameterMm: 125,
        motor: motor.designation,
        motorPowerW: Math.fround(motor.ratedTorque * motor.ratedSpeed),
        motorRatedRpm: Math.fround(motor.ratedSpeed * 60 / (2 * Math.PI)),
        beltLengthMm: belt.toothLength(),
        motorOffsetXmm: 0,
        motorCentresMm: drive.centres(),
        motorAdjustmentMm: MillSpindleMotorLayout.ADJUSTMENT,
        source: "https://daiya.co.jp/en/product/spindle/atc/",
        compatibility: "axial cartridge, motor, gripper and cylinder interfaces are explicit project assumptions",
        missing: [
          "controlled supplier drawings and gauge datum",
          "release force/stroke/pressure and spring preload",
          "reaction-path and bearing-load qualification",
          "pulley/journal fits and retention",
          "mass and bearing limits",
          "clamp/release feedback and orientation controls"
        ],
        note: "Compact cylinder provisionally compared with DAIYA unclamping force at assumed pressure and losses; supplier matching remains pending. Release joints are rigid inspection motions, not a tool-change simulation."
      },
      services: {
        status: "interface requirements; hardware and controller integration pending",
        lubrication: [
          "fixed-base manifold",
          "independent moving X/Y/Z guide and screw circuits",
          "accessible fittings and metered flow",
          "protected flexible transitions"
        ],
        protection: [
          "X/Y/Z way covers with compressed/extended envelopes",
          "separate dry drive bays and wet chip area",
          "removable chip tray and coolant drain",
          "lifting and anchoring access"
        ],
        controls: [
          "independent home/limit feedback",
          "physical stops and verified stopping distance",
          "Z brake release/engagement feedback",
          "guard and emergency-stop integration"
        ],
        atcReleasePermissives: [
          "verified zero spindle speed",
          "orientation confirmed if required by chosen interface",
          "exchange pose confirmed",
          "tool supported",
          "air supply confirmed",
          "coherent clamp sensors"
        ],
        spindleRunPermissives: [
          "tool clamped confirmed",
          "release command off",
          "release sensor off",
          "guards closed",
          "no control fault"
        ],
        failureBehavior: "inhibit rotation on contradictory feedback or lost clamp confirmation; selected mechanism must retain the tool on loss of power/air"
      },
      tableSection: {
        bareDeckIyyMm4: deckI,
        ribbedIyyMm4: ribbedI,
        ratio: ribbedI / deckI,
        scope: "idealized unperforated section; no joint, guide or casting compliance"
      },
      conceptStepParts: bounds,
      stages: [
        {
          step: 1,
          status: "concept geometry",
          result: "250/160/250 travel; motor bays within base perimeter; service and enclosure envelope pending"
        },
        {
          step: 2,
          status: "concept geometry and motion checks",
          result: "Raised Y screw with registered nut adapter and ribbed saddle boss; rear coaxial motor in lower-column bay and bored Z support plate; X 1:1 HTD5M return into saddle; preload and belt life pending"
        },
        {
          step: 3,
          status: "concept geometry",
          result: "four accessible foot pockets, bored steel seats and M16 foot envelopes; anchorage/load ratings pending"
        },
        {
          step: 4,
          status: "concept geometry and section comparison",
          result: "ribbed four-pad saddle, raised guide beds and integral table ribs; full stiffness qualification pending"
        },
        {
          step: 5,
          status: "supplier selection required",
          result: "BT30 packaging study installed in concept; supplier-compatible spindle/release hardware selection pending"
        },
        {
          step: 6,
          status: "BT30 head and reaction-frame study",
          result: "wider block span and 20 mm carriage; tapered windowed head with bolted flange; 90 mm bore, separate drawbar/release frame and bilaterally supported centered rear motor; vendor interfaces remain unqualified"
        },
        {
          step: 7,
          status: "partial nominal interfaces",
          result: "Y block wells/bolts, column clamps, Z stand and spindle mounting fasteners modeled; remaining patterns and anchor calculations pending"
        },
        {
          step: 8,
          status: "partial protection",
          result: "motor hoods modeled; lubrication, way covers, cables, coolant and control interlocks specified in README but not installed"
        },
        {
          step: 9,
          status: "reference checks and concept STEP packet",
          result: "static guide admission and continuous structural sweeps; FEA, thermal/modal and manufacturing drawings pending"
        }
      ],
      releaseBlockers: [
        "verified ATC spindle/drawbar/actuator and motor drawings",
        "release force, stroke, air pressure, sensor and reaction-path data",
        "complete fastener and insert anchorage design",
        "foot ratings, floor support and stability",
        "whole-machine stiffness, thermal and modal qualification",
        "validated lubrication/coolant/guards and controls",
        "material, mould, cure and post-cast machining process qualification"
      ]
    };
    std.fs.Files.writeText(folder + "/interfaces.csv",
      "interface,pattern,status\nBK12 and BF12 pedestal bolts,2 x M5 x 55 per housing,nominal modeled\nX motor plate anchors,4 x M6 x 25,nominal modeled\nY rear service hatch,4 x M4 x 10 into column steel anchors,nominal modeled\nZ head flange,4 x M6 x 16 with counterbores and blind carriage taps,nominal modeled\nLeveling feet,M16 stem through 18 mm steel bore,concept geometry and supplier rating pending\nY saddle blocks,16 x M4 x 16 with side-entry pockets,nominal modeled; other guide fasteners pending\nY nut adapter,4 x M6 x 25 recessed anchors and 6 x M5 x 16 flange screws,study pattern; registered boss and service passage; supplier drawing pending\nColumn clamps,4 x M12 x 35 into embedded steel pads,nominal modeled; anchorage/preload pending\nSpindle and actuator,nominal cartridge/reaction-frame/cylinder fasteners,concept only; selected supplier drawings required\n")
      .unwrap();
    std.fs.Files.writeText(folder + "/review.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println("Mill concept design review: " + folder + "/review.json");
  }
}
