# Battle-royale bot.
# Wanders until it acquires a target (player or other bot) in range with
# line of sight, then strafes and shoots. Some bots are flagged as cheaters:
# near-perfect accuracy, high headshot rate, fast fire — designed to trip
# the Kafka cheat-detector downstream.
extends CharacterBody3D

signal died(victim_id: String, killer_id: String)

const WALK_SPEED := 4.5
const ENGAGE_RANGE := 45.0
const BASE_DAMAGE := 22.0

var entity_id: String = ""
var is_cheater: bool = false
var health := 100.0
var alive := true

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _wander_target := Vector3.ZERO
var _fire_timer := 0.0
var _retarget_timer := 0.0
var _target: Node3D = null
var _accuracy := 0.35
var _fire_cooldown := 0.9
var _headshot_chance := 0.15
var _body_mesh: MeshInstance3D

func setup(id: String, cheater: bool) -> void:
	entity_id = id
	is_cheater = cheater
	if cheater:
		_accuracy = 0.95
		_fire_cooldown = 0.18
		_headshot_chance = 0.9

func _ready() -> void:
	var col := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	col.shape = capsule
	col.position = Vector3(0, 0.9, 0)
	add_child(col)

	_body_mesh = MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = 0.4
	mesh.height = 1.8
	_body_mesh.mesh = mesh
	_body_mesh.position = Vector3(0, 0.9, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.85, 0.25, 0.2) if is_cheater else Color(0.9, 0.6, 0.15)
	mat.roughness = 0.6
	_body_mesh.material_override = mat
	add_child(_body_mesh)

	# Head marker so headshots are visually meaningful
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.22
	head_mesh.height = 0.44
	head.mesh = head_mesh
	head.position = Vector3(0, 1.75, 0)
	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.15, 0.15, 0.18)
	head.material_override = head_mat
	add_child(head)

	_pick_wander_target()

func _physics_process(delta: float) -> void:
	if not alive:
		return

	if not is_on_floor():
		velocity.y -= _gravity * delta

	_retarget_timer -= delta
	if _retarget_timer <= 0.0:
		_retarget_timer = 0.75
		_acquire_target()

	var move_dir := Vector3.ZERO
	if _target != null and is_instance_valid(_target) and _target.get("alive"):
		var to_target := _target.global_position - global_position
		var dist := to_target.length()
		look_at(Vector3(_target.global_position.x, global_position.y, _target.global_position.z), Vector3.UP)
		if dist > 15.0:
			move_dir = to_target.normalized()
		else:
			# strafe
			move_dir = to_target.cross(Vector3.UP).normalized() * (1.0 if int(entity_id.hash()) % 2 == 0 else -1.0)
		_fire_timer -= delta
		if _fire_timer <= 0.0 and dist < ENGAGE_RANGE:
			_fire_timer = _fire_cooldown
			_shoot_at(_target)
	else:
		if global_position.distance_to(_wander_target) < 2.0:
			_pick_wander_target()
		move_dir = (_wander_target - global_position).normalized()
		look_at(Vector3(_wander_target.x, global_position.y, _wander_target.z), Vector3.UP)

	move_dir.y = 0
	velocity.x = move_dir.x * WALK_SPEED
	velocity.z = move_dir.z * WALK_SPEED
	move_and_slide()

func _acquire_target() -> void:
	_target = null
	var best_dist := ENGAGE_RANGE
	for node in get_tree().get_nodes_in_group("combatants"):
		if node == self or not node.get("alive"):
			continue
		var d: float = global_position.distance_to(node.global_position)
		if d < best_dist and _has_line_of_sight(node):
			best_dist = d
			_target = node

func _has_line_of_sight(node: Node3D) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3(0, 1.5, 0),
		node.global_position + Vector3(0, 1.5, 0)
	)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	return not hit.is_empty() and hit.get("collider") == node

func _shoot_at(target: Node3D) -> void:
	if randf() > _accuracy:
		return  # missed
	var headshot := randf() < _headshot_chance
	var dmg := BASE_DAMAGE * (2.0 if headshot else 1.0)
	if target.has_method("take_damage"):
		target.take_damage(dmg, entity_id, headshot)

func take_damage(amount: float, attacker_id: String, _headshot: bool = false) -> void:
	if not alive:
		return
	health -= amount
	_body_mesh.material_override.albedo_color = _body_mesh.material_override.albedo_color.lerp(Color(0.4, 0.05, 0.05), 0.25)
	if health <= 0.0:
		alive = false
		died.emit(entity_id, attacker_id)
		# Ragdoll-ish: tip over and fade
		var tween := create_tween()
		tween.tween_property(self, "rotation:x", -PI / 2.0, 0.4)
		tween.tween_property(self, "scale", Vector3(1, 0.2, 1), 1.0)
		tween.tween_callback(queue_free)

func _pick_wander_target() -> void:
	_wander_target = Vector3(randf_range(-90, 90), 0, randf_range(-90, 90))
