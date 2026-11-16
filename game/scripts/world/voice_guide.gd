class_name VoiceGuide
extends Node
## Speaks navigation prompts with the operating system's text-to-speech (offline on macOS
## and Android). Mark's recorded clips can replace this later: keep the phrases fixed.

@export var enabled: bool = true
@export var rate: float = 1.05

var _voice: String = ""
var _queue: Array[String] = []


func _ready() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		enabled = false
		push_warning("VoiceGuide: no text-to-speech on this platform")
		return
	var voices := DisplayServer.tts_get_voices_for_language("en")
	if voices.is_empty():
		enabled = false
		push_warning("VoiceGuide: no English voice installed")
		return
	_voice = voices[0]


## True once anything was said this run. The pause menu asks the speech service whether it
## is speaking only then: on the headset that query alone blocks a frame for 200 ms.
static var has_spoken := false


func say(text: String, interrupt: bool = false) -> void:
	if not enabled or text == "":
		return
	has_spoken = true
	DisplayServer.tts_speak(text, _voice, 50, 1.0, rate, 0, interrupt)
