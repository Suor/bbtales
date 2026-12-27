// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_hardened mod_black_pyramid mod_hooks stdlib@dev
// allow-errors: failed to set function (handleMiss|getChance) in bb class scripts/skills/effects/hd_rebuke_effect
// include: lib/tp_smoke.nut

::TPSmoke.register(test, ["mod_reforged", "mod_hardened", "mod_undead_curse"]);
