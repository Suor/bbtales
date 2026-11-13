// mode: menu
// The settings scripts can read, as this env has them (compare envs: --env code,engine,game).
test("settings", function (t) {
    local s = ::Settings;
    local gp = s.getGameplaySettings(), tmp = s.getTempGameplaySettings(), ctl = s.getControlSettings();
    local row = function (_name, _obj, _keys) {
        local out = [];
        foreach (k in _keys) {
            local v = null;
            try { v = _obj[k]; } catch (e) { v = "<" + e + ">"; }
            out.push(k + "=" + v);
        }
        t.log(_name + " " + ::BBTest.repr(out));
    };
    row("gameplay", gp, ["AlwaysFocusCamera", "AdjustCameraLevel", "ShowOverlayStats", "ShowOrientationOverlays",
        "FasterPlayerMovement", "FasterAIMovement", "AutoLoot", "AlwaysHideTrees", "DontAutoEndTurns",
        "AutoPauseAfterCity", "RestoreEquipment"]);
    row("temp", tmp, ["FasterAIMovement", "FasterPlayerMovement", "HideTrees", "HighlightBlockedTiles",
        "ShowOverlayStats", "CameraLocked", "ShowTracking"]);
    row("control", ctl, ["UseHardwareCursor", "UseDragStyleScrolling"]);
    foreach (name, obj in {gameplay = gp, temp = tmp, control = ctl}) {
        local keys = [];
        try { foreach (k, v in obj) keys.push(k + "=" + v); } catch (e) { keys.push("<" + e + ">"); }
        t.log(name + " iterated (" + typeof obj + ") " + ::BBTest.repr(keys));
    }
    t.log("hardwareSound " + s.isHardwareSound());
});
