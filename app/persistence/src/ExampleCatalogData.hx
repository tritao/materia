package app.persistence;

import std.collections.ReadonlyArray;

import projectkit.authoring.ProjectReader;

enum ExampleKind {
  /** A Materia project manifest, compiled and run by Haxeon. */
  Project(path:String);
  /** A document-backed ADR-006 / design project manifest opened directly without code execution. */
  DocumentProject(path:String);
  /** A standalone HXON building or multi-building site design opened as an editable copy. */
  DesignFile(path:String);
  /** A registered, compiled setup script (see app.project.SetupScriptRegistry). */
  Script(reference:String);
  /** The saved rack-to-table worker document, started in realtime. */
  WorkerRackToTable;
  /** The worker gallery: one lane for each case the worker is built for, run side by side in realtime. */
  WorkerGallery;
}

/** The Start page's categories; every example names one. */
enum abstract ExampleCategory(String) to String {
  var RoboticsAndHandling = "Robotics & handling";
  var GearCutting = "Gear cutting";
  var CadAndDesign = "CAD & design";
  var PeopleAndSimulation = "People & simulation";
  var Machines = "Machines";
  var Architecture = "Architecture";
}

typedef ExampleEntry = {
  final id:String;
  final title:String;
  /** Short lines of description; each is shown on its own line so cards need no text wrapping. */
  final description:ReadonlyArray<String>;
  final tag:String;
  final category:Null<ExampleCategory>;
  final kind:ExampleKind;
  @:optional final variantId:String;
}

/**
 * The examples themselves, free of any UI: what the desktop's Start page lists (app.editor.chrome.ExampleCatalog opens
 * them) and what the examples build publishes for the browser.
 */
class ExampleCatalogData {
  /** The saved document of the `WorkerRackToTable` example, relative to the repository root. */
  public static inline final WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  /** The saved document of the `WorkerGallery` example, relative to the repository root. */
  public static inline final WORKER_GALLERY = "app/examples/worker-gallery.materia";

  /** The Start page's categories in the order it lists them. */
  public static final categories:ReadonlyArray<ExampleCategory> = [
    ExampleCategory.RoboticsAndHandling,
    ExampleCategory.GearCutting,
    ExampleCategory.CadAndDesign,
    ExampleCategory.PeopleAndSimulation,
    ExampleCategory.Machines,
    ExampleCategory.Architecture
  ];

  public static final entries:ReadonlyArray<ExampleEntry> = [
    {
      id: "extrusion-frame",
      title: "Aluminium extrusion frame",
      description: ["Slot profiles, brackets and nuts", "with editable component recipes"],
      tag: "Editable project",
      category: ExampleCategory.CadAndDesign,
      kind: Project("manufacturing/machinekit/examples/extrusion-frame/materia.project.hxon")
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
      id: "flexspline-hobber",
      title: "Flexspline hobber",
      description: ["Six-axis precision hobbing machine", "with cast-in steel mounting inserts"],
      tag: "Editable project",
      category: ExampleCategory.GearCutting,
      kind: Project("machines/flexspline-hobber/materia.project.hxon")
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
      kind: DesignFile("aec/buildingkit/examples/warehouse-500.hxon")
    },
    {
      id: "plot-two-houses-warehouse",
      title: "Estate plot (2 houses + warehouse)",
      description: ["Multi-building site with terrain,", "truck access and combined SiteBudget"],
      tag: "Multi-building site",
      category: ExampleCategory.Architecture,
      kind: DesignFile("aec/buildingkit/examples/plot-two-houses-warehouse.hxon")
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
    if (ScenePaths.isPrebuilt(projectPath)) return std.fs.Path.of(projectPath).name();
    if (std.fs.Files.readText(projectPath) is Ok(text)) {
      switch ProjectReader.parse(projectPath, text) {
        case Ok(root) if (root.name.trim() != ""): return root.name;
        case _:
      }
    }
    final folder = std.fs.Path.of(projectPath).parent()?.name() ?? "";
    return folder != "" ? folder : projectPath;
  }

  public static function find(id:String):Null<ExampleEntry> {
    for (entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}
