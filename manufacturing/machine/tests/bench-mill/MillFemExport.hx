import MillFemReference.MillFrameRecord;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.milling.MillFrameLayout;
import materia.machine.structural.fem.AssemblyFemExport.FemPartRecord;
import std.crypto.Sha256;
import std.json.JsonValue;

typedef MillFemDatums = {
  toolTipMm:MillFrameRecord,
  tableTopMm:MillFrameRecord,
  workpieceReferenceMm:MillFrameRecord,
  workpieceReferenceNote:String
}

/** World motion per millimetre of a joint's positive travel. */
typedef MillFemJointDirection = {
  joint:String,
  positiveDirectionWorld:{x:Float, y:Float, z:Float}
}

/** The source revision and loaded build a packet was exported from. */
typedef MillFemProvenance = {
  revision:String,
  trackedDiffSha256:String,
  exporterSha256:String,
  /** What fem/provenance.py captured, passed through to the manifest. */
  sourceBuild:JsonValue
}

/** Posed geometry and physical datums only: no mesh, contacts or structural solution. */
class MillFemExport {
  public static inline final DIRECTORY = "manufacturing/machine/tests/bench-mill";

  public static function root():String {
    var path = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (!std.fs.Files.metadata(path + "/manufacturing/machine/tests/bench-mill").isOk()) {
      final parent = ({final _p = std.fs.Path.of(path).parent();
      _p?.toString() ?? "";
      });
      if (parent == path || parent.length == 0) throw "Run the FEM exporter inside the materia repository";
      path = parent;
    }
    return path;
  }

  public static function build(?casting:MillCastingDetails):{assembly:MachineAssembly, frame:BenchMillFrame} {
    final reference = BenchMill(false, false);
    final frame = MillProject.smallFrame(casting);
    return {assembly: MillFramePreview.concept(reference, frame), frame: frame};
  }

  public static function state(assembly:MachineAssembly, x:Float, y:Float, z:Float):AssemblyState {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final result = AssemblyState(model.definition("mill-fem"));
    result.setJoint("xyStage/x", x);
    result.setJoint("xyStage/y", y);
    result.setJoint("zAxis/z", z);
    result.forwardKinematics();
    return result;
  }

  public static function datums(state:AssemblyState):MillFemDatums {
    final table = state.worldConnector("xyStage/table", "top");
    // Connector frames use mate conventions; their local Z is not the table's upward normal.
    final height = F.transformVector(state.worldPose("xyStage/table"), 0, 0, 50);
    return {
      toolTipMm: F.record(state.worldConnector("spindle/tool", "tip")),
      tableTopMm: F.record(table),
      workpieceReferenceMm: F.record(F.translation(table.x + height.x, table.y + height.y, table.z + height.z)),
      workpieceReferenceNote: "20 kg payload centre, assumed 50 mm above table; not a qualified cutting contact"
    };
  }

  public static function jointDirections(state:AssemblyState):Array<MillFemJointDirection> {
    final result:Array<MillFemJointDirection> = [];
    for (entry in [
      {joint: "xyStage/x", member: "xyStage/table"},
      {joint: "xyStage/y", member: "xyStage/table"},
      {joint: "zAxis/z", member: "spindle/tool"}
    ]) {
      final original = state.joint(entry.joint);
      final before = state.worldPose(entry.member);
      final joint = state.definition.joints.filter(j -> j.id == entry.joint)[0];
      final lower = joint.limits.lower;
      final upper = joint.limits.upper;
      if (lower == null || upper == null) throw 'FEM joint direction needs finite travel limits: ${entry.joint}';
      final delta = Math.min(0.1, (upper - lower) / 4) * (original < (lower + upper) / 2 ? 1 : -1);
      state.setJoint(entry.joint, original + delta);
      final after = state.worldPose(entry.member);
      state.setJoint(entry.joint, original);
      result.push({
        joint: entry.joint,
        positiveDirectionWorld: {
          x: (after.x - before.x) / delta,
          y: (after.y - before.y) / delta,
          z: (after.z - before.z) / delta
        }
      });
    }
    return result;
  }

