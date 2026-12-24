// mode: campaign seed=bbtest-battle fresh=1
// matrix: legends-19, legends-20
// mods: stdlib@dev
//       19: mod_nggh_magic_concept[mnshdw]==3.0.0-beta.90 mod_legends~=19.4
//       20: mod_nggh_magic_concept==3.1.0 mod_legends
// include: lib/tp_smoke.nut

::TPSmoke.register(test, ["mod_legends", "mod_nggh_magic_concept"]);
