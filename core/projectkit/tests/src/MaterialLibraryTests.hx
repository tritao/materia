import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.rejectsSheet;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyJointStop;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact;
import materia.sheetmetal.SheetDiagnosis;
import spatialkit.LengthUnit;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Length units, the material library, custom and sheet materials, and appearances. */
class MaterialLibraryTests {
  /** Length unit scales and names. */
  public static function lengthUnits():Void {
    near(LengthUnit.metresPerUnit("mm"), 0.001, "millimetres");
    near(LengthUnit.metresPerUnit("in"), 0.0254, "inches");
    check(LengthUnit.fromScale(0.01) == "cm", "scale to centimetres");
    rejects(() -> LengthUnit.metresPerUnit("feet"), "unsupported unit");
  }

  /** Library lookups, conductivity and the wire round trip. */
  public static function library():Void {
    check(MaterialLibrary.require("steel-c45").physical.density == 7850, "steel density");
    check(MaterialLibrary.fromSpec("steel C45") == "steel-c45", "material lookup");
    check(MaterialLibrary.require("steel-c45").physical.conductive == true
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("steel-c45")), "steel conducts");
    check(MaterialLibrary.require("copper").physical.density == 8960
      && MaterialLibrary.require("copper").physical.conductive == true, "copper conducts");
    check(MaterialLibrary.require("neutral").physical.conductive == null
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("neutral")),
      "unspecified material counts as conducting");
    for (id in ["phenolic", "ptfe", "eps", "xps", "rubber"]) {
      var mat = MaterialLibrary.require(id);
      check(mat.physical.conductive == false && MaterialLibrary.isInsulator(mat), '$id is an insulator');
    }
    check(MaterialLibrary.require("eps").physical.density == 20
      && MaterialLibrary.require("xps").physical.density == 35,
      "EPS and XPS nominal foam densities");
    check(MaterialLibrary.fromSpec("EPS") == "eps" && MaterialLibrary.fromSpec("XPS") == "xps"
      && MaterialLibrary.fromSpec("phenolic laminate") == "phenolic" && MaterialLibrary.fromSpec("PTFE") == "ptfe",
      "foam and insulator spec lookups");
    var foamEncoded = JsonWire.encode([MaterialLibrary.require("eps"), MaterialLibrary.require("copper")]);
    var foamDecoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(foamEncoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(foamDecoded.length == 2 && foamDecoded[0].physical.conductive == false
      && foamDecoded[1].physical.conductive == true, "material conductive flag survives typed wire round trip");
  }

  /** Custom, machined and sheet materials, and appearance presets. */
  public static function customMaterials():Void {
    rejects(() -> MaterialLibrary.require("unknown"), "unknown material");
    var custom:MaterialDef = {
      id: "custom-bronze",
      name: "Custom bronze",
      visual: {baseColor: [0.5, 0.3, 0.2], metallic: 0.7, roughness: 0.4},
      physical: {density: 8700.0, spec: "custom bronze", friction: 0.35}
    };
    function withCustom(?machining:materia.project.MaterialDef.MaterialMachining,
        ?mechanical:materia.project.MaterialDef.MaterialMechanical,
        ?sheet:materia.project.MaterialDef.MaterialSheet):MaterialDef return {
          id: custom.id,
          name: custom.name,
          visual: custom.visual,
          physical: custom.physical,
          machining: machining,
          mechanical: mechanical,
          sheet: sheet
        };
    MaterialLibrary.validateCustom([custom]);
    check(true, "valid custom material");
    rejects(() -> MaterialLibrary.validateCustom([custom, custom]), "duplicate custom material");
    var machined = MaterialLibrary.require("aluminium").machining;
    check(machined != null && machined.specificCuttingForce == 800, "6061 carries its assumed specific cutting force");
    rejects(() -> MaterialLibrary.validateCustom([withCustom({specificCuttingForce: -1})]),
      "negative specific cutting force");
    var sheetGrades = MaterialLibrary.sheetMaterials();
    check(sheetGrades.length == 2, "specific sheet grades have development defaults");
    check(MaterialLibrary.require("painted").mechanical == null, "visual steel does not infer a structural grade");
    var steel = MaterialLibrary.require("mild-steel");
    MaterialLibrary.validateSheetProperties(steel);
    var mechanical = steel.mechanical;
    if (mechanical == null) throw "missing steel properties";
    near(mechanical.uts, 400, "plan material A UTS in MPa");
    near(mechanical.youngs, 205000, "plan material A modulus in MPa");
    var aluminium = MaterialLibrary.require("aluminium-5052-h32");
    var aluminiumMechanical = aluminium.mechanical;
    if (aluminiumMechanical == null) throw "missing aluminium properties";
    near(aluminiumMechanical.yield, 193, "plan material B yield in MPa");
    var encoded = JsonWire.encode(sheetGrades);
    var decoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(encoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(decoded.length == 2, "typed material array round trip");
    var decodedSheet = decoded[0].sheet;
    if (decodedSheet == null) throw "missing decoded sheet defaults";
    near(decodedSheet.kFactorTable[1].k, 0.38, "typed sheet defaults round trip");
    check(decodedSheet.grain, "rolling-direction requirement round trip");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, {uts: 200, yield: 300, youngs: 70000})]),
      "sheet.invalid-mechanical-data");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 1, k: 0.4}, {ratio: 1, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    })]), "sheet.invalid-k-table");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 0, k: 0.6}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    })]), "sheet.invalid-k-table");
    rejects(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 0, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 2,
      grain: false
    })]), "default radius below minimum rejected");
    check(Appearances.same(Appearances.neutral(), null), "default appearance");
    check(Appearances.preset("rubber") != null, "appearance preset");
  }
}
