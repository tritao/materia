import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.component.ComponentDetail;
import materia.machine.component.PartRecordings;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotArmLink;
import materia.machine.robotics.CobotClass;
import materia.machine.robotics.CobotJoint;
import materia.machine.robotics.CobotToolLink;
import materia.machine.robotics.CobotWristLink;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Independent DH arithmetic checks the mechanically assembled cobot flange across all four reach classes. */
class CobotArmChecks {
  static function near(a:Float, b:Float, label:String, tolerance:Float = 0.01):Void {
    if (!(Math.abs(a - b) <= tolerance)) throw '$label: expected $b, got $a';
  }

  public static function run():Void {
    final selected = [for (arg in std.process.Environment.arguments()) if (arg.startsWith("--class=")) arg];
    var matched = false;
    for (cls in [Reach500, Reach850, Reach900, Reach1300]) {
      if (selected.length == 0 || selected.contains("--class=" + '$cls')) {
        matched = true;
        PosedParts.scope(parts -> checkClass(cls, parts));
      }
    }
    if (!matched) throw "Unknown cobot class selection";
  }

  /** One class's DH, overlap, limit, torque and mass checks; its link geometry is built once in `parts` for all poses. */
  static function checkClass(cls:CobotClass, parts:PosedParts):Void {
    final arm = CobotArm(cls);
    println('${arm.reference.designation}: checking housing construction');
    _ = std.io.Stdio.stdout().flush();
    final model = AssemblyModel("mm");
    arm.addTo(model, "");
    final definition = model.definition("cobot-arm");
    final state = AssemblyState(definition);
    checkWristConstruction(arm, state, parts);
    checkArmConstruction(arm, state, parts);
    final rigidChecks:Map<String, Bool> = [];
    final poses = [
      [0.0, 0, 0, 0, 0, 0],
      arm.ready(),
      [0.2, -1, 0.8, -0.5, -0.7, 0.3],
      [-0.4, -0.8, 0.5, 0.6, -1.2, -0.2],
      [0.6, -1.4, 1.2, -0.4, -0.9, 0.1]
    ];
    final oppositeWrist = arm.ready();
    oppositeWrist[4] = Math.PI / 2;
    poses.push(oppositeWrist);
    final turnedWrist = oppositeWrist.copy();
    turnedWrist[3] = Math.PI / 2;
    poses.push(turnedWrist);
    final readyPose = arm.ready();
    final excursion = [0.12, 0.08, -0.1, 0.08, 0.1, -0.12];
    for (fraction in [-1.0, -0.5, 0.5, 1.0]) poses.push([for (i in 0...6) readyPose[i] + fraction * excursion[i]]);
    for (q in poses) {
      println('${arm.reference.designation}: checking pose $q');
      _ = std.io.Stdio.stdout().flush();
      for (i in 0...6) state.setJoint('j${i + 1}', q[i]);
      final expected = dh(arm, q);
      final actual = state.worldPose("toolFlange");
      near(actual.x, expected.x, "DH flange X");
      near(actual.y, expected.y, "DH flange Y");
      near(actual.z, expected.z, "DH flange Z");
      final a = AssemblyFrames.toRotationMatrix(actual);
      final b = AssemblyFrames.toRotationMatrix(expected);
      for (i in 0...9) near(a[i], b[i], "DH flange orientation", 1e-8);
      checkOverlap(arm, state, parts, rigidChecks);
    }
    for (i in 0...6) {
      final exported = [for (joint in definition.joints) if (joint.id == 'j${i + 1}') joint];
      if (exported.length != 1) throw "Cobot must export each joint exactly once";
      final lower = exported[0].limits.lower;
      final upper = exported[0].limits.upper;
      if (lower == null || upper == null) throw "Cobot must export finite mechanical joint limits";
      near(lower, -2 * Math.PI, "Exported lower joint limit", 1e-10);
      near(upper, 2 * Math.PI, "Exported upper joint limit", 1e-10);
    }
    final ready = arm.ready();
    for (i in 0...6) state.setJoint('j${i + 1}', ready[i]);
    checkOverlap(arm, state, parts, rigidChecks);
    for (i in 0...6) state.setJoint('j${i + 1}', 0);
    final shoulder = state.worldPose("joint2");
    final flange = state.worldPose("toolFlange");
    final dx = flange.x - shoulder.x;
    final dy = flange.y - shoulder.y;
    final dz = flange.z - shoulder.z;
    final reach = Math.sqrt(dx * dx + dy * dy + dz * dz);
    final length = Math.abs(arm.reference.a[1]) + Math.abs(arm.reference.a[2]);
    final offset = arm.reference.d[3] + arm.reference.d[5];
    near(reach,
      Math.sqrt(length * length + offset * offset + arm.reference.d[4] * arm.reference.d[4]),
      "DH-zero shoulder reference distance");
    final torques = arm.holdingTorques(state, arm.reference.payload);
    for (i in 0...6) {
      if (Math.abs(torques[i]) > arm.modules[i].outputRatedTorque)
        throw '${arm.reference.designation} joint ${i + 1} needs ${Math.abs(torques[i])} N m, exceeds ${arm.modules[i].outputRatedTorque} N m rated torque';
    }
    final mass = arm.armMass();
    final checkedMass = switch cls {
      case Reach500:
        14.471688223078141;
      case Reach850:
        22.130439422601416;
      case Reach900:
        36.343211560031065;
      case Reach1300:
        36.79045128655561;
    };
    if (!Math.isFinite(mass) || Math.abs(mass - checkedMass) > 0.02)
      throw '${arm.reference.designation} assembled mass $mass kg differs from its checked assumed assembly mass $checkedMass kg';
    if (definition.encoders == null || definition.encoders.length != 6) throw "Cobot needs six output encoders";
    println('${arm.reference.designation}: $mass kg assembled (published reference ${arm.reference.mass} kg), DH-zero shoulder distance $reach mm, holding N m $torques, DH FK and CAD overlap at ${poses.length} poses, exported limits passed');
  }

