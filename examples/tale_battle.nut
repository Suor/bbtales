// mode: campaign seed=bbtest-battle
// mods: mod_msu stdlib@dev

// Sturdier company, so the result doesn't hinge on the roll. The AI flees on low morale,
// hence the resolve.
::BBTales.toughen <- function () {
    foreach (bro in ::World.getPlayerRoster().getAll()) {
        local b = bro.getBaseProperties();
        b.Hitpoints += 300; b.MeleeDefense += 30; b.MeleeSkill += 30; b.Bravery += 200;
        bro.getSkills().update();
        bro.setHitpoints(bro.getHitpointsMax());
    }
}

test("bandits, AI plays both sides", function (t) {
    ::BBTales.toughen()
    local before = t.roster().len();
    yield t.battle({spawn = "BanditRaiders", resources = 60});
    t.probe("result", t.result.result);
    t.eq(t.result.survivors.enemies, 0, "company wins");
    t.eq(t.roster().len(), before, "nobody died");
    t.ok(!::BBTales.inBattle() && ::World.State.isVisible(), "back on the world map");
    t.probe("battle frames", t.result.frames);
});

test("explicit entities", function (t) {
    ::BBTales.toughen();
    local thug = {ID = ::Const.EntityType.BanditThug, Variant = 0, Row = 0,
                  Script = "scripts/entity/tactical/enemies/bandit_thug"};
    yield t.battle({entities = [thug, clone thug], terrain = "tactical.steppe"});
    t.probe("result", t.result);
    t.eq(t.result.survivors.enemies, 0, "both thugs dead");
});

test("scripted player plays the company", function (t) {
    ::BBTales.toughen();
    ::__botPrefer = [];
    yield t.battle({spawn = "BanditRaiders", resources = 40, player = ::__botTick});
    t.probe("result", t.result);
    t.eq(t.result.survivors.enemies, 0, "company wins");
});

// A test that ends mid-battle (a timeout, an error) leaves it with it: the next starts on the world map.
test("ends mid-battle", function (t) {
    ::CT.startBattle({Entities = [{ID = ::Const.EntityType.BanditThug, Variant = 0, Row = 0,
                                   Script = "scripts/entity/tactical/enemies/bandit_thug"}]});
}, {needs = ["ct"]});

test("the last test's battle is gone", function (t) {
    t.ok(!::BBTales.inBattle() && ::World.State.isVisible(), "on the world map");
}, {needs = ["ct"]});
