-- =============================================================================
-- CAIRN.domains.search_reengage
--
-- Sub-domain mounted into the root domain's SLOT_SEARCH_REENGAGE slot.
--
-- Handles three related situations:
--   * beh=2 (idle) WITH an active session: the engine dropped the NPC out of
--     pursuit without removing the session (e.g. after a summon completes).
--     Force re-engage immediately via startCombat.
--   * beh=5 (search) or beh=6 (flee) WITH detection + LoS: attack the player
--     using a ranged weapon or the multi-step stone throw.
--   * beh=5/6 WITHOUT LoS: hold (idleTidy).
--
-- Note: beh=2 WITHOUT a session is handled by the sessionless domain (slot 3).
-- The outer condition here excludes that case so sessionless can still fire.
-- =============================================================================

local htn       = require("sb_htn.interop")
local operators = require("CAIRN.operators")

---@param ContextClass table
---@return table  -- sb_htn Domain (untyped external library)
local function build(ContextClass)
    local b = htn.DomainBuilder:new(ContextClass, "SearchReengage")

    b
      :Select("Re-engage from search/idle")
        :Condition("Needs attention", function(ctx)
            -- beh=2 only when session is alive; no-session case belongs to sessionless
            return (ctx.behaviourState == 2 and ctx.combatSession ~= nil)
                or ctx.behaviourState == 5
                or ctx.behaviourState == 6
        end)

        -- Idle with active session: engine dropped pursuit. Force restart.
        :Sequence("Idle → restart pursuit")
          :Condition("Idle with session", function(ctx)
              return ctx.behaviourState == 2 and ctx.combatSession ~= nil
          end)
          :Action("Restart combat"):Do(operators.forceReengage):End()
        :End()

        -- Search/flee with ranged weapon and LoS → keep firing
        :Sequence("Search → ranged")
          :Condition("Has ranged weapon", function(ctx) return ctx.hasRangedWeapon end)
          :Condition("Detected & LoS",    function(ctx) return ctx.hasLineOfSight end)
          :Action("Search ranged"):Do(operators.keepShootingRanged):End()
        :End()

        -- Search/flee, biped, no ranged, LoS → multi-step stone throw
        :Sequence("Search → stones (multi-step)")
          :Condition("No ranged weapon", function(ctx) return not ctx.hasRangedWeapon end)
          :Condition("Is biped",         function(ctx) return ctx.attackType == 1 end)
          :Condition("Detected & LoS",   function(ctx) return ctx.hasLineOfSight end)
          :Action("Acquire stone"):Do(operators.stoneAcquire):End()
          :Action("Charge up")
            :ExecutingCondition("LoS good and not frozen", function(ctx)
                return ctx.hasLineOfSight and ctx.behaviourState ~= -1
            end)
            :Do(operators.stoneChargeUp)
          :End()
          :Action("Release stone"):Do(operators.stoneRelease):End()
        :End()

        -- Search/flee but no LoS yet: hold position
        :Action("Idle search"):Do(operators.idleTidy):End()
      :End()

    return b:Build()
end

return build
