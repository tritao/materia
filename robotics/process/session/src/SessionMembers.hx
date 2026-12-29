package materia.process.session;

/** The members of a live session, by the id of the provider that added them. */
interface SessionMembers {
  /** The members provider `id` added, in feed order. */
  function membersOf(id:String):Array<SessionMember>;
}
