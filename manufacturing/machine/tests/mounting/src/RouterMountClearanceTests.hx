import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;

/** Native checks of the study's continuous mount profiles against real router
 * members. Profiles omit production drilling: overlap is a blocked candidate,
 * not a claim that an approved detailed mount exists. Frozen CAD is untouched. */
class RouterMountClearanceTests {
  static function blank(b:Null<std.json.JsonValue>):Part {
    final minX = materia.casting.CastingRecordCodec.number(b, "minX");
    final maxX = materia.casting.CastingRecordCodec.number(b, "maxX");
    final minY = materia.casting.CastingRecordCodec.number(b, "minY");
    final maxY = materia.casting.CastingRecordCodec.number(b, "maxY");
    final minZ = materia.casting.CastingRecordCodec.number(b, "minZ");
    final maxZ = materia.casting.CastingRecordCodec.number(b, "maxZ");
    return PartRecordings.evaluate(doc -> doc.translate(doc.block(maxX - minX, maxY - minY, maxZ - minZ),
      (maxX + minX) / 2, (maxY + minY) / 2, (maxZ + minZ) / 2));
  }
  public static function main():Void {
    final input = std.process.Environment.variable("ROUTER_MOUNT_SCREEN");
    final output = std.process.Environment.variable("ROUTER_MOUNT_NATIVE");
    if (input == null || output == null) throw "Set absolute ROUTER_MOUNT_SCREEN and ROUTER_MOUNT_NATIVE paths";
    final plan = materia.cad.parametric.DocumentCodec.parseJsonObject(std.fs.Files.readText(input).unwrap());
    final rows:Array<std.json.JsonValue> = [];
    final beds = plan.array("beds");
    if (beds == null) throw "Router mount screen missing beds";
    for (bed in beds) {
      final bedMm = materia.casting.CastingRecordCodec.number(bed, "bedMm");
      final router = SheetRouter(SheetRouterSpec(bedMm));
      final state = AssemblyState(router.definition());
      final flags = bed.asObject()?.array("nativeChecksRequired");
      if (flags == null) throw "Router mount screen missing nativeChecksRequired";
      final candidates:Map<String, Part> = [];
      final validated:Map<String, Bool> = [];
      final cache = PosedParts();
      defer {
        for (p in candidates) p.close();
        cache.close();
      }
      for (flag in flags) {
        final fields = flag.asObject();
        final side = fields?.string("side");
        final candidate = fields?.string("candidate");
        final existingMember = fields?.string("existingMember");
        if (side == null || candidate == null || existingMember == null)
          throw "Router mount flag missing side, candidate, or existingMember";
        final key = side + "/" + candidate;
        if (!candidates.exists(key)) {
          candidates.set(key,
            blank(materia.casting.CastingRecordCodec.field(materia.casting.CastingRecordCodec
            .field(materia.casting.CastingRecordCodec.field(bed, "candidateBoxes"),
            side), candidate)));
        }
        final component = router.component(existingMember);
        if (!validated.exists(existingMember)) {
          if (!cache.local(component).valid()) throw 'Invalid existing solid $existingMember';
          validated.set(existingMember, true);
        }
        var minimum = Math.POSITIVE_INFINITY;
        var maximum = 0.0;
        var governing:Null<{x:Float, y:Float, z:Float}> = null;
        var checked = 0;
        for (x in [0.0, 800.0, 1600.0]) {
          for (y in [0.0, bedMm / 2.0, bedMm]) {
            for (z in [0.0, 200.0]) {
              state.setJoint("x", x);
              state.setJoint("y", y);
              state.setJoint("z", z);
              state.forwardKinematics();
              final placed = cache.posed(component, state.worldPose(existingMember));
              final target = candidates.get(key);
              final common = placed.intersect(target);
              final volume = common.volume();
              final gap = placed.distance(target);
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
        final result = {
          bedMm: bedMm,
          side: side,
          candidate: candidate,
          existingMember: existingMember,
          poses: checked,
          minimumGapMm: minimum,
          maximumIntersectionMm3: maximum,
          governingPoseMm: governing,
          disposition: if (maximum
            > 1e-6) "BLOCKED: continuous profile intersects native member; redesign proposal required"
            else if (minimum < 1e-5) "CONTACT: service/assembly allowance unresolved"
            else "CLEAR: native solid separates from continuous profile"
        };
        rows.push(materia.project.CanonicalJson.toJsonValue(result));
        println(materia.project.CanonicalJson.write(result));
        _ = std.io.Stdio.stdout().flush();
      }
    }
    std.fs.Files.writeText(output,
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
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
