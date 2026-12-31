package materia.sim.runtime;

/** A live simulation that outside participants can join, and whose session members can be read. */
interface SimulationParticipantHost extends SessionMembers {
  /** Adds a participant to every session built from the next rebuild on. */
  function addParticipant(participant:SessionParticipant):Void;

  /** Removes a participant: it leaves the live session now and stays out of later ones. */
  function removeParticipant(participant:SessionParticipant):Void;
}
