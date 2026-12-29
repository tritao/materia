package materia.sim.assembly;

import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.InertiaTensor6;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.assembly.AssemblySimModel.AssemblyBodySpec;
import materia.sim.assembly.AssemblySimModel.AssemblyCollisionMode;
import materia.sim.assembly.AssemblySimModel.AssemblyJointKind;
import materia.sim.assembly.AssemblySimModel.AssemblyJointSpec;
import materia.sim.assembly.AssemblySimModel.AssemblyProxyBox;
import materia.sim.assembly.AssemblySimModel.AssemblySimOptions;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import nativekit.sim.MotionType;
import std.text.StringBuilder;

/** Configuration options for emitting MuJoCo MJCF XML from an `AssemblySimModel`. */
typedef AssemblyMjcfOptions = {
  /** Optional `<mujoco model="...">` name override (defaults to `model.assemblyName`). */
  ?modelName:String,
  /** Physics timestep in seconds for `<option timestep="..."/>` (default `0.005`). */
  ?timestep:Float,
  /** Gravity vector `[gx, gy, gz]` in m/s² (default `[0.0, 0.0, -9.81]`). */
  ?gravity:Array<Float>,
  /** Collision filtering policy mapped to `contype`/`conaffinity` and `<contact><exclude>` (default `NoSelfCollision`). */
  ?collisionMode:AssemblyCollisionMode,
  /** Emit `<actuator><position .../>` elements for every actuated joint (default `true`). */
  ?includeActuators:Bool,
  /** Default position actuator proportional gain `kp` in SI (default `200.0`). */
  ?defaultActuatorKp:Float,
  /** Default finite force/torque ceiling in SI when a joint's `maxForceSi == 0` (default `500.0`). */
  ?defaultActuatorForceRange:Float,
  /** Emit `<contact><exclude>` pairs for all tree-connected parent-child bodies (default `true`). */
  ?excludeAdjacentContacts:Bool,
  /**
   * Optional local-frame port `<site>` poses indexed by `bodyId -> (portName -> BlueprintPose)`.
   * When provided, deterministic `<site name="..." pos="..." quat="..."/>` elements are emitted
   * inside each matching `<body>` in SI metres and canonical `w x y z` quaternion order.
   */
  ?portsByBodyId:Map<String, Map<String, BlueprintPose>>
};

/** Structural summary produced by `AssemblyMjcf.validate(...)`. */
struct AssemblyMjcfStats {
  public final bodyCount:Int;
  public final jointCount:Int;
  public final geomCount:Int;
  public final excludeCount:Int;
  public final actuatorCount:Int;
  public final byteLength:Int;
}

/**
 * Pure-data MuJoCo MJCF 3.x XML emitter and structural validator for `AssemblySimModel`.
 *
 * Produces deterministic, XML-escaped MJCF with nested tree bodies in local relative frames,
 * positive-definite `<inertial>` blocks, unit-axis `<joint>` definitions with SI limits,
 * damping and armature, collision-filtered `<geom>` proxies, `<contact><exclude>` pairs for
 * adjacent / rest-overlapping links, and `<actuator><position>` drives for movable joints.
 */
class AssemblyMjcf {
  static inline final DEFAULT_TIMESTEP_S = 0.005;
  static inline final DEFAULT_ACTUATOR_KP = 200.0;
  static inline final DEFAULT_ACTUATOR_FORCE = 500.0;
  static inline final MIN_STATIC_MASS_KG = 1.0;
  static inline final MIN_INERTIA = 1e-9;
  static inline final MIN_STATIC_INERTIA = 1e-4;

  /** Compiles an `EvaluatedAssembly` and emits valid MJCF XML in one step. */
  public static function emitFromEvaluated(assembly:EvaluatedAssembly, ?registry:ComponentRegistry,
      ?simOptions:AssemblySimOptions, ?mjcfOptions:AssemblyMjcfOptions,
      ?compiledBoundsByOccId:Map<String, AssemblyProxyBox>):Result<String, String> {
    final model = try AssemblyArticulationCompiler.compile(assembly, registry, simOptions, compiledBoundsByOccId);
    return emit(model, mjcfOptions);
  }

