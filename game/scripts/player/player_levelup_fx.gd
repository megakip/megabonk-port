extends Node3D
## MyPlayer.OnLevelUp (C/Assets/Scripts/Actors/Player/MyPlayer.c) [B]: hangt aan LevelupScreen.A_LevelUpClose, dus het
## speelt als het level-up-venster dichtgaat (na een keuze), één keer per MyTime-tik (lastCalledTime).
## levelupParticles = Player/LevelupEffect ("LEVEL UP"-tekst, stralen, vonken; localPosition (0; -1,56; 0), schaal 2)
## SetActive(true) + Play() met kinderen, levelupSfx (LevelupAfter, volume 0,6) opnieuw, en na 2 s
## StopLevelupParticles: Stop en weer uit [B] data/_components/MyPlayer, _hierarchy/level2/Player.
## Het effect zelf komt uit de effect-export (UnityFx). [M] megakips video's (17-10): "LEVEL UP" boven de speler zodra het
## venster dicht is.

const SFX := preload("res://scripts/audio/sfx.gd")
const FX := "res://assets/mb/fx/level2/Player.json|LevelupEffect"
const SFX_NAME := "LevelupAfter"      # AudioClip LevelupAfter@sharedassets2.assets#364 (niet in asset_index: op naam)
const SFX_VOLUME := 0.6
const STOP_AFTER := 2.0

var _fx: Node3D = null
var _last := -1.0
var _t := 0.0
var _stop_at := INF


func _ready() -> void:
	position = Vector3(0.0, -1.56, 0.0)
	# Unity-deeltjes lopen door terwijl MyTime nog op pauze staat (het venster sluit nog): timeScale blijft 1 [B]
	# MyTime.Pause. Anders begint de tekst te laat en krimpt hij later dan in het origineel [M] beeld_levelup lvl_na_30.
	process_mode = Node.PROCESS_MODE_ALWAYS
	Events.encounter_closed.connect(_on_closed)


func _on_closed(kind: String) -> void:
	if kind != "Levelup" or MyTime.time <= _last:
		return
	_last = MyTime.time
	if is_instance_valid(_fx) and _fx.has_method("release"):
		_fx.release()
	_fx = UnityFx.attach(FX, self, {"force_play": true})
	# de AudioSource hangt aan de speler en is half 3D (spatialBlend 0,5, MinDistance 1) [B]: Unity mengt 2D en 3D, met
	# de 3D-helft afgezwakt met 1 / afstand tot de camera (log-rolloff, [A]). [M] log_audio: het origineel 0,6 op 12,8 m
	# van de PlayerCamera-listener -> 0,323; de namaak 0,324
	var cam := get_viewport().get_camera_3d()
	var d := cam.global_position.distance_to((get_parent() as Node3D).global_position) if cam and get_parent() is Node3D else 12.0
	SFX.play_lin(SFX_NAME, SFX_VOLUME * (0.5 + 0.5 / maxf(d, 1.0)))
	_stop_at = _t + STOP_AFTER


func _process(delta: float) -> void:
	_t += delta
	if _t >= _stop_at:
		_stop_at = INF
		if is_instance_valid(_fx) and _fx.has_method("release"):
			_fx.release()
		_fx = null
