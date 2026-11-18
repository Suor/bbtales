// mode: campaign fresh=1
// mods: mod_modern_hooks mod_msu
// ::Tales.recruit in tests separated by fresh=1 reloads: the original hung in create() on a roster id an earlier
// test had made.
test("first", function (t) { t.eq(::Tales.recruit().getBackground().getID(), "background.farmhand"); });
test("second, after a reload", function (t) { t.eq(::Tales.recruit().getBackground().getID(), "background.farmhand"); });
test("third, after a reload", function (t) { t.eq(::Tales.recruit().getBackground().getID(), "background.farmhand"); });
