# Main game controller — builds the whole world procedurally and runs the
# battle-royale match loop. Every gameplay event is forwarded to the
# Telemetry singleton, which streams it into the Kafka pipeline.
extends Node3D

const MAP_SIZE := 200.0
const NUM_BOTS := 23
const CHEATER_RATIO := 0.13
const ZONE_START_RADIUS := 140.0
const ZONE_MIN_RADIUS := 12.0
const ZONE_SHRINK_RATE := 1.6      # meters/sec while shrinking
const ZONE_DAMAGE_PER_SEC := 6.0
const ZONE_PHASE_PAUSE := 20.0     # seconds between shrink phases

var player: CharacterBody3D
var bots: Array = []
var zone_radius := ZONE_START_RADIUS
var zone_center := Vector3.ZERO
var zone_shrinking := false
var zone_phase_timer := 15.0
var zone_mesh: MeshInstance3D
var match_start_ms := 0
var match_over := false

var hud_health: Label
var hud_alive: Label
var hud_kills: Label
var hud_zone: Label
var hud_center: Label

func _ready() -> void:
	_setup_input_map()
	_build_environment()
	_build_terrain()
	_build_cover(46)
	_build_physics_props(24)
	_build_buy_stations(3)
	_build_zone_visual()
	_spawn_player()
	_spawn_bots()
	_build_hud()

	match_start_ms = Time.get_ticks_msec()
	Telemetry.start_session()

func _setup_input_map() -> void:
	var actions := {
		"move_forward": KEY_W, "move_back": KEY_S,
		"move_left": KEY_A, "move_right": KEY_D,
		"jump": KEY_SPACE, "sprint": KEY_SHIFT,
		"interact": KEY_E, "restart": KEY_R,
	}
	for action in actions:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
			var ev := InputEventKey.new()
			ev.physical_keycode = actions[action]
			InputMap.action_add_event(action, ev)
	if not InputMap.has_action("shoot"):
		InputMap.add_action("shoot")
		var mb := InputEventMouseButton.new()
		mb.button_index = MOUSE_BUTTON_LEFT
		InputMap.action_add_event("shoot", mb)

func _build_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.46, 0.75)
	sky_mat.sky_horizon_color = Color(0.75, 0.78, 0.82)
	sky_mat.ground_bottom_color = Color(0.2, 0.19, 0.17)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.ssao_enabled = true
	env.glow_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.7, 0.75, 0.8)
	env.fog_density = 0.004
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -30, 0)
	sun.light_energy = 1.3
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 250.0
	add_child(sun)

func _build_terrain() -> void:
	var ground := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(MAP_SIZE * 2, 1, MAP_SIZE * 2)
	col.shape = shape
	col.position = Vector3(0, -0.5, 0)
	ground.add_child(col)

	var mesh_inst := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(MAP_SIZE * 2, MAP_SIZE * 2)
	mesh_inst.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.32, 0.42, 0.25)
	mat.roughness = 0.95
	mesh_inst.material_override = mat
	ground.add_child(mesh_inst)
	add_child(ground)

func _build_cover(count: int) -> void:
	for i in range(count):
		var body := StaticBody3D.new()
		var is_tower := randf() < 0.2
		var size := Vector3(
			randf_range(2.5, 8.0),
			randf_range(8.0, 16.0) if is_tower else randf_range(2.0, 5.0),
			randf_range(2.5, 8.0)
		)
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		col.shape = shape
		body.add_child(col)

		var mesh_inst := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		mesh_inst.mesh = box
		var mat := StandardMaterial3D.new()
		var g := randf_range(0.45, 0.65)
		mat.albedo_color = Color(g, g * 0.98, g * 0.92)
		mat.roughness = 0.8
		mesh_inst.material_override = mat
		body.add_child(mesh_inst)

		body.position = Vector3(
			randf_range(-MAP_SIZE * 0.85, MAP_SIZE * 0.85),
			size.y / 2.0,
			randf_range(-MAP_SIZE * 0.85, MAP_SIZE * 0.85)
		)
		add_child(body)

