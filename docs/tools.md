# Tools

170 tools in 27 groups. This file is written by `npm run docs:tools` from
`packages/godot-mcp-addon/catalog`, where every parameter has its description too.

A star marks a tool that changes something. `--read-only` leaves those out. Parameters in bold are
required. Most tools that work on a scene also take `_mode`, see [settings](settings.md).

## analysis

| Tool                        | What it does                                                                                                                                                                              | Parameters                 |
| --------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- |
| `analysis_scene_complexity` | Count the nodes, depth, widest nodes and instances of one scene, or of the largest scenes of the project.                                                                                 | scene_path, pattern, limit |
| `analysis_signal_flow`      | Find script signals that nothing emits or connects, and scene connections to methods that don't exist. It reads the source, so a signal whose name is built at run time counts as unused. |                            |
| `analysis_metrics`          | Count scripts, lines of code without blank lines and comments, scenes, resources and assets outside addons.                                                                               |                            |

## animation

| Tool                        | What it does                                                                                                                           | Parameters                                                                         |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `animation_list`            | List the AnimationPlayer nodes of the scene with their animations.                                                                     | path, scene_path                                                                   |
| `animation_get`             | Show the tracks of an animation with their targets and keys.                                                                           | **path**, **animation**, scene_path                                                |
| `animation_create` *        | Create an animation, optionally with its tracks. A library that does not exist yet is added.                                           | **path**, **animation**, length, loop, step, tracks, overwrite, scene_path         |
| `animation_add_track` *     | Add a track with its keys to an animation. It is refused when the target does not exist, or when the animation already has this track. | **path**, **animation**, **target**, type, keys, interpolation, update, scene_path |
| `animation_set_keyframes` * | Add keys to a track. A key at the same time as an old one replaces it.                                                                 | **path**, **animation**, **track**, **keys**, replace, length, scene_path          |
| `animation_play` *          | Play, pause, stop or seek an AnimationPlayer of the running game, and tell what it plays.                                              | **path**, animation, action, speed, backwards, seek                                |

## animation_tree

| Tool                                 | What it does                                                                                               | Parameters                                                                                                                    |
| ------------------------------------ | ---------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `animation_tree_describe`            | Show the states, transitions, blend nodes and parameters of an AnimationTree.                              | **path**, scene_path                                                                                                          |
| `animation_tree_add_state` *         | Add a state to a state machine. A tree without a root gets a state machine. Give an animation or a type.   | **path**, **name**, animation, type, position, machine, scene_path                                                            |
| `animation_tree_remove_state` *      | Remove a state and its transitions.                                                                        | **path**, **name**, machine, scene_path                                                                                       |
| `animation_tree_add_transition` *    | Connect two states of a state machine. Start and End are states too.                                       | **path**, **from**, **to**, advance_condition, advance_expression, advance_mode, switch_mode, xfade_time, machine, scene_path |
| `animation_tree_remove_transition` * | Remove the transition between two states.                                                                  | **path**, **from**, **to**, machine, scene_path                                                                               |
| `animation_tree_travel` *            | In the running game, travel to a state and tell where the state machine is. Without a state it only tells. | **path**, state, machine, wait_ms                                                                                             |

## asset

| Tool                          | What it does                                                                                                                                                                       | Parameters                              |
| ----------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- |
| `asset_list`                  | List the files that Godot imports: images, sounds, models, fonts and others.                                                                                                       | kind, pattern                           |
| `asset_import_status`         | Show which assets are not imported, changed since the import, or failed to import.                                                                                                 | pattern                                 |
| `asset_reimport` *            | Import assets again. It needs paths or a pattern.                                                                                                                                  | paths, pattern                          |
| `asset_get_import_settings`   | Show the importer and the import settings of an asset.                                                                                                                             | **path**                                |
| `asset_set_import_settings` * | Set import settings of one or many assets and import them again. A setting that one of the files doesn't have is refused. It needs paths or a pattern.                             | paths, pattern, **settings**, dry_run   |
| `asset_add` *                 | Write an asset file into the project and import it. A new file that Godot can't import is removed again.                                                                           | **path**, **content_base64**, overwrite |
| `asset_preview`               | Show a picture of an image file. With the editor also of scenes, meshes, materials and other resources, when it can draw one.                                                      | **path**, max_size                      |
| `asset_metadata`              | Show what Godot knows about an asset: size of an image, length of a sound, meshes, animations and bounds of a model, family of a font.                                             | **path**                                |
| `asset_find_unused`           | List the assets that no scene, script, resource or project setting mentions, by path or UID. Paths that scripts put together at run time are not seen, so check before you delete. | kinds, pattern                          |

