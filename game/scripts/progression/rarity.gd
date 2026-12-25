class_name Rarity
## Zeldzaamheid en Luck (Rarity.c, doc 1 §4.5 en doc 3 §4.3).
##   gewicht(i) × 1,5^(−(n−1−i) × 1,5 × ln(1 + Luck)), daarna normaliseren; i = 0 is de laagste rang.
## [B] Rarity.c (CalculateRarityWeights, GetEncounterOfferRarity, GetItemRarity, GetShadyGuyRarity, GetMultiplier).

const UPGRADE_RARITIES := ["Common", "Uncommon", "Rare", "Epic", "Legendary"]
const UPGRADE_WEIGHTS := [1.5, 0.3, 0.15, 0.04, 0.0085]     # [B] il2cpp.cs gegevensblok (doc 1 §4.5)
const ITEM_RARITIES := ["Common", "Rare", "Epic", "Legendary"]
const ITEM_WEIGHTS := [70.0, 15.0, 6.0, 1.5]                 # [B] GetItemRarity (doc 3 §4.3)
const SHADY_WEIGHTS := [1.0, 0.5, 0.25, 0.125]               # [B] GetShadyGuyRarity
const MULTIPLIER := {"New": 1.0, "Common": 1.0, "Uncommon": 1.2, "Rare": 1.4, "Epic": 1.6, "Legendary": 2.0}
const ITEM_RARITY_ORDER := {"Common": 0, "Rare": 1, "Epic": 2, "Legendary": 3, "Corrupted": 4, "Quest": 5}


## Rarity.GetMultiplier [B]: andere waarden geven 1,0.
static func multiplier(rarity: String) -> float:
	return MULTIPLIER.get(rarity, 1.0)


## CalculateRarityWeights: genormaliseerde kansen.
static func weights(base: Array, luck: float) -> PackedFloat64Array:
	var n := base.size()
	var f := log(1.0 + maxf(luck, -0.99))      # [O] keuze: Luck <= -1 kan niet (ln); begrensd op -0,99
	var out := PackedFloat64Array()
	out.resize(n)
	var total := 0.0
	for i in n:
		var w: float = float(base[i]) * pow(1.5, -float(n - 1 - i) * 1.5 * f)
		out[i] = w
		total += w
	for i in n:
		out[i] = out[i] / total if total > 0.0 else 0.0
	return out


static func _pick(p: PackedFloat64Array, rng: RandomNumberGenerator) -> int:
	var r := rng.randf() if rng else randf()
	var acc := 0.0
	for i in p.size():
		acc += p[i]
		if r < acc:
			return i
	return p.size() - 1


## GetEncounterOfferRarity(Luck) = GetUpgradeOfferRarity: Common..Legendary.
static func roll_upgrade(luck: float, rng: RandomNumberGenerator = null) -> String:
	return UPGRADE_RARITIES[_pick(weights(UPGRADE_WEIGHTS, luck), rng)]


## GetItemRarity(Luck): alleen rangen met minstens één beschikbaar item doen mee.
static func roll_item(luck: float, available: Array = ITEM_RARITIES, rng: RandomNumberGenerator = null) -> String:
	var ranks: Array = []
	var base: Array = []
	for i in ITEM_RARITIES.size():
		if ITEM_RARITIES[i] in available:
			ranks.append(ITEM_RARITIES[i])
			base.append(ITEM_WEIGHTS[i])
	if ranks.is_empty():
		return ""
	return ranks[_pick(weights(base, luck), rng)]


## GetShadyGuyRarity: altijd met Luck 0 gerold (doc 3 §4.3).
static func roll_shady(rng: RandomNumberGenerator = null) -> String:
	return ITEM_RARITIES[_pick(weights(SHADY_WEIGHTS, 0.0), rng)]


## StatUtility.GetRarityValue: Math.Round(factor × waarde, decimalen, ToEven).
static func value(modification: float, rarity: String, decimals: int = 2) -> float:
	return round_to(XpUtility.f32(XpUtility.f32(multiplier(rarity)) * XpUtility.f32(modification)), decimals)


static func round_to(x: float, decimals: int) -> float:
	var p := pow(10.0, decimals)
	return XpUtility.round_half_even(x * p) / p


## Hyp(x; max; schaal) = x / (x + schaal) × max (StatScaling.HyperbolicScaling) [B].
static func hyp(x: float, max_value: float, scale: float) -> float:
	if x + scale == 0.0:
		return 0.0
	return x / (x + scale) * max_value
