package materia.machine.component;

import materia.cad.modeling.Part;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParameterRole;
import materia.cad.parametric.recording.DocumentBuilder;
using materia.cad.sheetmetal.SheetDocumentBuilder;
import std.collections.ReadonlyArray;

/** A part's saved recording and its top-level steps (history row id, label with its group, faces it made). */
typedef RecordedHistory = {document:String, steps:Array<{id:Int, label:String, faces:Array<Int>}>};

/** What a part records, as `PartRecordings.content` gives it: the recording's hash and the datum frames it declares. */
typedef RecordedContent = {key:String, datums:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>};

/**
 * What `MachineComponent` does with a part's recording (`MachineComponent.record`): the derived holes as a last step, the
 * check that recipe inputs and editable dimensions are one set, and the solid and saved form taken from it.
 */
class PartRecordings {
  /**
   * `component`'s recording at `detail`, derived holes included, or null when it does not record its geometry. The caller
   * closes it. The holes a joint derives (`MachineComponent.machine`) are one more step, `Fasteners`, at the end, so the
   * solid, the history and the hole table carry the same holes.
   */
  public static function document(component:MachineComponent, detail:ComponentDetail):Null<Document> {
    final builder = recorder(component, detail, component.recordingDocumentId(detail));
    if (builder == null) return null;
    defer builder.close();
    final document = builder.finish();
    try {
      checkParameters(component, document);
      return document;
    } catch (error:Exception) {
      document.close();
      throw error;
    }
  }

  /** The id a recording is saved under to be hashed (`content`): the saved document takes its id from that hash. */
  static final KEYED = materia.cad.parametric.DocumentId("document-recording");

  /**
   * What `component` records at `detail`, as the hash of the recording saved before it is evaluated, with the datums it
   * declares; null when it does not record. Two recordings with the same hash evaluate to the same solid, whatever the part
   * read to make them, so the hash is what its solid, history and datums are cached under.
   */
  public static function content(component:MachineComponent, detail:ComponentDetail):Null<RecordedContent> {
    final builder = recorder(component, detail, KEYED);
    if (builder == null) return null;
    defer builder.close();
    final key = builder.digest();
    final datums = datumFrames(component, builder);
    return {key: key, datums: datums};
  }

  /** The named datum frames `builder` declares, in the part's own frame: a datum's normal is the frame's +Z, its x direction +X. */
  static function datumFrames(component:MachineComponent,
      builder:DocumentBuilder):Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> {
    final frames = Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (datum in builder.datums()) {
      final p = datum.plane;
      if (frames.exists(datum.name))
        throw 'Recorded part "${component.designation}" declares datum "${datum.name}" twice';
      frames.set(datum.name, BoltedFace.frameOf({x: p.origin.x, y: p.origin.y, z: p.origin.z}, {
        x: p.normal.x,
        y: p.normal.y,
        z: p.normal.z
      },
        {x: p.xDirection.x, y: p.xDirection.y, z: p.xDirection.z}));
    }
    return frames;
  }

  /** `component`'s steps at `detail` recorded into a new builder for document `id`, its output set; null when it does not record. */
  static function recorder(component:MachineComponent, detail:ComponentDetail,
      id:materia.cad.parametric.DocumentId):Null<DocumentBuilder> {
    final builder = DocumentBuilder(id, materia.machine.catalog.SupplierLibraries.assetStore());
    try {
      // The recipe's inputs are the document's editable parameters, declared before the part draws.
      declareInputs(component, builder);
      final body = component.record(builder, detail);
      if (body == null) {
        builder.close();
        return null;
      }
      // The envelope is the part's outer clearance volume: the joints' holes are not part of it.
      final cuts:ReadonlyArray<materia.cad.parametric.HoleSpec> = detail == ComponentDetail.Envelope
        ? [] : component.machinedCuts();
      final recordedBody = body;
      var result = recordedBody;
      // A sheet part's holes are cut in its blank, so its flat pattern carries them.
      final sheet = recordedBody as? materia.cad.sheetmetal.SheetFeature;
      if (cuts.length > 0) {
        builder.group("Fasteners", () -> {
          final target = sheet;
          result = builder.label(target != null ? builder.sheetHoles(target, cuts)
            : builder.holes(recordedBody, cuts), "Derived holes");
        });
      }
      builder.output(result);
      return builder;
    } catch (error:Exception) {
      builder.close();
      throw error;
    }
  }