## audio

| Tool                 | What it does                                                                      | Parameters                                                    |
| -------------------- | --------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| `audio_list_buses`   | List the audio buses with their volume, sends and effects.                        |                                                               |
| `audio_add_bus` *    | Add a bus to the bus layout and save the layout file.                             | **name**, send_to, volume_db, index                           |
| `audio_remove_bus` * | Remove a bus from the layout. Buses that sent to it are sent elsewhere.           | **bus**, send_to                                              |
| `audio_set_bus` *    | Change the name, volume, mute, solo, bypass or send of a bus and save the layout. | **bus**, name, volume_db, mute, solo, bypass_effects, send_to |
| `audio_add_effect` * | Add an effect to a bus and save the layout.                                       | **bus**, **type**, properties, index                          |

## editor

| Tool                      | What it does                                                                                                                                              | Parameters             |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| `editor_screenshot`       | Take a picture of the editor window or of its 2D or 3D view. Only in the editor.                                                                          | target, max_size       |
| `editor_focus_node` *     | Select a node of the open scene and show it in the inspector. Only in the editor.                                                                         | **path**               |
| `editor_open_script` *    | Open a script in the script editor. Only in the editor.                                                                                                   | **path**, line, column |
| `editor_run_undo` *       | Undo the last steps in the open scene. Only in the editor.                                                                                                | steps                  |
| `editor_run_redo` *       | Redo steps that were undone in the open scene. Only in the editor.                                                                                        | steps                  |
| `editor_execute_script` * | Run GDScript inside the editor. The user has to allow it first, with the project setting terravolt_mcp/security/allow_execute_script. Only in the editor. | **code**               |
| `editor_error_log_tail`   | Show the last errors, warnings and messages Godot printed. The output of a running game is in runtime_log_tail.                                           | lines, level, after    |

## export

| Tool                          | What it does                                                                                                                | Parameters                                            |
| ----------------------------- | --------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| `export_list_presets`         | List the export presets, and whether the export templates of this Godot version are installed.                              |                                                       |
| `export_build` *              | Export with a separate headless Godot. It needs the export templates, except with pack_only.                                | **preset**, output_path, debug, pack_only, timeout_ms |
| `export_list_android_devices` | List the Android devices that adb sees.                                                                                     |                                                       |
| `export_install_android` *    | Install an APK on a device with adb, and start it if asked. With a preset and no apk_path, a debug build is exported first. | apk_path, preset, device, launch                      |

## input

| Tool                        | What it does                                                                                                                       | Parameters                     |
| --------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- | ------------------------------ |
| `input_list_actions`        | List the input actions of the project with their events.                                                                           | include_builtin                |
| `input_add_action` *        | Add an action to the input map of the project.                                                                                     | **name**, deadzone, events     |
| `input_remove_action` *     | Remove an action. It is refused while scripts or scenes use its name, and for the actions of Godot.                                | **name**, force                |
| `input_set_action_events` * | Replace all events of an action.                                                                                                   | **name**, **events**, deadzone |
| `input_rename_action` *     | Rename an action, also where scripts and scenes have its name as a whole string. Every line is listed, so look with dry_run first. | **from**, **to**, dry_run      |

## navigation

| Tool                      | What it does                                                                                                                                                                                               | Parameters                                                          |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------- |
| `navigation_add_region` * | Add a navigation region with a mesh that can be baked. With outline or size it is walkable at once: a 2D outline is baked and shrinks by agent_radius, a 3D one is used as it is until a bake replaces it. | parent_path, name, outline, size, dimension, properties, scene_path |
| `navigation_bake` *       | Bake a navigation region, or all of the scene, and save the result with the scene. The source geometry is the meshes and static colliders below the region. It is refused when a region gets no polygon.   | path, settings, scene_path                                          |
| `navigation_add_agent` *  | Add a NavigationAgent below a node that is to move.                                                                                                                                                        | parent_path, dimension, properties, scene_path                      |
| `navigation_path`         | Ask the navigation map of the running game for a path. It fails when the map is empty or there is no path.                                                                                                 | **from**, **to**, layers, optimize                                  |

