import materia.machine.assembly.AssemblyPreview;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactDigitalProgram;
import std.bytes.Bytes;

/** The press alone, running an empty hydraulic stroke with installed-tool clearance. */
class PressBrakePreview {
  public static function pressBrake():Bytes {
    final press = PressBrake();
    var scene = sceneWithDriveJerk(press);
    final motion = scene.machineMotion;
    if (motion == null) throw "Press preview lost its machine metadata";
    final updatedMotion:SceneArtifact.SceneArtifactMachineMotion = {
      belts: motion.belts,
      program: motion.program,
      virtualDevice: motion.virtualDevice,
      contacts: motion.contacts,
      digitalProgram: emptyStroke(press),
      pressBrake: motion.pressBrake,
      hobbing: motion.hobbing,
      enclosureGuard: motion.enclosureGuard,
      cableChains: motion.cableChains,
      printedPatterns: motion.printedPatterns
    };
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: presentation(press, scene.assemblyDefinition),
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: updatedMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  /** The depth/backgauge servo limits follow their actual assembled motor/screw loads. */
  public static function sceneWithDriveJerk(press:PressBrake):SceneArtifactData {
    final scene = AssemblyPreview.scene(press, "press-brake");
    applyDriveJerk(scene, press, "");
    return scene;
  }

  /** Applies explicit commissioning drive jerk ceilings to press depth/X/R axes under `prefix`. */
  public static function applyDriveJerk(scene:SceneArtifactData, press:PressBrake, prefix:String):Void {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Press drive jerk requires an assembly definition";
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(definition, physical,
      scene.assemblyState).model;
    final drivers = Map<String, materia.machine.motion.MotorDriver>();
    for (entry in press.components()) {
      if ((entry.component is materia.machine.motion.MotorDriver)) {
        for (id in ["depth", "gaugeX", "gaugeR"]) {
          if (entry.id == id + "-driver")
            drivers.set(prefix + id + "-drive", cast(entry.component, materia.machine.motion.MotorDriver));
        }
      }
    }
    final axes = [prefix + "depth", prefix + "X"];
    for (joint in model.joints) {
      if (joint.id == prefix + "R") axes.push(prefix + "R");
    }
    materia.cadbridge.ServoJerkAssumptions.apply(definition, model, drivers, axes, 0.1, physical.metresPerUnit,
      "press backgauge/depth commissioning; configuration-invariant Cartesian load");
  }

  public static function presentation(press:PressBrake,
      definition:Null<materia.assembly.AssemblyDefinition>):AssemblyPresentation {
    if (definition == null) throw "Press presentation requires its assembly";
    var result = materia.project.presentation.Presentations.assembled(definition, -1.1, 0.35, "press-brake");
    final datums = press.pressGeometryDatums();
    final tools:Array<materia.presentation.AssemblyPresentation.PartSelector> = [];
    for (station in datums.tools) {
      tools.push({occurrence: station.punch, subtree: false});
      tools.push({occurrence: station.die, subtree: false});
    }
    result.views.push(PresentationView("tooling", "Installed tooling", Frame(tools, -1.4, 0.2, 1.5), [], [], 0,
      Generated("press-brake")));
    result.views.push(PresentationView("backgauge", "Backgauge registration", Frame([for (id in datums.fingers) {
      occurrence: id, subtree: false
    }], 1.1, 0.35, 1.5), [], [], 0, Generated("press-brake")));
    result = {
      schemaVersion: result.schemaVersion,
      definition: result.definition,
      defaultView: result.defaultView,
      views: result.views,
      explode: result.explode,
      procedures: [{
        id: "setup-review",
        label: "Review the installed setup",
        kind: Service,
        start: Assembled,
        source: Generated("press-brake"),
        steps: [
          {
            id: "tooling",
            title: "Inspect installed tooling",
            instruction: "Check the installed punch and die station against the setup plan.",
            view: "tooling",
            highlight: tools,
            action: Note
          },
          {
            id: "registration",
            title: "Inspect backgauge registration",
            instruction: "Check the finger spacing and stock registration against the bend setup.",
            view: "backgauge",
            highlight: [],
            action: Note
          },
          {
            id: "cycle",
            title: "Confirm the process setup",
            instruction: "Confirm the bend sequence and process checks before running the controller programme.",
            view: "assembled",
            highlight: [],
            action: Note
          }
        ]
      }]
    };
    materia.presentation.PresentationCodec.validate(definition, result);
    return result;
  }

  /** Ideal timing leaves 10 mm tool clearance; a full-travel return seats home before the neutral dwell. */
  public static function emptyStroke(press:PressBrake):SceneArtifactDigitalProgram {
    final geometry = PressGeometry.of(press);
    var gap = Math.POSITIVE_INFINITY;
    for (station in geometry.stations()) gap = Math.min(gap, station.openTipHeight - station.dieTopHeight);
    final travel = Math.min(press.stroke, gap - 10);
    if (!Math.isFinite(travel) || travel <= 0) throw "Installed press tooling leaves no empty stroke clearance";
    final start = 0.2;
    final extended = start + press.phaseSpeeds.extensionTime(0, travel);
    final retract = extended + 0.2;
    final returned = retract + press.phaseSpeeds.returnTime(press.stroke, 0);
    return {
      durationSec: returned + 0.3,
      loop: true,
      events: [
        {timeSec: 0, channel: "ramValve/coilA", value: false},
        {timeSec: 0, channel: "ramValve/coilB", value: false},
        {timeSec: start, channel: "ramValve/coilA", value: true},
        {timeSec: extended, channel: "ramValve/coilA", value: false},
        {timeSec: retract, channel: "ramValve/coilB", value: true},
        {timeSec: returned, channel: "ramValve/coilB", value: false}
      ]
    };
  }
}

/** Standalone builds exercise the same physical assembly checks as the kit smoke suite. */
function main():Void PressBrakeChecks.run();
