package machines.web;

import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.PurePartComponent;

/** One embedded `.part.hxon` component entry belonging to a machine. */
struct EmbeddedPartEntry {
  public final id:String;
  public final source:String;
  public final version:String = "1.0.0";
}

/** One embedded `.assembly.hxon` sub-assembly component entry. */
struct EmbeddedSubAssemblyEntry {
  public final id:String;
  public final source:String;
  public final version:String = "1.0.0";
}

/** Complete embedded source bundle for one of the 20 ADR-006 machines. */
struct MachineCatalogEntry {
  public final id:String;
  public final title:String;
  public final category:String;
  public final projectSource:String;
  public final assemblySource:String;
  public final lockSource:String;
  public final parts:Array<EmbeddedPartEntry>;
  public final subAssemblies:Array<EmbeddedSubAssemblyEntry>;
}

/**
 * Pure-data embedded catalog of all 20 ADR-006 machines under `machines/`.
 *
 * All `.project.hxon`, `.assembly.hxon`, `.part.hxon`, and `materia.lock.hxon` files are
 * embedded at compile time via `Embed.text(...)`, enabling zero-filesystem execution on
 * both Host and browser/Node `--target wasm-gc`.
 */
class MachineCatalog {
  // Batch 1: Cartesian & Gantry (5)
  static final XYZ_PROJECT = Embed.text("../../../../xyz-stage/materia.project.hxon");
  static final XYZ_ASSEMBLY = Embed.text("../../../../xyz-stage/xyz-stage.assembly.hxon");
  static final XYZ_LOCK = Embed.text("../../../../xyz-stage/materia.lock.hxon");

  static final PICKER_PROJECT = Embed.text("../../../../gantry-picker/materia.project.hxon");
  static final PICKER_ASSEMBLY = Embed.text("../../../../gantry-picker/gantry-picker.assembly.hxon");
  static final PICKER_LOCK = Embed.text("../../../../gantry-picker/materia.lock.hxon");
  static final PICKER_EJECTOR_PART = Embed.text("../../../../gantry-picker/parts/vacuum-ejector.part.hxon");

  static final WELDER_PROJECT = Embed.text("../../../../gantry-welder/materia.project.hxon");
  static final WELDER_ASSEMBLY = Embed.text("../../../../gantry-welder/gantry-welder.assembly.hxon");
  static final WELDER_LOCK = Embed.text("../../../../gantry-welder/materia.lock.hxon");
  static final WELDER_PSU_PART = Embed.text("../../../../gantry-welder/parts/mig-power-source.part.hxon");
  static final WELDER_GAS_PART = Embed.text("../../../../gantry-welder/parts/gas-supply.part.hxon");

  static final COREXY_PROJECT = Embed.text("../../../../corexy/materia.project.hxon");
  static final COREXY_ASSEMBLY = Embed.text("../../../../corexy/corexy.assembly.hxon");
  static final COREXY_LOCK = Embed.text("../../../../corexy/materia.lock.hxon");

  static final CNC_PROJECT = Embed.text("../../../../cnc-router/materia.project.hxon");
  static final CNC_ASSEMBLY = Embed.text("../../../../cnc-router/cnc-router.assembly.hxon");
  static final CNC_LOCK = Embed.text("../../../../cnc-router/materia.lock.hxon");
  static final CNC_PLATE_PART = Embed.text("../../../../cnc-router/parts/nema-mount-plate.part.hxon");

  // Batch 2: Motion & Fabrication (4)
  static final FOAM_PROJECT = Embed.text("../../../../foam-cutter/materia.project.hxon");
  static final FOAM_ASSEMBLY = Embed.text("../../../../foam-cutter/foam-cutter.assembly.hxon");
  static final FOAM_LOCK = Embed.text("../../../../foam-cutter/materia.lock.hxon");

  static final PRINTER_PROJECT = Embed.text("../../../../printer/materia.project.hxon");
  static final PRINTER_ASSEMBLY = Embed.text("../../../../printer/printer.assembly.hxon");
  static final PRINTER_LOCK = Embed.text("../../../../printer/materia.lock.hxon");
  static final PRINTER_BED_PART = Embed.text("../../../../printer/parts/print-bed.part.hxon");

  static final MOBILE_PROJECT = Embed.text("../../../../mobile-base/materia.project.hxon");
  static final MOBILE_ASSEMBLY = Embed.text("../../../../mobile-base/mobile-base.assembly.hxon");
  static final MOBILE_LOCK = Embed.text("../../../../mobile-base/materia.lock.hxon");
  static final MOBILE_DECK_PART = Embed.text("../../../../mobile-base/parts/sensor-deck.part.hxon");

