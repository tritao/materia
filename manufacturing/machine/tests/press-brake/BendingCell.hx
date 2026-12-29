import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.ir.SceneArtifactBend.SceneArtifactPressBending;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.milling.MillPanel;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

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

  public function new(part:BendingPartPlan, cls:CobotClass, riser:Float, standOff:Float,
      public final sourceFaceAUp:Bool = false) {
    super(part, cls, riser, standOff);
    final datums = press.pressGeometryDatums();
    final originalBed = press.solvedPoses().get(datums.bed);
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
    final tool = arm.tool;
    if (tool == null || tool.primaryFrame == null) throw "Bending cell needs its mounted tool contact datum";
    final contact = tool.workingFrameReference(tool.primaryFrame);
    final local = transform(tool.memberConnectorFrame(contact.instanceId, contact.connectorName))
      .compose(BendingVacuumTool.gripFromTcp().inverse());
    bendToolFrame = {occurrence: "arm/tool/" + contact.instanceId, connector: "sheetGrip"};
    var stockX = -50.0;
    var stockY = 100.0;
    if (part.part > 1) {
      final blank = BendingBlank(part.sheet).geometry();
      final bounds = blank.shape.bounds();
      final low = bounds.get_min();
      final high = bounds.get_max();
      if (high.get_x() - low.get_x() > 300 || high.get_y() - low.get_y() > 300) {
        blank.close();
        throw "Reference blank exceeds the source table";
      }
      stockX = -(low.get_x() + high.get_x()) / 2;
      stockY = (sourceFaceAUp ? -1 : 1) * (low.get_y() + high.get_y()) / 2;
      blank.close();
    }
    include("stockTable", BendingSupportTable(300, 300, 800, stockX, stockY),
      AssemblyFrames.translation(-600, -600, 0));
    include("centringTable", BendingSupportTable(250, 250, 800, -50, -50),
      AssemblyFrames.translation(-350, -1200, 0));
    include("regripTable", BendingSupportTable(250, 250, 800, -50, -50),
      AssemblyFrames.translation(400, -1200, 0));
    // Trial P1 support: the narrow top leaves the downward flange beyond its edge.
    include("outfeedTable",
      BendingSupportTable(part.part == 1 ? 50 : 250, part.part == 1 ? 120 : 250, 800, part.part == 1 ? -25 : 0,
      part.part == 1 ? 50 : 0),
      AssemblyFrames.translation(975, -550, 0));
    if (part.part != 1) {
      include("regripStand", BendingRegripStand(), AssemblyFrames.translation(400, -900, 0));
      include("outfeedStand", BendingRegripStand(), AssemblyFrames.translation(975, -900, 0));
    }
    addFence();
    final poses = solvedPoses();
    final installedBed = poses.get(pressCarrier);
    final base = poses.get("arm/baseFlange");
    final originalBase = arm.solvedPoses().get("baseFlange");
    if (installedBed == null || base == null || originalBase == null)
      throw "Bending cell lost its press or arm placement";
    final solvedCellFromPress = transform(installedBed).compose(transform(originalBed).inverse());
    final solvedCellFromArm = transform(base).compose(transform(originalBase).inverse());
    final solvedBaseFromPress = solvedCellFromArm.inverse().compose(solvedCellFromPress);
    if (solvedCellFromPress.translation().sub(cellFromPress.translation()).length() > 1e-6
      || solvedBaseFromPress.translation().sub(baseFromPress.translation()).length() > 1e-6) {
      throw "Bending cell placement drifted from its declared press and arm frames";
    }
    addMemberConnector(pressCarrier, pressFrame.connector, AssemblyFrames.inverse(originalBed));
    final t = local.translation();
    final r = local.rotation();
    addMemberConnector(bendToolFrame.occurrence, bendToolFrame.connector,
      AssemblyFrame(t.x * 1000, t.y * 1000, t.z * 1000, r.x, r.y, r.z, r.w));
  }

  /** Source stock is placed from its support connector, retaining its authored graph origin. */
  public function addStock(grip:materia.machine.pressbrake.planning.SheetGrip):Void {
    final model = materia.cad.modeling.AssemblyModel("mm");
    addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("bending-cell"));
    final seat = state.worldConnector(stockSeat.occurrence, stockSeat.connector);
    final face = sourceFaceAUp ? Quat.identity() : Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI);
    final rotation = Quat(seat.qx, seat.qy, seat.qz, seat.qw).multiply(face);
    // Face A is the wall datum; its material extends one thickness toward face B.
    addComponent("blank", BendingBlank(part.sheet), AssemblyFrame(seat.x, seat.y,
      seat.z + (sourceFaceAUp ? part.sheet.thickness() : 0), rotation.x, rotation.y, rotation.z, rotation.w));
    final plane = part.sheet.evaluate(part.sheet.flat()).wall(grip.wall).compose(grip.localFrame(part.sheet)).plane;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    final p = plane.origin;
    final contact = Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]))
      .compose(BendingVacuumTool.gripFromTcp());
    final ct = contact.translation();
    final cr = contact.rotation();
    addMemberConnector("blank", "grasp",
      AssemblyFrame(ct.x * 1000, ct.y * 1000, ct.z * 1000, cr.x, cr.y, cr.z, cr.w));
  }

  /** Both the visual blank and the physical stock derive from the same current sheet graph. */
  override public function scene(program:materia.machine.pressbrake.planning.BendProgram):SceneArtifactData {
    final result = super.scene(program);
    final motion = result.machineMotion;
    if (motion == null) throw "Bending cell lost its rebuilt press controller binding";
    final pressBinding = motion.pressBrake;
    if (pressBinding == null) throw "Bending cell lost its rebuilt press controller binding";
    final updatedPress:materia.project.SceneArtifact.SceneArtifactPressBrake = {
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
      extensions: [SheetBendingArtifact.pressExtension(bendingRecord())],
      gaugeClearanceRmm: pressBinding.gaugeClearanceRmm,
      extraction: pressBinding.extraction
    };
    final updatedMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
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
      extensions: [SheetBendingArtifact.stockExtension([{
        occurrence: "blank",
        graph: SheetDefinitionCodec.describe(part.sheet),
        initialAngles: [],
        maximumErrorMm: SHEET_ERROR_MM
      }])],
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
    final geometry = materia.machine.pressbrake.planning.PressGeometry.of(press);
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
    final result = [regripSeat];
    final stand = regripStand;
    if (stand != null) result.push(stand);
    return result;
  }

  public function outfeedSupports():Array<SceneArtifactPlace> {
    final result = [outfeedSeat];
    final stand = outfeedStand;
    if (stand != null) result.push(stand);
    return result;
  }

  function addFence():Void {
    // Explicit cell-layout assumptions, not certified guarding dimensions.
    for (side in [-1, 1]) {
      addComponent('fence-side-$side', MillPanel(20, 3500, 1800),
        AssemblyFrames.translation(side * 1900, -350, 0));
    }
    addComponent("fence-rear", MillPanel(3780, 20, 1800), AssemblyFrames.translation(0, 1410, 0));
    addComponent("fence-front", MillPanel(3780, 20, 1800), AssemblyFrames.translation(0, -2110, 0));
  }

  static function transform(frame:AssemblyFrame):Transform3 return Transform3.from(Vec3(frame.x * 0.001,
    frame.y * 0.001, frame.z * 0.001), Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