func _build_physics_props(count: int) -> void:
	for i in range(count):
		var prop := RigidBody3D.new()
		prop.mass = 12.0
		var size := Vector3.ONE * randf_range(0.8, 1.6)
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = size
		col.shape = shape
		prop.add_child(col)

		var mesh_inst := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		mesh_inst.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.55, 0.35, 0.18)
		mat.roughness = 0.7
		mesh_inst.material_override = mat
		prop.add_child(mesh_inst)

		prop.position = Vector3(
			randf_range(-MAP_SIZE * 0.7, MAP_SIZE * 0.7),
			size.y,
			randf_range(-MAP_SIZE * 0.7, MAP_SIZE * 0.7)
		)
		add_child(prop)

func _build_buy_stations(count: int) -> void:
	for i in range(count):
		var station := Area3D.new()
		station.add_to_group("buy_stations")
		var col := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(3, 3, 3)
		col.shape = shape
		station.add_child(col)

		var mesh_inst := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(1.4, 2.2, 1.4)
		mesh_inst.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.1, 0.9, 0.5)
		mat.emission_enabled = true
		mat.emission = Color(0.1, 0.9, 0.5)
		mat.emission_energy_multiplier = 1.5
		mesh_inst.material_override = mat
		mesh_inst.position = Vector3(0, 1.1, 0)
		station.add_child(mesh_inst)

		var angle := TAU * float(i) / float(count)
		station.position = Vector3(cos(angle), 0, sin(angle)) * MAP_SIZE * 0.4
		add_child(station)

func _build_zone_visual() -> void:
	zone_mesh = MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 80.0
	cyl.radial_segments = 96
	zone_mesh.mesh = cyl
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.2, 0.5, 1.0, 0.12)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	zone_mesh.material_override = mat
	zone_mesh.position = Vector3(0, 40, 0)
	add_child(zone_mesh)

func _spawn_player() -> void:
	player = CharacterBody3D.new()
	player.set_script(load("res://scripts/player.gd"))
	player.position = Vector3(randf_range(-60, 60), 2, randf_range(-60, 60))
	player.add_to_group("combatants")
	add_child(player)
	player.died.connect(_on_combatant_died)
	player.got_kill.connect(_on_player_kill)
	player.health_changed.connect(_on_player_health_changed)

func _spawn_bots() -> void:
	for i in range(NUM_BOTS):
		var bot := CharacterBody3D.new()
		bot.set_script(load("res://scripts/bot.gd"))
		var cheater := randf() < CHEATER_RATIO
		bot.setup("bot%03d" % i, cheater)
		bot.position = Vector3(
			randf_range(-MAP_SIZE * 0.8, MAP_SIZE * 0.8), 2,
			randf_range(-MAP_SIZE * 0.8, MAP_SIZE * 0.8)
		)
		bot.add_to_group("combatants")
		add_child(bot)
		bot.died.connect(_on_combatant_died)
		bots.append(bot)
		Telemetry.emit_event("player_join", {"platform": "bot"}, bot.entity_id)

func _process(delta: float) -> void:
	_update_zone(delta)
	_update_hud()
	_handle_interact()
	if match_over and Input.is_action_just_pressed("restart"):
		get_tree().reload_current_scene()

func _update_zone(delta: float) -> void:
	zone_phase_timer -= delta
	if zone_phase_timer <= 0.0:
		zone_shrinking = not zone_shrinking
		zone_phase_timer = ZONE_PHASE_PAUSE if not zone_shrinking else randf_range(20.0, 35.0)
	if zone_shrinking and zone_radius > ZONE_MIN_RADIUS:
		zone_radius = max(ZONE_MIN_RADIUS, zone_radius - ZONE_SHRINK_RATE * delta)
	zone_mesh.scale = Vector3(zone_radius, 1, zone_radius)

	# Damage anything outside the zone
	for node in get_tree().get_nodes_in_group("combatants"):
		if not node.get("alive"):
			continue
		var flat := Vector2(node.global_position.x, node.global_position.z)
		if flat.distance_to(Vector2(zone_center.x, zone_center.z)) > zone_radius:
			node.take_damage(ZONE_DAMAGE_PER_SEC * delta, "zone")

func _handle_interact() -> void:
	if not player.alive or not Input.is_action_just_pressed("interact"):
		return
	for station in get_tree().get_nodes_in_group("buy_stations"):
		if player.global_position.distance_to(station.global_position) < 3.5:
			player.add_armor(50.0)
			Telemetry.emit_event("purchase", {
				"item_id": "armor_plate_bundle",
				"price_usd": 4.99,
				"currency": "USD",
			})
			_flash_center("ARMOR PURCHASED (+50)")
			return

