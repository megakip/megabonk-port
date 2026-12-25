extends Node3D
## PlayerShieldEffects (C/_global/PlayerShieldEffects.c) [B] op Player/ShieldEffects:
##  - shieldBroken begint op true (ctor);
##  - PlayerHealth.A_Heal (OnHeal): is het schild "gebroken" en nu > 0, dan shieldChargeFx (MagicEnchantBlue met Sparks)
##    Play en shieldChargeSfx (ShieldRegen 0,35, 3D, min 20) Play, en niet meer gebroken;
##  - PlayerHealth.A_TakeDamage (OnDamage) met schildschade en schild <= 0: shieldBreakFx (ShieldBreakFx met Lightning)
##    Play en shieldBreakSfx (ShieldBreak 0,4) Play, en weer gebroken.
## Gemeten: Cl4nk en TonyMcZoom (met schild) laten op stagetijd 2,0 s één ShieldRegen 0,35 horen (het schild laadt dan
## voor het eerst op) [M] geluid_wapen; de namaak had geen schild-effecten. ShieldEffects staat op (0, 0, 0) van de
## speler, MagicEnchantBlue schaal 1,5, ShieldBreakFx 2 [B] data/_hierarchy/level2/Player.

const PREFAB_AUDIO := preload("res://scripts/audio/prefab_audio.gd")
const PREFAB := "GameObject:Player@level2#3543"
const FX := "res://assets/mb/fx/level2/Player.json|"          # UnityFx zoekt op naam (_find_node)

var _health: Node = null
var _broken := true


func _ready() -> void:
	var p := get_parent()
	_health = p.get("health") if p else null
	if _health and _health.has_signal("took_damage"):
		_health.took_damage.connect(_on_took_damage)
	if _health and _health.has_signal("shield_healed"):
		_health.shield_healed.connect(_on_heal)
	Events.player_healed.connect(_on_player_healed)


func _exit_tree() -> void:
	if Events.player_healed.is_connected(_on_player_healed):
		Events.player_healed.disconnect(_on_player_healed)


func _on_player_healed(_amount: float) -> void:
	_on_heal()


## OnHeal (A_Heal: de schild-lading in Tick en elke gewone heal): in de tik zelf, niet het beeld erna. Eerder keek de
## namaak in _process: ShieldRegen 2 beelden na het origineel (2,033 tegen 2,000 s) [M] geluid_wapen Cl4nk
func _on_heal() -> void:
	if _broken and is_instance_valid(_health) and float(_health.get("shield")) > 0.0:
		_broken = false
		_play("MagicEnchantBlue")


func _on_took_damage(_dc: Dictionary, shield_hit: bool) -> void:
	if shield_hit and is_instance_valid(_health) and float(_health.get("shield")) <= 0.0:
		_broken = true
		_play("ShieldBreakFx")


func _play(child: String) -> void:
	if UnityFx.has_fx(FX + child):
		UnityFx.spawn(FX + child, global_transform, self, {"force_play": true})
	PREFAB_AUDIO.play_source(PREFAB, self, "ShieldEffects/" + child)
