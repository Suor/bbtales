// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_msu

// Fixed by https://github.com/MSUTeam/MSU/pull/520
test("a blueprint's description has no item type prefix, the item's keeps it", {xfail = "till MSU#520 is released"},
     function (t) {
    ::MSU.Mod.ModSettings.getSetting("ExpandedItemTooltips").set(true);
    local blueprint = ::new("scripts/crafting/blueprints/smoke_bomb_blueprint");
    local item = ::new("scripts/items/tools/smoke_bomb_item");
    local plain = item.m.Description;
    t.eq(blueprint.getDescription(), plain, "blueprint");
    t.eq(item.getDescription(), "[color=" + ::Const.UI.Color.NegativeValue + "]Tool[/color]\n\n" + plain, "item");
});
