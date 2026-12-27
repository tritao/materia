import MillFemReference.MillFrameRecord;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.milling.MillFrameLayout;
import machinekit.structural.fem.AssemblyFemExport.FemPartRecord;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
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
  public static inline final DIRECTORY = "manufacturing/machinekit/examples/bench-mill";

  public static function root():String {
    var path = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (!std.fs.Files.metadata(path + "/manufacturing/machinekit/examples/bench-mill").isOk()) {
      var parent = ({var _p = std.fs.Path.of(path).parent();
      _p?.toString() ?? "";
      });
      if (parent == path || parent.length == 0) throw "Run the FEM exporter inside the materia repository";
      path = parent;
    }
    return path;
  }

  public static function build(?casting:MillCastingDetails):{assembly:MachineAssembly, frame:BenchMillFrame} {
    var reference = new BenchMill(false, false);
    var frame = MillProject.smallFrame(casting);
    return {assembly: MillFramePreview.concept(reference, frame), frame: frame};
  }

  public static function state(assembly:MachineAssembly, x:Float, y:Float, z:Float):AssemblyState {
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var result = new AssemblyState(model.definition("mill-fem"));
    result.setJoint("xyStage/x", x);
    result.setJoint("xyStage/y", y);
    result.setJoint("zAxis/z", z);
    result.forwardKinematics();
    return result;
  }

  public static function datums(state:AssemblyState):MillFemDatums {
    var table = state.worldConnector("xyStage/table", "top");
    // Connector frames use mate conventions; their local Z is not the table's upward normal.
    var height = F.transformVector(state.worldPose("xyStage/table"), 0, 0, 50);
    return {
      toolTipMm: F.record(state.worldConnector("spindle/tool", "tip")),
      tableTopMm: F.record(table),
      workpieceReferenceMm: F.record(F.translation(table.x + height.x, table.y + height.y, table.z + height.z)),
      workpieceReferenceNote: "20 kg payload centre, assumed 50 mm above table; not a qualified cutting contact"
    };
  }

  public static function jointDirections(state:AssemblyState):Array<MillFemJointDirection> {
    var result:Array<MillFemJointDirection> = [];
    for (entry in [
      {joint: "xyStage/x", member: "xyStage/table"},
      {joint: "xyStage/y", member: "xyStage/table"},
      {joint: "zAxis/z", member: "spindle/tool"}
    ]) {
      var original = state.joint(entry.joint), before = state.worldPose(entry.member);
      var joint = state.definition.joints.filter(j -> j.id == entry.joint)[0];
      var lower = joint.limits.lower, upper = joint.limits.upper;
      if (lower == null || upper == null) throw 'FEM joint direction needs finite travel limits: ${entry.joint}';
      var delta = Math.min(0.1, (upper - lower) / 4) * (original < (lower + upper) / 2 ? 1 : -1);
      state.setJoint(entry.joint, original + delta);
      var after = state.worldPose(entry.member);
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
    var value = Float.parse(text.trim()).unwrapOr(Float.NaN);
    if (!Math.isFinite(value)) throw "FEM coordinate must be finite";
    return value;
  }

  static function command(root:String, args:Array<String>):String {
    var result = new std.process.Command("git").args(["-C", root].concat(args)).output().unwrap();
    if (!result.succeeded()) throw 'Cannot obtain FEM source provenance: git ${args[0]}';
    return result.stdoutText();
  }

  static function ensure(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) return;
    ensure(({var _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    }));
    std.fs.Files.createDirectory(path).unwrap();
  }

  static function sourceBuildProvenance(repository:String, folder:String):JsonValue {
    ensure(folder + "/provenance");
    var paths = [
      std.fs.Files.canonical(std.process.Environment.programPath().toString()).unwrap().toString(),
      std.fs.Files.canonical(std.process.Environment.executablePath().toString()).unwrap().toString()
    ];
    var reader = new std.process.Command("cat").arg(std.fs.Files.canonical("/proc/self/maps").unwrap().toString())
      .output().unwrap();
    if (!reader.succeeded()) throw "Cannot read loaded geometry-generation build identities";
    var mappings = reader.stdoutText();
    for (line in mappings.split("\n")) {
      var start = line.indexOf("/");
      if (start < 0) continue;
      var path = line.substr(start);
      if ((path.contains(".so") || path.contains(".hdll")) && !paths.contains(path)) paths.push(path);
    }
    var runtime = folder + "/provenance/runtime.json", file = folder + "/provenance/source-build.json";
    std.fs.Files.writeText(runtime, materia.project.CanonicalJson.write(paths)).unwrap();
    var result = new std.process.Command("python3")
      .args([repository + "/" + DIRECTORY + "/fem/provenance.py", repository, runtime, file]).output().unwrap();
    if (!result.succeeded()) throw 'Cannot capture source/build provenance: ${result.stdoutText()}';
    return cadkit.parametric.DocumentCodec.parseJsonValue(std.fs.Files.readText(file).unwrap());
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
    var zLayout = frame.zAxis;
    if (zLayout == null) throw "FEM export requires a Z axis layout";
    var referencePath = conceptPath ?? root() + "/" + DIRECTORY + "/build/mill-frame-concept.json";
    var referenceText = std.fs.Files.readText(referencePath).unwrap();
    var repository = root();
    ensure(folder);
    var manifestPath = folder + "/manifest.json";
    // A failed export must not leave a previous manifest referring to partly replaced files.
    if (std.fs.Files.metadata(manifestPath).isOk()) std.fs.Files.delete(manifestPath).unwrap();
    var exported = machinekit.structural.fem.AssemblyFemExport.bodies(assembly, state, folder, exportSolid);
    var parts = exported.parts,
      materials = exported.materials,
      totalMass = exported.totalMassKg,
      solidMass = exported.solidMassKg;
    var poses = assembly.solvedPoses(state),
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
          var casting = 'frame/${foundation.id}/casting', steel = 'frame/${foundation.id}/${insert.id}';
          var a = members.filter(m -> m.id == casting)[0], b = members.filter(m -> m.id == steel)[0];
          var poseA = poses.get(casting), poseB = poses.get(steel);
          if (poseA == null || poseB == null) throw 'Missing FEM pose for $casting or $steel';
          var overlap = cache.overlap(a.component, poseA, b.component, poseB);
          if (overlap > 1e-3) throw 'FEM casting/insert overlap at $steel: $overlap mm3';
          interfaces.push(cadkit.parametric.DocumentCodec.toJsonValue({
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
        var corner = side + end, base = 'frame/base/column$corner', column = 'frame/column/foot$corner';
        interfaces.push(cadkit.parametric.DocumentCodec.toJsonValue({
          kind: "column-clamp",
          first: base,
          second: column,
          connection: "unassigned",
          datumMm: F.record(state.worldConnector(base, "top"))
        }));
        var foot = 'frame/levelingFoot$corner';
        supports.push({
          id: corner,
          member: foot,
          floorMm: F.record(state.worldConnector(foot, "floor")),
          seatMm: F.record(state.worldConnector('frame/base/foot$corner', "top")),
          restraint: "unassigned"
        });
      }
    }
    var guides:Array<{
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
        var block = cast(members.filter(m -> m.id == id)[0].component, machinekit.motion.LinearRailBlock);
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
    var identity:MillFemProvenance = capturedProvenance ?? {
      revision: command(repository, ["rev-parse", "HEAD"]).trim(),
      trackedDiffSha256: Sha256.digest(std.bytes.Bytes.ofString(command(repository,
        ["diff", "--binary", "HEAD", "--", "manufacturing/machinekit", "core/cadkit", "core/projectkit", "haxeon"])))
        .toHex(),
      exporterSha256: Sha256.digest(std.bytes.Bytes
        .ofString(std.fs.Files.readText(repository + "/" + DIRECTORY + "/MillFemExport.hx").unwrap())).toHex(),
      sourceBuild: sourceBuildProvenance(repository, folder)
    };
    var result = {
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(result), "  ") + "\n").unwrap();
    std.fs.Files.writeText(folder + "/mill-frame-concept.json", referenceText).unwrap();
    return {provenance: identity, parts: parts};
  }

  /** Isolated-column comparison shares the posed-body FEM exporter and solver path.
   * The foundation joint is deliberately outside this clamped-sole study. */
  static function columnTorsionPacket():Void {
    var frame = build().frame, layout = frame.layout;
    var folder = root() + "/" + DIRECTORY + "/build/fem/column-torsion";
    ensure(folder);
    var model = new AssemblyModel("mm");
    frame.column.addTo(model, "");
    var state = new AssemblyState(model.definition("column-torsion"));
    state.forwardKinematics();
    var exported = machinekit.structural.fem.AssemblyFemExport.bodies(frame.column,
      state,
      folder,
      id -> id == "casting");
    var part = exported.parts.filter(part -> part.id == "casting")[0];
    var packet = {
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(packet), "  ") + "\n").unwrap();
    println("Column torsion packet: " + folder + "/column.json");
  }

  /** Two explicit source radii; geometry and hole positions use the normal frame
   * factory and posed-body exporter. Only this study includes the sole pads so
   * clamp preload follows their actual source load path into the clamped sole. */
  static function columnFootPackets():Void {
    for (radius in [3.2, new MillCastingDetails().columnFootCornerRadiusMm]) {
      var details = new MillCastingDetails();
      details.columnFootCornerRadiusMm = radius;
      var frame = build(details).frame, layout = frame.layout;
      var folder = root() + "/" + DIRECTORY + "/build/fem/column-foot-corners/radius-" + radius;
      ensure(folder);
      var pads = frame.column.insertLocations().filter(row -> row.part.parameterToken("role")
        == (materia.casting.InsertSpec.InsertRole.ColumnMount:String));
      if (pads.length != 4) throw "Column corner study requires the four source sole pads";
      var padIds = pads.map(row -> row.id);
      var model = new AssemblyModel("mm");
      frame.column.addTo(model, "");
      var state = new AssemblyState(model.definition("column-foot-corners"));
      state.forwardKinematics();
      var exported = machinekit.structural.fem.AssemblyFemExport.bodies(frame.column,
        state,
        folder,
        id -> id == "casting" || padIds.contains(id));
      var source = exported.parts.filter(part -> part.id == "casting")[0];
      var clamps:Array<{
        memberId:String,
        holeId:String,
        thread:String,
        preloadN:Float,
        bearingPointMm:{x:Float, y:Float, z:Float},
        patchRadiusMm:Float
      }> = [];
      var head = machinekit.standard.SocketHeadCapScrew.catalog().get(details.columnAnchorThread.thread.designation);
      for (pad in pads) {
        var holes = pad.part.insertSpec().holes.filter(hole -> hole.thread == null
          && Math.abs(hole.diameter - details.columnAnchorThread.clearanceDiameter) < 1e-7);
        if (holes.length != 1) throw "Expected one source service clearance hole: " + pad.id;
        var body = exported.parts.filter(part -> part.id == pad.id)[0];
        var pose:Null<AssemblyFrame> = body.poseMm;
        if (pose == null) throw "Missing FEM pad pose: " + pad.id;
        var hole = F.compose(pose, holes[0].frame);
        clamps.push({
          memberId: pad.id,
          holeId: holes[0].id,
          thread: details.columnAnchorThread.thread.designation,
          preloadN: machinekit.design.ThreadedHolePolicy.assemblyPreloadN(details.columnAnchorThread.thread),
          bearingPointMm: {x: hole.x, y: hole.y, z: body.boundsMm.maxZ},
          patchRadiusMm: head.headDiameter / 2
        });
      }
      var packet = {source: source,
        pads: exported.parts.filter(part -> {
          var id:Null<String> = part.id;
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
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(packet), "  ") + "\n").unwrap();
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
    var mill = build();
    var zLayout = mill.frame.zAxis;
    if (zLayout == null) throw "FEM export requires a Z axis layout";
    var name = "center", x = 0.0, y = 0.0, z = zLayout.lower / 2;
    var verifyRepeat = false, poseMatrix = false;
    var args = std.process.Environment.arguments(), i = 0;
    while (i < args.length) {
      var flag = args[i++];
      if (i >= args.length) throw 'Missing value for $flag';
      var value = args[i++];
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
    var folder = root() + "/" + DIRECTORY + "/build/fem/" + name;
    if (poseMatrix) {
      ensure(folder);
      MillFramePreview.writeReport(mill.assembly, mill.frame, folder, false);
      var entries:Array<{id:String, x:Float, y:Float,
        z:Float}> = [{id: "center", x: 0.0, y: 0.0, z: zLayout.lower / 2}];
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
        var target = folder + "/" + entry.id;
        write(mill.assembly,
          mill.frame,
          state(mill.assembly, entry.x, entry.y, entry.z),
          target,
          null,
          folder + "/mill-frame-concept.json");
        println('FEM pose packet: $target/manifest.json');
      }
      std.fs.Files.writeText(folder + "/poses.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(entries), "  ") + "\n").unwrap();
      return;
    }
    var repeatPath = folder + "/repeat-verification.json";
    if (std.fs.Files.metadata(repeatPath).isOk()) std.fs.Files.delete(repeatPath).unwrap();
    var pose = state(mill.assembly, x, y, z);
    ensure(folder);
    MillFramePreview.writeReport(mill.assembly, mill.frame, folder, false, {x: x, y: y, z: z});
    var conceptPath = folder + "/mill-frame-concept.json";
    var result = write(mill.assembly, mill.frame, pose, folder, null, conceptPath);
    if (verifyRepeat) {
      var before = std.fs.Files.readText(folder + "/manifest.json").unwrap();
      std.fs.Files.writeText(folder + "/repeat-first-manifest.json", before).unwrap();
      // Both exports execute the same loaded build; preserve its captured identity
      // even if another session changes unrelated working-tree files meanwhile.
      result = write(mill.assembly, mill.frame, pose, folder, result.provenance, conceptPath);
      var after = std.fs.Files.readText(folder + "/manifest.json").unwrap();
      if (before
        != after) {
        throw "Repeat export changed: inspect source/build provenance and geometry before qualifying the packet";
      }
      std.fs.Files.writeText(repeatPath,
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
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
