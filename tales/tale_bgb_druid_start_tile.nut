// mode: campaign seed=bbtest-battle fresh=1
// mods: backgroundBonuses@~/projects/bbm/3rdparty/BackgroundBonuses mod_backgrounds_and_events@dev mod_druid@dev stdlib@dev

// The druid keeps the tile he started his turn on. Read in the next battle before his first turn,
// it is some tile of the new map in the original, and an error on a strict engine.

test("a druid's second battle starts", function (t) {
    ::Tales.toughen();
    local druid = ::Tales.hireTough("hackflows/druid_background");
    t.state.druid <- druid;
    t.state.kept <- false;
    yield t.battle({entities = ::Tales.thugs(1), player = ::Tales.scripted([function () {
        local state = ::Tales.ctx().state;
        if (state.druid.getBackground().m.StartTile == null) {
            ::Tactical.TurnSequenceBar.initNextTurn();
            return false;
        }
        state.kept = true;
    }], @() null)});
    t.ok(t.state.kept, "his turn's tile is kept");
    t.eq(druid.getBackground().m.StartTile, null, "and forgotten after the battle");
    yield t.battle({entities = ::Tales.thugs(1), player = ::Tales.scripted([], @() null)});
    t.eq(t.result.survivors.enemies, 0, "won");
});
