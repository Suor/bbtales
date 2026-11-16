// mode: campaign

// Walks the natives from the root table, calling side-effect-free getters, and logs what they return as
// `NATIVES <tag> ...` rows for natives_json.py (README beside).

// `::type`, not `typeof`: a class answering _typeof (regexp) is still an instance.
::NP <- {
    MaxDepth = 4,
    Safe = {getroottable = 1, getconsttable = 1},
    Unsafe = ["Next", "Create", "Spawn", "Generate", "New", "Random"],
    // Getters that crash the game here; Music and Sound with sound off.
    Crash = {Music = 1, Sound = 1},
    // Tactical entities off the map (the world's rosters) crash on their natives.
    CrashIn = {world = {entity = 1}},
    // Natives every script object has: they don't make it native-backed.
    Plain = {["base"] = 1, self = 1, ["constructor"] = 1, weakref = 1},
    Names = {},
    Ctx = "",
    Seen = {},
    RootClass = {},

    out = function (_s) { ::logInfo("NATIVES " + ::NP.Ctx + " " + _s); },

    // The default delegate's, for instances whose _get answers getclass itself (Stash).
    GetClass = (class {})().getclass,
    classOf = @(_inst) ::NP.GetClass.call(_inst),

    isNative = @(_v) ::type(_v) == "function" && _v.getinfos().native,

    // Name and value of each native method an object answers: a table's delegate chain, an instance's class chain.
    natives = function (_obj) {
        local out = {}, t = ::type(_obj);
        local level = t == "instance" ? ::NP.classOf(_obj) : _obj;
        local guard = 0;
        while (level != null && guard++ < 16) {
            foreach (k, v in level)
                if (::NP.isNative(v) && !(k in out)) out[k] <- v;
            if (::type(level) == "class") level = level.getbase();
            else if (::type(level) == "table") level = level.getdelegate();
            else level = null;
        }
        return out;
    },

    // A table's native "class": the ClassName of its outermost delegate level holding natives, else null (no natives)
    // or the path.
    tableClass = function (_tbl, _path) {
        local d = _tbl, guard = 0;
        if (_tbl == ::getroottable() || _tbl == ::getconsttable()) return null;
        while (d != null && guard++ < 16) {
            foreach (k, v in d)
                if (::NP.isNative(v) && !(k in ::NP.Plain)) return ("ClassName" in d) ? d.ClassName : _path;
            d = d.getdelegate();
        }
        return null;
    },

    instanceClass = function (_inst, _path) {
        local c = ::NP.classOf(_inst);
        if (c in ::NP.RootClass) return ::NP.RootClass[c];
        local name = _path in ::NP.Names ? ::NP.Names[_path] : _path;
        ::NP.RootClass[c] <- name;
        return name;
    },

    hasNatives = function (_obj) {
        foreach (k, v in ::NP.natives(_obj))
            if (!(k in ::NP.Plain)) return true;
        return false;
    },

    // The kind of _v; explores what has natives.
    kind = function (_v, _path, _depth) {
        local t = ::type(_v);
        local name = null;
        if (t == "instance") name = ::NP.instanceClass(_v, _path);
        else if (t == "table") name = ::NP.tableClass(_v, _path);
        if (name == null) return t;
        ::NP.explore(_v, name, _path, _depth + 1, true);
        return t + ":" + name;
    },

    callable = function (_k, _f) {
        if (_k in ::NP.Safe) return true;
        local pc = _f.getinfos().paramscheck;
        if (pc != 1 && pc != -1) return false;
        local ok = false;
        foreach (p in ["get", "is", "has", "count"])
            if (_k.len() > p.len() && _k.slice(0, p.len()) == p) {
                local c = _k.slice(p.len(), p.len() + 1);
                ok = c == "_" || c.toupper() == c && c.tolower() != c;
            }
        if (!ok) return false;
        foreach (w in ::NP.Unsafe)
            if (_k.find(w) != null) return false;
        return true;
    },

    record = function (_owner, _name, _f, _obj, _depth, _isClass, _first) {
        local inf = _f.getinfos();
        local tc = "-";
        if (inf.typecheck != null) {
            tc = "";
            foreach (i, m in inf.typecheck) tc += (i > 0 ? "/" : "") + m;
        }
        local key = (_isClass ? "M " : "G ") + _owner + " " + _name;
        if (_first) ::NP.out(key + " " + inf.paramscheck + " " + tc);
        local crashIn = ::NP.Ctx in ::NP.CrashIn ? ::NP.CrashIn[::NP.Ctx] : {};
        if (::type(_obj) == "class" || _depth > ::NP.MaxDepth || (_owner in ::NP.Crash) || (_owner in crashIn)
            || !::NP.callable(_name, _f)) return;
        local path = _owner + "." + _name;
        local r;
        ::NP.out("T " + path);
        try {
            r = _f.call(_obj);
        } catch (e) {
            ::NP.out("E " + path + " " + e);
            return;
        }
        ::NP.result(key, path, r, _depth);
    },

    result = function (_key, _path, _r, _depth) {
        ::NP.out("R" + _key + " " + ::NP.kind(_r, _path, _depth));
        if (::type(_r) != "array") return;
        local kinds = {}, n = 0;
        foreach (i, el in _r) {
            if (i >= 200) break;
            local k = ::NP.kind(el, _path + "[]", _depth);
            if (!(k in kinds)) { kinds[k] <- 1; n++; }
        }
        foreach (k, _ in kinds) ::NP.out("A " + _path + " " + (n == 1 ? k : "*") + " " + _r.len());
        if (n == 0) ::NP.out("A " + _path + " - 0");
    },

    // Records a class's native methods once and calls its getters once per path reaching it: the first object may
    // be an empty roster.
    explore = function (_obj, _name, _path, _depth, _isClass) {
        local key = _name + "@" + _path;
        if (key in ::NP.Seen) return;
        ::NP.Seen[key] <- true;
        local first = !(_name in ::NP.Seen);
        ::NP.Seen[_name] <- true;
        if (first && _isClass) ::NP.out("C " + _name + " " + _path);
        local nat = ::NP.natives(_obj);
        local names = [];
        foreach (k, f in nat) names.push(k);
        names.sort();
        foreach (k in names) ::NP.record(_name, k, nat[k], _obj, _depth, _isClass, first);
    },

    // A function needing arguments, called with _args fed from what the game already has: a global's when _obj is
    // its name, else a method of _obj's class reached by _path.
    withArgs = function (_obj, _path, _name, _args) {
        local isClass = typeof _obj != "string";
        local owner = isClass ? ::NP.className(_obj, _path) : _obj;
        local self = isClass ? _obj : _obj == "" ? ::getroottable() : ::getroottable()[_obj];
        local path = owner == "" ? _name : owner + "." + _name;
        local all = [self];
        all.extend(_args);
        local r;
        ::NP.out("T " + path);
        try {
            r = self[_name].acall(all);
        } catch (e) {
            ::NP.out("E " + path + " " + e);
            return null;
        }
        ::NP.result((isClass ? "M " : "G ") + owner + " " + _name, path, r, 1);
        return r;
    },

    className = @(_obj, _path) ::type(_obj) == "instance" ? ::NP.instanceClass(_obj, _path) : ::NP.tableClass(_obj, _path),

    run = function (_ctx) {
        ::NP.Ctx = _ctx;
        ::NP.Seen = {};
        ::NP.RootClass = {};
        local root = ::getroottable();
        local names = [];
        foreach (k, v in root) names.push(k);
        names.sort();
        foreach (k in names) {
            local v = root[k];
            if (::type(v) == "class") ::NP.RootClass[v] <- k;
        }
        foreach (k in names) {
            local v = root[k], t = ::type(v);
            if (k == "NP" || k == "Const") continue;
            if (::NP.isNative(v)) ::NP.record("", k, v, root, 0, false, true);
            else if (t == "class" && ::NP.natives(v).len() > 0) ::NP.explore(v, k, k, 0, true);
            else if ((t == "table" || t == "instance") && ::NP.hasNatives(v)) {
                ::NP.explore(v, k, k, 0, false);
                if (t == "instance") ::NP.out("C " + ::NP.instanceClass(v, k) + " " + k);
            }
        }
        ::NP.argCalls();
        ::NP.out("DONE");
    },

    argCalls = function () {
        local A = ::NP.withArgs;
        local v = ::createVec(1.0, 2.0);
        foreach (f, args in {abs = [-1], fabs = [-1.0], floor = [1.5], ceil = [1.5], sqrt = [4.0], pow = [2.0, 3.0],
                sin = [0.5], cos = [0.5], tan = [0.5], asin = [0.5], acos = [0.5], atan = [0.5], atan2 = [1.0, 1.0],
                exp = [1.0], log = [2.0], log10 = [2.0], rand = [], format = ["%d", 1], split = ["a,b", ","],
                strip = [" a "], lstrip = [" a"], rstrip = ["a "], toHash = ["a"],
                createColor = ["#ffffff"], createColorRGB = [1, 1, 1], createColorWhite = [], createVec = [1.0, 2.0],
                getVecDistance = [v, v], getVecDir = [v, v], isFirstCharacter = ["abc", ["a"]],
                removeFromBeginningOfText = ["a", "abc"], type = [1], array = [2], hasDLC = ["Unhold"],
                doesBrushExist = ["bust_base_militia"], getstackinfos = [1], isKindOf = [::World.Assets, "asset_manager"]})
            A("", "", f, args);
        foreach (f, args in {abs = [-1], absf = [-1.0], ceil = [1.5], floor = [1.5], max = [1, 2], maxf = [1.0, 2.0],
                min = [1, 2], minf = [1.0, 2.0], pow = [2, 3], round = [1.5], rand = [1, 10]})
            A("Math", "", f, args);
        A("String", "", "contains", ["abc", "b"]);
        A("String", "", "replace", ["abc", "b", "x"]);
        A("String", "", "remove", ["abc", "b"]);
        A("Time", "", "hasEventScheduled", [::TimeUnit.Virtual]);
        local saves = A("PersistenceManager", "", "queryStorages", []);
        if (saves != null && saves.len() > 0) {
            A(saves[0], "PersistenceManager.queryStorages[]", "getInt", ["GroupName"]);
            A(saves[0], "PersistenceManager.queryStorages[]", "getString", ["GroupName"]);
            A(saves[0], "PersistenceManager.queryStorages[]", "getFloat", ["GroupName"]);
            A(saves[0], "PersistenceManager.queryStorages[]", "hasData", ["GroupName"]);
        }
        local re = ::regexp("a(b)");
        foreach (f, args in {match = ["ab"], search = ["ab"], capture = ["ab"], subexpcount = []})
            A(re, "regexp", f, args);

        local party = ::World.State.getPlayer();
        local wt = party.getTile();
        A("World", "", "getRoster", [::World.EntityManager.getSettlements()[0].getID()]);
        A("World", "", "getEntityByID", [party.getID()]);
        A("World", "", "getTile", [wt.X, wt.Y]);
        A("World", "", "getTileSquare", [wt.SquareCoords.X, wt.SquareCoords.Y]);
        A("World", "", "isValidTile", [wt.X, wt.Y]);
        A("World", "", "isValidTileSquare", [wt.SquareCoords.X, wt.SquareCoords.Y]);
        A("World", "", "getNumOfTilesWithType", [[::Const.World.TerrainType.Plains]]);
        A("World", "", "getAllEntitiesAtPos", [party.getPos(), 500.0]);
        A("World", "", "getAllEntitiesVisibleAtPos", [party.getPos(), 500.0]);
        local wc = A("World", "", "worldToTile", [party.getPos()]);
        if (wc != null) A("World", "", "tileToWorld", [wc]);
        local wn = null;
        for (local d = 0; d < 6 && wn == null; d++)
            if (A(wt, "World.getTile", "hasNextTile", [d])) wn = A(wt, "World.getTile", "getNextTile", [d]);
        if (wn != null)
            foreach (f in ["getDistanceTo", "getDirectionTo", "getDirection8To", "isSameTileAs", "getTileBetweenThisAnd"])
                A(wt, "World.getTile", f, [wn]);
        A(wt, "World.getTile", "getSurroundingTilesOfType", [wt.Type]);
        A(wt, "World.getTile", "getSurroundingTilesNotOfType", [wt.Type]);
        foreach (f in ["hasSprite", "getSprite", "getSpriteOffset"])
            A(party, "World.getPlayerEntity", f, ["body"]);
        foreach (f in ["hasLabel", "getLabel"])
            A(party, "World.getPlayerEntity", f, ["name"]);
        local town = ::World.EntityManager.getSettlements()[0];
        A(party, "World.getPlayerEntity", "getDistanceTo", [town]);
        A(party, "World.getPlayerEntity", "getDirectionTo", [town]);
        A(::World.getPlayerRoster(), "World.getPlayerRoster", "get", [0]);
        if (!::BBTales.inBattle()) return;

        local bro = ::World.getPlayerRoster().getAll()[0];
        local tile = bro.getTile();
        A("Tactical", "", "getEntityByID", [bro.getID()]);
        A("Tactical", "", "getTile", [tile.Coords]);
        A("Tactical", "", "getTileSquare", [tile.SquareCoords.X, tile.SquareCoords.Y]);
        A("Tactical", "", "isValidTile", [tile.X, tile.Y]);
        A("Tactical", "", "isValidTileSquare", [tile.SquareCoords.X, tile.SquareCoords.Y]);
        local tc = A("Tactical", "", "worldToTile", [bro.getPos()]);
        if (tc != null) A("Tactical", "", "tileToWorld", [tc]);
        local tn = null;
        for (local d = 0; d < 6 && tn == null; d++)
            if (A(tile, "Tactical.getTile", "hasNextTile", [d])) tn = A(tile, "Tactical.getTile", "getNextTile", [d]);
        if (tn != null)
            foreach (f in ["getDistanceTo", "getDirectionTo", "getDirection8To", "isSameTileAs", "getTileBetweenThisAnd"])
                A(tile, "Tactical.getTile", f, [tn]);
        A(tile, "Tactical.getTile", "hasLineOfSightTo", [tile, 1]);
        foreach (f in ["getZoneOfControlCount", "getZoneOfOccupationCount"])
            A(tile, "Tactical.getTile", f, [bro.getFaction()]);
        foreach (f in ["getZoneOfControlCountOtherThan", "getZoneOfOccupationCountOtherThan", "hasZoneOfControlOtherThan",
                "hasZoneOfOccupationOtherThan"])
            A(tile, "Tactical.getTile", f, [bro.getAlliedFactions()]);
        foreach (f in ["hasSprite", "getSprite", "getSpriteOffset"])
            A(bro, "World.getPlayerRoster.getAll[]", f, ["body"]);
    }
};

// Classes reached first by a path naming them badly.
::NP.Names["Tactical.getCasualtyRoster"] <- "Roster";
::NP.Names["World.getPlayerRoster"] <- "Roster";
::NP.Names["world_entity.getSprite"] <- "Sprite";
::NP.Names["entity.getSprite"] <- "Sprite";
::NP.Names["Sprite.getBrush"] <- "Brush";
::NP.Names["world_entity.getLabel"] <- "Label";

test("world", function (t) {
    ::NP.run("world");
});

test("battle", function (t) {
    yield t.battle({entities = ::BBT.thugs(1), maxFrames = 6000, player = ::BBT.scripted(function () {
        ::NP.run("battle");
        return true;
    }, function (t) { return t.roster()[0]; })});
});
