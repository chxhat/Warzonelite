# Telemetry singleton (autoload).
#
# Queues game events and flushes them every 2s as a JSON batch to the
# telemetry gateway (FastAPI -> Kafka). Events match the pipeline schema:
#   { event_id, event_type, player_id, session_id, region, ts, ...extras }
#
# Fire-and-forget: if the gateway is down, the game keeps running and
# events are dropped after one retry cycle. Never block gameplay on I/O.
extends Node

var gateway_url: String = "http://localhost:8000/events"
var player_id: String = "p%05d" % (randi() % 100000)
var session_id: String = ""
var region: String = "na-east"

var _queue: Array = []
var _http: HTTPRequest
var _busy: bool = false

func _ready() -> void:
	_http = HTTPRequest.new()
	_http.timeout = 3.0
	add_child(_http)
	_http.request_completed.connect(_on_request_completed)

	var timer := Timer.new()
	timer.wait_time = 2.0
	timer.autostart = true
	timer.timeout.connect(_flush)
	add_child(timer)

func start_session() -> void:
	session_id = uuid()
	emit_event("player_join", {"platform": OS.get_name().to_lower()})

func emit_event(event_type: String, extra: Dictionary = {}, pid: String = "") -> void:
	var ev := {
		"event_id": uuid(),
		"event_type": event_type,
		"player_id": pid if pid != "" else player_id,
		"session_id": session_id,
		"region": region,
		"ts": Time.get_datetime_string_from_system(true) + "Z",
	}
	ev.merge(extra)
	_queue.append(ev)

func _flush() -> void:
	if _busy or _queue.is_empty():
		return
	_busy = true
	var batch: Array = _queue.duplicate()
	_queue.clear()
	var body := JSON.stringify(batch)
	var err := _http.request(
		gateway_url,
		["Content-Type: application/json"],
		HTTPClient.METHOD_POST,
		body
	)
	if err != OK:
		_busy = false  # drop batch; never block the game

func _on_request_completed(_result: int, _code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	_busy = false

func uuid() -> String:
	var b := PackedByteArray()
	for i in range(16):
		b.append(randi() % 256)
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	var hexs := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [
		hexs.substr(0, 8), hexs.substr(8, 4), hexs.substr(12, 4),
		hexs.substr(16, 4), hexs.substr(20, 12)
	]
