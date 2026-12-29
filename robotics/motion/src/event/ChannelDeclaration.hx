package materia.motion.event;

/** Deployment declaration for one process-output channel and its safe value. */
class ChannelDeclaration {

  public function new(public final id:String, public final kind:ChannelKind, public final safeValue:EventValue) {
    if (id == null || id.trim() == "") throw "Process channel needs a non-empty ID";
    if (kind == null) throw 'Process channel "$id" needs a kind';
    EventValueTools.validate(safeValue, 'Process channel "$id" safe value');
    if (!EventValueTools.matchesKind(safeValue, kind)) throw 'Process channel "$id" safe value does not match its kind';
  }
}
