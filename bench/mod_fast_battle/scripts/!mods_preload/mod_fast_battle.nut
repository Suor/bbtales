// Test-only: hot vanilla functions rewritten to the same results for less, for mass battle runs.
// WeakTableRef is locked once it has an instance, so its _get goes first.
::WeakTableRef._get <- function (_index) {
    local t = this.WeakTable;
    if (t == null) throw null;
    local r = t[_index];
    return typeof r == "function" ? r.bindenv(t) : r;
};
// The engine reads through the wrappers itself then, unless it's an older one.
local weakGet = "__weakGet" in getroottable() ? ::__weakGet : @(_class) null;
weakGet(::WeakTableRef);
local findHeld = "__findHeld" in getroottable() ? ::__findHeld
    : function (_array, _holder, _key, _value, _gone) {
        foreach (element in _array) {
            local held = element[_holder];
            if (held[_key] == _value && !held[_gone]) return element;
        }
        return null;
    };
local tile = ::TacticalTile, tileGets = tile.__getTable, native = {}, nativeGets = {};
foreach (name in ["getEntity", "getZoneOfControlCount", "getZoneOfControlCountOtherThan",
                  "hasZoneOfControlOtherThan"]) native[name] <- tile[name];
foreach (name in ["IsEmpty", "IsOccupiedByActor"]) nativeGets[name] <- tileGets[name];
local mod = ::Hooks.register("mod_fast_battle", "1.0.0", "Fast battles (bbtales)");
mod.queue(">mod_msu", ">mod_autopilot_new", ">mod_reforged", function () {
    if ("ActorRef" in getroottable()) weakGet(::ActorRef);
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
        q.m.PairsAt <- -1;
        q.m.Pairs <- null;
        q.isAllied = @(__original) function (_f1, _f2) {
            local frame = ::Time.getFrame(), known = this.m.Pairs;
            if (this.m.PairsAt != frame) {
                this.m.PairsAt = frame;
                known = this.m.Pairs = {};
            }
            local pair = _f1 * 65536 + _f2;
            if (pair in known) return known[pair];
            local allied = __original(_f1, _f2);
            known[pair] <- allied;
            return allied;
        }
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
    local idle = {};
    local vanilla = "scripts/skills/skill.nut", empty = {
        onAnySkillUsed = vanilla, onBeingAttacked = vanilla, onBeforeDamageReceived = vanilla,
        getQueryTargetValueMult = "mod_modular_vanilla/hooks/skills/skill.nut"
    };
    // Of a function, by the skill's class: is it the base's one, which does nothing.
    local idleOf = function (_function) {
        if (!(_function in idle)) idle[_function] <- {};
        return idle[_function];
    }
    local isIdle = @(_skill, _function) _function in empty
        && _skill[_function].getinfos().src == empty[_function];
    // Linear searches called the most: a skill's own fields for its getters.
    mod.hook("scripts/skills/skill_container", function (q) {
        q.m.Updates <- 0;
        q.update = @(__original) function () {
            this.m.Updates++;
            __original();
        }
        q.hasSkill = @(__original) function (_skillOrID) {
            if (typeof _skillOrID != "string") return __original(_skillOrID);
            return findHeld(this.m.Skills, "m", "ID", _skillOrID, "IsGarbage") != null;
        }
        // Fields first, of getters nobody overrides, then what the mods do.
        q.getAttackOfOpportunity = @() function () {
            local ret = null, ap = 999;
            foreach (skill in this.m.Skills) {
                local m = skill.m;
                if (!m.IsActive || !m.IsAttack || m.IsRanged || !m.IsUsable || m.MinRange > 1
                        || !skill.isTargeted() || skill.isIgnoredAsAOO() || !skill.isUsable())
                    continue;
                local cost = skill.getActionPointCost();
                if (cost <= ap) {
                    ret = skill;
                    ap = cost;
                }
            }
            return ret;
        }
        // MSU asks every skill, most have the empty function of vanilla's base class.
        if ("MSU" in getroottable()) q.buildProperties = @() function (_function, _argsArray) {
            _argsArray.insert(0, null);
            _argsArray.push(this.m.Actor.getCurrentProperties().getClone());
            local wasUpdating = this.m.IsUpdating;
            this.m.IsUpdating = true;
            local classes = idleOf(_function);
            foreach (skill in this.m.Skills) {
                local name = skill.ClassNameHash;
                if (!(name in classes)) classes[name] <- isIdle(skill, _function);
                if (classes[name]) continue;
                _argsArray[0] = skill;
                skill[_function].acall(_argsArray);
            }
            this.m.IsUpdating = wasUpdating;
            return _argsArray[_argsArray.len() - 1];
        }
        if ("ModularVanilla" in getroottable())
            q.getQueryTargetValueMult = @() function (_entity, _target, _skill) {
                local ret = 1.0, wasUpdating = this.m.IsUpdating;
                local classes = idleOf("getQueryTargetValueMult");
                this.m.IsUpdating = true;
                foreach (skill in this.m.Skills) {
                    local name = skill.ClassNameHash;
                    if (!(name in classes))
                        classes[name] <- isIdle(skill, "getQueryTargetValueMult");
                    if (classes[name] || skill.isGarbage()) continue;
                    ret *= skill.getQueryTargetValueMult(_entity, _target, _skill);
                }
                this.m.IsUpdating = wasUpdating;
                return ret;
            }
        q.getSkillByID = @() function (_id) {
            return findHeld(this.m.Skills, "m", "ID", _id, "IsGarbage");
        }
    });
    // The bars and icons over a man, where nobody sees them.
    mod.hook("scripts/entity/tactical/actor", function (q) {
        q.updateOverlay = @(__original) function () {
            if (::__Tales.drawsAll()) __original();
        }
    });
    // A switch over a hundred constants.
    local factionOf = ::Const.EntityType.getDefaultFaction, factions = {};
    ::Const.EntityType.getDefaultFaction = function (_id) {
        if (_id in factions) return factions[_id];
        local faction = factionOf(_id);
        factions[_id] <- faction;
        return faction;
    }
    // Reforged's tiles look for a movement previewed under the mouse, nobody does that here.
    local ofReforged = function (_f) {
        local infos = _f.getinfos();
        return !infos.native && infos.src.find("mod_reforged/hooks/native/") != null;
    }
    foreach (name, f in native) if (ofReforged(tile[name])) tile[name] <- f;
    foreach (name, f in nativeGets) if (ofReforged(tileGets[name])) tileGets[name] <- f;
    // Reforged looks for Long Reach among the enemies two tiles away, after all it asks of them.
    if ("Reforged" in getroottable()) {
        local reaching = null;
        mod.hook("scripts/entity/tactical/actor", function (q) {
            q.getSurroundedCount = @(__original) function () {
                reaching = ::Time.getFrame();
                local count = __original();
                reaching = null;
                return count;
            }
        });
        mod.hook("scripts/entity/tactical/tactical_entity_manager", function (q) {
            q.getHostileActors = @(__original) function (_f, _tile = null, _far = null, _at = 0) {
                if (reaching != ::Time.getFrame() || _tile == null || _far != 2)
                    return __original(_f, _tile, _far, _at);
                local ret = [];
                foreach (faction in this.m.Instances) foreach (actor in faction) {
                    if (actor.isPlacedOnMap() && _tile.getDistanceTo(actor.getTile()) == 2
                            && actor.getSkills().getSkillByID("perk.rf_long_reach") != null
                            && !actor.isAlliedWith(_f))
                        ret.push(actor);
                }
                return ret;
            }
        });
    }
    // Reforged runs all the traits' onUpdate for it each time Nimble is asked if it's hidden. It
    // changes with the traits, injuries and base properties: all of them update the container.
    if ("Reforged" in getroottable()) mod.hook("scripts/skills/perks/perk_nimble", function (q) {
        q.m.ThresholdAt <- -1;
        q.m.Threshold <- 0;
        q.getStaminaModifierThreshold = @(__original) function () {
            local updates = this.getContainer().m.Updates;
            if (this.m.ThresholdAt != updates) {
                this.m.Threshold = __original();
                this.m.ThresholdAt = updates;
            }
            return this.m.Threshold;
        }
    });
});
