package app.persistence;

import materia.project.AtomicWrite;
import std.document.DocumentVariant;
import std.fs.Files;
import std.fs.Path;

/** The files an open HXON design was read from, with their text at that time. */
typedef DesignFileState = {
  /** The document's own file, or null while it is untitled. */
  final path:Null<String>;
  /** The layers of a variant, each with the text last read or written, or null for a complete document. */
  final variant:Null<DocumentVariant>;
  /** The text of a complete document when it was last read or written. */
  final savedSource:Null<String>;
  /** Whether the design is an assembly that belongs to its project, so it cannot be saved elsewhere. */
  final linkedAssembly:Bool;
}

/** Reads and writes HXON designs and variant overlays without losing changes made to them on disk. */
class DesignFiles {
  /** Reads a design with the files it builds on. Null for a complete document. */
  public static function loadVariant(absolute:String):Result<Null<DocumentVariant>, String> {
    return DocumentVariant.load(absolute, path -> Files.readText(path).mapErr(error -> {
      final reason = 'Could not read $path: ${error.describe()}';
      if (path == absolute) return reason;
      #if wasm
      // The page has no access to the files beside a picked one.
      return reason + ". Drop " + Path.of(path).name() + " together with this variant, or open their folder";
      #else
      return reason;
      #end
    }));
  }

  /**
   * A file behind the design that no longer holds the text last read or written here, or null. Compares whole files,
   * since composing a variant can hide edits such as comments. The paths in `skipped` may differ.
   */
  public static function changedOnDisk(design:DesignFileState, skipped:Array<String>):Null<String> {
    final layers = design.variant;
    final file = design.path;
    final files:Array<{path:String, text:Null<String>}> = if (layers != null) [for (layer in layers.layers) {
      path: layer.path,
      text: layer.document.source
    }] else if (file == null) [] else [{
      path: file,
      text: design.savedSource
    }];
    return files.find(saved -> !skipped.contains(saved.path) && switch Files.readText(saved.path) {
      case Ok(text): text != saved.text;
      case Err(_): true;
    })?.path;
  }

  /** Resolve existing aliases and, for a deleted file, aliases of its parent directory. */
  static function location(file:String):String {
    final target = Path.of(file);
    return switch Files.canonical(target) {
      case Ok(resolved): resolved.toString();
      case Err(_):
        final folder = target.parent();
        if (folder == null) return target.toString();
        switch Files.canonical(folder) {
          case Ok(parent): parent.join(target.name()).toString();
          case Err(_): target.toString();
        }
    };
  }

  /** Refuses a save that would replace, or build on, text this document has not read. */
  static function checkSavedFiles(design:DesignFileState, absolute:String):Void {
    final current = design.path;
    // Save As leaves the current file alone, but a variant still depends on the files below it.
    final skipped:Array<String> = [];
    if (current != null && current != absolute) {
      final destination = location(absolute);
      if (destination != location(current)) skipped.push(current);
      final layers = design.variant;
      if (layers != null) {
        for (layer in layers.layers) {
          if (layer.path != current && location(layer.path) == destination)
            throw Exception("Choose a different file. This variant depends on " + layer.path);
        }
      }
    }
    final changed = changedOnDisk(design, skipped);
    if (changed == null) return;
    throw Exception('${Path.of(changed).name()} was changed or deleted on disk. '
      + (if (changed != current) "This variant builds on it. Reopen the variant before saving."
      else if (design.linkedAssembly) "Reopen the project before saving."
      else "Use Save As to keep this version, or reopen the file to load the changes."));
  }

  /** Whether an existing file on disk is a `DocumentVariant` overlay (`variant "..." { base = ... }`). */
  static function isVariant(file:String):Bool {
    return switch Files.readText(file) {
      case Ok(content):
        switch DocumentVariant.sourcesOf(content) {
          case Ok(found): found != null;
          case Err(_): false;
        }
      case Err(_): false;
    };
  }

  /**
   * Refuses to write a flattened document to `absolute` when that would replace the active variant overlay, a layer
   * beneath it, or any other variant overlay on disk.
   */
  public static function checkResolvedDestination(layers:Null<DocumentVariant>, absolute:String):Void {
    final destination = location(absolute);
    if (layers != null) {
      for (layer in layers.layers) {
        if (location(layer.path) == destination) {
          throw Exception('Refusing to overwrite variant layer "${layer.fileName()}" with a flattened resolved '
            + "document. Choose a different filename.");
        }
      }
    }
    if (isVariant(absolute)) {
      throw Exception('Refusing to overwrite variant overlay "${Path.of(absolute).name()}" with a '
        + "flattened resolved document. Choose a different filename.");
    }
  }

  /**
   * Writes a design. An edited variant goes back into its own file, and the files it builds on stay as they are; its
   * revised layers are returned. Null for a complete document.
   */
  public static function write(design:DesignFileState, absolute:String, source:String):Null<DocumentVariant> {
    final layers = design.variant;
    if (layers == null) {
      if (isVariant(absolute)) {
        throw Exception('Refusing to overwrite variant overlay "${Path.of(absolute).name()}" with a '
          + "flattened document. Open the variant directly to edit it, or use Save As Resolved with a different filename.");
      }
      checkSavedFiles(design, absolute);
      AtomicWrite.text(absolute, source);
      return null;
    }
    final next = switch layers.at(absolute).andThen(copy -> copy.revise(source)) {
      case Ok(revised): revised;
      case Err(reason): throw Exception(reason);
    };
    final overlayText = next.active.document.source;
    switch DocumentVariant.sourcesOf(overlayText) {
      case Ok(found) if (found != null):
      default:
        throw Exception('Refusing to flatten variant overlay "${Path.of(absolute).name()}". '
          + "Use Save As Resolved with a different filename to export a resolved copy.");
    }
    checkSavedFiles(design, absolute);
    AtomicWrite.text(absolute, overlayText);
    return next;
  }
}
