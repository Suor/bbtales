// mode: campaign seed=bbtest-battle
// matrix: vanilla, reforged
// mods: !stdlib
//       reforged: mod_reforged==0.9.3

// An enemy bandit marksman next to one bro, two more bros 2 and 4 tiles off; the company never moves. He draws his
// dagger on the adjacent bro, who is then removed: vanilla switches back to the bow and shoots, Reforged's
// ai_switchto_ranged hook zeroes the switch every turn while a melee foe could reach him in one.

local function battle(t) {
    local bros = t.roster(), hands = t.state.hands <- [], st = {};
    foreach (i, bro in bros) bro.setPlaceInFormation(i * 3);
    ::Tales.toughen(null, true);
    local place = function () {
        local m = st.m <- ::Tales.hostiles()[0], items = m.getItems();
        foreach (it in items.getAllItemsAtSlot(::Const.ItemSlot.Bag)) items.removeFromBag(it);
        ::Tales.equip(m, "scripts/items/weapons/hunting_bow");
        ::Tales.equip(m, "scripts/items/ammo/quiver_of_arrows");
        items.addToBag(::new("scripts/items/weapons/dagger"));
        st.tile <- ::Tales.freeNear(bros[1]);
        ::Tactical.getNavigator().teleport(m, st.tile, null, null, false);
    };
    // A teleport animates outside code env
    local play = ::Tales.scripted([place, @() st.m.getTile().ID == st.tile.ID], @() null, @() ::Time.getRound() > 6);
    local player = function () {
        if (!("m" in st) || !st.m.isAlive()) return play();
        local main = st.m.getItems().getItemAtSlot(::Const.ItemSlot.Mainhand), id = main == null ? null : main.getID();
        if (hands.len() == 0 || hands.top() != id) hands.push(id);
        local e = ::Tactical.TurnSequenceBar.getActiveEntity();
        if (id == "weapon.dagger" && bros[1].isAlive() && e != null && e.isPlayerControlled())
            bros[1].kill(null, null, ::Const.FatalityType.None, true);
        play();
    };
    return {entities = [::Tales.unit("BanditMarksman", "enemies/bandit_marksman")], player = player};
}

local xfail = ::Tales.factor("reforged")
    ? {xfail = "Reforged's ai_switchto_ranged hook: a melee foe 1 turn off zeroes it"} : {};

test("draws the dagger on an adjacent foe, the foe gone: switches back to the bow", xfail, function (t) {
    local restore = ::Tales.dropErrors("activeEntity null");  // Reforged logs these on a teleport
    yield t.battle(battle(t));
    restore();
    local hands = t.state.hands;
    t.probe("hands", hands);
    t.eq(hands.len() > 1 ? hands[1] : null, "weapon.dagger", "drew the dagger");
    t.eq(hands.len() > 2 ? hands[2] : null, "weapon.hunting_bow", "switched back to the bow");
});
