package materia.project.authoring;

import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssembly.AssemblyCoupling;
import materia.project.authoring.ComponentAssembly.AssemblyCouplingTerm;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssemblyInputs.AssemblyCoupleInput;
import std.collections.ReadonlyArray;
import std.document.Block;

/** The identity of kinematic mates, and the `couple` blocks that drive one mate from others. */
internal class AssemblyCouplings {
  public static function mateOwnerId(m:AssemblyMate):String {
    if (m.id != null) return m.id;
    if (m.label.trim() != "") return m.label;
    return m.to;
  }

  static function normalizeJointRef(raw:String):String {
    final trimmed = raw.trim();
    return trimmed.startsWith("#") ? trimmed.removePrefix("#").trim() : trimmed;
  }

  public static function mateCanonicalKey(mate:AssemblyMate):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    final toOcc = AssemblyPortReferences.occurrenceIdFromPortRef(mate.to);
    if (toOcc != null && toOcc != "") return toOcc;
    return mate.label.trim();
  }

  static function findMateByRef(rawRef:String, mates:ReadonlyArray<AssemblyMate>):Null<AssemblyMate> {
    final ref = normalizeJointRef(rawRef);
    if (ref == "") return null;
    for (m in mates) {
      if (m.id != null && m.id.trim() == ref) return m;
    }
    for (m in mates) {
      final toOcc = AssemblyPortReferences.occurrenceIdFromPortRef(m.to);
      if (toOcc != null && toOcc == ref) return m;
    }
    for (m in mates) {
      if (m.label.trim() == ref) return m;
    }
    return null;
  }

  public static function parseAndValidateCouples(inputs:Array<AssemblyCoupleInput>, blocks:Array<Block>,
      mates:ReadonlyArray<AssemblyMate>, diagnostics:Array<ComponentDiagnostic>):Array<AssemblyCoupling> {
    final couples:Array<AssemblyCoupling> = [];
    final drivenSeen = Map<String, Bool>();

    for (i in 0...inputs.length) {
      final input = inputs[i];
      final block = blocks[i];
      final label = input.header.labels[0];
      final ownerId = input.header.id ?? (if (label.trim() != "") label.trim() else normalizeJointRef(input.driven));

      final drivenMate = findMateByRef(input.driven, mates);
      var drivenKey = normalizeJointRef(input.driven);
      var drivenValid = true;
      if (drivenMate == null) {
        diagnostics.push(ComponentDiagnostic("assembly.unknownCoupledMate", ownerId,
          'Couple "$ownerId" references unknown driven mate "${input.driven}"', Error, block.start));
        drivenValid = false;
      } else if (!drivenMate.isKinematic()) {
        diagnostics.push(ComponentDiagnostic("assembly.nonKinematicCoupledMate", ownerId,
          'Couple "$ownerId" driven mate "${input.driven}" is not kinematic (kind="${drivenMate.kind}")', Error,
          block.start));
        drivenValid = false;
      } else {
        drivenKey = mateCanonicalKey(drivenMate);
      }

      final drivenDim:Null<String> = if (drivenMate != null && drivenMate.isKinematic()) {
        drivenMate.kind.trim().toLowerCase() == "prismatic" ? "length" : "angle";
      } else {
        null;
      };
      final offsetVal = AssemblyMateReader.resolveMateNumber(input.offset, "offset", drivenDim, ownerId, block.start,
        diagnostics) ?? 0.0;

      final rawTerms:Array<{joint:String, ratio:Float}> = [];
      final rawDriver = input.driver;
      if (rawDriver != null && rawDriver.trim() != "") {
        rawTerms.push({joint: rawDriver, ratio: input.ratio});
      }
      for (t in input.term) {
        rawTerms.push({joint: t.joint, ratio: t.ratio});
      }

      if (rawTerms.length == 0) {
        diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
          'Couple "$ownerId" must specify a driver or at least one term', Error, block.start));
        continue;
      }

      final validTerms:Array<AssemblyCouplingTerm> = [];
      final seenDrivers = Map<String, Bool>();
      var termsValid = true;
      for (rt in rawTerms) {
        if (!Math.isFinite(rt.ratio) || rt.ratio == 0.0) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
            'Couple "$ownerId" term ratio (${rt.ratio}) must be finite and non-zero', Error, block.start));
          termsValid = false;
          continue;
        }
        final driverMate = findMateByRef(rt.joint, mates);
        if (driverMate == null) {
          diagnostics.push(ComponentDiagnostic("assembly.unknownCoupledMate", ownerId,
            'Couple "$ownerId" references unknown driver mate "${rt.joint}"', Error, block.start));
          termsValid = false;
          continue;
        }
        if (!driverMate.isKinematic()) {
          diagnostics.push(ComponentDiagnostic("assembly.nonKinematicCoupledMate", ownerId,
            'Couple "$ownerId" driver mate "${rt.joint}" is not kinematic (kind="${driverMate.kind}")', Error,
            block.start));
          termsValid = false;
          continue;
        }
        final driverKey = mateCanonicalKey(driverMate);
        if (seenDrivers.exists(driverKey)) {
          diagnostics.push(ComponentDiagnostic("assembly.invalidCoupling", ownerId,
            'Couple "$ownerId" references duplicate driver mate "$driverKey"', Error, block.start));
          termsValid = false;
          continue;
        }
        seenDrivers.set(driverKey, true);
        validTerms.push(AssemblyCouplingTerm(driverKey, rt.ratio));
      }

      if (!drivenValid || !termsValid) continue;

      if (drivenSeen.exists(drivenKey)) {
        diagnostics.push(ComponentDiagnostic("assembly.duplicateCoupledDriver", ownerId,
          'Kinematic mate "$drivenKey" is already driven by another couple block', Error, block.start));
        continue;
      }
      drivenSeen.set(drivenKey, true);
      couples.push(AssemblyCoupling(input.header.id, label, drivenKey, validTerms, offsetVal, block.start));
    }

    // Validate acyclicity across all couples via Kahn's topological sort.
    final sorted = topologicalCouples(couples);
    for (cyclic in sorted.cyclic) {
      final ownerId = cyclic.id ?? (if (cyclic.label.trim() != "") cyclic.label.trim() else cyclic.driven);
      diagnostics.push(ComponentDiagnostic("assembly.cyclicCoupling", ownerId,
        'Couple "$ownerId" forms a cyclic kinematic coupling involving "${cyclic.driven}"', Error,
        cyclic.sourceOffset));
    }
    return couples;
  }

  static function topologicalCouples(couples:ReadonlyArray<AssemblyCoupling>):{
    ordered:Array<AssemblyCoupling>,
    cyclic:Array<AssemblyCoupling>
  } {
    if (couples.length == 0) return {ordered: [], cyclic: []};
    final byDriven = Map<String, AssemblyCoupling>();
    final inDeg = Map<String, Int>();
    final dependents = Map<String, Array<String>>();
    for (c in couples) {
      byDriven.set(c.driven, c);
      inDeg.set(c.driven, 0);
    }
    for (c in couples) {
      for (t in c.terms) {
        if (byDriven.exists(t.joint)) {
          inDeg.set(c.driven, (inDeg.get(c.driven) ?? 0) + 1);
          var list = dependents.get(t.joint);
          if (list == null) {
            list = [];
            dependents.set(t.joint, list);
          }
          if (!list.contains(c.driven)) list.push(c.driven);
        }
      }
    }
    final queue:Array<String> = [];
    for (c in couples) {
      if ((inDeg.get(c.driven) ?? 0) == 0) queue.push(c.driven);
    }
    final ordered:Array<AssemblyCoupling> = [];
    final visited = Map<String, Bool>();
    var head = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      final couple = byDriven.get(cur);
      if (couple != null) {
        ordered.push(couple);
        visited.set(cur, true);
      }
      final deps = dependents.get(cur);
      if (deps == null) continue;
      for (dep in deps) {
        final next = (inDeg.get(dep) ?? 0) - 1;
        inDeg.set(dep, next);
        if (next == 0) queue.push(dep);
      }
    }
    final cyclic:Array<AssemblyCoupling> = [];
    for (c in couples) {
      if (!visited.exists(c.driven)) cyclic.push(c);
    }
    return {ordered: ordered, cyclic: cyclic};
  }

  public static function evaluateCouples(mates:Array<AssemblyMate>,
      couples:ReadonlyArray<AssemblyCoupling>):Array<AssemblyMate> {
    if (couples.length == 0) return mates;
    final topo = topologicalCouples(couples);
    if (topo.ordered.length == 0) return mates;

    final valuesByKey = Map<String, Float>();
    for (m in mates) {
      if (m.isKinematic()) valuesByKey.set(mateCanonicalKey(m), m.value);
    }
    final drivenUpdated = Map<String, Float>();
    for (c in topo.ordered) {
      var q = c.offset;
      for (t in c.terms) {
        q += t.ratio * (valuesByKey.get(t.joint) ?? 0.0);
      }
      valuesByKey.set(c.driven, q);
      drivenUpdated.set(c.driven, q);
    }

    final out:Array<AssemblyMate> = [];
    for (m in mates) {
      if (m.isKinematic()) {
        final updatedVal = drivenUpdated.get(mateCanonicalKey(m));
        if (updatedVal != null) {
          out.push(m.withValue(updatedVal));
          continue;
        }
      }
      out.push(m);
    }
    return out;
  }

  public static function checkKinematicMateLimits(mates:ReadonlyArray<AssemblyMate>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    for (m in mates) {
      if (!m.isKinematic()) continue;
      final minVal = m.min;
      final maxVal = m.max;
      if (minVal != null && maxVal != null && minVal > maxVal) continue;
      if ((minVal != null && m.value < minVal - 1e-9) || (maxVal != null && m.value > maxVal + 1e-9)) {
        final ownerId = mateOwnerId(m);
        final loStr = minVal != null ? '$minVal' : "-inf";
        final hiStr = maxVal != null ? '$maxVal' : "+inf";
        diagnostics.push(ComponentDiagnostic("assembly.mateValueOutOfRange", ownerId,
          'Mate "$ownerId" value (${m.value}) is outside limits [$loStr, $hiStr]', Error, m.offset));
      }
    }
  }
}