  static function exportSolid(id:String):Bool return id.startsWith("frame/") || (switch id {
    case "xyStage/saddle" | "xyStage/table" | "zAxis/head" | "zAxis/carriage": true;
    default: false;
  });

  public static function coordinate(text:String):Float {
    if (!std.regex.Regex.compile("^[+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)([eE][+-]?[0-9]+)?$").unwrap().isMatch(text))
      throw "FEM coordinates must be numeric millimetres without a unit suffix";
    final value = Float.parse(text.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value)) throw "FEM coordinate must be finite";
    return value;
  }

  static function command(root:String, args:Array<String>):String {
    final result = std.process.Command("git").args(["-C", root].concat(args)).output().unwrap();
    if (!result.succeeded()) throw 'Cannot obtain FEM source provenance: git ${args[0]}';
    return result.stdoutText();
  }

  static function ensure(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) return;
    ensure(({final _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    }));
    std.fs.Files.createDirectory(path).unwrap();
  }

  static function sourceBuildProvenance(repository:String, folder:String):JsonValue {
    ensure(folder + "/provenance");
    final paths = [
      std.fs.Files.canonical(std.process.Environment.programPath().toString()).unwrap().toString(),
      std.fs.Files.canonical(std.process.Environment.executablePath().toString()).unwrap().toString()
    ];
    final reader = std.process.Command("cat").arg(std.fs.Files.canonical("/proc/self/maps").unwrap().toString())
      .output().unwrap();
    if (!reader.succeeded()) throw "Cannot read loaded geometry-generation build identities";
    final mappings = reader.stdoutText();
    for (line in mappings.split("\n")) {
      final start = line.indexOf("/");
      if (start < 0) continue;
      final path = line.substr(start);
      if ((path.contains(".so") || path.contains(".hdll")) && !paths.contains(path)) paths.push(path);
    }
    final runtime = folder + "/provenance/runtime.json";
    final file = folder + "/provenance/source-build.json";
    std.fs.Files.writeText(runtime, materia.project.CanonicalJson.write(paths)).unwrap();
    final result = std.process.Command("python3")
      .args([repository + "/" + DIRECTORY + "/fem/provenance.py", repository, runtime, file]).output().unwrap();
    if (!result.succeeded()) throw 'Cannot capture source/build provenance: ${result.stdoutText()}';
    return materia.cad.parametric.DocumentCodec.parseJsonValue(std.fs.Files.readText(file).unwrap());
  }

  public static function write(assembly:MachineAssembly,
      frame:BenchMillFrame,
      state:AssemblyState,
      folder:String,
      ?capturedProvenance:MillFemProvenance,
      ?conceptPath:String):{
        provenance:MillFemProvenance,
        parts:Array<FemPartRecord>
      } {
    final zLayout = frame.zAxis;
    if (zLayout == null) throw "FEM export requires a Z axis layout";
    final referencePath = conceptPath ?? root() + "/" + DIRECTORY + "/build/mill-frame-concept.json";
    final referenceText = std.fs.Files.readText(referencePath).unwrap();
    final repository = root();
    ensure(folder);
    final manifestPath = folder + "/manifest.json";
    // A failed export must not leave a previous manifest referring to partly replaced files.
    if (std.fs.Files.metadata(manifestPath).isOk()) std.fs.Files.delete(manifestPath).unwrap();
    final exported = materia.machine.structural.fem.AssemblyFemExport.bodies(assembly, state, folder, exportSolid);
    final parts = exported.parts,
      materials = exported.materials,
      totalMass = exported.totalMassKg,
      solidMass = exported.solidMassKg;
    final poses = assembly.solvedPoses(state),
      members = assembly.components(),
      interfaces:Array<JsonValue> = [],
      supports:Array<{
        id:String,
        member:String,
        floorMm:MillFrameRecord,
        seatMm:MillFrameRecord,
        restraint:String
      }> = [];
    PosedParts.scope(cache -> {
      for (foundation in [{id: "base",
        value: frame.base}, {id: "column", value: frame.column}]) {
        for (insert in foundation.value.insertLocations()) {
          final casting = 'frame/${foundation.id}/casting', steel = 'frame/${foundation.id}/${insert.id}';
          final a = members.filter(m -> m.id == casting)[0], b = members.filter(m -> m.id == steel)[0];
          final poseA = poses.get(casting), poseB = poses.get(steel);
          if (poseA == null || poseB == null) throw 'Missing FEM pose for $casting or $steel';
          final overlap = cache.overlap(a.component, poseA, b.component, poseB);
          if (overlap > 1e-3) throw 'FEM casting/insert overlap at $steel: $overlap mm3';
          interfaces.push(materia.cad.parametric.DocumentCodec.toJsonValue({
            kind: "cast-in",
            first: casting,
            second: steel,
            overlapMm3: overlap,
            connection: "unassigned",
            datumMm: F.record(state.worldConnector(steel, "top"))
          }));
        }
      }
    });
    for (side in ["Left", "Right"]) {
      for (end in ["Front", "Rear"]) {
        final corner = side + end, base = 'frame/base/column$corner', column = 'frame/column/foot$corner';
        interfaces.push(materia.cad.parametric.DocumentCodec.toJsonValue({
          kind: "column-clamp",
          first: base,
          second: column,
          connection: "unassigned",
          datumMm: F.record(state.worldConnector(base, "top"))
        }));
        final foot = 'frame/levelingFoot$corner';
        supports.push({
          id: corner,
          member: foot,
          floorMm: F.record(state.worldConnector(foot, "floor")),
          seatMm: F.record(state.worldConnector('frame/base/foot$corner', "top")),
          restraint: "unassigned"
        });
      }
    }
    final guides:Array<{
      axis:String,
      member:String,
      topMm:MillFrameRecord,
      stiffness:String,
      railWidthMm:Float,
      blockLengthMm:Float
    }> = [];
    for (group in [
      {axis: "x", ids: ["xyStage/blockX0", "xyStage/blockX1", "xyStage/blockX2", "xyStage/blockX3"]},
      {axis: "y", ids: ["xyStage/blockY0", "xyStage/blockY1", "xyStage/blockY2", "xyStage/blockY3"]},
      {
        axis: "z",
        ids: ["zAxis/blockLeftLower", "zAxis/blockLeftUpper", "zAxis/blockRightLower", "zAxis/blockRightUpper"]
      }
    ]) {
      for (id in group.ids) {
        final block = cast(members.filter(m -> m.id == id)[0].component, materia.machine.motion.LinearRailBlock);
        guides.push({
          axis: group.axis,
          member: id,
          topMm: F.record(state.worldConnector(id, "top")),
          stiffness: "unassigned",
          railWidthMm: block.spec.railWidth,
          blockLengthMm: block.spec.blockLength
        });
      }
    }
    materials.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final identity:MillFemProvenance = capturedProvenance ?? {
      revision: command(repository, ["rev-parse", "HEAD"]).trim(),
      trackedDiffSha256: Sha256.digest(std.bytes.Bytes.ofString(command(repository,
        ["diff", "--binary", "HEAD", "--", "manufacturing/machine", "cad", "core/project", "haxeon"])))
        .toHex(),
      exporterSha256: Sha256.digest(std.bytes.Bytes
        .ofString(std.fs.Files.readText(repository + "/" + DIRECTORY + "/MillFemExport.hx").unwrap())).toHex(),
      sourceBuild: sourceBuildProvenance(repository, folder)
    };
    final result = {
      schemaVersion: 1,
      status: "geometry packet; not solver-ready",
      geometryFrame: "world",
      poseApplication: "already-applied",
      units: {length: "mm", force: "N", mass: "kg", time: "s", modulus: "Pa", density: "kg/m3"},
      provenance: identity,
      jointsMm: {x: state.joint("xyStage/x"), y: state.joint("xyStage/y"), z: state.joint("zAxis/z")},
      jointDirections: jointDirections(state),
      parts: parts,
      materials: materials,
      interfaces: interfaces,
      supports: supports,
      guides: guides,
      frameLayout: {
        wall: frame.layout.wall,
        roof: frame.layout.roof,
        baseHeight: frame.layout.baseHeight,
        baseWidth: frame.layout.baseWidth,
        columnWidth: frame.layout.columnWidth,
        columnDepth: frame.layout.columnDepth,
        columnHeight: frame.layout.columnHeight,
        columnCentreY: frame.layout.columnCentreY,
        railPlane: frame.layout.railPlane,
        front: frame.layout.front,
        columnFront: frame.layout.columnFront,
        footPockets: frame.layout.footPockets,
        zChannelBack: zLayout.channelBack,
        yRailSpacing: frame.layout.yRailSpacing,
        seatWidth: frame.layout.seatWidth,
        insertThickness: frame.layout.insertThickness
      },
      conceptReference: {
        file: "mill-frame-concept.json",
        sha256: Sha256.digest(std.bytes.Bytes.ofString(referenceText)).toHex()
      },
      datums: datums(state),
      totalComponentMassKg: totalMass,
      solidMassKg: solidMass,
      castingMassKg: {base: frame.base.castingByWeight().kg, column: frame.column.castingByWeight().kg},
      studyEnvelope: {
        cuttingForcePerAxisN: 500,
        payloadKg: 20,
        payloadHeightMm: 50,
        accelerationMPerS2: 1,
        gravityMPerS2: 9.80665,
        cuttingContactAssigned: false
      },
      pending: [
        "mesh and elastic material inputs including Poisson ratio",
        "guide and drive load-path stiffness",
        "insert bonds and column clamp contact/preload",
        "foot/floor restraints",
        "cutting contact and workpiece attachment"
      ]
    };
    std.fs.Files.writeText(manifestPath,
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
    std.fs.Files.writeText(folder + "/mill-frame-concept.json", referenceText).unwrap();
    return {provenance: identity, parts: parts};
  }

  /** Isolated-column comparison shares the posed-body FEM exporter and solver path.
   * The foundation joint is deliberately outside this clamped-sole study. */
  static function columnTorsionPacket():Void {
    final frame = build().frame;
    final layout = frame.layout;
    final folder = root() + "/" + DIRECTORY + "/build/fem/column-torsion";
    ensure(folder);
    final model = AssemblyModel("mm");
    frame.column.addTo(model, "");
    final state = AssemblyState(model.definition("column-torsion"));
    state.forwardKinematics();
    final exported = materia.machine.structural.fem.AssemblyFemExport.bodies(frame.column,
      state,
      folder,
      id -> id == "casting");
    final part = exported.parts.filter(part -> part.id == "casting")[0];
    final packet = {
      source: part,
      sourceRevision: command(root(), ["rev-parse", "HEAD"]).trim(),
      plate: {
        widthMm: layout.columnWidth,
        thicknessMm: 6.0,
        lowerZMm: 150.0,
        upperZMm: layout.columnHeight,
        rearYMm: layout.columnDepth / 2,
        boltEdgeMm: 20.0,
        boltRows: 4,
        patchRadiusMm: 8.0
      },
      boundary: "sole clamped; rigid top diaphragm under unit Mz; rear plate connected at eight ideal rigid bolt patches",
      limitations: [
        "assumed elastic properties from frame-study.json",
        "ideal bolt-patch upper bound; no slip or preload qualification",
        "cast-in steel and anchors omitted from stiffness in both cases; their exact source voids remain",
        "source remains open pending physical joint evidence"
      ]
    };
    std.fs.Files.writeText(folder + "/column.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(packet), "  ") + "\n").unwrap();
    println("Column torsion packet: " + folder + "/column.json");
  }

  /** Two explicit source radii; geometry and hole positions use the normal frame
   * factory and posed-body exporter. Only this study includes the sole pads so
   * clamp preload follows their actual source load path into the clamped sole. */
  static function columnFootPackets():Void {
    for (radius in [3.2, MillCastingDetails().columnFootCornerRadiusMm]) {
      final details = MillCastingDetails();
      details.columnFootCornerRadiusMm = radius;
      final frame = build(details).frame;
      final layout = frame.layout;
      final folder = root() + "/" + DIRECTORY + "/build/fem/column-foot-corners/radius-" + radius;
      ensure(folder);
      final pads = frame.column.insertLocations().filter(row -> row.part.parameterToken("role")
        == (materia.casting.InsertSpec.InsertRole.ColumnMount:String));
      if (pads.length != 4) throw "Column corner study requires the four source sole pads";
      final padIds = pads.map(row -> row.id);
      final model = AssemblyModel("mm");
      frame.column.addTo(model, "");
      final state = AssemblyState(model.definition("column-foot-corners"));
      state.forwardKinematics();
      final exported = materia.machine.structural.fem.AssemblyFemExport.bodies(frame.column,
        state,
        folder,
        id -> id == "casting" || padIds.contains(id));
      final source = exported.parts.filter(part -> part.id == "casting")[0];
      final clamps:Array<{
        memberId:String,
        holeId:String,
        thread:String,
        preloadN:Float,
        bearingPointMm:{x:Float, y:Float, z:Float},
        patchRadiusMm:Float
      }> = [];
      final head =
        materia.machine.standard.SocketHeadCapScrew.catalog().get(details.columnAnchorThread.thread.designation);
      for (pad in pads) {
        final holes = pad.part.insertSpec().holes.filter(hole -> hole.thread == null
          && Math.abs(hole.diameter - details.columnAnchorThread.clearanceDiameter) < 1e-7);
        if (holes.length != 1) throw "Expected one source service clearance hole: " + pad.id;
        final body = exported.parts.filter(part -> part.id == pad.id)[0];
        final pose:Null<AssemblyFrame> = body.poseMm;
        if (pose == null) throw "Missing FEM pad pose: " + pad.id;
        final hole = F.compose(pose, holes[0].frame);
        clamps.push({
          memberId: pad.id,
          holeId: holes[0].id,
          thread: details.columnAnchorThread.thread.designation,
          preloadN: materia.machine.design.ThreadedHolePolicy.assemblyPreloadN(details.columnAnchorThread.thread),
          bearingPointMm: {x: hole.x, y: hole.y, z: body.boundsMm.maxZ},
          patchRadiusMm: head.headDiameter / 2
        });
      }
      final packet = {source: source,
        pads: exported.parts.filter(part -> {
          final id:Null<String> = part.id;
          if (id == null) throw "Missing FEM part id";
          padIds.contains(id);
        }),
          sourceRevision: command(root(), ["rev-parse", "HEAD"]).trim(),
          radiusMm: radius,
          sourcePoseMm: source.poseMm,
          stemHalfWidthMm: layout.columnWidth / 2,
          footHeightMm: MillFrameLayout.COLUMN_FOOT_HEIGHT,
          clamps: clamps,
          boundary: "sole clamped; bonded source sole pads; rigid bolt-head patches; top diaphragm under the frame-study bending force",
          limitations: [
            "same assumed elastic material inputs as the column torsion study",
            "ideal bonded pads and rigid bolt-head patches; no contact, slip, preload scatter or bond qualification",
            "other cast-in steel and anchors omitted from stiffness; their exact source voids remain",
            "no shrinkage, thermal-cycle or aggregate-scale/resin-rich-fillet model; conditional continuum comparison only"
          ]};
      std.fs.Files.writeText(folder + "/column.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(packet), "  ") + "\n").unwrap();
      println("Column foot corner packet: " + folder + "/column.json");
    }
  }

  public static function main():Void {
    if (std.process.Environment.arguments().contains("--column-foot-corners")) {
      columnFootPackets();
      return;
    }
    if (std.process.Environment.arguments().contains("--column-torsion")) {
      columnTorsionPacket();
      return;
    }
    final mill = build();
    final zLayout = mill.frame.zAxis;
    if (zLayout == null) throw "FEM export requires a Z axis layout";
    var name = "center";
    var x = 0.0;
    var y = 0.0;
    var z = zLayout.lower / 2;
    var verifyRepeat = false;
    var poseMatrix = false;
    final args = std.process.Environment.arguments();
    var i = 0;
    while (i < args.length) {
      final flag = args[i++];
      if (i >= args.length) throw 'Missing value for $flag';
      final value = args[i++];
      switch flag {
        case "--name":
          name = value;
        case "--x":
          x = coordinate(value);
        case "--y":
          y = coordinate(value);
        case "--z":
          z = coordinate(value);
        case "--pose-matrix":
          if (value != "true" && value != "false") throw "--pose-matrix requires true or false";
          poseMatrix = value == "true";
        case "--verify-repeat":
          if (value != "true" && value != "false") throw "--verify-repeat requires true or false";
          verifyRepeat = value == "true";
        default:
          throw 'Unknown FEM option $flag';
      }
    }
    if (!std.regex.Regex.compile("^[A-Za-z0-9_-]+$").unwrap().isMatch(name))
      throw "FEM packet name must contain letters, digits, underscores or hyphens";
    final folder = root() + "/" + DIRECTORY + "/build/fem/" + name;
    if (poseMatrix) {
      ensure(folder);
      MillFramePreview.writeReport(mill.assembly, mill.frame, folder, false);
      final entries:Array<{id:String, x:Float, y:Float,
        z:Float}> = [{
          id: "center",
          x: 0.0,
          y: 0.0,
          z: zLayout.lower / 2
        }];
      for (px in [-125.0, 125.0]) {
        for (py in [-80.0, 80.0]) {
          for (pz in [zLayout.lower, 0.0]) {
            entries.push({
              id: "x" + (px
                < 0 ? "minus" : "plus") + "_y" + (py < 0 ? "minus" : "plus") + "_z" + (pz < 0 ? "lower" : "upper"),
              x: px,
              y: py,
              z: pz
            });
          }
        }
      }
      for (entry in entries) {
        final target = folder + "/" + entry.id;
        write(mill.assembly,
          mill.frame,
          state(mill.assembly, entry.x, entry.y, entry.z),
          target,
          null,
          folder + "/mill-frame-concept.json");
        println('FEM pose packet: $target/manifest.json');
      }
      std.fs.Files.writeText(folder + "/poses.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(entries), "  ") + "\n").unwrap();
      return;
    }
    final repeatPath = folder + "/repeat-verification.json";
    if (std.fs.Files.metadata(repeatPath).isOk()) std.fs.Files.delete(repeatPath).unwrap();
    final pose = state(mill.assembly, x, y, z);
    ensure(folder);
    MillFramePreview.writeReport(mill.assembly, mill.frame, folder, false, {x: x, y: y, z: z});
    final conceptPath = folder + "/mill-frame-concept.json";
    var result = write(mill.assembly, mill.frame, pose, folder, null, conceptPath);
    if (verifyRepeat) {
      final before = std.fs.Files.readText(folder + "/manifest.json").unwrap();
      std.fs.Files.writeText(folder + "/repeat-first-manifest.json", before).unwrap();
      // Both exports execute the same loaded build; preserve its captured identity
      // even if another session changes unrelated working-tree files meanwhile.
      result = write(mill.assembly, mill.frame, pose, folder, result.provenance, conceptPath);
      final after = std.fs.Files.readText(folder + "/manifest.json").unwrap();
      if (before
        != after) {
        throw "Repeat export changed: inspect source/build provenance and geometry before qualifying the packet";
      }
      std.fs.Files.writeText(repeatPath,
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          passed: true,
          manifestSha256: Sha256.digest(std.bytes.Bytes.ofString(after)).toHex(),
          sourceRevision: result.provenance.revision,
          method: "Two exports from the same loaded build and posed assembly; complete manifest and STEP hashes identical"
        }),
        "  ") + "\n").unwrap();
      println("Complete manifest and STEP hash repeat verification passed");
    }
    println('FEM packet: $folder/manifest.json (${result.parts.length} components; no structural solution)');
  }
}
