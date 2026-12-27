import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import machinekit.facets.PneumaticFacet;
import machinekit.facets.WeldingFacet;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ProjectReader;
import projectkit.authoring.PurePartComponent;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

private typedef MachineFixture = {
  final name:String;
  final projectSource:String;
  final assemblySource:String;
  final lockSource:String;
  final parts:Array<{id:String, source:String}>;
  final expectedOccurrences:Int;
  final expectedMates:Int;
  final expectedConnections:Int;
  final expectedBomPartNumbers:Array<String>;
  final editOccurrence:String;
  final editParam:String;
  final editValue:Value;
}

/**
 * Pure-data Host + Wasm-GC configurator gate for the 5 Cartesian & Gantry machines in `machines/`.
 *
 * Has ZERO OCCT or native dependencies (`componentkit`, `machinekit-core`, `projectkit.authoring` ONLY).
 * Embeds the actual checked-in `.project.hxon`, `.assembly.hxon`, `.part.hxon`, and `materia.lock.hxon`
 * files so the exact same suite runs identically on Host and `--target wasm-gc`.
 */
class CartesianConfiguratorTests {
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

  static function fixtures():Array<MachineFixture> {
    return [
      {
        name: "xyz-stage",
        projectSource: XYZ_PROJECT,
        assemblySource: XYZ_ASSEMBLY,
        lockSource: XYZ_LOCK,
        parts: [],
        expectedOccurrences: 4,
        expectedMates: 3,
        expectedConnections: 2,
        expectedBomPartNumbers: [
          "MK-FRM-4040-600X500X400-FT-CB",
          "MK-LIN-BS-NEMA17-200",
          "MK-LIN-BS-NEMA17-150",
          "MK-LIN-BS-NEMA17-100",
          "MK-LIM-IND-NPN",
          "MK-CC-10X20",
          "MK-DRV-24V-3AX"
        ],
        editOccurrence: "x_stage",
        editParam: "position",
        editValue: Number(150.0, "length")
      },
      {
        name: "gantry-picker",
        projectSource: PICKER_PROJECT,
        assemblySource: PICKER_ASSEMBLY,
        lockSource: PICKER_LOCK,
        parts: [{id: "parts/vacuum-ejector", source: PICKER_EJECTOR_PART}],
        expectedOccurrences: 6,
        expectedMates: 5,
        expectedConnections: 3,
        expectedBomPartNumbers: [
          "MK-FRM-4040-1000X800X600-FT-CB",
          "MK-LIN-BLT-NEMA23-500",
          "MK-LIN-BLT-NEMA23-800",
          "MK-LIN-BLT-NEMA17-250",
          "MK-VAC-4X30-65KPA-FIX",
          "MK-PNEU-EJCT-65KPA",
          "MK-PNEU-TUBE-6MM",
          "MK-PNEU-FIT-G18-6",
          "MK-VAC-CUP-30-NBR"
        ],
        editOccurrence: "vacuum_head",
        editParam: "cupCount",
        editValue: Number(6.0, "")
      },
      {
        name: "gantry-welder",
        projectSource: WELDER_PROJECT,
        assemblySource: WELDER_ASSEMBLY,
        lockSource: WELDER_LOCK,
        parts: [
          {id: "parts/mig-power-source", source: WELDER_PSU_PART},
          {id: "parts/gas-supply", source: WELDER_GAS_PART}
        ],
        expectedOccurrences: 4,
        expectedMates: 1,
        expectedConnections: 2,
        expectedBomPartNumbers: [
          "MK-GWL-1200X1000X600-350A-INT",
          "MK-FRM-4040-900X600X760-FT-CB",
          "WLD-PSU-350A",
          "GAS-CYL-50L-ARCO2",
          "WLD-WIRE-ER70S6-1.2-15KG",
          "WLD-TIP-M6-1.2",
          "WLD-NOZ-350A"
        ],
        editOccurrence: "welder",
        editParam: "spanX",
        editValue: Number(1800.0, "length")
      },
      {
        name: "corexy",
        projectSource: COREXY_PROJECT,
        assemblySource: COREXY_ASSEMBLY,
        lockSource: COREXY_LOCK,
        parts: [],
        expectedOccurrences: 3,
        expectedMates: 2,
        expectedConnections: 2,
        expectedBomPartNumbers: [
          "MK-FRM-3030-460X460X420-FT-CB",
          "MK-CXY-GT26-20T-350X350",
          "MK-LIN-BS-NEMA17-150",
          "MK-BELT-GT2-6",
          "MK-PUL-GT2-20T-5",
          "MK-IDL-GT2-20T-5"
        ],
        editOccurrence: "xy_gantry",
        editParam: "headX",
        editValue: Number(260.0, "length")
      },
      {
        name: "cnc-router",
        projectSource: CNC_PROJECT,
        assemblySource: CNC_ASSEMBLY,
        lockSource: CNC_LOCK,
        parts: [{id: "parts/nema-mount-plate", source: CNC_PLATE_PART}],
        expectedOccurrences: 7,
        expectedMates: 7,
        expectedConnections: 3,
        expectedBomPartNumbers: [
          "MK-FRM-4040-800X1000X750-FT-CB",
          "MK-LIN-BS-NEMA23-700",
          "MK-LIN-BS-NEMA23-650",
          "MK-LIN-BS-NEMA23-200",
          "CNC-PLATE-NEMA23-110X90X18",
          "MK-SPD-2200W-ER20-WC-24K",
          "MK-DRAG-18X37",
          "MK-COL-ER20-SET13",
          "MK-VFD-2200W-220V"
        ],
        editOccurrence: "mount_plate",
        editParam: "thickness",
        editValue: Number(24.0, "length")
      }
    ];
  }