## node

| Tool                         | What it does                                                                                                          | Parameters                                                                                |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `node_add` *                 | Add a node to the scene, optionally with nodes below it.                                                              | **type**, parent_path, name, properties, groups, children, index, unique_name, scene_path |
| `node_delete` *              | Delete a node and everything below it.                                                                                | **path**, scene_path                                                                      |
| `node_duplicate` *           | Copy a node and everything below it.                                                                                  | **path**, parent_path, name, scene_path                                                   |
| `node_move` *                | Move a node to another parent or another position. Paths to it in the scene and its animations are updated.           | **path**, parent_path, index, keep_global_transform, scene_path                           |
| `node_rename` *              | Rename a node. Paths to it in the scene and its animations are updated. Scripts that name it are listed, not changed. | **path**, **new_name**, scene_path                                                        |
| `node_get`                   | Show a node: its class, script, groups, children and the properties that differ from their defaults.                  | **path**, properties, all_properties, scene_path                                          |
| `node_modify` *              | Set properties, groups and metadata of a node in one step.                                                            | **path**, properties, add_groups, remove_groups, metadata, unique_name, scene_path        |
| `node_list_groups`           | List the groups of the scene and the nodes in them.                                                                   | path, scene_path                                                                          |
| `node_attach_script` *       | Attach a script to a node.                                                                                            | **path**, **script_path**, replace, scene_path                                            |
| `node_detach_script` *       | Remove the script from a node.                                                                                        | **path**, scene_path                                                                      |
| `node_evaluate_expression` * | Evaluate a Godot expression on a node of the scene, such as position.x + 10. The result is not saved.                 | **path**, **expression**, inputs, scene_path                                              |

## particle

| Tool                      | What it does                                                                                                                        | Parameters                                                                  |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| `particle_add_system` *   | Add a particle system, 2D or 3D like its parent, with a preset or your own material values.                                         | parent_path, preset, cpu, name, properties, material, dimension, scene_path |
| `particle_set_material` * | Change the process material of a particle system, and create it when there is none. On CPUParticles the values are set on the node. | **path**, **properties**, scene_path                                        |
| `particle_list_presets`   | List the presets that particle_add_system knows.                                                                                    |                                                                             |

## physics

| Tool                       | What it does                                                                                                 | Parameters                                                                   |
| -------------------------- | ------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------- |
| `physics_add_body` *       | Add a body or an area with its collision shape. 2D or 3D follows from the class.                             | **type**, **shape**, parent_path, name, properties, layers, mask, scene_path |
| `physics_set_layers` *     | Set the layers a body is on and the layers it detects. Give layers, mask or both. Unknown names are refused. | **path**, layers, mask, scene_path                                           |
| `physics_list_layers`      | List the layers that have a name in the project settings.                                                    | kind                                                                         |
| `physics_set_layer_name` * | Name a layer in the project settings. An empty name removes it.                                              | **kind**, **layer**, **name**                                                |
| `physics_raycast`          | Cast rays in the running game and report what they hit first. Start the game before.                         | from, to, rays, mask, exclude, hit_areas                                     |

## profile

| Tool              | What it does                                                                                                                                                                                           | Parameters                     |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------ |
| `profile_monitor` | Read Godot's performance monitors in the running game and give minimum, average and maximum of each. Godot updates frame rate and times only once a second. A headless game has no rendering monitors. | monitors, duration_ms, samples |

## project

