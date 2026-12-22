package app.editor;

import app.ExampleLoadJob;
import app.GeneratedAssemblyScene;
import app.MateriaProjectRunner;
import app.RepositoryFiles;
#if wasm
import app.BrowserExamples;
#end
import app.Main.ReferenceEditorApp;
import app.ProjectSourceLoader;
import app.SetupScriptRegistry;
import projectkit.authoring.ProjectReader;

enum ExampleKind {
  /** A Materia project manifest, compiled and run by Haxeon. */
  Project(path:String);
  /** A registered, compiled setup script (see SetupScriptRegistry). */
  Script(reference:String);
  /** The saved rack-to-table worker document, started in realtime. */
  WorkerRackToTable;
  /** The worker gallery: one lane for each case the worker is built for, run side by side in realtime. */
  WorkerGallery;
}

/** The Start page's categories; every example names one. */
enum abstract ExampleCategory(String) to String {
  var RoboticsAndHandling = "Robotics & handling";
  var Welding = "Welding";
  var Machining = "Machining";
  var GearCutting = "Gear cutting";
  var Printing3d = "3D printing";
  var FoamCutting = "Foam cutting";
  var CadAndDesign = "CAD & design";
  var PeopleAndSimulation = "People & simulation";
}

typedef ExampleEntry = {
  final id:String;
  final title:String;
  /** Short lines of description; each is shown on its own line so cards need no text wrapping. */
  final description:Array<String>;
  final tag:String;
  final category:Null<ExampleCategory>;
  final kind:ExampleKind;
  @:optional final variantId:String;
}

