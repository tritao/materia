import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.design.DesignRequirement;
import materia.machine.milling.MillFrameLayout;
import materia.machine.milling.MillGuidedXYStage;
import materia.machine.milling.MillXYStage;
import materia.machine.milling.MillXYStageIntegrity;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillZAxis;
import materia.machine.milling.MillZAxisIntegrity;
import materia.machine.milling.MillZAxisLayout;
import materia.machine.motion.LinearRail;

/** Mechanical XYZ assembly on the casting.
 * The legacy BenchMill keeps its independent, working motion/control model.
 */
class MillFramePreview {
  public static function layout(reference:BenchMill, ?yTravel:materia.machine.milling.MillYTravel):MillFrameLayout {
    final state:Map<String, AssemblyFrame> = reference.solvedPoses();
    final z = state.get("railZLeft");
    final column = state.get("column");
    if (z == null || column == null) throw "Missing reference pose for railZLeft or column";
    final zRail = cast(reference.components().filter(row -> row.id == "railZLeft")[0].component, LinearRail);
    final rise = stageRise(reference);
    if (yTravel == null) yTravel = materia.machine.milling.MillYTravel();
    final guide = materia.machine.motion.LinearRailBlock.metric(BenchMill.RAIL);
    final spindle = state.get("spindle");
    if (spindle == null) throw "Missing reference pose for spindle";
    final centreY = spindle.y;
    if (centreY + yTravel.halfTravel + yTravel.tableDepth / 2 + yTravel.clearance
      > column.y - reference.column.depth / 2 - guide.spec
      .railHeight) {
      throw "Y travel/table depth exceeds spindle reach: increase column-to-spindle clearance before increasing Y stroke";
    }
    final railStart = yTravel.railStart(centreY, guide);
    final railEnd = yTravel.railEnd(centreY, guide);
    return MillFrameLayout({
      yRailSpacing: 220,
      yRailStart: railStart,
      yRailLength: railEnd - railStart,
      columnFront: column.y - reference.column.depth / 2,
      columnHeight: reference.column.height + rise + 40 + spindleStackRise(reference),
      zRailSpacing: Math.max(180, reference.column.railSpacing),
      zRailStart: z.z - reference.base.height + 100,
      zRailLength: zRail.length + rise - 60 + spindleStackRise(reference)
    },
      {
        baseWidth: 520,
        columnFootWidth: 440,
        columnJointGapMm: MillCastingDetails.COLUMN_JOINT_GAP_MM,
        frontExtension: yTravel.frontExtension,
        footPockets: true,
        yTravel: yTravel
      });
  }

  public static function spindleStackRise(reference:BenchMill):Float {
    final poses:Map<String, AssemblyFrame> = reference.solvedPoses();
    final head = poses.get("head");
    final tool = poses.get("tool");
    if (head == null || tool == null) throw "Missing reference pose for head or tool";
    return materia.machine.milling.Bt30Cartridge.SEAT + 35 + reference.tool.stickout - (head.z - tool.z);
  }

  public static function stageRise(reference:BenchMill):Float return MillXYStageLayout.stackHeight(BenchMill.RAIL)
    - (reference.tableTop - reference.base.height);

  public static function zLayout(reference:BenchMill,
      layout:MillFrameLayout,
      guideBlock:Null<materia.machine.motion.LinearRailBlock> = null):MillZAxisLayout {
    final poses:Map<String, AssemblyFrame> = reference.solvedPoses();
    final head = poses.get("head");
    final spindle = poses.get("spindle");
    if (head == null || spindle == null) throw "Missing reference pose for head or spindle";
    return MillZAxisLayout(layout,
      head.z + layout.railPlane - reference.base.height + stageRise(reference) + spindleStackRise(reference),
      reference.head.height,
      spindle.y,
      reference.specs[2].lower,
      {
        profile: BenchMill.RAIL,
        guideBlock: guideBlock,
        crossDriveZ: layout.railPlane + materia.machine.motion.LinearRailBlock.metric(BenchMill.RAIL).spec.blockHeight
      });
  }

