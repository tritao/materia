import materia.assembly.AssemblyFrames as F;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** A plate with a window, recorded by overriding `record`: length and width are recipe inputs, thickness is ground stock. */
class RecordedTestPlate extends MachineComponent {
  public static final recipe = Once<ComponentType>();

  static function parameters():Array<materia.machine.component.ComponentParameter> return [
    P.length("length", 120),
    P.length("width", 80)
  ];

  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("test.recorded-plate",
    parameters(), v -> RecordedTestPlate(v)).numbered(_ -> "TEST-RECORDED-PLATE"));

  /** What the subclass records; `mistake` breaks the parameter rules on purpose. */
  public final mistake:String;

  public function new(?values:ComponentValues, mistake:String = "") {
    super("TEST-RECORDED-PLATE", "Recorded test plate", "steel", false, P.resolve(parameters(), values));
    this.mistake = mistake;
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function record(b:DocumentBuilder, detail:materia.machine.component.ComponentDetail):Null<Feature> {
    final length = b.parameter("length");
    final width = b.parameter("width");
    if (mistake == "width derived") width.derivedBy("not a rule");
    final thickness = b.length("thickness", 10).fixedBy("10 mm ground flat stock");
    if (mistake == "stray input") b.length("stray", 3);
    final plate = b.label(b.boxBetween(0, length, 0, width, 0, thickness), "Stock plate");
    final window = b.boxBetween(20, 50, 20, 60, -1, 11);
    b.datum("top", materia.cad.modeling.Plane(materia.cad.modeling.Vector(0, 0, 10), materia.cad.modeling.Vector.X(),
      materia.cad.modeling.Vector.Z()));
    return b.label(b.cutAll(plate, [window], ["front window"]), "Front window");
  }
}

class PartRecordingTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw "PartRecordingTests: " + message;
  }

  static function throws(action:() -> Void, expected:String, what:String):Void {
    var message:Null<String> = null;
    try action() catch (error:Exception) message = '$error';
    check(message != null && message.contains(expected), '$what: got "$message", expected "$expected"');
  }

  static function volume(part:MachineComponent):Float {
    final solid = part.geometry();
    final v = solid.volume();
    solid.close();
    return v;
  }

  static function saved(part:MachineComponent):String {
    final document = part.recording();
    if (document == null) throw "PartRecordingTests: no recording";
    return materia.machine.component.PartRecordings.encoded(document);
  }

  static function recordingOf(part:MachineComponent):Void {
    final document = part.recording();
    if (document == null) throw "PartRecordingTests: no recording";
    document.close();
  }

  static function missesOf(memo:String):Int {
    for (table in materia.machine.cache.Memos.all()) {
      if (table.name == memo) return table.misses;
    }
    throw 'PartRecordingTests: no memo "$memo"';
  }

  /** A machine asks for the solids of all its parts several times over, and for the history of each: every part is evaluated once. */
  static function evaluatedOnce():Void {
    final lengths = [for (i in 0...100) 200.0 + i];
    final solids = missesOf("recorded-geometry");
    function part(length:Float):MachineComponent return RecordedTestPlate.recipeType()
      .create(ComponentValues().setNumber("length", length));
    for (_ in 0...2) {
      for (length in lengths) {
        check(Math.abs(volume(part(length)) - (length * 80 - 30 * 40) * 10) < 1e-6,
          "a kept solid is the part's own");
      }
    }
    check(missesOf("recorded-geometry") - solids == lengths.length, "a machine's parts all stay kept");
    final histories = missesOf("recorded-history");
    for (length in lengths) {
      final history = part(length).recordedHistory();
      if (history == null) throw "PartRecordingTests: no history";
      check(history.document == saved(part(length)), "the history kept with the solid is the recording saved");
      check(history.steps.length > 0 && history.steps[0].faces.length > 0, "its steps name their faces");
    }
    check(missesOf("recorded-history") == histories, "a built part's history needs no second evaluation");
  }

  public static function run():Void {
    evaluatedOnce();
    final plate = RecordedTestPlate();
    check(Math.abs(volume(plate) - (120 * 80 - 30 * 40) * 10) < 1e-6, "solid comes from the recording");

    // A recipe override is a different dimension of the same recording.
    final longer = cast(RecordedTestPlate.recipeType().create(ComponentValues().setNumber("length", 150)),
      RecordedTestPlate);
    check(Math.abs(volume(longer) - (150 * 80 - 30 * 40) * 10) < 1e-6, "an override changes the recorded length");

    // A recording saves to the same text every time, and what it records is what its geometry is cached under.
    final again = RecordedTestPlate();
    check(saved(plate) == saved(again), "two recordings of the same plate save the same text");
    check(plate.geometryKey() == again.geometryKey() && plate.geometryKey() != longer.geometryKey(),
      "geometry is keyed by what is recorded");
    check(plate.recordedDatum("top").z == 10, "the datum is read from the recording");

    // The parameter rules.
    throws(() -> recordingOf(RecordedTestPlate(null, "stray input")),
      'editable parameter "stray" is not a recipe input', "a stray input");
    throws(() -> recordingOf(RecordedTestPlate(null, "width derived")),
      'recipe input "width" is recorded as derived', "an input recorded as derived");

    // Derived holes are the last step, under Fasteners.
    final drilled = RecordedTestPlate();
    drilled.machine([{
      frame: F.identity(),
      x: 90,
      y: 40,
      diameter: 9,
      depth: 10,
      through: true,
      kind: Clearance({screw: "M8"}),
      name: "J1.h1.clearance"
    }]);
    check(Math.abs(volume(drilled) - ((120 * 80 - 30 * 40) * 10 - Math.PI * 4.5 * 4.5 * 10)) < 1e-6,
      "the derived hole is cut");
    final document = drilled.recording();
    if (document == null) throw "PartRecordingTests: no recording";
    final text = materia.machine.component.PartRecordings.encoded(document);
    check(text.contains('"group":"Fasteners"') && text.contains('"type":"holes"'),
      "holes recorded as the Fasteners step");
    check(drilled.derivedRouteHoles().length == 1, "the hole table reads the same hole");
    check(drilled.geometryKey() != plate.geometryKey(), "machining changes the recording and its key");

    // The scene carries the history and one source row per top-level step, with its faces.
    final assembly = MachineAssembly();
    assembly.addComponent("plate", drilled, F.identity());
    final scene = AssemblyPreview.scene(assembly, "recorded");
    final project = scene.project;
    if (project == null) throw "PartRecordingTests: the scene has no project";
    final histories = project.histories;
    final sources = project.sources;
    if (histories == null || sources == null) throw "PartRecordingTests: the scene has no histories or sources";
    check(histories.length == 1 && histories[0].occurrence == "plate", "one history, for the plate occurrence");
    final labels = [for (row in sources.features) row.label];
    for (label in ["Stock plate", "Front window", "Fasteners · Derived holes"])
      check(labels.contains(label), 'source row "$label" in ${labels.join(", ")}');
    for (row in sources.features) check(row.faces.length > 0, 'step "${row.label}" names the faces it made');
    // Two identical plates share one definition: the history is saved once, and both occurrences list its steps.
    final pair = MachineAssembly();
    pair.addComponent("left", RecordedTestPlate(), F.identity());
    pair.addComponent("right", RecordedTestPlate(), F.translation(200, 0, 0));
    final pairProject = AssemblyPreview.scene(pair, "pair").project;
    if (pairProject == null) throw "PartRecordingTests: the pair has no project";
    final pairHistories = pairProject.histories;
    final pairSources = pairProject.sources;
    if (pairHistories == null || pairSources == null) throw "PartRecordingTests: the pair has no histories or sources";
    check(pairHistories.length == 1, 'one saved history for the shared definition, not ${pairHistories.length}');
    for (occurrence in ["left", "right"])
      check(pairSources.features.any(row -> row.occurrence == occurrence), '$occurrence lists the steps');

    println("PartRecordingTests: recorded geometry, parameter rules, derived holes and scene histories pass");
  }

  public static function main():Void run();
}
