package materia.cad.blueprint.commands;

import materia.cad.Shape;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.PlacementFrames;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDescriptor.InputSpec;
import materia.component.ComponentRegistry;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.component.QuantityUnits;
import materia.cad.blueprint.commands.BlueprintCommandService;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** How an occurrence's port anchors resolved, for one that did not compile. */
private typedef PortStatus = {
  final status:String;
  final problem:Null<String>;
}

/**
 * The sections of `blueprint.inspect` over one evaluated assembly. Compiled solids are borrowed from the caller's
 * cache; every temporary shape made here is closed before the call returns.
 */
class BlueprintInspection {
  public function new(final assembly:EvaluatedAssembly, final registry:ComponentRegistry,
      final cache:CompiledBlueprintCache, final compiled:Map<String, CompiledBlueprint>,
      final problems:Array<String>) {}

  public function summary():BlueprintSummaryInfo {
    final diagnostics = [for (d in assembly.diagnostics) if (d.severity == Error) d.describe()];
    for (problem in problems) diagnostics.push(problem);
    var fixedMates = 0;
    for (mate in assembly.mates) {
      if (!mate.isKinematic()) fixedMates++;
    }
    final rootId = assembly.document.roots.length == 1 ? assembly.document.roots[0].id : null;
    return BlueprintSummaryInfo((rootId != null && rootId.trim() != "")
      ? rootId.trim() : BlueprintAssemblyExport.slugForName(assembly.name),
      assembly.name, assembly.lengthUnit, assembly.resolved.length, assembly.unresolved.length, [
        for (u in assembly.unresolved)
          BlueprintUnresolvedInfo(u.id, u.componentId ?? u.alias, u.diagnostic.message)
      ],
      diagnostics, parameters(), [for (v in assembly.variants) BlueprintVariantInfo(v.id, v.label, v.alias)],
      overallBounds(), fixedMates, [
        for (c in assembly.connections)
          BlueprintConnectionInfo(c.id, c.label, c.kind, c.from, c.to, c.spec,
          c.length == null ? null : round3(c.length))
      ],
      [for (p in assembly.ports) p.name]);
  }

  public function poses():Array<BlueprintOccurrenceInfo> {
    final out:Array<BlueprintOccurrenceInfo> = [];
    for (occ in assembly.resolved) {
      final solid = compiled.get(occ.id);
      final portNames:Array<String> = [];
      if (solid != null) {
        for (name in solid.ports.keys()) portNames.push(name);
        portNames.sort((a, b) -> std.Comparison.compare(a, b));
      }
      final pose = occ.pose;
      final mirrored = isMirrored(pose);
      final proper = mirrored ? BlueprintPose(pose.ox, pose.oy, pose.oz, pose.xx, pose.xy, pose.xz, pose.yx, pose.yy,
        pose.yz, -pose.zx, -pose.zy, -pose.zz) : pose;
      final turn = proper.toTransform3();
      out.push(BlueprintOccurrenceInfo(occ.id, occ.label, occ.componentId, occ.blueprint?.hxonSource()?.bodyName,
        occ.version, sourceKindLabel(occ.sourceKind), [round3(pose.ox), round3(pose.oy), round3(pose.oz)],
        [round6(turn.qx), round6(turn.qy), round6(turn.qz), round6(turn.qw)], mirrored,
        solid == null ? null : worldBounds(solid.part.shape, pose), portNames));
    }
    return out;
  }

  public function mates():Array<BlueprintMateInfo>
    return [
      for (mate in assembly.mates)
        BlueprintMateInfo(mate.id, mate.label, mate.kind, mateEnd(mate.from), mateEnd(mate.to),
        freedoms(mate.kind))
    ];

  public function joints():Array<BlueprintJointInfo> {
    final out:Array<BlueprintJointInfo> = [];
    for (mate in assembly.mates) {
      if (!mate.isKinematic()) continue;
      final id = mate.id ?? (if (mate.label.trim() != "") mate.label.trim() else '${mate.from}->${mate.to}');
      final unit = mate.kind.trim().toLowerCase() == "prismatic" ? "mm" : "deg";
      out.push(BlueprintJointInfo(id, mate.label, mate.kind, occurrenceOf(mate.from), mate.from,
        occurrenceOf(mate.to), mate.to, mate.axis, [round4(mate.axisX), round4(mate.axisY), round4(mate.axisZ)],
        mate.min, mate.max, round3(mate.value), round3(mate.home), unit));
    }
    return out;
  }

