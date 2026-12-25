class_name WeaponRegistry
## Welke wapens gebouwd zijn en welke klasse hun projectiel/aanval heeft (prefab -> component in data/_components).
## Alleen gebouwde wapens komen in de level-up-keuzes.
## EWeapon -> [script, klasse, component-klasse van het projectiel-prefab (voor projectileRadius e.d.)]
## Aura-wapens: [script, klasse, ""] (runtime zonder WeaponAttack).

const BASIC := "res://scripts/combat/projectiles/basic.gd"
const MELEE := "res://scripts/combat/projectiles/melee.gd"
const SPECIAL := "res://scripts/combat/projectiles/special.gd"
const AURAS := "res://scripts/combat/auras.gd"

const WEAPONS := {
	"FireStaff": [BASIC, "Exploding", "ProjectileExploding"],
	"Bone": [BASIC, "Bone", "ProjectileBasic"],
	"Revolver": [BASIC, "Revolver", "ProjectileBasic"],
	"Dice": [BASIC, "Dice", "ProjectileDice"],
	"Sword": [MELEE, "Melee", "ProjectileMelee"],
	"Katana": [MELEE, "Katana", "ProjectileKatana"],
	"Scythe": [MELEE, "Scythe", "ProjectileScythe"],
	"Dexecutioner": [MELEE, "Dexecutioner", "ProjectileDexecutioner"],
	"HeroSword": [MELEE, "HeroSword", "ProjectileHeroSword"],
	"CorruptSword": [MELEE, "CringeSword", "ProjectileCringeSword"],
	"Shotgun": [MELEE, "Shotgun", "ProjectileShotgun"],
	"Sniper": [MELEE, "Sniper", "ProjectileSniper"],
	"Bow": [SPECIAL, "Arrow", "ProjectileArrow"],
	"Axe": [SPECIAL, "Axe", "ProjectileAxe"],
	"Bananarang": [SPECIAL, "Banana", "ProjectileBanana"],
	"LightningStaff": [SPECIAL, "LightningBolt", "ProjectileLightningBolt"],
	"BluetoothDagger": [SPECIAL, "Bluetooth", "ProjectileBluetooth"],
	"Rockets": [SPECIAL, "Rocket", "ProjectileRocket"],
	"Tornado": [SPECIAL, "Whirlwind", "ProjectileWhirlwind"],
	"BlackHole": [SPECIAL, "BlackHole", "ProjectileBlackHole"],
	"Mine": [SPECIAL, "Mines", "ProjectileMines"],
	"PoisonFlask": [SPECIAL, "PoisonFlask", "ProjectilePoisonFlask"],
	"BloodMagic": [SPECIAL, "BloodMagic", "ProjectileBloodMagic"],
	"Flamewalker": [SPECIAL, "Firefield", "ProjectileFirefield"],
	"Aura": [AURAS, "Aura", ""],
	"Frostwalker": [AURAS, "IceAura", ""],
	"Aegis": [AURAS, "Aegis", ""],
	"Chunkers": [AURAS, "Chunkers", ""],
	"DragonsBreath": [AURAS, "DragonsBreath", ""],
	"SpaceNoodle": [AURAS, "LaserBeam", ""],
}


static func is_implemented(weapon_name: String) -> bool:
	return WEAPONS.has(weapon_name)


static func implemented() -> PackedStringArray:
	return PackedStringArray(WEAPONS.keys())


## De node voor een wapen in de stage.
static func create_runtime(w: WeaponBase) -> Node3D:
	var e: Array = WEAPONS.get(w.id, [])
	var rt: WeaponRuntime = null
	if e.is_empty():
		push_warning("WeaponRegistry: %s is niet gebouwd; het vuurt als Basic" % w.id)
		e = [BASIC, "Basic", "ProjectileBasic"]
	var script: GDScript = load(e[0])
	if e[2] == "":
		var cls = script.get_script_constant_map().get(e[1])
		rt = cls.new()
		rt.weapon = w
	else:
		rt = WeaponRuntime.new()
		rt.setup(w, script, e[1], e[2])
	return rt
