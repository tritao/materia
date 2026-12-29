import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.spatial.Quat;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Check the logical suction group and the complete physical tool, including its service hardware. */
class BendingVacuumToolChecks {
  public static function run():Void {
    final part = materia.cad.sheetmetal.SheetBuilder(materia.cad.sheetmetal.SheetDemoParts.materialA());
    final sheet = part.sheet;
    final wall = part.wall(materia.cad.sheetmetal.WallOutline.rectangle(28, 70));
    final center = Vec2(14, 35);
    final grip = materia.machine.pressbrake.planning.SheetGrip(wall.id, center, true);
    final halfTurn = materia.machine.pressbrake.planning.SheetGrip(wall.id, center, true, Math.PI);
    final quarterTurn = materia.machine.pressbrake.planning.SheetGrip(wall.id, center, true, Math.PI / 2);
    for (invalidRotation in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY]) {
      var refused = false;
      try {
        materia.machine.pressbrake.planning.SheetGrip(wall.id, center, true, invalidRotation);
      } catch (failure:materia.cad.sheetmetal.SheetDiagnosis) {
        if (failure.code != "press.grip-rotation") throw failure;
        refused = true;
      }
      if (!refused) throw "An invalid grip rotation must name the failed rotation";
    }
    final patch = materia.machine.pressbrake.planning.GripperBox(20, 60, 22);
    if (!patch.supported(sheet, grip) || !patch.supported(sheet, halfTurn) || patch.supported(sheet, quarterTurn))
      throw "Grip rotation must rotate the supported footprint without losing a valid half-turn";
    if (materia.machine.pressbrake.planning.BendTimeModel.sameGrip(grip, halfTurn))
      throw "Changing the mounted tool's orientation needs a distinct grip attachment";
    final rotatedWall = part.wall(materia.cad.sheetmetal.WallOutline.rectangle(70, 28));
    final generator = materia.machine.pressbrake
      .planning.GeometricGripCheck(materia.machine.pressbrake.planning.PressGeometry.of(PressBrake()), patch,
      materia.machine.pressbrake.planning.CoalPrismQuery());
    final rotated = generator.candidates(sheet, [Math.PI / 2]);
    if (rotated.length == 0) throw "A quarter-turn must admit a patch on the wider wall";
    for (candidate in rotated) {
      if (candidate.wall != rotatedWall.id || !patch.supported(sheet, candidate))
        throw "Rotated grip candidates must use their rotated bounds and supported material";
    }
    final tool = BendingVacuumTool().build(materia.machine.robotics.RobotFlange(50));
    final warnings = tool.validate();
    if (warnings.length != 0) throw "Bending vacuum tool does not validate: " + warnings.join("; ");
    final controls = materia.machine.robot.EndEffectorControls.derive(tool, "arm/tool");
    if (controls.suctions.length != 4 || controls.vacuumChannel() != "arm/tool/valve.enable")
      throw "Bending tool must derive its four cup contacts and shared vacuum channel";
    final records = materia.machine.robot.RobotScene.robotTools(tool, "arm/tool", null,
      BendingVacuumTool.idealSimulation(tool));
    if (records.length != 1 || records[0].channel != controls.vacuumChannel()
      || records[0].contact.occurrence != "arm/tool/bar" || records[0].contact.connector != "contact") {
      throw "The four-cup vacuum tool must export one valve-controlled central working frame";
    }
    final assembly = materia.machine.assembly.MachineAssembly();
    assembly.group("Test");
    assembly.include("arm",
      materia.machine.robotics.CobotArm(materia.machine.robotics.CobotClass.Reach1300, BendingVacuumTool()));
    assembly.addComponent("air", materia.machine.fluid.pneumatic.AirSupply(),
      materia.assembly.AssemblyFrames.translation(2000, 0, 0));
    assembly.connectPorts("arm-air", "air", "air", "arm", "compressedAir");
    assembly.exposePort("vacuumControl", "arm/tool/valve", "control");
    var scene = materia.machine.assembly.AssemblyPreview.scene(assembly, "bending-tool-check");
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: records,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    final restored = materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(scene));
    if (restored.robotTools == null || restored.robotTools.length != 1)
      throw "The saved scene must retain the single multi-cup working contact";
    final unnamed = materia.machine.robotics.EndEffector();
    unnamed.include("unit", tool);
    unnamed.exposePort("compressedAir", "unit/ejector", "air");
    unnamed.exposePort("vacuumControl", "unit/valve", "control");
    var rejected = false;
    try {
      materia.machine.robot.RobotScene.robotTools(unnamed, "arm/tool");
    } catch (error:Exception) {
      if ('$error' != "A multi-cup suction tool needs an explicit primary working frame") throw error;
      rejected = true;
    }
    if (!rejected) throw "A multi-cup tool must not choose an arbitrary cup as its contact frame";
    final solved = tool.solvedPoses();
    final contact = tool.mountTFrame("contact").raw();
    for (cup in controls.suctions) {
      final pose = solved.get(cup.member);
      if (pose == null) throw "Bending tool lost a cup placement";
      final local = materia.assembly.AssemblyFrames.compose(pose, tool.memberConnectorFrame(cup.member, cup.connector));
      final mount = tool.solve().mountWorld;
      final frame = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(mount), local);
      final relative = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(contact), frame);
      if (Math.abs(relative.y) > 1e-9) throw "Four cup contacts must share the central TCP contact plane";
    }
    final pieces:Array<Shape> = [];
    final names:Array<String> = [];
    {
      defer {
        for (piece in pieces) piece.close();
      }
      for (member in tool.components()) {
        if (!member.component.hasGeometry()) continue;
        final pose = solved.get(member.id);
        if (pose == null) throw 'Bending tool lost component ${member.id}';
        final memberPart = member.component.geometry();
        defer memberPart.close();
        pieces.push(location(pose).apply(memberPart.shape));
        names.push(member.id);
      }
      for (a in 0...pieces.length) {
        for (b in a + 1...pieces.length) {
          final intersection = pieces[a].common(pieces[b]);
          final volume = intersection.volume();
          intersection.close();
          if (volume > 1e-5) throw 'Bending tool components ${names[a]}/${names[b]} overlap by $volume mm3';
        }
      }
    }
    println('Bending vacuum tool: four physical cups, one controlled suction group, no component volume overlap');
  }

  static function location(frame:AssemblyFrame):Location {
    final rotation = Quat(frame.qx, frame.qy, frame.qz, frame.qw);
    final x = rotation.rotate(Vec3(1, 0, 0));
    final z = rotation.rotate(Vec3(0, 0, 1));
    return Location(Plane(Vector(frame.x, frame.y, frame.z), Vector(x.x, x.y, x.z),
      Vector(z.x, z.y, z.z)));
  }
}
