extends RefCounted
## Leaderboards.UploadScore zonder Steam. Het origineel (C/Assets/Scripts/Steam/Leaderboards.c, SteamLeaderboardsManagerNew.c,
## DeathScreen.OnLeaderboardScoreUploaded) [B]:
##  - bij de dood (MyPlayer.OnPlayerDied) en bij de eindoverwinning (InteractablePortalFinal) gaan de kills van de run naar
##    de ranglijsten v2_kills_weekly (en _friends) en v2_kills_friends; niet bij een challenge-run of als de instelling
##    upload_score_to_leaderboard uit staat;
##  - Steam bewaart per speler de beste score (KeepBest); alleen als die verandert (eerste score, of meer kills) meldt
##    hij "score changed" met de wereldrang, en dan zet DeathScreen hasNewRecord (alleen voor de weekly-lijsten);
##  - NewRecordUI toont "#{rang} Worldwide" en "Top {rang / aantal x 100}% of players".
## Hier: één lokale weeklijst met alleen deze speler [A]. Een nieuw record = de eerste run van de week, of meer kills dan
## het beste van deze week; rang 1 van 1. Wanneer Steam de weeklijst leegmaakt is niet bekend [O]: hier per week vanaf
## maandag 0:00 UTC. Bestand: <save>/leaderboard_local.json; tests en de meter schrijven niet (Progress.volatile).

const FILE := "leaderboard_local.json"


## Week-nummer sinds 1970 met maandag als eerste dag (1-1-1970 was een donderdag).
static func week_id(unix: float = -1.0) -> int:
	if unix < 0.0:
		unix = Time.get_unix_time_from_system()
	return int(floor((floor(unix / 86400.0) + 3.0) / 7.0))


## UploadScore(kills) + het antwoord van Steam: {} als er niets geüpload wordt, anders {"new_record": bool, "rank": int,
## "total": int}.
static func upload(kills: int) -> Dictionary:
	if Run.challenge != "" or int(Settings.get_value("upload_score_to_leaderboard")) == 0:
		return {}
	var path := str(Progress.save_dir).path_join(FILE)
	var d := {}
	if FileAccess.file_exists(path):
		var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if v is Dictionary:
			d = v
	var week := week_id()
	if int(d.get("week", -1)) != week:
		d = {"week": week}
	var changed := not d.has("best") or kills > int(d.get("best", 0))
	if not changed:
		return {"new_record": false, "rank": 1, "total": 1}
	d["best"] = kills
	if not Progress.volatile:
		DirAccess.make_dir_recursive_absolute(str(Progress.save_dir))
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(d))
			f.close()
	return {"new_record": true, "rank": 1, "total": 1}
