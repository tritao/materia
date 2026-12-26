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
  /** A document-backed ADR-006 / design project manifest opened directly without code execution. */
  DocumentProject(path:String);
  /** A standalone HXON building or multi-building site design opened as an editable copy. */
  DesignFile(path:String);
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
  var Machines = "Machines";
  var Architecture = "Architecture";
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
class ExampleCatalog {
  /** The Start page's categories in the order it lists them. */
  public static final categories:Array<ExampleCategory> = [
    ExampleCategory.RoboticsAndHandling,
    ExampleCategory.Welding,
    ExampleCategory.Machining,
    ExampleCategory.GearCutting,
    ExampleCategory.Printing3d,
    ExampleCategory.FoamCutting,
    ExampleCategory.CadAndDesign,
    ExampleCategory.PeopleAndSimulation,
    ExampleCategory.Machines,
    ExampleCategory.Architecture
  ];

  public static final entries:Array<ExampleEntry> = [
    {
      id: "extrusion-frame",
      title: "Aluminium extrusion frame",
      description: ["Slot profiles, brackets and nuts", "with editable component recipes"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/extrusion-frame/materia.project.hxon")
    },
    {
      id: "cabinet-assembly",
      title: "CNC cabinet assembly",
      description: ["Populated control backplate, parts kit", "and finished cabinet concept"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/cabinet-assembly/materia.project.hxon")
    },
    {
      id: "picking-station",
      title: "Picking station",
      description: ["A generated cell with an", "order workflow in the Inspector"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/picking-station/materia.project.hxon")
    },
    {
      id: "motor-shaft-bearings",
      title: "Motor, shaft and bearings",
      description: ["Standard parts assembled", "from MachineKit generators"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/materia.project.hxon")
    },
    {
      id: "robot-arm",
      title: "Six-axis robot arm",
      description: ["A generated arm on a pedestal:", "press Play to run its pick motion"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-arm/materia.project.hxon")
    },
    {
      id: "reference-arms",
      title: "UR and FAIRINO reference arms",
      description: ["22 official robot descriptions", "with selectable model jobs"],
      tag: "Local assets · run preparation first",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/reference-arms/materia.project.hxon")
    },
    {
      id: "arm-comparison",
      title: "Robot arm comparison",
      description: ["Our arm alongside UR5e and FR5", "with a common tool and task"],
      tag: "Floor, wall and ceiling views",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/reference-arms/comparison.project.hxon")
    },
    {
      id: "cobot-reach500",
      title: "Cobot 500 mm",
      description: ["3 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach500.project.hxon")
    },
    {
      id: "cobot-reach850",
      title: "Cobot 850 mm",
      description: ["5 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.project.hxon")
    },
    {
      id: "cobot-reach900",
      title: "Cobot 900 mm",
      description: ["16 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach900.project.hxon")
    },
    {
      id: "cobot-reach1300",
      title: "Cobot 1300 mm",
      description: ["12.5 kg payload size class", "running a six-joint motion loop"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/cobot-arm/materia.reach1300.project.hxon")
    },
    {
      id: "flexspline-hobber",
      title: "Flexspline hobber",
      description: ["Six-axis precision hobbing machine", "with cast-in steel mounting inserts"],
      tag: "Editable project",
      category: ExampleCategory.GearCutting,
      kind: Project("machines/flexspline-hobber/materia.project.hxon")
    },
    {
      id: "mill",
      title: "Mill",
      description: ["Small and Compact VMC configurations", "with a bearing-block machining mission"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.project.hxon")
    },
    {
      id: "bench-mill",
      title: "Bench mill",
      description: ["Open and enclosed servo bench mills", "machining a bearing block"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.bench.project.hxon")
    },
    {
      id: "enclosed-bench-mill",
      title: "Enclosed bench mill",
      description: ["A mill enclosure, sliding door", "and preset pneumatic vise"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/bench-mill/materia.enclosed.project.hxon")
    },
    {
      id: "gantry-picker",
      title: "Gantry picker",
      description: ["A Cartesian suction gantry", "moves six cartons onto a pallet"],
      tag: "Interactive simulation",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/gantry-picker/materia.project.hxon")
    },
    {
      id: "tending-controllers",
      title: "Machine tending controllers",
      description: ["A mill and cobot with separate", "wired controllers and cell I/O"],
      tag: "Simulation · first build ~30 s",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/machine-tending/materia.controllers.project.hxon")
    },
    {
      id: "machine-tending",
      title: "Machine tending cell",
      description: ["A cobot loads and unloads the mill", "through four unattended cuts"],
      tag: "Simulation · first build ~30 s",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/machine-tending/materia.project.hxon")
    },
    {
      id: "sheet-router",
      title: "Full-sheet CNC router",
      description: ["1600 × 2600 mm vacuum bed", "Servo gantry and eight-pocket ATC rack"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/sheet-router/materia.project.hxon")
    },
    {
      id: "cnc-router",
      title: "Desktop CNC router",
      description: ["A generated three-axis gantry", "router with stock on its bed"],
      tag: "Editable project",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/cnc-router/materia.project.hxon")
    },
    {
      id: "press-brake",
      title: "Sheet metal press brake",
      description: ["A hydraulic press brake", "with a simulated empty stroke"],
      tag: "Project · first build ~30 s",
      category: ExampleCategory.Machining,
      kind: Project("manufacturing/machinekit/examples/press-brake/materia.project.hxon")
    },
    {
      id: "printer",
      title: "CoreXY 3D printer",
      description: ["A generated CoreXY printer with a", "heated bed and a geared extruder"],
      tag: "Editable project",
      category: ExampleCategory.Printing3d,
      kind: Project("manufacturing/machinekit/examples/printer/materia.project.hxon")
    },
    {
      id: "foam-cutter",
      title: "Hot-wire foam cutter",
      description: ["A 4-axis EPS cutter: two side units", "move the ends of heated wires"],
      tag: "Editable project",
      category: ExampleCategory.FoamCutting,
      kind: Project("manufacturing/machinekit/examples/foam-cutter/materia.project.hxon")
    },
    {
      id: "mobile-base",
      title: "Mobile base",
      description: ["A generated differential-drive", "robot base with a lidar"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/mobile-base/materia.project.hxon")
    },
    {
      id: "robot-screwdriver",
      title: "Robot screwdriver",
      description: ["Tighten four CAD fastenings in cross order", "with a reject bin and replacement supplies"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.assembly.project.hxon")
    },
    {
      id: "robot-screw-registration",
      title: "Robot screwdriver with touch registration",
      description: ["Probe CAD reference surfaces at the tool TCP", "then fasten from the measured work placement"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.registered.project.hxon")
    },
    {
      id: "robot-screw-feeder",
      title: "Robot screwdriver with bowl feeder",
      description: ["A buffered bowl supply replenishes one", "sensed pickup nest for four CAD fastenings"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.feeder.project.hxon")
    },
    {
      id: "robot-screw-blow-feed",
      title: "Robot screwdriver with blow feed",
      description: ["Meter screws into a sensed tool nosepiece", "then tighten CAD fastenings without nest pickup"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.blow-feed.project.hxon")
    },
    {
      id: "robot-pick-place-fasten",
      title: "Two-arm pick, place and fasten",
      description: ["Two robot arms assemble a flange housing", "from sensed infeed trays to the outfeed"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/robot-screwdriver/materia.pick-place.project.hxon")
    },
    {
      id: "robot-welder",
      title: "Robot welder",
      description: ["A generated MIG welding cell: arm,", "torch, power source and a weldment"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "complete",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxon")
    },
    {
      id: "robot-welder-seam",
      title: "Robot welder: one seam",
      description: ["A focused MIG welding mission", "along a plate T-joint"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "single-seam",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxon")
    },
    {
      id: "robot-welder-post",
      title: "Robot welder: tube post",
      description: ["Weld four sides of a tube post", "as one continuous path"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "tube-post",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxon")
    },
    {
      id: "robot-welder-weave",
      title: "Robot welder: woven seam",
      description: ["A 7 mm seam deposited", "with a weaving torch path"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "woven-seam",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxon")
    },
    {
      id: "robot-welder-multipass",
      title: "Robot welder: three passes",
      description: ["A 10 mm seam built up", "over three welding passes"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      variantId: "multipass",
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.project.hxon")
    },
    {
      id: "mobile-robot-welder",
      title: "Mobile robot welder",
      description: ["A mobile welding cell", "with an arm and torch"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.mobile.project.hxon")
    },
    {
      id: "mobile-welding-mission",
      title: "Mobile welding mission",
      description: ["A planned welding mission", "from mobile work stations"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/robot-welder/materia.mobilemission.project.hxon")
    },
    {
      id: "track-welder",
      title: "Coordinated track welding",
      description: ["An arm on a linear track", "with coordinated welding motion"],
      tag: "Editable project",
      category: ExampleCategory.Welding,
      kind: Project("manufacturing/machinekit/examples/track-arm/materia.welder.project.hxon")
    },
    {
      id: "overhead-arm",
      title: "Overhead gantry arm",
      description: ["An inverted industrial arm", "on three external axes"],
      tag: "Editable project",
      category: ExampleCategory.RoboticsAndHandling,
      kind: Project("manufacturing/machinekit/examples/overhead-arm/materia.project.hxon")
    },
    {
      id: "cad-modeling",
      title: "CAD modelling",
      description: ["Parametric sketches, extrusions", "and features in CadKit"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("core/cadkit/examples/modeling/materia.project.hxon")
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
    },
    {
      id: "machine-xyz-stage",
      title: "XYZ Stage",
      description: ["3-axis modular Cartesian stage", "with locked BOM and kinematic joints"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/xyz-stage/materia.project.hxon")
    },
    {
      id: "machine-gantry-picker",
      title: "Gantry Picker",
      description: ["Cartesian suction pick-and-place", "gantry with vacuum ejector"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/gantry-picker/materia.project.hxon")
    },
    {
      id: "machine-gantry-welder",
      title: "Gantry Welder",
      description: ["Modular Cartesian MIG gantry", "with power source and gas supply"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/gantry-welder/materia.project.hxon")
    },
    {
      id: "machine-corexy",
      title: "CoreXY Gantry",
      description: ["Belt-driven CoreXY motion platform", "with Z linear stage and frame"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/corexy/materia.project.hxon")
    },
    {
      id: "machine-cnc-router",
      title: "Desktop CNC Router",
      description: ["3-axis desktop router with spindle,", "linear stages and mount plate"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/cnc-router/materia.project.hxon")
    },
    {
      id: "machine-foam-cutter",
      title: "4-Axis Hot-Wire Foam Cutter",
      description: ["Dual-tower EPS foam cutter", "with heated wire bow and table"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/foam-cutter/materia.project.hxon")
    },
    {
      id: "machine-printer",
      title: "Enclosed CoreXY 3D Printer",
      description: ["Enclosed belt-driven 3D printer", "with heated print bed and Z stage"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/printer/materia.project.hxon")
    },
    {
      id: "machine-mobile-base",
      title: "Differential-Drive Mobile Robot",
      description: ["Autonomous mobile chassis", "with sensor deck and frame"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/mobile-base/materia.project.hxon")
    },
    {
      id: "machine-sheet-router",
      title: "Full-Sheet 1220x2440 CNC Router",
      description: ["Full-sheet gantry router with", "spindle carriage and linear stages"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/sheet-router/materia.project.hxon")
    },
    {
      id: "machine-bench-mill",
      title: "BT30 Mineral-Cast Bench Mill",
      description: ["Enclosed BT30 benchtop mill", "on a mineral-cast base and stages"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/bench-mill/materia.project.hxon")
    },
    {
      id: "machine-press-brake",
      title: "Hydraulic Servo Press Brake",
      description: ["35-ton press brake with ram,", "backgauge stages and safety enclosure"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/press-brake/materia.project.hxon")
    },
    {
      id: "machine-cabinet-assembly",
      title: "CNC Control and Tool-Changer Cabinet",
      description: ["Control enclosure with DIN backpanel,", "shared servo variant and rack"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/cabinet-assembly/materia.project.hxon")
    },
    {
      id: "machine-robot-arm",
      title: "6-Axis Industrial Robot Arm",
      description: ["Serial 6-axis robot arm on a steel", "pedestal with electric parallel gripper"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/robot-arm/materia.project.hxon")
    },
    {
      id: "machine-cobot-arm",
      title: "Reach850 Collaborative Robot Arm",
      description: ["Table-mounted collaborative robot", "with parallel gripper and worktable"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/cobot-arm/materia.project.hxon")
    },
    {
      id: "machine-overhead-arm",
      title: "Overhead Inverted Robot Arm",
      description: ["Inverted 6-axis arm suspended from", "a gantry frame with mount plate"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/overhead-arm/materia.project.hxon")
    },
    {
      id: "machine-track-arm",
      title: "7-Axis Track-Mounted Robot Arm",
      description: ["6-axis robot arm riding a linear", "track stage on an extrusion frame"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/track-arm/materia.project.hxon")
    },
    {
      id: "machine-robot-welder",
      title: "6-Axis MIG Robot Welding Cell",
      description: ["Enclosed MIG cell composing the", "welding-robot-unit sub-assembly"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/robot-welder/materia.project.hxon")
    },
    {
      id: "machine-robot-screwdriver",
      title: "Robotic Auto-Feed Screwdriving Cell",
      description: ["Cobot cell with vacuum screwdriver", "head and vibratory bowl feeder"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/robot-screwdriver/materia.project.hxon")
    },
    {
      id: "machine-picking-station",
      title: "Robotic Bin-Picking Station",
      description: ["3-shelf rack, cobot vacuum head", "and prismatic tote shuttle"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/picking-station/materia.project.hxon")
    },
    {
      id: "machine-machine-tending",
      title: "Multi-Machine CNC Tending Cell",
      description: ["Cross-machine robot-arm sub-assembly,", "BT30 CNC mill and billet drawer"],
      tag: "ADR-006 machine",
      category: ExampleCategory.Machines,
      kind: DocumentProject("machines/machine-tending/materia.project.hxon")
    },
    {
      id: "housing-two-storey-hip",
      title: "Casa Serra T3 (2-storey hip)",
      description: ["2-storey L-shaped LGS house, U-stair,", "hip/valley dormer roof and 2-storey MEP"],
      tag: "Multi-storey building",
      category: ExampleCategory.Architecture,
      kind: DesignFile("aec/framingkit/examples/housing-two-storey-hip.hxon")
    },
    {
      id: "housing-t2",
      title: "Casa Pátio T2",
      description: ["Single-storey LGS house with shared", "kit, Warren roof and routed MEP"],
      tag: "Building",
      category: ExampleCategory.Architecture,
      kind: DesignFile("aec/framingkit/examples/housing-t2.hxon")
    },
    {
      id: "warehouse-500",
      title: "Warehouse 500 m²",
      description: ["Industrial steel hall with office core,", "loading doors and BuildingBudget"],
      tag: "Building",
      category: ExampleCategory.Architecture,
      kind: DesignFile("aec/deliverykit/examples/warehouse-500.hxon")
    },
    {
      id: "plot-two-houses-warehouse",
      title: "Estate plot (2 houses + warehouse)",
      description: ["Multi-building site with terrain,", "truck access and combined SiteBudget"],
      tag: "Multi-building site",
      category: ExampleCategory.Architecture,
      kind: DesignFile("aec/deliverykit/examples/plot-two-houses-warehouse.hxon")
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
    if (std.fs.Files.readText(projectPath) is Ok(text)) {
      switch ProjectReader.parse(projectPath, text) {
        case Ok(root) if (root.name.trim() != ""): return root.name;
        case _:
      }
    }
    var folder = std.fs.Path.of(projectPath).parent()?.name() ?? "";
    return folder != "" ? folder : projectPath;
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
      case Project(path) | DocumentProject(path) | DesignFile(path):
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
      case DocumentProject(path):
        final resolved = RepositoryFiles.resolve(path);
        final selection = app.DesignProject.inspect(resolved);
        if (selection == null) throw 'Not a design project: $resolved';
        app.session.openLinked(selection);
        app.documentChanged();
        showModel(app);
      case DesignFile(path):
        app.session.openExample(RepositoryFiles.resolve(path));
        app.documentChanged();
        showModel(app);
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