  /** Emits valid MuJoCo MJCF 3.x XML for a compiled `AssemblySimModel`. */
  public static function emit(model:AssemblySimModel, ?options:AssemblyMjcfOptions):Result<String, String> {
    _ = try model.validate();

    final rawModelName = (options?.modelName ?? model.assemblyName).trim();
    final modelName = rawModelName != "" ? rawModelName : "assembly";
    final timestep = positiveFiniteOr(options?.timestep, DEFAULT_TIMESTEP_S);
    final gravity = resolveGravity(options?.gravity);
    final collisionMode = options?.collisionMode ?? AssemblyCollisionMode.NoSelfCollision;
    final includeActuators = options?.includeActuators ?? true;
    final actuatorKp = positiveFiniteOr(options?.defaultActuatorKp, DEFAULT_ACTUATOR_KP);
    final defaultForceRange = positiveFiniteOr(options?.defaultActuatorForceRange, DEFAULT_ACTUATOR_FORCE);
    final excludeAdjacent = options?.excludeAdjacentContacts ?? true;
    final portsByBodyId = options?.portsByBodyId;

    final contype = switch collisionMode {
      case NoSelfCollision: 2;
      case RestFiltered: 1;
      case Disabled: 0;
    };
    final conaffinity = switch collisionMode {
      case NoSelfCollision, RestFiltered: 1;
      case Disabled: 0;
    };

    // Index bodies, parent-child tree, and incoming joints.
    final bodyById = Map<String, AssemblyBodySpec>();
    final childrenByParent = Map<String, Array<String>>();
    final incomingJointByChild = Map<String, AssemblyJointSpec>();
    final rootBodyIds:Array<String> = [];

    for (b in model.bodies) {
      bodyById.set(b.id, b);
    }
    for (j in model.joints) {
      incomingJointByChild.set(j.childBodyId, j);
      var kids = childrenByParent.get(j.parentBodyId);
      if (kids == null) {
        kids = [];
        childrenByParent.set(j.parentBodyId, kids);
      }
      kids.push(j.childBodyId);
    }
    for (b in model.bodies) {
      if (!incomingJointByChild.exists(b.id)) rootBodyIds.push(b.id);
    }

    // Allocate unique XML names across every namespace so zero collisions can occur.
    final usedBodyNames = Map<String, Bool>();
    final usedJointNames = Map<String, Bool>();
    final usedGeomNames = Map<String, Bool>();
    final usedSiteNames = Map<String, Bool>();
    final usedActuatorNames = Map<String, Bool>();
    final xmlBodyNameById = Map<String, String>();
    final xmlJointNameById = Map<String, String>();

    for (b in model.bodies) {
      xmlBodyNameById.set(b.id, allocUnique(usedBodyNames, sanitizeName(b.id, "body")));
    }
    for (j in model.joints) {
      if (j.kind != Fixed) {
        xmlJointNameById.set(j.id, allocUnique(usedJointNames, sanitizeName(j.id, "joint")));
      }
    }

    final sb = StringBuilder();
    sb.append('<?xml version="1.0" encoding="utf-8"?>\n');
    sb.append('<mujoco model="${escapeXmlAttr(modelName)}">\n');
    sb.append('  <compiler angle="radian" coordinate="local" inertiafromgeom="false"/>\n');
    sb.append('  <option timestep="${fmt(timestep)}" gravity="${fmt3(gravity[0], gravity[1], gravity[2])}" integrator="implicitfast"/>\n');
    sb.append('  <worldbody>\n');

    final visited = Map<String, Bool>();

    function emitBody(bodyId:String, relPose:Transform3, incoming:Null<AssemblyJointSpec>, indent:String):Void {
      if (visited.exists(bodyId)) return;
      visited.set(bodyId, true);
      final body = bodyById.get(bodyId);
      if (body == null) return;
      final bName = xmlBodyNameById.get(bodyId) ?? sanitizeName(bodyId, "body");
      final q = normalizeQuat(relPose);

      sb.append('$indent<body name="${escapeXmlAttr(bName)}" pos="${fmt3(relPose.x, relPose.y, relPose.z)}" quat="${fmt4(q.w, q.x, q.y, q.z)}">\n');

      // Inertial block (always positive finite mass and positive-definite inertia).
      final inert = computeMjcfInertial(body);
      sb.append('$indent  <inertial pos="${fmt3(inert.cx, inert.cy, inert.cz)}" mass="${fmt(inert.mass)}" fullinertia="${fmtInertia(inert.inertia)}"/>\n');

      // Freejoint for unattached dynamic roots; hinge/slide joint for actuated tree edges.
      if (incoming == null && body.motionType == MotionType.Dynamic) {
        final fjName = allocUnique(usedJointNames, sanitizeName('free_$bName', "freejoint"));
        sb.append('$indent  <freejoint name="${escapeXmlAttr(fjName)}"/>\n');
      } else if (incoming != null && incoming.kind != Fixed) {
        final jName = xmlJointNameById.get(incoming.id) ?? sanitizeName(incoming.id, "joint");
        final jType = incoming.kind == Prismatic ? "slide" : "hinge";
        // Joint anchor and axis expressed in the child body's local frame (frameB = childWorld^-1 * jointWorld).
        final anchor = incoming.frameB;
        final rawAxis = anchor.transformVector(incoming.axisLocal[0], incoming.axisLocal[1], incoming.axisLocal[2]);
        final axis = normalizeVec3(rawAxis.x, rawAxis.y, rawAxis.z);
        final limitAttrs = incoming.limited
          ? ' limited="true" range="${fmt(incoming.lowerLimitSi)} ${fmt(incoming.upperLimitSi)}"'
          : ' limited="false"';
        sb.append('$indent  <joint name="${escapeXmlAttr(jName)}" type="$jType" pos="${fmt3(anchor.x, anchor.y, anchor.z)}" axis="${fmt3(axis.x, axis.y, axis.z)}"$limitAttrs damping="${fmt(incoming.dampingSi)}" armature="${fmt(incoming.armatureSi)}" ref="0"/>\n');
      }

      // Collision proxy box geom (containers have proxyBox == null).
      if (body.proxyBox != null) {
        final box = body.proxyBox;
        final gName = allocUnique(usedGeomNames, sanitizeName('geom_$bName', "geom"));
        sb.append('$indent  <geom name="${escapeXmlAttr(gName)}" type="box" pos="${fmt3(box.centerX, box.centerY, box.centerZ)}" size="${fmt3(box.halfX, box.halfY, box.halfZ)}" contype="$contype" conaffinity="$conaffinity"/>\n');
      }

      // Optional port <site> markers in deterministic sorted port-name order.
      final bodyPorts = portsByBodyId?.get(bodyId);
      if (bodyPorts != null) {
        final portNames = [for (pName in bodyPorts.keys()) pName];
        portNames.sort((a, b) -> std.Comparison.compare(a, b));
        for (pName in portNames) {
          final pose = bodyPorts.get(pName);
          if (pose == null) continue;
          final t = AssemblyPoseMath.blueprintPoseToTransform3(pose);
          final sq = normalizeQuat(t);
          final sName = allocUnique(usedSiteNames, sanitizeName('${bName}_$pName', "site"));
          sb.append('$indent  <site name="${escapeXmlAttr(sName)}" pos="${fmt3(t.x, t.y, t.z)}" quat="${fmt4(sq.w, sq.x, sq.y, sq.z)}"/>\n');
        }
      }

      // Recurse into tree children.
      final kids = childrenByParent.get(bodyId);
      if (kids != null) {
        final invParent = body.restWorldPose.inverse();
        for (kidId in kids) {
          final kid = bodyById.get(kidId);
          if (kid == null) continue;
          final kidRel = invParent.compose(kid.restWorldPose);
          emitBody(kidId, kidRel, incomingJointByChild.get(kidId), '$indent  ');
        }
      }

      sb.append('$indent</body>\n');
    }

    for (rootId in rootBodyIds) {
      final root = bodyById.get(rootId);
      if (root == null) continue;
      emitBody(rootId, root.restWorldPose, null, "    ");
    }
    // Safety net: emit any remaining bodies not reached from rootBodyIds.
    for (b in model.bodies) {
      if (!visited.exists(b.id)) {
        emitBody(b.id, b.restWorldPose, null, "    ");
      }
    }

    sb.append('  </worldbody>\n');

    // Emit <contact><exclude> pairs for adjacent tree joints (and rest-overlapping bodies under RestFiltered).
    final excludePairs:Array<{a:String, b:String}> = [];
    final seenPairs = Map<String, Bool>();
    function addExclude(idA:String, idB:String):Void {
      if (idA == idB) return;
      final nameA = xmlBodyNameById.get(idA);
      final nameB = xmlBodyNameById.get(idB);
      if (nameA == null || nameB == null) return;
      final key = nameA < nameB ? '$nameA\n$nameB' : '$nameB\n$nameA';
      if (seenPairs.exists(key)) return;
      seenPairs.set(key, true);
      excludePairs.push({a: nameA, b: nameB});
    }

    if (excludeAdjacent) {
      for (j in model.joints) addExclude(j.parentBodyId, j.childBodyId);
    }
    if (collisionMode == RestFiltered) {
      final worldAabbs = [for (b in model.bodies) computeWorldAabb(b)];
      for (i in 0...model.bodies.length) {
        final boxA = worldAabbs[i];
        if (boxA == null) continue;
        for (k in (i + 1)...model.bodies.length) {
          final boxB = worldAabbs[k];
          if (boxB == null) continue;
          if (aabbsOverlap(boxA, boxB)) {
            addExclude(model.bodies[i].id, model.bodies[k].id);
          }
        }
      }
    }
    if (excludePairs.length > 0) {
      sb.append('  <contact>\n');
      for (pair in excludePairs) {
        sb.append('    <exclude body1="${escapeXmlAttr(pair.a)}" body2="${escapeXmlAttr(pair.b)}"/>\n');
      }
      sb.append('  </contact>\n');
    }

    // Emit <tendon> (for multi-term couplings) and <equality> constraints for linear kinematic couplings.
    final coupledDrivenJoints = Map<String, Bool>();
    if (model.couplings.length > 0) {
      final usedTendonNames = Map<String, Bool>();
      final usedEqNames = Map<String, Bool>();
      final tendonEntries:Array<{
        name:String,
        drivenXml:String,
        terms:Array<{jointXml:String, coef:Float}>,
        offsetSi:Float,
        eqName:String
      }> = [];
      final directEqEntries:Array<{
        eqName:String,
        drivenXml:String,
        driverXml:String,
        ratioSi:Float,
        offsetSi:Float
      }> = [];

      for (c in model.couplings) {
        final drivenXml = xmlJointNameById.get(c.drivenJointId);
        if (drivenXml == null) continue;
        coupledDrivenJoints.set(c.drivenJointId, true);
        if (c.terms.length == 1) {
          final driverXml = xmlJointNameById.get(c.terms[0].driverJointId);
          if (driverXml == null) continue;
          final eqName = allocUnique(usedEqNames, sanitizeName('eq_${c.id}', "eq"));
          directEqEntries.push({
            eqName: eqName,
            drivenXml: drivenXml,
            driverXml: driverXml,
            ratioSi: c.terms[0].ratioSi,
            offsetSi: c.offsetSi
          });
        } else if (c.terms.length > 1) {
          final resolvedTerms:Array<{jointXml:String, coef:Float}> = [];
          var ok = true;
          for (t in c.terms) {
            final driverXml = xmlJointNameById.get(t.driverJointId);
            if (driverXml == null) {
              ok = false;
              break;
            }
            resolvedTerms.push({jointXml: driverXml, coef: t.ratioSi});
          }
          if (!ok) continue;
          final tName = allocUnique(usedTendonNames, sanitizeName('tendon_${c.id}', "tendon"));
          final eqName = allocUnique(usedEqNames, sanitizeName('eq_${c.id}', "eq"));
          tendonEntries.push({
            name: tName,
            drivenXml: drivenXml,
            terms: resolvedTerms,
            offsetSi: c.offsetSi,
            eqName: eqName
          });
        }
      }

      if (tendonEntries.length > 0) {
        sb.append('  <tendon>\n');
        for (te in tendonEntries) {
          sb.append('    <fixed name="${escapeXmlAttr(te.name)}">\n');
          sb.append('      <joint joint="${escapeXmlAttr(te.drivenXml)}" coef="-1"/>\n');
          for (t in te.terms) {
            sb.append('      <joint joint="${escapeXmlAttr(t.jointXml)}" coef="${fmt(t.coef)}"/>\n');
          }
          sb.append('    </fixed>\n');
        }
        sb.append('  </tendon>\n');
      }

      if (directEqEntries.length > 0 || tendonEntries.length > 0) {
        sb.append('  <equality>\n');
        for (de in directEqEntries) {
          sb.append('    <joint name="${escapeXmlAttr(de.eqName)}" joint1="${escapeXmlAttr(de.drivenXml)}" joint2="${escapeXmlAttr(de.driverXml)}" polycoef="${fmt(de.offsetSi)} ${fmt(de.ratioSi)} 0 0 0"/>\n');
        }
        for (te in tendonEntries) {
          sb.append('    <tendon name="${escapeXmlAttr(te.eqName)}" tendon1="${escapeXmlAttr(te.name)}" polycoef="${fmt(-te.offsetSi)} 0 0 0 0"/>\n');
        }
        sb.append('  </equality>\n');
      }
    }

    // Emit <actuator> position drives for every independent actuated joint.
    if (includeActuators && model.actuatedJoints.length > 0) {
      final independentActuated = [for (j in model.actuatedJoints) if (!coupledDrivenJoints.exists(j.id)) j];
      if (independentActuated.length > 0) {
        sb.append('  <actuator>\n');
        for (j in independentActuated) {
          final jName = xmlJointNameById.get(j.id);
          if (jName == null) continue;
          final actName = allocUnique(usedActuatorNames, sanitizeName('act_$jName', "actuator"));
          final forceCeil = (Math.isFinite(j.maxForceSi) && j.maxForceSi > 0.0) ? j.maxForceSi : defaultForceRange;
          final ctrlAttrs = j.limited
            ? ' ctrllimited="true" ctrlrange="${fmt(j.lowerLimitSi)} ${fmt(j.upperLimitSi)}"'
            : ' ctrllimited="false"';
          sb.append('    <position name="${escapeXmlAttr(actName)}" joint="${escapeXmlAttr(jName)}" kp="${fmt(actuatorKp)}"$ctrlAttrs forcelimited="true" forcerange="${fmt(-forceCeil)} ${fmt(forceCeil)}"/>\n');
        }
        sb.append('  </actuator>\n');
      }
    }

    sb.append('</mujoco>\n');
    return Ok(sb.toString());
  }

