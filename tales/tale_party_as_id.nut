// mode: campaign seed=bbtest-battle fresh=1
// needs: worldgen

// Vanilla's warlord contract keeps the party itself where its ID belongs
// (UnitsSpawned.push(party)), as a few more contracts do. A save and the contract's update
// both read it as an ID.

local function start(t) {
    local house = null;
    foreach (f in ::World.FactionManager.getFactions())
        if (f != null && f.getType() == ::Const.FactionType.NobleHouse) { house = f; break; }
    local c = ::new("scripts/contracts/contracts/confront_warlord_contract");
    c.setFaction(house.getID());
    c.setHome(house.getSettlements()[0]);
    c.setOrigin(house.getSettlements()[0]);
    c.setEmployerID(house.getRandomCharacter().getID());
    ::World.Contracts.addContract(c);
    c.start();
    ::World.Contracts.setActiveContract(c);
    c.setState("Running");
    foreach (s in c.m.Screens) if (s.ID == "FinalConfrontation1") { s.Contract <- c; s.start(); }
    return c;
}

test("the warlord's contract saves and loads", function (t) {
    local c = start(t);
    t.eq(c.m.UnitsSpawned.len(), 1, "his party is kept");
    local id = c.m.Destination.getID();
    t.save("warlord");
    yield t.load("warlord");
    c = ::World.Contracts.getActiveContract();
    t.eq(c.getType(), "contract.confront_warlord", "the contract is there");
    t.probe("UnitsSpawned", c.m.UnitsSpawned);
    t.eq(c.m.Destination.getID(), id, "with its warlord");
});

test("the warlord's contract goes on", function (t) {
    local c = start(t);
    c.updateSpawnedUnits();
    t.eq(c.m.UnitsSpawned, [], "his party is forgotten");
    yield t.days(0.2, {quiet = true});
    t.ok(!c.m.Destination.isNull(), "he is still coming");
});