  static final SHEET_ROUTER_PROJECT = Embed.text("../../../../sheet-router/materia.project.hxon");
  static final SHEET_ROUTER_ASSEMBLY = Embed.text("../../../../sheet-router/sheet-router.assembly.hxon");
  static final SHEET_ROUTER_LOCK = Embed.text("../../../../sheet-router/materia.lock.hxon");
  static final SHEET_ROUTER_PLATE_PART = Embed.text("../../../../sheet-router/parts/spindle-carriage-plate.part.hxon");

  // Batch 3: Heavy Industrial (3)
  static final BENCH_MILL_PROJECT = Embed.text("../../../../bench-mill/materia.project.hxon");
  static final BENCH_MILL_ASSEMBLY = Embed.text("../../../../bench-mill/bench-mill.assembly.hxon");
  static final BENCH_MILL_LOCK = Embed.text("../../../../bench-mill/materia.lock.hxon");
  static final BENCH_MILL_BASE_PART = Embed.text("../../../../bench-mill/parts/mineral-cast-base.part.hxon");

  static final PRESS_BRAKE_PROJECT = Embed.text("../../../../press-brake/materia.project.hxon");
  static final PRESS_BRAKE_ASSEMBLY = Embed.text("../../../../press-brake/press-brake.assembly.hxon");
  static final PRESS_BRAKE_LOCK = Embed.text("../../../../press-brake/materia.lock.hxon");
  static final PRESS_BRAKE_FINGER_PART = Embed.text("../../../../press-brake/parts/backgauge-finger.part.hxon");

  static final CABINET_PROJECT = Embed.text("../../../../cabinet-assembly/materia.project.hxon");
  static final CABINET_ASSEMBLY = Embed.text("../../../../cabinet-assembly/cabinet-assembly.assembly.hxon");
  static final CABINET_LOCK = Embed.text("../../../../cabinet-assembly/materia.lock.hxon");
  static final CABINET_PANEL_PART = Embed.text("../../../../cabinet-assembly/parts/din-backpanel.part.hxon");

  // Batch 4: Robotics (4)
  static final ROBOT_ARM_PROJECT = Embed.text("../../../../robot-arm/materia.project.hxon");
  static final ROBOT_ARM_ASSEMBLY = Embed.text("../../../../robot-arm/robot-arm.assembly.hxon");
  static final ROBOT_ARM_LOCK = Embed.text("../../../../robot-arm/materia.lock.hxon");
  static final ROBOT_ARM_PEDESTAL_PART = Embed.text("../../../../robot-arm/parts/robot-pedestal.part.hxon");

  static final COBOT_ARM_PROJECT = Embed.text("../../../../cobot-arm/materia.project.hxon");
  static final COBOT_ARM_ASSEMBLY = Embed.text("../../../../cobot-arm/cobot-arm.assembly.hxon");
  static final COBOT_ARM_LOCK = Embed.text("../../../../cobot-arm/materia.lock.hxon");

  static final OVERHEAD_ARM_PROJECT = Embed.text("../../../../overhead-arm/materia.project.hxon");
  static final OVERHEAD_ARM_ASSEMBLY = Embed.text("../../../../overhead-arm/overhead-arm.assembly.hxon");
  static final OVERHEAD_ARM_LOCK = Embed.text("../../../../overhead-arm/materia.lock.hxon");
  static final OVERHEAD_ARM_PLATE_PART = Embed.text("../../../../overhead-arm/parts/overhead-mount-plate.part.hxon");

  static final TRACK_ARM_PROJECT = Embed.text("../../../../track-arm/materia.project.hxon");
  static final TRACK_ARM_ASSEMBLY = Embed.text("../../../../track-arm/track-arm.assembly.hxon");
  static final TRACK_ARM_LOCK = Embed.text("../../../../track-arm/materia.lock.hxon");
  static final TRACK_ARM_RISER_PART = Embed.text("../../../../track-arm/parts/track-riser-plate.part.hxon");

  // Batch 5: Workcells (4)
  static final ROBOT_WELDER_PROJECT = Embed.text("../../../../robot-welder/materia.project.hxon");
  static final ROBOT_WELDER_ASSEMBLY = Embed.text("../../../../robot-welder/robot-welder.assembly.hxon");
  static final ROBOT_WELDER_UNIT_ASSEMBLY =
    Embed.text("../../../../robot-welder/parts/welding-robot-unit.assembly.hxon");
  static final ROBOT_WELDER_LOCK = Embed.text("../../../../robot-welder/materia.lock.hxon");
  static final ROBOT_WELDER_PEDESTAL_PART = Embed.text("../../../../robot-welder/parts/welder-pedestal.part.hxon");
  static final ROBOT_WELDER_TORCH_PART = Embed.text("../../../../robot-welder/parts/mig-torch-eoat.part.hxon");

