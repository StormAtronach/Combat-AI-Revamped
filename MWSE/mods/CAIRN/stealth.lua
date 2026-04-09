-- =============================================================================
-- CAIRN.stealth
-- Custom detectSneak handler. This is a continuous mathematical formula, not
-- a decision tree, so it stays as straight-line procedural code. HTN would
-- add complexity here for zero benefit.
-- =============================================================================

local config  = require("CAIRN.config").config
local runtime = require("CAIRN.runtime")

local M = {}

function M.onDetectSneak(e)
    if e.target ~= runtime.mobilePlayer then return end

    local detector = e.detector
    local ref      = detector.reference
    local enemy    = runtime.activeEnemies[ref]
    local inCombat = enemy and enemy.htnContext and enemy.htnContext.combatActive

    if not (inCombat or config.stels) then return end

    local mobilePlayer = runtime.mobilePlayer
    if not mobilePlayer then return end  -- runtime not yet initialized
    local playerPos    = runtime.playerPos
    local isSneaking   = mobilePlayer.isSneaking

    local playerSneak = inCombat and 0 or
        (  mobilePlayer:getSkillValue(19)
         + mobilePlayer.agility.current / 2
         + mobilePlayer.luck.current    / 4
         + mobilePlayer:getSkillValue(18) / 4)
        * (isSneaking and 0.5 or 0)
        * math.min(mobilePlayer.fatigue.normalized, 1)

    local detectorSkill = inCombat and 0 or
        (  detector:getSkillValue(18)
         + detector.agility.current / 4
         + detector.luck.current    / 4)

    local skillRatio    = inCombat and 1 or math.max((100 + detectorSkill - playerSneak) / 100, 0.5)
    local distanceFactor= math.max(1.5 - ref.position:distance(playerPos) / 2000, 0.5)
    local rawVision     = inCombat and config.vis
                       or math.max(config.vis - math.abs(detector:getViewToActor(mobilePlayer)), 0)

    local invisPenalty  = mobilePlayer.invisibility > 0
                       and (200 - detector:getSkillValue(14) / 2) or 0
    local visibility    = math.max(
        rawVision * skillRatio * distanceFactor - invisPenalty - mobilePlayer.chameleon - detector.blind, 0)

    local footNoise     = math.max(
        (5 + mobilePlayer.encumbrance.current / 5 + mobilePlayer:getBootsWeight())
        * (isSneaking and 1 or 3) * skillRatio * distanceFactor
        - mobilePlayer.chameleon / 2 - detector.sound, 0)

    local detectionChance = visibility + footNoise
    local detected        = detectionChance > math.random(100)

    e.isDetected              = detected
    detector.isPlayerDetected = detected
    detector.isPlayerHidden   = not detected

    if config.m11 then
        tes3.messageBox(
            "Det %s %d%%  Vis = %d%% (%d)  Aud = %d%%  DistKF = %.2f  Koef = %.2f (%d - %d)  %s",
            detected, detectionChance, visibility, rawVision, footNoise,
            distanceFactor, skillRatio, detectorSkill, playerSneak, ref
        )
    end
end

return M