  public function mass():BlueprintMassInfo {
    final exact = exactSolids();
    final total = AssemblyMassEvaluator.evaluate(assembly, registry, {exact: exact});
    final cog = total.worldCogMm;
    final moments = total.principalMomentsKgM2;
    return BlueprintMassInfo(total.totalMassKg, total.totalVolumeMm3, [round3(cog.x), round3(cog.y), round3(cog.z)],
      [moments.x, moments.y, moments.z], [for (occ in assembly.resolved) occurrenceMass(occ, exact)]);
  }

  public function bom():BlueprintBomInfo {
    final exact = exactSolids();
    final order:Array<String> = [];
    final groups = Map<String, Array<BlueprintOccurrenceMass>>();
    for (occ in assembly.resolved) {
      final item = occurrenceMass(occ, exact);
      // The hash keeps occurrences with different inputs apart, so a line's unit mass is every unit's mass.
      final key = '${occ.componentId}|${item.material ?? ""}|${occ.hash}';
      final group = groups.get(key);
      if (group == null) {
        groups.set(key, [item]);
        order.push(key);
      } else {
        group.push(item);
      }
    }
    final lines:Array<BlueprintBomLine> = [];
    for (key in order) {
      final group = groups.get(key);
      if (group == null) continue;
      var totalKg = 0.0;
      for (item in group) totalKg += item.massKg;
      lines.push(BlueprintBomLine(group[0].componentId, group[0].material, group.length, totalKg / group.length,
        totalKg, [for (item in group) item.id]));
    }
    return BlueprintBomInfo(lines, purchasing());
  }

  public function clashes():BlueprintClashInfo {
    final report = BlueprintIntegrity.checkCompiled(assembly, compiled);
    final errors = report.errors();
    return BlueprintClashInfo(report.isOk(), [
      for (ov in report.overlaps)
        BlueprintOverlapSummary(ov.a, ov.b, round3(ov.volume),
        Math.isFinite(ov.allowedVolume) ? round3(ov.allowedVolume) : 0.0)
    ],
      [
        for (contact in report.mateContacts)
          BlueprintContactInfo(contact.mateId, contact.fromOccurrence, contact.toOccurrence, round3(contact.distance),
          contact.touching)
      ],
      [for (e in errors) BlueprintIntegrityFinding(e.code, e.subject, e.message)], report.diagnostics.warnings());
  }

  function exactSolids():Map<String, BodyMassProps> {
    final out = Map<String, BodyMassProps>();
    for (occ in assembly.resolved) {
      final solid = compiled.get(occ.id);
      // A sub-assembly is weighed child by child, so its compound has no entry of its own.
      if (solid == null || !(occ.blueprint?.isPart() ?? false)) continue;
      final properties = solid.part.shape.massProperties();
      final center = properties.centerOfMass;
      final inertia = properties.inertia;
      out.set(occ.id, BodyMassProps.solid(properties.volume, Vec3(center.x, center.y, center.z),
        InertiaTensor6(inertia.xx, inertia.yy, inertia.zz, inertia.xy, inertia.xz, inertia.yz)));
    }
    return out;
  }

  function occurrenceMass(occ:ResolvedOccurrence, exact:Map<String, BodyMassProps>):BlueprintOccurrenceMass {
    final own = AssemblyMassEvaluator.evaluateOccurrence(occ, registry, {exact: exact});
    final material = own.byMaterial.length > 0 ? own.byMaterial[0].materialId : "";
    return BlueprintOccurrenceMass(occ.id, occ.componentId, material == "" ? null : material, own.totalMassKg,
      own.totalVolumeMm3);
  }

  function purchasing():Array<BlueprintBomRowInfo> {
    final out:Array<BlueprintBomRowInfo> = [];
    for (line in assembly.billOfMaterials()) {
      var componentId:Null<String> = null;
      var version:Null<String> = null;
      for (src in line.sources) {
        final occ = assembly.occurrence(src);
        if (occ != null) {
          componentId = occ.componentId;
          version = occ.version;
          break;
        }
      }
      out.push(BlueprintBomRowInfo(line.partNumber, line.description, line.quantity, line.unit,
        BlueprintAssemblyExport.normalizeBomUnit(line.unit), line.category, line.manufacturer, componentId, version,
        [for (s in line.sources) s]));
    }
    return out;
  }

