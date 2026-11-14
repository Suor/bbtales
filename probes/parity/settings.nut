// mode: menu
// The settings scripts read are the same in every env: bbtales.nut pins the gameplay ones (README, "Determinism
// across envs"), the rest start so.
test("settings", function (t) {
    local pick = function (_obj, _keys) {
        local out = {};
        foreach (k in _keys) out[k] <- _obj[k];
        return out;
    };
    t.eq(pick(::Settings.getGameplaySettings(), ["AlwaysFocusCamera", "AdjustCameraLevel", "ShowOverlayStats",
        "ShowOrientationOverlays", "FasterPlayerMovement", "FasterAIMovement", "AutoLoot", "AlwaysHideTrees",
        "DontAutoEndTurns", "AutoPauseAfterCity", "RestoreEquipment"]),
        {AlwaysFocusCamera = false, AdjustCameraLevel = true, ShowOverlayStats = false, ShowOrientationOverlays = true,
         FasterPlayerMovement = true, FasterAIMovement = true, AutoLoot = false, AlwaysHideTrees = true,
         DontAutoEndTurns = true, AutoPauseAfterCity = false, RestoreEquipment = true}, "gameplay");
    t.eq(pick(::Settings.getTempGameplaySettings(), ["FasterAIMovement", "FasterPlayerMovement", "HideTrees",
        "HighlightBlockedTiles", "ShowOverlayStats", "CameraLocked", "ShowTracking"]),
        {FasterAIMovement = false, FasterPlayerMovement = false, HideTrees = false, HighlightBlockedTiles = false,
         ShowOverlayStats = false, CameraLocked = false, ShowTracking = true}, "temp");
    t.eq(pick(::Settings.getControlSettings(), ["UseHardwareCursor", "UseDragStyleScrolling"]),
        {UseHardwareCursor = false, UseDragStyleScrolling = true}, "control");
});
