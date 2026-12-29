package materia.machine.extrusion;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.TypedProperty;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.project.SceneArtifact.SceneArtifactData;

/** A rectangular, bracketed frame. Dimensions describe the outside of the stock,
 * in mm; cap plates add 2 mm at either end. One-cell fully open sections only.
 * This is a geometric assembly, with no load or stiffness certification.
 */
class ExtrusionFrameBuilder {

  public function new(public final profile:String = "I5-1x1", public final width:Float = 400,
      public final depth:Float = 300, public final height:Float = 300) {
    final section = ExtrusionProfile(profile);
    final g = section.series.grid;
    if (section.spec.columns != 1 || section.spec.rows != 1 || section.spec.openFaces != 15)
      throw "Frame builder requires a fully open single-cell profile";
    for (value in [width, depth, height]) {
      if (!Math.isFinite(value) || value < 6 * g)
        throw 'Frame dimensions must each be at least ${6 * g} mm to clear the corner hardware';
    }
  }

  public function build():MachineAssembly {
    final result = MachineAssembly();
    final section = ExtrusionProfile(profile);
    final g = section.series.grid;
    final bracket = ExtrusionAccessory.bracket(section.series.id);
    final t = bracket.thickness();
    var screwLength = 4.0;
    for (length in [4, 5, 6, 8, 10, 12, 16, 20, 25]) {
      if (length <= t + section.series.depth * 0.6 - 0.1)
        screwLength = length;
    }
    for (y in 0...2) {
      for (x in 0...2) {
        final id = 'post-$x-$y';
        result.addComponent(id, ExtrusionMember(profile, height),
          AssemblyFrames.translation(x == 0 ? g / 2 : width - g / 2, y == 0 ? g / 2 : depth - g / 2, 0));
        result.addMemberConnector(id, "frame-origin", AssemblyFrames.identity());
        if (x != 0 || y != 0) {
          result.addMemberConnector("post-0-0", id, AssemblyFrames.translation(x * (width - g), y * (depth - g), 0));
          result.addMate(id + "-seat", "fixed", "post-0-0", id, id, "frame-origin");
        }
        for (end in 0...2) {
          final cap = id + '-cap-$end';
          result.addComponent(cap, ExtrusionAccessory.cap(profile));
          result.addMate(cap + "-seat", "fixed", id, end == 0 ? "start" : "cap-end", cap, "mount");
        }
      }
    }
    for (level in 0...2) {
      final z = level == 0 ? g / 2 : height - g / 2;
      final station = z + (level == 0 ? 1 : -1) * (1.05 * g + t);
      final brackets:Map<String, String> = [];
      for (y in 0...2) {
        for (x in 0...2) {
          for (axis in 0...2) {
            final post = 'post-$x-$y';
            final face = if (axis == 0)(if (x == 0) 0 else 2) else if (y == 0) 1 else 3;
            final id = 'bracket-$level-$x-$y-$axis';
            var frame = section.slotFrame(face, 0, station);
            if (level == 1) frame = AssemblyFrames.compose(frame, AssemblyFrame(0, 0, 0, 0, 1, 0, 0));
            result.addMemberConnector(post, id, frame);
            result.addComponent(id, ExtrusionAccessory.bracket(section.series.id));
            result.addMate(id + "-seat", "fixed", post, id, id, "mount");
            brackets.set('$x-$y-$axis', id);
            for (side in ["post", "rail"]) {
              final nut = id + "-" + side + "-nut";
              final screw = id + "-" + side + "-screw";
              result.addComponent(nut, ExtrusionAccessory.nut(section.series.id, section.series.bracketThread));
              result.addMate(nut + "-seat", "fixed", id, side == "post" ? "mount" : "cross-mount", nut, "mount");
              // Length covers the bracket and slot nut without reaching the groove floor.
              result.addComponent(screw, bracket.screw(screwLength));
              result.addMate(screw + "-seat", "fixed", id, side == "post" ? "screw-0" : "cross-screw-0", screw, "head");
            }
          }
        }
      }
      for (axis in 0...2) {
        for (side in 0...2) {
          final length = (axis == 0 ? width : depth) - 2 * g;
          final rail = 'rail-$level-$axis-$side';
          result.addComponent(rail, ExtrusionMember(profile, length, 0.55 * g / length));
          final parent = brackets.get(axis == 0 ? '0-$side-0' : '$side-0-1');
          if (parent == null) throw "Frame corner missing";
          result.addMate(rail + "-seat", "fixed", parent, "cross-mount", rail, "slot-1-0");
        }
      }
    }
    result.validate();
    return result;
  }

  public function artifact():SceneArtifactData {
    final assembly = build();
    final document = Document();
    try {
      // The artifact is immutable. Share equal local prototypes while generating it so
      // repeated hardware computes its CAD mass only once; build() still owns distinct parts.
      final prototypes:Map<String, materia.machine.component.MachineComponent> = [];
      for (entry in assembly.components()) {
        final key = MachineAssembly.definitionKey(entry.id, entry.component);
        final prototype = prototypes.get(key);
        if (prototype == null) prototypes.set(key, entry.component);
        else assembly.replaceComponent(entry.id, prototype);
      }
      for (entry in assembly.components()) {
        final type = entry.component.type;
        if (type == null) throw "Frame component has no recipe type: " + entry.id;
        final definition = MachineKitDocuments.define(document, type, entry.component.values());
        final instance = document.createInstance(entry.id, definition);
        instance.restoreProperty("machinekit.occurrence", TypedProperty.text("machinekit.occurrence", entry.id));
      }
      ExtrusionFrameSettings.write(document, this);
      final base = AssemblyPreview.scene(assembly, "rectangular-extrusion-frame");
      final artifact:SceneArtifactData = {
        extensions: base.extensions,
        lengthUnit: base.lengthUnit,
        metresPerUnit: base.metresPerUnit,
        parts: base.parts,
        assemblyDefinition: base.assemblyDefinition,
        assemblyState: base.assemblyState,
        presentation: base.presentation,
        recipeDocument: DocumentCodec.encode(document),
        recipeDiagnostics: [SupplierExtrusions.has(profile)
          ? "Nominal supplier CAD sections; hardware geometry is generic. Alloy, tolerances and frame load capacity are unverified."
          : "Generic extrusion sections and hardware are approximate; frame load capacity has not been assessed."],
        machining: base.machining,
        mobileBase: base.mobileBase,
        missions: base.missions,
        robotTools: base.robotTools,
        robotSensors: base.robotSensors,
        machineMotion: base.machineMotion,
        controllers: base.controllers,
        signals: base.signals,
        project: base.project,
        printing: base.printing,
        wireCutting: base.wireCutting
      };
      MachineKitRecipes.forget(document);
      document.close();
      return artifact;
    } catch (failure:Exception) {
      MachineKitRecipes.forget(document);
      document.close();
      throw failure;
    }
  }
}
