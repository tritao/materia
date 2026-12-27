package app.project;

import cadkit.modeling.AssemblyMateSolver;
import cadkit.parametric.GeometricConnectors;
import cadkit.parametric.GeometricConnectors.GeometricCandidates;
import cadkit.parametric.GeometricConnectors.GeometricFeatureKind;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.project.JsonText;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** A connector the editor added to a generated component (a face captured for a mate). */
@:wire typedef AssemblyOverlayConnector = {
  @:id(1) var component:String;
  @:id(2) var connector:AssemblyConnector;
}

/** The mates authored in the editor over a generated assembly, as saved in the project scene record. */
@:wire typedef AssemblyMateOverlayRecord = {
  @:id(1) var connectors:Array<AssemblyOverlayConnector>;
  @:id(2) var mates:Array<AssemblyMate>;
  /** Joints made from mates (see `ProjectAssemblyMates.withJoint`). */
  @:id(3) @:optional var joints:Array<KinematicJoint>;
}

/**
  Mates authored in the editor over a project's generated assembly (plan
  C4.5): the project process owns the definition, so the editor keeps its
  mates, and the face connectors they name, beside it and lays them over it
  (`effective`). Face connectors are captured from the face descriptors the
  project wrote into its artifact and framed again from them after every
  rebuild (`reframe`). Immutable: an edit makes a new overlay, so undo is a
  swap.
 */
class ProjectAssemblyMates {
  public final connectors:Array<AssemblyOverlayConnector>;
  public final mates:Array<AssemblyMate>;
  public final joints:Array<KinematicJoint>;

  public function new(?connectors:Array<AssemblyOverlayConnector>,
      ?mates:Array<AssemblyMate>,
      ?joints:Array<KinematicJoint>) {
    this.connectors = connectors?.copy() ?? [];
    this.mates = mates?.copy() ?? [];
    this.joints = joints?.copy() ?? [];
  }

  public static function empty():ProjectAssemblyMates return ProjectAssemblyMates();

  public static function decode(text:Null<String>):ProjectAssemblyMates {
    if (text == null || text == "") return empty();
    final record:AssemblyMateOverlayRecord = switch JsonWire.decode<AssemblyMateOverlayRecord>(text) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return ProjectAssemblyMates(record.connectors, record.mates, record.joints);
  }

  public function encode():String {
    final record:AssemblyMateOverlayRecord = joints.length > 0
      ? {connectors: connectors, mates: mates, joints: joints}
      : {connectors: connectors, mates: mates};
    return JsonWire.encode(record);
  }

  public function isEmpty():Bool return mates.length == 0 && connectors.length == 0 && joints.length == 0;

  /** The generated definition with this overlay's connectors and mates added; validated, with the mates checked against their faces. */
  public function effective(generated:AssemblyDefinition):AssemblyDefinition {
    var copy:AssemblyDefinition = switch JsonWire.decode<AssemblyDefinition>(JsonWire.encode(generated)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    };
    for (added in connectors) {
      var found = false;
      for (component in copy.definitions) {
        if (component.id == added.component) {
          for (existing in component.connectors) {
            if (existing.name == added.connector
              .name) {
              throw 'Component "${added.component}" already has a connector named "${added.connector.name}"';
            }
          }
          component.connectors.push(added.connector);
          found = true;
        }
      }
      if (!found) throw 'The project no longer has component "${added.component}"';
    }
    for (joint in joints) copy.joints.push(joint);
    if (mates.length > 0) {
      final all = copy.mates?.copy() ?? [];
      for (mate in mates) all.push(mate);
      copy = {
        schemaVersion: copy.schemaVersion,
        id: copy.id,
        lengthUnit: copy.lengthUnit,
        definitions: copy.definitions,
        occurrences: copy.occurrences,
        joints: copy.joints,
        couplings: copy.couplings,
        assemblies: copy.assemblies,
        exposedConnectors: copy.exposedConnectors,
        mates: all,
        actuators: copy.actuators,
        encoders: copy.encoders,
        elasticNetworks: copy.elasticNetworks,
        sensors: copy.sensors,
        switches: copy.switches
      };
    }
    AssemblyDefinitionCodec.validate(copy);
    GeometricConnectors.checkMates(copy);
    return copy;
  }

  /**
    This overlay with its face connectors framed again from the components' current face descriptors
    (`faceDescriptors` by component id). Throws `GeometricConnectorError` when a face is lost or ambiguous.
   */
  public function reframe(generated:AssemblyDefinition, faceDescriptors:Map<String, String>):ProjectAssemblyMates {
    if (connectors.length == 0) return this;
    final framed = GeometricConnectors.reframe(effective(generated),
      (scope, component) -> {
        final descriptors = scope == "" ? faceDescriptors.get(component) : null;
        return descriptors == null ? [] : [GeometricCandidates.ofDescriptors(descriptors)];
      });
    final next:Array<AssemblyOverlayConnector> = [];
    for (added in connectors) {
      for (component in framed.definitions) {
        if (component.id
          == added.component) {
          for (connector in component.connectors) {
            if (connector.name
              == added.connector.name) {
              next.push({
                component: added.component,
                connector: connector
              });
            }
          }
        }
      }
    }
    return ProjectAssemblyMates(next, mates, joints);
  }

