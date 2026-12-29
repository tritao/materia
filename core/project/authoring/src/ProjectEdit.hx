package materia.project.authoring;

/** One manifest change. Existing document files are never modified. */
enum ProjectEdit {
  SetStartup(id:String);
  AddLink(label:String, source:String);
  CreateLink(label:String, source:String, template:String);
  RenameLink(id:String, label:String);
  RemoveLink(id:String);
}
