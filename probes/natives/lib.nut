// The natives walker of natives.nut and natives_writes.nut: NATIVES rows for natives_json.py (README beside).

// `::type`, not `typeof`: a class answering _typeof (regexp) is still an instance.
::NP <- {
    MaxDepth = 4,
    Safe = {getroottable = 1, getconsttable = 1, ["base"] = 1, self = 1},
    Unsafe = ["Create", "Spawn", "Generate", "New", "Random"],
    // Getters that crash the game, sound on or off (natives_sound.nut).
    Crash = {["Music.isPlaying"] = 1},
    // Tactical entities off the map (the world's rosters) and tiles out of battle (navigator settings keep one)
    // crash on their natives.
    OffBattle = {entity = 1, TacticalTile = 1},
    // Properties whose read crashes the game: a world tile's Properties (vanilla reads only tactical tiles').
    CrashProps = {["WorldTile.Properties"] = 1},
    // Navigators' last settings keep a tile from an earlier path: named, not explored (a stale tile crashes).
    Stale = {["TacticalNavigator.getLastSettings"] = 1, ["WorldNavigator.getLastSettings"] = 1},
    // A brush's ID and a label's HAlign crash it: only the properties vanilla reads.
    OnlyProps = {Brush = {Name = 1, TextureName = 1}, Label = {Color = 1, Text = 1, Visible = 1}},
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

    // A global table's natives the harness wrapped (bbtales.nut, the game's runner): logged as H rows, the original
    // put back for the walk when the game's runner kept it (::__Tales.GameNatives), restored after.
    Wrapped = [],
    unwrap = function (_tbl, _name) {
        local kept = "__Tales" in ::getroottable() && "GameNatives" in ::__Tales ? ::__Tales.GameNatives : {};
        foreach (k, v in _tbl) {
            if (::type(v) != "function" || v.getinfos().native) continue;
            local src = v.getinfos().src;
            if (src == null || ::regexp("(bbtales\\.nut|bbtales_runner\\.nut)$").search(src) == null) continue;
            local path = _name + "." + k;
            ::NP.out("H " + path + " " + (path in kept ? 1 : 0));
            if (path in kept) {
                ::NP.Wrapped.push([_tbl, k, v]);
                _tbl[k] = kept[path];
            }
        }
    },

    rewrap = function () {
        foreach (w in ::NP.Wrapped) w[0][w[1]] = w[2];
        ::NP.Wrapped = [];
    },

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
        local name = _path;
        foreach (suffix, n in ::NP.Names)
            if (_path.len() >= suffix.len() && _path.slice(_path.len() - suffix.len()) == suffix) name = n;
        ::NP.RootClass[c] <- name;
        return name;
    },

    hasNatives = function (_obj) {
        foreach (k, v in ::NP.natives(_obj))
            if (!(k in ::NP.Plain)) return true;
        return false;
    },

    // The kind of _v; explores what has natives.
    kind = function (_v, _path, _depth, _explore = true) {
        local t = ::type(_v);
        local name = null;
        if (t == "instance") name = ::NP.instanceClass(_v, _path);
        else if (t == "table") name = ::NP.tableClass(_v, _path);
        if (name == null) return t;
        if (_explore) ::NP.explore(_v, name, _path, _depth + 1, true);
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
        local crashIn = ::Tales.inBattle() ? {} : ::NP.OffBattle;
        if (::type(_obj) == "class" || _depth > ::NP.MaxDepth || (_owner + "." + _name in ::NP.Crash) || (_owner in crashIn)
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
        local crashIn = ::Tales.inBattle() ? {} : ::NP.OffBattle;
        if (_isClass && _depth <= ::NP.MaxDepth && !(_name in crashIn)) ::NP.props(_obj, _name, _path, _depth);
    },

    // Properties: an instance's are what its class's Sqrat __getTable/__setTable (and plain members) answer, a
    // native-backed table's its non-function slots. Script objects' tables (with a ClassName) are left out.
    props = function (_obj, _name, _path, _depth, _cls = null) {
        if (_cls == null) _cls = _name;
        local keys = {}, writable = {};
        if (::type(_obj) == "class") return;
        if (::type(_obj) == "instance") {
            local c = ::NP.classOf(_obj), guard = 0;
            while (c != null && guard++ < 16) {
                foreach (k, v in c)
                    if (::type(v) != "function" && k != "__getTable" && k != "__setTable") keys[k] <- 1;
                foreach (slot in ["__getTable", "__setTable"]) {
                    local t = null;
                    try { t = c[slot]; } catch (e) {}
                    if (::type(t) == "table")
                        foreach (k, _ in t) {
                            keys[k] <- 1;
                            if (slot == "__setTable") writable[k] <- 1;
                        }
                }
                c = c.getbase();
            }
        } else if (!("ClassName" in _obj)) {
            foreach (k, v in _obj)
                if (::type(v) != "function") { keys[k] <- 1; writable[k] <- 1; }
        }
        local names = [];
        foreach (k, _ in keys) names.push(k);
        names.sort();
        foreach (k in names) {
            local w = (k in writable) ? 1 : 0;
            if ((_cls + "." + k in ::NP.CrashProps) || (_cls in ::NP.OnlyProps) && !(k in ::NP.OnlyProps[_cls])) {
                ::NP.out("P " + _name + " " + k + " ? " + w + " -");
                continue;
            }
            local val;
            ::NP.out("T " + _name + "." + k);
            try {
                val = _obj[k];
            } catch (e) {
                ::NP.out("P " + _name + " " + k + " ? " + w + " -");
                continue;
            }
            ::NP.out("P " + _name + " " + k + " " + ::NP.kind(val, _path + "." + k, _depth, !(_cls in ::NP.Stale)) + " " + w + " " + ::NP.repr(val));
        }
    },

    repr = function (_v) {
        local t = ::type(_v);
        if (t == "string") return "\"" + (_v.len() > 40 ? _v.slice(0, 40) + "..." : _v) + "\"";
        if (t == "null") return "null";
        if (t == "integer" || t == "float" || t == "bool") return "" + _v;
        return "-";
    },

    // An object dumped whole, for comparing the envs where one gives an instance and the other a table.
    dump = function (_path, _obj) {
        if (_obj != null) ::NP.props(_obj, "@" + _path, _path, ::NP.MaxDepth, ::NP.className(_obj, _path));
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
            r = ::NP.original(path, self[_name]).acall(all);
        } catch (e) {
            ::NP.out("E " + path + " " + e);
            return null;
        }
        ::NP.result((isClass ? "M " : "G ") + owner + " " + _name, path, r, 1);
        return r;
    },

    // The native the harness wrapped, as the game's runner kept it, else _f.
    original = @(_path, _f) "__Tales" in ::getroottable() && "GameNatives" in ::__Tales && _path in ::__Tales.GameNatives ? ::__Tales.GameNatives[_path] : _f,

    className = @(_obj, _path) ::type(_obj) == "instance" ? ::NP.instanceClass(_obj, _path) : ::NP.tableClass(_obj, _path),

    begin = function (_ctx) {
        ::NP.Ctx = _ctx;
        ::NP.Seen = {};
        ::NP.RootClass = {};
        foreach (k, v in ::getroottable())
            if (::type(v) == "class") ::NP.RootClass[v] <- k;
    },

    run = function (_ctx) {
        ::NP.begin(_ctx);
        local root = ::getroottable();
        local names = [];
        foreach (k, v in root) names.push(k);
        names.sort();
        foreach (k in names) {
            local v = root[k], t = ::type(v);
            if (k == "NP" || k == "Const" || k == "__Tales") continue;
            if (::NP.isNative(v)) ::NP.record("", k, v, root, 0, false, true);
            else if (t == "class" && ::NP.natives(v).len() > 0) ::NP.explore(v, k, k, 0, true);
            else if ((t == "table" || t == "instance") && ::NP.hasNatives(v)) {
                if (t == "table") ::NP.unwrap(v, k);
                ::NP.explore(v, k, k, 0, false);
                if (t == "instance") ::NP.out("C " + ::NP.instanceClass(v, k) + " " + k);
            }
        }
        ::NP.rewrap();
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
        A("Math", "", "floor", [3]);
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
        A("Math", "", "getAngleTo", [::createVec(0.0, 0.0), ::createVec(1.0, 1.0)]);
        A("", "", "hexStringToInt", ["ff"]);
        A("", "", "getPersistentStat", ["CrisesDefeatedOnIronman"]);
        A("", "", "hasAchievement", ["FieldHospital"]);
        A("", "", "buildTextFromTemplate", ["%a%!", [["a", "x"]]]);
        A("", "", "compilestring", ["return 1"]);
        A("", "", "new", ["scripts/items/weapons/knife"]);
        A("", "", "newthread", [@() 1]);
        A("", "", "callee", []);
        local files = A("IO", "", "enumerateFiles", ["scripts/retinue/followers/"]);
        if (files != null && files.len() > 0) {
            local h = A("IO", "", "scriptHashByFilename", [files[0]]);
            if (h != null) A("IO", "", "scriptFilenameByHash", [h]);
        }
        foreach (o in ["Root", "RootState"]) A(o, "", "get", ["WorldState"]);
        local mr = ::Const.Options.Video.MinResolution;
        A("Settings", "", "getSoundVolume", [::Const.Sound.Channel.Music]);
        A("Settings", "", "queryResolutions", [mr.Width, mr.Height, mr.Bpp]);
        local ri = A("Settings", "", "queryResolutionIndexByVideoMode", [::Settings.getVideoMode(), mr.Width, mr.Height, mr.Bpp]);
        A("Settings", "", "queryResolutionByIndex", [ri == null ? 0 : ri, mr.Width, mr.Height, mr.Bpp]);
        A("World", "", "canLoad", ["quicksave"]);
        A("World", "", "getAllEntitiesAndOneLocationAtPos", [party.getPos(), 1.0]);
        A("World", "", "getAllFootprintsAtPos", [party.getPos(), ::Const.World.FootprintsType.COUNT]);
        A("World", "", "getAllTilesOfRegion", [wt.Region]);
        A("World", "", "getDirection8FromTo", [party.getPos(), town.getPos()]);
        A("World", "", "getEntityAtTile", [town.getTile().Coords]);
        A("World", "", "findNextTileOfType", [wt, 9, wt.Type, {}]);
        A("World", "", "queryTilesInRange", [wt, 1, 2, function (_tile, _tag) {}, null]);
        A("World", "", "screenToTile", [100, 100]);
        A(town, "World.getEntityByID", "isVisibleToEntity", [party, 500]);
        local cam = ::World.getCamera();
        A(cam, "World.getCamera", "isInsideScreen", [party.getPos(), 0]);
        A(cam, "World.getCamera", "screenToWorld", [100, 100]);
        A(cam, "World.getCamera", "isMovingToTile", [wt]);
        A(cam, "World.getCamera", "queryEntityOverlays", []);
        local nav = ::World.getNavigator();
        local ns = A(nav, "World.getNavigator", "createSettings", []);
        local wp = ns == null ? null : A(nav, "World.getNavigator", "findPath", [wt, town.getTile(), ns, 0]);
        if (wp != null) A(wp, "World.getNavigator.findPath", "isAtWaypoint", [party.getPos()]);
        foreach (f in ["getGameplaySettings", "getTempGameplaySettings", "getControlSettings", "getVideoMode"])
            ::NP.dump("Settings." + f, ::Settings[f]());
        ::NP.dump("World.getWeather", ::World.getWeather());
        ::NP.dump("World.getNavigator", ::World.getNavigator());
        ::NP.dump("World.getTime", ::World.getTime());
        ::NP.dump("world_entity.getSprite.getBrush", party.getSprite("body").getBrush());
        if (!::Tales.inBattle()) return;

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
        A("Tactical", "", "queryTilesInRange", [tile, 1, 2, false, [], function (_tile, _tag) {}, null]);
        A("Tactical", "", "queryActorsInRange", [tile, 1, 2, function (_actor, _tag) {}, null]);
        A("Tactical", "", "screenToTile", [100, 100]);
        local cam = ::Tactical.getCamera();
        A(cam, "Tactical.getCamera", "getBestLevelForTile", [tile]);
        A(cam, "Tactical.getCamera", "isCenteredOn", [bro]);
        A(cam, "Tactical.getCamera", "isCenteredOnTile", [tile]);
        A(cam, "Tactical.getCamera", "isMovingToTile", [tile]);
        A(cam, "Tactical.getCamera", "isInsideScreen", [bro.getPos(), 0]);
        A(cam, "Tactical.getCamera", "screenToWorld", [100, 100]);
        A(cam, "Tactical.getCamera", "queryEntityOverlays", []);
        local nav = ::Tactical.getNavigator();
        local ns = A(nav, "Tactical.getNavigator", "createSettings", []);
        if (ns != null && tn != null) {
            ns.ActionPointCosts = bro.getActionPointCosts();
            ns.FatigueCosts = bro.getFatigueCosts();
            ns.FatigueCostFactor = ::Const.Movement.FatigueCostFactor;
            ns.ActionPointCostPerLevel = bro.getLevelActionPointCost();
            ns.FatigueCostPerLevel = bro.getLevelFatigueCost();
            ns.AlliedFactions = bro.getAlliedFactions();
            ns.Faction = bro.getFaction();
            A(nav, "Tactical.getNavigator", "findPath", [tile, tn, ns, 0]);
            A(nav, "Tactical.getNavigator", "getCostForPath", [bro, ns, bro.getActionPoints(), bro.getFatigueMax() - bro.getFatigue()]);
            A(nav, "Tactical.getNavigator", "getTurnsRequiredForPath", [bro, ns, bro.getActionPointsMax(), tn, bro.getFaction()]);
        }
        A(nav, "Tactical.getNavigator", "isTravelling", [bro]);
        ::NP.dump("Tactical.getWeather", ::Tactical.getWeather());
        ::NP.dump("entity.getSprite.getBrush", bro.getSprite("body").getBrush());
        // No vanilla call to copy the arguments from: last, in case they crash.
        if (tn != null) A(tile, "Tactical.getTile", "getPosBetweenThisAnd", [tn]);
        A(cam, "Tactical.getCamera", "isCenteredOnPos", [bro.getPos()]);
        A(cam, "Tactical.getCamera", "worldToScreen", [bro.getPos()]);
    },

    // World calls with no vanilla call to copy the arguments from, or mapgen-time ones: a test of their own, last.
    riskyCalls = function () {
        local A = ::NP.withArgs;
        local party = ::World.State.getPlayer();
        local wt = party.getTile();
        local town = ::World.EntityManager.getSettlements()[0];
        A("World", "", "findNextRegion", [wt, 3, wt.Type]);
        A("World", "", "getEntityAtPos", [town.getPos()]);
        A("World", "", "getEntityAtPos", [town.getPos(), 50.0]);
        A(party, "World.getPlayerEntity", "getDirection8To", [town.getPos()]);
        A(party, "World.getPlayerEntity", "getDirectionToPos", [town.getPos()]);
        if (wt.hasNextTile(0)) A(wt, "World.getTile", "getPosBetweenThisAnd", [wt.getNextTile(0)]);
        local cam = ::World.getCamera();
        A(cam, "World.getCamera", "isCenteredOnPos", [party.getPos()]);
        A(cam, "World.getCamera", "worldToScreen", [party.getPos()]);
    }
};

// Classes named by the last step of the path reaching them, rather than by the whole first path.
foreach (suffix, n in {getCasualtyRoster = "Roster", getPlayerRoster = "Roster", getRetreatRoster = "Roster",
        getSurvivorRoster = "Roster", getTemporaryRoster = "Roster", getGuestRoster = "Roster", getRoster = "Roster",
        createRoster = "Roster", ["getAllRosters[]"] = "Roster", getSprite = "Sprite", addSprite = "Sprite",
        spawnSpriteEffect = "Sprite", getBrush = "Brush", getLabel = "Label", addLabel = "Label"})
    ::NP.Names["." + suffix] <- n;
