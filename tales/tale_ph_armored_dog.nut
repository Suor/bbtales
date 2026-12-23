// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_pandoras_hobby@~/projects/bbm/3rdparty/pandoras_hobby mod_AC@dev mod_msu stdlib@dev

test("a dog in armor goes into Pandora's wolf recipe", function (t) {
    local stash = ::World.Assets.getStash();
    stash.add(::new("scripts/items/accessory/armored_wardog_item"));
    stash.add(::new("scripts/items/loot/growth_pearls_item"));
    local bp = ::new("scripts/crafting/blueprints/pandora/misc/ph_warwolf_01_blueprint");
    t.eq(bp.isCraftable(), true);
    bp.craft();
    t.eq(stash.getItemByID("accessory.armored_wardog"), null);
    t.eq(stash.getItemByID(::new("scripts/items/accessory/wolf_item").getID()) != null, true);
});

test("the wolf recipe is named after the dog in armor it eats", function (t) {
    local dog = ::new("scripts/items/accessory/armored_wardog_item");
    dog.setName("Мишка");
    ::World.Assets.getStash().add(dog);
    local bp = ::new("scripts/crafting/blueprints/pandora/misc/ph_warwolf_01_blueprint");
    t.eq(bp.getUIData().Name, "Мишка");
});