  /** A solid recorded and evaluated on its own (a mass envelope, a drawing another drawing stands in for); the caller owns it. */
  public static function evaluate(build:(DocumentBuilder) -> Feature):Part {
    final assets = materia.machine.catalog.SupplierLibraries.assetStore();
    defer assets.close();
    return solid(DocumentBuilder.build(b -> b.output(build(b)), assets));
  }

  /** A new solid of `document`'s result, which it closes. Its faces keep the recording's face numbering. */
  public static function solid(document:Document):Part {
    defer document.close();
    final part = Part(document.result().cloneShape());
    return part;
  }

  /** `document` saved, as a scene history carries it; closes it. */
  public static function encoded(document:Document):String {
    defer document.close();
    final text = DocumentCodec.encode(document);
    return text;
  }

  /**
   * Every numeric input of the component's recipe as an editable named parameter of `builder`, by name: how every
   * recording of the part starts, so `record` finds its inputs declared.
   */
  public static function declareInputs(component:MachineComponent, builder:DocumentBuilder):Void {
    final recipe = component.componentType();
    if (recipe == null) return;
    final inputs = recipe.declaredInputs();
    final values = ComponentRecipeSupport.resolve(inputs, component.values());
    for (parameter in inputs) {
      switch parameter.type {
        case Scalar | Length | Angle: builder.length(parameter.name, values.number(parameter.name));
        case Count: builder.count(parameter.name, values.integer(parameter.name));
        case _:
      }
    }
  }

  /** The part's values with the recipe's defaults for those it leaves out (a part saves a default by omitting it). */
  static function resolved(component:MachineComponent, recipe:ComponentType):ComponentValues
    return ComponentRecipeSupport.resolve(recipe.parameters(), component.values());

  /**
   * The recipe's numeric inputs are the document's editable named parameters, by name and value, and every editable named
   * parameter is a recipe input: values computed from others are recorded as derived, values from stock or a catalogue as
   * fixed. So an editor override of a recipe input and the dimension it changes are the same thing.
   */
  static function checkParameters(component:MachineComponent, document:Document):Void {
    final recipe = component.componentType();
    final designation = component.designation;
    final inputs = Map<String, Float>();
    final values = recipe == null ? null : resolved(component, recipe);
    if (recipe != null && values != null) {
      for (parameter in recipe.parameters()) {
        switch parameter.type {
          case Scalar | Length | Angle:
            inputs.set(parameter.name, values.number(parameter.name));
          case Count:
            inputs.set(parameter.name, values.integer(parameter.name));
          case _:
        }
      }
    }
    for (name => value in inputs) {
      final named:Null<materia.cad.parametric.NamedParameter> = try document.parameter(name) catch (_:Exception) null;
      if (named == null)
        throw 'Recorded part "$designation": recipe input "$name" is not a named parameter of its document';
      if (named.role != ParameterRole.Editable)
        throw 'Recorded part "$designation": recipe input "$name" is recorded as ${named.role}';
      if (Math.abs(named.value - value) > 1e-9 * Math.max(1, Math.abs(value)))
        throw 'Recorded part "$designation": "$name" is ${named.value} in the document but $value in the recipe';
    }
    for (named in document.namedParameters()) {
      if (named.role == ParameterRole.Editable && !inputs.exists(named.name))
        throw 'Recorded part "$designation": editable parameter "${named.name}" is not a recipe input; record it as derived or fixed';
    }
  }
}