/** One catalog for desktop files and browser resources published by the examples build. */
@:access(app.Main.ReferenceEditorApp) class ExampleCatalog {
  /** The Start page's categories in the order it lists them. */
  public static final categories:Array<ExampleCategory> = [
    ExampleCategory.RoboticsAndHandling,
    ExampleCategory.Welding,
    ExampleCategory.Machining,
    ExampleCategory.GearCutting,
    ExampleCategory.Printing3d,
    ExampleCategory.FoamCutting,
    ExampleCategory.CadAndDesign,
    ExampleCategory.PeopleAndSimulation
  ];

  public static final entries:Array<ExampleEntry> = [
    {
      id: "extrusion-frame",
      title: "Aluminium extrusion frame",
      description: ["Slot profiles, brackets and nuts", "with editable component recipes"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/extrusion-frame/materia.project.hxd")
    },
    {
      id: "cabinet-assembly",
      title: "CNC cabinet assembly",
      description: ["Populated control backplate, parts kit", "and finished cabinet concept"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/cabinet-assembly/materia.project.hxd")
    },
    {
      id: "picking-station",
      title: "Picking station",
      description: ["A generated cell with an", "order workflow in the Inspector"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/picking-station/materia.project.hxd")
    },
    {
      id: "motor-shaft-bearings",
      title: "Motor, shaft and bearings",
      description: ["Standard parts assembled", "from MachineKit generators"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/materia.project.hxd")
    },
    {
      id: "robot-arm",
      title: "Six-axis robot arm",
      description: ["A generated arm on a pedestal:", "press Play to run its pick motion"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-arm/materia.project.hxd")
    },
    {
      id: "reference-arms",
      title: "UR and FAIRINO reference arms",
      description: ["22 official robot descriptions", "with selectable model jobs"],
      tag: "Local assets · run preparation first",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/reference-arms/materia.project.hxd")
    },
    {
      id: "arm-comparison",
      title: "Robot arm comparison",
      description: ["Our arm alongside UR5e and FR5", "with a common tool and task"],
      tag: "Floor, wall and ceiling views",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/reference-arms/comparison.project.hxd")
    },
    {
      id: "cobot-reach500",
      title: "Cobot 500 mm",
      description: ["3 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach500.project.hxd")
    },
    {
      id: "cobot-reach850",
      title: "Cobot 850 mm",
      description: ["5 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.project.hxd")
    },
    {
      id: "cobot-reach900",
      title: "Cobot 900 mm",
      description: ["16 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach900.project.hxd")
    },
    {
      id: "cobot-reach1300",
      title: "Cobot 1300 mm",
      description: ["12.5 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach1300.project.hxd")
    },
    {
      id: "flexspline-hobber",
      title: "Flexspline hobber",
      description: ["Six-axis precision hobbing machine", "with cast-in steel mounting inserts"],
      tag: "Editable project",
      category: ExampleCategory.GearCutting,
      kind: Project("machines/flexspline-hobber/materia.project.hxd")
    },
    {
      id: "mill",
      title: "Mill",
      description: ["Small and Compact VMC configurations", "with a bearing-block machining mission"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.project.hxd")
    },
    {
      id: "bench-mill",
      title: "Bench mill",
      description: ["Open and enclosed servo bench mills", "machining a bearing block"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.bench.project.hxd")
    },
    {
      id: "enclosed-bench-mill",
      title: "Enclosed bench mill",
      description: ["A mill enclosure, sliding door", "and preset pneumatic vise"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.enclosed.project.hxd")
    },
    {
      id: "gantry-picker",
      title: "Gantry picker",
      description: ["A Cartesian suction gantry", "moves six cartons onto a pallet"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/gantry-picker/materia.project.hxd")
    },
    {
      id: "tending-controllers",
      title: "Machine tending controllers",
      description: ["A mill and cobot with separate", "wired controllers and cell I/O"],
      tag: "Simulation · first build ~30 s",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/machine-tending/materia.controllers.project.hxd")
    },
    {
      id: "machine-tending",
      title: "Machine tending cell",
      description: ["A cobot loads and unloads the mill", "through four unattended cuts"],
      tag: "Simulation · first build ~30 s",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/machine-tending/materia.project.hxd")
    },
    {
      id: "sheet-router",
      title: "Full-sheet CNC router",
      description: ["1600 × 2600 mm vacuum bed", "Servo gantry and eight-pocket ATC rack"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/sheet-router/materia.project.hxd")
    },
    {
      id: "cnc-router",
      title: "Desktop CNC router",
      description: ["A generated three-axis gantry", "router with stock on its bed"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/cnc-router/materia.project.hxd")
    },
    {
      id: "press-brake",
      title: "Sheet metal press brake",
      description: ["A hydraulic press brake", "with a simulated empty stroke"],
      tag: "Project · first build ~30 s",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/press-brake/materia.project.hxd")
    },
    {
      id: "printer",
      title: "CoreXY 3D printer",
      description: ["A generated CoreXY printer with a", "heated bed and a geared extruder"],
      tag: "Editable project",
      category: ExampleCategory.Printing3d,
      kind: Project("manufacturing/machinekit/examples/printer/materia.project.hxd")
    },
    {
      id: "foam-cutter",
      title: "Hot-wire foam cutter",
      description: ["A 4-axis EPS cutter: two side units", "move the ends of heated wires"],
      tag: "Editable project",
      category: ExampleCategory.FoamCutting,
      kind: Project("manufacturing/machinekit/examples/foam-cutter/materia.project.hxd")
    },
    {
      id: "mobile-base",
      title: "Mobile base",
      description: ["A generated differential-drive", "robot base with a lidar"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/mobile-base/materia.project.hxd")
    },
    {
      id: "robot-screwdriver",
      title: "Robot screwdriver",
      description: ["Tighten four CAD fastenings in cross order", "with a reject bin and replacement supplies"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.assembly.project.hxd")
    },
    {
      id: "robot-screw-registration",
      title: "Robot screwdriver with touch registration",
      description: ["Probe CAD reference surfaces at the tool TCP", "then fasten from the measured work placement"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.registered.project.hxd")
    },
    {
      id: "robot-screw-feeder",
      title: "Robot screwdriver with bowl feeder",
      description: ["A buffered bowl supply replenishes one", "sensed pickup nest for four CAD fastenings"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.feeder.project.hxd")
    },
    {
      id: "robot-screw-blow-feed",
      title: "Robot screwdriver with blow feed",
      description: ["Meter screws into a sensed tool nosepiece", "then tighten CAD fastenings without nest pickup"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.blow-feed.project.hxd")
    },
    {
      id: "robot-pick-place-fasten",
      title: "Two-arm pick, place and fasten",
      description: ["Two robot arms assemble a flange housing", "from sensed infeed trays to the outfeed"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.pick-place.project.hxd")
    },
    {
      id: "robot-welder",
      title: "Robot welder",
      description: ["A generated MIG welding cell: arm,", "torch, power source and a weldment"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "complete",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxd")
    },
    {
      id: "robot-welder-seam",
      title: "Robot welder: one seam",
      description: ["A focused MIG welding mission", "along a plate T-joint"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "single-seam",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxd")
    },
    {
      id: "robot-welder-post",
      title: "Robot welder: tube post",
      description: ["Weld four sides of a tube post", "as one continuous path"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "tube-post",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxd")
    },
    {
      id: "robot-welder-weave",
      title: "Robot welder: woven seam",
      description: ["A 7 mm seam deposited", "with a weaving torch path"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "woven-seam",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxd")
    },
    {
      id: "robot-welder-multipass",
      title: "Robot welder: three passes",
      description: ["A 10 mm seam built up", "over three welding passes"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "multipass",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxd")
    },
    {
      id: "mobile-robot-welder",
      title: "Mobile robot welder",
      description: ["A mobile welding cell", "with an arm and torch"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.mobile.project.hxd")
    },
    {
      id: "mobile-welding-mission",
      title: "Mobile welding mission",
      description: ["A planned welding mission", "from mobile work stations"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.mobilemission.project.hxd")
    },
    {
      id: "gantry-welder",
      title: "Gantry welder",
      description: ["A Cartesian gantry", "carrying a welding torch"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/gantry-welder/materia.project.hxd")
    },
    {
      id: "track-welder",
      title: "Coordinated track welding",
      description: ["An arm on a linear track", "with coordinated welding motion"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/track-arm/materia.welder.project.hxd")
    },
    {
      id: "overhead-arm",
      title: "Overhead gantry arm",
      description: ["An inverted industrial arm", "on three external axes"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/overhead-arm/materia.project.hxd")
    },
    {
      id: "cad-modeling",
      title: "CAD modelling",
      description: ["Parametric sketches, extrusions", "and features in CadKit"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("core/cadkit/examples/modeling/materia.project.hxd")
    },
    {
      id: "two-robot",
      title: "Two robots with sensors",
      description: ["A script-owned setup: press Play", "to simulate LiDAR and IMUs"],
      tag: "Interactive simulation",
      category: ExampleCategory.PeopleAndSimulation,
      kind: Script("materia.examples.two-robot")
    },
    {
      id: "worker-rack-to-table",
      title: "Worker moves a rack",
      description: ["A walking human worker in a", "running physics simulation"],
      tag: "Simulation · starts running",
      category: ExampleCategory.PeopleAndSimulation,
      kind: WorkerRackToTable
    },
    {
      id: "worker-gallery",
      title: "Worker gallery",
      description: ["Six workers side by side: bending,", "crouching, kneeling, turning, two hands"],
      tag: "Simulation · starts running",
      category: ExampleCategory.PeopleAndSimulation,
      kind: WorkerGallery
    }
  ];

  /** Id of the entry built for a project named on the command line; it is not part of `entries`. */
  public static final LAUNCH_PROJECT_ID:String = "launch-project";

  /** The project the editor was launched with, at `variantId` when given (else the project's default). */
  public static function launchEntry(projectPath:String, ?variantId:String):ExampleEntry {
    return variantId == null ? {
      id: LAUNCH_PROJECT_ID,
      title: projectTitle(projectPath),
      description: [],
      tag: "",
      category: null,
      kind: Project(projectPath)
    } : {
      id: LAUNCH_PROJECT_ID,
      title: projectTitle(projectPath),
      description: [],
      tag: "",
      category: null,
      kind: Project(projectPath),
      variantId: variantId
    };
  }

  /** The manifest's own name, or its folder name when the manifest cannot be read yet. */
  static function projectTitle(projectPath:String):String {
    if (ProjectSourceLoader.isPrebuilt(projectPath)) return std.fs.Path.of(projectPath).name();
    try {
      var root = switch ProjectReader.parse(projectPath, std.fs.Files.readText(projectPath).unwrap()) {
        case Ok(table): table;
        case Err(_): null;
      };
      var name = root == null ? null : root.name;
      if (name != null && name.trim().length > 0) return name;
    } catch (_:Exception) {}
    var folder = std.fs.Path.of(({var _p = std.fs.Path.of(projectPath).parent();
    _p == null ? "" : _p.toString();
    })).name();
    return folder.length > 0 ? folder : projectPath;
  }

  /** Entries that can actually open on this machine. */
  public static function available():Array<ExampleEntry> return [for (entry in entries) if (isAvailable(entry)) entry];

  public static function find(id:String):Null<ExampleEntry> {
    for (entry in entries) if (entry.id == id) return entry;
    return null;
  }

  static function isAvailable(entry:ExampleEntry):Bool {
    #if wasm
    return BrowserExamples.has(entry.id);
    #else
    return switch (entry.kind) {
      case Project(path):
        RepositoryFiles.exists(path);
      case Script(reference):
        SetupScriptRegistry.references().indexOf(reference) >= 0;
      case WorkerRackToTable:
        RepositoryFiles.exists(ReferenceEditorApp.WORKER_RACK_TO_TABLE);
      case WorkerGallery:
        RepositoryFiles.exists(ReferenceEditorApp.WORKER_GALLERY);
    };
    #end
  }


  /**
   * Starts opening an example. Projects prepare asynchronously; browser examples acquire missing resources
   * first. The caller applies a completed job with finish(). Native local demos open immediately.
   */
  public static function begin(app:ReferenceEditorApp, entry:ExampleEntry):Null<ExampleLoadJob> {
    #if wasm
    if (BrowserExamples.has(entry.id)) return new ExampleLoadJob(entry);
    #end
    switch (entry.kind) {
      case Project(_):
        return new ExampleLoadJob(entry);
      default:
        open(app, entry);
        return null;
    }
  }

  /** Replaces the current document with a built project example. */
  public static function finish(app:ReferenceEditorApp,
      entry:ExampleEntry, generated:Null<GeneratedAssemblyScene>):Void {
    var path = switch (entry.kind) {
      case Project(projectPath):
        projectPath;
      default:
        open(app, entry);
        return;
    };
    #if wasm
    if (BrowserExamples.has(entry.id)) path = BrowserExamples.source(entry.id);
    #else
    path = RepositoryFiles.resolve(path);
    #end
    if (generated == null) throw "Project loading produced no scene";
    app.session.openGeneratedProject(generated, path);
    app.documentChanged();
    showModel(app);
    app.log((entry.id == LAUNCH_PROJECT_ID ? "Opened project: " : "Opened example: ") + entry.title);
  }

  /** Replaces the current document with the example, blocking until it is built (headless use). */
  public static function open(app:ReferenceEditorApp, entry:ExampleEntry):Void {
    switch (entry.kind) {
      case Project(path):
        finish(app, entry, ProjectSourceLoader.load(RepositoryFiles.resolve(path), null, null, entry.variantId));
        return;
      case Script(reference):
        var scripted = app.session.openScript(reference);
        app.simulation.setBackend(scripted.backend);
        app.simulation.setTimestep(scripted.timestep);
        app.documentChanged();
        showModel(app);
      case WorkerRackToTable:
        app.enableWorkerDemo(0, true);
        app.enterSimulationMode();
        showModel(app);
      case WorkerGallery:
        app.enableWorkerDemo(0, true, ReferenceEditorApp.WORKER_GALLERY);
        app.enterSimulationMode();
        showModel(app);
    }
    app.log("Opened example: " + entry.title);
  }

  static function showModel(app:ReferenceEditorApp):Void {
    var viewport = app.perspectiveViewport;
    if (viewport == null) return;
    app.workspace.activate("perspective");
    app.scene.select("scene");
    viewport.frameSelected();
  }
}