  /** Both the axis-only study and full concept use this same mechanical assembly. */
  public static function structure(frame:BenchMillFrame):MachineAssembly {
    if (frame.zAxis == null) throw "Z study needs a frame with drive interfaces";
    final axis = MillZAxis(frame.zAxis);
    final result = MachineAssembly();
    result.group("Bed and column");
    result.include("frame", frame);
    result.group("Z axis");
    result.include("zAxis", axis);
    final framePoses:Map<String, AssemblyFrame> = frame.solvedPoses();
    final plate = axis.zeroPose("fixedMount");
    final railPose = framePoses.get("column/railZLeft");
    if (railPose == null) throw "Missing pose for column/railZLeft";
    result.addMemberConnector("frame/column/railZLeft",
      "axisSeat",
      F.compose(F.inverse(railPose), plate));
    result.addMemberConnector("zAxis/fixedMount", "frameSeat", F.identity());
    result.addMate("z-on-column", "fixed", "frame/column/railZLeft", "axisSeat", "zAxis/fixedMount", "frameSeat");
    final railGroup = result.functionalGroups().get("zAxis/railLeft");
    if (railGroup == null) throw "Missing functional group for zAxis/railLeft";
    result.group(railGroup);
    materia.machine.milling.MillRailFasteners.install(result,
      frame.column,
      "frame/column",
      frame.casting.anchorRule.screwLengthsMm);
    return result;
  }

  /** `spindle` defaults to the one the Z layout was sized for. */
  public static function concept(reference:BenchMill,
      frame:BenchMillFrame,
      ?spindle:materia.machine.milling.MillSpindlePackage):MachineAssembly {
    if (frame.xyAxis == null) throw "Full mill concept needs XY steel drive seats";
    return assemble(reference, frame, MillXYStage(frame.xyAxis), spindle);
  }

  /** Both sizes use the same frame/Z/spindle and guided cross-slide assembly path. */
  public static function assemble(reference:BenchMill,
      frame:BenchMillFrame,
      xy:MillGuidedXYStage,
      ?spindle:materia.machine.milling.MillSpindlePackage):MachineAssembly {
    final zAxis = frame.zAxis;
    if (zAxis == null) throw "Full mill concept needs a Z axis layout";
    final result = structure(frame);
    attachSpindle(reference, result, zAxis, spindle);
    final driven = xy as? MillXYStage;
    result.group("XY stage");
    result.include("xyStage", driven == null ? xy : MillFrameCovers.stage(driven));
    final poses:Map<String, AssemblyFrame> = frame.solvedPoses();
    final basePose = poses.get("base/casting");
    if (basePose == null) throw "Missing pose for base/casting";
    result.addMemberConnector("frame/base/casting",
      "stageSeat",
      F.compose(F.inverse(basePose), xy.zeroPose("railYLeft")));
    result.addMemberConnector("xyStage/railYLeft", "frameSeat", F.identity());
    result.addMate("xy-on-base", "fixed", "frame/base/casting", "stageSeat", "xyStage/railYLeft", "frameSeat");
    // The frame's rail bolts belong to the same function as the stage's fixed rails.
    final railYGroup = result.functionalGroups().get("xyStage/railYLeft");
    if (railYGroup == null) throw "Missing functional group for xyStage/railYLeft";
    result.group(railYGroup);
    materia.machine.milling.MillRailFasteners.install(result,
      frame.base,
      "frame/base",
      frame.casting.anchorRule.screwLengthsMm);
    if (driven != null) MillFrameCovers.finish(result);
    return result;
  }

  /**
   * The spindle's service removals, swept with the whole mill by `AssemblyIntegrity.service`:
   * `motorWithdrawal`: belt, pulley, guard, and the motor's screws and nuts off, then the motor and its shaft up off the head;
   * `cartridgeWithdrawal`: the tool, belt, motor and its carrier, the draw-bar cylinder and its frame off, then the cartridge with its rotor,
   * draw-bar and belt pulley down out of the head until the pulley is below the head's underside (at the upper Z stop the table is 266 mm below).
   */
  static function declareSpindleServices(parts:MachineAssembly):Void {
    final ids = [for (m in parts.components()) m.id];
    function named(prefix:String):Array<String> return [for (id in ids) if (id.startsWith(prefix)) id];
    // The motor's shaft and body length; a spindle drive that is not a servo motor (a study part) is taken out the same 220 mm.
    final motor = parts.components().filter(m -> m.id == "motor")[0].component as? materia.machine.motion.ServoMotor;
    final lift = motor == null ? 220.0 : motor.rating.shaftLength + motor.rating.bodyLength;
    final drive = ["belt", "beltGuard",
      "motorPulley"].concat(named("guardBolt")).concat(named("motorBolt")).concat(named("motorNut"));
    parts.addDesignRequirement(ServiceRemoval("motorWithdrawal", ["motor", "motorShaft"],
      [{direction: [0.0, 0.0, 1.0], distance: lift}], drive, []));
    // The pulley plane is 252.5 mm above the gauge line (`MillSpindleHead`), the head's underside `Bt30Cartridge.SEAT` above it.
    parts.addDesignRequirement(ServiceRemoval("cartridgeWithdrawal",
      ["spindle", "rotor", "springs", "pullStud", "holder", "drawbar", "gripper", "spindlePulley"],
      [{direction: [0.0, 0.0, -1.0], distance: 252.5 + 15 + 3 - materia.machine.milling.Bt30Cartridge.SEAT}],
      [
        "tool",
        "belt",
        "motorCarrier",
        "motor",
        "motorShaft",
        "motorPulley",
        "beltGuard",
        "reactionFrame",
        "cylinder",
        "pistonRod",
        "piston"
      ]
      .concat(named("motorNut")).concat(named("motorBolt")).concat(named("guardBolt")).concat(named("carrierBolt")),
      []));
  }