  function mateEnd(portRef:String):BlueprintMateEnd {
    final split = portRef.splitOnce(".");
    final occId = split == null ? portRef : split.before.trim();
    final portName = split == null ? "" : split.after.trim();
    final found = portStatus(occId, portName);
    return BlueprintMateEnd(occId, portName, found.status, found.problem);
  }

  function portStatus(occId:String, portName:String):PortStatus {
    final occ = assembly.occurrence(occId);
    if (occ == null) return {status: "Missing", problem: 'No occurrence #$occId is resolved'};
    final solid = compiled.get(occId);
    if (solid != null) {
      if (BlueprintCompiler.isFacePort(portName)) {
        return switch BlueprintCompiler.resolveFacePort(solid.part.shape, portName) {
          case Ok(_): {status: "ResolvedExact", problem: null};
          case Err(reason): {status: "Missing", problem: reason};
        };
      }
      final port = solid.ports.get(portName);
      if (port == null) return {status: "Missing", problem: '#$occId has no port "$portName"'};
      // A datum frame has nothing to resolve, so it is exactly where it says.
      return {status: statusName(port.resolution), problem: null};
    }
    return unresolvedPortStatus(occ, portName);
  }

  /** A part with a bad anchor does not compile, so its solid is built without ports and the anchor asked directly. */
  function unresolvedPortStatus(occ:ResolvedOccurrence, portName:String):PortStatus {
    final bp = occ.blueprint;
    final port = bp?.port(portName);
    if (bp == null || port == null) return {status: "Missing", problem: '#${occ.id} has no port "$portName"'};
    final bare = Blueprint(bp.componentId, bp.version, bp.body, [], bp.facets, bp.findings, bp.assets, bp.patterns);
    return switch cache.getOrCompile(bare, null, registry) {
      case Err(reason): {status: "Missing", problem: reason};
      case Ok(cached):
        switch port.anchor {
          case DatumFrame(_): {status: "ResolvedExact", problem: null};
          case TopologyAnchor(target):
            final found = BlueprintCompiler.resolveTopologyAnchor(cached.borrowCompiled().part.shape, target);
            {status: statusName(found.status), problem: found.problem == "" ? null : found.problem};
        }
    };
  }

  static function statusName(status:Null<materia.cad.parametric.BlueprintCompiler.TopologyAnchorStatus>):String
    return switch status {
      case null, ResolvedExact: "ResolvedExact";
      case ResolvedAlias: "ResolvedAlias";
      case ResolvedRelative: "ResolvedRelative";
      case ResolvedGeometric: "ResolvedGeometric";
      case Ambiguous(_): "Ambiguous";
      case Missing: "Missing";
    };

  static function freedoms(kind:String):Null<Int>
    return switch kind.trim().toLowerCase() {
      case "fixed": 0;
      case "revolute", "continuous", "prismatic": 1;
      case "coaxial": 2;
      case "coincident", "planar", "spherical": 3;
      case "parallel": 4;
      case "perpendicular", "distance", "angle": 5;
      default: null;
    };

  function parameters():Array<BlueprintParamInfo> {
    // Gather min/max hints from component inputs that bind directly to an assembly param.
    final minByParam = Map<String, Float>();
    final maxByParam = Map<String, Float>();
    for (occ in assembly.resolved) {
      final specByName = Map<String, InputSpec>();
      for (spec in occ.descriptor.inputs) specByName.set(spec.name, spec);
      for (inputName => assign in occ.authoredInputs) {
        final expr = assign.expression.trim();
        final spec = specByName.get(inputName);
        if (spec == null) continue;
        final ctrl = occ.interfaceState.controls.get(inputName);
        final hints = ctrl?.hints ?? spec.hints;
        if (hints.minimum == null && hints.maximum == null) continue;
        for (p in assembly.params) {
          final matchesId = p.id != null && (expr == '#${p.id}.value' || expr == '#${p.id}');
          final matchesName = expr == 'param.${p.name}.value' || expr == 'param.${p.name}';
          if (!matchesId && !matchesName) continue;
          if (hints.minimum != null) {
            final prev = minByParam.get(p.name);
            minByParam.set(p.name, prev == null ? hints.minimum : Math.max(prev, hints.minimum));
          }
          if (hints.maximum != null) {
            final prev = maxByParam.get(p.name);
            maxByParam.set(p.name, prev == null ? hints.maximum : Math.min(prev, hints.maximum));
          }
        }
      }
    }

    final out:Array<BlueprintParamInfo> = [];
    for (p in assembly.params) {
      final described = describeValue(p.value);
      out.push(BlueprintParamInfo(p.name, p.id, described.display, described.numeric, described.type,
        described.unit, p.exported, p.formula, p.expression, minByParam.get(p.name), maxByParam.get(p.name), null));
    }
    return out;
  }

