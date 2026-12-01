# map_gen.gd — DEEPFALL Phase 1 generation.
# Port of deepfall_map_gen.py, adapted to the Terraria block-grid model:
#  fg  = foreground mineable blocks (collision), 0 = air
#  wall = background wall grid (NO collision, rendered behind air)
#  platform cells are one-way (collision only when falling onto them).
# Tile ids (fg): 0 air, 1 dirt, 2 grass-dirt, 3 stone, 4 gold-ore, 5 amber-ore,
#  6 wood, 7 wood-platform, 8 brick, 9 mossy-stone, 10 cracked-stone,
#  11 sand, 12 obsidian, 13 coal-ore (Phase 7).
#  Wall: 0 none, 1 dirt-wall, 2 cave-wall-dark.
# Same seed = same world (single RandomNumberGenerator, fixed call order).
extends RefCounted
class_name DeepfallMapGen

# Chunk streaming (2026-11-25, spike): generate() is split into a
# STRUCTURE pass (same RNG stream, same world, on a byte bitmap) and a
# per-chunk STAMP pass (no RNG, pure geometry + recorded footprints).
# generate(seed) still returns the identical world — the split is proven
# by the chunk spike harness (tools/chunk_spike_harness.gd), not assumed.
# Design: CHUNK-STREAMING-DESIGN.md in the worktree root.
# Phase 14: much larger world — same structured room+corridor
# algorithm (rooms, spanning-tree corridors, loop corridors), just
# a bigger map. The structure is what keeps it from being noise:
# rooms are placed non-overlapping, connected by corridors, and
# flood-fill validated. 200x140 with 54-66 rooms (was 200x90 / 40,
# before that 80x45 / 14).
# Depth-biomes chunk (2026-11-21): H 140 -> 450, 190-210 rooms, and
# five data-driven depth bands (BIOMES below) — every band carries
# its rock material, ore, hardness and foe pressure in the table,
# so reskinning is a table edit, not a code change. The boss arena
# sits at the very bottom, centred on the spawn column, with a
# boss-rock gate and a spawn trigger (boss identity is Skit's call).
# Dig-time re-balance (same chunk, after the first measurement):
# the H=300 world measured 286 s (4.8 min) straight down — past
# Skit's 3-minute rule but under the ~10-minute bar, so H 300 -> 450
# and deep rock hardened (crystal 4->5, ember 5->6, boss 6->8 hits).
# Playtest fix wave 2: H 90 -> 140 (deeper world), and the generator
# itself got less rigid — room count, room size and loop-corridor
# count now roll per seed (was exactly 40 rooms of 8-16 x 6-10 with
# 8 loops, which made every seed feel like the same cave), and the
# ore bands jitter a few rows per seed. Room count is density-matched
# to the taller map (40 rooms on 90 rows -> ~62 on 140).
const W := 200
const H := 450
const AIR := 0
const PLATFORM := 7

# Shift I (2026-11-22): per-cell world mask, parallel to fg.
# 0 = BOTH, 1 = AMBER-only, 2 = VOID-only. Pure function of the run
# seed — assigned at the END of generate(), after the last existing
# rng draw, so no earlier draw (and no READY-line number) moves.
# Only tall-room platforms, amber-ore veins and the exit cell are
# ever gated; everything else stays BOTH by construction.
const MASK_BOTH := 0
const MASK_AMBER := 1
const MASK_VOID := 2

# New rock tile ids (main.gd FG_TO_ATLAS): 14 fungal-stone,
# 15 crystal-stone, 16 ember-stone, 17 boss-rock. Obsidian (12)
# mines at 5 hits (main.gd _hits_for_tile).
const TILE_FUNGAL := 14
const TILE_CRYSTAL := 15
const TILE_EMBER := 16
const TILE_BOSS_ROCK := 17

# Chunk-streaming gen chunk size (see design §2): 64x64 cells.
# Rooms are 6-20 wide, 5-12 tall, so a 64-chunk usually holds whole
# rooms; 4200x1200 tiles into 66x19 = 1254 chunks; radius 1 (3x3)
# holds 36,864 cells — less than today's full 90,000-cell world.
const GEN_CHUNK := 64

# Depth bands. y0 inclusive, y1 exclusive. "ore" is the precious ore
# this band's veins place (0 = none); "hard" is the mining hits for
# the band's rock (main.gd mirrors it in _hits_for_tile); "foes" is
# the per-room foe count (main.gd _build_enemy_spawn_table).
# The flat 30/75 ore bands are SUPERSEDED by this table — the old
# ore_for_band is gone; chunk8 (a) asserts against BIOMES now.
# Biome boundaries are FIXED per band (no per-seed jitter): biomes
# are structural, like regions — the old flat-band jitter went with
# the flat bands.
const BIOMES := [
	{"name": "shallows", "y0": 0, "y1": 30, "rock": 3, "ore": 0, "hard": 3, "foes": 2},
	{"name": "fungal", "y0": 30, "y1": 100, "rock": TILE_FUNGAL, "ore": 4, "hard": 3, "foes": 2},
	{"name": "crystal", "y0": 100, "y1": 230, "rock": TILE_CRYSTAL, "ore": 5, "hard": 5, "foes": 3},
	{"name": "ember", "y0": 230, "y1": 370, "rock": TILE_EMBER, "ore": 5, "hard": 6, "foes": 3},
	{"name": "boss", "y0": 370, "y1": 450, "rock": TILE_BOSS_ROCK, "ore": 5, "hard": 8, "foes": 3},
]

static func biome_index_for_y(y: int) -> int:
	for i in range(BIOMES.size()):
		if y >= int(BIOMES[i]["y0"]) and y < int(BIOMES[i]["y1"]):
			return i
	return BIOMES.size() - 1

static func biome_for_y(y: int) -> Dictionary:
	return BIOMES[biome_index_for_y(y)]

static func ore_for_biome(y: int) -> int:
	return int(biome_for_y(y)["ore"])

static func gen_chunk_cols() -> int:
	return (W + GEN_CHUNK - 1) / GEN_CHUNK

static func gen_chunk_rows() -> int:
	return (H + GEN_CHUNK - 1) / GEN_CHUNK

static func gen_chunk_id(cx: int, cy: int) -> int:
	return cy * gen_chunk_cols() + cx

static func gen_chunk_rect(cx: int, cy: int) -> Array:
	var x0: int = cx * GEN_CHUNK
	var y0: int = cy * GEN_CHUNK
	return [x0, y0, mini(x0 + GEN_CHUNK, W), mini(y0 + GEN_CHUNK, H)]

