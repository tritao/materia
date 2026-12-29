import CadKit;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.component.PartRecordings;
import materia.machine.extrusion.ExtrusionMember;
import materia.machine.extrusion.ExtrusionMount;
import materia.machine.extrusion.SupplierHardware;
import std.fs.Files;

/** Independent fit checks against pinned supplier profile sections and original hardware CAD. */
class SupplierHardwareVerification {
  static function additional(report:Array<std.json.JsonValue>):Void {
    for (id in [SupplierHardware.NUT, SupplierHardware.CAP20, SupplierHardware.CAP2040]) {
      final info = SupplierHardware.info(id);
      final hardware = SupplierHardware(id,
        Files.readText("build/extrusion-supplier-research/" + info.cacheName + ".stp").unwrap());
      final raw = hardware.geometry();
      if (raw.solidCount() != 1) throw "Supplier hardware source must contain one solid";
      final sourceVolume = if (id == SupplierHardware.NUT) 279.067827841599 else if (id == SupplierHardware.CAP20)
        822.873446777195 else 1637.715780835747;
      if (Math.abs(raw.volume() - sourceVolume) > 1e-6) throw "Source hardware volume changed";
      if (hardware.kind == "nut") {
        final drill = PartRecordings.evaluate(b -> b.cylinderZ(1.64, -5, 1));
        final common = raw.intersect(drill);
        if (common.volume() > 1e-6) throw "Nut pilot bore is not on the declared screw axis";
        common.close();
        drill.close();
        final normalized =
          raw.placed(ExtrusionMount.location(AssemblyFrames.inverse(hardware.connector("mount").frame)));
        final extent = normalized.shape.bounds();
        final limits = hardware.longitudinalLimits();
        if (extent.get_min().get_z() < limits.minimum - 1e-7 || extent.get_max().get_z() > limits.maximum + 1e-7)
          throw "Nut end clearance understates source geometry";
        normalized.close();
      }
      if (CadKit.shapeValidChecked(raw.shape.borrowHandle()) == 0) throw "Invalid supplier source solid";
      final profiles = hardware.kind == "cap" ? [info.profile] : ["MOTEDIS-20x20-I5", "MOTEDIS-20x40-I5"];
      for (profile in profiles) {
        final member = ExtrusionMember(profile, 200);
        final stock = member.geometry();
        final specs:Array<materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate> = [];
        if (hardware.kind == "cap") {
          for (end in 0...2) {
            specs.push({
              parent: "rail",
              face: 0,
              slot: 0,
              distance: 0,
              end: end
            });
          }
        }
        else {
          for (face in 0...4) {
            for (slot in 0...member.section.slotCount(face)) {
              specs.push({
                parent: "rail",
                face: face,
                slot: slot,
                distance: 100
              });
            }
          }
        }
        for (spec in specs) {
          final pose = ExtrusionMount.placement(member, hardware, spec);
          final placed = raw.placed(ExtrusionMount.location(pose));
          final common = stock.intersect(placed);
          final overlap = common.volume();
          final expected = if (id == SupplierHardware.NUT) 0.858832891675 else if (id == SupplierHardware.CAP20)
            2.68911723745 else 7.21112047382;
          if (Math.abs(overlap - expected) > 1e-6) throw "Nominal press/spring overlap changed";
          if (hardware.kind == "nut") {
            final localContact = common.placed(ExtrusionMount.location(AssemblyFrames.inverse(pose)));
            // The entire stock overlap must be below the nut body, confined to the undeformed spring ball.
            if (localContact.shape.bounds().get_max().get_z() > -4.6 + 1e-6) throw "Nut body intersects the slot";
            localContact.close();
          } else {
            final b = placed.shape.bounds();
            final low = b.get_min();
            final high = b.get_max();
            final section = member.section;
            if (Math.abs((low.get_x() + high.get_x()) / 2) > 1e-6 || Math.abs((low.get_y() + high.get_y()) / 2) > 1e-6
              || Math.abs(high.get_x() - low.get_x() - section.width) > 1e-6
              || Math.abs(high.get_y() - low.get_y() - section.height) > 1e-6) {
              throw "Source cap does not center on the intended profile section";
            }
            if ((spec.end == 0 && Math.abs(low.get_z() + 2.5) > 1e-6)
              || (spec.end == 1 && Math.abs(high.get_z() - 202.5) > 1e-6)) {
              throw "Source cap seating rim is not on the cut end";
            }
          }
          common.close();
          placed.close();
          report.push(materia.project.CanonicalJson.toJsonValue({
            product: id,
            profile: profile,
            face: spec.face,
            slot: spec.slot,
            end: spec.end,
            collisionVolume: overlap,
            sourceVolume: raw.volume()
          }));
        }
        stock.close();
      }
      raw.close();
    }
  }

