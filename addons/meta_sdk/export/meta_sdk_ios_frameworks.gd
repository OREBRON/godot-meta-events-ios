@tool
extends RefCounted
## Puts exact copies of Meta's xcframeworks into an exported iOS Xcode project.
##
## Godot embeds the .gdextension [dependencies] by copying them to
## <export dir>/<Name>/dylibs/addons/meta_sdk/bin/ios/, but it copies symlinks as
## plain files and folders. Meta's Mac Catalyst slices are versioned bundles full
## of symlinks, so those copies no longer match Meta's signature and Xcode stops
## the build: "The signature of “FBSDKCoreKit.xcframework” cannot be verified."

const SOURCE_DIR := "res://addons/meta_sdk/bin/ios"
const NAMES: Array[String] = ["FBSDKCoreKit", "FBSDKCoreKit_Basics", "FBAEMKit"]
## Written beside the restored xcframeworks (restore_export). Without it an
## export into the project (build/ios/...) puts Meta's 26 *.abi.json files (about
## 53 MB) back under res://, and the next export with "Export all resources" packs
## them into the game data. It never goes inside Meta's xcframeworks, whose
## signatures seal their contents.
const GDIGNORE_TEXT := "# Written by the Meta SDK export plugin: Godot skips this exported copy of addons/meta_sdk/bin/ios, so a later export never packs Meta's *.abi.json files.\n"


## The folder Godot copies SOURCE_DIR's frameworks to for an iOS export to
## export_path (".../<Name>.xcodeproj"). Relative paths are project-relative,
## as Godot treats them.
static func exported_dir(export_path: String) -> String:
	return _export_base(export_path).path_join("dylibs").path_join(SOURCE_DIR.trim_prefix("res://"))


## The project.pbxproj an iOS export to export_path writes (".../<Name>.xcodeproj/
## project.pbxproj"), whether or not it exists.
static func project_file(export_path: String) -> String:
	return (_export_base(export_path) + ".xcodeproj").path_join("project.pbxproj")


## The modification time of the project.pbxproj an iOS export to export_path
## writes, or 0 when there is none. Recorded when an export begins, so its end can
## tell whether it wrote the project; whole seconds are enough, as an export takes
## several.
static func project_time(export_path: String) -> int:
	var path := project_file(export_path)
	return FileAccess.get_modified_time(path) if FileAccess.file_exists(path) else 0


## Restores the Meta frameworks of an iOS export to export_path, but only when that
## export wrote an Xcode project: project.pbxproj exists and its project_time is no
## longer project_time_before, the one recorded when the export began (0: no
## project then). A PCK/ZIP export (--export-pack) runs the same export plugins yet
## writes no project and copies no frameworks, so there is nothing to restore and
## nothing to report, even beside an earlier Xcode project export of the same name.
## Returns one message per failure.
##
## The exported folder then gets a .gdignore (GDIGNORE_TEXT), like the addon's own
## bin/ios, for exports into a folder inside the project such as build/ios.
static func restore_export(export_path: String, project_time_before: int = 0, source_dir: String = SOURCE_DIR) -> PackedStringArray:
	var written := project_time(export_path)
	if written == 0 or written == project_time_before:
		return PackedStringArray()
	var target_dir := exported_dir(export_path)
	var errors := restore(target_dir, source_dir)
	if DirAccess.dir_exists_absolute(target_dir):
		var err := write_gdignore(target_dir)
		if err != OK:
			errors.append("could not write %s: %s" % [target_dir.path_join(".gdignore"), error_string(err)])
	return errors


