// Test-only: hot vanilla functions rewritten to the same results for less, for mass battle runs.
// WeakTableRef is locked once it has an instance, so its _get goes first.
::WeakTableRef._get <- function (_index) {
    local t = this.WeakTable;
    if (t == null) throw null;
    local r = t[_index];
    return typeof r == "function" ? r.bindenv(t) : r;
};
local mod = ::Hooks.register("mod_fast_battle", "1.0.0", "Fast battles (bbtales)");
mod.queue(">mod_msu", ">mod_autopilot_new", ">mod_reforged", function () {
    // Checked every frame. A faction still hostile, its first entity a combatant, and a player's
    // man on the map mean the battle goes on, as the full pass over all factions would find.
    mod.hook("scripts/entity/tactical/tactical_entity_manager", function (q) {
        q.m.HostileFaction <- null;
        local function goesOn(_all, _i, _factions) {
            local all = _all[_i];
            return all.len() > 0 && !all[0].isNonCombatant() && !_factions.isAlliedWithPlayer(_i);
        }
        q.checkCombatFinished = @(__original) function (_forceFinish = false) {
            local m = this.m;
            if (_forceFinish || m.IsCombatFinished || m.Busy || ::Tactical.State.isScenarioMode()
                    || m.Instances[::Const.Faction.Player].len() == 0)
                return __original(_forceFinish);
            local factions = ::World.FactionManager, i = m.HostileFaction, all = m.Instances;
            if (i != null && goesOn(all, i, factions)) return;
            m.HostileFaction = null;
            local n = factions.getFactions().len();
            for (i = ::Const.Faction.Player + 2; i < n; i++) {
                if (!goesOn(all, i, factions)) continue;
                m.HostileFaction = i;
                return;
            }
            return __original(_forceFinish);
        }
    });
    // The AI asks it hundreds of times a frame, for the same few factions.
    mod.hook("scripts/factions/faction_manager", function (q) {
        q.m.AlliedAt <- -1;
        q.m.AlliedOf <- null;
        q.getAlliedFactions = @(__original) function (_f) {
            local factions = this.m.Factions;
            if (factions[_f] != null) return __original(_f);
            local frame = ::Time.getFrame(), known = this.m.AlliedOf;
            if (this.m.AlliedAt != frame) {
                this.m.AlliedAt = frame;
                known = this.m.AlliedOf = {};
            }
            if (_f in known) return clone known[_f];
            local allies = [1, 2], player = _f == 1 || _f == 2;
            foreach (i, f in factions) {
                if (f == null) continue;
                local m = f.m;
                if (!(player && m.IsTemporaryEnemy) && m.Allies.find(_f) != null) allies.push(i);
            }
            known[_f] <- clone allies;
            return allies;
        }
    });
    // Linear searches called the most: a skill's own fields for its getters.
    mod.hook("scripts/skills/skill_container", function (q) {
        q.hasSkill = @(__original) function (_skillOrID) {
            if (typeof _skillOrID != "string") return __original(_skillOrID);
            foreach (skill in this.m.Skills) {
                local m = skill.m;
                if (m.ID == _skillOrID && !m.IsGarbage) return true;
            }
            return false;
        }
        q.getSkillByID = @() function (_id) {
            foreach (skill in this.m.Skills) {
                local m = skill.m;
                if (m.ID == _id && !m.IsGarbage) return skill;
            }
            return null;
        }
    });
});