  /**
   * Performs structural and referential integrity validation on emitted MJCF XML:
   * checks root tags, zero NaN/Infinity tokens, balanced `<body>` nesting, zero duplicate names
   * per namespace, valid actuator joint targets, and valid contact exclusion body targets.
   */
  public static function validate(model:AssemblySimModel, xml:String):Result<AssemblyMjcfStats, String> {
    if (!xml.contains("<mujoco ") || !xml.contains("</mujoco>"))
      return Err('MJCF for "${model.assemblyName}" is missing <mujoco> root element');
    if (!xml.contains("<worldbody>") || !xml.contains("</worldbody>"))
      return Err('MJCF for "${model.assemblyName}" is missing <worldbody> element');
    if (xml.contains("NaN") || xml.contains("Infinity") || xml.contains("inf "))
      return Err('MJCF for "${model.assemblyName}" contains non-finite numeric values');

    final bodyNames = Map<String, Bool>();
    final jointNames = Map<String, Bool>();
    final geomNames = Map<String, Bool>();
    final siteNames = Map<String, Bool>();
    final tendonNames = Map<String, Bool>();
    final actuatorNames = Map<String, Bool>();
    final excludeChecks:Array<{a:String, b:String}> = [];
    final actuatorTargets:Array<String> = [];
    final jointRefs:Array<String> = [];
    final tendonRefs:Array<String> = [];

    var bodyCount = 0;
    var openBodies = 0;
    var jointCount = 0;
    var geomCount = 0;
    var excludeCount = 0;
    var actuatorCount = 0;
    var section = "";

    final lines = xml.split("\n");
    for (rawLine in lines) {
      final line = rawLine.trim();
      if (line == "") continue;
      if (line == "<worldbody>") {
        section = "worldbody";
        continue;
      }
      if (line == "</worldbody>" || line == "</tendon>" || line == "</equality>"
        || line == "</contact>" || line == "</actuator>") {
        section = "";
        continue;
      }
      if (line == "<tendon>") {
        section = "tendon";
        continue;
      }
      if (line == "<equality>") {
        section = "equality";
        continue;
      }
      if (line == "<contact>") {
        section = "contact";
        continue;
      }
      if (line == "<actuator>") {
        section = "actuator";
        continue;
      }

      if (section == "tendon") {
        if (line.startsWith("<fixed ")) {
          final name = extractAttr(line, "name");
          if (name == null || name == "") return Err("MJCF <fixed> tendon missing name attribute");
          if (tendonNames.exists(name)) return Err('Duplicate MJCF tendon name "$name"');
          tendonNames.set(name, true);
        } else if (line.startsWith("<joint ")) {
          final target = extractAttr(line, "joint");
          if (target == null || target == "") return Err("MJCF tendon <joint> missing joint attribute");
          jointRefs.push(target);
        }
        continue;
      }

      if (section == "equality") {
        if (line.startsWith("<joint ")) {
          final j1 = extractAttr(line, "joint1");
          final j2 = extractAttr(line, "joint2");
          if (j1 == null || j2 == null) return Err("MJCF equality <joint> missing joint1/joint2 attributes");
          jointRefs.push(j1);
          jointRefs.push(j2);
        } else if (line.startsWith("<tendon ")) {
          final t1 = extractAttr(line, "tendon1");
          if (t1 == null) return Err("MJCF equality <tendon> missing tendon1 attribute");
          tendonRefs.push(t1);
        }
        continue;
      }

      if (line.startsWith("<body ")) {
        final name = extractAttr(line, "name");
        if (name == null || name == "") return Err("MJCF <body> missing name attribute");
        if (bodyNames.exists(name)) return Err('Duplicate MJCF body name "$name"');
        bodyNames.set(name, true);
        bodyCount++;
        openBodies++;
      } else if (line == "</body>") {
        openBodies--;
        if (openBodies < 0) return Err("Unbalanced </body> tag in MJCF");
      } else if (line.startsWith("<joint ") || line.startsWith("<freejoint ")) {
        final name = extractAttr(line, "name");
        if (name == null || name == "") return Err("MJCF <joint> missing name attribute");
        if (jointNames.exists(name)) return Err('Duplicate MJCF joint name "$name"');
        jointNames.set(name, true);
        jointCount++;
      } else if (line.startsWith("<geom ")) {
        final name = extractAttr(line, "name");
        if (name != null) {
          if (geomNames.exists(name)) return Err('Duplicate MJCF geom name "$name"');
          geomNames.set(name, true);
        }
        geomCount++;
      } else if (line.startsWith("<site ")) {
        final name = extractAttr(line, "name");
        if (name != null) {
          if (siteNames.exists(name)) return Err('Duplicate MJCF site name "$name"');
          siteNames.set(name, true);
        }
      } else if (line.startsWith("<exclude ")) {
        final b1 = extractAttr(line, "body1");
        final b2 = extractAttr(line, "body2");
        if (b1 == null || b2 == null) return Err("MJCF <exclude> missing body1/body2 attributes");
        excludeChecks.push({a: b1, b: b2});
        excludeCount++;
      } else if (line.startsWith("<position ")) {
        final name = extractAttr(line, "name");
        final target = extractAttr(line, "joint");
        if (name == null || target == null) return Err("MJCF <position> actuator missing name/joint attributes");
        if (actuatorNames.exists(name)) return Err('Duplicate MJCF actuator name "$name"');
        actuatorNames.set(name, true);
        actuatorTargets.push(target);
        actuatorCount++;
      }
    }

    if (openBodies != 0) return Err('Unbalanced <body> tags in MJCF (net=$openBodies)');
    if (bodyCount != model.bodies.length)
      return Err('MJCF body count ($bodyCount) does not match model.bodies (${model.bodies.length})');

    for (pair in excludeChecks) {
      if (!bodyNames.exists(pair.a) || !bodyNames.exists(pair.b))
        return Err('MJCF <exclude> references unknown body (${pair.a}, ${pair.b})');
    }
    for (target in actuatorTargets) {
      if (!jointNames.exists(target))
        return Err('MJCF actuator targets unknown joint "$target"');
    }
    for (jRef in jointRefs) {
      if (!jointNames.exists(jRef))
        return Err('MJCF coupling references unknown joint "$jRef"');
    }
    for (tRef in tendonRefs) {
      if (!tendonNames.exists(tRef))
        return Err('MJCF equality references unknown tendon "$tRef"');
    }

    return Ok(AssemblyMjcfStats(bodyCount, jointCount, geomCount, excludeCount, actuatorCount, xml.byteLength()));
  }

