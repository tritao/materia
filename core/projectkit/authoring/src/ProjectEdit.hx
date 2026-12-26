package projectkit.authoring;

import projectkit.authoring.ProjectModel.ProjectFamily;

/** One manifest change. Existing document files are never modified. */
enum ProjectEdit {
  SetStartup(id:String);
  AddLink(label:String, source:String);
  CreateLink(label:String, source:String, template:String);
  /** Declare the family of a linked part. A link can declare only one. */
  PublishFamily(id:String, family:ProjectFamily);
  RenameLink(id:String, label:String);
  RemoveLink(id:String);
}
