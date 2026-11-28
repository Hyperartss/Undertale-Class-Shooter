extends RefCounted

## What a remote human is doing, as last reported by their machine. It has the
## same fields as InputManager, so player.gd reads either one the same way
## (see player._in()). The host fills it from the client's input packets.
##
## Presses ("just pressed") arrive as counters rather than flags: the client
## bumps a counter on every press and the host fires the press when the counter
## moves. Input packets are unreliable, so a lost packet only delays a press to
## the next packet instead of dropping it.

const HELD_JUMP := 1
const HELD_DODGE := 2
const HELD_PRIMARY := 4
const HELD_SECONDARY := 8
const HELD_SPECIAL := 16

## Order of the press counters in an input packet.
const PRESSES: Array[StringName] = [&"jump", &"primary", &"secondary", &"special", &"grab", &"taunt"]

var move_vector: Vector2 = Vector2.ZERO
var jump_pressed: bool = false
var jump_just_pressed: bool = false
var taunt_just_pressed: bool = false
var dodge_pressed: bool = false
var primary_pressed: bool = false
var primary_just_pressed: bool = false
var primary_just_released: bool = false
var secondary_pressed: bool = false
var secondary_just_pressed: bool = false
var special_pressed: bool = false
var special_just_pressed: bool = false
var grab_just_pressed: bool = false
# Never sent: the client handles its own camera, pause and respawn keys.
var toggle_camera_just_pressed: bool = false
var pause_just_pressed: bool = false
var respawn_just_pressed: bool = false
var invert_y: bool = false

## Where the client is looking and aiming, worked out from its own camera.
var yaw: float = 0.0
var pitch: float = 0.0
var wish_dir: Vector3 = Vector3.ZERO
var aim_point: Vector3 = Vector3.ZERO
var aim_dir: Vector3 = Vector3.FORWARD
var aim_target_nid: int = 0
var has_aim: bool = false

var last_seq: int = -1
var _counters: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _pending: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])

## Reads one input packet (see Net._send_input for the layout). Older packets
## than the newest one seen are ignored.
func apply_packet(pkt: Array) -> void:
	if pkt.size() < 9:
		return
	var seq := int(pkt[0])
	if seq <= last_seq:
		return
	last_seq = seq
	wish_dir = pkt[1]
	yaw = float(pkt[2])
	pitch = float(pkt[3])
	aim_point = pkt[4]
	aim_dir = pkt[5]
	aim_target_nid = int(pkt[6])
	has_aim = true
	var held := int(pkt[7])
	var was_primary := primary_pressed
	jump_pressed = held & HELD_JUMP != 0
	dodge_pressed = held & HELD_DODGE != 0
	primary_pressed = held & HELD_PRIMARY != 0
	secondary_pressed = held & HELD_SECONDARY != 0
	special_pressed = held & HELD_SPECIAL != 0
	if was_primary and not primary_pressed:
		primary_just_released = true
	var counters: PackedInt32Array = pkt[8]
	for i in mini(counters.size(), _counters.size()):
		var diff := counters[i] - _counters[i]
		if diff > 0:
			_pending[i] += diff
		_counters[i] = counters[i]

## Turns pending presses into this tick's "just pressed" flags. Called once
## per physics tick by the remote player, before it reads anything.
func begin_tick() -> void:
	jump_just_pressed = _take(0)
	primary_just_pressed = _take(1)
	secondary_just_pressed = _take(2)
	special_just_pressed = _take(3)
	grab_just_pressed = _take(4)
	taunt_just_pressed = _take(5)

## Clears the one-tick flags after the remote player has used them.
func end_tick() -> void:
	jump_just_pressed = false
	primary_just_pressed = false
	primary_just_released = false
	secondary_just_pressed = false
	special_just_pressed = false
	grab_just_pressed = false
	taunt_just_pressed = false

func _take(i: int) -> bool:
	if _pending[i] > 0:
		_pending[i] -= 1
		return true
	return false

## Look comes in as absolute yaw/pitch, so there is never a delta to drain.
func consume_look() -> Vector2:
	return Vector2.ZERO

## The client already turned its stick into a world direction.
func get_move_direction(_camera_basis: Basis) -> Vector3:
	return wish_dir