  static final SCREWDRIVER_PROJECT = Embed.text("../../../../robot-screwdriver/materia.project.hxon");
  static final SCREWDRIVER_ASSEMBLY = Embed.text("../../../../robot-screwdriver/robot-screwdriver.assembly.hxon");
  static final SCREWDRIVER_LOCK = Embed.text("../../../../robot-screwdriver/materia.lock.hxon");
  static final SCREWDRIVER_FEEDER_PART = Embed.text("../../../../robot-screwdriver/parts/screw-feeder-bowl.part.hxon");

  static final PICKING_PROJECT = Embed.text("../../../../picking-station/materia.project.hxon");
  static final PICKING_ASSEMBLY = Embed.text("../../../../picking-station/picking-station.assembly.hxon");
  static final PICKING_LOCK = Embed.text("../../../../picking-station/materia.lock.hxon");
  static final PICKING_TOTE_PART = Embed.text("../../../../picking-station/parts/picking-tote.part.hxon");

  static final TENDING_PROJECT = Embed.text("../../../../machine-tending/materia.project.hxon");
  static final TENDING_ASSEMBLY = Embed.text("../../../../machine-tending/machine-tending.assembly.hxon");
  static final TENDING_LOCK = Embed.text("../../../../machine-tending/materia.lock.hxon");
  static final TENDING_CNC_BASE_PART = Embed.text("../../../../machine-tending/parts/cnc-column-base.part.hxon");
  static final TENDING_DRAWER_PART = Embed.text("../../../../machine-tending/parts/tending-drawer-tray.part.hxon");

  /** All 20 ADR-006 machines in deterministic category order. */
  public static function all():Array<MachineCatalogEntry> {
    return [
      // Cartesian & Gantry (5)
      entry("xyz-stage", "Cartesian & Gantry", XYZ_PROJECT, XYZ_ASSEMBLY, XYZ_LOCK, [], []),
      entry("gantry-picker", "Cartesian & Gantry", PICKER_PROJECT, PICKER_ASSEMBLY, PICKER_LOCK,
        [new EmbeddedPartEntry("parts/vacuum-ejector", PICKER_EJECTOR_PART)], []),
      entry("gantry-welder", "Cartesian & Gantry", WELDER_PROJECT, WELDER_ASSEMBLY, WELDER_LOCK, [
        new EmbeddedPartEntry("parts/mig-power-source", WELDER_PSU_PART),
        new EmbeddedPartEntry("parts/gas-supply", WELDER_GAS_PART)
      ], []),
      entry("corexy", "Cartesian & Gantry", COREXY_PROJECT, COREXY_ASSEMBLY, COREXY_LOCK, [], []),
      entry("cnc-router", "Cartesian & Gantry", CNC_PROJECT, CNC_ASSEMBLY, CNC_LOCK,
        [new EmbeddedPartEntry("parts/nema-mount-plate", CNC_PLATE_PART)], []),
      // Motion & Fabrication (4)
      entry("foam-cutter", "Motion & Fabrication", FOAM_PROJECT, FOAM_ASSEMBLY, FOAM_LOCK, [], []),
      entry("printer", "Motion & Fabrication", PRINTER_PROJECT, PRINTER_ASSEMBLY, PRINTER_LOCK,
        [new EmbeddedPartEntry("project.printer.print-bed", PRINTER_BED_PART)], []),
      entry("mobile-base", "Motion & Fabrication", MOBILE_PROJECT, MOBILE_ASSEMBLY, MOBILE_LOCK,
        [new EmbeddedPartEntry("project.mobile-base.sensor-deck", MOBILE_DECK_PART)], []),
      entry("sheet-router", "Motion & Fabrication", SHEET_ROUTER_PROJECT, SHEET_ROUTER_ASSEMBLY, SHEET_ROUTER_LOCK,
        [new EmbeddedPartEntry("project.sheet-router.spindle-carriage-plate", SHEET_ROUTER_PLATE_PART)], []),
      // Heavy Industrial (3)
      entry("bench-mill", "Heavy Industrial", BENCH_MILL_PROJECT, BENCH_MILL_ASSEMBLY, BENCH_MILL_LOCK,
        [new EmbeddedPartEntry("machines.bench-mill.mineral-cast-base", BENCH_MILL_BASE_PART)], []),
      entry("press-brake", "Heavy Industrial", PRESS_BRAKE_PROJECT, PRESS_BRAKE_ASSEMBLY, PRESS_BRAKE_LOCK,
        [new EmbeddedPartEntry("machines.press-brake.backgauge-finger", PRESS_BRAKE_FINGER_PART)], []),
      entry("cabinet-assembly", "Heavy Industrial", CABINET_PROJECT, CABINET_ASSEMBLY, CABINET_LOCK,
        [new EmbeddedPartEntry("machines.cabinet-assembly.din-backpanel", CABINET_PANEL_PART)], []),
      // Robotics (4)
      entry("robot-arm", "Robotics", ROBOT_ARM_PROJECT, ROBOT_ARM_ASSEMBLY, ROBOT_ARM_LOCK,
        [new EmbeddedPartEntry("machines.robot-arm.robot-pedestal", ROBOT_ARM_PEDESTAL_PART)], []),
      entry("cobot-arm", "Robotics", COBOT_ARM_PROJECT, COBOT_ARM_ASSEMBLY, COBOT_ARM_LOCK, [], []),
      entry("overhead-arm", "Robotics", OVERHEAD_ARM_PROJECT, OVERHEAD_ARM_ASSEMBLY, OVERHEAD_ARM_LOCK,
        [new EmbeddedPartEntry("machines.overhead-arm.overhead-mount-plate", OVERHEAD_ARM_PLATE_PART)], []),
      entry("track-arm", "Robotics", TRACK_ARM_PROJECT, TRACK_ARM_ASSEMBLY, TRACK_ARM_LOCK,
        [new EmbeddedPartEntry("machines.track-arm.track-riser-plate", TRACK_ARM_RISER_PART)], []),
      // Workcells (4)
      entry("robot-welder", "Workcells", ROBOT_WELDER_PROJECT, ROBOT_WELDER_ASSEMBLY, ROBOT_WELDER_LOCK, [
        new EmbeddedPartEntry("machines.robot-welder.welder-pedestal", ROBOT_WELDER_PEDESTAL_PART),
        new EmbeddedPartEntry("machines.robot-welder.mig-torch-eoat", ROBOT_WELDER_TORCH_PART)
      ], [
        new EmbeddedSubAssemblyEntry("machines.robot-welder.welding-robot-unit", ROBOT_WELDER_UNIT_ASSEMBLY)
      ]),
      entry("robot-screwdriver", "Workcells", SCREWDRIVER_PROJECT, SCREWDRIVER_ASSEMBLY, SCREWDRIVER_LOCK,
        [new EmbeddedPartEntry("machines.robot-screwdriver.screw-feeder-bowl", SCREWDRIVER_FEEDER_PART)], []),
      entry("picking-station", "Workcells", PICKING_PROJECT, PICKING_ASSEMBLY, PICKING_LOCK,
        [new EmbeddedPartEntry("machines.picking-station.picking-tote", PICKING_TOTE_PART)], []),
      entry("machine-tending", "Workcells", TENDING_PROJECT, TENDING_ASSEMBLY, TENDING_LOCK, [
        new EmbeddedPartEntry("machines.machine-tending.cnc-column-base", TENDING_CNC_BASE_PART),
        new EmbeddedPartEntry("machines.machine-tending.tending-drawer-tray", TENDING_DRAWER_PART)
      ], [
        new EmbeddedSubAssemblyEntry("machines.robot-arm", ROBOT_ARM_ASSEMBLY)
      ])
    ];
  }

