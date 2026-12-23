package app.editor;

import app.ProjectDocumentSession;
import app.RecipeScene;
import haxeon.ui.Color;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.text.Text;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;

/** Inspector rows for the advisory interference result of the accepted assembly revision. */
class InterferenceResults {
  /** Longest list of each kind shown in the inspector. The summary counts all of them. */
  static inline final SHOWN = 50;

  public static function summary(report:InterferenceReport):String {
    final found = report.interfering.length;
    var text = found == 0 ? (report.complete() ? "No interference" : "No interference found")
      : found + (found == 1 ? " interfering pair" : " interfering pairs");
    text += " · " + report.checkedPairs + (report.checkedPairs == 1 ? " pair checked" : " pairs checked");
    if (report.allowed.length > 0) text += " · " + report.allowed.length + " within allowance";
    if (!report.complete()) text = "Incomplete check · " + text + " · " + report.unchecked.length
      + " pairs unchecked, " + report.missing.length + " parts without geometry";
    return text;
  }

  public static function describe(pair:InterferencePair, name:String->String):String {
    var text = name(pair.a) + " / " + name(pair.b) + ": " + volume(pair.volume) + " mm³";
    if (pair.allowance > machinekit.assembly.InterferenceCheck.VOLUME_TOLERANCE)
      text += " (allowance " + (Math.isFinite(pair.allowance) ? volume(pair.allowance) + " mm³" : "unlimited") + ")";
    return text;
  }

  static function volume(value:Float):String return value < 0.001 ? '$value' : '${Math.fround(value * 1000) / 1000}';

  public static function append(rows:Array<Keyed>, session:ProjectDocumentSession, blocked:Void->Bool,
      warning:Color):Void {
    final revision = session.interferenceRevision;
    final report = session.interferenceReport();
    if (report == null) return;
    function name(id:String):String {
      final item = session.scene.object(RecipeScene.objectId(id));
      return (item == null ? "" : item.label + " ") + "#" + id;
    }
    function line(key:String, message:String, ?color:Color):Void rows.push(new Keyed(key,
      new Text(message, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    line("interference-summary", summary(report), report.clear() ? null : warning);
    for (index => pair in report.interfering) if (index < SHOWN) rows.push(new Keyed('interference-$revision-$index',
      new Button(describe(pair, name), null, () -> {
        if (!blocked()) session.selectInterference(pair);
      }, !blocked())));
    for (index => pair in report.allowed) if (index < SHOWN) line('interference-allowed-$index',
      "Allowed · " + describe(pair, name));
    for (index => part in report.missing) if (index < SHOWN) line('interference-missing-$index',
      "No geometry · " + name(part.id) + ": " + part.reason, warning);
    for (index => pair in report.unchecked) if (index < SHOWN) line('interference-unchecked-$index',
      "Unchecked · " + name(pair.a) + " / " + name(pair.b) + ": " + pair.reason, warning);
  }
}
