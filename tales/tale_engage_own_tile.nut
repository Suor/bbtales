// mode: campaign seed=bbtest-battle fresh=1

// The game's own bug. A melee AI that reaches this turn only a tile next to its own, by a detour as
// it's too steep to step there, cuts its path to nothing and reads tiles of the empty path's cost.

local function around(_tile, _dist) {
    local res = [];
    for (local x = 0; x < 32; x++)
        for (local y = 0; y < 32; y++) {
            local tile = ::Tactical.getTileSquare(x, y);
            if (tile.getDistanceTo(_tile) <= _dist) res.push(tile);
        }
    return res;
}

// The unit on a cliff 2 levels high, 2 steps by a ledge from the tile below it, the foe 3 tiles off
local function cliff(_unit, _foe) {
    local nav = ::Tactical.getNavigator(), home = null;
    for (local x = 8; home == null && x < 24; x++)
        for (local y = 8; home == null && y < 24; y++) {
            local tile = ::Tactical.getTileSquare(x, y);
            local other = around(tile, 3).filter(@(_, a) !a.IsEmpty || a.Type != tile.Type);
            if (other.len() == 0) home = tile;
        }
    foreach (a in around(home, 5)) a.Level = 0;
    local below = home.getNextTile(0), ledge = home.getNextTile(1);
    home.Level = 2;
    ledge.Level = 1;
    ledge.getNextTile(0).Level = 3;
    nav.teleport(_unit, home, null, null, false);
    nav.teleport(_foe, below.getNextTile(0).getNextTile(0), null, null, false);
    return {home = home, below = below, goal = below.getNextTile(0)};
}

// Leaves the unit only the AP to get below the cliff.
// Returns what the path costs, whole and clipped to nothing.
local function shorten(_unit, _at) {
    local nav = ::Tactical.getNavigator(), settings = nav.createSettings();
    settings.ActionPointCosts = _unit.getActionPointCosts();
    settings.FatigueCosts = _unit.getFatigueCosts();
    settings.ActionPointCostPerLevel = _unit.getLevelActionPointCost();
    settings.FatigueCostPerLevel = _unit.getLevelFatigueCost();
    settings.MaxLevelDifference = _unit.getMaxTraversibleLevels();
    settings.AlliedFactions = _unit.getAlliedFactions();
    settings.Faction = _unit.getFaction();
    local found = nav.findPath(_at.home, _at.goal, settings, 0), ap = 0, c = null;
    while (c == null || c.Tiles < 2 && ap < 20) c = nav.getCostForPath(_unit, settings, ++ap, 1000);
    _unit.getBaseProperties().ActionPoints = ap;
    _unit.getSkills().update();
    local out = [found, c.Tiles, c.IsComplete, c.End.isSameTileAs(_at.below)];
    nav.clipPathToDistance(_at.home, 0);
    c = nav.getCostForPath(_unit, settings, ap, 1000);
    foreach (k in ["Tiles", "First", "End", "LastBeforeEnd"]) out.push(c[k]);
    return out;
}

test("a melee AI whose path is cut to nothing throws, his turn never ends", function (t) {
    t.expectErrors("getCostForPath() called with no path calculated");
    t.expectErrors("the index 'hasNextTile' does not exist");
    t.expectErrors("resuming dead generator");
    ::Tales.toughen(null, true);
    local place = 18, out = t.state.out <- {frames = 0, turn = null, stuck = null};
    foreach (i, bro in t.roster()) if (i > 0) bro.setPlaceInFormation(place++);
    local play = t.state.play <- ::Tales.scripted([function (t) {
        // To act before the bro from the next round on: the last one to act may not wait
        ::Tales.hostiles()[0].getBaseProperties().Initiative = 300;
        ::Tactical.TurnSequenceBar.onNextTurnButtonPressed();
    }, function (t) {
        if (::Time.getRound() < 2) return false;
        local bro = ::Tactical.TurnSequenceBar.getActiveEntity(), thug = ::Tales.hostiles()[0];
        t.state.at <- cliff(thug, bro);
        thug.getAIAgent().getStrategy().isDefending <- @() false;
    }, ::Tales.wait(60), function (t) {
        t.state.out.costs <- shorten(::Tales.hostiles()[0], t.state.at);
    }]);
    yield t.battle({entities = ::Tales.thugs(1), maxFrames = 20000, player = function (t) {
        local e = ::Tactical.TurnSequenceBar.getActiveEntity(), out = t.state.out;
        local turn = [e == null ? null : e.getID(), ::Time.getRound()];
        out.frames = ::Tales.equal(turn, out.turn) ? out.frames + 1 : 0;
        out.turn = turn;
        if (out.stuck == null && out.frames > 600) out.stuck = e.getName();
        if (out.stuck != null || ::Time.getRound() > 5) ::Tales.killAll();
        else ::Tales.callWith(t.state.play, [t]);
    }});
    t.eq(out.costs, [true, 2, false, true, 0, 0, 0, 0],
         "found, tiles, complete, ends below; clipped: Tiles, First, End, LastBeforeEnd");
    t.eq(out.stuck, "Brigand Thug", "whose turn took over 10 s");
});