  static function main():Void {
    final text = Files.readText("build/extrusion-supplier-research/bracket-I5-20.stp").unwrap();
    final hardware = SupplierHardware(SupplierHardware.BRACKET, text);
    final raw = hardware.geometry();
    final report:Array<std.json.JsonValue> = [];
    additional(report);
    // M4 shank envelopes through both 3 mm walls must pass through the source screw windows.
    var window = PartRecordings.evaluate(b -> b.placeFrame(b.cylinderAlong(Vector(), Vector.Y(), 2, -1, 4),
      hardware.connector("mount").frame));
    var collision = raw.intersect(window);
    if (collision.volume() > 1e-6) throw "M4 screw does not clear the source mounting window";
    collision.close();
    window.close();
    window = PartRecordings.evaluate(b -> b.placeFrame(b.cylinderAlong(Vector(), Vector.Y(), 2, -1, 4),
      hardware.connector("cross-mount").frame));
    collision = raw.intersect(window);
    if (collision.volume() > 1e-6) throw "M4 screw does not clear the perpendicular mounting window";
    collision.close();
    window.close();
    if (raw.solidCount() != 1 || CadKit.shapeValidChecked(raw.shape.borrowHandle()) == 0)
      throw "Invalid hardware source solid";
    for (profile in ["MOTEDIS-20x20-I5", "MOTEDIS-20x40-I5"]) {
      final member = ExtrusionMember(profile, 200);
      final stock = member.geometry();
      for (face in 0...4) {
        for (slot in 0...member.section.slotCount(face)) {
          final spec:materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate = {
            parent: "rail",
            face: face,
            slot: slot,
            distance: 100
          };
          final pose = ExtrusionMount.placement(member, hardware, spec);
          final mounted = raw.placed(ExtrusionMount.location(pose));
          final common = stock.intersect(mounted);
          final volume = common.volume();
          final contact = common.shape.bounds();
          final contactMin = contact.get_min();
          final contactMax = contact.get_max();
          common.close();
          mounted.close();
          final station = member.section.slotFrame(face, slot, 100);
          final seated = AssemblyFrames.compose(pose, hardware.connector("mount").frame);
          if (Math.abs(seated.x - station.x) + Math.abs(seated.y - station.y) + Math.abs(seated.z - station.z) > 1e-7)
            throw "Source mounting frame did not seat on the slot station";
          if (Math.abs(volume - 0.021111843315) > 1e-6)
            throw 'Hardware intersects $profile face $face slot $slot by $volume mm3';
          report.push(materia.project.CanonicalJson.toJsonValue({
            product: hardware.productId,
            profile: profile,
            face: face,
            slot: slot,
            collisionVolume: volume,
            contactBounds: [
              contactMin.get_x(),
              contactMin.get_y(),
              contactMin.get_z(),
              contactMax.get_x(),
              contactMax.get_y(),
              contactMax.get_z()
            ],
            sourceVolume: raw.volume()
          }));
        }
      }
      stock.close();
    }
    final bounds = raw.shape.bounds();
    final min = bounds.get_min();
    final max = bounds.get_max();
    report.push(materia.project.CanonicalJson.toJsonValue({
      sourceBounds: [min.get_x(), min.get_y(), min.get_z(), max.get_x(), max.get_y(), max.get_z()],
      sha256: SupplierHardware.SHA256
    }));
    final inMount = raw.placed(ExtrusionMount.location(AssemblyFrames.inverse(hardware.connector("mount").frame)));
    final extent = inMount.shape.bounds();
    final low = extent.get_min();
    final high = extent.get_max();
    final limits = hardware.longitudinalLimits();
    if (low.get_z() < limits.minimum - 1e-7 || high.get_z() > limits.maximum + 1e-7)
      throw "Mount clearance limits understate the actual solid extent";
    inMount.close();
    raw.close();
    Files.writeText("build/extrusion-supplier-research/hardware-verification.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    println("Supplier hardware: four pinned solids, screw references, slot stations, cap ends and nominal interference verified");
  }
}