  static function describeValue(val:Null<Value>):{
    display:String,
    numeric:Null<Float>,
    type:String,
    unit:Null<String>
  } {
    if (val == null) return {display: "null", numeric: null, type: "null", unit: null};
    return switch val {
      case Nil: {display: "null", numeric: null, type: "null", unit: null};
      case Boolean(b): {display: b ? "true" : "false", numeric: null, type: "bool", unit: null};
      case Text(s): {display: s, numeric: null, type: "string", unit: null};
      case Number(n, dim):
        final unit = if (dim == "") null else if (QuantityUnits.displayUnit(dim) == "") dim
          else QuantityUnits.displayUnit(dim);
        final disp = unit != null ? '${formatQuantity(n)}$unit' : formatQuantity(n);
        {display: disp, numeric: round3(n), type: dim == "" ? "number" : 'quantity:$dim', unit: unit};
      case List(items):
        final parts = [for (it in items) describeValue(it).display];
        {display: '[${parts.join(", ")}]', numeric: null, type: "list", unit: null};
      case Record(_):
        {display: "{...}", numeric: null, type: "record", unit: null};
    };
  }

  static function formatQuantity(qty:Float):String
    return materia.project.drawing.AssemblyDrawingMerge.formatQuantity(qty);

  function overallBounds():Null<BlueprintBounds> {
    final boxes:Array<BlueprintBounds> = [];
    for (occ in assembly.resolved) {
      final solid = compiled.get(occ.id);
      if (solid == null) continue;
      final box = worldBounds(solid.part.shape, occ.pose);
      if (box != null) boxes.push(box);
    }
    return union(boxes);
  }

  static function union(boxes:ReadonlyArray<BlueprintBounds>):Null<BlueprintBounds> {
    if (boxes.length == 0) return null;
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (box in boxes) {
      minX = Math.min(minX, box.min.x);
      minY = Math.min(minY, box.min.y);
      minZ = Math.min(minZ, box.min.z);
      maxX = Math.max(maxX, box.max.x);
      maxY = Math.max(maxY, box.max.y);
      maxZ = Math.max(maxZ, box.max.z);
    }
    return bounds(minX, minY, minZ, BlueprintVec3(maxX, maxY, maxZ));
  }

  static function bounds(minX:Float, minY:Float, minZ:Float, max:BlueprintVec3):BlueprintBounds
    return BlueprintBounds(BlueprintVec3(round3(minX), round3(minY), round3(minZ)),
      BlueprintVec3(round3(max.x), round3(max.y), round3(max.z)),
      BlueprintVec3(round3(max.x - minX), round3(max.y - minY), round3(max.z - minZ)));

  static function worldBounds(shape:Shape, pose:BlueprintPose):Null<BlueprintBounds> {
    if (!pose.isValid()) return null;
    final placed = PlacementFrames.fromAssemblyFrame(BlueprintCompiler.poseToFrame(pose)).location.apply(shape);
    defer placed.close();
    final box = placed.bounds();
    final low = box.get_min();
    final high = box.get_max();
    return bounds(low.get_x(), low.get_y(), low.get_z(), BlueprintVec3(high.get_x(), high.get_y(), high.get_z()));
  }

  static function isMirrored(p:BlueprintPose):Bool
    return Vec3(p.xx, p.xy, p.xz).cross(Vec3(p.yx, p.yy, p.yz)).dot(Vec3(p.zx, p.zy, p.zz)) < 0.0;

  static function occurrenceOf(portRef:String):String {
    final split = portRef.splitOnce(".");
    final occ = split == null ? "" : split.before.trim();
    return occ == "" ? portRef : occ;
  }

  static function sourceKindLabel(kind:ComponentSourceKind):String
    return switch kind {
      case Code: "code";
      case HxonPart: "hxonPart";
      case PinnedAsset: "pinnedAsset";
      case Assembly: "assembly";
    };

  static function round3(v:Float):Float return v.roundTo(3);

  static function round4(v:Float):Float return v.roundTo(4);

  static function round6(v:Float):Float return v.roundTo(6);
}
