// mode: campaign
// One raised from the dead can't be attacked, nor do foes know him, till he has risen, a second later. The next man's
// turn begins sooner than that, a slide of the page's turn bar after the last one's end, in every env.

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
    local start = all[1].onTurnStart, from = ::Time.getVirtualTimeF();
    all[1].onTurnStart <- function () {
        if (!("wait" in _seen)) _seen.wait <- ::format("%.2f", ::Time.getVirtualTimeF() - from);
        start.call(this);
    }
    bar.onNextTurnButtonPressed();
}

local function scripted(_seen) { return ::Tales.scripted(@() raise(_seen)); }

test("the foe next to act begins before one raised is up", function (t) {
    local seen = t.state.seen <- {};
    yield t.battle({entities = [::Tales.unit("Zombie", "enemies/zombie")], faction = "Zombies",
        player = scripted(seen)});
    t.eq(seen, {attackable = false, known = 0, wait = "0.29"});
});

// One dies to rise as the next round starts; the wait from its start to its first turn
local function die(_seen) {
    local bar = ::Tactical.State.m.TacticalScreen.m.TurnSequenceBar, tile = flatTile();
    local round = bar.initNextRound, from = null;
    ::Tales.spawn("scripts/entity/tactical/enemies/zombie", tile, ::Const.Faction.PlayerAnimals).kill();
    ::Time.scheduleEvent(::TimeUnit.Rounds, 1, ::Tactical.Entities.resurrect, tile.Properties.get("Corpse"));
    bar.initNextRound <- function () {
        round.call(this);
        if (from != null) return;
        from = ::Time.getVirtualTimeF();
        local first = this.m.CurrentEntities[0], start = first.onTurnStart;
        first.onTurnStart <- function () {
            if (!("wait" in _seen)) _seen.wait <- ::format("%.2f", ::Time.getVirtualTimeF() - from);
            start.call(this);
        }
        // The page is this early when the round's first frame is long
        this.onEntityEntersFirstSlot(first.getID());
    }
}
local function dying(_seen) {
    return ::Tales.scripted(@() die(_seen), @() ::Tales.hostiles()[0], @() "wait" in _seen);
}

test("the first of a round begins as in play while one is to rise with it", function (t) {
    local seen = t.state.seen <- {};
    ::Tales.toughen(null, true);
    yield t.battle({entities = [::Tales.unit("Zombie", "enemies/zombie")], faction = "Zombies",
        player = dying(seen)});
    t.eq(seen, {wait = "0.54"});
});
