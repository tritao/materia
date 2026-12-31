package materia.machine.printing.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import materia.machine.ui.CncCapabilities.CncPrinterSection;
import materia.machine.ui.CncPanel;

/** The state of the real printer and the orders it takes now, in the CNC panel; a disabled one says why on hover. */
class PrinterPanelSection implements CncPrinterSection {
  final state:Null<PrinterHostState>;

  public function new(final host:WorkbenchHost) {
    state = PrinterHostState.of(host);
  }

  public function revision():Int return state?.revision ?? 0;

  public function view(printing:Bool, tokens:ThemeTokens):Null<View> {
    final link = state?.link;
    final summary = link != null && (link.active() || link.error != null || link.errorMessage() != null)
      ? link.summary() : null;
    final printerError = link?.errorMessage();
    // A project with a print job can always reach its printer from here; a link outlives the project it was opened for.
    if (summary == null && printerError == null && !printing) return null;
    final rows = [
      Keyed("title", CncPanel.sectionTitle("REAL PRINTER", tokens)),
      Keyed("summary",
        Text("Printer: " + (summary ?? "Not connected"), null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter)))
    ];
    if (printerError != null) {
      rows.push(Keyed("error",
        Text(printerError, null, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final note = state?.mirrorNote;
    if (note != null) {
      rows.push(Keyed("mirror",
        Text(note, null, tokens.textSecondary, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    final actions:Array<Keyed> = [];
    final printer = state;
    if (printer != null) {
      final printerLink = printer.link;
      final commands = host.commands;
      function changed():Void {
        printer.revision++;
        host.invalidateView();
      }
      function add(label:String, id:String, help:String):Void {
        actions.push(Keyed(id, CncPanel.explained(Button(label, null, () -> {
          commands.execute(id);
          changed();
        }, commands.get(id)?.isEnabled() ?? false), help)));
      }
      if (printerLink.reconnecting()) add("Reconnect", "printer.reconnect", "Try to reach the printer again now");
      if (printerLink.active()) {
        add("Disconnect", "printer.disconnect", "Close the link; a print goes on without it");
      }
      else {
        add("Connect", "printer.connect", "Connect to the address under Editor Settings > Machine > Printer");
        add("Open printer settings", "printer.settings", "Set the printer's address and its Klipper config file");
      }
      if (printing) {
        add("Upload & print…", "printer.send",
          if (printerLink.sendProgress() != null) "A program is still being sent." else if (printerLink.connecting())
          "The printer has not answered yet." else if (printerLink.printing()) "The printer is already printing."
          else "Send this program to the printer and start it");
      }
      add("Pause print", "printer.pause", printerLink.pauseBlocked() ?? "Pause the print on the real printer");
      add("Resume print", "printer.resume", printerLink.resumeBlocked() ?? "Resume the print on the real printer");
      add("Cancel print…", "printer.cancel", printerLink.cancelBlocked() ?? "End the print on the real printer");
    }
    if (printer != null && printer.link.dismissable()) {
      actions.push(Keyed("dismiss",
        Button("Dismiss", null, () -> {
          printer.link.clearError();
          printer.revision++;
          host.invalidateView();
        })));
    }
    if (actions.length > 0) {
      final rowStyle = LayoutStyle {width = LayoutAxis.grow()};
      rowStyle.childGap = 6.0;
      rowStyle.rowGap = 6.0;
      rowStyle.wrapMode = LayoutWrapMode.Wrap;
      rows.push(Keyed("actions", Row(actions, rowStyle)));
    }
    final blockStyle = LayoutStyle {width = LayoutAxis.grow()};
    blockStyle.childGap = 4.0;
    return Column(rows, blockStyle);
  }
}
