class_name MoneyUtility
## Prijzen en geldformules (MoneyUtility.c, InteractableChest.c, LevelupScreen.c; doc 3 §4.4, §5.1-5.4).

const CHEST_BASE := 30.0          # [B] MoneyUtility cctor
const CHEST_GROWTH := 1.22        # [B]
const MAX_GOLD := 2147483648.0    # [B] PlayerInventory.ChangeGold
const MAX_GOLD_PER_FRAME := 10000.0
const MAX_SILVER := 2147483647
const SILVER_INTERVAL := 60.0     # [B] MoneyUtility cctor: 60 s / SilverIncreaseMultiplier
const COIN_VALUES := [20, 5, 1]   # [B] _PrivateImplementationDetails_ (Exchange)


## GetChestPrice(n) zonder ChestPriceMultiplier, in float32 (doc 3 §5.2) [B].
##   30 × 1,22^n + 35n + (n>10)(n−10)×300 + (n>20)(n−20)×550 + (n>30)(n−30)×1200 + (n>40)(n−30)×2400 + (n>50)(n−30)×4500
static func chest_price_raw(n: int) -> float:
	var extra := 35.0 * n
	if n > 10:
		extra += (n - 10) * 300.0
	if n > 20:
		extra += (n - 20) * 550.0
	if n > 30:
		extra += (n - 30) * 1200.0
	if n > 40:
		extra += (n - 30) * 2400.0      # [B] n−30, niet n−40 (zo staat het in de code)
	if n > 50:
		extra += (n - 30) * 4500.0
	return XpUtility.f32(XpUtility.f32(CHEST_BASE * XpUtility.f32(pow(XpUtility.f32(CHEST_GROWTH), n))) + XpUtility.f32(extra))


## round(ChestPriceMultiplier × (30 × 1,22^n + extra)), half naar even [B].
static func chest_price(n: int, price_multiplier: float = 1.0) -> int:
	return int(XpUtility.round_half_even(XpUtility.f32(price_multiplier * chest_price_raw(n))))


## Huidige kistprijs voor de speler (betaalde kisten deze run).
static func current_chest_price() -> int:
	var n: int = Run.inventory.chests_purchased if Run.inventory else 0
	return chest_price(n, PlayerStats.get_stat("ChestPriceMultiplier"))


## Prijs van refresh/skip/banish: n = 0 gratis, anders round(5 × 2^(n−1) + 15 × (n−1)) [B] LevelupScreen.GetShopToolPrice.
static func shop_tool_price(times_used: int) -> int:
	if times_used <= 0:
		return 0
	return int(XpUtility.round_half_even(5.0 * pow(2.0, times_used - 1) + 15.0 * (times_used - 1)))


## GetPotMoney: round(clamp(kistprijs × 0,3; 0; 1000) × (groot ? 2 : 1) × (1 + 0,18 × Pumpkin)) [B] doc 3 §5.3.
static func pot_money(big: bool, pumpkins: int) -> int:
	var price := float(current_chest_price())
	return int(XpUtility.round_half_even(clampf(price * 0.3, 0.0, 1000.0) * (2.0 if big else 1.0) * (1.0 + 0.18 * pumpkins)))


## Greed shrine: max(25; (int)(10 % kistprijs)) [B] InteractableShrineGreed.
static func greed_gold() -> int:
	return maxi(25, int(current_chest_price() * 0.1))


## Microwave: round(0,34 × kistprijs) [B] InteractableMicrowave.GetPrice.
static func microwave_price() -> int:
	return int(XpUtility.round_half_even(0.34 * current_chest_price()))


## Shady Guy: P = round(round(30 × 1,22^(0,65 n) × (stage + 1) × ChestPriceMultiplier) × f), prijs = round(P × u) [B] doc 3 §5.4.
static func shady_guy_price(rarity: String, u: float) -> int:
	var n: int = Run.inventory.chests_purchased if Run.inventory else 0
	var f: float = {"Common": 1.0, "Rare": 2.0, "Epic": 4.0, "Legendary": 8.0}.get(rarity, 1.0)
	var base := XpUtility.round_half_even(30.0 * pow(1.22, 0.65 * n) * (maxi(Run.stage_index, 0) + 1) * PlayerStats.get_stat("ChestPriceMultiplier"))
	var p := XpUtility.round_half_even(base * f)
	return int(XpUtility.round_half_even(p * u))


## Exchange: een bedrag in munten van 20, 5 en 1 [B].
static func exchange(amount: int) -> Array:
	var out: Array = []
	var left := amount
	for v in COIN_VALUES:
		while left >= v:
			out.append(v)
			left -= v
	return out
