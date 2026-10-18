package app.editor;

import app.Main.ReferenceEditorApp;
import nativekit.sim.SimulationFidelity;
import nativekit.sim.SimulationCheck;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.View;
import haxeon.ui.widgets.KeyedView;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;

/** Explicit geometry preview; never changes the meaning of the Play command. */
@:access(app.Main.ReferenceEditorApp)
class FidelityPanel {
  public static function build(app:ReferenceEditorApp):View {
    var style=new LayoutStyle(); style.childGap=6;
    var buttons:Array<KeyedView> = [];
    for (level in [SimulationFidelity.Kinematic,SimulationFidelity.Ideal,SimulationFidelity.Physical]) {
      var button=new Button(SimulationCheck.label(level),null,function() {
        app.previewFidelity=level; app.commands.refresh(); app.invalidateView();
      },"preview-level-"+SimulationCheck.label(level));
      button.selected=app.previewFidelity==level;
      button.enabled=app.simulationBuild==null && app.simulationStop==null && !app.simulation.isActive();
      buttons.push(new KeyedView(SimulationCheck.label(level),button));
    }
    var preview=app.kinematicPreview;
    var actual=preview!=null ? "Kinematic · geometry only" : app.simulation.isActive()
      ? app.simulation.fidelityLabel() : "No active session";
    var start=new Button("Preview "+SimulationCheck.label(app.previewFidelity),null,
      () -> app.commands.execute("sim.preview"),"fidelity-preview");
    start.enabled=app.commands.get("sim.preview").isEnabled(app.ui.commandContext);
    var rows:Array<KeyedView> = [new KeyedView("actual",new Text("Active: "+actual)),
      new KeyedView("levels",new Row("fidelity-levels",buttons,style)),
      new KeyedView("preview",start),
      new KeyedView("contract",new Text("Kinematic: geometry and scrubbing. Play uses physical dynamics; Test stays diagnostic."))];
    if (preview!=null) {
      var cursor=preview.cursor;
      rows.push(new KeyedView("status",new Text(cursor.status())));
      rows.push(new KeyedView("time",new Text('Geometry time ${Math.round(cursor.time*1000)/1000} s')));
      rows.push(new KeyedView("material-time",new Text('Material sampled through ${Math.round(preview.stockTime*10000)/10000} s')));
      rows.push(new KeyedView("scrub",new Slider("fidelity-scrub","Geometry time (seconds)",cursor.time,
        0,Math.max(1,cursor.furthest),0.001,function(value) {
          cursor.seek(value); app.invalidateView();
        })));
      var assume=new Button("Assume input satisfied now (0 s wait)",null,function() {
        try cursor.assumeInput() catch (error:Dynamic) app.log("Preview assumption rejected: "+Std.string(error));
        app.invalidateView();
      },"fidelity-assume-input");
      assume.enabled=switch cursor.barrier { case WaitInput(_,_,_): true; case _: false; };
      rows.push(new KeyedView("assumption",assume));
    }
    return new Column("fidelity-panel",rows,style);
  }
}
