extends Node
## Sound effects, made in code when the game starts, so there are no sound files to manage.
## Use:  sfx.play("pad")   Names: pad, bag, whoosh, wrong, hurt, good, bell.

const RATE := 22050

var sounds := {}
var players: Array[AudioStreamPlayer] = []
var next_player := 0


func _ready() -> void:
	sounds = {
		"pad": _stream(_impact(0.16, 260.0, 70.0, 0.55, 0.8)),
		"bag": _stream(_impact(0.24, 130.0, 48.0, 0.18, 0.5)),
		"hurt": _stream(_impact(0.32, 90.0, 40.0, 0.1, 0.9)),
		"whoosh": _stream(_whoosh(0.38)),
		"wrong": _stream(_tones([150.0, 112.0], 0.13, true)),
		"good": _stream(_tones([660.0, 880.0], 0.1, false)),
		"bell": _stream(_bell(1.1)),
	}
	# Several players, so sounds can overlap (a fast combination is several pops close together).
	for i in 8:
		var player := AudioStreamPlayer.new()
		add_child(player)
		players.append(player)


func play(sound: String, volume_db := 0.0, pitch := 1.0) -> void:
	var player := players[next_player]
	next_player = (next_player + 1) % players.size()
	player.stream = sounds[sound]
	player.volume_db = volume_db
	player.pitch_scale = pitch
	player.play()


func _stream(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = bytes
	return stream


## A hit: a short burst of noise (the smack) over a falling low tone (the thump).
## brightness 0 to 1 is how sharp the smack is: high for a pad, low for a heavy bag.
func _impact(seconds: float, start_hz: float, end_hz: float, brightness: float, smack: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := int(seconds * RATE)
	out.resize(n)
	var phase := 0.0
	var smooth := 0.0
	for i in n:
		var t := float(i) / RATE
		var hz := end_hz + (start_hz - end_hz) * exp(-t * 24.0)
		phase += TAU * hz / RATE
		smooth += brightness * (randf_range(-1.0, 1.0) - smooth)  # simple low-pass on the noise
		var thump := sin(phase) * exp(-t * 15.0)
		var crack := smooth * exp(-t * 42.0)
		out[i] = 0.75 * thump + smack * crack
	return out


func _whoosh(seconds: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := int(seconds * RATE)
	out.resize(n)
	var smooth := 0.0
	for i in n:
		var k := float(i) / n
		smooth += (0.05 + 0.3 * k) * (randf_range(-1.0, 1.0) - smooth)  # gets brighter as it arrives
		out[i] = smooth * pow(sin(PI * k), 2.0) * 1.4
	return out


func _tones(notes: Array, seconds_each: float, buzzy: bool) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := int(seconds_each * RATE)
	for hz: float in notes:
		for i in n:
			var t := float(i) / RATE
			var wave := sin(TAU * hz * t)
			if buzzy:
				wave = signf(wave) * 0.6 + wave * 0.4
			out.append(wave * 0.32 * minf(t * 200.0, 1.0) * exp(-t * 9.0))
	return out


func _bell(seconds: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	var n := int(seconds * RATE)
	out.resize(n)
	for i in n:
		var t := float(i) / RATE
		var wave := sin(TAU * 620.0 * t) + 0.45 * sin(TAU * 1243.0 * t) + 0.25 * sin(TAU * 1871.0 * t)
		out[i] = wave * 0.22 * minf(t * 400.0, 1.0) * exp(-t * 4.0)
	return out
