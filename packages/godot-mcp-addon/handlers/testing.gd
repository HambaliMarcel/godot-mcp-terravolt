@tool
extends "handler.gd"

## Running the tests of the project, checking the running game and comparing pictures.

const CodeFiles := preload("../services/code_files.gd")
const Source := preload("../services/source.gd")

const _FRAMEWORKS := ["gut", "gdunit4", "script"]
const _FOLDERS := {"gut": "res://addons/gut", "gdunit4": "res://addons/gdUnit4"}
const _SHOWN_LINES := 40
const _PICTURES := ["png", "jpg", "jpeg", "webp", "bmp"]
const _CONDITIONS := ["equals", "near", "is_true"]

static var _extends := {
	"gut": "(?m)\\bextends[ \\t]+(?:GutTest\\b|[\"']res://addons/gut/test\\.gd)",
	"gdunit4": "(?m)\\bextends[ \\t]+GdUnitTestSuite\\b",
	"script": "(?m)\\bextends[ \\t]+(?:SceneTree|MainLoop)\\b",
}


func register(dispatcher: Dispatcher) -> void:
	dispatcher.add("testing.list_suites", _list_suites)
	dispatcher.add_task("testing.run", _run)
	dispatcher.add_task("testing.check", _check)
	dispatcher.add_task("testing.run_scenario", _run_scenario)
	dispatcher.add("testing.compare_images", _compare_images)


func _list_suites(_p: Dictionary) -> Dictionary:
	var out := {}
	for framework: String in _FRAMEWORKS:
		var suites := []
		for path in _suites(framework):
			var tests := RegEx.create_from_string("(?m)^[ \\t]*func[ \\t]+test_\\w*")
			var count := tests.search_all(CodeFiles.read(path)).size()
			suites.append({"path": path} if framework == "script" else {"path": path, "tests": count})
		out[framework] = {"suites": suites}
		if framework != "script":
			out[framework]["installed"] = DirAccess.dir_exists_absolute(_FOLDERS[framework])
	return ok(out)


## The test files of a framework.
static func _suites(framework: String) -> Array:
	var base := RegEx.create_from_string(_extends[framework])
	return Array(Files.list(["gd"])).filter(
		func(path: String) -> bool:
			var name: String = path.get_file().get_basename()
			if framework == "script" and not (name.begins_with("test_") or name.ends_with("_test")):
				return false
			var text := CodeFiles.read(path)
			# The path of a base script is in a string, so comments and strings stay for GUT.
			return base.search(text if framework == "gut" else Source.code_only(text)) != null
	)


func _run(p: Dictionary, call: RefCounted) -> Dictionary:
	var framework: String = p["framework"]
	if framework != "script" and not DirAccess.dir_exists_absolute(_FOLDERS[framework]):
		return fail("testing.not_installed", "There is no %s in the project." % _FOLDERS[framework])
	var paths := []
	for raw: String in p.get("paths", []):
		var file := Files.resolve(raw)
		if not file["ok"]:
			return file
		var path: String = file["path"]
		if DirAccess.dir_exists_absolute(path):
			path = path.trim_suffix("/")
			paths.append_array(_suites(framework).filter(func(s: String) -> bool: return s.begins_with(path + "/")))
		elif Files.exists(path):
			paths.append(path)
		else:
			return fail("script.path_not_found", "There is no file or folder %s." % path, {"path": path})
	if not p.has("paths"):
		paths = _suites(framework)
	if paths.is_empty():
		return fail("testing.no_tests", "There are no %s tests to run. See testing_list_suites." % framework)
	var deadline := Time.get_ticks_msec() + int(p.get("timeout_ms", 120_000))
	if framework == "script":
		return await _run_scripts(paths, deadline, call)
	return await _run_framework(framework, paths, deadline, call)


## Each script is one test. It passes when it ends with code 0 and no script error.
func _run_scripts(paths: Array, deadline: int, call: RefCounted) -> Dictionary:
	var runs := []
	var failures := []
	for path: String in paths:
		if Time.get_ticks_msec() >= deadline or call.cancelled:
			failures.append({"suite": path, "message": "Not run, the time was up."})
			continue
		var run: Dictionary = await _godot(["--script", path], deadline, call)
		if not run["ok"]:
			return run
		var log_text: String = run["output"]
		var message := ""
		if run["timed_out"]:
			message = "It did not end in time and was stopped. A test script has to call quit()."
		elif run["exit_code"] != 0:
			message = "It ended with code %d." % run["exit_code"]
		elif log_text.contains("SCRIPT ERROR:"):
			message = "It printed a script error."
		if not message.is_empty():
			failures.append({"suite": path, "message": message})
		var ran := {"path": path, "exit_code": run["exit_code"], "timed_out": run["timed_out"]}
		ran["output"] = _tail(log_text)
		runs.append(ran)
	return ok(
		{
			"success": failures.is_empty(),
			"passed": paths.size() - failures.size(),
			"failed": failures.size(),
			"failures": failures,
			"runs": runs,
		}
	)


