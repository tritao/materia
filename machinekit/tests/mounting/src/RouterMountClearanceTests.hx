import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;

/** Native checks of the study's continuous mount profiles against real router
 * members. Profiles omit production drilling: overlap is a blocked candidate,
 * not a claim that an approved detailed mount exists. Frozen CAD is untouched. */
class RouterMountClearanceTests {
  static function blank(b:Dynamic):Part {
    var minX = materia.casting.CastingRecordCodec.number(b, "minX");
    var maxX = materia.casting.CastingRecordCodec.number(b, "maxX");
    var minY = materia.casting.CastingRecordCodec.number(b, "minY");
    var maxY = materia.casting.CastingRecordCodec.number(b, "maxY");
    var minZ = materia.casting.CastingRecordCodec.number(b, "minZ");
    var maxZ = materia.casting.CastingRecordCodec.number(b, "maxZ");
    var raw = Part.box(maxX - minX, maxY - minY, maxZ - minZ);
    var result = raw.translated(new Vector((maxX + minX) / 2, (maxY + minY) / 2, (maxZ + minZ) / 2));
    raw.close();
    return result;
  }
  public static function main():Void {
    var input = std.process.Environment.variable("ROUTER_MOUNT_SCREEN"),
      output = std.process.Environment.variable("ROUTER_MOUNT_NATIVE");
    if (input == null || output == null) throw "Set absolute ROUTER_MOUNT_SCREEN and ROUTER_MOUNT_NATIVE paths";
    var plan:Dynamic = cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(input).unwrap()),
      rows:Array<Dynamic> = [];
    var beds:Null<Array<Dynamic>> = plan.beds;
    if (beds == null) throw "Router mount screen missing beds";
    for (bed in beds) {
      var router = new SheetRouter(new SheetRouterSpec(bed.bedMm));
      var state = new AssemblyState(router.definition());
      var flags:Null<Array<Dynamic>> = bed.nativeChecksRequired;
      if (flags == null) throw "Router mount screen missing nativeChecksRequired";
      var candidates:Map<String, Part> = [], members:Map<String, Part> = [];
      defer {
        for (p in candidates) p.close();
        for (p in members) p.close();
      }
      for (flag in flags) {
        var side:Null<String> = flag.side,
          candidate:Null<String> = flag.candidate,
          existingMember:Null<String> = flag.existingMember;
        if (side == null || candidate == null || existingMember == null)
          throw "Router mount flag missing side, candidate, or existingMember";
        var key = side + "/" + candidate;
        if (!candidates.exists(key)) candidates.set(key,
          blank(materia.casting.CastingRecordCodec.field(materia.casting.CastingRecordCodec.field(bed.candidateBoxes,
          side), candidate)));
        if (!members.exists(existingMember)) {
          var body = router.component(existingMember).geometry();
          if (!body.valid()) throw 'Invalid existing solid $existingMember';
          members.set(existingMember, body);
        }
        var minimum = 1e100, maximum = 0.0, governing:Dynamic = null, checked = 0;
        for (x in [0.0, 800.0, 1600.0]) for (y in [0.0, bed.bedMm / 2.0, bed.bedMm * 1.0]) for (z in [0.0, 200.0]) {
          state.setJoint("x", x);
          state.setJoint("y", y);
          state.setJoint("z", z);
          state.forwardKinematics();
          var memberPart = members.get(existingMember);
          if (memberPart == null) throw 'Missing existing solid $existingMember';
          var placed = machinekit.assembly.PosedParts.moved(memberPart,
            state.worldPose(existingMember));
          var target = candidates.get(key), common = placed.intersect(target);
          var volume = common.volume(), gap = placed.distance(target);
          common.close();
          placed.close();
          checked++;
          if (!Math.isFinite(volume) || !Math.isFinite(gap)) throw "Non-finite native clearance";
          if (volume > maximum) {
            maximum = volume;
            governing = {x: x, y: y, z: z};
          }
          minimum = Math.min(minimum, gap);
        }
        var result = {
          bedMm: bed.bedMm,
          side: flag.side,
          candidate: flag.candidate,
          existingMember: flag.existingMember,
          poses: checked,
          minimumGapMm: minimum,
          maximumIntersectionMm3: maximum,
          governingPoseMm: governing,
          disposition: maximum
            > 1e-6 ? "BLOCKED: continuous profile intersects native member; redesign proposal required"
            : (minimum < 1e-5 ? "CONTACT: service/assembly allowance unresolved"
            : "CLEAR: native solid separates from continuous profile")
        };
        rows.push(result);
        println(materia.project.CanonicalJson.write(result));
        _ = std.io.Stdio.stdout().flush();
      }
    }
    std.fs.Files.writeText(output,
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        status: "Native profile/member check; detailed mount release remains open",
        sourceScreenSha256: std.crypto.Sha256.digest(std.bytes.Bytes.ofString(std.fs.Files.readText(input).unwrap()))
          .toHex(),
        rows: rows,
        limitations: [
          "Continuous candidate profiles omit detailed drilling and joints",
          "Frozen router geometry unchanged",
          "Service wrench and cassette withdrawal paths remain unqualified",
          "No structural solve or dynamic acceptance"
        ]
      }),
      "  ")).unwrap();
  }
}
