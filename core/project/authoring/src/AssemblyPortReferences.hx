package materia.project.authoring;

import materia.component.Blueprint;
import materia.component.ComponentDiagnostic;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.project.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.expression.Value;

/** Port references (`occurrenceId.portName`): parsing, validation, and the frames and promoted ports they name. */
internal class AssemblyPortReferences {
  /**
   * A port that names a face of the occurrence's solid (`face:<selector>`, or `face-min:<name>` / `face-max:<name>` for
   * an end of a round face). No blueprint declares it: its frame comes from the compiled solid, as a topology port's does.
   */
  public static function isFacePort(portName:String):Bool
    return portName.startsWith("face:") || portName.startsWith("face-min:") || portName.startsWith("face-max:");

  public static function resolvedLocalPortPose(occ:ResolvedOccurrence, portName:String,
      extraPortFrames:Null<Map<String, Map<String, BlueprintPose>>>):Null<BlueprintPose> {
    final port = occ.blueprint?.port(portName);
    if (port != null) {
      if (port.anchor is DatumFrame(pose)) return pose;
    }
    return extraPortFrames?.get(occ.id)?.get(portName);
  }

  public static function validatePortRef(ref:String, ownerKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic('assembly.invalid$ownerKind', ownerId,
        'Invalid port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve mates to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.mateMissingOccurrence", ownerId,
        'Port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint != null && occ.blueprint.port(parsed.portName) == null && !isFacePort(parsed.portName)) {
      diagnostics.push(ComponentDiagnostic("assembly.mateMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
    }
  }

  public static function validateConnectionEndpoint(ref:String, connKind:String, ownerId:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>):Void {
    final parsed = splitPortRef(ref);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidConnection", ownerId,
        'Invalid connection port reference "$ref" (expected "<occurrenceId>.<portName>")', Error, offset));
      return;
    }
    if (unresolvedById.exists(parsed.occId)) return; // Preserve connections to missing-package occurrences cleanly.
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionMissingOccurrence", ownerId,
        'Connection port reference "$ref" names unknown occurrence #${parsed.occId}', Error, offset));
      return;
    }
    if (occ.blueprint == null) return;
    final port = occ.blueprint.port(parsed.portName);
    if (port == null) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionMissingPort", ownerId,
        'Occurrence #${parsed.occId} ("${occ.componentId}") has no port "${parsed.portName}"', Error, offset));
      return;
    }
    if (connKind.trim() == "") return;
    final declaredDomain = portServiceDomain(port);
    if (declaredDomain != null) {
      if (!domainMatches(connKind, declaredDomain)) {
        diagnostics.push(ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
          'Connection kind "$connKind" is incompatible with port "$ref" service domain "$declaredDomain"', Error,
          offset));
      }
    } else if (port.kind.trim() != "" && !domainMatches(connKind, port.kind)) {
      diagnostics.push(ComponentDiagnostic("assembly.connectionKindMismatch", ownerId,
        'Connection kind "$connKind" is incompatible with port "$ref" kind "${port.kind}"', Error, offset));
    }
  }

  static function portServiceDomain(port:BlueprintPort):Null<String> {
    for (key in ["service", "domain", "serviceDomain", "connectionKind"]) {
      switch port.metadata.get(key) {
        case Text(s) if (s.trim() != ""):
          return s.trim();
        default:
      }
    }
    return null;
  }

  static function domainMatches(connKind:String, candidate:String):Bool {
    final a = connKind.trim().toLowerCase();
    final b = candidate.trim().toLowerCase();
    if (a == "" || b == "") return true;
    if (a == b) return true;
    if (b.endsWith("." + a) || a.endsWith("." + b)) return true;
    if (a.startsWith(b + ".") || b.startsWith(a + ".")) return true;
    final aSplit = a.splitOnce(".");
    if (aSplit != null && aSplit.before != "") {
      final aRoot = aSplit.before;
      if (b == aRoot || b.endsWith("." + aRoot)) return true;
    }
    return false;
  }

  public static function resolvePromotedPort(name:String, target:String, offset:Int,
      resolvedById:Map<String, ResolvedOccurrence>, unresolvedById:Map<String, UnresolvedOccurrence>,
      diagnostics:Array<ComponentDiagnostic>,
      ?extraPortFrames:Map<String, Map<String, BlueprintPose>>):Null<BlueprintPort> {
    final parsed = splitPortRef(target);
    if (parsed == null) {
      diagnostics.push(ComponentDiagnostic("assembly.invalidPort", name,
        'Invalid promoted port target "$target" (expected "<occurrenceId>.<portName>")', Error, offset));
      return null;
    }
    if (unresolvedById.exists(parsed.occId)) return null;
    final occ = resolvedById.get(parsed.occId);
    if (occ == null) {
      diagnostics.push(ComponentDiagnostic("assembly.portMissingOccurrence", name,
        'Promoted port "$name" references unknown occurrence #${parsed.occId}', Error, offset));
      return null;
    }
    if (occ.blueprint == null) return null;
    final childPort = occ.blueprint.port(parsed.portName);
    if (childPort == null) {
      diagnostics.push(ComponentDiagnostic("assembly.portMissingTarget", name,
        'Promoted port "$name": occurrence #${parsed.occId} has no port "${parsed.portName}"', Error, offset));
      return null;
    }
    final anchor:PortAnchor = switch childPort.anchor {
      case DatumFrame(localPose): DatumFrame(occ.pose.compose(localPose));
      case TopologyAnchor(sel):
        final resolvedLocal = extraPortFrames?.get(occ.id)?.get(parsed.portName);
        resolvedLocal != null
          ? DatumFrame(occ.pose.compose(resolvedLocal))
          : TopologyAnchor(TopologySelector(occ.id, sel.kind, sel.selector));
    };
    final meta = Map<String, Value>();
    for (k => v in childPort.metadata) meta.set(k, v);
    meta.set("promotedFrom", Text(target));
    return BlueprintPort(name, childPort.kind, anchor, meta);
  }

  public static function occurrenceIdFromPortRef(ref:String):Null<String> {
    final parsed = splitPortRef(ref);
    return parsed?.occId;
  }

  public static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.splitOnce(".");
    if (pair == null || pair.before == "" || pair.after == "") return null;
    final occId = pair.before.trim();
    final portName = pair.after.trim();
    // Element names, which a face port carries, have dots of their own.
    if (occId == "" || portName == "" || (portName.contains(".") && !isFacePort(portName))) return null;
    return {occId: occId, portName: portName};
  }
}