  /** Complete shared spindle payload for both machine configurations. */
  public static function attachSpindle(reference:BenchMill,
      result:MachineAssembly,
      spindleLayout:MillZAxisLayout,
      ?selected:materia.machine.milling.MillSpindlePackage):Void {
    final spindle:materia.machine.milling.MillSpindlePackage = selected ?? spindleLayout.spindle;
    final spindleParts = spindle.assembly(spindleLayout);
    final spindleOrigin = F.translation(0, spindleLayout.spindleY, spindleLayout.headBottom - spindle.seat());
    final tool = materia.machine.milling.FlatEndMill(materia.machine.component.ComponentValues().setNumber("diameter",
      reference.tool.diameter).setNumber("fluteLength",
      reference.tool.fluteLength).setNumber("stickout",
      reference.tool.stickout));
    spindleParts.addComponent("tool",
      tool,
      F.translation(0, spindleLayout.spindleY, spindleOrigin.z - 35 - reference.tool.stickout));
    spindleParts.addMemberConnector("holder", "toolSeat", F.translation(0, 0, -35 - reference.tool.stickout));
    spindleParts.addMemberConnector("tool", "seat", F.identity());
    spindleParts.addMate("tool-in-holder", "fixed", "holder", "toolSeat", "tool", "seat");
    declareSpindleServices(spindleParts);
    result.group("Spindle");
    result.include("spindle", spindleParts);
    final axis = MillZAxis(spindleLayout);
    result.addMemberConnector("zAxis/head",
      "spindlePayload",
      F.compose(F.inverse(axis.zeroPose("head")), spindleOrigin));
    result.addMemberConnector("spindle/spindle", "headSeat", F.identity());
    result.addMate("spindle-on-head", "fixed", "zAxis/head", "spindlePayload", "spindle/spindle", "headSeat");
  }