  /** Build one unified pure-data `ComponentRegistry` containing all 17 MachineKit blueprints, all embedded `.part.hxon` components, and all embedded sub-assemblies. */
  public static function buildRegistry():Result<ComponentRegistry, String> {
    final registry = new ComponentRegistry();
    _ = try MachineKitBlueprints.registerAll(registry);

    final registeredParts = new Map<String, Bool>();
    final machines = all();
    for (machine in machines) {
      for (part in machine.parts) {
        if (registeredParts.exists(part.id)) continue;
        registeredParts.set(part.id, true);
        final desc = try PurePartComponent.describe(part.id, part.source, part.version);
        _ = try registry.register(desc);
      }
    }

    final registeredSubs = new Map<String, Bool>();
    for (machine in machines) {
      for (sub in machine.subAssemblies) {
        if (registeredSubs.exists(sub.id)) continue;
        registeredSubs.set(sub.id, true);
        _ = try ComponentAssembly.registerSubAssembly(registry, sub.id, sub.version, sub.source);
      }
    }
    return Ok(registry);
  }

  static function entry(id:String, category:String, projectSource:String, assemblySource:String, lockSource:String,
      parts:Array<EmbeddedPartEntry>, subAssemblies:Array<EmbeddedSubAssemblyEntry>):MachineCatalogEntry {
    final title = switch ProjectReader.parse('machines/$id/materia.project.hxon', projectSource) {
      case Ok(project) if (project.name.trim() != ""): project.name.trim();
      default: id;
    };
    return new MachineCatalogEntry(id, title, category, projectSource, assemblySource, lockSource, parts,
      subAssemblies);
  }
}
