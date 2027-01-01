package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.AssemblyPromotedPort;
import materia.project.authoring.ComponentAssembly.BomLine;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import std.expression.Value;

/** Bill of materials, Blueprint projection, and pose rebuilding for `EvaluatedAssembly`. */
internal class ComponentAssemblyExport {
  /**
   * Aggregate purchasing lines uniformly from BOTH resolved components' `"machinekit.purchasing"` /
   * `"supplykit.item"` facets AND assembly-level `bomItem` blocks, grouping identical part numbers
   * and summing their quantities.
   */
  internal static function billOfMaterials(assembly:EvaluatedAssembly):Array<BomLine> {
    final byPartNumber = Map<String, {
      partNumber:String,
      description:String,
      quantity:Float,
      unit:String,
      category:String,
      manufacturer:Null<String>,
      sources:Array<String>
    }>();
    final orderedKeys:Array<String> = [];

    function addLine(partNumber:String, description:String, quantity:Float, unit:String, category:String,
        manufacturer:Null<String>, sourceTag:String):Void {
      final pn = partNumber.trim();
      if (pn == "" || !Math.isFinite(quantity) || quantity <= 0.0) return;
      final existing = byPartNumber.get(pn);
      if (existing != null) {
        existing.sources.push(sourceTag);
        final desc = existing.description == "" && description.trim() != "" ? description.trim() : existing.description;
        final mfg = existing.manufacturer == null && manufacturer != null && manufacturer.trim() != ""
          ? manufacturer.trim() : existing.manufacturer;
        byPartNumber.set(pn, {
          partNumber: existing.partNumber,
          description: desc,
          quantity: (existing.quantity + quantity).roundTo(6),
          unit: existing.unit,
          category: existing.category,
          manufacturer: mfg,
          sources: existing.sources
        });
      } else {
        orderedKeys.push(pn);
        final cleanMfg = (manufacturer != null && manufacturer.trim() != "") ? manufacturer.trim() : null;
        byPartNumber.set(pn, {
          partNumber: pn,
          description: description.trim() != "" ? description.trim() : pn,
          quantity: quantity.roundTo(6),
          unit: unit.trim() != "" ? unit.trim() : "ea",
          category: category.trim() != "" ? category.trim() : "component",
          manufacturer: cleanMfg,
          sources: [sourceTag]
        });
      }
    }

    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (facet in bp.facets) {
        if (facet.kind != "machinekit.purchasing" && facet.kind != "supplykit.item") continue;
        final pn = facetString(facet, "partNumber") ?? facetString(facet, "sku");
        if (pn == null || pn.trim() == "") continue;
        final desc = facetString(facet, "description")
          ?? (if (occ.label.trim() != "") occ.label else occ.descriptor.label);
        final qty = facetFloat(facet, "quantity") ?? 1.0;
        final unit = facetString(facet, "unit") ?? "ea";
        final cat = facetString(facet, "category") ?? facetString(facet, "policy") ?? "component";
        final mfg = facetString(facet, "manufacturer");
        addLine(pn, desc, qty, unit, cat, mfg, occ.id);
      }
    }

    for (item in assembly.bomItems) {
      final tag = item.id ?? item.description;
      addLine(item.partNumber, item.description, item.quantity, item.unit, item.category, item.manufacturer, tag);
    }

