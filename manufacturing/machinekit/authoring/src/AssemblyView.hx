package machinekit.authoring;

import cadkit.modeling.AssemblyState;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import std.document.Block;

/** A directed source relation that evaluated part of a placement. It is not an editable constraint of the view. */
typedef DirectedPlacement = {
  /** Source block ID of the `faceMate` or `coaxialMate`. */
  var relation:String;
  /** Occurrence ID the relation measures from. */
  var parent:String;
  /** World coordinates the relation drives. */
  var axes:Array<String>;
  /** Whether the relation also evaluates orientation. */
  var orientation:Bool;
}

typedef AssemblyViewOccurrence = {
  /** Authored occurrence path within its source document. */
  var path:String;
  /** ID of the occurrence in the published definition and of its CAD instance. */
  var occurrenceId:String;
  /** The block that authors the occurrence. */
  var source:Block;
  /** Referenced project part, or null for a generated component. */
  var part:Null<String>;
  /** Empty when no directed rule evaluated this placement. */
  var directed:Array<DirectedPlacement>;
}

/**
 * A read-only evaluation of one recipe assembly as ProjectKit data. Linked parts are roots
 * whose solved frames are root poses of the transient state. Their directed relations stay in the
 * HXD source, so this snapshot is not a lossless structural assembly: do not save or export it,
 * or simulate the linked roots as if they were unconstrained.
 */
class AssemblyView {
  final structure:AssemblyDefinition;
  final configuration:AssemblyStateRecord;
  final entries:Array<AssemblyViewOccurrence>;

  function new(structure:AssemblyDefinition, configuration:AssemblyStateRecord, entries:Array<AssemblyViewOccurrence>) {
    this.structure = structure;
    this.configuration = configuration;
    this.entries = entries;
  }

  /** A fresh copy: changes by a consumer never reach this view. */
  public function definition():AssemblyDefinition
    return AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(structure));

  /** A fresh copy of the evaluated configuration. */
  public function state():AssemblyStateRecord return AssemblyDefinitionCodec.decodeState(structure,
    AssemblyDefinitionCodec.encodeState(structure, configuration));

  /** In authored order: generated components, then linked parts. */
  public function occurrences():Array<AssemblyViewOccurrence> return [for (entry in entries) copy(entry)];

  public function occurrence(path:String):AssemblyViewOccurrence {
    for (entry in entries) if (entry.path == path) return copy(entry);
    throw new Exception("Unknown occurrence path " + path);
  }

  static function copy(entry:AssemblyViewOccurrence):AssemblyViewOccurrence return {
    path: entry.path,
    occurrenceId: entry.occurrenceId,
    source: entry.source,
    part: entry.part,
    directed: [for (rule in entry.directed) {
      relation: rule.relation,
      parent: rule.parent,
      axes: rule.axes.copy(),
      orientation: rule.orientation
    }]
  };

  /** Read the accepted CAD placements. Nothing here writes to the CAD document or the source. */
  internal static function publish(source:RecipeDocument, assembly:RecipeAssembly, cad:Document):AssemblyView {
    final machine = assembly.machine;
    final generated = machine.components().length == 0 ? null : machine.definition();
    final definition:AssemblyDefinition = generated ?? {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "recipe-assembly",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [],
      joints: []
    };
    final parts = new Map<String, String>();
    for (part in assembly.linked) {
      final componentId = "linked:" + part.key;
      if (!definition.definitions.exists(entry -> entry.id == componentId))
        definition.definitions.push({id: componentId, connectors: []});
      definition.occurrences.push({id: part.id, definition: componentId, initialPose: part.pose});
      parts.set(part.id, part.key);
    }

    final instances = new Map<String, InstanceElement>();
    for (element in cad.allElements()) if (element.kind == "instance") {
      final property = element.property(RecipeDocument.occurrenceProperty)
        ?? throw new Exception("Missing occurrence");
      instances.set(cast(property.value, String), cast(element, InstanceElement));
    }
    final state = new AssemblyState(definition);
    for (part in assembly.linked) {
      final instance = instances.get(part.id) ?? throw new Exception("Missing instance for #" + part.id);
      state.setRootPose(part.id, PlacementFrames.toAssemblyFrame(cad.worldPlacement(instance)));
    }

    final blocks = source.document.roots[0].children;
    final entries:Array<AssemblyViewOccurrence> = [];
    for (occurrence in definition.occurrences) {
      final id = occurrence.id;
      final block = blocks.find(candidate -> candidate.id == id)
        ?? throw new Exception("Missing source for occurrence #" + id);
      final directed:Array<DirectedPlacement> = [];
      for (mate in assembly.mates) if (mate.child == id)
        directed.push({relation: mate.id, parent: mate.parent, axes: [mate.axis], orientation: false});
      for (mate in assembly.coaxial) if (mate.child == id) directed.push({
        relation: mate.id,
        parent: mate.parent,
        axes: ["x", "y", "z"].filter(axis -> mate.drives(axis)),
        orientation: true
      });
      entries.push({path: id, occurrenceId: id, source: block, part: parts.get(id), directed: directed});
    }
    return new AssemblyView(definition, state.record(), entries);
  }
}
