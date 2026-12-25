@tool
extends "handler.gd"

## Export presets, builds in a separate headless Godot, and installing on Android devices.

const _PRESETS := "res://export_presets.cfg"
const _BUILD_MS := 600_000
const _INSTALL_MS := 300_000
const _ADB_MS := 30_000
const _OUTPUT_LINES := 25


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("export.list_presets", _list_presets)
	dispatcher.add_task("export.build", _build)
	dispatcher.add_task("export.list_android_devices", _list_android_devices)
	dispatcher.add_task("export.install_android", _install_android)


## The presets, without the options and credentials that could hold passwords.
static func _presets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var config := ConfigFile.new()
	if not Files.exists(_PRESETS) or config.load(_PRESETS) != OK:
		return out
	for section in config.get_sections():
		if section.begins_with("preset.") and not section.ends_with(".options"):
			out.append(
				{
					"name": str(config.get_value(section, "name", "")),
					"platform": str(config.get_value(section, "platform", "")),
					"runnable": bool(config.get_value(section, "runnable", false)),
					"export_path": str(config.get_value(section, "export_path", "")),
					"package": str(config.get_value(section + ".options", "package/unique_name", "")),
				}
			)
	return out


func _preset(name: String) -> Dictionary:
	var presets := _presets()
	for preset in presets:
		if preset["name"] == name:
			return {"ok": true, "preset": preset}
	var names := ", ".join(presets.map(func(preset: Dictionary) -> String: return preset["name"]))
	var hint := "There is no export preset %s. The presets are: %s." % [name, names if names else "none"]
	return fail("export.preset_unknown", hint, {"preset": name})


## The folder where the editor keeps its data ("data") or its settings ("config").
static func _editor_folder(kind: String) -> String:
	if Engine.is_editor_hint():
		var paths: Object = Engine.get_singleton(&"EditorInterface").get_editor_paths()
		return paths.get_data_dir() if kind == "data" else paths.get_config_dir()
	var binary := OS.get_executable_path().get_base_dir()
	if FileAccess.file_exists(binary.path_join("_sc_")) or FileAccess.file_exists(binary.path_join("._sc_")):
		return binary.path_join("editor_data")
	var folder := OS.get_data_dir() if kind == "data" else OS.get_config_dir()
	return folder.path_join("godot" if OS.get_name() == "Linux" else "Godot")


## Where the editor looks for the export templates of this version.
static func _templates_folder() -> String:
	var version := Engine.get_version_info()
	var name := "%d.%d" % [version["major"], version["minor"]]
	if version["patch"] != 0:
		name += ".%d" % version["patch"]
	name += "." + version["status"]
	if ClassDB.class_exists(&"CSharpScript"):
		name += ".mono"
	return _editor_folder("data").path_join("export_templates").path_join(name)


func _list_presets(_p: Dictionary) -> Dictionary:
	var folder := _templates_folder()
	var presets := _presets()
	for preset in presets:
		preset.erase("package")
	var installed := DirAccess.dir_exists_absolute(folder) and not DirAccess.get_files_at(folder).is_empty()
	return ok({"presets": presets, "templates": {"installed": installed, "path": folder}})


## Run a program and wait for it. Returns `{"ok": true, "code", "output"}`.
func _run(program: String, args: PackedStringArray, timeout_ms: int, call: RefCounted) -> Dictionary:
	var process := OS.execute_with_pipe(program, args, false)
	if process.is_empty():
		return fail("export.spawn_failed", "The system could not start %s." % program)
	var pid: int = process["pid"]
	var bytes := PackedByteArray()
	var tree: SceneTree = Engine.get_main_loop()
	var deadline := Time.get_ticks_msec() + timeout_ms
	while true:
		var running := OS.is_process_running(pid)
		# The pipes have to be emptied, or a program that prints much waits forever.
		for pipe: FileAccess in [process["stdio"], process["stderr"]]:
			var chunk := pipe.get_buffer(65536)
			while not chunk.is_empty():
				bytes.append_array(chunk)
				chunk = pipe.get_buffer(65536)
		if not running:
			break
		if call.cancelled or Time.get_ticks_msec() > deadline:
			OS.kill(pid)
			if call.cancelled:
				return fail("dispatch.cancelled", "The call was cancelled.")
			return fail("export.timeout", "%s did not end within %d ms." % [program.get_file(), timeout_ms])
		await tree.process_frame
	return {"ok": true, "code": OS.get_process_exit_code(pid), "output": bytes.get_string_from_utf8()}


static func _last_lines(text: String) -> String:
	var colors := RegEx.create_from_string("\\x1b\\[[0-9;]*m")
	var lines := colors.sub(text, "", true).replace("\r", "").split("\n", false)
	return "\n".join(lines.slice(-_OUTPUT_LINES))


