// mode: campaign seed=bbtest-battle
// matrix: vanilla, reforged
// mods: !stdlib
//       reforged: mod_reforged==0.9.3

// The diagnostic variant of tale_rf_switchto_ranged.nut: probes each pick with the behavior scores and each
// SwitchTo.Ranged evaluation with the foes' distances and turns.
// An enemy bandit marksman, a bro next to him and two melee bros 3 tiles off; the company never moves. He draws his
// dagger on the adjacent bro, who is then removed: vanilla switches back to the bow and shoots, Reforged's
// ai_switchto_ranged hook zeroes the switch every turn while a melee foe could reach him in one.

local function battle(_t) {
    local st = _t.state;
    st.calls <- []; st.diag <- []; st.events <- []; st.ready <- false; st.over <- false;
    foreach (i, bro in _t.roster()) bro.setPlaceInFormation(i < 3 ? i : 18 + i);
    ::Tales.toughen(null, true);

    local function hook(_m) {
        local agent = _m.getAIAgent(), pick = agent.pickBehavior;
        agent.pickBehavior = function () {
            local scores = [];
            foreach (b in this.m.Behaviors)
                if (b.getScore() > 0 || b.getID() == ::Const.AI.Behavior.ID.SwitchToRanged)
                    scores.push(b.getName() + "=" + b.getScore());
            local ret = pick.call(this);
            local main = _m.getItems().getItemAtSlot(::Const.ItemSlot.Mainhand);
            st.calls.push(format("r%d ap%d %s: pick %s; %s", ::Time.getRound(), _m.getActionPoints(),
                main == null ? "-" : main.getID(), ret == null ? "-" : ret.getName(), ::Tales.join(", ", scores)));
            return ret;
        };
        local b = agent.getBehavior(::Const.AI.Behavior.ID.SwitchToRanged), orig = b.onEvaluate;
        b.onEvaluate = function (_entity) {
            local score = orig.call(this, _entity), foes = [];
            foreach (o in this.getAgent().getKnownOpponents()) {
                if (o.Actor.isNull()) continue;
                foes.push(format("d%d/t%s", _entity.getTile().getDistanceTo(o.Tile),
                    this.queryActorTurnsNearTarget(o.Actor, _entity.getTile(), _entity).Turns.tostring()));
            }
            local main = _entity.getItems().getItemAtSlot(::Const.ItemSlot.Mainhand);
            st.diag.push(format("r%d %s idealRange=%d score=%s foes [%s]", ::Time.getRound(), main.getID(),
                _entity.getIdealRange(), score.tostring(), ::Tales.join(" ", foes)));
            return score;
        };
    }

    local function arm(_m) {
        local items = _m.getItems();
        foreach (slot in [::Const.ItemSlot.Mainhand, ::Const.ItemSlot.Ammo]) {
            local it = items.getItemAtSlot(slot);
            if (it != null) items.unequip(it);
        }
        foreach (it in items.getAllItemsAtSlot(::Const.ItemSlot.Bag)) items.removeFromBag(it);
        items.equip(::new("scripts/items/ammo/quiver_of_arrows"));
        items.equip(::new("scripts/items/weapons/hunting_bow"));
        items.addToBag(::new("scripts/items/weapons/dagger"));
    }

    // [actor, tile] pairs: the marksman to the map's middle, a bro next to him, the rest 3 tiles off on his level
    local function spots(_m) {
        local home = ::Tales.freeTile({}), out = [[_m, home]], far = [];
        local bros = ::Tactical.Entities.getInstancesOfFaction(::Const.Faction.Player).filter(@(_, b) b.isAlive());
        for (local x = 0; x < 32; x++)
            for (local y = 0; y < 32; y++) {
                local tile = ::Tactical.getTileSquare(x, y);
                if (tile.IsEmpty && tile.Level == home.Level && tile.getDistanceTo(home) == 3) far.push(tile);
            }
        foreach (d in [0, 1, 2, 3, 4, 5])
            if (home.hasNextTile(d) && home.getNextTile(d).IsEmpty) { out.push([bros[0], home.getNextTile(d)]); break; }
        for (local i = 1, k = 0; i < bros.len(); i++, k += 4) out.push([bros[i], far[k]]);
        st.weak <- bros[0];
        st.home <- home;
        return out;
    }

    // Moves are animated outside code, so one teleport at a time, each waited for, during a player turn
    local player = function () {
        if (!::Tales.inBattle() || st.over) return;
        local ts = ::Tactical.State;
        if (ts.isBattleEnded() || ::LoadingScreen.isVisible()) return;
        local m = ::Tales.hostiles()[0], bar = ::Tactical.TurnSequenceBar, e = bar.getActiveEntity();
        local ready = e != null && e.isPlayerControlled() && e.isTurnStarted() && !ts.isInputLocked()
            && !::Time.hasEventScheduled(::TimeUnit.Virtual) && !bar.m.IsLocked;
        if (!st.ready) {
            if (!ready) return;
            if (!("moves" in st)) {
                st.m <- m;
                hook(m);
                arm(m);
                st.moves <- spots(m);
                st.i <- -1;
            }
            if (st.i >= 0 && st.moves[st.i][0].getTile().ID != st.moves[st.i][1].ID) return;
            if (++st.i < st.moves.len()) {
                ::Tactical.getNavigator().teleport(st.moves[st.i][0], st.moves[st.i][1], null, null, false);
                return;
            }
            st.ready = true;
            st.events.push("placed: " + ::Tales.join(" ", st.moves.map(@(mv) mv[0].getTile().getDistanceTo(st.home))));
        }
        if (::Time.getRound() > 6 || !st.m.isAlive()) { st.over = true; ::Tales.killAll(); return; }
        if (("weak" in st) && e != null && e.getID() != st.m.getID()) {
            local main = st.m.getItems().getItemAtSlot(::Const.ItemSlot.Mainhand);
            if (!main.isItemType(::Const.Items.ItemType.RangedWeapon)) {
                st.events.push(format("r%d %s in hand, the adjacent bro removed", ::Time.getRound(), main.getID()));
                local weak = st.weak;
                delete st.weak;
                if (weak.isAlive()) weak.kill(null, null, ::Const.FatalityType.None, true);
                return;
            }
        }
        if (ready) bar.onNextTurnButtonPressed();
    };
    return {entities = [::Tales.unit("BanditMarksman", "enemies/bandit_marksman")], player = player, maxFrames = 30000};
}

local function report(t) {
    foreach (i, e in t.state.events) t.probe("event" + i, e);
    foreach (i, c in t.state.calls) t.probe("pick" + i, c);
    foreach (i, d in t.state.diag) t.probe("switchto_ranged" + i, d);
    return t.state.calls.filter(@(_, c) c.find("pick SwitchTo.Ranged") != null).len();
}

local xfail = ::Tales.factor("reforged") ? {xfail = "Reforged's ai_switchto_ranged hook: a melee foe 1 turn off zeroes it"} : {};

test("draws the dagger on an adjacent foe, the foe gone: switches back to the bow", xfail, function (t) {
    // Reforged logs these on a teleport
    local restore = ::Tales.dropErrors("activeEntity null");
    yield t.battle(battle(t));
    restore();
    local switched = t.state.calls.filter(@(_, c) c.find("pick SwitchTo.Melee") != null).len();
    t.eq(switched > 0, true, "drew the dagger");
    t.eq(report(t) > 0, true, "switched back to the bow");
});
