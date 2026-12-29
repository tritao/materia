import hobber.HobberDrives;
import materia.assembly.AssemblyFrames as F;
import materia.project.FileAccess;

/** The continuous thrust an axis's drive keeps over its design demand. */
typedef HobberDriveMargin = {
  var axis:String;
  var movingMassKg:Float;
  var continuousThrustWith20PercentReserveN:Float;
  var designDemandN:Float;
  var thrustMarginN:Float;
  var passed:Bool;
  var basis:String;
}

class FlexsplineHobberLayoutReport {
  static function requirePose(poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>,
      id:String):materia.assembly.AssemblyRecord.AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw "Missing pose for " + id;
    return pose;
  }
  public static function sceneBounds(path:String) {
    final data = materia.project.SceneArtifact.decode(FileAccess.read(path));
    final definition = data.assemblyDefinition;
    if (definition == null) throw "scene definition required";
    final state =
      materia.cad.modeling.AssemblyState.fromModel(materia.cad.modeling.CompiledAssembly.takeOwnership(definition),
      data.assemblyState);
    state.forwardKinematics();
    var loX = Math.POSITIVE_INFINITY;
    var hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY;
    var hiY = Math.NEGATIVE_INFINITY;
    for (occurrence in definition.occurrences) {
      final matches = data.parts.filter(p -> p.id == occurrence.definition);
      if (matches.length == 0) continue;
      final mesh = matches[0];
      final pose = state.worldPose(occurrence.id);
      for (i in 0...mesh.vertexCount) {
        final p = F.transformPoint(pose,
          mesh.vertices.getDouble(i * 24),
          mesh.vertices.getDouble(i * 24 + 8),
          mesh.vertices.getDouble(i * 24 + 16));
        loX = Math.min(loX, p.x);
        hiX = Math.max(hiX, p.x);
        loY = Math.min(loY, p.y);
        hiY = Math.max(hiY, p.y);
      }
    }
    return {
      globalXmm: hiX - loX,
      globalYmm: hiY - loY,
      scope: "mesh bounds at exported pose, including electrical cabinet"
    };
  }
  /** Radial side view from actual posed solid envelopes; Y-offset parts are projected. */
  public static function writeSection(machine:FlexsplineHobber, path:String):Void {
    final poses = machine.solvedPoses();
    final cache = materia.machine.assembly.PosedParts();
    final work = F.inverse(hobber.HobberSkeleton.reference().workFrame());
    final hob = F.compose(work, F.compose(requirePose(poses, "hob"), machine.hob.connector("centre").frame));
    final lines = [
      '<svg xmlns="http://www.w3.org/2000/svg" width="1120" height="900" viewBox="0 0 1120 900">',
      '<rect width="1120" height="900" fill="white"/><g font-family="sans-serif" font-size="14" stroke-width="1.2">',
      '<text x="30" y="28">GE hobber — dimensioned radial section (schematic), mm</text>',
      '<text x="30" y="50">Central mounting section; Y-offset guides, spindle and hob projected. Not a manufacturing drawing.</text>'
    ];
    function px(x:Float):Float return 220 + 1.2 * x;
    function py(z:Float):Float return 580 - 1.05 * z;
    final ids = [
      "column/casting",
      "column/driveSeat",
      "Zplate",
      "railZLeft",
      "column/railLeft",
      "blockZLeft",
      "swivel/housing",
      "swivel/output",
      "Ymodule/base",
      "Ymodule/base",
      "Ymodule/railLeft",
      "Ymodule/railRight",
      "Ymodule/blockLeftFront",
      "Ymodule/blockRightFront",
      "Ymodule/carriage",
      "spindle/housing",
      "hob",
      "table/platen",
      "mandrel"
    ];
    var row = 0;
    {
      defer cache.close();
      for (id in ids) {
        final member = machine.components().filter(m -> m.id == id)[0];
        final pose = F.compose(work, requirePose(poses, id));
        final b = cache.box(member.component, pose);
        var x0 = b.minX - hob.x;
        var x1 = b.maxX - hob.x;
        var z0 = b.minZ - hob.z;
        var z1 = b.maxZ - hob.z;
        final fill = if (id == "hob") "#e4a33a" else if (id.contains("swivel")) "#85b9de" else "#c5ccd0";
        // Show the central load path, rather than an off-axis nut carrier's enclosing box.
        if (id == "Zplate") {
          x0 = 135;
          x1 = 148;
          z0 = -65;
          z1 = 170;
        }
        if (id == "column/casting") x0 = 261; // Central recess: the rear wall, not its side cheeks.
        function rect(a:Float,
            c:Float, d:Float,
            e:Float):Void lines.push('<rect x="' + px(a) + '" y="' + py(e) + '" width="' + ((c - a)
          * 1.2) + '" height="' + ((e - d) * 1.05) + '" fill="' + fill
          + '" fill-opacity="0.55" stroke="#334455"/>');
        if (id == "spindle/housing" || id == "hob") {
          final r = (x1 - x0) / 2;
          lines.push('<ellipse cx="' + px((x0 + x1) / 2) + '" cy="' + py((z0 + z1) / 2)
            + '" rx="' + (r * 1.2) + '" ry="' + (r * 1.05)
            + '" fill="none" stroke="#334455" stroke-dasharray="5 3"/>');
        } else {
          rect(x0, x1, z0, z1);
        }
        lines.push('<text x="740" y="' + (95 + row * 22)
          + '">' + id + ': radial ' + x0.roundTo(2) + '..' + x1.roundTo(2)
          + ' mm</text>');
        row++;
      }
    }
    // Projected column cheek joins the off-axis rail insert to the central rear wall.
    lines.push('<rect x="' + px(186) + '" y="' + py(427) + '" width="' + (100 * 1.2) + '" height="' + (500 * 1.05)
      + '" fill="none" stroke="#667788" stroke-dasharray="6 4"/><text x="740" y="565">Dashed column cheek: Y-offset projection</text>');
    lines.push('<path d="M ' + px(0) + ' 80 V 680" stroke="#aa4433" stroke-dasharray="6 4"/><text x="'
      + (px(0) - 100) + '" y="670">hob centre radial = 0</text>');
    final dimensions = [
      {x: 70.0, label: "Y guide axis plane: 70 mm"},
      {
        x: hobber.HobberSkeleton.reference().swivelNativeX,
        label: "A output flange face: " + hobber.HobberSkeleton.reference().swivelNativeX + " mm"
      },
      {x: 135.0, label: "Z saddle plate front: 135 mm"},
      {x: 161.0, label: "Z guide axis plane: 161 mm"}
    ];
    for (i in 0...dimensions.length) {
      final d = dimensions[i];
      final y = 730 + i * 36;
      lines.push('<path d="M ' + px(0)
        + ' ' + y + ' H ' + px(d.x) + ' M ' + px(0) + ' ' + (y - 5) + ' V ' + (y + 5) + ' M ' + px(d.x) + ' '
        + (y - 5)
        + ' V ' + (y + 5) + '" fill="none" stroke="#333"/><text x="560" y="' + (y + 5) + '">' + d.label
        + '</text>');
    }
    lines.push('</g></svg>');
    FileAccess.writeText(path, lines.join("\n"));
  }
  public static function measure(machine:FlexsplineHobber) {
    final poses = machine.solvedPoses();
    final members = machine.components();
    final def = machine.definition();
    final masses:Map<String, Float> = [];
    var total = 0.0;
    for (m in members) {
      final mass = m.component.massProperties().mass;
      masses.set(m.id, mass);
      total += mass;
    }
    final tool:materia.assembly.AssemblyRecord.AssemblyFrame = F.compose(requirePose(poses, "hob"),
      machine.hob.connector("centre").frame);
    final offsets:Map<String, Float> = [];
    for (axis in ["X", "Y", "Z"]) {
      final rail = members.filter(m -> (m.component is materia.machine.motion.LinearRail)
        && m.id == HobberDrives.railMember(axis, "Left"))[0];
      final frame:materia.assembly.AssemblyRecord.AssemblyFrame = requirePose(poses, rail.id);
      final normal = F.transformVector(frame, 0, 1, 0);
      offsets.set(axis,
        Math.abs((tool.x - frame.x) * normal.x + (tool.y - frame.y) * normal.y + (tool.z - frame.z)
        * normal.z));
    }
    final collisionPieces:Array<{part:String, hulls:Int}> = [];
    var collisionTotal = 0;
    for (m in members) {
      final facet = materia.machine.component.CollisionHullFacet.of(m.component);
      final count = facet == null ? 1 : facet.hulls.length;
      collisionTotal += count;
      collisionPieces.push({part: m.id, hulls: count});
    }
    final moving:Map<String, Float> = [];
    for (axis in ["X", "Y", "Z"]) {
      final root = def.joints.filter(j -> j.id == HobberDrives.jointId(axis))[0].child;
      final ids:Map<String, Bool> = [];
      ids.set(root, true);
      var changed = true;
      while (changed) {
        changed = false;
        for (j in def.joints) {
          if (ids.exists(j.parent) && !ids.exists(j.child)) {
            ids.set(j.child, true);
            changed = true;
          }
        }
      }
      var mass = 0.0;
      for (id in ids.keys()) {
        if (masses.exists(id)) mass += masses.get(id);
      }
      moving.set(axis, mass);
    }
    final drives:Array<HobberDriveMargin> = [];
    for (axis in ["X", "Y", "Z"]) {
      final motor = members.filter(m -> m.id == HobberDrives.member(axis,
        "motor"))[0].component as? materia.machine.motion.ServoMotor
        ?? throw Exception('Expected ServoMotor component for $axis motor');
      final nut = members.filter(m -> m.id == HobberDrives.member(axis,
        "nut"))[0].component as? materia.machine.motion.BallNut
        ?? throw Exception('Expected BallNut component for $axis nut');
      final available = 2 * Math.PI * motor.rating.ratedTorque * nut.efficiency() / 0.005 * 0.8;
      final mass = moving.get(axis);
      if (mass == null) throw "Missing moving mass for axis " + axis;
      final demand =
        mass * (0.5 + (if (axis == "Z") 9.80665 else if (axis == "Y") 9.80665 * Math.sin(Math.PI / 12) else 0))
        + 200;
      if (available <= demand) throw "continuous thrust requirement failed for " + axis;
      drives.push({
        thrustMarginN: available - demand,
        axis: axis,
        movingMassKg: mass,
        continuousThrustWith20PercentReserveN: available,
        designDemandN: demand,
        passed: available > demand,
        basis: "assumed 0.5 m/s2 acceleration, 100 N process force plus 100 N friction; Z includes full gravity and Y includes gravity at A +/-15 degrees; 5 mm lead and declared nut efficiency"
      });
    }
    final cache = materia.machine.assembly.PosedParts();
    var loX = Math.POSITIVE_INFINITY;
    var hiX = Math.NEGATIVE_INFINITY;
    var loY = Math.POSITIVE_INFINITY;
    var hiY = Math.NEGATIVE_INFINITY;
    final canonical = F.inverse(hobber.HobberSkeleton.reference().workFrame());
    {
      defer cache.close();
      for (m in members) {
        final b = cache.box(m.component, F.compose(canonical, requirePose(poses, m.id)));
        loX = Math.min(loX, b.minX);
        hiX = Math.max(hiX, b.maxX);
        loY = Math.min(loY, b.minY);
        hiY = Math.max(hiY, b.maxY);
      }
    }
    return {
      collisionShapes: {authoredPlusDefaultTotal: collisionTotal, parts: collisionPieces},
      installedPoseEnvelopeMm: {
        radial: hiX - loX,
        tangential: hiY - loY,
        scope: "initial pose including separate electrical rack; CAD envelope bounds"
      },
      headStackMm: {
        yGuidePlane: 70,
        swivelOutputFlangeFace: hobber.HobberSkeleton.reference().swivelNativeX,
        swivelPlateBackFace: 100,
        zSaddleFront: 135,
        zGuidePlane: 161,
        verticalGuideSeparation: 120
      },
      drives: drives,
      bedFootprintRadialTangentialMm: [
        machine.bed.body.parameterNumber("width"),
        machine.bed.body.parameterNumber("depth")
      ],
      guideToHobMm: {X: offsets.get("X"), Y: offsets.get("Y"), Z: offsets.get("Z")},
      movingMassKg: {X: moving.get("X"), Y: moving.get("Y"), Z: moving.get("Z")},
      machineMassKg: total,
      members: members.length
    };
  }
}