## GUT and GdUnit4 write a JUnit XML report. The results are read from that, not from the output.
func _run_framework(framework: String, paths: Array, deadline: int, call: RefCounted) -> Dictionary:
	var folder := "user://terravolt_test_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(folder)
	var global := ProjectSettings.globalize_path(folder)
	var arguments: Array
	if framework == "gut":
		arguments = [
			"--script", "res://addons/gut/gut_cmdln.gd", "-gtest=" + ",".join(paths), "-gexit",
			"-gjunit_xml_file=" + global.path_join("results.xml"),
		]
	else:
		arguments = ["--script", "res://addons/gdUnit4/bin/GdUnitCmdTool.gd"]
		for path: String in paths:
			arguments.append_array(["-a", path])
		arguments.append_array(["-rd", global, "--ignoreHeadlessMode"])
	var run: Dictionary = await _godot(arguments, deadline, call)
	if not run["ok"]:
		_remove(folder)
		return run
	var report := _junit(folder)
	_remove(folder)
	var exit_code: int = run["exit_code"]
	if report.is_empty() or report["passed"] + report["failed"] == 0:
		var hint := "%s wrote no results (exit code %d%s). Its last output:\n%s" % [
			framework, exit_code, ", stopped at the timeout" if run["timed_out"] else "", _tail(run["output"])
		]
		return fail("testing.no_results", hint, {"exit_code": exit_code, "timed_out": run["timed_out"]})
	# GdUnit4 ends with 101 when the tests passed with warnings.
	var clean := exit_code == 0 or (framework == "gdunit4" and exit_code == 101)
	report["success"] = report["failed"] == 0 and clean and not run["timed_out"]
	report["exit_code"] = exit_code
	report["timed_out"] = run["timed_out"]
	report["output"] = _tail(run["output"])
	return ok(report)


## Run this Godot on the project in a process of its own: `{"ok", "exit_code", "timed_out", "output"}`.
func _godot(arguments: Array, deadline: int, call: RefCounted) -> Dictionary:
	var log_path := OS.get_temp_dir().path_join("terravolt-test-%d.log" % Time.get_ticks_usec())
	var command := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", log_path]
	# A test run must not connect to the server as the running game.
	var saved := {}
	for name: String in ["TERRAVOLT_GAME_PORT", "TERRAVOLT_GAME_TOKEN"]:
		saved[name] = OS.get_environment(name)
		OS.unset_environment(name)
	var pid := OS.create_process(OS.get_executable_path(), command + arguments)
	for name: String in saved:
		OS.set_environment(name, saved[name])
	if pid <= 0:
		return fail("testing.spawn_failed", "The system could not start %s." % OS.get_executable_path())
	var tree: SceneTree = Engine.get_main_loop()
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline and not call.cancelled:
		await tree.process_frame
	var running := OS.is_process_running(pid)
	if running:
		OS.kill(pid)
	var exit_code := -1 if running else OS.get_process_exit_code(pid)
	var text := FileAccess.get_file_as_string(log_path)
	DirAccess.remove_absolute(log_path)
	return {"ok": true, "exit_code": exit_code, "timed_out": running, "output": text}


static func _tail(text: String) -> String:
	var lines := text.strip_edges().split("\n")
	return "\n".join(lines.slice(-_SHOWN_LINES))