  /** Contacts and actual CAD section properties complement the overlap test:
   * empty space passes a collision check just as readily as a connected elbow.
   * Section stiffness is compared with the old neck; this is a geometry
   * regression, not a substitute for whole-elbow FEA or bearing selection.
   */
  static function checkWristConstruction(arm:CobotArm, state:AssemblyState, parts:PosedParts):Void {
    for (i in [0, 3, 4]) {
      if (!(arm.links[i] is CobotWristLink)) throw "Cobot wrist needs structural elbows";
      final elbow = cast(arm.links[i], CobotWristLink);
      final local = parts.local(elbow);
      var minimum = Math.POSITIVE_INFINITY;
      final gap = elbow.seat.z - elbow.output.diameter / 2;
      final oldRadius = Math.min(Math.max(12, elbow.input.diameter * 0.23), (gap - 4) * 0.8);
      final oldWall = Math.max(1, Math.min(2, oldRadius * 0.12));
      final oldInertia = Math.PI / 4 * (Math.pow(oldRadius, 4) - Math.pow(oldRadius - oldWall, 4));
      for (z in [CobotWristLink.HUB_DEPTH + 0.5, elbow.seat.z / 2, elbow.seat.z - CobotWristLink.HUB_DEPTH - 0.5]) {
        final thickness = 0.2;
        final half = 2 * elbow.output.diameter;
        final cutter = PartRecordings.evaluate(b -> b.boxBetween(-half, half, -half, half, z, z + thickness));
        final section = local.intersect(cutter);
        cutter.close();
        final mass = section.massProperties();
        section.close();
        if (!(mass.volume > 0)) throw "Wrist elbow has an empty load section";
        final tensor = mass.inertia;
        final lower = (tensor.xx + tensor.yy - Math.sqrt(Math.pow(tensor.xx - tensor.yy, 2)
          + 4 * tensor.xy * tensor.xy)) / 2;
        final inertia = lower / thickness - mass.volume * thickness / 12;
        minimum = Math.min(minimum, inertia);
      }
      if (!(minimum > 2 * oldInertia))
        throw '${arm.reference.designation} wrist elbow ${i + 1} section stiffness $minimum mm^4 must exceed twice the old neck $oldInertia mm^4';
      for (pair in [
        [i == 0 ? "shoulderRotor" : "wristRotor" + (i + 1), "link" + (i + 1)],
        ["link" + (i + 1), "joint" + (i + 2)]
      ]) {
        checkContact(arm, state, parts, pair[0], pair[1]);
      }
      final inputType = elbow.input.componentType();
      if (inputType == null) throw "Wrist input has no component type";
      final rebuilt = cast(inputType.create(elbow.input.values()), CobotJoint);
      if (rebuilt.wristRotor != elbow.input.wristRotor
        || rebuilt.wristStator != elbow.input.wristStator
        || rebuilt.geometryKey() != elbow.input.geometryKey()) {
        throw "Wrist interface must survive a saved module recipe";
      }
      println('${arm.reference.designation} elbow ${i + 1}: minimum sampled section $minimum mm^4 (old neck $oldInertia mm^4)');
    }
    if (!(arm.links[5] is CobotToolLink)) throw "Cobot tool flange needs an enclosed output housing";
    final terminal:CobotToolLink = arm.links[5];
    checkContact(arm, state, parts, "wristRotor6", "link6");
    checkContact(arm, state, parts, "link6", "toolFlange");
    final local = parts.local(terminal);
    final envelope = terminal.geometry(Envelope);
    final outside = local.subtract(envelope);
    envelope.close();
    final escapedVolume = outside.volume();
    outside.close();
    if (escapedVolume > 1e-3) throw "Tool housing preview must fit inside its collision envelope";
    var toolRejected = false;
    try CobotToolLink("TEST-COBOT-TOOL", arm.modules[5].length + arm.toolFlange.thickness,
      arm.modules[5], arm.toolFlange) catch (_:Exception) toolRejected = true;
    if (!toolRejected) throw "An undersized tool housing must fail before constructing geometry";
    var rejected = false;
    try CobotWristLink("TEST-COBOT-WRIST",
      arm.modules[4].length + arm.modules[5].diameter / 2,
      -Math.PI / 2,
      arm.modules[4],
      arm.modules[5]) catch (_:Exception) rejected = true;
    if (!rejected) throw "An undersized wrist layout must fail instead of shrinking its structural section";
  }

