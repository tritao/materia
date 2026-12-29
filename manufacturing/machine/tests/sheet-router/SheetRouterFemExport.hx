import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.DocumentCodec;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.structural.RectTube;
import materia.machine.structural.RectTubeMember;
import materia.machine.structural.fem.AssemblyFemExport;
import materia.material.MaterialLibrary;
import std.json.JsonValue;

/** Geometry-backed inputs for the explicitly reduced SR5 structural screen. */
class SheetRouterFemExport {
  static function modulus(value:Null<Float>, spec:String):Float {
    if (value != null && value > 0) return value / 1000000.0;
    if (spec.toLowerCase().contains("steel")) return 210000.0;
    if (spec.toLowerCase().contains("aluminium")) return 69000.0;
    throw "Missing FEM modulus: " + spec;
  }
  static function pointVector(v:materia.cad.modeling.Vector):Array<Float> return [v.x, v.y, v.z];
  static function vector(v:{x:Float, y:Float, z:Float}):Array<Float> return [v.x, v.y, v.z];
  static function origin(frame:AssemblyFrame):Array<Float> return [frame.x, frame.y, frame.z];
  public static function packet(machine:SheetRouter, folder:String):{
    parts:Array<materia.machine.structural.fem.AssemblyFemExport.FemPartRecord>,
    beams:Array<JsonValue>
  } {
    if (!std.fs.Files.metadata(folder).isOk()) std.fs.Files.createDirectory(folder).unwrap();
    final path = folder + "/manifest.json";
    if (std.fs.Files.metadata(path).isOk()) std.fs.Files.delete(path).unwrap();
    final state = AssemblyState(machine.definition());
    final spec = machine.routerSpec;
    state.setJoint("x", spec.workX / 2);
    state.setJoint("y", spec.workY / 2);
    state.setJoint("z", spec.travelZ);
    state.forwardKinematics();
    final selected = ["beam", "beamFootLeft", "beamFootRight", "xCarriage", "zCarriage", "spindleMount"];
    final exported = AssemblyFemExport.bodies(machine, state, folder, id -> selected.contains(id));
    final beams:Array<JsonValue> = [], plates:Array<JsonValue> = [];
    for (member in machine.components()) {
      final pose = state.worldPose(member.id), material = MaterialLibrary.require(member.component.materialId);
      if ((member.component is RectTubeMember)) {
        final tube = cast(member.component, RectTubeMember);
        beams.push(DocumentCodec.toJsonValue({
          id: member.id,
          startMm: vector(F.transformPoint(pose, 0, 0, 0)),
          endMm: vector(F.transformPoint(pose, 0, 0, tube.length)),
          sectionX: vector(F.transformVector(pose, 1, 0, 0)),
          widthMm: tube.profile.width,
          heightMm: tube.profile.height,
          wallMm: tube.profile.wall,
          youngsMPa: modulus(material.physical.youngsModulusPa, member.component.materialSpec()),
          densityKgPerMm3: material.physical.density / 1e9
        }));
      }
      if (selected.contains(member.id) && (member.component is GantryPlate)) {
        final plate = cast(member.component, GantryPlate);
        plates.push(DocumentCodec.toJsonValue({
          id: member.id,
          widthMm: plate.width,
          depthMm: plate.depth,
          thicknessMm: plate.height,
          ribDepthMm: (plate is materia.machine.gantry.GantryParts.GantryStiffenedPlate) ? cast(plate,
            materia.machine.gantry.GantryParts.GantryStiffenedPlate).ribDepth : 0,
          ribWidthMm: (plate is materia.machine.gantry.GantryParts.GantryStiffenedPlate) ? cast(plate,
            materia.machine.gantry.GantryParts.GantryStiffenedPlate).ribWidth : 0,
          ribThicknessMm: (plate is materia.machine.gantry.GantryParts.GantryStiffenedPlate) ? cast(plate,
            materia.machine.gantry.GantryParts.GantryStiffenedPlate).ribWall : 0,
          poseMm: F.record(pose),
          youngsMPa: modulus(material.physical.youngsModulusPa, member.component.materialSpec())
        }));
      }
    }
    for (member in machine.base.frame.analysisMembers()) {
      if (!(member.profile is RectTube)) throw "Router FEM expects RHS base stock";
      final profile = cast(member.profile, RectTube);
      final direction = member.end.subtract(member.start).normalized(),
        side = member.reference.cross(direction).normalized();
      beams.push(DocumentCodec.toJsonValue({
        id: "base/" + member.name,
        startMm: pointVector(member.start),
        endMm: pointVector(member.end),
        sectionX: pointVector(side),
        widthMm: profile.width,
        heightMm: profile.height,
        wallMm: profile.wall,
        youngsMPa: 210000.0,
        densityKgPerMm3: 7850.0 / 1e9
      }));
    }
    function blocks():Array<JsonValue> {
      final result:Array<JsonValue> = [];
      for (member in machine.components()) {
        if ((member.component is materia.machine.motion.LinearRailBlock)) {
          final axis = if (member.id.startsWith("blockX")) "x" else if (member.id.startsWith("blockY")) "y" else "z";
          result.push(DocumentCodec.toJsonValue({
            id: member.id,
            axis: axis,
            railPointMm: origin(state.worldConnector(member.id, "rail")),
            mountPointMm: origin(state.worldConnector(member.id, "top")),
            radialNPerMm: axis == "y" ? 539000.0 : 460000.0,
            lateralNPerMm: 100000.0,
            basis: "HIWIN HG20C/HG25C ZA radial rigidity, table 3.5; lateral 100 N/um remains assumed; no local rotational spring"
          }));
        }
      }
      return result;
    }
    function drives():Array<{id:String, pointMm:Array<Float>}> return [for (id in [
      "pinionX",
      "pinionYLeft",
      "pinionYRight",
      "screwZNut"
    ]) {
      id: id, pointMm: origin(state.worldPose(id))
    }];
    final poses:Array<JsonValue> = [];
    for (x in [0.0, spec.workX / 2, spec.workX]) {
      for (y in [0.0, spec.workY / 2, spec.workY]) {
        state.setJoint("x", x);
        state.setJoint("y", y);
        state.forwardKinematics();
        poses.push(DocumentCodec.toJsonValue({
          x: x,
          y: y,
          z: spec.travelZ,
          toolTipMm: origin(state.worldConnector("longestTool", "tip")),
          blockXMm: origin(state.worldPose("blockX")),
          blockZMm: origin(state.worldPose("blockZ")),
          blocks: blocks(),
          drives: drives(),
          spindleMountsMm: [for (mx in [-50.0, 50.0]) for (z in [110.0, 230.0])
            vector(F.transformPoint(state.worldPose("spindleMount"),
            mx,
            machine.spindle.n("diameter") / 2 + 18,
            z))]
        }));
      }
    }
    final supports:Array<{id:String, pointMm:Array<Float>}> = [];
    for (side in 0...2) {
      for (end in 0...4) {
        final id = 'foot${side}${end}';
        supports.push({id: id, pointMm: origin(state.worldPose(id))});
      }
    }
    final axes = [for (axis in ["x", "y", "z"]) SheetRouterSizing.report(machine, axis)];
    final result = {
      schemaVersion: 1,
      study: "sheet-router-sr5",
      status: "reduced structural screening; assumed interfaces",
      beamFootJointWelded: machine.spec.beamFootWelded,
      beamFootWeldLegMm: machine.spec.beamFootWelded ? 8 : 0,
      guideLayout: machine.spec.frontGuides,
      yBlockSpacing: machine.spec.yBlockSpacing,
      units: {length: "mm", force: "N", mass: "kg", youngsModulus: "MPa"},
      workY: spec.workY,
      parts: exported.parts,
      materials: exported.materials,
      totalMassKg: exported.totalMassKg,
      selectedBodies: selected,
      beams: beams,
      plates: plates,
      poses: poses,
      supports: supports,
      axes: axes,
      loadCases: {cuttingPerAxisN: 300, accelerationMPerS2: 3, gravityMPerS2: 9.80665},
      interfaces: {
        guideTranslationNPerMm: 100000.0,
        guideRotationNmmPerRad: 10000000.0,
        boltTranslationNPerMm: 1000000.0,
        boltRotationNmmPerRad: 1000000000.0,
        footVerticalNPerMm: 50000.0,
        note: "Spaced blocks use translational springs at exported rail/top connectors; no guessed block rotational stiffness. Radial source: HIWIN table 3.5 ZA. Lateral and bolted joints remain assumed."
      },
      limitations: [
        "Missing catalogue modulus uses assumed steel 210 GPa or aluminium 69 GPa; all Poisson ratios assumed 0.3",
        "Beam and plate strip idealisations exclude wall distortion, holes, weld/bolt stress and contact separation",
        "Spindle mount, tool, spindle bearings, vacuum bed and workpiece are rigid in the reduced load loop",
        "No damping, servo control, friction or pretension geometric stiffness; first modes are condensed estimates"
      ]
    };
    std.fs.Files.writeText(path,
      std.json.Json.print(DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
    return result;
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--fabrication")) {
      SheetRouterFabrication.main();
      return;
    }
    var root = std.process.Environment.variable("SHEET_ROUTER_FEM_OUTPUT");
    if (root == null) root = "build/sheet-router-sr6";
    if (!std.fs.Files.metadata(root).isOk()) std.fs.Files.createDirectory(root).unwrap();
    for (length in [2600.0, 3150.0]) {
      final result = packet(SheetRouter(SheetRouterSpec(length)), root + "/y" + length.toInt());
      println("SR5 packet: Y=" + length + "; " + result.parts.length + " components; " + result.beams.length
        + " stock members");
    }
  }
}
