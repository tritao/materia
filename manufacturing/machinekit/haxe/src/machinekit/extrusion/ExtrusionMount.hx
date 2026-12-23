package machinekit.extrusion;

import cadkit.modeling.AssemblyModel;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.JsonText;

/** A slot location in the parent profile's CAD frame; distances are millimetres from its start. */
typedef ExtrusionSlotMate = {
  var parent:String;
  /** Optional end attachment; absent for legacy slot mates. */
  @:optional var end:Int;
  var face:Int;
  var slot:Int;
  var distance:Float;
}

/** Validated functional slot attachment, also recorded as a standard fixed assembly joint. */
class ExtrusionMount {
  public static function frame(member:ExtrusionMember,
      accessory:ExtrusionAccessory,
      face:Int,
      slot:Int,
      distance:Float):AssemblyFrame {
    if (accessory.kind != "nut" && accessory.kind != "bracket") throw "Choose a slot nut or angle bracket to mount";
    if (member.section.series.id != accessory.series.id)
      throw 'Series ${accessory.series.id} does not fit ${member.section.series.id}';
    var profile = member.section, count = profile.slotCount(face);
    if (!profile.isOpen(face)) throw "That profile face is closed";
    var units = accessory.kind == "bracket" ? accessory.units : 1;
    if (slot < 0 || slot + units > count) throw "The accessory needs more adjacent slots on this face";
    var limits = accessory.longitudinalLimits(), minimum = limits.minimum, maximum = limits.maximum;
    if (!Math.isFinite(distance) || distance + minimum < -1e-7 || distance + maximum > member.length + 1e-7)
      throw "The accessory would extend past a cut end; move it along the slot";
    var result = profile.slotFrame(face, slot, distance);
    if (units == 2) {
      var delta = AssemblyFrames.transformVector(result, profile.series.grid / 2, 0, 0);
      return AssemblyFrames.translated(result, delta.x, delta.y, 0);
    }
    return result;
  }

  public static function addMate(model:AssemblyModel,
      member:ExtrusionMember,
      accessory:ExtrusionAccessory,
      child:String,
      spec:ExtrusionSlotMate):Void {
    var placement = ExtrusionMount.placement(member, accessory, spec);
    var name = "slot-mount:" + child;
    model.connector(spec.parent, name, AssemblyFrames.compose(placement, accessory.connector("mount").frame));
    model.mate(name, "fixed", spec.parent, name, child, "mount");
  }

  public static function placement(member:ExtrusionMember,
      accessory:ExtrusionAccessory,
      spec:ExtrusionSlotMate):AssemblyFrame {
    if (spec.end == null)
      return AssemblyFrames.compose(frame(member, accessory, spec.face, spec.slot, spec.distance),
        AssemblyFrames.inverse(accessory.connector("mount").frame));
    if (spec.end != 0 && spec.end != 1) throw "Choose the start or finish end";
    if (accessory.kind != "cap") throw "Choose an end cap";
    var cap = new ExtrusionProfile(accessory.profile);
    if (cap.series.id != member.section.series.id || cap.width != member.section.width
      || cap.height != member.section.height)
      throw "Choose the cap matching this profile section and series";
    if ((accessory is SupplierHardware) && member.section.spec.openFaces != 15)
      throw "Supplier cap locating tabs require an open-face profile";
    if (member.length < accessory.endPenetration()) throw "The profile is too short for the cap pegs";
    // The cap CAD origin is its end face: pegs extend along +Z into the stock.
    var canonical = spec.end == 0
      ? AssemblyFrames.identity()
      : new AssemblyFrame(0.0, 0.0, member.length, 0.0, 1.0, 0.0, 0.0);
    return AssemblyFrames.compose(AssemblyFrames.compose(canonical, AssemblyFrames.axial(0, 0, 0)),
      AssemblyFrames.inverse(accessory.connector("mount").frame));
  }

  public static function location(frame:AssemblyFrame):Location {
    var x = AssemblyFrames.transformVector(frame, 1, 0, 0), z = AssemblyFrames.transformVector(frame, 0, 0, 1);
    return new Location(new Plane(new Vector(frame.x, frame.y, frame.z), new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z)));
  }

  /** Local cutaway preview around the mounting station; no document or scene mutation. */
  public static function preview(member:ExtrusionMember,
      accessory:ExtrusionAccessory,
      spec:ExtrusionSlotMate):Part {
    var placement = ExtrusionMount.placement(member, accessory, spec);
    var half = Math.max(member.section.series.grid, member.section.series.undercut);
    var station = spec.end == null ? spec.distance : spec.end == 0 ? 0 : member.length;
    var start = Math.max(0, station - half), end = Math.min(member.length, station + half);
    return Solids.building([], owned -> {
      var section = member.section.geometry(end - start);
      owned.push(section);
      var sectionAt = section.translated(new Vector(0, 0, start));
      owned.push(sectionAt);
      section.close();
      var part = accessory.geometry();
      owned.push(part);
      var placed = part.placed(location(placement));
      owned.push(placed);
      part.close();
      return Solids.union([sectionAt, placed]);
    });
  }

  public static function encode(spec:ExtrusionSlotMate):String {
    validate(spec);
    return materia.project.CanonicalJson.write({
      version: 1,
      parent: spec.parent,
      face: spec.face,
      slot: spec.slot,
      distance: spec.distance,
      end: spec.end
    });
  }

  public static function decode(text:String):ExtrusionSlotMate {
    var value = JsonText.parse(text, "extrusion slot mate").asObject();
    var parent = value == null ? null : value.string("parent");
    var face = value == null ? null : value.int("face");
    var slot = value == null ? null : value.int("slot");
    if (value == null || value.int("version") != 1 || parent == null || face == null || slot == null)
      throw "Invalid extrusion slot mate";
    var distance = value.number("distance");
    if (distance == null) throw "Invalid slot distance";
    var endField = value.field("end");
    var hasEnd = endField != null && endField != std.json.JsonValue.Null;
    var end:Null<Int> = null;
    if (hasEnd) {
      end = value.int("end");
      if (end == null) throw "Invalid profile end";
    }
    var result:ExtrusionSlotMate = hasEnd
      ? {parent: parent, end: end, face: face, slot: slot, distance: distance}
      : {parent: parent, face: face, slot: slot, distance: distance};
    validate(result);
    return result;
  }

  static function validate(spec:ExtrusionSlotMate):Void {
    if (spec.end != null && spec.end != 0 && spec.end != 1) throw "Invalid profile end";
    if (spec.parent == null || spec.parent.trim() == "" || spec.face < 0 || spec.face > 3 || spec.slot < 0
      || !Math.isFinite(spec.distance) || spec.distance < 0) throw "Invalid extrusion slot mate";
  }
}
