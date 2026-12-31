// mode: campaign
// The turn of one pushed to the queue's end, as one staggered is, passes to the next man at once, he may think; but
// begins as the page's turn bar has moved, in every env.

local function push(_seen) {
    local bar = ::Tactical.TurnSequenceBar, all = bar.m.CurrentEntities;
    if (all.len() < 3 || all[1].isPlayerControlled()) {
        if (!bar.m.IsLocked) bar.onNextTurnButtonPressed();
        return false;
    }
    local next = all[1], start = next.onTurnStart, from = ::Time.getVirtualTimeF();
    next.onTurnStart <- function () {
        if (!("wait" in _seen)) _seen.wait <- ::format("%.2f", ::Time.getVirtualTimeF() - from);
        start.call(this);
    }
    bar.pushEntityBack(all[0].getID());
    _seen.active <- bar.getActiveEntity().getID() == next.getID();
}

local function pushing(_seen) {
    return ::Tales.scripted(@() push(_seen), @() ::Tales.hostiles()[0], @() "wait" in _seen);
}

test("the next man's turn begins a slide of the bar after a push back", function (t) {
    local seen = t.state.seen <- {};
    ::Tales.toughen(null, true);
    local zombie = ::Tales.unit("Zombie", "enemies/zombie");
    yield t.battle({entities = [zombie, clone zombie], faction = "Zombies",
        player = pushing(seen)});
    t.eq(seen, {active = true, wait = "0.29"});
});
