extends RefCounted
## Doolhof en hoogtes van een tegelmap, nagebouwd uit:
##   Maze.Generate            (C/Assets/Scripts/MapGeneration/ProceduralTiles/Maze.c)
##   MazeHeightGenerator.GenerateHeightMe (MazeHeightGenerator.c), heightGenerationStrategy "Me"
## Vult een MapGrid: hoogte per cel, hellingrichting, tegelvolgorde, startcel en eerste richting.
## [A] De .NET System.Random-reeks zelf is niet nagebouwd: elke generatie trekt een nieuwe seed, dus alleen
## de verdeling telt (doc 3 §2: geen vaste seed).

const MapGrid := preload("res://scripts/map/map_grid.gd")

# Maze.DirectionsWithVectors (cctor): (-1,0)=TOP 1, (0,1)=RIGHT 2, (1,0)=BOTTOM 4, (0,-1)=LEFT 8
const DIRS: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(0, 1), Vector2i(1, 0), Vector2i(0, -1)]


class MazeNode:
	var pos := Vector2i.ZERO
	var parent: MazeNode = null
	var children: Array = []
	var height := 0
	var y_dir := 0

	func _init(p: Vector2i, par: MazeNode) -> void:
		pos = p
		parent = par


## Alleen voor de meter (scenario "start_cell <ux> <uz>"): het doolhof groeit vanaf de cel met dit Unity-midden (x, z),
## de startcel van een origineel-run (StartPortal pos). INF = willekeurig, zoals het spel.
static var force_start_unity := Vector2(INF, INF)
## Idem: de eerste gang vanaf de startcel (Unity x, z; de spawn-richting van die run). (0, 0) = willekeurig.
static var force_first_dir := Vector2i.ZERO


## Maakt het doolhof en de hoogtes. params = MapParameters-JSON.
static func generate(grid: MapGrid, params: Dictionary, seed_value: int) -> void:
	var size := int(params.get("size", 15))
	var forced := Vector2i(-1, -1)
	if force_start_unity.x != INF:
		forced = Vector2i(roundi((force_start_unity.x - grid.c0) / grid.w), roundi((force_start_unity.y - grid.c0) / grid.w))
		forced = forced.clamp(Vector2i.ZERO, Vector2i(size - 1, size - 1))
	var root := _maze(size, size, seed_value, forced)
	_heights(grid, root, seed_value, params)
	_release(root)


## Ouder <-> kind is een kringverwijzing (RefCounted): na gebruik losknippen, anders blijft de boom in het geheugen.
static func _release(root: MazeNode) -> void:
	var stack: Array[MazeNode] = [root]
	while not stack.is_empty():
		var nd: MazeNode = stack.pop_back()
		for c in nd.children:
			stack.append(c)
		nd.children.clear()
		nd.parent = null


## Maze.Generate: diepte-eerst met een stapel, alleen naar onbezochte buren (in willekeurige volgorde,
## Fisher-Yates met Random.Next), dus een boom zonder lussen. Startcel willekeurig.
static func _maze(width: int, height: int, seed_value: int, forced := Vector2i(-1, -1)) -> MazeNode:
	var rand := RandomNumberGenerator.new()
	rand.seed = seed_value
	var visited := PackedByteArray()
	visited.resize(width * height)
	visited.fill(0)
	var start := Vector2i(rand.randi_range(0, width - 1), rand.randi_range(0, height - 1))
	if forced.x >= 0:
		start = forced
	var root := MazeNode.new(start, null)
	var stack_pos: Array[Vector2i] = [start]
	var stack_node: Array[MazeNode] = [root]
	visited[start.x * width + start.y] = 1
	while not stack_pos.is_empty():
		var cur: Vector2i = stack_pos.back()
		var node: MazeNode = stack_node.back()
		var options: Array[Vector2i] = []
		for d in DIRS:
			var p := cur + d
			if p.x >= 0 and p.x < width and p.y >= 0 and p.y < height and visited[p.x * width + p.y] == 0:
				options.append(p)
		if options.is_empty():
			stack_pos.pop_back()
			stack_node.pop_back()
			continue
		# Maze.Shuffle: for i = n-1 .. 1: wissel i met Next(i+1)
		var i := options.size() - 1
		while i >= 1:
			var k := rand.randi_range(0, i)
			var tmp := options[i]
			options[i] = options[k]
			options[k] = tmp
			i -= 1
		if forced.x >= 0 and node == root and node.children.is_empty() and force_first_dir != Vector2i.ZERO:
			var want := options.find(cur + force_first_dir)
			if want > 0:
				options[want] = options[0]
				options[0] = cur + force_first_dir
		var nxt := options[0]
		visited[cur.x * width + cur.y] |= 1
		visited[nxt.x * width + nxt.y] |= 1
		var child := MazeNode.new(nxt, node)
		node.children.append(child)
		stack_pos.append(nxt)
		stack_node.append(child)
	return root


