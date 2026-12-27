import cadkit.Shape;
import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import spatialkit.Quat;
import spatialkit.Vec2;
import spatialkit.Vec3;

/** Check the logical suction group and the complete physical tool, including its service hardware. */
class BendingVacuumToolChecks {
  public static function run():Void {
    var part = new cadkit.sheetmetal.SheetBuilder(cadkit.sheetmetal.SheetDemoParts.materialA()), sheet = part.sheet;
    var wall = part.wall(cadkit.sheetmetal.WallOutline.rectangle(28, 70));
    var center = new Vec2(14, 35);
    var grip = new machinekit.pressbrake.planning.SheetGrip(wall.id, center, true);
    var halfTurn = new machinekit.pressbrake.planning.SheetGrip(wall.id, center, true, Math.PI);
    var quarterTurn = new machinekit.pressbrake.planning.SheetGrip(wall.id, center, true, Math.PI / 2);
    for (invalidRotation in [Math.NaN, Math.POSITIVE_INFINITY, Math.NEGATIVE_INFINITY]) {
      var refused = false;
      try {
        new machinekit.pressbrake.planning.SheetGrip(wall.id, center, true, invalidRotation);
      } catch (failure:materialkit.sheetmetal.SheetDiagnosis) {
        if (failure.code != "press.grip-rotation") throw failure;
        refused = true;
      }
      if (!refused) throw "An invalid grip rotation must name the failed rotation";
    }
    var patch = new machinekit.pressbrake.planning.GripperBox(20, 60, 22);
    if (!patch.supported(sheet, grip) || !patch.supported(sheet, halfTurn) || patch.supported(sheet, quarterTurn))
      throw "Grip rotation must rotate the supported footprint without losing a valid half-turn";
    if (machinekit.pressbrake.planning.BendTimeModel.sameGrip(grip, halfTurn))
      throw "Changing the mounted tool's orientation needs a distinct grip attachment";
    var rotatedWall = part.wall(cadkit.sheetmetal.WallOutline.rectangle(70, 28));
    var generator = new machinekit.pressbrake
      .planning.GeometricGripCheck(machinekit.pressbrake.planning.PressGeometry.of(new PressBrake()), patch,
      new machinekit.pressbrake.planning.CoalPrismQuery());
    var rotated = generator.candidates(sheet, [Math.PI / 2]);
    if (rotated.length == 0) throw "A quarter-turn must admit a patch on the wider wall";
    for (candidate in rotated) {
      if (candidate.wall != rotatedWall.id || !patch.supported(sheet, candidate))
        throw "Rotated grip candidates must use their rotated bounds and supported material";
    }
    var tool = new BendingVacuumTool().build(new machinekit.robotics.RobotFlange(50));
    var warnings = tool.validate();
    if (warnings.length != 0) throw "Bending vacuum tool does not validate: " + warnings.join("; ");
    var controls = machinekit.robot.EndEffectorControls.derive(tool, "arm/tool");
    if (controls.suctions.length != 4 || controls.vacuumChannel() != "arm/tool/valve.enable")
      throw "Bending tool must derive its four cup contacts and shared vacuum channel";
    var records = machinekit.robot.RobotScene.robotTools(tool, "arm/tool", null,
      BendingVacuumTool.idealSimulation(tool));
    if (records.length != 1 || records[0].channel != controls.vacuumChannel()
      || records[0].contact.occurrence != "arm/tool/bar" || records[0].contact.connector != "contact") {
      throw "The four-cup vacuum tool must export one valve-controlled central working frame";
    }
    var assembly = new machinekit.assembly.MachineAssembly();
    assembly.group("Test");
    assembly.include("arm",
      new machinekit.robotics.CobotArm(machinekit.robotics.CobotClass.Reach1300, new BendingVacuumTool()));
    assembly.addComponent("air", new machinekit.pneumatic.AirSupply(),
      materia.assembly.AssemblyFrames.translation(2000, 0, 0));
    assembly.connectPorts("arm-air", "air", "air", "arm", "compressedAir");
    assembly.exposePort("vacuumControl", "arm/tool/valve", "control");
    var scene = machinekit.assembly.AssemblyPreview.scene(assembly, "bending-tool-check");
    scene = {
      sheets: scene.sheets,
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
    var restored = materia.project.SceneArtifact.decode(materia.project.SceneArtifact.encode(scene));
    if (restored.robotTools == null || restored.robotTools.length != 1)
      throw "The saved scene must retain the single multi-cup working contact";
    var unnamed = new machinekit.robotics.EndEffector();
    unnamed.include("unit", tool);
    unnamed.exposePort("compressedAir", "unit/ejector", "air");
    unnamed.exposePort("vacuumControl", "unit/valve", "control");
    var rejected = false;
    try {
      machinekit.robot.RobotScene.robotTools(unnamed, "arm/tool");
    } catch (error:Exception) {
      if ('$error' != "A multi-cup suction tool needs an explicit primary working frame") throw error;
      rejected = true;
    }
    if (!rejected) throw "A multi-cup tool must not choose an arbitrary cup as its contact frame";
    var solved = tool.solvedPoses();
    var contact = tool.mountTFrame("contact").raw();
    for (cup in controls.suctions) {
      var pose = solved.get(cup.member);
      if (pose == null) throw "Bending tool lost a cup placement";
      var local = materia.assembly.AssemblyFrames.compose(pose, tool.memberConnectorFrame(cup.member, cup.connector));
      var mount = tool.solve().mountWorld;
      var frame = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(mount), local);
      var relative = materia.assembly.AssemblyFrames.compose(materia.assembly.AssemblyFrames.inverse(contact), frame);
      if (Math.abs(relative.y) > 1e-9) throw "Four cup contacts must share the central TCP contact plane";
    }
    var pieces:Array<Shape> = [], names:Array<String> = [];
    {
      defer {
        for (piece in pieces) piece.close();
      }
      for (member in tool.components()) {
        if (!member.component.hasGeometry()) continue;
        var pose = solved.get(member.id);
        if (pose == null) throw 'Bending tool lost component ${member.id}';
        var memberPart = member.component.geometry();
        defer memberPart.close();
        pieces.push(location(pose).apply(memberPart.shape));
        names.push(member.id);
      }
      for (a in 0...pieces.length) {
        for (b in a + 1...pieces.length) {
          var intersection = pieces[a].common(pieces[b]);
          var volume = intersection.volume();
          intersection.close();
          if (volume > 1e-5) throw 'Bending tool components ${names[a]}/${names[b]} overlap by $volume mm3';
        }
      }
    }
    println('Bending vacuum tool: four physical cups, one controlled suction group, no component volume overlap');
  }

  static function location(frame:AssemblyFrame):Location {
    var rotation = new Quat(frame.qx, frame.qy, frame.qz, frame.qw);
    var x = rotation.rotate(new Vec3(1, 0, 0)), z = rotation.rotate(new Vec3(0, 0, 1));
    return new Location(new Plane(new Vector(frame.x, frame.y, frame.z), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z)));
  }
}
