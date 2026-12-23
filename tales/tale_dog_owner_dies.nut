// mode: campaign seed=bbtest-battle fresh=1
// matrix: vanilla, legends
// mods: stdlib@dev
//       legends: mod_legends==20.0.10

// The game's own bug. Ending a turn runs the bro's onTurnEnd(), then drops the first in the turn
// bar, taken for him. If he bleeds out in there, his dog is let out and put first, so the dog is
// dropped, the dead bro stays first and the bar is locked for good. Legends since 20.0.5 has its own
// insertEntity() against such freezes, but it goes by isTurnStarted(), false by onTurnEnd().
local function driver(seen) {
    return function () {
        if (!::Tales.inBattle() || ::Tactical.State.isBattleEnded()) return;
        local bar = ::Tactical.TurnSequenceBar, e = bar.getActiveEntity();
        if (!("queue" in seen)) {
            // the last one's death ends the round instead
            if (e == null || !e.isPlayerControlled() || bar.m.CurrentEntities.len() < 3) return;
            local items = e.getItems(), old = items.getItemAtSlot(::Const.ItemSlot.Accessory);
            if (old != null) items.unequip(old);
            local dog = ::Hooks.hasMod("mod_legends") ? "legend_warhound_item" : "warhound_item";
            items.equip(::new("scripts/items/accessory/" + dog));
            e.getSkills().add(::new("scripts/skills/effects/bleeding_effect"));
            e.getBaseProperties().SurviveWithInjuryChanceMult = 1000.0;
            e.setHitpoints(1);
            bar.initNextTurn();
            seen.queue <- bar.m.CurrentEntities.map(
                @(x) x.getName() + (x.isAlive() ? "" : " DEAD"));
            return;
        }
        if (e != null && e.getFaction() == ::Const.Faction.PlayerAnimals) seen.dogActs = true;
        if (seen.dogActs || ++seen.frames == 1500) {
            bar.m.IsLocked = false;  // or a hung battle never ends
            ::Tales.killAll();
        }
        else if (e != null && e.isPlayerControlled()) bar.initNextTurn();
    };
}

test("a dog let out by a bro bleeding out on his turn's end acts",
     {xfail = "the dog is dropped from the turn bar for its owner, the battle hangs"},
     function (t) {
    ::Tales.toughen(null, true);
    local seen = t.state.seen <- {frames = 0, dogActs = false};
    yield t.battle({entities = ::Tales.thugs(3), player = driver(seen), maxFrames = 6000});
    t.probe("turn bar", t.state.seen.queue);
    t.eq(t.state.seen.dogActs, true, "the dog acts");
});