# --- Chunk-streaming bitmap -------------------------------------------
# A byte grid with a world-space origin, so the structure pass and the
# chunk pass share the same carve code. PackedByteArray is copy-on-write
# in GDScript 4: passing it to a helper and writing through the
# parameter would silently copy it and lose the writes. The wrapper
# object owns the only reference, so writes through its methods land.
# get() returns -1 outside the window; set() clips outside silently
# (the original carve code relies on in-bounds geometry plus the
# corridor <W/<H guards, which clipping subsumes).
class _Bitmap:
	var w: int
	var h: int
	var ox: int
	var oy: int
	var d: PackedByteArray

	func _init(p_w: int, p_h: int, p_ox: int, p_oy: int, fill: int) -> void:
		w = p_w
		h = p_h
		ox = p_ox
		oy = p_oy
		d = PackedByteArray()
		d.resize(w * h)
		d.fill(fill)

	func at(x: int, y: int) -> int:
		var lx: int = x - ox
		var ly: int = y - oy
		if lx < 0 or lx >= w or ly < 0 or ly >= h:
			return -1
		return d[ly * w + lx]

	func put(x: int, y: int, v: int) -> void:
		var lx: int = x - ox
		var ly: int = y - oy
		if lx < 0 or lx >= w or ly < 0 or ly >= h:
			return
		d[ly * w + lx] = v

# --- Shared carve helpers (structure pass + chunk pass) -----------------
# Each takes the bitmap and world-space geometry, exactly as the
# original inline code did. The corridor helper returns its vertical
# leg [bx, lo, hi] for the ledge pass (the original appended it to
# vlegs inside the lambda).

static func _carve_room_into(bm: _Bitmap, r: Array) -> void:
	# Loops are clipped to the bitmap window: the structure pass
	# covers the whole world (no-op clip), a chunk pass only stamps
	# the intersection. Without this, a chunk gen pays for the full
	# geometry of every room/corridor/leg (first spike run: 23.6 ms
	# mean per chunk, worst 30.5 ms — over the 8 ms frame budget).
	for yy in range(maxi(int(r[1]), bm.oy), mini(int(r[1]) + int(r[3]) - 1, bm.oy + bm.h)):  # leave bottom row solid = floor
		for xx in range(maxi(int(r[0]), bm.ox), mini(int(r[0]) + int(r[2]), bm.ox + bm.w)):
			bm.put(xx, yy, AIR)

static func _carve_arena_into(bm: _Bitmap, a: Dictionary) -> void:
	var arena_x: int = a["x"]
	var arena_y: int = a["y"]
	var arena_w: int = a["w"]
	var arena_h: int = a["h"]
	var shaft_x: int = a["shaft_x"]
	var shaft_top: int = a["shaft_top"]
	var gate_y: int = a["gate_y"]
	for yy in range(maxi(arena_y, bm.oy), mini(arena_y + arena_h - 1, bm.oy + bm.h)):  # leave floor row solid
		for xx in range(maxi(arena_x, bm.ox), mini(arena_x + arena_w, bm.ox + bm.w)):
			bm.put(xx, yy, AIR)
	for xx in range(maxi(arena_x, bm.ox), mini(arena_x + arena_w, bm.ox + bm.w)):
		bm.put(xx, arena_y + arena_h - 1, 8)  # brick floor
	# Obsidian pillars (cover, not blockers): 3 tall from the floor.
	for px in [arena_x + 6, arena_x + arena_w - 7]:
		for py in range(maxi(arena_y + arena_h - 4, bm.oy), mini(arena_y + arena_h - 1, bm.oy + bm.h)):
			bm.put(px, py, 12)
	# Entry shaft: 3-wide air from the boss band down to the gate.
	for yy in range(maxi(shaft_top, bm.oy), mini(gate_y, bm.oy + bm.h)):
		for dx in range(3):
			bm.put(shaft_x + dx, yy, AIR)
	# Gate: 3 boss-rock cells across the shaft mouth.
	for dx in range(3):
		bm.put(shaft_x + dx, gate_y, TILE_BOSS_ROCK)

static func _carve_corridor_into(bm: _Bitmap, a: Array, b: Array) -> Array:
	var ax: int = int(a[0]) + int(a[2]) / 2
	var ay: int = int(a[1]) + int(a[3]) / 2
	var bx: int = int(b[0]) + int(b[2]) / 2
	var by: int = int(b[1]) + int(b[3]) / 2
	# W3: record the vertical leg (3-wide shaft at bx..bx+2,
	# rows min(ay,by)..max(ay,by)) so climb ledges can be added
	# after all carving, including repair corridors.
	var leg: Array = [bx, mini(ay, by), maxi(ay, by)]
	for xx in range(maxi(min(ax, bx), bm.ox), mini(max(ax, bx) + 1, bm.ox + bm.w)):
		for dy in range(3):
			if ay + dy < H:
				bm.put(xx, ay + dy, AIR)
	for yy in range(maxi(min(ay, by), bm.oy), mini(max(ay, by) + 1, bm.oy + bm.h)):
		for dx in range(3):
			if bx + dx < W:
				bm.put(bx + dx, yy, AIR)
	return leg

static func _floor_guard_into(bm: _Bitmap, spawn_room: Array, spawn: Vector2i, exit_room: Array, exit_cell: Vector2i) -> void:
	for pair in [[spawn_room, spawn], [exit_room, exit_cell]]:
		var rm: Array = pair[0]
		var anchor: Vector2i = pair[1]
		var fy: int = anchor.y + 1
		for fxx in range(anchor.x - 1, anchor.x + 2):
			if fxx >= 0 and fxx < W and fy >= 0 and fy < H and bm.at(fxx, fy) == AIR:
				bm.put(fxx, fy, 3)
		for fxx in range(int(rm[0]), int(rm[0]) + int(rm[2])):
			if fxx >= 0 and fxx < W and fy >= 0 and fy < H and bm.at(fxx, fy) == AIR:
				bm.put(fxx, fy, PLATFORM)

