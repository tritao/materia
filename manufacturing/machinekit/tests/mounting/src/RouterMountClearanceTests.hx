import cadkit.modeling.AssemblyState;
import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;
import machinekit.component.PartRecordings;

/** Native checks of the study's continuous mount profiles against real router
 * members. Profiles omit production drilling: overlap is a blocked candidate,
 * not a claim that an approved detailed mount exists. Frozen CAD is untouched. */
class RouterMountClearanceTests {
  static function blank(b:Null<std.json.JsonValue>):Part {
    var minX = materia.casting.CastingRecordCodec.number(b, "minX");
    var maxX = materia.casting.CastingRecordCodec.number(b, "maxX");
    var minY = materia.casting.CastingRecordCodec.number(b, "minY");
    var maxY = materia.casting.CastingRecordCodec.number(b, "maxY");
    var minZ = materia.casting.CastingRecordCodec.number(b, "minZ");
    var maxZ = materia.casting.CastingRecordCodec.number(b, "maxZ");
    return PartRecordings.evaluate(doc -> doc.translate(doc.block(maxX - minX, maxY - minY, maxZ - minZ),
      (maxX + minX) / 2, (maxY + minY) / 2, (maxZ + minZ) / 2));
  }
  public static function main():Void {
    var input = std.process.Environment.variable("ROUTER_MOUNT_SCREEN"),
      output = std.process.Environment.variable("ROUTER_MOUNT_NATIVE");
    if (input == null || output == null) throw "Set absolute ROUTER_MOUNT_SCREEN and ROUTER_MOUNT_NATIVE paths";
    var plan = cadkit.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(input).unwrap()),
      rows:Array<std.json.JsonValue> = [];
    var beds = plan.array("beds");
    if (beds == null) throw "Router mount screen missing beds";
    for (bed in beds) {
      var bedMm = materia.casting.CastingRecordCodec.number(bed, "bedMm");
      var router = new SheetRouter(new SheetRouterSpec(bedMm));
      var state = new AssemblyState(router.definition());
      var flags = bed.asObject()?.array("nativeChecksRequired");
      if (flags == null) throw "Router mount screen missing nativeChecksRequired";
      var candidates:Map<String, Part> = [], validated:Map<String, Bool> = [], cache = new PosedParts();
      defer {
        for (p in candidates) p.close();
        cache.close();
      }
      for (flag in flags) {
        var fields = flag.asObject(),
          side = fields?.string("side"),
          candidate = fields?.string("candidate"),
          existingMember = fields?.string("existingMember");
        if (side == null || candidate == null || existingMember == null)
          throw "Router mount flag missing side, candidate, or existingMember";
        var key = side + "/" + candidate;
        if (!candidates.exists(key)) {
          candidates.set(key,
            blank(materia.casting.CastingRecordCodec.field(materia.casting.CastingRecordCodec
            .field(materia.casting.CastingRecordCodec.field(bed, "candidateBoxes"),
            side), candidate)));
        }
        var component = router.component(existingMember);
        if (!validated.exists(existingMember)) {
          if (!cache.local(component).valid()) throw 'Invalid existing solid $existingMember';
          validated.set(existingMember, true);
        }
        var minimum = Math.POSITIVE_INFINITY,
          maximum = 0.0,
          governing:Null<{x:Float, y:Float, z:Float}> = null,
          checked = 0;
        for (x in [0.0, 800.0, 1600.0]) {
          for (y in [0.0, bedMm / 2.0, bedMm]) {
            for (z in [0.0, 200.0]) {
              state.setJoint("x", x);
              state.setJoint("y", y);
              state.setJoint("z", z);
              state.forwardKinematics();
              var placed = cache.posed(component, state.worldPose(existingMember));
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
          }
        }
        var result = {
          bedMm: bedMm,
          side: side,
          candidate: candidate,
          existingMember: existingMember,
          poses: checked,
          minimumGapMm: minimum,
          maximumIntersectionMm3: maximum,
          governingPoseMm: governing,
          disposition: maximum
            > 1e-6 ? "BLOCKED: continuous profile intersects native member; redesign proposal required"
            : (minimum < 1e-5 ? "CONTACT: service/assembly allowance unresolved"
            : "CLEAR: native solid separates from continuous profile")
        };
        rows.push(materia.project.CanonicalJson.toJsonValue(result));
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
