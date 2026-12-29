import hobber.HobberMadePart;
import hobber.HobberMotorCradle;
import hobber.HobberSkeleton;
import hobber.HobberXCarriage;
import materia.assembly.AssemblyFrames as F;
import materia.machine.component.MachineComponent;
import materia.project.FileAccess;

/** A bolt's loaded patch: its centre in the module frame and its radius, mm. */
private typedef FemPatch = {
  var point:Array<Float>;
  var radius:Float;
}

/** Read-only export for the FEM checks (fem/hobber_fem.py): STEP of the four parts in their authored frame, their holes, and the masses and
    centres the loads need (servo group on the cradle, head on the A flange), all in the authored frame (work frame, z measured from HobberSkeleton.reference().nativeHobCentreZ).
    Usage: hl main.hl <output dir>. Nothing here changes the model. */
class HobberFemExport {
  static function r(v:Float, digits:Int = 4):Float {
    final f = Math.pow(10, digits);
    return Math.fround(v * f) / f;
  }

  /** One Y plate-path model; all coordinates are in the included module frame. */
  static function exportY(machine:FlexsplineHobber, dir:String):Void {
    final poses = machine.solvedPoses();
    final base = poses.get("Ymodule/base");
    if (base == null) throw "Missing Y base";
    final inverse = F.inverse(base);
    final parts:Array<Any> = [];
    for (role in ["base", "carriage"]) {
      final member = machine.components().filter(m -> m.id == "Ymodule/" + role)[0];
      final shape = member.component.geometry();
      shape.shape.exportStep(dir + "/Y-" + role + ".step");
      parts.push({name: role, volume: shape.volume(), holes: member.component.derivedRouteHoles()});
      shape.close();
    }
    function point(p:{x:Float, y:Float, z:Float}):Array<Float> {
      final v = F.transformPoint(inverse, p.x, p.y, p.z);
      return [v.x, v.y, v.z];
    }
    final held:Array<Array<Float>>= [], head:Array<FemPatch> = [], blocks:Array<FemPatch> = [];
    final derived = machine.derivedFasteners();
    if (derived == null) throw "Y FE needs derived interfaces";
    for (joint in derived.joints) {
      if (joint.clampedMember == "Ymodule/base"
        && joint.receivingMember == "swivel/output") {
        for (p in joint.worldHoles) held.push(point(p));
      }
      if (joint.clampedMember == "Ymodule/carriage") {
        final diameter = materia.machine.standard.SocketHeadCapScrew.catalog().get(joint.size).diameter;
        if (joint.receivingMember == "spindleSeat"
          || joint.receivingMember == "outboardCarrier") {
          for (p in joint.worldHoles) {
            head.push({
              point: point(p),
              radius: 1.5 * diameter
            });
          }
        }
        if (joint.receivingMember.startsWith("Ymodule/block")) {
          for (p in joint.worldHoles) {
            blocks.push({
              point: point(p),
              radius: 1.5 * diameter
            });
          }
        }
      }
    }
    final hobPose = poses.get("hob");
    if (hobPose == null) throw "Missing hob pose";
    final hob = F.compose(hobPose, machine.hob.connector("centre").frame);
    final s = machine.yModule.spec;
    final data = {
      parts: parts,
      held: held,
      head: head,
      blocks: blocks,
      hob: point({x: hob.x, y: hob.y, z: hob.z}),
      centre: s.centre,
      railStart: s.railStart(),
      railLength: s.railLength,
      wallWidth: s.wallWidth,
      railSpacing: s.railSpacing,
      riserCentres: [s.wallY(-1), s.wallY(1)],
      baseThickness: s.baseThickness,
      carriageBottom: s.carriageBottom()
    };
    FileAccess.writeText(dir + "/y-module.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(data), "  "));
    println("exported Y plate-path geometry and joint-derived boundary patches");
  }

  static function main() run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length < 1 || args.length > 2) throw "usage: hl main.hl <output dir>";
    final dir = args[0];
    FileAccess.createDirectory(dir);
    final machine = FlexsplineHobber();
    if (args.length == 2 && args[1] == "y-module") {
      exportY(machine, dir);
      return;
    }
    final poses = machine.solvedPoses();
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final seatZ = HobberSkeleton.reference().nativeHobCentreZ;
    final partList:Array<Any> = [];
    function requirePose(id:String) {
      final pose = poses.get(id);
      if (pose == null) throw "Missing pose for " + id;
      return pose;
    }
    function at(id:String, x:Float, y:Float, z:Float) return F.transformPoint(F.compose(back, requirePose(id)), x, y,
      z);
    function member(designation:String):MachineComponent {
      for (entry in machine.components()) {
        if (entry.component.designation == designation) return entry.component;
      }
      throw "no part " + designation;
    }
    for (design in ["GE-X-carriage", "GE-Z-saddle", "GE-spindle-seat", "GE-motor-cradle"]) {
      final part = member("HOBBER-" + design);
      final saddle = part as? HobberMadePart ?? throw Exception('Expected HobberMadePart for HOBBER-$design');
      final geo = saddle.geometry();
      var entryId = "";
      for (entry in machine.components()) {
        if (entry.component == part) entryId = entry.id;
      }
      final o = at(entryId, 0, 0, 0);
      final ax = at(entryId, 1, 0, 0);
      final ay = at(entryId, 0, 1, 0);
      final az = at(entryId, 0, 0, 1);
      final pose = {
        id: entryId,
        origin: [r(o.x), r(o.y), r(o.z - seatZ)],
        axes: [
          [r(ax.x - o.x, 6), r(ax.y - o.y, 6), r(ax.z - o.z, 6)],
          [r(ay.x - o.x, 6), r(ay.y - o.y, 6), r(ay.z - o.z, 6)],
          [r(az.x - o.x, 6), r(az.y - o.y, 6), r(az.z - o.z, 6)]
        ]
      };
      geo.shape.exportStep('$dir/$design.step');
      final props = saddle.massProperties();
      final holes = [for (h in saddle.holes()) {
        id: h.id,
        kind: h.kind,
        thread: h.thread,
        diameter: r(h.diameter),
        depth: r(h.depth),
        position: [for (v in h.position) r(v)],
        direction: [for (v in h.direction) r(v, 6)],
        slotLength: h.slotLength == null ? 0 : r(h.slotLength)
      }];
      partList.push({
        name: design,
        pose: pose,
        volume: geo.volume(),
        mass: props.mass,
        comLocal: [props.centreOfMass.x, props.centreOfMass.y, props.centreOfMass.z],
        holes: holes
      });
      geo.close();
      println("exported " + design);
    }
    // XC: export the actual separate members, including inherited drilling.
    // The solid FE must use these shapes rather than reconstructing an obsolete
    // integral rib carriage from nominal boxes.
    for (entry in machine.components()) {
      if (!entry.id.startsWith("Xrib-")) continue;
      final component = entry.component;
      final shape = component.geometry();
      shape.shape.exportStep('$dir/${entry.id}.step');
      final props = component.massProperties();
      final origin = at(entry.id, 0, 0, 0);
      final ax = at(entry.id, 1, 0, 0);
      final ay = at(entry.id, 0, 1, 0);
      final az = at(entry.id, 0, 0, 1);
      partList.push({
        name: entry.id,
        pose: {
          id: entry.id,
          origin: [r(origin.x), r(origin.y), r(origin.z - seatZ)],
          axes: [
            [r(ax.x - origin.x, 6), r(ax.y - origin.y, 6), r(ax.z - origin.z, 6)],
            [r(ay.x - origin.x, 6), r(ay.y - origin.y, 6), r(ay.z - origin.z, 6)],
            [r(az.x - origin.x, 6), r(az.y - origin.y, 6), r(az.z - origin.z, 6)]
          ]
        },
        volume: shape.volume(),
        mass: props.mass,
        comLocal: [props.centreOfMass.x, props.centreOfMass.y, props.centreOfMass.z],
        material: component.materialSpec(),
        recipeKey: component.bom.valuesKey,
        holes: component.derivedRouteHoles()
      });
      shape.close();
      println("exported " + entry.id);
    }
    // Component poses: where each part's authored frame lies in the work frame (to see the offset to the authored frame).
    // Servo group on the cradle: exactly the members and weights HobberFrameChecks.spindleDrive uses.
    final ids = ["spindle/motor", "spindle/motorShaft", "spindle/motorPulley", "spindle/motorEncoder", "motorCradle"];
    final servo = {
      mass: 0.0,
      x: 0.0,
      y: 0.0,
      z: 0.0
    };
    final members:Array<Any> = [];
    for (m in machine.components()) {
      if (!ids.contains(m.id)) continue;
      final weight = m.id == "motorCradle" ? 1.0 / 3 : 1.0;
      final props = m.component.massProperties();
      final p = at(m.id, props.centreOfMass.x, props.centreOfMass.y, props.centreOfMass.z);
      servo.mass += weight * props.mass;
      servo.x += weight * props.mass * p.x;
      servo.y += weight * props.mass * p.y;
      servo.z += weight * props.mass * (p.z - seatZ);
      members.push({id: m.id, mass: props.mass, weight: weight, com: [r(p.x), r(p.y), r(p.z - seatZ)]});
    }
    final cradle = member("HOBBER-GE-motor-cradle").massProperties();
    final cc = at("motorCradle", cradle.centreOfMass.x, cradle.centreOfMass.y, cradle.centreOfMass.z);
    final cradleData = {
      bolts: [for (b in HobberMotorCradle.cradleFloorBolts()) [b.x, b.y]],
      rest: HobberMotorCradle.cradleRest()
    };
    final servoData = {
      mass: servo.mass,
      com: [r(servo.x / servo.mass), r(servo.y / servo.mass), r(servo.z / servo.mass)],
      members: members,
      motorBody: {face: machine.spindle.motor.rating.bodyDiameter, length: machine.spindle.motor.rating.bodyLength},
      cradleComWork: [r(cc.x), r(cc.y), r(cc.z - seatZ)],
      cradleComAuthored: [r(cradle.centreOfMass.x), r(cradle.centreOfMass.y), r(cradle.centreOfMass.z)]
    };
    // Head on the A flange.
    final def = machine.definition();
    final turning = Map<String, Bool>();
    turning.set("swivel/output", true);
    var changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (turning.exists(j.parent) && !turning.exists(j.child)) {
          turning.set(j.child, true);
          changed = true;
        }
      }
    }
    var mass = 0.0;
    var mx = 0.0;
    var my = 0.0;
    var mz = 0.0;
    for (m in machine.components()) {
      if (turning.exists(m.id)) {
        final props = m.component.massProperties();
        final p = at(m.id, props.centreOfMass.x, props.centreOfMass.y, props.centreOfMass.z);
        mass += props.mass;
        mx += props.mass * p.x;
        my += props.mass * p.y;
        mz += props.mass * p.z;
      }
    }
    final tool = F.transformPoint(F.compose(back, F.compose(requirePose("hob"), machine.hob.connector("centre").frame)),
      0,
      0, 0);
    final headData = {
      mass: mass,
      com: [r(mx / mass), r(my / mass), r(mz / mass - seatZ)],
      outputFaceX: HobberSkeleton.reference().swivelNativeX,
      hob: [r(tool.x), r(tool.y), r(tool.z - seatZ)]
    };
    // Z moving mass (everything on the Z joint) for the saddle's inertial loads.
    final moving = Map<String, Bool>();
    moving.set("blockZLeft", true);
    changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (moving.exists(j.parent) && !moving.exists(j.child)) {
          moving.set(j.child, true);
          changed = true;
        }
      }
    }
    var zm = 0.0;
    var zx = 0.0;
    var zy = 0.0;
    var zz = 0.0;
    for (m in machine.components()) {
      if (moving.exists(m.id)) {
        final props = m.component.massProperties();
        final p = at(m.id, props.centreOfMass.x, props.centreOfMass.y, props.centreOfMass.z);
        zm += props.mass;
        zx += props.mass * p.x;
        zy += props.mass * p.y;
        zz += props.mass * p.z;
      }
    }
    final zMoving = {mass: zm, com: [r(zx / zm), r(zy / zm), r(zz / zm - seatZ)]};
    // Use the actual column steel contacts; no second footprint declaration.
    final footprints:Array<{x0:Float, x1:Float, y0:Float, y1:Float}>= [];
    var xmin = Math.POSITIVE_INFINITY;
    var xmax = Math.NEGATIVE_INFINITY;
    final toDeck = F.inverse(requirePose("Xbridge"));
    final cache = materia.machine.assembly.PosedParts();
    defer cache.close();
    for (entry in machine.components()) {
      if (entry.id.startsWith("column/")
        && (entry.component is materia.machine.structural.CastInsert)
        && entry.component.parameterToken("role") == "column-mount") {
        final placed = cache.posed(entry.component, F.compose(toDeck, requirePose(entry.id)));
        final box = materia.machine.assembly.PosedParts.boxOf(placed);
        placed.close();
        footprints.push({x0: r(box.minX, 6), x1: r(box.maxX, 6), y0: r(box.minY, 6), y1: r(box.maxY, 6)});
        xmin = Math.min(xmin, box.minX);
        xmax = Math.max(xmax, box.maxX);
      }
    }
    if (footprints.length == 0) throw "Carriage FE export needs column steel contacts";
    final columnSoleJoint = {
      contactCentreLocal: [r((xmin + xmax) / 2, 6), 0.0, HobberXCarriage.xCarriageTop(HobberSkeleton.reference())],
      deckThicknessMm: machine.skeleton.xCarriageThickness,
      contactFootprints: footprints
    };
    FileAccess.writeText('$dir/hobber-fem-export.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        parts: partList,
        cradle: cradleData,
        servo: servoData,
        head: headData,
        seatZ: seatZ,
        zMoving: zMoving,
        columnSoleJoint: columnSoleJoint
      }), "  "));
    println("wrote " + dir + "/hobber-fem-export.json");
  }
}
