// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_pandoras_hobby@~/projects/bbm/3rdparty/pandoras_hobby mod_reforged@~/projects/bbm/3rdparty/reforged_russian stdlib@dev

test("a champion's venom on a brother without Hardened", function (t) {
    local bro = ::World.getPlayerRoster().getAll()[0];
    bro.getSkills().add(::new("scripts/skills/effects/ph_champ_venom_effect"));
    t.eq(bro.getSkills().hasSkill("effects.ph_champ_venom"), true);
});
