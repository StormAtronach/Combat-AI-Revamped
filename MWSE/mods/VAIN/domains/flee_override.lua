-- =============================================================================
-- VAIN.domains.flee_override
--
-- Sub-domain mounted into the root domain's SLOT_FLEE_OVERRIDE slot.
--
-- Activates when the engine has decided the enemy should flee
-- (selectedAction == 7) but the enemy still has fight in them. Tries, in
-- priority order:
--
--   1a. Has ranged weapon → keep shooting
--   1b. Biped on lower ground → multi-step stone throw (acquire/charge/release)
--   1c. Creature on lower ground → chase instead of fleeing
--   1d. Biped, counter not ready → wait and increment
--   1e. Anything else → charge melee
--
-- The multi-step stone throw is the part a pure procedural system cannot express.
-- Its wind-up persists across ticks and aborts cleanly if line of sight breaks.
-- =============================================================================

local htn       = require("sb_htn.interop")
local operators = require("VAIN.operators")
local config    = require("VAIN.config").config

---@param ContextClass table The CairnContext class
---@return table  -- sb_htn Domain (untyped external library)
local function build(ContextClass)
    local b = htn.DomainBuilder:new(ContextClass, "FleeOverride")

    b
      :Select("Override flee")
        :Condition("Wants to flee", function(ctx)
            return ctx.combatSession ~= nil and ctx.selectedAction == 7
        end)
        :Condition("Health and flee under limit", function(ctx)
            return ctx.healthNorm > 0.1 and ctx.fleeValue < ctx.fleeLimit
        end)

        -- 1a: ranged weapon equipped → keep shooting
        :Sequence("Already has ranged")
          :Condition("Has ranged weapon", function(ctx) return ctx.hasRangedWeapon end)
          :Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
          :Action("Keep shooting"):Do(operators.keepShootingRanged):End()
        :End()

        -- 1a.5: biped with monster ranged spells but no bow → fire projectile attack.
        -- Without this, dremoras / golden saints / etc. would fall into the "wait for
        -- stone" delay loop whose counter never increments when rangedSpells is set,
        -- leaving them stuck in a "wait stone" state instead of closing to melee.
        :Sequence("Biped monster ranged")
          :Condition("Has ranged spells", function(ctx) return ctx.rangedSpells ~= nil end)
          :Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
          :Action("Fire monster ranged"):Do(operators.keepShootingRanged):End()
        :End()

        -- 1b: biped on lower ground → MULTI-STEP stone throw
        :Sequence("Biped throws stones")
          :Condition("Detected & LoS",      function(ctx) return ctx.hasLineOfSight end)
          :Condition("No ranged weapon",    function(ctx) return not ctx.hasRangedWeapon end)
          :Condition("Height disadvantage", function(ctx) return ctx.heightAdvantage end)
          :Condition("Is biped",            function(ctx) return ctx.attackType == 1 end)
          :Action("Acquire stone"):Do(operators.stoneAcquire):End()
          :Action("Charge up")
            :ExecutingCondition("LoS good and not frozen", function(ctx)
                return ctx.hasLineOfSight and ctx.behaviourState ~= -1
            end)
            :Do(operators.stoneChargeUp)
          :End()
          :Action("Release stone"):Do(operators.stoneRelease):End()
        :End()

        -- 1c: creature on lower ground → chase instead of flee
        :Sequence("Creature chase")
          :Condition("Detected & LoS",      function(ctx) return ctx.hasLineOfSight end)
          :Condition("No ranged weapon",    function(ctx) return not ctx.hasRangedWeapon end)
          :Condition("Height disadvantage", function(ctx) return ctx.heightAdvantage end)
          :Condition("Is creature",         function(ctx) return ctx.attackType ~= 1 end)
          :Action("Chase"):Do(operators.creatureChase):End()
        :End()

        -- 1d: biped, not ready to throw yet → wait
        :Sequence("Biped wait for stones")
          :Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
          :Condition("No ranged weapon",  function(ctx) return not ctx.hasRangedWeapon end)
          :Condition("Is biped",          function(ctx) return ctx.attackType == 1 end)
          :Condition("Counter not ready", function(ctx) return ctx.counter <= config.AIsec end)
          :Action("Increment counter and hold"):Do(operators.incrementCounter):End()
        :End()

        -- 1e: fallback → charge melee
        :Action("Charge melee"):Do(operators.chargeMelee):End()
      :End()

    return b:Build()
end

return build
