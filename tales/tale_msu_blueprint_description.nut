// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_msu@../../3rdparty/msu

test("a blueprint's description has no item type prefix, the item's keeps it", function (t) {
    ::MSU.Mod.ModSettings.getSetting("ExpandedItemTooltips").set(true);
    local blueprint = ::new("scripts/crafting/blueprints/smoke_bomb_blueprint");
    local item = ::new("scripts/items/tools/smoke_bomb_item");
    local plain = item.m.Description;
    t.eq(blueprint.getDescription(), plain, "blueprint");
    t.eq(item.getDescription(), "[color=" + ::Const.UI.Color.NegativeValue + "]Tool[/color]\n\n" + plain, "item");
});
