import machinekit.assembly.AssemblyPreview;
import machinekit.pressbrake.planning.PressGeometry;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactDigitalProgram;
import std.bytes.Bytes;

/** The press alone, running an empty hydraulic stroke with installed-tool clearance. */
class PressBrakePreview {
  public static function pressBrake():Bytes {
    var press = new PressBrake();
    var scene = sceneWithDriveJerk(press);
    scene.presentation = presentation(press, scene.assemblyDefinition);
    var motion = scene.machineMotion;
    if (motion == null) throw "Press preview lost its machine metadata";
    motion.digitalProgram = emptyStroke(press);
    return SceneArtifact.encode(scene);
  }

  /** Controller fixture; registration stock is supplied by the script before requesting a stroke. */
  public static function controlledPressBrake():Bytes {
    var press = new PressBrake(), geometry = PressGeometry.of(press);
    var scene = sceneWithDriveJerk(press);
    scene.presentation = presentation(press, scene.assemblyDefinition);
    var motion = scene.machineMotion;
    if (motion == null) throw "Press preview lost its machine metadata";
    var station = press.toolLayout.stations()[0];
    var stock = cadkit.sheetmetal.SheetDemoParts.materialA();
    var prediction = new cadkit.sheetmetal.process.AirBending().predict(stock,
      station.processTooling(),
      Math.PI / 2,
      100);
    var installed = geometry.stations()[0];
    var gap = installed.openTipHeight - installed.dieTopHeight;
    motion.pressBrake = {
      ramJoint: "Y1",
      depthAxis: "depth",
      gaugeX: "X",
      gaugeR: "R",
      topSwitch: "ram-top",
      fingerSwitches: [
        "fingerLeft-contact",
        "fingerRight-contact"
      ],
      // Registration fixture stays behind the tool line; deforming stock belongs to SM12.
      steps: [{
        station: installed.id,
        gaugeXmm: 150,
        gaugeRmm: 0,
        clampTravelMm: gap - stock.thickness,
        depthTravelMm: gap + prediction.depth,
        withdrawalMm: 20
      }],
      positionToleranceMm: 0.05,
      requestTimeoutSeconds: 20,
      // Assumed simulation unloading limits, independent of real hydraulic safety feedback.
      releaseTravelMm: 0.5,
      releaseClosingForceN: 5000
    };
    return SceneArtifact.encode(scene);
  }

  /** The depth/backgauge servo limits follow their actual assembled motor/screw loads. */
  static function sceneWithDriveJerk(press:PressBrake):materia.project.SceneArtifact.SceneArtifactData {
    var scene = AssemblyPreview.scene(press, "press-brake");
    var physical = cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene);
    var model = cadbridge.AssemblySimulationBridge.toRobotModel(scene.assemblyDefinition,
      physical, scene.assemblyState).model;
    var drivers = new Map<String, machinekit.motion.MotorDriver>();
    for (entry in press.components()) if ((entry.component is machinekit.motion.MotorDriver)) {
      for (id in ["depth", "gaugeX", "gaugeR"]) if (entry.id == id + "-driver") drivers.set(id + "-drive",
        cast entry.component);
    }
    var axes = ["depth", "X"];
    for (joint in model.joints) if (joint.id == "R") axes.push("R");
    cadbridge.ServoJerkAssumptions.apply(scene.assemblyDefinition,
      model,
      drivers,
      axes,
      0.1,
      physical.metresPerUnit,
      "press backgauge/depth commissioning; configuration-invariant Cartesian load");
    return scene;
  }

  public static function presentation(press:PressBrake,
      definition:materia.assembly.AssemblyDefinition):materia.presentation.AssemblyPresentation {
    if (definition == null) throw "Press presentation requires its assembly";
    var result = materia.presentation.Presentations.assembled(definition,
      -1.1, 0.35, "press-brake"),
      datums = press.pressGeometryDatums();
    var tools:Array<materia.presentation.AssemblyPresentation.PartSelector> = [];
    for (station in datums.tools) {
      tools.push({occurrence: station.punch, subtree: false});
      tools.push({occurrence: station.die, subtree: false});
    }
    result.views.push(new PresentationView("tooling", "Installed tooling", Frame(tools, -1.4, 0.2, 1.5), [], [], 0,
      Generated("press-brake")));
    result.views.push(new PresentationView("backgauge", "Backgauge registration", Frame([for (id in datums.fingers) {
      occurrence: id, subtree: false
    }], 1.1, 0.35, 1.5), [], [], 0, Generated("press-brake")));
    result.procedures = [{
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
    }];
    materia.presentation.PresentationCodec.validate(definition, result);
    return result;
  }

  /** Ideal timing leaves 10 mm tool clearance; a full-travel return seats home before the neutral dwell. */
  public static function emptyStroke(press:PressBrake):SceneArtifactDigitalProgram {
    var geometry = PressGeometry.of(press);
    var gap = Math.POSITIVE_INFINITY;
    for (station in geometry.stations()) gap = Math.min(gap, station.openTipHeight - station.dieTopHeight);
    var travel = Math.min(press.stroke, gap - 10);
    if (!Math.isFinite(travel) || travel <= 0) throw "Installed press tooling leaves no empty stroke clearance";
    var start = 0.2;
    var extended = start + press.phaseSpeeds.extensionTime(0, travel);
    var retract = extended + 0.2;
    var returned = retract + press.phaseSpeeds.returnTime(press.stroke, 0);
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