  static function computeMjcfInertial(body:AssemblyBodySpec):{
    cx:Float,
    cy:Float,
    cz:Float,
    mass:Float,
    inertia:InertiaTensor6
  } {
    final tensor = body.inertiaTensorKgM2;
    if (body.motionType == MotionType.Dynamic && Math.isFinite(body.massKg) && body.massKg > 0.0
      && tensor.length == 9) {
      final com = [for (v in body.centerOfMassM) Math.isFinite(v) ? v : 0.0];
      final hasCom = com.length == 3;
      return {
        cx: hasCom ? com[0] : 0.0,
        cy: hasCom ? com[1] : 0.0,
        cz: hasCom ? com[2] : 0.0,
        mass: body.massKg,
        inertia: InertiaTensor6(tensor[0], tensor[4], tensor[8], tensor[1], tensor[2], tensor[5])
          .positiveDefinite(MIN_INERTIA)
      };
    }

    // Static bodies still get positive finite inertial properties for strict MJCF validity.
    if (body.proxyBox != null) {
      final box = body.proxyBox;
      final size = Vec3(box.halfX, box.halfY, box.halfZ).scale(2.0);
      final estMass = Math.max(MIN_STATIC_MASS_KG, size.x * size.y * size.z * 500.0);
      final inertia = InertiaTensor6.solidBox(estMass, size.scale(AssemblyPoseMath.M_TO_MM));
      return {
        cx: box.centerX,
        cy: box.centerY,
        cz: box.centerZ,
        mass: estMass,
        inertia: inertia.positiveDefinite(MIN_STATIC_INERTIA)
      };
    }
    return {cx: 0.0, cy: 0.0, cz: 0.0, mass: MIN_STATIC_MASS_KG, inertia: InertiaTensor6(0.01, 0.01, 0.01)};
  }