  static function writeServiceStudy(assembly:MachineAssembly, layout:MillZAxisLayout, directory:String):Void {

    materia.machine.milling.MillSpindleIntegrity.checkPayload(assembly, layout).throwIfErrors();
    final poses:Map<String, AssemblyFrame> = assembly.solvedPoses();
    final cache = materia.machine.assembly.PosedParts();
    final parts:Array<materia.project.SceneArtifact.SceneArtifactPart> = [];
    {
      defer cache.close();
      for (member in assembly.components()) {
        if (member.id == "zAxis/head"
          || member.id == "zAxis/carriage" || member.id == "frame/column/casting"
          || member.id.startsWith("spindle/")) {
          final memberPose = poses.get(member.id);
          if (memberPose == null) throw 'Missing pose for ${member.id}';
          parts.push(AssemblyPreview.part(member.id,
            member.component.description,
            cache.posed(member.component, memberPose),
            member.component.materialId));
        }
      }
    }
    // This static inspection scene carries no physics. CAD clearance is checked above and by the axis audits.
    final model = materia.cad.modeling.AssemblyModel("mm");
    for (part in parts) model.add(part.id);
    final baseDefinition = model.definition("spindle-service-review");
    final definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: baseDefinition.schemaVersion,
      id: baseDefinition.id,
      lengthUnit: baseDefinition.lengthUnit,
      definitions: [for (component in baseDefinition.definitions) {
        id: component.id,
        connectors: component.connectors,
        robotFlangeConnector: component.robotFlangeConnector,
        collisionHulls: []
      }],
      occurrences: baseDefinition.occurrences,
      joints: baseDefinition.joints,
      couplings: baseDefinition.couplings,
      assemblies: baseDefinition.assemblies,
      exposedConnectors: baseDefinition.exposedConnectors,
      mates: baseDefinition.mates,
      actuators: baseDefinition.actuators,
      encoders: baseDefinition.encoders,
      elasticNetworks: baseDefinition.elasticNetworks,
      sensors: baseDefinition.sensors,
      switches: baseDefinition.switches
    };
    std.fs.Files.write(directory + "/mill-spindle-service-study.mtrg",
      materia.project.SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: parts,
        assemblyDefinition: definition,
        assemblyState: model.initialState("spindle-service-review").record()
      })).unwrap();
  }

  /** Same concept report schema for previews and same-build FEM reference packets. */
  public static function writeReport(assembly:MachineAssembly,
      frame:BenchMillFrame,
      directory:String,
      clearancesVerified:Bool,
      ?extraPose:{x:Float, y:Float, z:Float}):Void {
    final l = frame.layout;
    final z = frame.zAxis;
    final xy = frame.xyAxis;
    if (z == null || xy == null) throw "Concept report requires XY and Z axis layouts";
    final report = {
      status: "mechanical XYZ concept; not qualified for manufacture",
      units: "mm",
      analysisReference: MillFemReference.capture(assembly, frame, extraPose),
      travel: [
        {axis: "x", travel: 2 * xy.xHalfTravel},
        {axis: "y", travel: 2 * xy.yHalfTravel},
        {axis: "z", travel: -z.lower}
      ],
      base: {width: l.baseWidth, depth: l.baseDepth, height: l.baseHeight, railPlane: l.railPlane},
      column: {
        width: l.columnWidth,
        depth: l.columnDepth,
        height: l.columnHeight,
        railFaceY: l.columnFront,
        footProfile: "stepped",
        footHeightMm: MillFrameLayout.COLUMN_FOOT_HEIGHT,
        clampAccess: "vertical side face"
      },
      xyFullStrokeStructuralClearance: clearancesVerified
        ? "passed conservative Cartesian-product CAD swept-volume audit" : "not rerun by the physical-reference writer",
      zFullStrokeStructuralClearance: clearancesVerified
        ? "passed conservative CAD swept-volume audit" : "not rerun by the physical-reference writer",
      xy: {
        tableTop: xy.tableTop,
        saddleHeight: MillXYStageLayout.SADDLE_HEIGHT,
        tableRibDepth: MillXYStageLayout.RISER_HEIGHT,
        xOvertravel: xy.xOvertravel,
        yOvertravel: xy.yOvertravel,
        yScrewZ: xy.yScrewZ,
        yMotorFace: xy.yMotorFace,
        yBayRoof: l.roof,
        yBayLocation: "lower column",
        yServiceRear: xy.yServiceRear
      },
      z: {screwX: 0, screwY: z.screwY, guideSpacing: l.zRailSpacing, lower: z.lower, upper: 0},
      castingMassKg: {base: frame.base.castingByWeight().kg, column: frame.column.castingByWeight().kg},
      pending: [
        "BT30 study axial interfaces, release force/stroke and supplier selection",
        "guide/block drilling, vendor mounting patterns and installed fasteners",
        "insert anchorage and strength analysis",
        "electrical brake and motor controls",
        "chip drainage and enclosure",
        "lifting and mold design",
        "material qualification and static/modal analysis"
      ]
    };
    std.fs.Files.writeText(directory + "/mill-frame-concept.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
  }

  public static function main():Void {
    final reference = BenchMill(false, false);
    final l = layout(reference);
    final z = zLayout(reference,
      l);
    final xy = MillXYStageLayout(l, z.spindleY, BenchMill.RAIL);
    final frame = BenchMillFrame.create(l,
      z,
      xy);
    MillZAxisIntegrity.check(MillZAxis(z), frame).throwIfErrors();
    MillXYStageIntegrity.check(MillXYStage(xy), frame).throwIfErrors();
    final root = std.fs.Files.workingDirectory().toString();
    final directory = std.fs.Files.metadata(root + "/manufacturing/machine").isOk()
      ? root + "/manufacturing/machine/tests/bench-mill/build" : root + "/build";
    if (!std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    for (entry in [
      {name: "mill-frame", assembly: cast(frame, MachineAssembly)},
      {name: "mill-z-axis", assembly: structure(frame)},
      {name: "mill-xy-stage", assembly: cast(MillXYStage(xy), MachineAssembly)},
      {name: "mill-frame-concept", assembly: concept(reference, frame)}
    ]) {
      final path = directory + "/" + entry.name + ".mtrg";
      std.fs.Files.write(path,
        materia.project.SceneArtifact.encode(AssemblyPreview.scene(entry.assembly, entry.name))).unwrap();
      println('Mill frame preview: $path');
    }
    writeServiceStudy(concept(reference, frame), z, directory);

    MillDesignStudy.write(concept(reference, frame), frame, directory);
    writeReport(concept(reference, frame), frame, directory, true);
    println('Mill frame concept report: $directory/mill-frame-concept.json');
  }
}
