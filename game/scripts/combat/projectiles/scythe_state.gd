extends RefCounted
## De statische velden van ProjectileScythe (nextHitIsBig, nextBigHitReadyTime) [B]: na een gedode elite is de volgende
## slag groot, met 2 s wachttijd. Ze staan niet in melee.gd: een static var in een binnenklasse laat bij het afsluiten
## ~1000 objecten lekken zodra het script geladen is [M] (zonder die static var's 0).

static var next_is_big := false
static var big_ready_at := 0.0
