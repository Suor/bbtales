// mode: campaign
// mods: mod_reforged==0.10.0 mod_reforged_assets==0.1.5
// The page asks a perk whether to show it as it redraws men, at its own times: Reforged's Soul Link drew for that, and
// those spawned next got other gear in the original than in the engine.

local function ask(_seen) {
    foreach (e in ::Tales.hostiles()) {
        local link = e.getSkills().getSkillByID("perk.rf_soul_link");
        if (link == null) continue;
        ::Tales.spawn("scripts/entity/tactical/enemies/zombie", ::Tales.freeNear(e), e.getFaction());
        local n = ::__rng.n;
        _seen.shown <- !link.isHidden();
        _seen.toShow <- ::__rng.n - n;
        _seen.linked <- link.getLink() != null;
        _seen.toLink <- ::__rng.n - n - _seen.toShow;
    }
}

local function battle(_seen) {
    return {entities = [::Tales.unit("Necromancer", "enemies/necromancer")], faction = "Zombies",
        player = ::Tales.scripted(@() ask(_seen))};
}

test("Soul Link asked whether it is shown doesn't move the battle's draws", function (t) {
    local seen = t.state.seen <- {};
    yield t.battle(battle(seen));
    t.eq(seen, {shown = true, toShow = 0, linked = true, toLink = 1});
});
