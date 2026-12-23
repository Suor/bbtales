// mode: campaign seed=bbtest-battle fresh=1 snapshot=0

// A tile object kept past its battle, as mods keep an actor's tile in a skill: what reading it
// answers in the next battle.

local function read(tile) {
    return {Subtype = tile.Subtype, Type = tile.Type, Level = tile.Level, ID = tile.ID,
            x = tile.Coords.X, y = tile.Coords.Y, IsEmpty = tile.IsEmpty};
}

test("a tile of the last battle can be read in the next one", function (t) {
    ::Tales.toughen();
    yield t.battle({entities = ::Tales.thugs(1), terrain = "tactical.plains",
        player = ::Tales.scripted([function () {
            local state = ::Tales.ctx().state;
            state.tile <- ::Tactical.TurnSequenceBar.getActiveEntity().getTile();
            state.old <- read(state.tile);
        }], @() null)});
    t.probe("then", t.state.old);
    yield t.battle({entities = ::Tales.thugs(1), terrain = "tactical.snow",
        player = ::Tales.scripted([function () {
            local state = ::Tales.ctx().state;
            state.live <- read(::Tactical.getTile(state.old.x, state.old.y));
            ::logInfo("reading the stale tile");
            state.stale <- read(state.tile);
        }], @() null)});
    local state = t.state;
    t.probe("live tile at its place", state.live);
    t.probe("stale", "stale" in state ? state.stale : "raised");
    t.ok("stale" in state, "read without an error");
});