| Tool                        | What it does                                                                                          | Parameters                    |
| --------------------------- | ----------------------------------------------------------------------------------------------------- | ----------------------------- |
| `project_info`              | Show the name, the main scene, the autoloads, the addons and the size of the project.                 |                               |
| `project_get_settings`      | Read project settings. Without a filter, the ones that were changed are returned.                     | names, prefix                 |
| `project_set_settings` *    | Change project settings. All of them or none are changed.                                             | **settings**, dry_run         |
| `project_list_autoloads`    | List the scripts and scenes that are loaded with every scene.                                         |                               |
| `project_add_autoload` *    | Load a script or scene with every scene.                                                              | **name**, **path**, singleton |
| `project_remove_autoload` * | Stop loading a script or scene with every scene.                                                      | **name**                      |
| `project_set_main_scene` *  | Choose the scene the game starts with.                                                                | **path**                      |
| `project_refresh` *         | Import new and changed files, and reload open scripts. Use it after files were changed outside Godot. | reload_scene                  |

## refactor

| Tool                      | What it does                                                                                                                                                 | Parameters                                                                |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------- |
| `refactor_rename_class` * | Rename a GDScript class_name in the code of all scripts and in scenes and resources. Strings and comments are not changed, strings with the name are listed. | **from**, **to**, rename_file, dry_run                                    |
| `refactor_move_folder` *  | Move a folder with all its files and update the res:// paths that point into it, also in strings and project settings. It refuses to overwrite files.        | **from**, **to**, dry_run                                                 |
| `refactor_replace_text` * | Find and replace in the text files that fit a pattern. project.godot is left alone.                                                                          | **find**, **replace**, **pattern**, regex, case_sensitive, dry_run, limit |

## resource

| Tool                            | What it does                                                                                                                                                                                         | Parameters                                |
| ------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------- |
| `resource_list`                 | List the .tres and .res files with their class and script class.                                                                                                                                     | type, pattern                             |
| `resource_get`                  | Show the class and script of a resource and the properties that differ from their defaults, with the resources inside of it.                                                                         | **path**, properties, max_depth           |
| `resource_create` *             | Create a .tres or .res file. Unknown properties are refused.                                                                                                                                         | **path**, **type**, properties, overwrite |
| `resource_update` *             | Set properties of a .tres or .res file. Unknown properties are refused, and so is a name that goes into a resource with its own file.                                                                | **path**, **properties**, dry_run         |
| `resource_duplicate` *          | Copy a file of the project under a new UID. A copy of a script loses its class_name, because two scripts can't share one.                                                                            | **path**, **new_path**, overwrite         |
| `resource_delete` *             | Delete any file of the project with its .import and .uid files. It is refused while other files use it, and the error names them. Paths that scripts put together at run time are not seen.          | **path**, force                           |
| `resource_rename` *             | Move any file of the project with its .import and .uid files, and update the references to it, also in project.godot. The extension stays. Paths that scripts put together at run time are not seen. | **from**, **to**, overwrite, dry_run      |
| `resource_get_dependencies`     | List the files that a file uses, and the ones of them that are missing.                                                                                                                              | **path**, deep                            |
| `resource_get_dependents`       | List the files that use a file, by path, UID or class name. Paths that scripts put together at run time are not seen.                                                                                | **path**                                  |
| `resource_replace_references` * | Make the files that use one file use another one. Both have to exist and to be of fitting classes.                                                                                                   | **from**, **to**, pattern, dry_run        |
| `resource_validate`             | Load resources, scenes, scripts and assets and report missing dependencies and the errors Godot prints. It needs a path or a pattern.                                                                | path, pattern                             |

## runtime

