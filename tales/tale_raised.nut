// mode: campaign
// One raised from the dead can't be attacked, nor do foes know him, till he has risen. Left to the drawing, that
// takes other time in the original than in the engine, or never ends off the screen, so bbtales has him up at once.

local function flatTile() {
    local size = ::Tactical.getMapSize(), S = ::Const.Direction.S;
    for (local x = 2; x < size.X - 2; x++) for (local y = 2; y < size.Y - 2; y++) {
        local tile = ::Tactical.getTileSquare(x, y);
        if (!tile.IsEmpty || !tile.IsVisibleForPlayer || !tile.hasNextTile(S)) continue;
        local south = tile.getNextTile(S);
        if (south.IsDiscovered && tile.Level <= south.Level) return tile;
    }
    return null;
}

// In the turn of the last of ours before a foe. A step: false is to be asked again
local function raise(_seen) {
    local bar = ::Tactical.TurnSequenceBar, all = bar.m.CurrentEntities;
    if (all.len() < 2 || all[1].isPlayerControlled()) {
        if (!bar.m.IsLocked) bar.onNextTurnButtonPressed();
        return false;
    }
    local strategy = all[1].getAIAgent().getStrategy(), compile = strategy.compileKnownOpponents;
    local e = ::Tales.spawn("scripts/entity/tactical/enemies/zombie", flatTile(), ::Const.Faction.PlayerAnimals);
    strategy.compileKnownOpponents <- function () {
        compile.call(this);
        if ("known" in _seen) return;
        _seen.known <- this.m.KnownOpponents.filter(@(_, o) o.Actor.getID() == e.getID()).len();
    }
    e.riseFromGround();
    _seen.attackable <- e.isAttackable();
    bar.onNextTurnButtonPressed();
}

local function scripted(_seen) { return ::Tales.scripted(@() raise(_seen)); }

test("one raised is known to the foe next to act", function (t) {
    local seen = t.state.seen <- {};
    yield t.battle({entities = [::Tales.unit("Zombie", "enemies/zombie")], faction = "Zombies",
        player = scripted(seen)});
    t.eq(seen, {attackable = true, known = 1});
});
