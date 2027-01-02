// mode: campaign seed=bbtest-battle fresh=1

// The game's own bug. A worn out weapon is dropped 300 ms after its last shot, while an aimed arrow
// leaves in 1000 ms and a stone of a sling in 500: nothing flies. A quick arrow is out in 100 ms.

local function farFrom(_tile) {
    for (local x = 2; x < 30; x++)
        for (local y = 2; y < 30; y++) {
            local tile = ::Tactical.getTileSquare(x, y);
            if (tile.IsEmpty && tile.getDistanceTo(_tile) == 4 && tile.Level == _tile.Level)
                return tile;
        }
}
local function bowOf(_bro) { return _bro.getItems().getItemAtSlot(::Const.ItemSlot.Mainhand); }

local function scenario(t, _weapon, _skill) {
    ::Tales.toughen(null, true);
    local out = t.state.out <- {shots = 0, bow = null, busy = null}, bro, tile, at;
    return t.battle({entities = ::Tales.thugs(1, 3), maxFrames = 20000, enemyRetreat = "chase",
        player = ::Tales.scripted([function () {
            bro = ::Tactical.TurnSequenceBar.getActiveEntity();
            tile = farFrom(bro.getTile());
            local faction = ::Tales.hostiles()[0].getFaction();
            ::Tales.spawn("scripts/entity/tactical/enemies/bandit_thug", tile, faction);
            ::Tales.equip(bro, "scripts/items/weapons/" + _weapon);
            ::Tales.equip(bro, "scripts/items/ammo/quiver_of_arrows");
            bowOf(bro).setCondition(1);
            local skill = bro.getSkills().getSkillByID(_skill);
            skill.attackEntity = function (...) { out.shots++; return true; };
            out.used <- skill.use(tile, true);
            at = ::Time.getVirtualTimeF();
        }, function () {
            if (::Time.getVirtualTimeF() < at + 2) return false;
            out.bow = bowOf(bro) != null;
            out.busy = bro.getSkills().isBusy();
        }], @() bro)});
}

test("the last aimed shot of a worn out bow is lost", function (t) {
    t.expectErrors("the index 'setBusy' does not exist");
    yield scenario(t, "hunting_bow", "actives.aimed_shot");
    local out = t.state.out;
    t.eq([out.used, out.bow, out.shots, out.busy], [true, false, 0, true], "used, bow, shots, busy");
});

test("the last stone of a worn out sling is lost", function (t) {
    t.expectErrors("the index 'setBusy' does not exist");
    yield scenario(t, "staff_sling", "actives.sling_stone");
    local out = t.state.out;
    t.eq([out.used, out.bow, out.shots, out.busy], [true, false, 0, true], "used, sling, shots, busy");
});

test("the last quick shot of a worn out bow flies", function (t) {
    yield scenario(t, "hunting_bow", "actives.quick_shot");
    local out = t.state.out;
    t.eq([out.used, out.bow, out.shots, out.busy], [true, false, 1, false], "used, bow, shots, busy");
});
