extends CharacterBody2D

signal died

enum State {
	APPROACH,
	ATTACK,
	RETREAT,
	PATROL,
	SEARCH
}


const SPEED = 150.0

@onready var nav_agent: NavigationAgent2D = $NavigationAgent2D

@onready var attack_pivot: Node2D = $AttackPivot
@onready var vision_cone: Area2D = $AttackPivot/VisionCone
@onready var vision_cone_hitbox: CollisionPolygon2D = $AttackPivot/VisionCone/CollisionPolygon2D
@onready var attack_area: Area2D = $AttackPivot/AttackArea
@onready var attack_area_hitbox: CollisionShape2D = $AttackPivot/AttackArea/CollisionShape2D
@onready var atack_area_shape: Polygon2D = $AttackPivot/AttackArea/Polygon2D
@onready var attack_vision: RayCast2D = $AttackPivot/Vision
@onready var attack_timer: Timer = $AttackTimer
@onready var windup_timer: Timer = $WindupTimer
@onready var search_timer: Timer = $SearchTimer
@onready var lost_sight_timer: Timer = $LostSightTimer
@onready var search_pause_timer: Timer = $SearchPauseTimer


var player: CharacterBody2D
var enemy_scene: PackedScene = preload("res://scene/enemy.tscn")
var facing_direction: Vector2 = Vector2.DOWN

var max_health: int = 100
var health: int = max_health
var attack_count: int = 0
var attack_started: bool = false
var retreat_started: bool = false

var current_state = State.PATROL

var patrol_points: Array[Node2D] = []
var current_patrol_index: int = 0 # Position
var patrol_initialized: bool = false
var last_seen_position: Vector2

var search_angle: float
var search_rotation_timer: float = 0.0
var search_center: Vector2
var search_radius = 100
var search_paused = false

func _ready() -> void:
	player = get_parent().get_node("Player")
	
	var points = get_tree().current_scene.get_node("PatrolPoints")
	for point in points.get_children():
		patrol_points.append(point)

func approach() -> void:
	var distance = global_position.distance_to(player.global_position)
	if distance <= 30: # Distance between player and enemy before stopping
		print("Entering attack")
		change_state(State.ATTACK)
		return
	move_to_player()

func attack() -> void:
	var distance = global_position.distance_to(player.global_position)
	
	if distance > 24:
		attack_started = false
		windup_timer.stop()
		atack_area_shape.hide()
		move_to_player()
		return
	
	velocity = Vector2.ZERO
	move_and_slide()
	
	if not attack_started:
		
		windup_timer.start()
		atack_area_shape.show()
		attack_started = true
		return
		
	if attack_timer.is_stopped() and windup_timer.is_stopped():
		
		print("attack timer stopped")
		print("Bodies detected: ", $AttackPivot/AttackArea.get_overlapping_bodies().size())
		
		for body in attack_area.get_overlapping_bodies():
			if body.is_in_group("Player"):
				body.take_damage(10)
				print("Enemy succesfully attacked player")

		attack_timer.start()
		attack_started = false
		atack_area_shape.hide()

# TODO: The enemy should essentially be relentless until damaged sufficiently, then enter retreat to heal and enter patrol/come back to last known position
# TODO: Eventually discard attack_count in attack() and have a check in enemy take_damage() to determine when to enter retreat
func retreat() -> void:
	if not retreat_started:
			# For an hypothetical coordinate of our player (100, 100) and enemy (200, 100). We get (200 - 100, 100-100) to get 100 on x. That is a vector direction
			# Normalizing gives us a unit vector (i.e. the length, Vector2(1,0). Now we have a direction
		#var run_direction = (global_position - player.global_position).normalized()
			# With that direction we can choose the distance and let the nav agent handle the obstacles.
		#nav_agent.target_position = global_position + run_direction * 150
		find_closest_patrol_point()
		retreat_started = true
	
	if nav_agent.is_navigation_finished():
		velocity = Vector2.ZERO
		move_and_slide()
		retreat_started = false
		change_state(State.PATROL)
		return
	
	var next_position = nav_agent.get_next_path_position()
	var direction = global_position.direction_to(next_position)
	velocity = direction * SPEED
	move_and_slide()
	return

