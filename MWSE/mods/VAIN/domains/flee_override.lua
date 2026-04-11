-- =============================================================================
-- VAIN.domains.flee_override
--
-- Sub-domain mounted into the root domain's SLOT_FLEE_OVERRIDE slot.
--
-- Activates when the engine has decided the enemy should flee
-- (selectedAction == 7) but the enemy still has fight in them. Tries, in
-- priority order:
--
--   1a.  Has ranged weapon -> keep shooting
--   1a.5 Biped, monster ranged spells, no bow -> fire projectile attack
--   1b.  Biped, stone delay elapsed -> multi-step stone throw (acquire/charge/release)
--   1c.  Creature on lower ground -> chase instead of fleeing
--   1d.  Biped, counter not ready -> wait and increment
--   1e.  Anything else -> charge melee
--
-- The delay before stone-throwing (1d/1b) lives here as a domain condition
-- rather than inside the operator - operators decide *how* to act, not *when*.
-- The shared three-step stone sequence is in domains/stone_throw.lua.
-- =============================================================================

local htn                = require("sb_htn.interop")
local operators          = require("VAIN.operators")
local config             = require("VAIN.config").config
local appendStoneActions = require("VAIN.domains.stone_throw")

---@param ContextClass table The VainContext class
---@return table  -- sb_htn Domain (untyped external library)
local function build(ContextClass)
    local b = htn.DomainBuilder:new(ContextClass, "FleeOverride")

    b:Select("Override flee")
        b:Condition("Wants to flee", function(ctx)
            return ctx.combatSession ~= nil and ctx.selectedAction == 7
        end)
        b:Condition("Health and flee under limit", function(ctx)
            return ctx.healthNorm > 0.1 and ctx.fleeValue < ctx.fleeLimit
        end)

        -- 1a: ranged weapon equipped -> keep shooting
        b:Sequence("Already has ranged")
            b:Condition("Has ranged weapon", function(ctx) return ctx.hasRangedWeapon end)
            b:Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
            b:Action("Keep shooting"):Do(operators.keepShootingRanged):End()
        b:End()

        -- 1a.5: biped with monster ranged spells but no bow -> fire projectile attack.
        -- Without this, dremoras / golden saints / etc. would fall into the "wait for
        -- stone" delay loop whose counter never increments for enemies with rangedSpells,
        -- leaving them stuck in a "wait stone" state instead of closing to melee.
        b:Sequence("Biped monster ranged")
            b:Condition("Has ranged spells", function(ctx) return ctx.rangedSpells ~= nil end)
            b:Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
            b:Action("Fire monster ranged"):Do(operators.keepShootingRanged):End()
        b:End()

        -- 1b: biped, stone delay elapsed -> MULTI-STEP stone throw (acquire/charge/release)
        b:Sequence("Biped throws stones")
            b:Condition("Stone throwing on",   function(ctx) return config.stoneThrowing end)
            b:Condition("Stone delay elapsed", function(ctx) return ctx.counter > config.AIsec end)
            b:Condition("Detected & LoS",      function(ctx) return ctx.hasLineOfSight end)
            b:Condition("No ranged weapon",    function(ctx) return not ctx.hasRangedWeapon end)
            b:Condition("Height disadvantage", function(ctx) return ctx.heightAdvantage end)
            b:Condition("Is biped",            function(ctx) return ctx.attackType == 1 end)
            appendStoneActions(b)
        b:End()

        -- 1c: creature on lower ground -> chase instead of flee
        b:Sequence("Creature chase")
            b:Condition("Detected & LoS",      function(ctx) return ctx.hasLineOfSight end)
            b:Condition("No ranged weapon",    function(ctx) return not ctx.hasRangedWeapon end)
            b:Condition("Height disadvantage", function(ctx) return ctx.heightAdvantage end)
            b:Condition("Is creature",         function(ctx) return ctx.attackType ~= 1 end)
            b:Action("Chase"):Do(operators.creatureChase):End()
        b:End()

        -- 1d: biped, not ready to throw yet -> wait
        b:Sequence("Biped wait for stones")
            b:Condition("Stone throwing on", function(ctx) return config.stoneThrowing end)
            b:Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
            b:Condition("No ranged weapon",  function(ctx) return not ctx.hasRangedWeapon end)
            b:Condition("Is biped",          function(ctx) return ctx.attackType == 1 end)
            b:Condition("Counter not ready", function(ctx) return ctx.counter <= config.AIsec end)
            b:Action("Increment counter and hold"):Do(operators.incrementCounter):End()
        b:End()

        -- 1e: fallback -> charge melee
        b:Action("Charge melee"):Do(operators.chargeMelee):End()
    b:End()

    return b:Build()
end

return build