| Tool                          | What it does                                                                                   | Parameters                                                                     |
| ----------------------------- | ---------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| `runtime_play` *              | Start the game from the editor, like the play button. Only in the editor.                      | scene                                                                          |
| `runtime_start_headless` *    | Start the game in the background, to test it without a window. It has no picture and no sound. | scene, args, timeout_ms                                                        |
| `runtime_stop` *              | Stop the running game.                                                                         |                                                                                |
| `runtime_status`              | Show whether a game runs, how it was started and for how long.                                 |                                                                                |
| `runtime_list_nodes`          | Show the nodes of the running game as a tree.                                                  | root, max_depth, max_children                                                  |
| `runtime_inspect_node`        | Show the class, script, groups and properties of a node in the running game.                   | **path**, properties, include_signals                                          |
| `runtime_evaluate` *          | Evaluate a Godot expression on a node of the running game, such as velocity.length().          | **path**, **expression**, inputs                                               |
| `runtime_set_property` *      | Set a property of a node in the running game. The scene file stays as it is.                   | **path**, **key**, **value**                                                   |
| `runtime_call_method` *       | Call a method of a node in the running game and return its result.                             | **path**, **method**, args                                                     |
| `runtime_emit_signal` *       | Emit a signal of a node in the running game.                                                   | **path**, **signal**, args                                                     |
| `runtime_send_input` *        | Send key, mouse and gamepad events to the running game.                                        | **events**, delay_between_ms                                                   |
| `runtime_simulate_sequence` * | Hold down input actions one after another, for example to walk and then jump.                  | **sequence**, pace_ms                                                          |
| `runtime_click_ui` *          | Click a button or another control of the running game.                                         | **selector**, wait_after_ms                                                    |
| `runtime_navigate` *          | Move a node of the running game to a position or to another node.                              | **agent_path**, **target**, speed, timeout_ms, arrival_radius                  |
| `runtime_record_inputs` *     | Record what the player presses, to replay it later. There is one recording at a time.          | **action**                                                                     |
| `runtime_replay_inputs` *     | Replay the recorded input.                                                                     | speed                                                                          |
| `runtime_log_tail`            | Show what the running game printed, with its errors and warnings.                              | lines, level, after                                                            |
| `runtime_screenshot`          | Take a picture of the running game.                                                            | max_size                                                                       |
| `runtime_set_engine_param` *  | Change how the running game runs, for example in slow motion.                                  | time_scale, paused, physics_ticks_per_second, max_fps, vsync, debug_collisions |

## scene

| Tool                  | What it does                                                                                                                          | Parameters                                                        |
| --------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------- |
| `scene_list`          | List the scene files of the project.                                                                                                  | pattern, include_imported                                         |
| `scene_get`           | Show the root, the number of nodes and the dependencies of a scene file.                                                              | **path**                                                          |
| `scene_open` *        | Open a scene. Tools that work on a scene use it from now on.                                                                          | **path**                                                          |
| `scene_close` *       | Close the open scene. It is refused while the scene has unsaved changes, unless you say what to do with them.                         | unsaved                                                           |
| `scene_save` *        | Save the open scene. Headless Godot saves after every change by itself.                                                               |                                                                   |
| `scene_save_as` *     | Save the open scene to another file and go on with that file.                                                                         | **path**, overwrite                                               |
| `scene_create` *      | Create a scene file, optionally with nodes in it.                                                                                     | **path**, root_type, root_name, properties, children, overwrite   |
| `scene_delete` *      | Delete a scene file. It is refused while other files use the scene.                                                                   | **path**, force                                                   |
| `scene_instantiate` * | Place an instance of another scene in the scene.                                                                                      | **source_path**, parent_path, name, properties, index, scene_path |
| `scene_pack` *        | Save a node and everything below it as a new scene file.                                                                              | **path**, **output_path**, replace, overwrite, scene_path         |
| `scene_get_tree`      | Show the nodes of the scene as a tree.                                                                                                | path, max_depth, max_children, scene_path                         |
| `scene_find_in_tree`  | Find nodes of the scene by class, group or name.                                                                                      | type, group, name, below, limit, include_properties, scene_path   |
| `scene_validate`      | Look for missing files, scripts with errors and signals connected to methods that do not exist.                                       | scene_path                                                        |
| `scene_replace` *     | Replace a node by one of another class, or by a scene. The name, the groups, the children and all properties that both have are kept. | **path**, **type**, keep_children, scene_path                     |

## scene_3d