## The results of the JUnit XML files below `folder`. Empty when there is none.
static func _junit(folder: String) -> Dictionary:
	var files := Files.list(["xml"], true, folder)
	if files.is_empty():
		return {}
	var out := {"passed": 0, "failed": 0, "skipped": 0, "failures": []}
	for path in files:
		var parser := XMLParser.new()
		if parser.open(path) != OK:
			return {}
		var test := {}
		var state := ""
		while parser.read() == OK:
			var kind := parser.get_node_type()
			var name := parser.get_node_name() if kind in [XMLParser.NODE_ELEMENT, XMLParser.NODE_ELEMENT_END] else ""
			if kind == XMLParser.NODE_ELEMENT and name == "testcase":
				test = {
					"suite": parser.get_named_attribute_value_safe("classname"),
					"test": parser.get_named_attribute_value_safe("name"),
				}
				state = "passed"
				if parser.is_empty():
					out["passed"] += 1
					test = {}
			elif kind == XMLParser.NODE_ELEMENT and name in ["failure", "error"] and not test.is_empty():
				state = "failed"
				test["message"] = parser.get_named_attribute_value_safe("message")
			elif kind == XMLParser.NODE_ELEMENT and name == "skipped" and not test.is_empty():
				state = "skipped"
			elif kind in [XMLParser.NODE_TEXT, XMLParser.NODE_CDATA] and state == "failed":
				var text := parser.get_node_data() if kind == XMLParser.NODE_TEXT else parser.get_node_name()
				if not text.strip_edges().is_empty():
					test["details"] = text.strip_edges().left(1000)
			elif kind == XMLParser.NODE_ELEMENT_END and name == "testcase" and not test.is_empty():
				out[state] += 1
				if state == "failed":
					out["failures"].append(test)
				test = {}
	return out


static func _remove(folder: String) -> void:
	for name in DirAccess.get_directories_at(folder):
		_remove(folder.path_join(name))
	for name in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder)


func _condition_problem(check: Dictionary) -> String:
	var given := _CONDITIONS.filter(func(key: String) -> bool: return check.has(key))
	if given.size() != 1:
		return "Each check needs exactly one of equals, near or is_true."
	return ""


func _check(p: Dictionary, call: RefCounted) -> Dictionary:
	for check: Dictionary in p["checks"]:
		var problem := _condition_problem(check)
		if not problem.is_empty():
			return fail("value.invalid", problem)
	return await game.request("testing.check", p, call)


func _run_scenario(p: Dictionary, call: RefCounted) -> Dictionary:
	var steps: Array = p["steps"]
	var overwrite: bool = p.get("overwrite", false)
	for i in steps.size():
		var valid := _check_step(steps[i], i, overwrite)
		if not valid["ok"]:
			return valid
	if not game.is_running():
		return fail("runtime.no_session", "No game is running. Start one with runtime_start_headless or runtime_play.")
	var results := []
	var failed := 0
	for i in steps.size():
		if call.cancelled or (failed > 0 and p.get("stop_on_failure", true)):
			break
		var result: Dictionary = await _step(steps[i], call)
		result["step"] = i
		failed += 0 if result["ok"] else 1
		results.append(result)
	var not_run := steps.size() - results.size()
	return ok({"passed": failed == 0 and not_run == 0, "steps": results, "not_run": not_run})


func _check_step(step: Dictionary, index: int, overwrite: bool) -> Dictionary:
	var kinds := ["input", "wait_ms", "wait_until", "check", "screenshot"].filter(
		func(key: String) -> bool: return step.has(key)
	)
	if kinds.size() != 1:
		var hint := "Step %d needs exactly one of input, wait_ms, wait_until, check or screenshot."
		return fail("value.invalid", hint % index)
	if step.has("check"):
		var problem := _condition_problem(step["check"])
		if not problem.is_empty():
			return fail("value.invalid", "Step %d: %s" % [index, problem])
	if step.has("screenshot"):
		return new_file(step["screenshot"], overwrite, ["png"])
	return {"ok": true}


func _step(step: Dictionary, call: RefCounted) -> Dictionary:
	var answer: Dictionary
	if step.has("input"):
		var input: Dictionary = step["input"]
		var duration := 0
		for action: Dictionary in input["sequence"]:
			duration += int(action.get("hold_ms", 100)) + int(input.get("pace_ms", 16))
		answer = await game.request("runtime.simulate_sequence", input, call, duration + 10_000)
	elif step.has("wait_ms"):
		answer = await game.request("testing.wait", {"ms": step["wait_ms"]}, call, int(step["wait_ms"]) + 10_000)
	elif step.has("wait_until"):
		var timeout := int(step.get("timeout_ms", 5000))
		var params := {"expression": step["wait_until"], "path": step.get("path", "."), "timeout_ms": timeout}
		answer = await game.request("testing.wait_until", params, call, timeout + 10_000)
	elif step.has("check"):
		answer = await game.request("testing.check", {"checks": [step["check"]]}, call)
		if answer["ok"]:
			var checked: Dictionary = answer["result"]["checks"][0]
			checked["ok"] = checked["holds"]
			checked.erase("holds")
			return checked
	else:
		answer = await _screenshot(step["screenshot"], call)
	if not answer["ok"]:
		return {"ok": false, "error": answer["error"]["data"]["app_code"], "hint": answer["error"]["data"]["hint"]}
	var result: Dictionary = answer["result"]
	result["ok"] = true
	return result