func patrol() -> void:
	if patrol_points.is_empty():
		return
	if not patrol_initialized:
		find_closest_patrol_point()
		return
	if nav_agent.is_navigation_finished(): #on demand for loop. Processes next patrol point one by one
		current_patrol_index = (current_patrol_index + 1) % patrol_points.size()
		nav_agent.target_position = patrol_points[current_patrol_index].global_position
		return # Return immediately so as to not process more tha one patrol point
		
	var next_position = nav_agent.get_next_path_position()
	var direction = global_position.direction_to(next_position)
	velocity = direction * SPEED
	move_and_slide()

func search() -> void:
	if search_paused:
		velocity = Vector2.ZERO
		move_and_slide()
		return
	if nav_agent.is_navigation_finished():
		velocity = Vector2.ZERO
		move_and_slide()
		search_paused = true
		search_pause_timer.start(2)
		return
	var next_pos = nav_agent.get_next_path_position()
	var direction = global_position.direction_to(next_pos)
	velocity = direction * SPEED
	move_and_slide()
		


func _physics_process(delta: float) -> void:
	if not player:
		return

	match current_state:
		State.APPROACH:
			approach()
			rotate_towards_player(delta)
		State.ATTACK:
			attack()
			rotate_towards_player(delta)
		State.RETREAT:
			retreat()
			rotate_towards_direction(delta)
		State.PATROL:
			patrol()
			rotate_towards_direction(delta)
		State.SEARCH:
			search()
			rotate_search(delta)

func take_damage(amount: int) -> void:
	health = health - amount
	$HealthBar.value = health
	if health <= 20:
		change_state(State.RETREAT)
	if health <= 0:
		die()

func die() -> void:
	died.emit()
	queue_free()

# Use this for all movement related code related to finding the player
func move_to_player() -> void:
	nav_agent.target_position = player.global_position
	var next_position = nav_agent.get_next_path_position()
	var direction = global_position.direction_to(next_position)
	velocity = direction * SPEED
	move_and_slide()
	
func _on_vision_cone_body_entered(body: Node2D) -> void:
	if body.is_in_group("Player"):
		attack_vision.target_position = attack_vision.to_local(body.global_position)
		attack_vision.force_raycast_update()
		
		if attack_vision.is_colliding():
			var target = attack_vision.get_collider()
			if target == body:
				print("player spotted")
				lost_sight_timer.stop()
				last_seen_position = target.global_position
				change_state(State.APPROACH)		
			else:
				print("wall")
				
func _on_vision_cone_body_exited(body: Node2D) -> void:
	if body.is_in_group("Player"):
		lost_sight_timer.start(3)



func rotate_towards_player(delta: float) -> void:
	var target_angle = global_position.angle_to_point(player.global_position)
	attack_pivot.rotation = lerp_angle(
		attack_pivot.rotation,
		target_angle,
		5.0 * delta
	)

func rotate_towards_direction(delta: float) -> void:
	var target_angle = velocity.angle()
	attack_pivot.rotation = lerp_angle(
		attack_pivot.rotation,
		target_angle,
		5.0 * delta
	)

func rotate_search(delta: float) -> void:
	search_rotation_timer -= delta
	if search_rotation_timer <= 0:
		search_angle = randf_range(-PI, PI)
		search_rotation_timer = 1.5
	attack_pivot.rotation = lerp_angle(
	attack_pivot.rotation,
	search_angle,
	5.0 * delta
)	

# Mostly for timer management
func change_state(new_state: State) -> void:
	current_state = new_state
	
	match current_state:
		State.SEARCH:
			print("entered search")
			search_center = global_position
			search_paused = true
			search_pause_timer.start(2)
			search_timer.start(5)
		State.APPROACH:
			search_timer.stop()
		State.PATROL:
			search_timer.stop()
			find_closest_patrol_point()

# Finds the closest patrol point, then starts in an loop. So if the closest is Point 3, then the patrol will be 3 -> 1 -> 2 -> 3 -> 1 ->2 ...
func find_closest_patrol_point() -> void:
	var closest_distance = INF
	
	for i in range(patrol_points.size()):
		var distance = global_position.distance_to(patrol_points[i].global_position)
		if distance < closest_distance:
			closest_distance = distance
			current_patrol_index = i
			
	nav_agent.target_position = patrol_points[current_patrol_index].global_position
	patrol_initialized = true

func _on_search_timer_timeout() -> void:
	change_state(State.PATROL)

func _on_lost_sight_timer_timeout() -> void:
	change_state(State.SEARCH)

func _on_search_pause_timer_timeout() -> void:
	var random_offset = Vector2(randf_range(-search_radius, search_radius), randf_range(-search_radius, search_radius))
	nav_agent.target_position = search_center + random_offset
	search_paused = false
