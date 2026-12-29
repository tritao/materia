import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachining;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningMission;
import materia.toolpath.machining.SceneMachining.SceneArtifactMachiningSetupJoint;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;

/** Checks the authored G-code against the actual configured machine and tool datums. */
class MillMachiningChecks {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, message);
  }
  static function validate(data:materia.project.SceneArtifact.SceneArtifactData):Void {
    @:privateAccess SceneArtifact.validateHeader(data);
    MachiningArtifact.validate(data);
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    final dir = root + "/manufacturing/machine/tests/bench-mill/build/mill";
    std.fs.Files.createDirectory(dir).unwrap();
    for (id in ["small", "large"]) {
      final bytes = id == "small" ? MillProject.small() : MillProject.large();
      final data:materia.project.SceneArtifact.SceneArtifactData = SceneArtifact.decode(bytes);
      final job = MachiningArtifact.machining(data.extensions);
      if (job == null) throw id + " has no machining job";
      for (selection in [
        {part: "zAxis/motor", motor: "ELM2H-0750LA80E"},
        {part: "spindle/motor", motor: "ELM2L-1500LA100FT-H MS1AE"}
      ]) {
        final selected = data.parts.filter(p -> p.id == selection.part);
        check(selected.length == 1 && selected[0].name.startsWith(selection.motor),
          id + " shows the selected Leadshine model: " + selection.part);
      }
      check(job != null && job.mission != null && job.mission.id == "bearing-block" && job.loop == false,
        id + " named nonlooping mission");
      final model = data.assemblyDefinition;
      if (model == null) throw "Missing model";
      final state = AssemblyState(model, data.assemblyState);
      check(true, id + " authored coupled assembly state loads");
      final rawConditions = job.setupJoints;
      if (rawConditions == null || rawConditions.length != 1
        || rawConditions[0].joint != "workholding/half-opening"
        || Math.abs(rawConditions[0].position - 0.03) >= 1e-9) {
        throw id + " vise condition survives artifact roundtrip in SI";
      }
      check(true, id + " vise condition survives artifact roundtrip in SI");
      final conditions = rawConditions;
      final condition = conditions[0];
      function withMachining(nextJob:SceneArtifactMachining,
          ?nextModel:materia.assembly.AssemblyDefinition):materia.project.SceneArtifact.SceneArtifactData
        return {
          extensions: SceneArtifactExtensions.put(data.extensions, MachiningArtifact.machiningExtension(nextJob)),
          lengthUnit: data.lengthUnit,
          metresPerUnit: data.metresPerUnit,
          parts: data.parts,
          assemblyDefinition: nextModel ?? data.assemblyDefinition,
          assemblyState: data.assemblyState,
          presentation: data.presentation,
          recipeDocument: data.recipeDocument,
          recipeDiagnostics: data.recipeDiagnostics,
          mobileBase: data.mobileBase,
          missions: data.missions,
          robotTools: data.robotTools,
          robotSensors: data.robotSensors,
          machineMotion: data.machineMotion,
          controllers: data.controllers,
          signals: data.signals,
          project: data.project
        };
      function copyJob(source:SceneArtifactMachining,
          ?nextSetupJoints:Array<SceneArtifactMachiningSetupJoint>,
          ?nextMission:SceneArtifactMachiningMission,
          ?nextLoop:Bool):SceneArtifactMachining
        return {
          setupJoints: nextSetupJoints ?? source.setupJoints,
          kinematicPreview: source.kinematicPreview,
          mission: nextMission ?? source.mission,
          powerUpOffsets: source.powerUpOffsets,
          powerUpSideOffsets: source.powerUpSideOffsets,
          program: source.program,
          programFile: source.programFile,
          programSha256: source.programSha256,
          workOffsets: source.workOffsets,
          stockSpacing: source.stockSpacing,
          targets: source.targets,
          axes: source.axes,
          rotaryAxis: source.rotaryAxis,
          spindle: source.spindle,
          channelScope: source.channelScope,
          workOffset: source.workOffset,
          tools: source.tools,
          stocks: source.stocks,
          sacrificial: source.sacrificial,
          toolPart: source.toolPart,
          loadedTool: source.loadedTool,
          target: source.target,
          loop: nextLoop ?? source.loop,
          controller: source.controller,
          controllerId: source.controllerId,
          loadPosition: source.loadPosition
        };
      final zeroTolConditions = conditions.copy();
      zeroTolConditions[0] = {joint: condition.joint, position: condition.position, tolerance: 0};
      final badTolData = withMachining(copyJob(job, zeroTolConditions));
      rejects(() -> validate(badTolData), "setup tolerance must be positive");
      final axisConditions = conditions.copy();
      axisConditions[0] = {joint: job.axes[0], position: condition.position, tolerance: condition.tolerance};
      final badJointData = withMachining(copyJob(job, axisConditions));
      rejects(() -> validate(badJointData),
        "setup conditions cannot constrain CNC axes");
      final body = state.worldPose("workholding/body");
      final blank = state.worldPose("machining-stock");
      check(Math.abs(blank.z - body.z - (materia.machine.milling.ZppWorkholding.ADAPTER
        + materia.machine.milling.ZppWorkholding.PLATE + materia.machine.milling.ZppWorkholding.PNEUMATIC_SEAT)) < 1e-6,
        id + " blank seats on actual vise jaw blocks");
      check(job.kinematicPreview == true, id + " explicit kinematic mode survives artifact roundtrip");
      final loopingData = withMachining(copyJob(job, null, null, true));
      rejects(() -> validate(loopingData), "named missions cannot loop");
      final mission = job.mission;
      if (mission == null) throw "Missing mission";
      final emptyLabelData = withMachining(copyJob(job, null, {id: mission.id, label: ""}));
      rejects(() -> validate(emptyLabelData), "mission needs a label");
      final badJoints = [for (j in model.joints) if (j.id == job.axes[0])({
        id: j.id,
        type: j.type,
        role: j.role,
        parent: j.parent,
        parentConnector: j.parentConnector,
        child: j.child,
        childConnector: j.childConnector,
        axis: j.axis,
        limits: {
          lower: j.limits.lower,
          upper: j.limits.upper,
          velocity: j.limits.velocity,
          effort: j.limits.effort,
          overtravel: j.limits.overtravel,
          acceleration: null,
          jerk: j.limits.jerk,
          rackingTolerance: j.limits.rackingTolerance,
          assumptions: j.limits.assumptions,
          detents: j.limits.detents,
          rest: j.limits.rest
        },
        defaultValue: j.defaultValue,
        closureTolerance: j.closureTolerance,
        driven: j.driven,
        includePath: j.includePath,
        passive: j.passive,
        stop: j.stop,
        biasForce: j.biasForce
      }:materia.assembly.AssemblyDefinition.KinematicJoint) else j];
      final badModel:materia.assembly.AssemblyDefinition = {
        schemaVersion: model.schemaVersion,
        id: model.id,
        lengthUnit: model.lengthUnit,
        definitions: model.definitions,
        occurrences: model.occurrences,
        joints: badJoints,
        couplings: model.couplings,
        assemblies: model.assemblies,
        exposedConnectors: model.exposedConnectors,
        mates: model.mates,
        actuators: model.actuators,
        encoders: model.encoders,
        elasticNetworks: model.elasticNetworks,
        sensors: model.sensors,
        switches: model.switches
      };
      final noAccelData = withMachining(job, badModel);
      rejects(() -> validate(noAccelData),
        "kinematic previews need explicit acceleration bounds");
      check(data.missions == null, id + " CNC mission does not invent a robot program");
      final spindleId = job.spindle;
      final toolPartId = job.toolPart;
      final programText = job.program;
      if (spindleId == null || toolPartId == null || programText == null)
        throw "Height audit needs spindle, tool part, and program";
      final gauge = state.worldPose(spindleId);
      final stock = state.worldPose(job.stocks[0]);
      final tip = state.worldPose(toolPartId);
      final toolLength = job.tools[0].length;
      final zJoint = [for (j in model.joints) if (j.id == job.axes[2]) j][0];
      final home = state.joint(job.axes[2]);
      final zLower = zJoint.limits.lower;
      final zUpper = zJoint.limits.upper;
      if (zLower == null || zUpper == null) throw "Height audit needs bounded Z";
      final noseMin = gauge.z - body.z + zLower - home;
      final noseMax = gauge.z - body.z + zUpper - home;
      final tipMin = noseMin - toolLength * 1000;
      final tipMax = noseMax - toolLength * 1000;
      check(tipMin <= 176 + 1e-6, id + " tool reaches workpiece seat");
      check(tipMax >= 196 + 5, id + " tool retracts at least 5 mm above blank");
      println(id + " height audit (mm): table datum=" + body.z + ", stock seat=" + (blank.z - body.z)
        + ", stock top=" + (stock.z + 20 - body.z) + ", gauge/table=" + noseMin + ".." + noseMax + ", tool length="
        + (toolLength * 1000) + ", tip/table=" + tipMin + ".." + tipMax + ", top clearance=" + (tipMax - 196));
      var machineLow = Math.POSITIVE_INFINITY;
      var machineHigh = Math.NEGATIVE_INFINITY;
      final partBounds:Map<String, Array<Float>> = [];
      for (part in data.parts) {
        if (part.id != "machining-target") {
          final pose = state.worldPose(part.id);
          var low = Math.POSITIVE_INFINITY;
          var high = Math.NEGATIVE_INFINITY;
          for (v in 0...part.vertexCount) {
            final p = F.transformPoint(pose,
              part.vertices.getDouble(v * 24),
              part.vertices.getDouble(v * 24 + 8),
              part.vertices.getDouble(v * 24 + 16));
            low = Math.min(low, p.z);
            high = Math.max(high, p.z);
          }
          partBounds.set(part.id, [low, high]);
          machineLow = Math.min(machineLow, low);
          machineHigh = Math.max(machineHigh, high);
        }
      }
      for (partId in ["workholding/body",
        "workholding/plate", "workholding/vise", "workholding/positive-hard-jaw"]) {
        final bounds = partBounds.get(partId);
        if (bounds == null) throw 'Missing mesh bounds for $partId';
        println(id + " " + partId + " mesh Z/table: " + [for (v in bounds) v - body.z]);
      }
      println(id
        + " machine mesh Z=" + machineLow + ".." + machineHigh + ", default-pose height=" + (machineHigh - machineLow));
      final adapterBounds = partBounds.get("workholding/body");
      final plateBounds = partBounds.get("workholding/plate");
      if (adapterBounds == null || plateBounds == null) throw "Missing workholding mesh bounds";
      check(Math.abs(adapterBounds[0] - body.z) < 0.01 && Math.abs(adapterBounds[1] - body.z - 20) < 0.01,
        id + " adapter actual mesh is 20 mm and seats on table datum");
      check(Math.abs(plateBounds[0] - adapterBounds[1]) < 0.01 && Math.abs(plateBounds[1] - plateBounds[0] - 30) < 0.01,
        id + " plate actual mesh seats without gap and is 30 mm");
      check(Math.abs(gauge.z - tip.z - toolLength * 1000) < 1e-6, id + " tool length includes BT30 holder extension");
      check(Math.abs((stock.z + 20 - gauge.z) / 1000 - job.workOffset[2]) < 1e-6,
        id + " G54 derives from real stock and spindle");
      // Check the same corner after simultaneous X/Y/Z displacement, including signs and nested joints.
      for (i in 0...3) state.setJoint(job.axes[i], i == 2 ? -50 : 10);
      final moved = F.compose(F.inverse(state.worldPose(spindleId)), state.worldPose(job.stocks[0]));
      final original = F.compose(F.inverse(gauge), stock);
      check(Math.abs(moved.x - original.x + 10) < 1e-6
        && Math.abs(moved.y - original.y + 10) < 1e-6 && Math.abs(moved.z - original.z - 50) < 1e-6,
        id + " machine coordinates follow actual relative motion");
      final controller = CncController();
      for (tool in job.tools) {
        controller.toolLibrary.set(Tool.shaped(tool.number,
          tool.length,
          CutterProfile.decode(tool.profile)));
      }
      controller.setWorkOffset(54, job.workOffset[0], job.workOffset[1], job.workOffset[2]);
      final compiled = CncCompiler.compileDetailed(programText, controller, Vec3(0, 0, 0));
      check(compiled.diagnostics.length == 0, id + " G-code compiles: " + compiled.diagnostics);
      final frame = ToolpathFrame.of(compiled.program);
      var moves = 0;
      for (op in compiled.program.ops) {
        frame.advance(op);
        if (op is Move(_, geometry, _, _, _)) {
          final offset = frame.toMachine();
          for (sample in 0...11) {
            final p = GeometryTools.pointAt(geometry, GeometryTools.length(geometry) * (sample / 10));
            final values = [
              p.x + offset[0],
              p.y + offset[1],
              p.z + offset[2]
            ];
            for (i in 0...3) {
              final joint:materia.assembly.AssemblyDefinition.KinematicJoint = [for (j in model.joints) if (j.id
                == job.axes[i]) j][0];
              final lower = joint.limits.lower;
              final upper = joint.limits.upper;
              if (lower == null || upper == null) throw "Unbounded axis";
              check(values[i] >= lower / 1000 - 1e-7 && values[i] <= upper / 1000 + 1e-7,
                id + " program exceeds " + job.axes[i] + ": " + values[i]);
            }
          }
          moves++;
        }
      }
      check(moves > 10, id + " has actual cutting motion");
      std.fs.Files.write(dir + "/" + id + ".mtrg", bytes).unwrap();
      println(id + " bearing-block mission: " + moves + " moves, correct datums and travel");
    }
    println("Mill machining missions: " + checks + " checks passed");
  }
}
