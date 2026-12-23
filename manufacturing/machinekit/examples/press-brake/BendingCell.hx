import cadkit.sheetmetal.SheetDefinitionCodec;
import machinekit.milling.MillPanel;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifactBend.SceneArtifactPressBending;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** Press, mounted robot, stock supports and perimeter at an explicit reach-study placement. */
class BendingCell extends BendingControllers {
  public static inline final SHEET_ERROR_MM:Float = 0.05;
  final regripStand:Null<SceneArtifactPlace>;
  final outfeedStand:Null<SceneArtifactPlace>;
  public final stockSeat:SceneArtifactPlace;
  public final centringSeat:SceneArtifactPlace;
  public final regripSeat:SceneArtifactPlace;
  public final outfeedSeat:SceneArtifactPlace;
  public final bendToolFrame:SceneArtifactPlace;
  public final pressFrame:SceneArtifactPlace;
  public final pressCarrier:String;
  public final baseFromPress:Transform3;
  public final cellFromPress:Transform3;
  public final sourceFaceAUp:Bool;

  public function new(part:BendingPartPlan, cls:CobotClass, riser:Float, standOff:Float, sourceFaceAUp:Bool = false) {
    super(part, cls, riser, standOff);
    this.sourceFaceAUp = sourceFaceAUp;
    var datums = press.pressGeometryDatums();
    var originalBed = press.solvedPoses().get(datums.bed);
    if (originalBed == null) throw "Bending cell lost its press or arm placement";
    pressCarrier = "press/" + datums.bed;
    pressFrame = {occurrence: pressCarrier, connector: "bendingOrigin"};
    cellFromPress = Transform3.identity();
    baseFromPress = transform(AssemblyFrames.translation(0, -standOff, riser)).inverse().compose(cellFromPress);
    stockSeat = {occurrence: "stockTable/top", connector: "seat"};
    centringSeat = {occurrence: "centringTable/top", connector: "seat"};
    regripSeat = {occurrence: "regripTable/top", connector: "seat"};
    outfeedSeat = {occurrence: "outfeedTable/top", connector: "seat"};
    regripStand = part.part == 1 ? null : {occurrence: "regripStand/top", connector: "seat"};
    outfeedStand = part.part == 1 ? null : {occurrence: "outfeedStand/top", connector: "seat"};
    var tool = arm.tool;
    if (tool == null || tool.primaryFrame == null) throw "Bending cell needs its mounted tool contact datum";
    var contact = tool.workingFrameReference(tool.primaryFrame);
    var local = transform(tool.memberConnectorFrame(contact.instanceId, contact.connectorName))
      .compose(BendingVacuumTool.gripFromTcp().inverse());
    bendToolFrame = {occurrence: "arm/tool/" + contact.instanceId, connector: "sheetGrip"};
    var stockX = -50.0, stockY = 100.0;
    if (part.part > 1) {
      var blank = new BendingBlank(part.sheet).geometry(), bounds = blank.shape.bounds();
      var low = bounds.get_min(), high = bounds.get_max();
      if (high.get_x() - low.get_x() > 300 || high.get_y() - low.get_y() > 300) {
        blank.close();
        throw "Reference blank exceeds the source table";
      }
      stockX = -(low.get_x() + high.get_x()) / 2;
      stockY = (sourceFaceAUp ? -1 : 1) * (low.get_y() + high.get_y()) / 2;
      blank.close();
    }
    include("stockTable", new BendingSupportTable(300, 300, 800, stockX, stockY),
      AssemblyFrames.translation(-600, -600, 0));
    include("centringTable", new BendingSupportTable(250, 250, 800, -50, -50),
      AssemblyFrames.translation(-350, -1200, 0));
    include("regripTable", new BendingSupportTable(250, 250, 800, -50, -50),
      AssemblyFrames.translation(400, -1200, 0));
    // Trial P1 support: the narrow top leaves the downward flange beyond its edge.
    include("outfeedTable",
      new BendingSupportTable(part.part == 1 ? 50 : 250, part.part == 1 ? 120 : 250, 800, part.part == 1 ? -25 : 0,
      part.part == 1 ? 50 : 0),
      AssemblyFrames.translation(975, -550, 0));
    if (part.part != 1) {
      include("regripStand", new BendingRegripStand(), AssemblyFrames.translation(400, -900, 0));
      include("outfeedStand", new BendingRegripStand(), AssemblyFrames.translation(975, -900, 0));
    }
    addFence();
    var poses = solvedPoses();
    var installedBed = poses.get(pressCarrier);
    var base = poses.get("arm/baseFlange"), originalBase = arm.solvedPoses().get("baseFlange");
    if (installedBed == null || base == null || originalBase == null)
      throw "Bending cell lost its press or arm placement";
    var solvedCellFromPress = transform(installedBed).compose(transform(originalBed).inverse());
    var solvedCellFromArm = transform(base).compose(transform(originalBase).inverse());
    var solvedBaseFromPress = solvedCellFromArm.inverse().compose(solvedCellFromPress);
    if (solvedCellFromPress.translation().sub(cellFromPress.translation()).length() > 1e-6
      || solvedBaseFromPress.translation().sub(baseFromPress.translation()).length() > 1e-6)
      throw "Bending cell placement drifted from its declared press and arm frames";
    addMemberConnector(pressCarrier, pressFrame.connector, AssemblyFrames.inverse(originalBed));
    var t = local.translation(), r = local.rotation();
    addMemberConnector(bendToolFrame.occurrence, bendToolFrame.connector, {
      x: t.x * 1000,
      y: t.y * 1000,
      z: t.z * 1000,
      qx: r.x,
      qy: r.y,
      qz: r.z,
      qw: r.w
    });
  }

