import materia.cad.modeling.Part;
import materia.machine.control.power.CableHarness;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class CableHarnessCheck {
  static function require(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  /** `fields` with the field `name` set to `value`. */
  static function with(fields:JsonObject, name:String, value:JsonValue):JsonObject {
    require(fields.has(name), 'Cable plan has no "$name"');
    return JsonObject.of([for (field in fields) field.name == name ? JsonField(name, value) : field]);
  }

  /** `plan` with each object of its array `name` replaced by what `edit` makes of it and its index. */
  static function withEach(plan:JsonObject, name:String, edit:(item:JsonObject, index:Int) -> JsonObject):JsonObject {
    final items = plan.array(name);
    if (items == null) throw 'Cable plan has no "$name"';
    return with(plan, name, List([for (index in 0...items.length) {
      final item = items[index].asObject();
      if (item == null) throw 'Cable plan "$name" holds something other than objects';
      Object(edit(item, index));
    }]));
  }

  /** The point `value`, 20 mm higher. */
  static function raised(value:Null<JsonValue>):JsonValue {
    final point = value?.asList();
    if (point == null || point.length != 3) throw "Cable plan needs three-coordinate points";
    final z = point[2].asNumber();
    if (z == null) throw "Cable plan needs numeric points";
    return List([point[0], point[1], Number(z + 20)]);
  }

  static function raisedWire(wire:JsonObject):JsonObject {
    final route = wire.array("route");
    if (route == null) throw "Cable wire needs a route";
    return with(wire, "route", List([for (point in route) raised(point)]));
  }

  static function main() {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT";
    final directory = root + "/build/suppliers/lcsccable/example/";
    final text = std.fs.Files.readText(directory + "geometry.json").unwrap();
    final harness = CableHarness(text);
    final part = harness.geometry();
    defer part.close();
    require(part.valid(), "Invalid cable solids");
    require(part.solidCount() == 4, "Two wires and two housing envelopes expected");
    final expected = 2 * Math.PI * 0.7 * 0.7 * 200 + 2 * 7.3 * 7.75 * 5.7;
    require(Math.abs(part.volume() - expected) < 1e-5, "Cable volume mismatch");
    part.exportStep(directory + "harness.step");
    final roundtrip = Part(materia.cad.Shape.importStep(directory + "harness.step"));
    {
      defer roundtrip.close();
      require(roundtrip.valid() && roundtrip.solidCount() == 4, "STEP roundtrip failed");
      require(Math.abs(roundtrip.volume() - expected) < 1e-5, "STEP volume changed");
    }
    // Moving both connector and route endpoints must change geometry without changing volume.
    final plan = materia.cad.parametric.DocumentCodec.parseJsonObject(text);
    final moved = withEach(withEach(plan, "wires", (wire, _) -> raisedWire(wire)),
      "ends",
      (end, _) -> with(end, "origin", raised(end.field("origin"))));
    final shifted = CableHarness(materia.project.CanonicalJson.write(moved)).geometry();
    {
      defer shifted.close();
      require(shifted.valid() && Math.abs(shifted.volume() - expected) < 1e-5, "Placement changed cable volume");
      final before = part.shape.bounds();
      final after = shifted.shape.bounds();
      require(Math.abs(after.get_min().get_z() - before.get_min().get_z() - 20) < 1e-6,
        "Placement did not move bounds");
      require(Math.abs(after.get_max().get_z() - before.get_max().get_z() - 20) < 1e-6,
        "Placement did not move upper bounds");
    }
    final invalid = withEach(plan,
      "wires",
      (wire, index) -> index == 0 ? with(wire, "diameter_mm", Number(-1)) : wire);
    var rejected = false;
    try {
      CableHarness(materia.project.CanonicalJson.write(invalid));
    } catch (_:Exception) {
      rejected = true;
    }
    require(rejected, "Invalid wire diameter accepted");
    std.fs.Files.writeText(directory + "cad-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        valid: true,
        solids: 4,
        volume_mm3: part.volume(),
        step_roundtrip: true,
        placement_check: true,
        geometry_status: "nominal_envelopes",
        manufacturing_qualified: false
      }),
      "  ") + "\n").unwrap();
    println("Cable reference CAD: 4 valid solids; STEP roundtrip and placement checks passed");
  }
}