## Export `preset` to the absolute path `target` with a second Godot.
func _export(preset: String, target: String, flag: String, timeout_ms: int, call: RefCounted) -> Dictionary:
	var error := DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	if error != OK:
		return fail("file.write_failed", "Godot could not create the folder: %s." % error_string(error), {"path": target})
	# The old file is set aside, so that a file at the target afterwards is a new one.
	var old := target + ".previous"
	if FileAccess.file_exists(target):
		error = DirAccess.rename_absolute(target, old)
		if error != OK:
			var hint := "%s can't be replaced: %s." % [target, error_string(error)]
			return fail("file.write_failed", hint, {"path": target})
	var log_path := OS.get_temp_dir().path_join("terravolt-export-%d.log" % OS.get_process_id())
	var args := [
		"--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", log_path, flag, preset, target
	]
	var run := await _run(OS.get_executable_path(), PackedStringArray(args), timeout_ms, call)
	var built: bool = run["ok"] and run["code"] == 0 and FileAccess.file_exists(target)
	if FileAccess.file_exists(old):
		if built:
			DirAccess.remove_absolute(old)
		else:
			DirAccess.remove_absolute(target)
			DirAccess.rename_absolute(old, target)
	var printed := FileAccess.get_file_as_string(log_path) if FileAccess.file_exists(log_path) else ""
	DirAccess.remove_absolute(log_path)
	if not run["ok"]:
		return run
	if not built:
		var text := _last_lines(printed if printed else run["output"])
		var hint := "Godot ended with code %d and did not write the file. Its last output:\n%s" % [run["code"], text]
		return fail("export.failed", hint, {"exit_code": run["code"]})
	return {"ok": true}


func _build(p: Dictionary, call: RefCounted) -> Dictionary:
	var found := _preset(p["preset"])
	if not found["ok"]:
		return found
	var pack: bool = p.get("pack_only", false)
	var target := ""
	if p.has("output_path"):
		var file := Files.resolve(p["output_path"])
		if not file["ok"]:
			return file
		target = file["path"]
	else:
		var saved: String = found["preset"]["export_path"]
		if saved.is_empty():
			return fail("export.no_output_path", "The preset has no export path. Give an output_path.")
		if pack and not saved.get_extension() in ["pck", "zip"]:
			saved = saved.get_basename() + ".pck"
		target = saved if saved.is_absolute_path() else "res://" + saved
	if pack and not target.get_extension() in ["pck", "zip"]:
		return fail("file.wrong_type", "A pack file has to end in .pck or .zip.", {"path": target})
	var absolute := ProjectSettings.globalize_path(target).simplify_path()
	var flag := "--export-pack" if pack else ("--export-debug" if p.get("debug", false) else "--export-release")
	var started := Time.get_ticks_msec()
	var done := await _export(found["preset"]["name"], absolute, flag, int(p.get("timeout_ms", _BUILD_MS)), call)
	if not done["ok"]:
		return done
	var path := ProjectSettings.localize_path(absolute)
	return ok(
		{"path": path, "size_bytes": FileAccess.get_size(absolute), "duration_ms": Time.get_ticks_msec() - started}
	)


## The folder of the Android SDK in the editor settings, or an empty string.
static func _editor_sdk() -> String:
	var key := "export/android/android_sdk_path"
	if Engine.is_editor_hint():
		var settings: Object = Engine.get_singleton(&"EditorInterface").get_editor_settings()
		return str(settings.get_setting(key)) if settings.has_setting(key) else ""
	var version := Engine.get_version_info()
	var file := "editor_settings-%d.%d.tres" % [version["major"], version["minor"]]
	var path := _editor_folder("config").path_join(file)
	if not FileAccess.file_exists(path):
		return ""
	var line := RegEx.create_from_string('(?m)^%s = "((?:[^"\\\\\\n]|\\\\.)*)"' % key)
	var found := line.search(FileAccess.get_file_as_string(path))
	return "" if found == null else found.get_string(1).c_unescape()


static func _find_adb() -> String:
	var chosen := OS.get_environment("TERRAVOLT_ADB")
	if not chosen.is_empty():
		return chosen if FileAccess.file_exists(chosen) else ""
	var windows := OS.get_name() == "Windows"
	var name := "adb.exe" if windows else "adb"
	for sdk: String in [_editor_sdk(), OS.get_environment("ANDROID_HOME"), OS.get_environment("ANDROID_SDK_ROOT")]:
		var path := sdk.path_join("platform-tools").path_join(name)
		if not sdk.is_empty() and FileAccess.file_exists(path):
			return path
	for folder in OS.get_environment("PATH").split(";" if windows else ":", false):
		if FileAccess.file_exists(folder.path_join(name)):
			return folder.path_join(name)
	return ""


## Run adb, as `{"ok": true, "code", "output"}`.
func _adb(args: PackedStringArray, timeout_ms: int, call: RefCounted) -> Dictionary:
	var adb := _find_adb()
	if adb.is_empty():
		var hint := "adb was not found. Set the Android SDK path in the editor settings or ANDROID_HOME, "
		hint += "or add adb to the PATH."
		return fail("android.adb_not_found", hint)
	return await _run(adb, args, timeout_ms, call)