| Tool                           | What it does                                                                                                      | Parameters                                                                                      |
| ------------------------------ | ----------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `scene_3d_add_mesh_instance` * | Add a primitive, a mesh file or a model to a 3D scene, optionally with a material and a static collision body.    | **mesh**, material, collision, parent_path, name, properties, scene_path                        |
| `scene_3d_add_camera` *        | Add a Camera3D.                                                                                                   | parent_path, name, look_at, projection, current, properties, scene_path                         |
| `scene_3d_add_light` *         | Add a directional, omni or spot light.                                                                            | **type**, parent_path, name, color, energy, shadows, look_at, properties, scene_path            |
| `scene_3d_set_environment` *   | Change the WorldEnvironment of the scene, or add one. Only what you give is changed.                              | sky, ambient_color, ambient_energy, fog, fog_color, tonemap, glow, ssao, properties, scene_path |
| `scene_3d_add_gridmap` *       | Add a GridMap that uses a MeshLibrary, optionally with cells.                                                     | **mesh_library_path**, cell_size, cells, parent_path, name, properties, scene_path              |
| `scene_3d_frame_subject` *     | Move a camera so that the meshes and sprites of the subjects fit in its view, for the window size of the project. | **camera_path**, subjects, margin, yaw_deg, pitch_deg, scene_path                               |

## script

| Tool                     | What it does                                                                                                                                                                                                                                      | Parameters                                    |
| ------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------- |
| `script_list`            | List script and shader files with their language, class name, base class and line count.                                                                                                                                                          | pattern                                       |
| `script_read`            | Read a script or shader file as it is, with its line count and a revision for later writes.                                                                                                                                                       | **path**, from_line, to_line                  |
| `script_write` *         | Write a whole script or shader file and return what the compiler says about it. C# is not checked.                                                                                                                                                | **path**, **content**, overwrite, if_revision |
| `script_patch` *         | Replace pieces of text in a script or shader file. All edits are made or none. Returns the changed lines and the compiler's problems.                                                                                                             | **path**, **edits**, if_revision, dry_run     |
| `script_validate`        | Compile GDScript and shader files and return the compiler's messages with line numbers. C# can't be checked. Without path or pattern the whole project is checked.                                                                                | path, pattern                                 |
| `script_find_usages`     | Find a name as a whole word in the code of scripts and shaders.                                                                                                                                                                                   | **symbol**, pattern, include_strings          |
| `script_rename_symbol` * | Rename a variable, function, signal or constant in GDScript code, and in the scenes and resources that store it. It renames every use of the word, also on other objects, so try dry_run first. Strings are only listed. Class names are refused. | **from**, **to**, pattern, dry_run            |

## server

| Tool          | What it does                                                                     | Parameters   |
| ------------- | -------------------------------------------------------------------------------- | ------------ |
| `ping`        | Check that Godot answers.                                                        |              |
| `server_info` | Show the versions of the addon and Godot, the open project and where the log is. |              |
| `log_tail`    | Show the last calls and errors of the addon.                                     | lines, level |

## shader

| Tool                           | What it does                                                                                                                           | Parameters                                            |
| ------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------- |
| `shader_list`                  | List shader files, shader resources such as visual shaders, and the materials that use a shader.                                       | pattern                                               |
| `shader_validate`              | Compile a shader and return the compiler's messages with line numbers. An include is checked through the shaders that include it.      | **path**                                              |
| `shader_list_params`           | List the uniforms of a shader with type, default and range. For a material the values it sets are included, null meaning the default.  | **path**                                              |
| `shader_set_material_params` * | Set uniforms on a ShaderMaterial file, or on the material of a node. Name one of material_path and path. Unknown uniforms are refused. | material_path, path, property, **params**, scene_path |

## signal

| Tool                          | What it does                                                                                                   | Parameters                                                                               |
| ----------------------------- | -------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------- |
| `signal_list_declared`        | List the signals a node can emit, with their arguments.                                                        | **path**, include_builtin, scene_path                                                    |
| `signal_add_declaration` *    | Add a signal to a GDScript file.                                                                               | **script_path**, **name**, arguments, comment                                            |
| `signal_remove_declaration` * | Remove the declaration of a signal from a GDScript file. It is refused while the script still uses the signal. | **script_path**, **name**, force                                                         |
| `signal_connect` *            | Connect a signal to a method. The connection is saved with the scene.                                          | **path**, **signal**, **target_path**, **method**, deferred, one_shot, binds, scene_path |
| `signal_disconnect` *         | Remove a connection from the scene.                                                                            | **path**, **signal**, **target_path**, **method**, scene_path                            |
| `signal_list_connections`     | List the connections that are saved in the scene.                                                              | path, signal, scene_path                                                                 |
| `signal_bulk_connect` *       | Connect several signals in one step. All of them or none are connected.                                        | **connections**, scene_path                                                              |
| `signal_bulk_disconnect` *    | Remove several connections in one step. All of them or none are removed.                                       | **connections**, scene_path                                                              |
| `signal_graph`                | Draw the connections of the scene as a diagram.                                                                | format, scene_path                                                                       |

