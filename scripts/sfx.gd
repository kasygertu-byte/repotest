class_name Sfx
extends Node
## Every sound is synthesised at start-up, so the project ships no audio files.

const RATE := 22050
var streams := {}
var _voices: Array[AudioStreamPlayer3D] = []
var _flat: Array[AudioStreamPlayer] = []
var _next := 0
var _next_flat := 0
var _ambient: AudioStreamPlayer


func _ready() -> void:
	# name: [seconds, start Hz, end Hz, noise mix, decay]
	var specs := {
		"step": [0.12, 95, 60, 0.6, 26.0],
		"splash": [0.28, 240, 90, 0.92, 12.0],
		"thud": [0.25, 120, 45, 0.35, 15.0],
		"crash": [0.7, 1700, 500, 0.65, 7.0],
		"grab": [0.14, 300, 520, 0.05, 14.0],
		"throw": [0.22, 500, 140, 0.4, 12.0],
		"cash": [0.7, 880, 1320, 0.0, 6.0],
		"alert": [0.9, 190, 640, 0.35, 2.6],
		"growl": [1.0, 62, 40, 0.3, 2.5],
		"hit": [0.35, 210, 50, 0.55, 9.0],
		"flare": [0.9, 900, 200, 0.75, 4.0],
		"lever": [0.3, 240, 160, 0.3, 11.0],
		"click": [0.06, 700, 600, 0.1, 45.0],
		"swing": [0.2, 420, 160, 0.75, 14.0],
		"shot": [0.4, 320, 50, 0.8, 11.0],
		"boom": [1.3, 90, 28, 0.7, 3.5],
		"winch": [2.0, 70, 130, 0.3, 1.0],
	}
	for n: String in specs:
		streams[n] = _synth(specs[n])
	for i in 14:
		var p := AudioStreamPlayer3D.new()
		p.max_distance = 28.0
		p.unit_size = 5.0
		add_child(p)
		_voices.append(p)
	for i in 5:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_flat.append(p)
	_ambient = AudioStreamPlayer.new()
	_ambient.stream = _drone()
	_ambient.volume_db = -17.0
	add_child(_ambient)


func start_ambient() -> void:
	if not _ambient.playing:
		_ambient.play()


func at(sound: String, pos: Vector3, volume := 0.0) -> void:
	var p := _voices[_next]
	_next = (_next + 1) % _voices.size()
	p.stream = streams[sound]
	p.global_position = pos
	p.volume_db = volume
	p.pitch_scale = randf_range(0.9, 1.1)
	p.play()


func ui(sound: String, volume := -6.0) -> void:
	var p := _flat[_next_flat]
	_next_flat = (_next_flat + 1) % _flat.size()
	p.stream = streams[sound]
	p.volume_db = volume
	p.play()


func _wav(data: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(data.size() * 2)
	for i in data.size():
		bytes.encode_s16(i * 2, int(clampf(data[i], -1.0, 1.0) * 32000.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_end = data.size()
	return w


func _synth(s: Array) -> AudioStreamWAV:
	var n := int(float(s[0]) * RATE)
	var out := PackedFloat32Array()
	out.resize(n)
	var phase := 0.0
	var low := 0.0
	for i in n:
		var t := float(i) / n
		phase += TAU * lerpf(s[1], s[2], t) / RATE
		low = lerpf(low, randf_range(-1.0, 1.0), 0.35)
		var tone := sin(phase) * 0.7 + sin(phase * 2.01) * 0.25
		var env := exp(-float(s[4]) * float(i) / RATE) * minf(1.0, i / 60.0) * minf(1.0, (n - i) / 400.0)
		out[i] = lerpf(tone, low * 1.6, s[3]) * env * 0.8
	return _wav(out)


func _drone() -> AudioStreamWAV:
	# Whole numbers of cycles in 4 s, so the loop point is silent.
	var n := RATE * 4
	var out := PackedFloat32Array()
	out.resize(n)
	for i in n:
		var t := TAU * i / n
		out[i] = 0.3 * sin(t * 220) * (0.7 + 0.3 * sin(t)) + 0.22 * sin(t * 328) * (0.5 + 0.5 * sin(t * 2)) \
			+ 0.08 * sin(t * 1040 + 3.0 * sin(t * 3)) * (0.5 + 0.5 * sin(t + 2.0))
	return _wav(out, true)
