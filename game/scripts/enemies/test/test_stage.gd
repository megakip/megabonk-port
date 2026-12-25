extends Node3D
## Plaatsvervanger van scripts/stage/stage.gd voor de vijand-test: Run.stage met map, player, enemies.

var map: Node = null
var player: Node = null
var enemies: Node = null
var pickups: Node = null
var ui: Node = null
var stage_data := {}
var build_info := {}
var boss_curses := 0