    final lines:Array<BomLine> = [];
    for (pn in orderedKeys) {
      final e = byPartNumber.get(pn);
      if (e != null) {
        lines.push(BomLine(e.partNumber, e.description, e.quantity, e.unit, e.category, e.manufacturer, e.sources));
      }
    }
    return lines;
  }

  static function facetString(facet:BlueprintFacet, key:String):Null<String> {
    return switch facet.fields.get(key) {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  static function facetFloat(facet:BlueprintFacet, key:String):Null<Float> {
    return switch facet.fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  /**
   * Build structured facets rolling up child purchasing/BOM lines, assembly-level `bomItem`s,
   * and `connection` declarations so parent assemblies automatically roll up BOMs and services.
   */
  internal static function rollupFacets(assembly:EvaluatedAssembly):Array<BlueprintFacet> {
    final out:Array<BlueprintFacet> = [];
    for (line in billOfMaterials(assembly)) {
      final fields = Map<String, Value>();
      fields.set("partNumber", Text(line.partNumber));
      fields.set("description", Text(line.description));
      fields.set("quantity", Number(line.quantity, ""));
      fields.set("unit", Text(line.unit));
      fields.set("category", Text(line.category));
      if (line.manufacturer != null) fields.set("manufacturer", Text(line.manufacturer));
      out.push(BlueprintFacet("machinekit.purchasing", fields));
    }
    for (conn in assembly.connections) {
      final fields = Map<String, Value>();
      if (conn.id != null) fields.set("id", Text(conn.id));
      fields.set("label", Text(conn.label));
      fields.set("kind", Text(conn.kind));
      fields.set("from", Text(conn.from));
      fields.set("to", Text(conn.to));
      if (conn.spec != null) fields.set("spec", Text(conn.spec));
      if (conn.length != null) fields.set("length", Number(conn.length, "length"));
      out.push(BlueprintFacet("assembly.connection", fields));
    }
    for (item in assembly.bomItems) {
      final fields = Map<String, Value>();
      if (item.id != null) fields.set("id", Text(item.id));
      fields.set("description", Text(item.description));
      fields.set("partNumber", Text(item.partNumber));
      fields.set("quantity", Number(item.quantity, ""));
      fields.set("unit", Text(item.unit));
      fields.set("category", Text(item.category));
      if (item.manufacturer != null) fields.set("manufacturer", Text(item.manufacturer));
      if (item.forOccurrence != null) fields.set("forOccurrence", Text(item.forOccurrence));
      out.push(BlueprintFacet("assembly.bomItem", fields));
    }
    return out;
  }

  /** Project this evaluated assembly as a pure-data SubAssembly Blueprint with promoted ports and rolled-up BOM facets. */
  internal static function toBlueprint(assembly:EvaluatedAssembly, componentId:String, version:String,
      ?facets:Array<BlueprintFacet>, includeFlexibleMetadata:Bool = false):Blueprint {
    final children:Array<BlueprintChild> = [];
    for (occ in assembly.resolved) {
      var hasOverrides = false;
      for (_ in occ.jointOverrides.keys()) {
        hasOverrides = true;
        break;
      }
      final jo:Null<Map<String, Float>> = hasOverrides ? occ.jointOverrides : null;
      children.push(BlueprintChild(occ.id, occ.componentId, occ.version, occ.resolvedInputs, occ.pose, occ.flexible,
        jo));
    }
    final promoted:Array<BlueprintPort> = [];
    for (p in assembly.ports) {
      if (p.resolved != null) promoted.push(p.resolved);
    }
    final combinedFacets = rollupFacets(assembly);
    if (includeFlexibleMetadata) {
      for (m in assembly.mates) {
        if (!m.isKinematic()) continue;
        final toRef = ComponentAssemblyEval.splitPortRef(m.to);
        if (toRef == null) continue;
        final fields = Map<String, Value>();
        fields.set("id", Text(ComponentAssemblyEval.mateCanonicalKey(m)));
        fields.set("label", Text(m.label));
        fields.set("kind", Text(m.kind.trim().toLowerCase()));
        fields.set("from", Text(m.from));
        fields.set("to", Text(m.to));
        fields.set("toOccurrence", Text(toRef.occId));
        fields.set("axis", Text(m.axis));
        fields.set("axisX", Number(m.axisX, ""));
        fields.set("axisY", Number(m.axisY, ""));
        fields.set("axisZ", Number(m.axisZ, ""));
        fields.set("value", Number(m.value, ""));
        fields.set("home", Number(m.home, ""));
        if (m.min != null) fields.set("min", Number(m.min, ""));
        if (m.max != null) fields.set("max", Number(m.max, ""));
        combinedFacets.push(BlueprintFacet("assembly.joint", fields));
      }
    }
    if (facets != null) {
      for (f in facets) combinedFacets.push(f);
    }
    return Blueprint(componentId, version, SubAssembly(children), promoted, combinedFacets, assembly.diagnostics, [],
      assembly.patterns);
  }

  /**
   * Return a copy of this evaluated assembly with every occurrence placed at its solved all-joints-zero
   * rest pose (`restPosesById`), preserving Stage-2 resolved port frames, couplings, and mate metadata.
   */
  internal static function atRestPoses(assembly:EvaluatedAssembly):EvaluatedAssembly {
    final restResolved = [for (occ in assembly.resolved) occ.withPose(assembly.restPosesById.get(occ.id) ?? occ.pose)];
    return EvaluatedAssembly({
      name: assembly.name,
      lengthUnit: assembly.lengthUnit,
      source: assembly.source,
      document: assembly.document,
      uses: [for (u in assembly.uses) u],
      params: [for (p in assembly.params) p],
      variants: [for (v in assembly.variants) v],
      resolved: restResolved,
      unresolved: [for (u in assembly.unresolved) u],
      mates: [for (m in assembly.mates) m],
      couples: [for (c in assembly.couples) c],
      connections: [for (c in assembly.connections) c],
      bomItems: [for (b in assembly.bomItems) b],
      ports: [for (p in assembly.ports) p],
      patterns: [for (pat in assembly.patterns) pat],
      diagnostics: [for (d in assembly.diagnostics) d],
      authoredPoses: assembly.authoredPosesById,
      restPoses: assembly.restPosesById,
      rigidChildren: assembly.rigidChildrenById,
      resolvedPortFrames: assembly.resolvedPortFramesByOcc,
      constraintDiagnosis: assembly.constraintDiagnosis,
      freeDofs: assembly.freeDofs,
      movableOccurrences: [for (id in assembly.movableOccurrences) id],
      pendingTopologyMates: [for (id in assembly.pendingTopologyMates) id],
      inferredJoints: [for (j in assembly.inferredJoints) j]
    });
  }

  internal static function withDragPoses(assembly:EvaluatedAssembly, nextPoses:Map<String, BlueprintPose>,
      nextJointValues:Map<String, Float>):EvaluatedAssembly {
    final baseResolved:Array<ResolvedOccurrence> = [];
    for (occ in assembly.resolved) {
      if (occ.isPatternInstance) continue;
      final pose = nextPoses.get(occ.id) ?? occ.pose;
      baseResolved.push(occ.withPose(pose));
    }
    final expanded = if (assembly.patterns.length > 0) {
      final diagScratch:Array<ComponentDiagnostic> = [];
      ComponentAssemblyEval.expandPatterns(baseResolved, assembly.patterns, diagScratch).resolved;
    } else {
      baseResolved;
    };
    final updatedById = Map<String, ResolvedOccurrence>();
    for (occ in expanded) updatedById.set(occ.id, occ);
    final updatedMates:Array<AssemblyMate> = [];
    for (m in assembly.mates) {
      if (m.isKinematic()) {
        final key = ComponentAssemblyEval.mateCanonicalKey(m);
        final nextVal = nextJointValues.get(key);
        if (nextVal != null) {
          updatedMates.push(m.withValue(nextVal));
          continue;
        }
      }
      updatedMates.push(m);
    }
    final portDiagnostics:Array<ComponentDiagnostic> = [];
    final updatedPorts:Array<AssemblyPromotedPort> = [];
    for (p in assembly.ports) {
      final resolvedPort = ComponentAssemblyEval.resolvePromotedPort(p.name, p.target, p.offset, updatedById,
        assembly.unresolvedById, portDiagnostics, assembly.resolvedPortFramesByOcc);
      updatedPorts.push(AssemblyPromotedPort(p.name, p.target, resolvedPort, p.offset));
    }
    return EvaluatedAssembly({
      name: assembly.name,
      lengthUnit: assembly.lengthUnit,
      source: assembly.source,
      document: assembly.document,
      uses: [for (u in assembly.uses) u],
      params: [for (p in assembly.params) p],
      variants: [for (v in assembly.variants) v],
      resolved: expanded,
      unresolved: [for (u in assembly.unresolved) u],
      mates: updatedMates,
      couples: [for (c in assembly.couples) c],
      connections: [for (c in assembly.connections) c],
      bomItems: [for (b in assembly.bomItems) b],
      ports: updatedPorts,
      patterns: [for (pat in assembly.patterns) pat],
      diagnostics: [for (d in assembly.diagnostics) d],
      authoredPoses: assembly.authoredPosesById,
      restPoses: assembly.restPosesById,
      rigidChildren: assembly.rigidChildrenById,
      resolvedPortFrames: assembly.resolvedPortFramesByOcc,
      constraintDiagnosis: assembly.constraintDiagnosis,
      freeDofs: assembly.freeDofs,
      movableOccurrences: [for (id in assembly.movableOccurrences) id],
      pendingTopologyMates: [for (id in assembly.pendingTopologyMates) id],
      inferredJoints: [for (j in assembly.inferredJoints) j]
    });
  }
}
