// mode: campaign launch=sound
// include: lib.nut

// Music and Sound, called as vanilla calls them, sound on (--sound) or off alike. Music.isPlaying crashes the game
// either way, a track playing or not (natives_crashes.nut has it for the engine); neither vanilla nor the mods here
// call it.

::NPS <- {
    calls = function () {
        local A = @(_o, _f, _args) ::NP.withArgs(_o, "", _f, _args);
        A("Settings", "isHardwareSound", []);
        A("Settings", "setHardwareSound", [::Settings.isHardwareSound()]);
        A("Settings", "getSoundVolume", [::Const.Sound.Channel.Music]);
        A("Settings", "setSoundVolume", [::Const.Sound.Channel.Music, ::Settings.getSoundVolume(::Const.Sound.Channel.Music)]);
        A("Sound", "play", ["sounds/bottle_01.wav", ::Const.Sound.Volume.Inventory]);
        A("Sound", "play", ["sounds/bottle_01.wav", ::Const.Sound.Volume.Inventory, ::World.State.getPlayer().getPos()]);
        A("Sound", "setAmbience", [0, ::Const.SoundAmbience.Rain, ::Const.Sound.Volume.Ambience, 0]);
        A("Sound", "setAmbienceVolume", [0, ::Const.Sound.Volume.Ambience]);
        A("Sound", "stopAmbience", []);
        A("Sound", "update", []);
        A("Music", "setTrackList", [["music/noble_02.ogg"], ::Const.Music.CrossFadeTime]);
    }
};

test("sound", function (t) {
    ::NP.begin("sound");
    ::NP.explore(::Music, "Music", "Music", 0, false);
    ::NP.explore(::Sound, "Sound", "Sound", 0, false);
    ::NPS.calls();
    ::NP.out("DONE");
});