func _devices(call: RefCounted) -> Dictionary:
	var run := await _adb(["devices", "-l"], _ADB_MS, call)
	if not run["ok"]:
		return run
	if run["code"] != 0:
		return fail("android.adb_failed", "adb devices failed:\n%s" % _last_lines(run["output"]))
	var devices := []
	for line: String in run["output"].replace("\r", "").split("\n", false):
		var words := line.split(" ", false)
		if line.begins_with("*") or line.begins_with("List of") or words.size() < 2:
			continue
		var device := {"serial": words[0], "state": words[1]}
		for word in words.slice(2):
			if word.begins_with("model:"):
				device["model"] = word.trim_prefix("model:")
		devices.append(device)
	return {"ok": true, "devices": devices}


func _list_android_devices(_p: Dictionary, call: RefCounted) -> Dictionary:
	var found := await _devices(call)
	return ok({"devices": found["devices"]}) if found["ok"] else found


## The package name as Godot makes it: `$genname` stands for the project name.
static func _package_name(written: String) -> String:
	if written.is_empty():
		written = "com.example.$genname"
	var letters := ""
	for c in str(ProjectSettings.get_setting("application/config/name", "")).to_lower():
		if (c >= "a" and c <= "z") or (c >= "0" and c <= "9" and not letters.is_empty()):
			letters += c
	return written.replace("$genname", letters if letters else "noname")


func _install_android(p: Dictionary, call: RefCounted) -> Dictionary:
	if not p.has("apk_path") and not p.has("preset"):
		return fail("protocol.invalid_params", "Give an apk_path or a preset.")
	var launch: bool = p.get("launch", false)
	var preset := {}
	if p.has("preset"):
		var found := _preset(p["preset"])
		if not found["ok"]:
			return found
		preset = found["preset"]
	elif launch:
		var android := _presets().filter(func(entry: Dictionary) -> bool: return entry["platform"] == "Android")
		if android.size() != 1:
			return fail("android.package_unknown", "Give the preset too, so that the app to start is known.")
		preset = android[0]
	if not preset.is_empty() and preset["platform"] != "Android":
		return fail("export.preset_unknown", "%s is not an Android preset." % preset["name"])
	var package := _package_name(preset.get("package", ""))
	if launch and RegEx.create_from_string("^[A-Za-z0-9_.]+$").search(package) == null:
		return fail("android.package_unknown", "%s is not a package name." % package)
	var apk := ""
	if p.has("apk_path"):
		var file := existing_file(p["apk_path"], "android.apk_not_found")
		if not file["ok"]:
			return file
		apk = ProjectSettings.globalize_path(file["path"])

	var listed := await _devices(call)
	if not listed["ok"]:
		return listed
	var device := _pick(listed["devices"], p.get("device", ""))
	if not device["ok"]:
		return device
	var serial: String = device["serial"]
	if apk.is_empty():
		apk = ProjectSettings.globalize_path("res://.godot/terravolt/install.apk")
		var built := await _export(preset["name"], apk, "--export-debug", _BUILD_MS, call)
		if not built["ok"]:
			return built

	var install := await _adb(["-s", serial, "install", "-r", apk], _INSTALL_MS, call)
	if not install["ok"]:
		return install
	if install["code"] != 0 or not install["output"].contains("Success"):
		return fail("android.install_failed", "adb could not install the app:\n%s" % _last_lines(install["output"]))
	var out := {"installed": true, "device": serial}
	if launch:
		var args := ["-s", serial, "shell", "monkey", "-p", package, "-c", "android.intent.category.LAUNCHER", "1"]
		var started := await _adb(PackedStringArray(args), _ADB_MS, call)
		if not started["ok"]:
			return started
		if started["code"] != 0 or started["output"].contains("No activities found"):
			var hint := "The app is installed, but %s did not start:\n%s" % [package, _last_lines(started["output"])]
			return fail("android.launch_failed", hint)
		out["launched"] = package
	return ok(out)


func _pick(devices: Array, wanted: String) -> Dictionary:
	var ready := devices.filter(func(d: Dictionary) -> bool: return d["state"] == "device")
	var serials := ", ".join(ready.map(func(d: Dictionary) -> String: return d["serial"]))
	if not wanted.is_empty():
		if ready.any(func(d: Dictionary) -> bool: return d["serial"] == wanted):
			return {"ok": true, "serial": wanted}
		var hint := "There is no ready device %s. Ready devices: %s." % [wanted, serials if serials else "none"]
		return fail("android.device_unknown", hint)
	if ready.size() == 1:
		return {"ok": true, "serial": ready[0]["serial"]}
	if ready.is_empty():
		return fail("android.no_device", "No Android device is ready. Connect one and allow USB debugging.")
	return fail("android.several_devices", "Several devices are ready. Name one of: %s." % serials)
