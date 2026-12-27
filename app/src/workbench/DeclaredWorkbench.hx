package app.workbench;

import app.editor.ObjectKindProvider;
import app.editor.ObjectKindRegistry;
import app.workbench.Workbench.WorkbenchHost;
import haxeon.ui.core.CommandRegistry;
import processkit.session.SessionProvider;
import std.Observable;
import std.collections.ReadonlyArray;

/**
 * Reusable `Workbench` implementation for descriptor-driven workbenches whose panels are hosted
 * by the editor shell: pairs a `WorkbenchDescriptor`, command registration, object kinds, and
 * simulation `SessionProvider`s.
 */
class DeclaredWorkbench implements Workbench implements Observable {
  final description:WorkbenchDescriptor;
  final register:(CommandRegistry, WorkbenchHost) -> Void;
  final kinds:Array<String>;
  final providers:Array<SessionProvider>;
  var enabled:Bool;

  public function new(description:WorkbenchDescriptor, @:escaping register:(CommandRegistry, WorkbenchHost) -> Void,
      ?kinds:Array<String>, ?providers:Array<SessionProvider>) {
    this.description = description;
    this.register = register;
    this.kinds = kinds ?? [];
    this.providers = providers ?? [];
    enabled = description.defaultEnabled;
  }

  public function descriptor():WorkbenchDescriptor return description;

  public function active():Bool return enabled;

  public function setActive(enabled:Bool):Void this.enabled = enabled;

  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void register(commands, host);

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;

  public function objectKindProviders():Array<ObjectKindProvider> return kinds.map(ObjectKindRegistry.require);
}