func _on_player_kill(_victim_id: String) -> void:
	pass  # HUD reads player.kills directly

func _on_player_health_changed(_h: float, _a: float) -> void:
	pass  # HUD polls each frame

func _on_combatant_died(victim_id: String, killer_id: String) -> void:
	# Telemetry: a death for the victim, a kill for the killer
	Telemetry.emit_event("death", {"map": "frostpeak", "cause": killer_id}, victim_id)
	if killer_id != "zone":
		var killer := _find_combatant(killer_id)
		var headshot := false
		if killer != null and killer.get("is_cheater"):
			headshot = randf() < 0.9
		Telemetry.emit_event("kill", {
			"weapon": "rifle", "map": "frostpeak", "headshot": headshot,
		}, killer_id)
		if killer == player:
			player.register_kill(victim_id)
			_flash_center("ELIMINATED %s" % victim_id)
		elif killer != null and randf() < 0.3:
			var lines := ["ez", "gg", "sit down", "too easy", "uninstall noob"]
			Telemetry.emit_event("chat_message", {"message": lines.pick_random()}, killer_id)

	if victim_id == player.entity_id:
		_end_match(false)
	elif _alive_count() <= 1 and player.alive:
		_end_match(true)

func _find_combatant(id: String) -> Node:
	for node in get_tree().get_nodes_in_group("combatants"):
		if node.get("entity_id") == id:
			return node
	return null

func _alive_count() -> int:
	var n := 0
	for node in get_tree().get_nodes_in_group("combatants"):
		if node.get("alive"):
			n += 1
	return n

func _end_match(won: bool) -> void:
	if match_over:
		return
	match_over = true
	var placement := 1 if won else _alive_count() + 1
	var duration := int((Time.get_ticks_msec() - match_start_ms) / 1000.0)
	Telemetry.emit_event("match_result", {
		"map": "frostpeak",
		"mode": "battle_royale",
		"placement": placement,
		"duration_sec": duration,
	})
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	hud_center.text = ("VICTORY — #1" if won else "ELIMINATED — placed #%d" % placement) \
		+ "\nKills: %d  |  Press R to restart" % player.kills
	hud_center.visible = true

func _flash_center(text: String) -> void:
	hud_center.text = text
	hud_center.visible = true
	var timer := get_tree().create_timer(1.4)
	timer.timeout.connect(func():
		if not match_over:
			hud_center.visible = false
	)

func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)

	var crosshair := Label.new()
	crosshair.text = "+"
	crosshair.add_theme_font_size_override("font_size", 28)
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	canvas.add_child(crosshair)

	hud_health = _make_label(canvas, Control.PRESET_BOTTOM_LEFT, Vector2(24, -56))
	hud_kills = _make_label(canvas, Control.PRESET_BOTTOM_RIGHT, Vector2(-220, -56))
	hud_alive = _make_label(canvas, Control.PRESET_TOP_RIGHT, Vector2(-220, 24))
	hud_zone = _make_label(canvas, Control.PRESET_TOP_LEFT, Vector2(24, 24))

	hud_center = Label.new()
	hud_center.add_theme_font_size_override("font_size", 40)
	hud_center.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hud_center.set_anchors_preset(Control.PRESET_CENTER)
	hud_center.position += Vector2(-260, -140)
	hud_center.visible = false
	canvas.add_child(hud_center)

func _make_label(parent: Node, preset: int, offset: Vector2) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 24)
	label.set_anchors_preset(preset)
	label.position += offset
	parent.add_child(label)
	return label

func _update_hud() -> void:
	hud_health.text = "HP %d  |  ARMOR %d" % [max(0, int(player.health)), int(player.armor)]
	hud_kills.text = "KILLS %d" % player.kills
	hud_alive.text = "ALIVE %d / %d" % [_alive_count(), NUM_BOTS + 1]
	var zone_state := "SHRINKING" if zone_shrinking else "next shrink %ds" % int(max(0, zone_phase_timer))
	hud_zone.text = "ZONE %dm — %s" % [int(zone_radius), zone_state]