  static function checkArmConstruction(arm:CobotArm, state:AssemblyState, parts:PosedParts):Void {
    for (i in [1, 2]) {
      if (!(arm.links[i] is CobotArmLink)) throw "Long links need serviceable hollow housings";
      final link = cast(arm.links[i], CobotArmLink);
      final shell = parts.local(link);
      final envelope = link.geometry(Envelope);
      if (!shell.valid() || shell.solidCount() != 1) {
        envelope.close();
        throw "Arm housing must be one valid connected solid";
      }
      final escaped = shell.subtract(envelope);
      envelope.close();
      final escapedVolume = escaped.volume();
      escaped.close();
      if (escapedVolume > 1e-3) throw "Arm shell escapes its collision envelope";
      // A connected solid can still have open outer quadrants where two
      // hollow cylinders meet. Probe the expected wall at both hub bends.
      for (side in 0...2) {
        final radius = side == 0 ? link.inputRadius : link.outputRadius;
        final centre = side == 0 ? Vector(0, 0, CobotArmLink.CAP + radius) : Vector(link.seat.x,
          0,
          link.seat.z - CobotArmLink.CAP - radius);
        final sign = side == 0 ? 1.0 : -1.0;
        for (angle in [Math.PI / 6, Math.PI / 4, Math.PI / 3]) {
          final r = radius - CobotArmLink.WALL / 2;
          final point = centre.add(Vector(sign * r * Math.sin(angle), 0, sign * r * Math.cos(angle)));
          final gauge = PartRecordings.evaluate(b -> b.sphere(point, 0.35));
          final missing = gauge.subtract(shell);
          gauge.close();
          final missingVolume = missing.volume();
          missing.close();
          if (missingVolume > 1e-3) throw 'Arm link ${i + 1} hub bend $side has a missing outer wall';
        }
      }
      final duct = PartRecordings.evaluate(b -> b.cylinderAlong(link.bridgeStart, link.bridgeAxis,
        CobotArmLink.PORT_RADIUS - 0.3, 0, link.bridgeLength));
      var blocked = shell.intersect(duct);
      duct.close();
      var blockedVolume = blocked.volume();
      blocked.close();
      if (blockedVolume > 1e-3) throw "Arm cable duct must be continuous through the bridge";
      for (t in [0.15, 0.85]) {
        final p = link.bridgeStart.add(link.bridgeEnd.subtract(link.bridgeStart).scale(t));
        final gauge = PartRecordings.evaluate(b -> b.cylinderAlong(p.add(Vector(0, -link.inputRadius - 1, 0)),
          Vector.Y(), CobotArmLink.PORT_RADIUS - 0.3, 0, link.inputRadius + 1));
        blocked = shell.intersect(gauge);
        gauge.close();
        blockedVolume = blocked.volume();
        blocked.close();
        if (blockedVolume > 1e-3) throw "Cable entry port must open into the internal duct";
      }
      final access =
        PartRecordings.evaluate(b -> b.placeFrame(CobotArmLink.recordRoundedPlate(b, link.serviceLength - 20,
        link.serviceWidth - 20, CobotArmLink.WALL + 1, 1, -CobotArmLink.WALL - 0.5), link.serviceFrame));
      // The opening's centre can be reached from outside with the cover removed.
      blocked = shell.intersect(access);
      access.close();
      blockedVolume = blocked.volume();
      blocked.close();
      if (blockedVolume > 1e-3) throw "Service opening must remain clear";
      checkContact(arm, state, parts, 'link${i + 1}', 'linkGasket${i + 1}');
      checkContact(arm, state, parts, 'linkGasket${i + 1}', 'linkCover${i + 1}');
      checkContact(arm, state, parts, 'armRotor${i + 1}', 'link${i + 1}');
      checkContact(arm, state, parts, 'link${i + 1}', 'joint${i + 2}');
      println('${arm.reference.designation} link ${i + 1}: continuous 8.4 mm duct gauge, two cable ports and removable service cover passed');
      _ = std.io.Stdio.stdout().flush();
    }
  }

