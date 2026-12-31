// mode: campaign seed=bbtest-battle
// Whom t.battle({enemyAttacks}) tells the game and the enemy's AI to have attacked.
foreach (attacks in [false, true]) {
    local enemyAttacks = attacks;
    test("enemyAttacks = " + enemyAttacks, function (t) {
        yield t.battle({entities = ::Tales.thugs(2), enemyAttacks = enemyAttacks, player = function (t) {
            if (!("seen" in t.state)) {
                local enemy = ::Tactical.Entities.getInstancesOfFaction(
                    ::World.FactionManager.getFactionOfType(::Const.FactionType.Bandits).getID())[0];
                t.state.seen <- [::Tactical.State.getStrategicProperties().IsPlayerInitiated,
                        enemy.getAIAgent().getStrategy().m.IsAttackingOnWorldmap];
            }
            ::Tales.killAll(::World.getPlayerRoster().getAll()[0]);
        }});
        t.eq(t.state.seen, [!enemyAttacks, enemyAttacks]);
    });
}