## MazeHeightGenerator.GenerateHeightMe.
## Volgorde: steeds het eerste kind; de andere kinderen gaan achteraan een wachtrij; bij een doodlopend eind
## gaat het verder met de voorste van de wachtrij, op de hoogte van diens ouder.
## Een tegel kan alleen een helling zijn als hij "recht" is: precies één kind, een ouder, en ouder -> tegel -> kind
## op één lijn. Dan met kans volatility (Random.NextDouble() < volatility) een helling:
##   - ouder was vlak (yDir 0): richting = met kans exp(-|h| * flatMapBias) naar hoogte 0 toe (-Sign(h),
##     Sign(0) = 1), anders 50/50. [B] FUN_1803009b0 = expf (MSVC-CRT, drempel 88.0 in de machinecode) en de
##     vergelijking is "ja f > r" (machinecode op 0x180423b5d). Met flatMapBias 0 (alle vier de bestanden)
##     is de kans 1: een nieuwe helling gaat altijd richting hoogte 0 (op h = 0 omlaag). Dit wijkt af van
##     doc 3 §2 ("50/50"); zie verslag.
##   - ouder was een helling: zelfde richting door.
## Een tegel omhoog staat op de oude hoogte, een tegel omlaag op de nieuwe (lagere) hoogte en kijkt terug.
static func _heights(grid: MapGrid, root: MazeNode, seed_value: int, params: Dictionary) -> void:
	var rand := RandomNumberGenerator.new()
	rand.seed = seed_value
	var volatility := float(params.get("volatility", 0.8))
	var flat_bias := float(params.get("flatMapBias", 0.0))
	var n := grid.n
	var order := PackedInt32Array()
	var flat_order := PackedInt32Array()
	var queue: Array[MazeNode] = []
	var h := 0
	var node: MazeNode = root
	grid.root = root.pos
	grid.first_dir = (root.children[0] as MazeNode).pos - root.pos if not root.children.is_empty() else Vector2i(0, 1)
	grid.min_h = 0
	grid.max_h = 0
	var first := true
	while node != null:
		var next: MazeNode = null
		var jumped := false
		if node.children.is_empty():
			if not queue.is_empty():
				next = queue.pop_front()
				jumped = true
		else:
			next = node.children[0]
			for c in range(1, node.children.size()):
				queue.append(node.children[c])
		var straight: bool = node.children.size() == 1 and node.children[0] == next and node.parent != null
		var ydir := 0
		var tile_h := h
		var dir := Vector2i.ZERO
		if straight:
			var d_child: Vector2i = next.pos - node.pos
			var d_parent: Vector2i = node.pos - node.parent.pos
			if d_child == d_parent:
				dir = d_child
				if rand.randf() < volatility:
					if node.y_dir == 0:
						var f := exp(-absi(h) * flat_bias)
						if rand.randf() < f:
							ydir = -1 if h >= 0 else 1      # -Mathf.Sign(h)
						else:
							ydir = 1 if rand.randf() < 0.5 else -1
						h += ydir
						tile_h = h - 1 if ydir > 0 else h
					elif node.y_dir > 0:
						ydir = 1
						tile_h = h
						h += 1
					else:
						ydir = -1
						h -= 1
						tile_h = h
		node.height = h
		for c in node.children:
			(c as MazeNode).y_dir = ydir
		var k := node.pos.x * n + node.pos.y
		grid.tile_h[k] = tile_h
		if ydir == 0:
			grid.dir_x[k] = 0
			grid.dir_z[k] = 0
			flat_order.append(k)
		else:
			var f2 := dir if ydir > 0 else -dir
			grid.dir_x[k] = f2.x
			grid.dir_z[k] = f2.y
		order.append(k)
		if first:
			grid.min_h = tile_h
			grid.max_h = tile_h
			first = false
		else:
			grid.min_h = mini(grid.min_h, tile_h)
			grid.max_h = maxi(grid.max_h, tile_h)
		node = next
		if jumped and next != null:
			h = next.parent.height
	grid.order = order
	grid.flat_order = flat_order