## Installs a regular .gdignore or preserves an existing regular marker.
## The exporter and framework repair require a trusted output tree throughout.
static func write_gdignore(target_dir: String) -> Error:
	var dir := DirAccess.open(target_dir)
	if dir == null:
		return DirAccess.get_open_error()
	var marker := target_dir.path_join(".gdignore")
	if dir.is_link(".gdignore"):
		return ERR_ALREADY_EXISTS
	if FileAccess.file_exists(marker):
		return OK
	# DirAccess.file_exists also recognizes special files on Unix.
	if dir.file_exists(".gdignore") or dir.dir_exists(".gdignore"):
		return ERR_ALREADY_EXISTS

	# Give FileAccess a new path in a newly created directory, on the same
	# filesystem as the marker. Never open the final marker for writing.
	var token := Crypto.new().generate_random_bytes(16)
	if token.is_empty():
		return ERR_CANT_CREATE
	var staging_dir := target_dir.path_join(".meta-sdk-" + token.hex_encode())
	var err := DirAccess.make_dir_absolute(staging_dir)
	if err != OK:
		return err
	var staged_marker := staging_dir.path_join(".gdignore")
	var file := FileAccess.open(staged_marker, FileAccess.WRITE)
	if file == null:
		err = FileAccess.get_open_error()
	else:
		if not file.store_string(GDIGNORE_TEXT):
			err = ERR_FILE_CANT_WRITE
		file.close()
		if err == OK:
			err = DirAccess.rename_absolute(staged_marker, marker)
	if err != OK and FileAccess.file_exists(staged_marker):
		DirAccess.remove_absolute(staged_marker)
	var cleanup_err := DirAccess.remove_absolute(staging_dir)
	return err if err != OK else cleanup_err


## Replaces Godot's copy of each Meta xcframework in target_dir with an exact copy
## of the original in source_dir, symlinks included. Returns one message per failure.
static func restore(target_dir: String, source_dir: String = SOURCE_DIR) -> PackedStringArray:
	var errors := PackedStringArray()
	for name in NAMES:
		var source := ProjectSettings.globalize_path(source_dir).path_join(name + ".xcframework")
		var target := target_dir.path_join(name + ".xcframework")
		if not DirAccess.dir_exists_absolute(target):
			errors.append("%s.xcframework was not exported to %s" % [name, target_dir])
			continue
		var err := remove_tree(target)
		if err == OK:
			err = copy_tree(source, target)
		if err != OK:
			errors.append("could not copy %s to %s: %s" % [source, target, error_string(err)])
	return errors


## Copies a folder tree; symlinks stay symlinks and files keep their permissions.
static func copy_tree(from: String, to: String) -> Error:
	var dir := DirAccess.open(from)
	if dir == null:
		return DirAccess.get_open_error()
	var err := DirAccess.make_dir_recursive_absolute(to)
	for entry in _entries(dir):
		if err != OK:
			break
		var source := from.path_join(entry)
		var target := to.path_join(entry)
		if dir.is_link(entry):
			err = dir.create_link(dir.read_link(entry), target)
		elif dir.dir_exists(entry):
			err = copy_tree(source, target)
		else:
			err = dir.copy(source, target, FileAccess.get_unix_permissions(source))
	return err


## Deletes a folder tree without following symlinks out of it. A symlinked root
## is only unlinked: opening it would empty the folder it points at.
static func remove_tree(path: String) -> Error:
	var parent := DirAccess.open(path.get_base_dir())
	if parent != null and parent.is_link(path.get_file()):
		return parent.remove(path.get_file())
	var dir := DirAccess.open(path)
	if dir == null:
		return DirAccess.get_open_error()
	var err := OK
	for entry in _entries(dir):
		if err != OK:
			break
		if dir.dir_exists(entry) and not dir.is_link(entry):
			err = remove_tree(path.path_join(entry))
		else:
			err = dir.remove(entry)
	return err if err != OK else DirAccess.remove_absolute(path)


## <dir>/<Name> for an export to <dir>/<Name>.<ext>, as an absolute path.
static func _export_base(export_path: String) -> String:
	if export_path.is_relative_path():
		export_path = "res://" + export_path
	export_path = ProjectSettings.globalize_path(export_path)
	return export_path.get_base_dir().path_join(export_path.get_file().get_basename())


## Every entry of dir, hidden ones included, listed before anything changes.
static func _entries(dir: DirAccess) -> PackedStringArray:
	dir.include_hidden = true
	dir.include_navigational = false
	var entries := PackedStringArray()
	dir.list_dir_begin()
	var entry := dir.get_next()
	while not entry.is_empty():
		entries.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	return entries