  static function computeWorldAabb(body:AssemblyBodySpec):Null<{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  }> {
    final box = body.proxyBox;
    if (box == null) return null;
    final t = body.restWorldPose;
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (sx in [-1.0, 1.0]) {
      for (sy in [-1.0, 1.0]) {
        for (sz in [-1.0, 1.0]) {
          final p = t.transformPoint(box.centerX + sx * box.halfX, box.centerY + sy * box.halfY,
            box.centerZ + sz * box.halfZ);
          if (p.x < minX) minX = p.x;
          if (p.x > maxX) maxX = p.x;
          if (p.y < minY) minY = p.y;
          if (p.y > maxY) maxY = p.y;
          if (p.z < minZ) minZ = p.z;
          if (p.z > maxZ) maxZ = p.z;
        }
      }
    }
    return {minX: minX, minY: minY, minZ: minZ, maxX: maxX, maxY: maxY, maxZ: maxZ};
  }

  static function aabbsOverlap(a:{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  }, b:{
    minX:Float,
    minY:Float,
    minZ:Float,
    maxX:Float,
    maxY:Float,
    maxZ:Float
  }):Bool {
    return a.minX <= b.maxX && a.maxX >= b.minX
      && a.minY <= b.maxY && a.maxY >= b.minY
      && a.minZ <= b.maxZ && a.maxZ >= b.minZ;
  }

