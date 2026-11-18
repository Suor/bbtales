// mode: campaign
// mods: mod_elite_few mod_hooks stdlib@dev
// What ::Tales.recruit relies on (README, Engine issues): legacy mod_hooks runs mods_hookNewObject hooks (Elite Few's
// master's 4th talent) in create() of the rosters World.getRoster/getPlayerRoster return, not World.createRoster's;
// getRoster of a missing id raises in the original.
beforeCampaign(function () {
    ::getModSetting("mod_elite_few", "selectMode").set("all");
});
test("paths", function (t) {
    local talents = function (b) { local n = 0; foreach (x in b.m.Talents) if (x > 0) n++; return n; };
    local master = function (b) { return [b.getSkills().hasSkill("trait.master"), talents(b)]; };
    local id = 9990, made = ::World.createRoster(id);
    local a = made.create("scripts/entity/tactical/player");
    a.setStartValuesEx(["farmhand_background"]);
    local b = ::World.getRoster(id).create("scripts/entity/tactical/player");
    b.setStartValuesEx(["farmhand_background"]);
    local c = ::World.getPlayerRoster().create("scripts/entity/tactical/player");
    c.setStartValuesEx(["farmhand_background"]);
    t.eq([master(a), master(b), master(c)], [[true, 3], [true, 4], [true, 4]], "createRoster, getRoster, getPlayerRoster");
    t.eq(made == ::World.getRoster(id), false, "createRoster's is getRoster's");
    local missing = null;
    try { missing = ::World.getRoster(9991) == null ? "null" : "a roster"; } catch (e) { missing = "raised"; }
    // The engine answers through mod_hooks' wrapper.
    t.eq(missing, t.env == "game" ? "raised" : "a roster", "getRoster(missing)");
    t.eq(master(::Tales.recruit()), [true, 4], "Tales.recruit");
});