  /**
    The name of the connector on face `faceIndex` of `component`, and the overlay that has it: an existing
    connector that `descriptors` place on that face is reused, else one is captured as "face<index>". A rebuild
    can renumber faces while connectors follow theirs, so a connector's name does not say which face it is on;
    when another face's connector has the name, the new one is "face<index>-2" and so on.
   */
  public function faceConnector(component:String, faceIndex:Int, descriptors:Null<String>,
      ?reserved:Array<String>):{
        name:String,
        overlay:ProjectAssemblyMates
      } {
    if (descriptors
      == null) {
      throw 'Component "$component" has no face descriptors; rebuild the project to mate its faces';
    }
    final candidates = GeometricCandidates.ofDescriptors(descriptors);
    final taken = Map<String, Bool>();
    for (added in connectors) {
      if (added.component == component) {
        final geometric = GeometricConnectors.reference(added.connector);
        if (geometric != null && !geometric.flip
          && GeometricConnectors.faceIndexAmong(candidates, added.connector) == faceIndex) {
          return {
            name: added.connector.name,
            overlay: this
          };
        }
        taken.set(added.connector.name, true);
      }
    }
    // Components can also have connectors supplied by the generator.
    if (reserved != null) {
      for (name in reserved) taken.set(name, true);
    }
    var base = "face" + faceIndex, name = base, suffix = 2;
    while (taken.exists(name)) name = base + "-" + suffix++;
    final connector = GeometricConnectors.captureDescribed(name, descriptors, faceIndex);
    final next = connectors.copy();
    next.push({component: component, connector: connector});
    return {name: name, overlay: ProjectAssemblyMates(next, mates, joints)};
  }

  /** The feature face `faceIndex` offers a mate, from its component's `descriptors`; null when it offers none. */
  public static function describedFeature(descriptors:Null<String>, faceIndex:Int):Null<GeometricFeatureKind> {
    if (descriptors == null) return null;
    final records = JsonText.parse(descriptors, "the feature descriptors").asList();
    if (records == null) return null;
    for (raw in records) {
      final record = raw.asObject();
      if (record != null && record.int("index") == faceIndex) {
        final feature = record.string("feature");
        return switch feature {
          case "plane":
            GeometricFeatureKind.Plane;
          case "axis":
            GeometricFeatureKind.Axis;
          case "sphere":
            GeometricFeatureKind.Sphere;
          case "circle":
            GeometricFeatureKind.Circle;
          case "line":
            GeometricFeatureKind.Line;
          default:
            null;
        };
      }
    }
    return null;
  }

  public function withMate(mate:AssemblyMate):ProjectAssemblyMates {
    for (existing in mates) {
      if (existing.id == mate.id) throw 'A mate named "${mate.id}" already exists';
    }
    final next = mates.copy();
    next.push(mate);
    return ProjectAssemblyMates(connectors, next, joints);
  }

  /** This overlay without mate `id`, and without the face connectors no remaining mate names. */
  public function withoutMate(id:String):ProjectAssemblyMates {
    final next = [for (mate in mates) if (mate.id != id) mate];
    if (next.length == mates.length) throw 'There is no mate named "$id"';
    return ProjectAssemblyMates([for (added in connectors) if (usedBy(added, next, joints)) added], next, joints);
  }

  /**
    This overlay with `conversion`'s joint (and the connectors it needs) in place of the mates it replaces; the
    face connectors only those mates named go too.
   */
  public function withJoint(conversion:cadkit.modeling.AssemblyMateJoints.AssemblyMateJointConversion):ProjectAssemblyMates {
    final remaining = [for (mate in mates) if (!conversion.mates.contains(mate.id)) mate];
    final nextJoints = joints.copy();
    nextJoints.push(conversion.joint);
    final kept = [for (added in connectors) if (usedBy(added, remaining, nextJoints)) added];
    kept.push({component: conversion.parentComponent, connector: conversion.parentConnector});
    kept.push({component: conversion.childComponent, connector: conversion.childConnector});
    return ProjectAssemblyMates(kept, remaining, nextJoints);
  }

  /** A mate id not yet used, from `prefix`. */
  public function freshId(prefix:String):String {
    var index = mates.length + 1;
    while (true) {
      final candidate = prefix + index;
      var taken = false;
      for (mate in mates) {
        if (mate.id == candidate) taken = true;
      }
      if (!taken) return candidate;
      index++;
    }
  }

  /**
    Places the parts by the generated assembly's mates and this overlay's, starting from `state` (a configuration of
    `effective(generated)`); the result keeps every coordinate the mates did not move.
   */
  public function solve(generated:AssemblyDefinition, state:AssemblyStateRecord):{
    result:AssemblyMateSolveResult,
    state:AssemblyStateRecord
  } {
    final definition = effective(generated);
    final result = AssemblyMateSolver.solve(definition, state);
    return {
      result: result,
      state: AssemblyMateSolver.merge(definition, state, result.rootPoses, result.jointCoordinates)
    };
  }

  /** Whether a remaining mate or joint names `added` (on any occurrence of its component). */
  static function usedBy(added:AssemblyOverlayConnector,
      remaining:Array<AssemblyMate>, joints:Array<KinematicJoint>):Bool {
    final name = added.connector.name;
    for (mate in remaining) {
      if (mate.firstConnector == name || mate.secondConnector == name) return true;
    }
    for (joint in joints) {
      if (joint.parentConnector == name || joint.childConnector == name) return true;
    }
    return false;
  }
}
