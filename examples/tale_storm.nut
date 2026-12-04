// mode: campaign seed=bbtest-battle
// mods: mod_msu stdlib@dev

// Storming a lair runs the world's aftermath: the lair destroyed, its loot and the flags events and ambitions read.
test("storms a bandit lair",
     {needs = ["worldgen"]},
     function (t) {
    ::Tales.toughen(null, true);
    local lair = ::Tales.lair("Bandits"), stats = ::World.Statistics.getFlags();
    t.ok(lair != null, "a bandit lair");
    local name = lair.getName(), faction = lair.getFaction(), rep = ::World.Assets.getBusinessReputation();
    local before = t.roster().len();
    yield t.battle({location = lair});
    t.probe("result", t.result);
    t.eq([t.result.survivors.enemies, t.roster().len(), lair.isAlive()], [0, before, false], "[enemies left, bros, lair alive]");
    t.eq([stats.get("LastLocationDestroyedName"), stats.getAsInt("LastLocationDestroyedFaction"), stats.getAsInt("LastCombatResult")],
        [name, faction, 1], "[LastLocationDestroyedName, LastLocationDestroyedFaction, LastCombatResult]");
    t.eq(::World.Assets.getBusinessReputation() - rep, ::Const.World.Assets.ReputationOnVictoryVSLocation, "reputation for a location");
    t.ok(!::Tales.inBattle() && ::World.State.isVisible(), "back on the world map");
});