  static function resolveGravity(g:Null<Array<Float>>):Array<Float> {
    if (g != null && g.length == 3 && Math.isFinite(g[0]) && Math.isFinite(g[1]) && Math.isFinite(g[2])) {
      return [g[0], g[1], g[2]];
    }
    return [0.0, 0.0, -9.81];
  }

  static function positiveFiniteOr(v:Null<Float>, fallback:Float):Float {
    return (v != null && Math.isFinite(v) && v > 0.0) ? v : fallback;
  }

  static function normalizeQuat(t:Transform3):{x:Float, y:Float, z:Float, w:Float} {
    final len = Math.sqrt(t.qx * t.qx + t.qy * t.qy + t.qz * t.qz + t.qw * t.qw);
    if (!Math.isFinite(len) || len <= 1e-12) return {x: 0.0, y: 0.0, z: 0.0, w: 1.0};
    final inv = 1.0 / len;
    if (t.qw < 0.0) return {x: -t.qx * inv, y: -t.qy * inv, z: -t.qz * inv, w: -t.qw * inv};
    return {x: t.qx * inv, y: t.qy * inv, z: t.qz * inv, w: t.qw * inv};
  }

  static function normalizeVec3(x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final len = Math.sqrt(x * x + y * y + z * z);
    if (!Math.isFinite(len) || len <= 1e-12) return {x: 0.0, y: 0.0, z: 1.0};
    return {x: x / len, y: y / len, z: z / len};
  }