static func _apply_ledges_into(bm: _Bitmap, vlegs: Array, seed: int) -> int:
	# W3: climb ledges in every vertical corridor leg. Fully
	# deterministic geometry — NO rng calls, so the RNG stream for
	# ore/coal/wood is untouched. Ledges only replace AIR (never
	# solid or ore), and flood-fill treats PLATFORM as traversable.
	# (seed is unused here; kept in the signature so the call reads
	# like the original pass, which also took no rng.)
	var ledge_count := 0
	for leg in vlegs:
		var lbx: int = leg[0]
		# Ledge cells span [lbx, lbx+2]; skip legs outside the window
		# (a chunk holds ~1/3 of legs by x — the rest cost a scan).
		if lbx + 2 < bm.ox or lbx >= bm.ox + bm.w:
			continue
		var ltop: int = leg[1]
		var lbot: int = leg[2]
		for p in range(maxi(ltop + 3, bm.oy), mini(lbot + 3, bm.oy + bm.h)):
			if p < 0 or p >= H:
				continue
			var lx0: int = lbx if (p % 2 == 0) else lbx + 1
			for ldx in range(2):
				var lxx: int = lx0 + ldx
				if lxx >= 0 and lxx < W and bm.at(lxx, p) == AIR:
					bm.put(lxx, p, PLATFORM)
					ledge_count += 1
	return ledge_count

# Flood fill from spawn over air + platforms, on the bitmap.
# Returns the seen Dictionary (same shape as the original closure).
static func _flood_reachable(bm: _Bitmap, spawn: Vector2i) -> Dictionary:
	var seen := {}
	var stack: Array = [spawn]
	while not stack.is_empty():
		var c: Vector2i = stack.pop_back()
		if seen.has(c) or c.x < 0 or c.x >= W or c.y < 0 or c.y >= H:
			continue
		var t: int = bm.at(c.x, c.y)
		if t != AIR and t != PLATFORM:
			continue
		seen[c] = true
		stack.append(Vector2i(c.x + 1, c.y))
		stack.append(Vector2i(c.x - 1, c.y))
		stack.append(Vector2i(c.x, c.y + 1))
		stack.append(Vector2i(c.x, c.y - 1))
	return seen

