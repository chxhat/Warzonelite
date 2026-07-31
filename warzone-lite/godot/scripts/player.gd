# First-person player controller.
# Built procedurally: creates its own collision capsule and camera in _ready().
extends CharacterBody3D

signal died(victim_id: String, killer_id: String)
signal health_changed(health: float, armor: float)
signal got_kill(victim_id: String)

const WALK_SPEED := 6.0
const SPRINT_SPEED := 9.5
const JUMP_VELOCITY := 4.8
const MOUSE_SENS := 0.002
const FIRE_COOLDOWN := 0.12
const WEAPON_DAMAGE := 26.0
const WEAPON_RANGE := 250.0

var entity_id: String
var health := 100.0
var armor := 0.0
var kills := 0
var alive := true

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _fire_timer := 0.0
var cam: Camera3D

func _ready() -> void:
	entity_id = Telemetry.player_id

	var col := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	col.shape = capsule
	col.position = Vector3(0, 0.9, 0)
	add_child(col)

	cam = Camera3D.new()
	cam.position = Vector3(0, 1.6, 0)
	cam.fov = 80.0
	cam.current = true
	add_child(cam)

	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _unhandled_input(event: InputEvent) -> void:
	if not alive:
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENS)
		cam.rotate_x(-event.relative.y * MOUSE_SENS)
		cam.rotation.x = clamp(cam.rotation.x, -1.4, 1.4)
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = (
			Input.MOUSE_MODE_VISIBLE
			if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
			else Input.MOUSE_MODE_CAPTURED
		)

func _physics_process(delta: float) -> void:
	if not alive:
		return

	if not is_on_floor():
		velocity.y -= _gravity * delta
	elif Input.is_action_just_pressed("jump"):
		velocity.y = JUMP_VELOCITY

	var speed := SPRINT_SPEED if Input.is_action_pressed("sprint") else WALK_SPEED
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	if direction != Vector3.ZERO:
		velocity.x = direction.x * speed
		velocity.z = direction.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 0.5)
		velocity.z = move_toward(velocity.z, 0.0, speed * 0.5)

	move_and_slide()

	# Push physics props we walk into
	for i in range(get_slide_collision_count()):
		var c := get_slide_collision(i)
		var body := c.get_collider()
		if body is RigidBody3D:
			body.apply_central_impulse(-c.get_normal() * 2.0)

	_fire_timer = max(0.0, _fire_timer - delta)
	if Input.is_action_pressed("shoot") and _fire_timer == 0.0:
		_fire_timer = FIRE_COOLDOWN
		_shoot()

func _shoot() -> void:
	var space := get_world_3d().direct_space_state
	var from := cam.global_position
	# Slight spread
	var spread := Vector3(randf_range(-0.005, 0.005), randf_range(-0.005, 0.005), 0)
	var dir := -(cam.global_transform.basis.z + spread).normalized()
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * WEAPON_RANGE)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return
	var collider = hit.get("collider")
	if collider is RigidBody3D:
		collider.apply_impulse(dir * 8.0, hit["position"] - collider.global_position)
	if collider != null and collider.has_method("take_damage"):
		var headshot := hit["position"].y - collider.global_position.y > 1.4
		var dmg := WEAPON_DAMAGE * (2.0 if headshot else 1.0)
		collider.take_damage(dmg, entity_id, headshot)

func take_damage(amount: float, attacker_id: String, _headshot: bool = false) -> void:
	if not alive:
		return
	var absorbed: float = min(armor, amount * 0.6)
	armor -= absorbed
	health -= (amount - absorbed)
	health_changed.emit(health, armor)
	if health <= 0.0:
		alive = false
		died.emit(entity_id, attacker_id)

func add_armor(amount: float) -> void:
	armor = min(150.0, armor + amount)
	health_changed.emit(health, armor)

func register_kill(victim_id: String) -> void:
	kills += 1
	got_kill.emit(victim_id)
