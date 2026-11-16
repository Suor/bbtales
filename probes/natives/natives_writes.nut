// mode: campaign launch=writes
// include: lib.nut

// The natives that write, spawn, render, schedule: called once each with vanilla's arguments, their results logged as
// natives.nut's are. A launch of its own, so a crash here doesn't lose the readers'; the riskiest go last.

::NPW <- {
    noop = function (...) {},

    freeWorldTile = function (_from) {
        local t = _from;
        for (local i = 0; i < 4; i++)
            for (local d = 0; d < 6; d++)
                if (t.hasNextTile(d) && !t.getNextTile(d).IsOccupied && t.getNextTile(d).Type != ::Const.World.TerrainType.Ocean) {
                    t = t.getNextTile(d);
                    break;
                }
        return t;
    },

    sprite = function (_s, _path) {
        local A = ::NP.withArgs;
        A(_s, _path, "setBrush", [_s.HasBrush ? _s.getBrush().Name : "bust_net"]);
        A(_s, _path, "setHorizontalFlipping", [_s.isFlippedHorizontally()]);
        A(_s, _path, "setBrightness", [0.9]);
        A(_s, _path, "varyBrightness", [0.1]);
        A(_s, _path, "varyColor", [0.03, 0.03, 0.03]);
        A(_s, _path, "varySaturation", [0.1]);
        A(_s, _path, "setOffset", [::createVec(0, 0)]);
        A(_s, _path, "fadeOut", [0]);
        A(_s, _path, "fadeIn", [0]);
        A(_s, _path, "fadeToAlpha", [255, 0]);
        A(_s, _path, "fadeOutAndHide", [0]);
        _s.Visible = true;
        A(_s, _path, "resetBrush", []);
    },

    // The setters of an entity's own sprite, on a sprite it's given for this.
    entitySprites = function (_e, _path) {
        local A = ::NP.withArgs, name = "natives_probe";
        local s = A(_e, _path, "addSprite", [name]);
        s.setBrush("bust_net");
        ::NPW.sprite(s, _path + ".addSprite");
        foreach (f, args in {setSpriteColorization = [name, false], setSpriteOcclusion = [name, 1, 2, -3],
                setSpriteRenderToTexture = [name, false], setSpriteScaling = [name, false],
                setSpriteOffset = [name, ::createVec(0, 0)]})
            A(_e, _path, f, args);
        A(_e, _path, "moveSpriteOffset", [name, ::createVec(0, 0), ::createVec(0, 0), 1.0, ::Time.getVirtualTimeF()]);
        A(_e, _path, "removeSprite", [name]);
        A(_e, _path, "insertSprite", [name]);
        A(_e, _path, "removeSprite", [name]);
        A(_e, _path, "setAlpha", [255]);
        A(_e, _path, "setAlwaysApplySpriteOffset", [false]);
        A(_e, _path, "setFactionEx", [_e.getFaction()]);
        A(_e, _path, "setPos", [_e.getPos()]);
        A(_e, _path, "storeSpriteColors", []);
        A(_e, _path, "fadeTo", [::createColor("ffffffff"), 0]);
        A(_e, _path, "fadeToStoredColors", [0]);
        A(_e, _path, "restoreSpriteColors", []);
        A(_e, _path, "fadeOut", [0]);
        A(_e, _path, "fadeIn", [0]);
    },

    world = function () {
        local A = ::NP.withArgs;
        local nat = @(_p, _f) ::NP.original(_p, _f);
        local party = ::World.State.getPlayer(), wt = party.getTile();
        local town = ::World.EntityManager.getSettlements()[0];
        local ft = ::NPW.freeWorldTile(wt);

        foreach (f, args in {print = ["NATIVES print"], logInfo = ["NATIVES logInfo"], logDebug = ["NATIVES logDebug"],
                logWarning = ["NATIVES logWarning"], logBeginGroup = ["NATIVES group"], logEndGroup = [],
                printStack = [], collectgarbage = [], resurrectunreachable = [], enabledebuginfo = [true], srand = [1],
                setPersistentStat = ["NativesProbe", 1], updateAchievement = ["FamedExplorer", 1, 1],
                storeStatistics = [], include = ["scripts/tools/weak_table_ref"],
                inherit = ["scripts/skills/skill", {}]})
            A("", "", f, args);
        ::BBTales.ctx().expectErrors("NATIVES logError");
        A("", "", "logError", ["NATIVES logError"]);
        A("Math", "", "seedRandom", [1]);
        A("Math", "", "seedRandomString", ["natives"]);
        A("Time", "", "setVirtualSpeed", [nat("Time.getVirtualSpeed", ::Time.getVirtualSpeed)()]);
        A("Time", "", "setVirtualTime", [::Time.getVirtualTimeF()]);
        A("Time", "", "scheduleEvent", [::TimeUnit.Real, 100000, ::NPW.noop, null]);
        A("World", "", "setSpeedMult", [nat("World.getSpeedMult", ::World.getSpeedMult)()]);
        A("World", "", "setFogOfWar", [::World.isUsingFogOfWar()]);
        A("World", "", "setPlayerPos", [::World.getPlayerPos()]);
        A("World", "", "setPlayerVisionRadius", [::World.getPlayerVisionRadius()]);
        A("World", "", "setVisible", [::World.isVisible()]);
        A("World", "", "uncoverFogOfWar", [party.getPos(), 100.0]);
        A("World", "", "updateTilesWithHeat", [[wt], 6]);
        A("World", "", "spawnFootprint", [::createVec(party.getPos().X - 5, party.getPos().Y - 15),
            ::Const.GenericFootprints[0] + "_01", 1.0, 0.0, 1.0, 1]);
        local smoke = ::Const.World.CampSmokeParticles[0];
        A("World", "", "spawnParticleEffect", [smoke.Brushes, smoke.Delay, smoke.Quantity, smoke.LifeTime, smoke.SpawnRate,
            smoke.Stages, ::createVec(ft.Pos.X, ft.Pos.Y), -200 + ::Const.World.ZLevel.Particles, true]);
        A("World", "", "spawnRegionText", ["Natives", 1.0, 0.0, ft.Pos]);
        A("World", "", "spawnWaveSprite", ["waves_01", ft.Pos, ::createVec(-15, -15), 1.25]);
        A("UI", "", "setCursor", [::Const.UI.Cursor.Hand]);
        A("UI", "", "setCursorHardware", [::UI.isCursorHardware()]);
        A("UI", "", "setCursorPosition", [100, 100]);
        A("Settings", "", "save", []);

        // A roster of its own: created, filled, emptied, deleted.
        local rid = 9999901;
        local r = A("World", "", "createRoster", [rid]);
        if (r != null) {
            local e = A(r, "World.getPlayerRoster", "create", ["scripts/entity/tactical/player"]);
            if (e != null) {
                A(r, "World.getPlayerRoster", "remove", [e]);
                A(r, "World.getPlayerRoster", "add", [e]);
            }
            A(r, "World.getPlayerRoster", "clear", []);
            A("World", "", "deleteRoster", [rid]);
        }

        // A save of its own, its metadata written, then deleted.
        A("World", "", "save", ["natives_probe", "Natives"]);

        local cam = ::World.getCamera();
        A(cam, "World.getCamera", "jumpTo", [party]);
        A(cam, "World.getCamera", "moveTo", [party]);
        A(cam, "World.getCamera", "moveToPos", [party.getPos()]);
        A(cam, "World.getCamera", "moveToTile", [wt]);
        A(cam, "World.getCamera", "cancelMovement", []);
        A(cam, "World.getCamera", "move", [0, 0]);
        A(cam, "World.getCamera", "zoomBy", [0.0]);
        A(cam, "World.getCamera", "climbBy", [0]);
        A(cam, "World.getCamera", "setPos", [cam.getPos()]);
        A(cam, "World.getCamera", "registerCallbacks", [::NPW.noop, ::NPW.noop]);
        A(cam, "World.getCamera", "unregisterCallbacks", [::NPW.noop, ::NPW.noop]);
        A(cam, "World.getCamera", "removeEntityOverlay", [party]);
        A(cam, "World.getCamera", "removeEntityOverlays", []);
        A(cam, "World.getCamera", "updateEntityOverlays", []);

        local w = ::World.getWeather();
        local cs = A(w, "World.getWeather", "createCloudSettings", []);
        if (cs != null) A(w, "World.getWeather", "buildCloudCover", [cs]);
        local bs = A(w, "World.getWeather", "createBirdSettings", []);
        if (bs != null) A(w, "World.getWeather", "buildBirds", [bs]);
        A(w, "World.getWeather", "clear", []);

        A(ft, "World.getTile", "setBrush", [ft.getBrush()]);
        A(ft, "World.getTile", "spawnDetail", ["world_steppe_hill_grey_06", ::Const.World.ZLevel.Terrain,
            ::Const.World.DetailType.Hills, false]);
        A(ft, "World.getTile", "clearAllBut", [::Const.World.DetailType.Road]);
        A(ft, "World.getTile", "clearAndFade", [::Const.World.DetailType.Lighting]);
        A(ft, "World.getTile", "clear", []);
        A(::createColor("#808080"), "createColor", "varyRGB", [0.75, 0.75, 0.75]);

        local path = null;
        local ns = ::World.getNavigator().createSettings();
        path = ::World.getNavigator().findPath(wt, town.getTile(), ns, 0);
        if (path != null && !path.isEmpty()) {
            // As world_entity_common's addFootprintsFromTo steps along a path.
            local dest = ::World.tileToWorld(path.getCurrent());
            A("World", "", "move", [wt.Pos, dest, 100.0 * ::Const.World.MovementSettings.GlobalMult]);
            A(path, "World.getNavigator.findPath", "pop", []);
        }

        // A party and a location of their own, written to, then gone.
        local p = A("World", "", "spawnEntity", ["scripts/entity/world/party", ft.Coords]);
        if (p != null) {
            p.setFaction(party.getFaction());
            local P = "World.getPlayerEntity";
            ::NPW.entitySprites(p, P);
            A(p, P, "addLabel", ["name"]);
            A(p, P, "removeLabel", ["name"]);
            A(p, P, "addLabel", ["name"]);
            A(p, P, "removeAllLabels", []);
            foreach (f, args in {setDiscovered = [true], setIgnoreCollision = [true], setImportant = [false],
                    setRenderCallbackEnabled = [false], setRenderedTop = [false], setVisibility = [1.0], setVisible = [true],
                    setVisibleInFogOfWar = [true], setZOffset = [0], setZ = [0], registerThinker = [], unregisterThinker = []})
                A(p, P, f, args);
            if (p.hasSprite("body")) ::NPW.sprite(p.getSprite("body"), P + ".getSprite");
            A(p, P, "die", []);
        }
        local loc = A("World", "", "spawnLocation", ["scripts/entity/world/locations/undead_ruins_location",
            ::NPW.freeWorldTile(town.getTile()).Coords]);
        if (loc != null) A(loc, "World.getPlayerEntity", "fadeAndDie", []);
    },

    // The save made by world(), written a few frames later.
    saved = function () {
        local A = ::NP.withArgs;
        foreach (m in ::PersistenceManager.queryStorages())
            if (m.getFileName().find("natives_probe") != null) {
                A(m, "PersistenceManager.queryStorages[]", "setInt", ["natives", 1]);
                A(m, "PersistenceManager.queryStorages[]", "setString", ["natives", "x"]);
                A(m, "PersistenceManager.queryStorages[]", "setFloat", ["natives", 1.0]);
                A(m, "PersistenceManager.queryStorages[]", "setVersion", [m.getVersion()]);
            }
        A("PersistenceManager", "", "deleteStorage", ["natives_probe"]);
        // After the save: presave (ironman's) before it leaves World.save writing nothing.
        A("World", "", "presave", []);
    },

    battle = function () {
        local A = ::NP.withArgs;
        local b = ::World.getPlayerRoster().getAll()[0], bt = b.getTile();
        local ft = ::BBT.freeNear(b), used = {};
        local foe = ::BBT.hostiles()[0];
        local S = ::Const.Tactical.Settings;
        local T = "Tactical.getTile", E = "World.getPlayerRoster.getAll[]";

        A("Time", "", "setRound", [::Time.getRound()]);
        A("Tactical", "", "setActive", [::Tactical.isActive()]);
        A("Tactical", "", "setVisible", [::Tactical.isVisible()]);
        A("Tactical", "", "setBlockedTileHighlightsVisibility", [false]);
        A("Tactical", "", "createBlockedTileHighlights", []);
        A("Tactical", "", "clearBlockedTileHighlights", []);
        A("Tactical", "", "clearHeat", []);
        A("Tactical", "", "fillHeat", [bt, 3, 1.0]);
        A("Tactical", "", "clearVisibility", []);
        A("Tactical", "", "fillVisibility", [::Const.Faction.Player, true]);
        A("Tactical", "", "calculateTacticalValuesForTerrain", []);
        A("Tactical", "", "addResource", ["gfx/detail.png"]);
        local tt = A("", "", "createTileTransition", []);
        if (tt != null) {
            A(tt, "createTileTransition", "setBrush", [::Const.Direction.S, "transition_desert_07_S"]);
            A(tt, "createTileTransition", "setSocket", ["socket_desert"]);
            A(tt, "createTileTransition", "setBlendIntoSockets", [false]);
            A("Tactical", "", "setTransitions", ["tile_desert_07", tt]);
        }
        local sw = ::Const.Tactical.AttackEffectSwing[0];
        A("Tactical", "", "spawnAttackEffect", [sw.Brush, ft, sw.Offset.X + S.AttackEffectOffsetX,
            sw.Offset.Y + S.AttackEffectOffsetY, S.AttackEffectFadeInDuration, S.AttackEffectStayDuration,
            S.AttackEffectFadeOutDuration, sw.Movement0, 0, sw.Movement1, false]);
        A("Tactical", "", "spawnIconEffect", ["status_effect_00", bt, S.SkillIconOffsetX, S.SkillIconOffsetY,
            S.SkillIconScale, S.SkillIconFadeInDuration, S.SkillIconStayDuration, S.SkillIconFadeOutDuration,
            S.SkillIconMovement]);
        local acid = ::Const.Tactical.AcidParticles[0];
        A("Tactical", "", "spawnParticleEffect", [false, acid.Brushes, bt, acid.Delay, acid.Quantity,
            acid.LifeTimeQuantity, acid.SpawnRate, acid.Stages, ::createVec(0, 40)]);
        local pools = ::Const.BloodPoolDecals[::Const.BloodType.Red];
        A("Tactical", "", "spawnPoolEffect", [pools[0], ft, ::Const.BloodPoolTerrainAlpha[ft.Type], 1.0,
            ::Const.Tactical.DetailFlag.Corpse]);
        A("Tactical", "", "spawnProjectileEffect", ["effect_heart_01", bt, ft, 0.33, 2.0, false, false]);
        A("Tactical", "", "spawnSpriteEffect", ["bust_net", ::createColor("#ffffff"), bt, 0, 10, 1.0, 1.0, 100, 100, 0]);

        local cam = ::Tactical.getCamera(), C = "Tactical.getCamera";
        foreach (f, args in {jumpTo = [b], moveTo = [b], moveToExactly = [b], moveToPos = [b.getPos()], moveToTile = [bt],
                moveToTileSlowly = [bt], cancelMovement = [], zoomBy = [0.0], setLevelToHighestOnMap = [],
                quake = [::createVec(0, -1.0), 6.0, 0.16, 0.35], removeEntityOverlay = [b], removeEntityOverlays = [],
                updateEntityOverlays = []})
            A(cam, C, f, args);
        A(cam, C, "climbBy", [1]);
        A(cam, C, "climbBy", [-1]);
        A(cam, C, "setPos", [cam.getPos()]);
        A(cam, C, "move", [0, 0]);
        A(cam, C, "registerCallbacks", [::NPW.noop, ::NPW.noop]);
        A(cam, C, "unregisterCallbacks", [::NPW.noop, ::NPW.noop]);

        local hl = ::Tactical.getHighlighter(), H = "Tactical.getHighlighter";
        A(hl, H, "addOverlayIcon", [S.AreaOfEffectIcon, ft, ft.Pos.X, ft.Pos.Y]);
        A(hl, H, "clearOverlayIcons", []);
        A(hl, H, "highlightZoneOfControl", [b.getAlliedFactions()]);
        A(hl, H, "clearHighlights", []);
        A(hl, H, "highlightRangeOfSkill", [::BBT.attack(b), b]);
        A(hl, H, "clear", []);

        local nav = ::Tactical.getNavigator(), N = "Tactical.getNavigator";
        local ns = nav.createSettings();
        ns.ActionPointCosts = b.getActionPointCosts();
        ns.FatigueCosts = b.getFatigueCosts();
        ns.FatigueCostFactor = ::Const.Movement.FatigueCostFactor;
        ns.ActionPointCostPerLevel = b.getLevelActionPointCost();
        ns.FatigueCostPerLevel = b.getLevelFatigueCost();
        ns.AlliedFactions = b.getAlliedFactions();
        ns.Faction = b.getFaction();
        nav.findPath(bt, ft, ns, 0);
        A(nav, N, "buildVisualisation", [b, ns, b.getActionPoints(), b.getFatigueMax() - b.getFatigue()]);
        A(nav, N, "clearVisualisation", []);
        A(nav, N, "clipPathToDistance", [bt, 1]);
        A(nav, N, "clearPath", []);

        local sh = ::Tactical.getShaker();
        A(sh, "Tactical.getShaker", "shake", [foe, bt, 4]);
        A(sh, "Tactical.getShaker", "cancel", [foe]);

        local w = ::Tactical.getWeather(), W = "Tactical.getWeather";
        local cs = A(w, W, "createCloudSettings", []);
        if (cs != null) A(w, W, "buildCloudCover", [cs]);
        local rs = A(w, W, "createRainSettings", []);
        if (rs != null) {
            A(rs, W + ".createRainSettings", "clearDropBrushes", []);
            A(rs, W + ".createRainSettings", "addDropBrush", ["rain_01"]);
            A(w, W, "buildRain", [rs]);
        }
        A(w, W, "clear", []);
        A(w, W, "setAmbientLightingColor", [::createColor(::Const.Tactical.AmbientLightingColor.Storm)]);
        A(w, W, "setAmbientLightingPreset", [5]);
        A(w, W, "setAmbientLightingSaturation", [0.9]);

        A(ft, T, "addVisibilityForFaction", [::Const.Faction.Player]);
        A(ft, T, "addVisibilityForCurrentEntity", []);
        foreach (f in ["addZoneOfControl", "removeZoneOfControl", "addZoneOfOccupation", "removeZoneOfOccupation"])
            A(ft, T, f, [b.getFaction()]);
        A(ft, T, "spawnDetail", ["tundra_flowers_01"]);
        A(ft, T, "spawnObject", ["entity/tactical/objects/graveyard_wall"]);
        A(ft, T, "removeObject", []);
        A(ft, T, "clear", []);

        // A thug of its own: written to, taken off the map and put back.
        local th = A("Tactical", "", "spawnEntity", ["scripts/entity/tactical/enemies/bandit_thug", ft.Coords.X, ft.Coords.Y]);
        if (th != null) {
            th.setFaction(foe.getFaction());
            ::NPW.entitySprites(th, E);
            foreach (f, args in {setBlockSight = [th.isBlockingSight()], setDiscovered = [true], setPreventOcclusion = [false],
                    setRenderCallbackEnabled = [false], setOverlayValues = [1.0, 1.0, 1.0], setOverlayIcons = [[]],
                    createOverlay = [], clearVisibility = [], copySpritesFrom = [b, ["body"]],
                    setVisibleInFogOfWar = [true]})
                A(th, E, f, args);
            A(th, E, "updateVisibility", [th.getTile(), th.getCurrentProperties().getVision(), th.getFaction()]);
            A(th, E, "removeFromMap", []);
            A("Tactical", "", "addEntityToMap", [th, ft.Coords.X, ft.Coords.Y]);
        }
        ::NPW.sprite(b.getSprite("body"), E + ".getSprite");

        // No vanilla call to copy from, or they move units and tear down: last.
        A(cam, C, "zoomTo", [cam.Zoom, 0.0]);
        A(ft, T, "setColor", [::createColor("#ffffff")]);
        if (th != null) {
            A(th, E, "setZ", [0]);
            A(th, E, "setTile", [th.getTile()]);
            A(th, E, "moveSpriteScale", ["body", 1.0, 1.0, 1.0, ::Time.getVirtualTimeF()]);
        }
        local s = b.getSprite("body");
        // finish() crashes the game on a unit's body sprite; vanilla calls it on none.
        foreach (f in ["play", "stop"]) A(s, E + ".getSprite", f, []);
        A(s, E + ".getSprite", "fade", [::createColor("ffffffff"), 0]);
        A(cam, C, "addEntityOverlay", [b]);
        A(ft, T, "setBrush", ["tile_desert_07"]);
        nav.findPath(bt, ft, ns, 0);
        A(nav, N, "popLastWaypoint", []);
        A("Tactical", "", "spawnHeadEffect", [ft, [b.getSprite("head").getBrush().Name], ::createVec(-45, 10), 55.0,
            b.getSprite("head").getBrush().Name]);
        if (th != null) {
            nav.findPath(b.getTile(), ::BBT.freeNear(b), ns, 0);
            A(nav, N, "travel", [b, b.getActionPoints(), b.getFatigueMax() - b.getFatigue()]);
            A(nav, N, "teleport", [th, ft, ::NPW.noop, null, false, 3.0]);
            A(th, E, "die", []);
        }
        A("Tactical", "", "setAmbientColor", [::createColor("#ffffff")]);
        A("Tactical", "", "loadResources", []);
        A("Tactical", "", "render", []);
        A("Tactical", "", "update", []);
        A(cam, C, "update", []);
        A(cam, C, "render", []);
        A(nav, N, "update", []);
        A(nav, N, "render", []);
        // A findPath right after it crashed the game: the battle's last call.
        A(nav, N, "switchEntities", [b, foe, null, null, 1.0]);
    },

    // Ends what the harness relies on (its scheduled frame, the save callbacks, the scene): the launch's last calls.
    last = function () {
        local A = ::NP.withArgs;
        local party = ::World.State.getPlayer(), wt = party.getTile();
        local cam = ::World.getCamera();
        A(cam, "World.getCamera", "zoomTo", [cam.Zoom, 0.0]);
        A(wt, "World.getTile", "setColor", [::createColor("#ffffff")]);
        A(wt, "World.getTile", "resetBrush", []);
        local path = ::World.getNavigator().findPath(wt, ::World.EntityManager.getSettlements()[0].getTile(),
            ::World.getNavigator().createSettings(), 0);
        if (path != null && !path.isEmpty()) {
            A(path, "World.getNavigator.findPath", "pushBack", [path.getLast()]);
            A(path, "World.getNavigator.findPath", "pushFront", [path.getCurrent()]);
        }
        A(party, "World.getPlayerEntity", "moveSpriteScale", ["body", 1.0, 1.0, 1.0, ::Time.getVirtualTimeF()]);
        A(party, "World.getPlayerEntity", "move", [party.getPos(), 1.0]);
        A("World", "", "setAmbientColor", [::createColor("#ffffff")]);
        A("", "", "dummy", []);
        A("", "", "__ping", []);
        A("", "", "reloadTextures", []);
        A("", "", "execute", ["::NativesExecuted <- 1"]);
        local h = A("UI", "", "connect", ["WorldTownScreen", {}]);
        if (h != null) {
            A(h, "UI.connect", "asyncCall", ["hide", null]);
            A(h, "UI.connect", "call", ["hide", null]);
            A("UI", "", "disconnect", [h]);
        }
        // A storage written, then read back.
        local st = A("PersistenceManager", "", "createStorage", ["natives_probe2"]);
        if (st != null) {
            local SP = "PersistenceManager.createStorage";
            A(st, SP, "beginWrite", []);
            // In the order they're read back below.
            foreach (fv in [["writeBool", true], ["writeF32", 1.0], ["writeI16", 1], ["writeI32", 1], ["writeI8", 1],
                    ["writeString", "x"], ["writeU16", 1], ["writeU32", 1], ["writeU8", 1]])
                A(st, SP, fv[0], [fv[1]]);
            A(st, SP, "endWrite", []);
            A(st, SP, "getFileName", []);
            A(st, SP, "getMetaData", []);
        }
        local ld = A("PersistenceManager", "", "loadStorage", ["natives_probe2"]);
        if (ld != null) {
            local SP = "PersistenceManager.createStorage";
            A(ld, SP, "beginRead", []);
            foreach (f in ["readBool", "readF32", "readI16", "readI32", "readI8", "readString", "readU16", "readU32", "readU8"])
                A(ld, SP, f, []);
            A(ld, SP, "endRead", []);
        }
        A("Settings", "", "setVideoMode", [::Settings.getVideoMode()]);
        A("Settings", "", "saveWithCustomVideoMode", [::Settings.getVideoMode()]);
        foreach (o in ["Root", "RootState"]) {
            A(o, "", "setBackgroundTaskCallback", [null]);
            A(o, "", "sendMessageToSiblings", ["NativesProbe"]);
            A(o, "", "toFront", []);
            A(o, "", "toBack", []);
            A(o, "", "show", []);
            A(o, "", "updateScene", []);
            A(o, "", "renderScene", []);
        }
        A("World", "", "prepareRender", []);
        A("World", "", "render", []);
        A("World", "", "update", []);
        A(::World.getNavigator(), "World.getNavigator", "update", []);
        A(::World.getNavigator(), "World.getNavigator", "render", []);
        A(cam, "World.getCamera", "update", []);
        A(cam, "World.getCamera", "render", []);
        A("Time", "", "clearEvents", []);
        if ("BBTalesRunner" in ::getroottable()) ::Time.scheduleEvent(::TimeUnit.Real, 1, ::BBTalesRunner.frame, null);
        // A save that exists (loading a missing or empty one crashes the game).
        A("World", "", "load", ["natives_probe"]);
        foreach (f in ["setOnBeforeLoadCallback", "setOnBeforeSaveCallback", "setOnLoadCallback", "setOnSaveCallback"])
            A("World", "", f, [::NPW.noop]);
        A("PersistenceManager", "", "deleteStorages", []);
        A("World", "", "clearTiles", []);
        A("World", "", "clearScene", []);
    }
};

test("writes world", function (t) {
    ::NP.begin("wworld");
    ::NPW.world();
    yield t.frames(5);
    ::NP.begin("wworld");
    ::NPW.saved();
    ::NP.out("DONE");
});

test("writes battle", function (t) {
    yield t.battle({entities = ::BBT.thugs(1), maxFrames = 6000, player = ::BBT.scripted(function () {
        ::NP.begin("wbattle");
        ::NPW.battle();
        ::NP.out("DONE");
        return true;
    }, function (t) { return t.roster()[0]; })});
});

test("writes last", function (t) {
    t.expectErrors("Storage is corrupt");
    ::World.save("natives_probe", "Natives");
    yield t.frames(5);
    ::NP.begin("wlast");
    ::NPW.last();
    ::NP.out("DONE");
});
