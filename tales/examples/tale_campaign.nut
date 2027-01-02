// mode: campaign seed=bbtest-battle

beforeCampaign(function () {
    ::Tales.Campaign.companyName <- "Example Company";
});

test("roster names", function (t) {
    local names = [];
    foreach (bro in t.roster()) names.push(bro.getName() + " | " + bro.getTitle());
    t.probe("roster", names);
    t.eq(names.len(), 3, "early access company size");
    t.probe("company", ::World.Assets.getName());
});

test("a day passes", function (t) {
    local day = ::World.getTime().Days;
    yield t.days(1);
    t.eq(::World.getTime().Days, day + 1);
});