  static function checkContact(arm:CobotArm, state:AssemblyState, parts:PosedParts, first:String, second:String):Void {
    final a = parts.member(arm, state, "wrist", first);
    final b = parts.member(arm, state, "wrist", second);
    final joined = a.combine(b);
    a.close();
    b.close();
    final connected = joined.solidCount() == 1;
    joined.close();
    if (!connected) throw 'Wrist interface $first / $second must share a mounting face';
  }

  static function dh(arm:CobotArm, q:Array<Float>):AssemblyFrame {
    var result = AssemblyFrames.translation(0, 0, arm.baseFlange.thickness);
    for (i in 0...6) {
      final c = Math.cos(q[i]);
      final s = Math.sin(q[i]);
      final ca = Math.cos(arm.reference.alpha[i]);
      final sa = Math.sin(arm.reference.alpha[i]);
      final a = arm.reference.a[i];
      final d = arm.reference.d[i];
      result = AssemblyFrames.compose(result,
        AssemblyFrames.fromRotationMatrix(a * c, a * s, d, [c, -s * ca, s * sa, s, c * ca, -c * sa, 0, sa, ca]));
    }
    return result;
  }

  /**
   * No two links share volume. Pairs are tested with a boolean only when their boxes (each link's own box carried to its
   * pose, see `PosedParts.box`) are not `PosedParts.apart`, and each link is moved to its pose only for such a pair.
   */
  static function checkOverlap(arm:CobotArm, state:AssemblyState, parts:PosedParts,
      rigidChecks:Map<String, Bool>):Void {
    final entries = arm.components();
    final boxes:Array<PartBox> = [];
    final placed:Array<Null<Part>> = [];
    // Fixed-connected members have identical relative geometry at every pose.
    // Check each such pair once; pairs across moving joints are checked at every pose.
    final fixedParents:Map<String, String> = [];
    final roots:Array<String> = [];
    for (joint in state.definition.joints) {
      if (joint.type == materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed
        && joint.role == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) {
        fixedParents.set(joint.child,
          joint.parent);
      }
    }
    for (entry in entries) {
      var root = entry.id;
      while (fixedParents.exists(root)) root = fixedParents.get(root);
      roots.push(root);
      final local = parts.local(entry.component);
      if (!local.valid() || local.solidCount() != 1)
        throw '${arm.reference.designation}: ${entry.id} must be one valid solid';
      boxes.push(parts.box(entry.component, state.worldPose(entry.id)));
      placed.push(null);
    }
    function at(index:Int):Part {
      var part = placed[index];
      if (part == null) {
        part = parts.posed(entries[index].component, state.worldPose(entries[index].id));
        placed[index] = part;
      }
      return part;
    }
    try {
      for (i in 0...entries.length) {
        for (j in i + 1...entries.length) {
          final rigid = roots[i] == roots[j];
          final key = i + ":" + j;
          if (rigid && rigidChecks.exists(key)) continue;
          if (PosedParts.apart(boxes[i], boxes[j])) {
            if (rigid) rigidChecks.set(key, true);
            continue;
          }
          final common = at(i).intersect(at(j));
          final volume = common.volume();
          common.close();
          if (volume > 1e-3)
            throw '${arm.reference.designation}: ${entries[i].id} overlaps ${entries[j].id} by $volume mm³';
          if (rigid) rigidChecks.set(key, true);
        }
      }
    } catch (error:Exception) {
      PosedParts.closeAll([for (part in placed) if (part != null) part]);
      throw error;
    }
    PosedParts.closeAll([for (part in placed) if (part != null) part]);
  }
}
