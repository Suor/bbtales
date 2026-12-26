// mode: campaign seed=bbtest-battle fresh=1

// The game's own bug. A zombie dying where neither its tile, nor the ones around, nor its killer's
// have room for a corpse gets its resurrection scheduled all the same, with a null tile.

// A tile of the map's middle, all empty around
local function clearing() {
    local free = @(_tile) _tile.IsEmpty && !_tile.IsCorpseSpawned;
    for (local x = 8; x < 24; x++)
        for (local y = 8; y < 24; y++) {
            local tile = ::Tactical.getTileSquare(x, y), ok = free(tile);
            for (local d = 0; ok && d < 6; d++)
                ok = tile.hasNextTile(d) && free(tile.getNextTile(d));
            if (ok) return tile;
        }
}
// Returns whether there was room for the corpse
local function die(_tile, _chance) {
    local faction = ::Tales.hostiles()[0].getFaction();
    local z = ::Tales.spawn("scripts/entity/tactical/enemies/zombie", _tile, faction);
    z.m.ResurrectionChance = _chance;
    local room = z.findTileToSpawnCorpse(null) != null;
    z.kill();
    return room;
}
local function currentRound() { return ::Tactical.TurnSequenceBar.getCurrentRound(); }

local function scenario(t, _crowded) {
    ::Tales.toughen(null, true);
    local out = t.state.out <- {later = [], zombies = 0};
    return t.battle({entities = ::Tales.thugs(2, 3), maxFrames = 20000, enemyRetreat = "chase",
        player = ::Tales.scripted(function (t) {
            local out = t.state.out, tile = clearing(), start = currentRound();
            out.start <- start;
            if (_crowded) {
                for (local d = 0; d < 6; d++) die(tile.getNextTile(d), 0);
                die(tile, 0);
            }
            out.room <- die(tile, 100);
            // The rest of what is scheduled for the same rounds
            foreach (r in [1, 2])
                ::Time.scheduleEvent(::TimeUnit.Rounds, r,
                    @(_tag) out.later.push(currentRound() - start), null);
        }, @() ::Tales.hostiles()[0], function (t) {
            local out = t.state.out;
            local n = ::Tales.hostiles().filter(@(_, e) ::isKindOf(e, "zombie")).len();
            out.zombies = ::Math.max(out.zombies, n);
            return currentRound() >= out.start + 3;
        })});
}

test("a zombie with no room for its corpse throws instead of rising", function (t) {
    t.expectErrors("the index 'IsCorpseSpawned' does not exist");
    yield scenario(t, true);
    local out = t.state.out;
    t.eq([out.room, out.zombies], [false, 0], "room for the corpse, zombies risen");
    t.eq(out.later, [1, 2], "other events, by round");
});

test("a zombie with room for its corpse rises", function (t) {
    yield scenario(t, false);
    local out = t.state.out;
    t.eq([out.room, out.zombies], [true, 1], "room for the corpse, zombies risen");
});
