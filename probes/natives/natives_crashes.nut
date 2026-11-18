// mode: campaign launch=crashes
// include: lib.nut

// The calls that crash the original game (lib.nut's Crash*, OnlyProps, OffBattle; natives_writes.nut's notes), for
// --env engine only: what modern-bb-engine does with them. Rows under the context "ecrash".

::NPC <- {
    tile = null,

    world = function () {
        local A = ::NP.withArgs;
        ::NP.OffBattle = {};
        ::NP.CrashProps = {};
        ::NP.OnlyProps = {};
        ::NP.Stale = {};
        ::NP.Crash = {};
        local party = ::World.State.getPlayer(), town = ::World.EntityManager.getSettlements()[0];
        local bro = ::World.getPlayerRoster().getAll()[0];
        ::NP.explore(bro, "entity", "World.getPlayerRoster.getAll[]", 0, true);
        ::NP.props(party.getTile(), "WorldTile", "World.getTile", 0);
        local s = party.getSprite("body");
        ::NP.props(s.getBrush(), "Brush", "Sprite.getBrush", 0);
        party.addLabel("natives");
        ::NP.props(party.getLabel("natives"), "Label", "world_entity.getLabel", 0);
        A(party, "World.getPlayerEntity", "getDirection8To", [town]);
        A("World", "", "getNumOfTilesWithType", [::Const.World.TerrainType.Plains]);
        A("World", "", "getEntityAtPos", [town.getPos()]);
        A(s, "World.getPlayerEntity.getSprite", "finish", []);
        foreach (f, args in {isPlaying = [], setTrackList = [["music/noble_02.ogg"], ::Const.Music.CrossFadeTime]})
            A("Music", "", f, args);
        foreach (f, args in {play = ["sounds/bottle_01.wav", ::Const.Sound.Volume.Inventory], stopAmbience = [],
                update = [], setAmbience = [0, ::Const.SoundAmbience.Rain, ::Const.Sound.Volume.Ambience, 0]})
            A("Sound", "", f, args);
        A("World", "", "load", ["natives_missing"]);
        // A battle's tile after it: panics the engine too (tile.rs, index out of bounds).
        if (::NPC.tile != null) ::NP.explore(::NPC.tile, "TacticalTile", "Tactical.getTile", 0, true);
    }
};

test("crashes", function (t) {
    if (t.env == "game") return t.skip("these crash the original");
    yield t.battle({entities = ::Tales.thugs(1), maxFrames = 6000, player = ::Tales.scripted(function () {
        ::NPC.tile = ::World.getPlayerRoster().getAll()[0].getTile();
        return true;
    }, function (t) { return t.roster()[0]; })});
    ::NP.begin("ecrash");
    ::NPC.world();
    ::NP.out("DONE");
});
