import materia.machine.component.BomItem;

/** How a parts-list line will be sourced. */
enum abstract SourcingClass(String) to String {
  /** A purchased part with pinned supplier data in the repository. */
  var Pinned = "bought, supplier data pinned";
  /** A purchased part modelled from catalogue-class or assumed values; needs a named supplier and a quote. */
  var CatalogueClass = "bought, catalogue-class: name a supplier and quote";
  /** Standard fasteners and hardware. */
  var Hardware = "standard hardware";
  /** Made to our drawings: castings, plates, brackets. */
  var Made = "made to drawing: quote fabrication";
  /** The part's raw material, not machine hardware. */
  var Stock = "workpiece stock";
}

/** DT11 parts list for the drill-tap configuration: the model's bill of materials grouped by how each line is sourced,
 * plus the DT3 drive selections the model does not place yet. Quotes and the build-or-buy decision are the owner's.
 */
class DrillTapBom {
  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  /** Sourcing class by part-number family; an unknown family stops the list so nothing is silently dropped. */
  public static function classify(line:BomItem):SourcingClass {
    final p = line.partNumber;
    final type = line.typeId ?? "";
    switch type {
      case "machinekit.motion.hg-rail", "machinekit.motion.sfu-nut", "machinekit.motion.stepped-shaft",
        "machinekit.motion.sfs-nut",
        "machinekit.motion.sfs-drawing-screw": return Pinned;
      case "machinekit.example.drill-tap-tool", "machinekit.milling.bt30-cartridge-study",
        "machinekit.milling.spindle-servo-study",
        "machinekit.milling.indexer-part", "machinekit.milling.power-drawbar-study-part",
        "machinekit.milling.flat-end-mill",
        "machinekit.structural.leveling-foot", "machinekit.milling.z-counterbalance": return CatalogueClass;
      case "machinekit.milling.turret-part": return p.endsWith("-BRACKET") ? Made : CatalogueClass;
      case "machinekit.milling.direct-spindle-part": return p.endsWith("-ADAPTER") ? Made : CatalogueClass;
      case "machinekit.milling.cross-saddle", "machinekit.milling.cross-table", "machinekit.milling.z-bearing-plate",
        "machinekit.milling.z-carriage",
        "machinekit.milling.z-drive-adapter", "machinekit.milling.z-head", "machinekit.structural.cast-in-steel-insert",
        "machinekit.structural.mineral-casting", "machinekit.milling.x-drive-bracket",
        "machinekit.milling.z-motor-chair": return Made;
      case "machinekit.milling.panel": return Stock;
      // Catalogue guides are recipe rows keyed by profile and length (HIWIN HGR/HGH): a pinned supplier part.
      case "machinekit.motion.linear-rail", "machinekit.motion.linear-rail-block": return Pinned;
      // DT8's drive cabinet: the named EL7 amplifiers, an assumed cabinet and supply.
      case "machinekit.motion.motor-driver": return p.contains("LEADSHINE-") ? Pinned : CatalogueClass;
      // The rotary's worm set comes inside the bought unit, catalogue-class like the unit.
      case "machinekit.motion.gearbox": return CatalogueClass;
      case "machinekit.control.control-cabinet", "machinekit.power.three-phase-rectifier": return CatalogueClass;
      // DT3's counterbalance air: an assumed shop-air service unit, precision regulator, tee and hose.
      case "machinekit.pneumatic.air-supply", "machinekit.pneumatic.pressure-regulator",
        "machinekit.fluid.manifold": return CatalogueClass;
      default:
    }
    if (type.startsWith("machinekit.motion.hzmotion")) return Pinned;
    // Air hose is cut from the roll.
    if (p.startsWith("REF-PNEU-HOSE")) return Stock;
    for (prefix in [
      "ELM1",
      "ELM2",
      "HG",
      "HIWIN",
      "ZPP-",
      "HZ",
      "M60",
      "M80",
      "BK",
      "BF",
      "SFU",
      "VALLDER",
      "TS96",
      "AR155"
    ]) {
      if (p.startsWith(prefix)) return Pinned;
    }
    for (prefix in [
      "INDEXER-",
      "ASSUMED-",
      "DIRECT-BT30-",
      "TURRET-",
      "BT30-",
      "DRILL-TAP-TOOL-",
      "COUPLING-",
      "FLAT-END-MILL",
      "MILL-POWER-DRAWBAR",
      "DRAWBAR-",
      "SPINDLE-"
    ]) {
      if (p.startsWith(prefix)) return CatalogueClass;
    }
    for (prefix in [
      "ISO",
      "DIN",
      "SHCS",
      "M3",
      "M4",
      "M5",
      "M6",
      "M8",
      "M10",
      "M12",
      "WASHER",
      "NUT-",
      "SLOT-NUT",
      "SLIDE-IN"
    ]) {
      if (p.startsWith(prefix)) return Hardware;
    }
    for (prefix in ["MILL-", "CUSTOM-", "REFERENCE-HOUSING", "CASTING", "INSERT-"]) {
      if (p.startsWith(prefix))
        return Made;
    }
    throw 'Unclassified parts-list line ${line.partNumber}: ${line.description}';
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final a = DrillTapStudy.build(l);
    final lines = a.billOfMaterials().lines();
    final groups:Map<String, Array<BomItem>> = [];
    final unknown:Array<String> = [];
    for (line in lines) {
      try classify(line) catch (_:Exception) {
        final part = line.partNumber;
        var stop = part.startIndex();
        final end = part.endIndex();
        var count = 0;
        while (count < 70 && stop.isBefore(end)) {
          stop = part.indexAfter(stop);
          count++;
        }
        unknown.push(part.slice(part.startIndex(), stop) + " | type " + line.typeId
          + " | family " + line.familyId + " | process " + line.manufacturingProcess + " | " + line.description);
      }
      if (unknown.length > 0) {
        for (u in unknown) println("UNCLASSIFIED " + u);
        throw '${unknown.length} unclassified parts-list lines';
      }
    }
    for (line in lines) {
      final group:String = classify(line);
      var bucket = groups.get(group);
      if (bucket == null) {
        bucket = [];
        groups.set(group, bucket);
      }
      bucket.push(line);
    }
    for (group in [Pinned, CatalogueClass, Hardware, Made, Stock]) {
      final rows = groups.get(group) ?? [];
      var count = 0;
      for (r in rows) count += r.quantity;
      println('$group: ${rows.length} lines, $count parts');
    }
    check(lines.length > 0, "The drill-tap model has a parts list");
    // The DT3 screens agree with the drives the model places (DT3b).
    final drives = DrillTapAxisSizing.select(l, a);
    final selected:Array<{axis:String, screw:String, motor:String, supports:String}> = [];
    for (axis in drives) {
      final drive = DrillTapAxisSizing.chosenDrive(axis);
      final label = '${axis.axis}: a DT3 drive is selected';
      check(drive != null, label);
      if (drive == null) throw label;
      selected.push({
        axis: axis.axis,
        screw: drive.screw.screw,
        motor: drive.motor.motor,
        supports: "BK25 / BF25 (Vallder data pinned)"
      });
    }
    final placed = [l.xDrive.motor.designation, l.yDrive.motor.designation, l.capacity.zLayout().motor.designation];
    for (i in 0...3) {
      check(selected[i].motor == placed[i],
        'The placed ${drives[i].axis} servo is the screened one');
    }
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/parts-list.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT11 parts list from the model; quotes and the build-or-buy decision are open",
        groups: [for (group in [Pinned, CatalogueClass, Hardware, Made, Stock]) {
          sourcing: (group: String),
          lines: groups.get(group) ?? []
        }],
        driveSelections: selected,
        stillToQuote: [
          "spindle servo and drive (3.7 kW hollow shaft, 12k rpm)",
          "BT30 direct cartridge",
          "21-pocket turret and actuators",
          "180-class NC rotary with tailstock and pneumatic chuck",
          "SFS 31x32 ground C5 screws x3",
          "probe and tool setter",
          "MQL, way covers, enclosure",
          "EtherCAT drives and control cabinet"
        ]
      }), "  ")).unwrap();
    println('Drill-tap parts list: ${lines.length} lines, $assertions assertions');
  }
}