func _screenshot(raw: String, call: RefCounted) -> Dictionary:
	var answer: Dictionary = await game.request("runtime.screenshot", {"max_size": 16384}, call)
	if not answer["ok"]:
		return answer
	var path: String = Files.resolve(raw)["path"]
	var written := Files.write_bytes(path, Marshalls.base64_to_raw(answer["result"]["image_base64"]))
	if not written["ok"]:
		return written
	workspace.files_changed([path])
	return ok({"path": path, "width": answer["result"]["width"], "height": answer["result"]["height"]})


func _picture(raw: String) -> Dictionary:
	var file := existing_file(raw, "testing.image_not_found")
	if not file["ok"]:
		return file
	var extension: String = file["path"].get_extension().to_lower()
	if not extension in _PICTURES:
		return fail("file.wrong_type", "Pictures are .%s files." % ", .".join(_PICTURES), {"path": file["path"]})
	var bytes := FileAccess.get_file_as_bytes(file["path"])
	var image := Image.new()
	var error: Error
	match extension:
		"png":
			error = image.load_png_from_buffer(bytes)
		"webp":
			error = image.load_webp_from_buffer(bytes)
		"bmp":
			error = image.load_bmp_from_buffer(bytes)
		_:
			error = image.load_jpg_from_buffer(bytes)
	if error != OK:
		return fail("testing.image_unreadable", "Godot could not read the picture.", {"path": file["path"]})
	image.convert(Image.FORMAT_RGBA8)
	return {"ok": true, "path": file["path"], "image": image}


func _compare_images(p: Dictionary) -> Dictionary:
	var actual := _picture(p["path"])
	if not actual["ok"]:
		return actual
	var golden_file := Files.resolve(p["golden_path"])
	if not golden_file["ok"]:
		return golden_file
	if not Files.exists(golden_file["path"]) and p.get("create_golden", false):
		return _create_golden(actual["image"], golden_file["path"])
	var golden := _picture(p["golden_path"])
	if not golden["ok"]:
		return golden
	var diff_path := ""
	if p.has("diff_path"):
		var diff_file := new_file(p["diff_path"], p.get("overwrite", false), ["png"])
		if not diff_file["ok"]:
			return diff_file
		diff_path = diff_file["path"]

	var image: Image = actual["image"]
	var other: Image = golden["image"]
	if image.get_size() != other.get_size():
		var sizes := {"size": Values.to_json(image.get_size()), "golden_size": Values.to_json(other.get_size())}
		sizes["match"] = false
		return ok(sizes)
	var compared := _difference(image, other, float(p.get("pixel_threshold", 0.0)))
	var share := float(compared["count"]) / (image.get_width() * image.get_height())
	var result := {"match": share <= float(p.get("tolerance", 0.0)), "different": share}
	result["different_pixels"] = compared["count"]
	if not diff_path.is_empty() and compared["count"] > 0:
		DirAccess.make_dir_recursive_absolute(diff_path.get_base_dir())
		if compared["image"].save_png(diff_path) != OK:
			return fail("file.write_failed", "Godot could not save the picture.", {"path": diff_path})
		workspace.files_changed([diff_path])
		result["diff_path"] = diff_path
	return ok(result)


func _create_golden(image: Image, path: String) -> Dictionary:
	if path.get_extension().to_lower() != "png":
		return fail("file.wrong_type", "A new golden picture is a .png file.", {"path": path})
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if image.save_png(path) != OK:
		return fail("file.write_failed", "Godot could not save the picture.", {"path": path})
	workspace.files_changed([path])
	return ok({"created": path})


## The pixels of two pictures of one size that differ by more than `threshold` in a channel, as a count
## and as a picture that shows them red on a faded copy.
static func _difference(image: Image, golden: Image, threshold: float) -> Dictionary:
	var a := image.get_data()
	var b := golden.get_data()
	var marked := a.duplicate()
	var limit := int(threshold * 255.0)
	var count := 0
	for at in range(0, a.size(), 4):
		var differs := false
		for channel in 4:
			differs = differs or absi(a[at + channel] - b[at + channel]) > limit
		if differs:
			count += 1
			marked[at] = 255
			marked[at + 1] = 0
			marked[at + 2] = 0
			marked[at + 3] = 255
		else:
			marked[at + 3] = a[at + 3] / 4
	var picture := Image.create_from_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, marked)
	return {"count": count, "image": picture}