  /** Source stock is placed from its support connector, retaining its authored graph origin. */
  public function addStock(grip:machinekit.pressbrake.planning.SheetGrip):Void {
    var model = new cadkit.modeling.AssemblyModel("mm");
    addTo(model, "");
    var state = new cadkit.modeling.AssemblyState(model.definition("bending-cell"));
    var seat = state.worldConnector(stockSeat.occurrence, stockSeat.connector);
    var face = sourceFaceAUp ? Quat.identity() : Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI);
    var rotation = new Quat(seat.qx, seat.qy, seat.qz, seat.qw).multiply(face);
    // Face A is the wall datum; its material extends one thickness toward face B.
    addComponent("blank", new BendingBlank(part.sheet), {
      x: seat.x,
      y: seat.y,
      z: seat.z + (sourceFaceAUp ? part.sheet.thickness() : 0),
      qx: rotation.x,
      qy: rotation.y,
      qz: rotation.z,
      qw: rotation.w
    });
    var plane = part.sheet.evaluate(part.sheet.flat()).wall(grip.wall).compose(grip.localFrame(part.sheet)).plane;
    var x = plane.xDirection, y = plane.yDirection, z = plane.normal, p = plane.origin;
    var contact = Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]))
      .compose(BendingVacuumTool.gripFromTcp());
    var ct = contact.translation(), cr = contact.rotation();
    addMemberConnector("blank", "grasp", {
      x: ct.x * 1000,
      y: ct.y * 1000,
      z: ct.z * 1000,
      qx: cr.x,
      qy: cr.y,
      qz: cr.z,
      qw: cr.w
    });
  }

  /** Both the visual blank and the physical stock derive from the same current sheet graph. */
  override public function scene(program:machinekit.pressbrake.planning.BendProgram):SceneArtifactData {
    var result = super.scene(program);
    var motion = result.machineMotion;
    if (motion == null) throw "Bending cell lost its rebuilt press controller binding";
    var pressBinding = motion.pressBrake;
    if (pressBinding == null) throw "Bending cell lost its rebuilt press controller binding";
    var updatedPress:materia.project.SceneArtifact.SceneArtifactPressBrake = {
      controllerId: pressBinding.controllerId,
      ramJoint: pressBinding.ramJoint,
      depthAxis: pressBinding.depthAxis,
      gaugeX: pressBinding.gaugeX,
      gaugeR: pressBinding.gaugeR,
      topSwitch: pressBinding.topSwitch,
      fingerSwitches: pressBinding.fingerSwitches,
      steps: pressBinding.steps,
      positionToleranceMm: pressBinding.positionToleranceMm,
      requestTimeoutSeconds: pressBinding.requestTimeoutSeconds,
      releaseTravelMm: pressBinding.releaseTravelMm,
      releaseClosingForceN: pressBinding.releaseClosingForceN,
      bending: bendingRecord(),
      gaugeClearanceRmm: pressBinding.gaugeClearanceRmm,
      extraction: pressBinding.extraction
    };
    var updatedMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: motion.belts,
      program: motion.program,
      virtualDevice: motion.virtualDevice,
      contacts: motion.contacts,
      digitalProgram: motion.digitalProgram,
      pressBrake: updatedPress,
      hobbing: motion.hobbing,
      enclosureGuard: motion.enclosureGuard,
      cableChains: motion.cableChains,
      printedPatterns: motion.printedPatterns
    };
    return {
      sheets: [{
        occurrence: "blank",
        graph: SheetDefinitionCodec.describe(part.sheet),
        initialAngles: [],
        maximumErrorMm: SHEET_ERROR_MM
      }],
      lengthUnit: result.lengthUnit,
      metresPerUnit: result.metresPerUnit,
      parts: result.parts,
      assemblyDefinition: result.assemblyDefinition,
      assemblyState: result.assemblyState,
      presentation: result.presentation,
      recipeDocument: result.recipeDocument,
      recipeDiagnostics: result.recipeDiagnostics,
      machining: result.machining,
      mobileBase: result.mobileBase,
      missions: result.missions,
      robotTools: result.robotTools,
      robotSensors: result.robotSensors,
      machineMotion: updatedMotion,
      controllers: result.controllers,
      signals: result.signals,
      project: {dynamicParts: ["blank"], motions: []},
      printing: result.printing,
      wireCutting: result.wireCutting
    };
  }

  /** Installed contact data is rebuilt once for the press, rather than copied into robot bend steps. */
  public function bendingRecord():SceneArtifactPressBending {
    var geometry = machinekit.pressbrake.planning.PressGeometry.of(press);
    return {
      frame: pressFrame,
      carrier: pressCarrier,
      stations: [for (station in geometry.stations()) {
        id: station.id,
        dieTopHeightMm: station.dieTopHeight,
        punchLineYmm: station.punchLineY,
        openTipHeightMm: station.openTipHeight,
        tooling: geometry.installedStation(station.id).processTooling().record()
      }]
    };
  }

  public function regripSupports():Array<SceneArtifactPlace> {
    var result = [regripSeat], stand = regripStand;
    if (stand != null) result.push(stand);
    return result;
  }

  public function outfeedSupports():Array<SceneArtifactPlace> {
    var result = [outfeedSeat], stand = outfeedStand;
    if (stand != null) result.push(stand);
    return result;
  }

  function addFence():Void {
    // Explicit cell-layout assumptions, not certified guarding dimensions.
    for (side in [-1, 1]) addComponent('fence-side-$side', new MillPanel(20, 3500, 1800),
      AssemblyFrames.translation(side * 1900, -350, 0));
    addComponent("fence-rear", new MillPanel(3780, 20, 1800), AssemblyFrames.translation(0, 1410, 0));
    addComponent("fence-front", new MillPanel(3780, 20, 1800), AssemblyFrames.translation(0, -2110, 0));
  }

  static function transform(frame:AssemblyFrame):Transform3 return Transform3.from(new Vec3(frame.x * 0.001,
    frame.y * 0.001, frame.z * 0.001), new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