## template

| Tool                | What it does                                                                                                      | Parameters                                     |
| ------------------- | ----------------------------------------------------------------------------------------------------------------- | ---------------------------------------------- |
| `template_list`     | List the ready-made scenes and scripts that can be added to the project, with their options.                      |                                                |
| `template_create` * | Copy a template into the project and add its input actions and autoloads. Files are not overwritten unless asked. | **template**, folder, name, options, overwrite |

## testing

| Tool                       | What it does                                                                                                | Parameters                                                                                 |
| -------------------------- | ----------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ |
| `testing_list_suites`      | Find the tests of the project: GUT, GdUnit4 and plain test scripts.                                         |                                                                                            |
| `testing_run` *            | Run tests in separate headless Godot processes and return what passed and failed. It waits until they end.  | **framework**, paths, timeout_ms                                                           |
| `testing_check` *          | Evaluate expressions on nodes of the running game and say for each whether it holds and what its value was. | **checks**                                                                                 |
| `testing_run_scenario` *   | Play steps in the running game one after another: input, waiting, checks and screenshots.                   | **steps**, stop_on_failure, overwrite                                                      |
| `testing_compare_images` * | Compare two image files pixel by pixel and return the share of different pixels.                            | **path**, **golden_path**, tolerance, pixel_threshold, diff_path, create_golden, overwrite |

## theme_ui

| Tool                | What it does                                                                                                              | Parameters                                                                                                                       |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| `theme_ui_describe` | Show the items of a theme file, or the overrides of a control and the values it really uses.                              | theme_path, path, scene_path                                                                                                     |
| `theme_ui_set` *    | Set items in a theme file, which is created when missing, or as overrides of one control. Unknown item names are refused. | theme_path, path, type, base_type, colors, constants, font_sizes, fonts, styleboxes, default_font, default_font_size, scene_path |
| `theme_ui_preview`  | Take a picture of common controls with a theme. Only in the editor.                                                       | **theme_path**, max_size                                                                                                         |

## tilemap

| Tool                       | What it does                                                                                             | Parameters                                                                                |
| -------------------------- | -------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------- |
| `tilemap_create_tileset` * | Create a tile set file from a texture, with a tile for every part of the grid that is not empty.         | **output_path**, **texture_path**, **tile_size**, margins, separation, physics, overwrite |
| `tilemap_describe`         | Show the tile set of a TileMapLayer and the area it uses.                                                | **path**, scene_path                                                                      |
| `tilemap_tileset_info`     | List the sources, tiles, terrains, physics and custom data layers of a tile set. Give a file or a layer. | tileset_path, path, scene_path                                                            |
| `tilemap_set_cells` *      | Set or clear single cells of a TileMapLayer. It is refused for tiles the tile set does not have.         | **path**, **cells**, scene_path                                                           |
| `tilemap_fill` *           | Fill a rectangle or a polygon of cells with one tile, or clear it.                                       | **path**, rect, polygon, **tile**, source, alternative, scene_path                        |
| `tilemap_query_cells`      | List the cells of a TileMapLayer that have a tile.                                                       | **path**, rect, limit, scene_path                                                         |
| `tilemap_terrain_paint` *  | Paint cells with a terrain. Godot picks the tiles and adjusts the neighbors.                             | **path**, **cells**, **terrain**, terrain_set, scene_path                                 |

## router

These belong to the MCP server and work without Godot.

| Tool               | What it does                                                                                                | Parameters   |
| ------------------ | ----------------------------------------------------------------------------------------------------------- | ------------ |
| `router_status`    | Show whether the next call runs in the editor or in headless Godot, and what is missing when neither works. |              |
| `router_metrics`   | Show how often each tool ran and how long it took.                                                          |              |
| `headless_start` * | Start headless Godot, also for another project than the one in the settings.                                | project_path |
| `headless_stop` *  | Stop headless Godot. The next call that needs it starts it again.                                           |              |