  static function findBomLine(bom:Array<BomLine>, partNumber:String):Null<BomLine> {
    for (line in bom) {
      if (line.partNumber == partNumber) return line;
    }
    return null;
  }

  static function testAllFiveMachinesPureDataLockfileBomAndEdits():Void {
    for (fx in fixtures()) {
      // 1. Validate materia.project.hxon
      final project = ProjectReader.parse("materia.project.hxon", fx.projectSource).unwrap();
      Expect.that(project.name.trim() != "");

      // 2. Build pure-data registry (MachineKitBlueprints + pure `.part.hxon` descriptors)
      final registry = new ComponentRegistry();
      MachineKitBlueprints.registerAll(registry).unwrap();
      for (part in fx.parts) {
        registry.register(PurePartComponent.describe(part.id, part.source, "1.0.0").unwrap()).unwrap();
      }

      // 3. Open & evaluate assembly
      final evaluated = ComponentAssembly.open(fx.assemblySource, registry).unwrap();
      if (evaluated.hasErrors()) {
        final msgs = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
        throw new Exception('${fx.name}: evaluation errors: ' + msgs.join("; "));
      }
      Expect.equal(evaluated.unresolved.length, 0);
      Expect.equal(evaluated.resolved.length, fx.expectedOccurrences);
      Expect.equal(evaluated.mates.length, fx.expectedMates);
      Expect.equal(evaluated.connections.length, fx.expectedConnections);

      // 4. Verify materia.lock.hxon == Pinned (clean == true)
      final lockVerify = ComponentLockfile.verify(evaluated, fx.lockSource).unwrap();
      if (!lockVerify.clean) {
        final findings = [for (f in lockVerify.findings) f.message].join("; ");
        throw new Exception('${fx.name}: lockfile verification failed: $findings');
      }

      // 5. Verify unified BOM contains expected components + consumables
      final bom = evaluated.billOfMaterials();
      for (pn in fx.expectedBomPartNumbers) {
        Expect.that(findBomLine(bom, pn) != null);
      }
      if (fx.name == "cnc-router") {
        // Shared variant twin Y stages aggregate to quantity 2.0 on the same SKU!
        Expect.equal(findBomLine(bom, "MK-LIN-BS-NEMA23-700")?.quantity ?? 0.0, 2.0);
        Expect.equal(evaluated.variants.length, 1);
      }
      if (fx.name == "gantry-picker") {
        final vacBp = evaluated.blueprint("vacuum_head");
        Expect.that(vacBp != null);
        if (vacBp != null) Expect.equal(PneumaticFacet.allFrom(vacBp).unwrap().length, 5);
      }
      if (fx.name == "gantry-welder") {
        final welderBp = evaluated.blueprint("welder");
        Expect.that(welderBp != null);
        if (welderBp != null) Expect.equal(WeldingFacet.allFrom(welderBp).unwrap().length, 2);
      }

      // 6. Verify parameter edit via ComponentAssembly.setInput updates target hash & preserves siblings
      final hashBefore = evaluated.hash(fx.editOccurrence) ?? "";
      Expect.equal(hashBefore.codePointCount(), 64);
      final editedSource = ComponentAssembly.setInput(fx.assemblySource, fx.editOccurrence, fx.editParam, fx.editValue)
        .unwrap();
      final editedEval = ComponentAssembly.open(editedSource, registry).unwrap();
      Expect.that(!editedEval.hasErrors());
      Expect.equal(editedEval.resolved.length, fx.expectedOccurrences);
      final hashAfter = editedEval.hash(fx.editOccurrence) ?? "";
      Expect.equal(hashAfter.codePointCount(), 64);
      Expect.that(hashAfter != hashBefore);

      // Edited assembly now cleanly flags BlueprintDrift against the original lockfile
      final driftedVerify = ComponentLockfile.verify(editedEval, fx.lockSource).unwrap();
      Expect.that(!driftedVerify.clean);
      Expect.that(driftedVerify.findingsOf(BlueprintDrift).length >= 1);
    }
  }

  static function main():Int {
    return TestRun.run([
      new TestCase("allFiveCartesianAndGantryMachinesPureDataLockfileBomAndEdits",
        testAllFiveMachinesPureDataLockfileBomAndEdits)
    ]);
  }
}