# --- STRUCTURE PASS -----------------------------------------------------
# Runs the exact RNG stream of the old generate(), on a transient byte
# bitmap instead of nested fg/wall Arrays, and records everything a
# chunk needs as lists. The bitmap is FREED when this returns (it is a
# local); generate_chunk() stamps from the lists only, so the chunk
# proof is real. Return dict keys mirror generate()'s, plus the
# chunk-streaming lists (corridors, repair_corridors, footprints,
# mask assignments, arena_repaired).
static func generate_structure(seed: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	# The bitmap starts as the old fg did: stone default.
	var bm := _Bitmap.new(W, H, 0, 0, 3)
	# --- rooms (non-overlapping, sorted left -> right) ---
	# Playtest fix wave 2: room count / size / loop count roll per
	# seed (see the H comment above) — no two caves share the same
	# skeleton any more. Tries raised 3000 -> 6000: bigger rooms in
	# a taller world need more placement attempts.
	# Depth-biomes chunk: 190-210 rooms on 450 rows (same ~0.44
	# rooms/row density as 54-66 on 140), tries 6000 -> 18000,
	# loop corridors 6-12 -> 18-28.
	var rooms: Array = []
	var target_rooms := rng.randi_range(190, 210)
	var loop_corridors := rng.randi_range(18, 28)
	var tries := 0
	while rooms.size() < target_rooms and tries < 18000:
		tries += 1
		var rw := rng.randi_range(6, 20)
		var rh := rng.randi_range(5, 12)
		var rx := rng.randi_range(2, W - rw - 2)
		var ry := rng.randi_range(2, H - rh - 2)
		var overlap := false
		for o in rooms:
			if not (rx > o[0] + o[2] + 1 or rx + rw < o[0] - 1 or ry > o[1] + o[3] + 1 or ry + rh < o[1] - 1):
				overlap = true
				break
		if overlap:
			continue
		rooms.append([rx, ry, rw, rh])
	rooms.sort_custom(func(a, b): return a[0] < b[0])
	# Depth-biomes chunk: the spawn room is the SHALLOWEST room
	# (min y, tie-break min x) — the player always starts at the
	# surface and descends. Before this, rooms[0] (leftmost) could
	# land anywhere vertically: on seed 20261101 / H=450 the spawn
	# sat at y=306 and the straight-down dig was only 131 rows
	# (1.9 min), so the dig-time rule was meaningless per seed.
	# The spanning tree roots at the spawn room, and the arena
	# centres on its column.
	var spawn_room: Array = rooms[0]
	var spawn_idx := 0
	for ri in range(rooms.size()):
		var r: Array = rooms[ri]
		if int(r[1]) < int(spawn_room[1]) or (int(r[1]) == int(spawn_room[1]) and int(r[0]) < int(spawn_room[0])):
			spawn_room = r
			spawn_idx = ri
	# --- boss arena (depth-biomes chunk): a real arena room at the
	# very bottom, centred on the spawn column so the straight-down
	# dig from spawn ends at its gate. Interior 24x8, brick floor,
	# obsidian pillars, 3-wide entry shaft from the boss band down
	# to the gate row, gate = 3 boss-rock cells across the shaft
	# mouth. The arena is carved AFTER the rooms (it overwrites
	# them) and re-applied after the corridors (a leg can sever its
	# floor, same failure mode as the exit floor — see the W6 fix).
	# Rooms intersecting the arena/shaft are recorded in
	# arena_room_indices: no foe/trap/shop/ore spawns inside the
	# arena (main.gd + wazhack.gd honour the list). The gate is
	# SOLID by design — flood-fill "reaches" the arena when it
	# reaches the shaft cell just above the gate; the interior
	# opens only when the gate is mined (see _run_selftest_boss).
	var arena_w := 24
	var arena_h := 10
	var spawn_cx: int = int(spawn_room[0]) + int(spawn_room[2]) / 2
	var arena_x: int = clampi(spawn_cx - arena_w / 2, 2, W - arena_w - 2)
	var arena_y: int = H - arena_h - 2
	var shaft_x: int = clampi(spawn_cx - 1, 2, W - 4)
	var shaft_top: int = int(BIOMES[4]["y0"]) - 2
	var gate_y: int = arena_y - 1
	var arena_rect: Array = [arena_x, arena_y, arena_w, arena_h]
	var arena: Dictionary = {"x": arena_x, "y": arena_y, "w": arena_w,
		"h": arena_h, "shaft_x": shaft_x, "shaft_top": shaft_top, "gate_y": gate_y}
	var arena_room_indices: Array = []
	for ri in range(rooms.size()):
		var rr: Array = rooms[ri]
		var hits_arena: bool = not (int(rr[0]) > arena_x + arena_w + 1 or int(rr[0]) + int(rr[2]) < arena_x - 1 or int(rr[1]) > arena_y + arena_h + 1 or int(rr[1]) + int(rr[3]) < arena_y - 1)
		var hits_shaft: bool = not (int(rr[0]) > shaft_x + 3 + 1 or int(rr[0]) + int(rr[2]) < shaft_x - 1 or int(rr[1]) > gate_y + 1 or int(rr[1]) + int(rr[3]) < shaft_top - 1)
		if hits_arena or hits_shaft:
			arena_room_indices.append(ri)
	var boss_spawn := Vector2i(arena_x + arena_w / 2, arena_y + arena_h - 2)
	# Corridor calls are recorded in order (a, b room rects) so the
	# chunk pass can replay them in the same order. vlegs (vertical
	# legs, for ledges) are recorded alongside, as before.
	# repair_corridor_start = index of the first corridor added by
	# the repair phases (they stamp AFTER the veins — see design
	# §4b — so the chunk pass must replay them late, not early).
	var corridors: Array = []
	var vlegs: Array = []
	var _carve_corridor := func(a: Array, b: Array) -> void:
		var leg: Array = _carve_corridor_into(bm, a, b)
		vlegs.append(leg)
		corridors.append([a, b])
	for r in rooms:
		_carve_room_into(bm, r)
	_carve_arena_into(bm, arena)
	# --- spanning tree + 8 loop corridors ---
	var connected: Array = [spawn_room]
	for r in rooms.slice(1):
		var near: Array = connected[0]
		var best := 99999
		for o in connected:
			var d: int = abs(int(o[0]) - int(r[0])) + abs(int(o[1]) - int(r[1]))
			if d < best:
				best = d
				near = o
		_carve_corridor.call(near, r)
		connected.append(r)
	for _i in range(loop_corridors):
		var a: Array = rooms[rng.randi_range(0, rooms.size() - 1)]
		var b: Array = rooms[rng.randi_range(0, rooms.size() - 1)]
		if abs(a[0] - b[0]) > 20:
			_carve_corridor.call(a, b)
	# Connect the arena shaft to the nearest room (its top is a 3x3
	# pseudo-room at the shaft mouth), then re-apply the arena: a
	# corridor leg can sever its floor/pillars/gate, same as the exit
	# floor in the W6 fix.
	var nearest: Array = rooms[0]
	var bestd := 99999
	for r in rooms:
		var d: int = abs(int(r[0]) - shaft_x) + abs(int(r[1]) - shaft_top)
		if d < bestd:
			bestd = d
			nearest = r
	_carve_corridor.call(nearest, [shaft_x - 1, shaft_top - 1, 3, 3])
	_carve_arena_into(bm, arena)
	# --- platforms in tall rooms ---
	# (Shift I: these runs are recorded so the mask can gate ~1/3 of
	# them. The W3 climb ledges and the floor-guard platforms below
	# are NOT recorded — they are structural and stay BOTH.)
	var tall_platform_runs: Array = []
	var amber_veins: Array = []
	for r in rooms:
		if r[3] >= 8:
			var px: int = int(r[0]) + 2
			while px < r[0] + r[2] - 2:
				var py: int = int(r[1]) + 3
				if bm.at(px, py) == AIR and not (px >= arena_x and px < arena_x + arena_w and py >= arena_y and py < arena_y + arena_h):
					var run: Array = []
					for dx in range(3):
						if px + dx < r[0] + r[2]:
							bm.put(px + dx, py, PLATFORM)
							run.append(Vector2i(px + dx, py))
					if not run.is_empty():
						tall_platform_runs.append(run)
				px += 5
	# --- ore veins: connected random walks in solid cells above rooms ---
	# Footprints are recorded per chunk (chunk id -> flat [x, y, tile]
	# triples) so the chunk pass stamps them without replaying RNG.
	# The walks run against the bitmap exactly as they ran against fg:
	# rooms+arena+corridors+platforms, pre-repair, pre-floor-guard.
	var ore_fp_by_chunk := {}
	var _fp_put := func(fp: Dictionary, x: int, y: int, tile: int) -> void:
		var cid: int = gen_chunk_id(x / GEN_CHUNK, y / GEN_CHUNK)
		if not fp.has(cid):
			fp[cid] = []
		(fp[cid] as Array).append([x, y, tile])
	var ore_count := 0
	for i in range(rooms.size()):
		if i == spawn_idx:
			continue  # never in spawn room
		if i in arena_room_indices:
			continue  # never inside the boss arena
		var r: Array = rooms[i]
		# Ember rooms run richer: 2-3 walks instead of 1-2.
		var walks := rng.randi_range(1, 2)
		if int(r[1]) >= int(BIOMES[3]["y0"]):
			walks = rng.randi_range(2, 3)
		for _v in range(walks):
			var vx: int = int(r[0]) + rng.randi_range(0, int(r[2]) - 1)
			var vy: int = int(r[1]) - 1
			# Shift I: the amber cells of this walk are one vein — the
			# mask splits veins half/half between the worlds. Gold
			# stays BOTH, so only amber cells are recorded.
			var vein_cells: Array = []
			for _s in range(rng.randi_range(4, 9)):
				if vx >= 0 and vx < W and vy >= 0 and vy < H and bm.at(vx, vy) != AIR and bm.at(vx, vy) != PLATFORM:
					# Depth-biomes chunk: the ore TYPE is a pure
					# function of the cell's y band (ore_for_biome):
					# none shallow, gold in Fungal, amber in
					# Crystal/Ember/Boss. Shallow cells stay stone:
					# no placement, no ore_count increment, walk
					# continues as before.
					var band_ore: int = ore_for_biome(vy)
					if band_ore != 0:
						bm.put(vx, vy, band_ore)
						ore_count += 1
						_fp_put.call(ore_fp_by_chunk, vx, vy, band_ore)
						if band_ore == 5:
							vein_cells.append(Vector2i(vx, vy))
				vx += rng.randi_range(-1, 1)
				vy += rng.randi_range(0, 1)
			if not vein_cells.is_empty():
				amber_veins.append(vein_cells)
	# --- Phase 7: coal + wood veins (connected random walks, same shape
	# as the ore veins, AFTER them so the ore count / READY line is
	# untouched). Solid-to-solid only (never air/platform/ore), so
	# topology, flood-fill and spawn/exit are unchanged. Coal and wood
	# are the Phase 7 crafting materials: coal-ore (13) and wood (6)
	# were never generated before this phase — wood blocks in
	# particular existed as a tile id but with zero cells in the world,
	# which would have made torch crafting impossible.
	# Depth-biomes chunk: coal/wood vein counts scale with the taller
	# world (20/26 on 140 rows -> 66/84 on 450), and veins never
	# start in an arena room.
	var _pick_vein_room := func() -> Array:
		for _t in range(8):
			var _idx := rng.randi_range(0, rooms.size() - 1)
			if _idx != spawn_idx and not (_idx in arena_room_indices):
				return rooms[_idx]
		return rooms[1] if spawn_idx != 1 else rooms[2]
	var coal_fp_by_chunk := {}
	var coal_count := 0
	for _cv in range(66):
		var cr: Array = _pick_vein_room.call()
		var cx: int = int(cr[0]) + rng.randi_range(0, int(cr[2]) - 1)
		var cy: int = int(cr[1]) - 1
		for _s in range(rng.randi_range(4, 7)):
			if cx >= 0 and cx < W and cy >= 0 and cy < H and bm.at(cx, cy) != AIR and bm.at(cx, cy) != PLATFORM and bm.at(cx, cy) != 4 and bm.at(cx, cy) != 5 and bm.at(cx, cy) != 13:
				bm.put(cx, cy, 13)
				coal_count += 1
				_fp_put.call(coal_fp_by_chunk, cx, cy, 13)
			cx += rng.randi_range(-1, 1)
			cy += rng.randi_range(-1, 1)
	var wood_fp_by_chunk := {}
	var wood_count := 0
	for _wv in range(84):
		var wr2: Array = _pick_vein_room.call()
		var wx: int = int(wr2[0]) + rng.randi_range(0, int(wr2[2]) - 1)
		var wy: int = int(wr2[1]) - 1
		for _s in range(rng.randi_range(6, 10)):
			if wx >= 0 and wx < W and wy >= 0 and wy < H and bm.at(wx, wy) != AIR and bm.at(wx, wy) != PLATFORM and bm.at(wx, wy) != 4 and bm.at(wx, wy) != 5 and bm.at(wx, wy) != 13 and bm.at(wx, wy) != 6:
				bm.put(wx, wy, 6)
				wood_count += 1
				_fp_put.call(wood_fp_by_chunk, wx, wy, 6)
			wx += rng.randi_range(-1, 1)
			wy += rng.randi_range(-1, 1)
	# --- spawn / exit ---
	# spawn_room is the shallowest room (picked after the sort,
	# above); exit_room is the rightmost.
	var exit_room: Array = rooms[rooms.size() - 1]
	var spawn := Vector2i(spawn_room[0] + spawn_room[2] / 2, spawn_room[1] + spawn_room[3] - 2)
	var exit_cell := Vector2i(exit_room[0] + exit_room[2] / 2, exit_room[1] + exit_room[3] - 2)
	# brick floor under the exit room
	for xx in range(exit_room[0], exit_room[0] + exit_room[2]):
		bm.put(xx, exit_room[1] + exit_room[3] - 1, 8)
	# --- Phase 14: spawn/exit floor guarantee. A corridor's vertical
	# leg can carve the spawn/exit room's floor row (it drops to a
	# lower room through the floor), leaving the player spawning over
	# a pit — no jump at spawn, no bench/lantern placement there, and
	# props (crates) fall into the hole instead of resting on the
	# floor, which breaks push/dash/slam tests at spawn. Fix in two
	# parts: SOLID under the anchor cell itself (bench/lantern
	# placement needs solid support), and a one-way PLATFORM over any
	# other hole in the room's floor row (the player and props can
	# stand on it, and the corridor below stays open — platforms are
	# flood-fill traversable, so this can never disconnect the world).
	# Validation below measures the true final topology either way.
	_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
	# --- validation: flood fill from spawn over air + platforms ---
	var seen: Dictionary = _flood_reachable(bm, spawn)
	var unreached: Array = []
	for r in rooms:
		var c := Vector2i(r[0] + r[2] / 2, r[1] + r[3] / 2)
		if not seen.has(c):
			unreached.append(r)
	# W6 fix: a repair corridor's vertical leg can be severed AFTER it is
	# carved — the exit room's brick floor (whole bottom row, tile 8) and
	# the floor guard's SOLID re-fill both overwrite leg cells that cross
	# the exit floor row inside the exit room's x-span (seed 91838678:
	# legs [187,66,81] and [188,67,81] both cross row 71 at x187..189;
	# room [180,76,14,10] stayed unreached through both repairs).
	# Shift the repair leg to a slot inside the target room that avoids
	# the severed spans: the exit room's whole floor row, and the spawn
	# anchor's 3 SOLID cells. No RNG is used, and this path only runs
	# when a room is unreached, so seeds that are already connected
	# (20261101, 57109915) are byte-identical.
	var _exit_floor_row: int = int(exit_room[1]) + int(exit_room[3]) - 1
	var _spawn_floor_row: int = int(spawn_room[1]) + int(spawn_room[3]) - 1
	var _arena_floor_row: int = arena_y + arena_h - 1
	var _ay: int = int(spawn_room[1]) + int(spawn_room[3]) / 2
	var repair_corridor_start: int = corridors.size()
	for r in unreached:  # repair: direct corridor from spawn room
		var _by: int = int(r[1]) + int(r[3]) / 2
		var _lo: int = mini(_ay, _by)
		var _hi: int = maxi(_ay, _by)
		var _blocked := func(_bx: int) -> bool:
			if _lo <= _exit_floor_row and _exit_floor_row <= _hi and _bx + 2 >= int(exit_room[0]) and _bx <= int(exit_room[0]) + int(exit_room[2]) - 1:
				return true
			if _lo <= _spawn_floor_row and _spawn_floor_row <= _hi and _bx <= spawn.x and spawn.x <= _bx + 2:
				return true
			# Depth-biomes chunk: same rule for the arena floor row.
			if _lo <= _arena_floor_row and _arena_floor_row <= _hi and _bx + 2 >= arena_x and _bx <= arena_x + arena_w - 1:
				return true
			return false
		var _bx: int = int(r[0]) + int(r[2]) / 2
		if _blocked.call(_bx):
			if not _blocked.call(int(r[0])):
				_bx = int(r[0])
			elif not _blocked.call(int(r[0]) + int(r[2]) - 3):
				_bx = int(r[0]) + int(r[2]) - 3
		var _rb: Array = [_bx - int(r[2]) / 2, r[1], r[2], r[3]]
		_carve_corridor.call(spawn_room, _rb)
	# The repair corridor can re-open the spawn floor the guard just
	# filled, so re-apply the guard, then measure the true topology.
	_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
	seen = _flood_reachable(bm, spawn)
	var reached := 0
	for r in rooms:
		if seen.has(Vector2i(r[0] + r[2] / 2, r[1] + r[3] / 2)):
			reached += 1
	# Depth-biomes chunk: the arena counts as reached when flood-fill
	# gets to the shaft cell just above the gate — the gate itself is
	# solid by design, so the interior is never flood-reachable. If
	# the shaft is cut off, repair it with a direct corridor from the
	# spawn room to the shaft top, then re-apply the arena (the leg
	# can carve through the gate row) and re-measure.
	var arena_mouth := Vector2i(shaft_x + 1, gate_y - 1)
	var arena_reached: bool = seen.has(arena_mouth)
	var arena_repaired := false
	if not arena_reached:
		_carve_corridor.call(spawn_room, [shaft_x - 1, shaft_top - 1, 3, 3])
		_carve_arena_into(bm, arena)
		_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
		seen = _flood_reachable(bm, spawn)
		arena_reached = seen.has(arena_mouth)
		arena_repaired = true
		reached = 0
		for r in rooms:
			if seen.has(Vector2i(r[0] + r[2] / 2, r[1] + r[3] / 2)):
				reached += 1
	# W6 diagnostic (scratch only): name any room still unreached
	# after repair, so a connected=false READY line is actionable.
	for r in rooms:
		var _uc := Vector2i(r[0] + r[2] / 2, r[1] + r[3] / 2)
		if not seen.has(_uc):
			print("DEEPFALL_W6_UNREACHED room=%s center=%s spawn=%s exit=%s" % [str(r), str(_uc), str(spawn), str(exit_cell)])
	# --- W3: climb ledges in every vertical corridor leg. ---
	# Applied here (same point as the old generate()) so the bitmap
	# matches the old fg at mask time: ledges only replace AIR, so
	# they cannot change a mask survival check — but applying them
	# makes the bitmap exactly the old fg at this point, no argument
	# needed.
	var ledge_count := _apply_ledges_into(bm, vlegs, seed)
	print("DEEPFALL_W3_LEDGES legs=%d cells=%d" % [vlegs.size(), ledge_count])
	# --- Shift I: world mask assignments (draws in the old order) ---
	# The mask is a pure function of the run seed: re-derived on load,
	# never stored in the save. Recorded here as per-run / per-vein
	# world ids (MASK_BOTH = ungated); the chunk pass applies them to
	# surviving cells only (fg == 7 / fg == 5 in the chunk's final fg).
	# ~1/3 of tall-room platform runs gated, half of those AMBER-only,
	# half VOID-only; amber-ore veins split half/half per vein; the
	# exit cell is VOID-only. Everything else stays BOTH.
	# NOTE on the survival checks: in the old generate() they read fg
	# AFTER the variety/wall/grass passes. Variety only touches 3,
	# grass only touches 1, wall touches nothing in fg — so no 7 or 5
	# can have changed between here and there. The bitmap reads here
	# are exact.
	var mask_run_worlds: Array = []
	for run in tall_platform_runs:
		var w := MASK_BOTH
		if rng.randi_range(0, 2) == 0:
			w = MASK_AMBER if rng.randi_range(0, 1) == 0 else MASK_VOID
		mask_run_worlds.append(w)
	var mask_vein_worlds: Array = []
	for vein in amber_veins:
		var w2: int = MASK_AMBER if rng.randi_range(0, 1) == 0 else MASK_VOID
		mask_vein_worlds.append(w2)
	# Bucket the mask inputs by chunk (a run/vein can touch 2 chunks).
	var mask_runs_by_chunk := {}
	for ri in range(tall_platform_runs.size()):
		var seen_cids := {}
		for c in tall_platform_runs[ri]:
			var cid: int = gen_chunk_id(c.x / GEN_CHUNK, c.y / GEN_CHUNK)
			if not seen_cids.has(cid):
				seen_cids[cid] = true
				if not mask_runs_by_chunk.has(cid):
					mask_runs_by_chunk[cid] = []
				(mask_runs_by_chunk[cid] as Array).append(ri)
	var mask_veins_by_chunk := {}
	for vi in range(amber_veins.size()):
		var seen_cids2 := {}
		for c in amber_veins[vi]:
			var cid: int = gen_chunk_id(c.x / GEN_CHUNK, c.y / GEN_CHUNK)
			if not seen_cids2.has(cid):
				seen_cids2[cid] = true
				if not mask_veins_by_chunk.has(cid):
					mask_veins_by_chunk[cid] = []
				(mask_veins_by_chunk[cid] as Array).append(vi)
	# Gated-cell census (same set the old _rebuild_world built by
	# scanning the whole mask — here recorded per chunk, so a runtime
	# never scans 5M cells to find them).
	# Census as a SET: an amber cell can be listed in two veins'
	# cell lists (a later walk can re-write an earlier vein's cell),
	# so counting per vein overcounts (first spike run: 792 vs the
	# true mask count 645 on seed 20261101). The mask itself was
	# always right — only this census was wrong.
	var gated_set := {}
	for ri in range(tall_platform_runs.size()):
		if int(mask_run_worlds[ri]) != MASK_BOTH:
			for c in tall_platform_runs[ri]:
				if bm.at(c.x, c.y) == 7:
					gated_set[c] = true
	for vi in range(amber_veins.size()):
		for c in amber_veins[vi]:
			if bm.at(c.x, c.y) == 5:
				gated_set[c] = true
	gated_set[exit_cell] = true
	var gated_count: int = gated_set.size()
	return {"rooms": rooms, "spawn": spawn, "exit": exit_cell,
		"ore": ore_count, "coal": coal_count, "wood": wood_count,
		"rooms_total": rooms.size(),
		"rooms_reached": reached, "connected": reached == rooms.size(),
		"legs": vlegs,
		"boss_arena": {"rect": arena_rect, "gate_y": gate_y, "shaft_x": shaft_x,
			"shaft_top": shaft_top, "spawn_cell": boss_spawn,
			"room_indices": arena_room_indices},
		"arena_reached": arena_reached, "arena_repaired": arena_repaired,
		"seed": seed, "spawn_room": spawn_room, "exit_room": exit_room,
		"spawn_idx": spawn_idx,
		"corridors": corridors, "repair_corridor_start": repair_corridor_start,
		"tall_platform_runs": tall_platform_runs,
		"amber_veins": amber_veins,
		"mask_run_worlds": mask_run_worlds, "mask_vein_worlds": mask_vein_worlds,
		"mask_runs_by_chunk": mask_runs_by_chunk,
		"mask_veins_by_chunk": mask_veins_by_chunk,
		"ore_fp_by_chunk": ore_fp_by_chunk,
		"coal_fp_by_chunk": coal_fp_by_chunk,
		"wood_fp_by_chunk": wood_fp_by_chunk,
		"gated_count": gated_count}

# Corridor bbox vs bitmap window, for the chunk pass: skip the
# carve call entirely when a corridor cannot touch the chunk.
static func _corridor_hits(bm: _Bitmap, a: Array, b: Array) -> bool:
	var ax: int = int(a[0]) + int(a[2]) / 2
	var ay: int = int(a[1]) + int(a[3]) / 2
	var bx: int = int(b[0]) + int(b[2]) / 2
	var by: int = int(b[1]) + int(b[3]) / 2
	var x_lo: int = mini(ax, bx)
	var x_hi: int = maxi(ax, bx) + 2
	var y_lo: int = mini(ay, by)
	var y_hi: int = maxi(ay, by) + 2
	return x_hi >= bm.ox and x_lo < bm.ox + bm.w and y_hi >= bm.oy and y_lo < bm.oy + bm.h

# --- CHUNK PASS ---------------------------------------------------------
# Pure stamping from a structure dict. NO RNG. Stamps in generate()'s
# final-write order (see design §4b) so overwrites resolve identically.
# Returns the chunk's fg / wall / mask as nested Arrays in LOCAL coords
# (rows = chunk height, cols = chunk width), plus timing hooks the
# harness uses (the harness times this call itself).
static func generate_chunk(st: Dictionary, cx: int, cy: int) -> Dictionary:
	var rect: Array = gen_chunk_rect(cx, cy)
	var x0: int = rect[0]
	var y0: int = rect[1]
	var x1: int = rect[2]
	var y1: int = rect[3]
	# 1-cell top halo: the grass pass reads the cell above. The halo
	# row is stamped by the same geometry, so its values are exact.
	var hy0: int = y0 - 1 if y0 > 0 else y0
	var bm := _Bitmap.new(x1 - x0, y1 - hy0, x0, hy0, 3)
	var rooms: Array = st["rooms"]
	var arena: Dictionary = (st["boss_arena"] as Dictionary)
	var arena_d := {"x": int((arena["rect"] as Array)[0]), "y": int((arena["rect"] as Array)[1]),
		"w": int((arena["rect"] as Array)[2]), "h": int((arena["rect"] as Array)[3]),
		"shaft_x": int(arena["shaft_x"]), "shaft_top": int(arena["shaft_top"]),
		"gate_y": int(arena["gate_y"])}
	var spawn_room: Array = st["spawn_room"]
	var exit_room: Array = st["exit_room"]
	var spawn: Vector2i = st["spawn"]
	var exit_cell: Vector2i = st["exit"]
	var corridors: Array = st["corridors"]
	var repair_start: int = int(st["repair_corridor_start"])
	var arena_repaired: bool = bool(st["arena_repaired"])
	# 1. rooms intersecting the rect (carve air, floor row stays solid).
	for r in rooms:
		if int(r[0]) < x1 and int(r[0]) + int(r[2]) > x0 and int(r[1]) < y1 and int(r[1]) + int(r[3]) > hy0:
			_carve_room_into(bm, r)
	# 2. arena (if it intersects). The footprint is the rect PLUS the
	# entry shaft above it (shaft_top..gate_y): the shaft is carved by
	# _carve_arena_into too, and a chunk holding only shaft (no arena
	# rect) must still carve it — the first spike run missed exactly
	# those cells (old=air, new=boss-rock).
	var arena_hits: bool = arena_d["x"] < x1 and arena_d["x"] + arena_d["w"] > x0 and int(arena["shaft_top"]) < y1 and arena_d["y"] + arena_d["h"] > hy0
	if arena_hits:
		_carve_arena_into(bm, arena_d)
	# 3. early corridors (spanning tree + loops + arena connector).
	for ci in range(0, repair_start):
		var pair: Array = corridors[ci]
		if _corridor_hits(bm, pair[0], pair[1]):
			_carve_corridor_into(bm, pair[0], pair[1])
	# 4. arena re-carve (a leg can sever its floor/pillars/gate).
	# Same shaft-inclusive footprint as step 2.
	if arena_hits:
		_carve_arena_into(bm, arena_d)
	# 5. tall platforms.
	for run in st["tall_platform_runs"]:
		for c in run:
			if c.x >= x0 and c.x < x1 and c.y >= hy0 and c.y < y1:
				bm.put(c.x, c.y, PLATFORM)
	# 6. ore / coal / wood footprints bucketed to this chunk.
	# Order among veins does not matter: vein writes never overwrite
	# each other (see design §4b); only later structural stamps do,
	# and those come next.
	var cid: int = gen_chunk_id(cx, cy)
	for fp_key in ["ore_fp_by_chunk", "coal_fp_by_chunk", "wood_fp_by_chunk"]:
		var fp: Dictionary = st[fp_key]
		if fp.has(cid):
			for cell in fp[cid]:
				bm.put(int(cell[0]), int(cell[1]), int(cell[2]))
	# 7. exit brick floor.
	for xx in range(int(exit_room[0]), int(exit_room[0]) + int(exit_room[2])):
		bm.put(xx, int(exit_room[1]) + int(exit_room[3]) - 1, 8)
	# 8. floor guard.
	_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
	# 9. repair corridors (AFTER footprints: in generate() they carve
	# through ore cells). The arena-repair corridor, if any, is the
	# LAST corridor in the list — it gets its own step below.
	var arena_repair_idx := -1
	if arena_repaired:
		arena_repair_idx = corridors.size() - 1
	for ci in range(repair_start, corridors.size()):
		if ci == arena_repair_idx:
			continue
		var pair2: Array = corridors[ci]
		if _corridor_hits(bm, pair2[0], pair2[1]):
			_carve_corridor_into(bm, pair2[0], pair2[1])
	# 10. floor guard again.
	_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
	# 11. arena repair: corridor + re-carve + floor guard.
	if arena_repaired:
		var apair: Array = corridors[arena_repair_idx]
		if _corridor_hits(bm, apair[0], apair[1]):
			_carve_corridor_into(bm, apair[0], apair[1])
		_carve_arena_into(bm, arena_d)
		_floor_guard_into(bm, spawn_room, spawn, exit_room, exit_cell)
	# 12. ledges (all legs, incl. repairs).
	_apply_ledges_into(bm, st["legs"], int(st["seed"]))
	# 13-15. solid variety + wall + grass, per cell, exactly as the
	# old generate() did (variety is a pure function of (x, y, seed)).
	var fg: Array = []
	var wall: Array = []
	var mask: Array = []
	for yy in range(y0, y1):
		var fr: Array = []
		fr.resize(x1 - x0)
		var wr: Array = []
		wr.resize(x1 - x0)
		var mr: Array = []
		mr.resize(x1 - x0)
		mr.fill(MASK_BOTH)
		# Biome rock is a function of the row only — one table walk
		# per row, not per cell (was 4096 walks per chunk).
		var brock: int = int(biome_for_y(yy)["rock"])
		var row_seed: int = int(st["seed"])
		for xx in range(x0, x1):
			var t: int = bm.at(xx, yy)
			if t == 3:
				if yy < 5:
					t = 11 if (xx * 7 + yy) % 5 == 0 else 1
				else:
					var h := (xx * 31 + yy * 17) % 20
					var bx := xx / 3
					var by := yy / 3
					if brock == 3:
						if (bx * 7 + by * 11 + row_seed) % 10 == 0:
							t = 9
						elif h == 1:
							t = 10
						elif yy > H - 10 and h == 2:
							t = 12
					elif brock == TILE_FUNGAL:
						if (bx * 7 + by * 11 + row_seed) % 10 == 0:
							t = 9
						elif h < 12:
							t = TILE_FUNGAL
						elif h == 12:
							t = 10
					elif brock == TILE_CRYSTAL:
						if h < 14:
							t = TILE_CRYSTAL
						elif h == 14:
							t = 9
					elif brock == TILE_EMBER:
						if h < 11:
							t = TILE_EMBER
						elif h < 16:
							t = 12
						elif h == 16:
							t = 10
					else:  # boss band: solid boss-rock
						t = TILE_BOSS_ROCK
			fr[xx - x0] = t
			# wall behind air / platform only.
			if t == AIR or t == PLATFORM:
				wr[xx - x0] = 2 if yy > H * 0.56 else 1
			else:
				wr[xx - x0] = 0
		fg.append(fr)
		wall.append(wr)
		mask.append(mr)
	# grass on the topmost solid row where the cell above is air
	# (reads the halo row for the chunk's top row).
	for yy in range(y0, y1):
		for xx in range(x0, x1):
			if yy > 0 and fg[yy - y0][xx - x0] == 1 and bm.at(xx, yy - 1) == AIR:
				fg[yy - y0][xx - x0] = 2
	# 16. mask: recorded assignments, surviving cells only.
	var runs_by_chunk: Dictionary = st["mask_runs_by_chunk"]
	if runs_by_chunk.has(cid):
		for ri in runs_by_chunk[cid]:
			var w: int = int((st["mask_run_worlds"] as Array)[ri])
			if w == MASK_BOTH:
				continue
			for c in (st["tall_platform_runs"] as Array)[ri]:
				if c.x >= x0 and c.x < x1 and c.y >= y0 and c.y < y1 and fg[c.y - y0][c.x - x0] == 7:
					mask[c.y - y0][c.x - x0] = w
	var veins_by_chunk: Dictionary = st["mask_veins_by_chunk"]
	if veins_by_chunk.has(cid):
		for vi in veins_by_chunk[cid]:
			var w2: int = int((st["mask_vein_worlds"] as Array)[vi])
			for c in (st["amber_veins"] as Array)[vi]:
				if c.x >= x0 and c.x < x1 and c.y >= y0 and c.y < y1 and fg[c.y - y0][c.x - x0] == 5:
					mask[c.y - y0][c.x - x0] = w2
	if exit_cell.x >= x0 and exit_cell.x < x1 and exit_cell.y >= y0 and exit_cell.y < y1:
		mask[exit_cell.y - y0][exit_cell.x - x0] = MASK_VOID
	return {"fg": fg, "wall": wall, "mask": mask, "rect": [x0, y0, x1, y1]}

# --- FULL WORLD (assembled from chunks) ---------------------------------
# generate(seed) returns the identical dict the old generate() did:
# fg / wall / world_mask as nested Arrays plus rooms, spawn, exit,
# ore/coal/wood, rooms_reached, connected, legs, boss_arena,
# arena_reached. main.gd is untouched.
static func generate(seed: int) -> Dictionary:
	var st := generate_structure(seed)
	var fg: Array = []
	var wall: Array = []
	var world_mask: Array = []
	for _y in range(H):
		var fr: Array = []
		fr.resize(W)
		fr.fill(0)
		var wr: Array = []
		wr.resize(W)
		wr.fill(0)
		var mr: Array = []
		mr.resize(W)
		mr.fill(MASK_BOTH)
		fg.append(fr)
		wall.append(wr)
		world_mask.append(mr)
	for cy in range(gen_chunk_rows()):
		for cx in range(gen_chunk_cols()):
			var ch := generate_chunk(st, cx, cy)
			var r: Array = ch["rect"]
			var x0: int = r[0]
			var y0: int = r[1]
			var cfg: Array = ch["fg"]
			var cwall: Array = ch["wall"]
			var cmask: Array = ch["mask"]
			for ly in range(cfg.size()):
				for lx in range((cfg[ly] as Array).size()):
					fg[y0 + ly][x0 + lx] = int((cfg[ly] as Array)[lx])
					wall[y0 + ly][x0 + lx] = int((cwall[ly] as Array)[lx])
					world_mask[y0 + ly][x0 + lx] = int((cmask[ly] as Array)[lx])
	return {"fg": fg, "wall": wall, "rooms": st["rooms"], "spawn": st["spawn"],
		"exit": st["exit"], "ore": st["ore"], "coal": st["coal"], "wood": st["wood"],
		"rooms_total": st["rooms_total"],
		"rooms_reached": st["rooms_reached"], "connected": st["connected"], "legs": st["legs"],
		"boss_arena": st["boss_arena"],
		"arena_reached": st["arena_reached"], "world_mask": world_mask}
