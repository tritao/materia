package projectkit.authoring;

/** One manifest change. Document files are never modified. */
enum ProjectEdit {
  SetStartup(id:String);
  AddLink(label:String, source:String);
  RenameLink(id:String, label:String);
  RemoveLink(id:String);
}