  static function sanitizeName(raw:String, fallback:String):String {
    final trimmed = raw.trim();
    if (trimmed == "") return fallback;
    final out = StringBuilder();
    for (cp in trimmed.codePoints()) {
      final isAsciiAlphaNum = (cp >= 48 && cp <= 57) || (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122);
      if (isAsciiAlphaNum || cp == 95 || cp == 45 || cp == 47 || cp == 46) {
        out.append(String.fromCharCode(cp));
      } else {
        out.append("_");
      }
    }
    final s = out.toString();
    return s == "" ? fallback : s;
  }

  static function allocUnique(used:Map<String, Bool>, preferred:String):String {
    if (!used.exists(preferred)) {
      used.set(preferred, true);
      return preferred;
    }
    var n = 2;
    while (used.exists('${preferred}_$n')) n++;
    final next = '${preferred}_$n';
    used.set(next, true);
    return next;
  }

  static function escapeXmlAttr(value:String):String {
    return value.replace("&", "&amp;")
      .replace("<", "&lt;")
      .replace(">", "&gt;")
      .replace('"', "&quot;")
      .replace("'", "&apos;");
  }

  static function fmt(v:Float):String {
    if (!Math.isFinite(v)) return "0";
    // Snap near-zero values to avoid "-0".
    final clean = Math.abs(v) < 1e-12 ? 0.0 : v;
    final rounded = clean.roundTo(6);
    return '${Math.abs(rounded) < 1e-12 ? 0.0 : rounded}';
  }

  /**
   * MuJoCo's `fullinertia` order. Printed in full, because rounding to `fmt`'s six decimals would erase the inertia of
   * a small part.
   */
  static function fmtInertia(t:InertiaTensor6):String
    return [for (v in [t.ixx, t.iyy, t.izz, t.ixy, t.ixz, t.iyz]) v == 0.0 ? "0" : '$v'].join(" ");

  static function fmt3(a:Float, b:Float, c:Float):String return '${fmt(a)} ${fmt(b)} ${fmt(c)}';

  static function fmt4(a:Float, b:Float, c:Float, d:Float):String return '${fmt(a)} ${fmt(b)} ${fmt(c)} ${fmt(d)}';

  static function extractAttr(line:String, attrName:String):Null<String> {
    final parts = line.split('$attrName="');
    if (parts.length < 2) return null;
    final tail = parts[1];
    final closePos = tail.find('"');
    if (closePos == null) return null;
    return tail.slice(tail.startIndex(), closePos);
  }
}
