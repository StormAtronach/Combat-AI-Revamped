# VAIN – Combat AI Revamped and Nuanced

> **VAIN is a direct continuation of [Ultra AI](https://www.nexusmods.com/morrowind/mods/49670) by Axemagister.** All original combat behaviour concepts, creature spell assignments, and assets come from that mod. VAIN would not exist without it - if you enjoy this mod, endorse Ultra AI.
>
> **Required dependency: [FluadHTN – The AI Framework](https://www.nexusmods.com/morrowind/mods/52111) by Safelose.** VAIN is built entirely on FluadHTN's Lua HTN library. It must be installed or VAIN will not load.

---

Morrowind's combat AI is 22 years old and it shows. Enemies charge at you until they die or panic, mages freeze at range when they run out of magicka, archers close to melee range the moment they feel threatened, and bound-weapon NPCs spam self-buff loops that lock their own action queue. VAIN replaces this with a proper planning architecture and a set of reactive overrides that together make enemies behave like they have a reason to fight.

---

## How it works

VAIN uses two complementary systems that run simultaneously.

### The HTN Planner

A [Hierarchical Task Network](https://en.wikipedia.org/wiki/Hierarchical_task_network) runs on every active enemy once per second. You can think of it as a small AI brain that looks at the current state of the world and decides what the enemy should be doing *right now*.

The planner is built from a root domain that holds a stack of prioritised slots. Each slot contains a sub-domain - a self-contained behaviour module. The planner walks down the stack, finds the first module whose conditions are met, and executes its tasks. The slot that fires takes over the tick; everything below it is ignored.

This architecture matters because it keeps behaviours clean and independent. The flee-override module knows nothing about the heal-potion module. Adding, removing, or reordering behaviours requires no changes to adjacent code. It also makes the MCM toggles nearly free at runtime: disabling a slot just leaves it empty, and the planner skips it in microseconds.

The stone-throw sequence shows why a planner is worth the complexity. The full sequence - pick up a stone, wind up for several ticks, release - needs to persist across frames and abort cleanly if the enemy loses sight of the player mid-charge. In procedural code this requires explicit state machines and careful cleanup. In the HTN it is a three-action sequence with an executing condition on the wind-up step. The planner handles interruption and replanning automatically.

### The Reaction Rules

The Morrowind engine fires a `determinedAction` event every time it picks a combat action for an NPC. VAIN intercepts these decisions and overrides them when the engine's choice would produce bad behaviour.

Rules are grouped by action type (flee, summon, cast, empower) and evaluated in priority order. The first matching rule wins. Rules are purely reactive - they see one engine decision and either let it through or replace it. No planning, no lookahead.

The two systems are complementary. The planner manages long-running positional strategy (where should this enemy stand, when should they heal). The reaction rules patch individual bad decisions as they come out of the engine (don't cast that spell, you're silenced; don't summon again, you just tried that five times in a row).

---

## What it changes

### Enemies that don't just run away

Vanilla flee suppression is driven by raw numbers: when flee stat × health drops below a threshold, the NPC turns and sprints. VAIN overrides flee decisions as long as the NPC is not critically wounded and their personal morale hasn't broken. They fight until they genuinely can't.

When flee is triggered for a grounded enemy at height disadvantage, the response depends on what they have available: a readied ranged weapon means they keep firing, a biped with nothing in hand throws a stone, a creature charges. The fallback in every case is to close and melee, not to sprint away.

### Stone throwing

Bipeds that have nothing to shoot with will pick a stone off the ground and throw it. The sequence has a wind-up: the enemy raises the stone for a few ticks before releasing. If they lose line of sight during the wind-up the throw is aborted and the stone is put back. The damage and wind-up duration are configurable. This is deliberately designed as a last resort - the enemy will only reach for a stone after a configurable delay has elapsed without a better option.

### Mages that act like mages

Out of the box, a mage in Morrowind will close to melee when their preferred spell misses, when they run out of magicka, or just because the engine loses track of what it wanted to do. VAIN gives them three overrides:

**Ranged stance.** A mage with target-range offensive spells holds position at a configurable distance from the player. When magicka runs out they close to melee rather than standing uselessly at range.

**Empower de-spam.** When an NPC uses a bound-weapon or self-buff spell (action type `empower`), the engine can get stuck in a loop casting the same spell repeatedly even when it's already active. VAIN pins the chosen spell on the first cast, detects when it's already active on the NPC, and breaks out to an affordable offensive spell - or melee if nothing is available. Re-entry is suppressed for a cooldown equal to the spell's duration.

**Magicka-aware fallback.** A mage who is silenced, out of magicka, or lacks line of sight for a target-range spell will switch to melee instead of standing frozen. Spell selection is scored: target-range is preferred over touch-range, touch-range spells are vetoed when the player is too far away, and unaffordable spells are excluded.

### Archers that keep their distance

NPCs with a readied ranged weapon maintain a configurable engagement distance from the player. If the player closes in, the engine is instructed to reposition. If line of sight is lost, the distance collapses to melee range so the engine chases the player to re-establish it, then widens again once contact is made.

### Sessionless combat

A vanilla edge case: after certain summons complete, an NPC's combat session can be silently dropped even though the fight is still ongoing. The NPC goes idle while the session is gone. VAIN detects this state and calls `startCombat` again to restart the session.

### Heal potions

NPCs with restore-health potions in their inventory drink one when health drops below a configurable threshold. Inventory is scanned once and cached; re-scanning is only triggered after a potion is consumed.

### Scripted creature exclusion

Creatures that have an MWScript attached to their base object can be excluded from the planner entirely. Enabled by default, since many scripted creatures use their script to drive custom AI and VAIN's overrides would fight with it.

---

## Domain logic reference

This section documents the exact decision tree each domain follows. Read this if you want to understand precisely when a behaviour fires, why an NPC chose a particular action, or how to predict what VAIN will do in a given situation.

### Root domain - slot priority order

The root selector walks the following slots in order. The first slot whose conditions are met takes over the tick; all lower slots are skipped.

| Priority | Slot | Activates when |
| --- | --- | --- |
| 0 (highest) | Heal | Health below threshold and a restore-health potion is in inventory |
| 1 | Flee override | Combat session active, selected action is flee (7), health > 10%, flee value below limit |
| 2 | Search / re-engage | Behaviour state is idle-with-session (2), searching (5), or fleeing (6) |
| 3 | Sessionless | No active combat session |
| 4 | Ranged stance | Has at least one offensive target-range spell |
| 5 | Archer stance | Has a ranged weapon readied |
| - | Frozen handler | Behaviour state is -1 (frozen) - always active, not a slot |
| - | Idle tidy | Unconditional fallback - always fires if nothing above matched |

### Heal

Activates when health is below `healThreshold` AND the NPC has a restore-health potion in their inventory. The sequence is:

1. Health check (below threshold)
2. Find potion in inventory - scanned once and cached; rescans only after a potion is consumed
3. Drink it - applies the alchemy as a magic source and removes one from inventory

If step 2 fails (no potion found), the planner falls through to the next slot. An NPC without potions behaves identically to vanilla.

### Flee override

Activates when the combat session's selected action is flee (7), health is above 10%, and the NPC's flee value is below their personal flee limit. The selector tries the following sequences in order:

```
1a.   Has ranged weapon + LoS
        -> keep shooting

1a.5  Has monster ranged spells + LoS
        -> fire projectile attack

1a.7  Has offensive spells + LoS
        -> cast best scoring spell
           (fails gracefully if all spells are unaffordable or out of range)

1b.   Biped + no ranged weapon + LoS + stone throwing on + delay elapsed
        -> stone sequence: acquire -> wind up -> release

1c.   Creature + no ranged weapon + LoS
        -> chase (engine switches to attack behaviour state)

1d.   Biped + no ranged weapon + LoS + stone throwing on + delay not yet elapsed
        -> increment counter and hold
           (accumulates ticks until the delay for 1b is satisfied)

1e.   LoS
        -> charge melee

1f.   Creature + no LoS
        -> force re-engage (startCombat)
           (predator instinct: hunts the player even without sight)

1g.   Biped + no LoS
        -> idle / resume flee
           (takes the opening to run while the player is out of sight)
```

**Stone delay (1d / 1b pair):** when a biped enters flee override with no ranged option, 1d fires each tick and increments a counter. Once the counter exceeds the configurable delay, 1d fails and 1b fires. This gives a moment of hesitation before a stone is thrown. The delay does not apply in search mode - a NPC that has already spotted and lost the player throws immediately on redetection.

**Spell scoring (1a.7):** the operator selects the best affordable spell using a multiplicative scoring system. Target-range spells are strongly preferred over touch-range. Touch-range spells are vetoed when the player is farther than melee range. If no spell passes, the sequence fails and the planner falls through to 1b.

**No LoS split (1f / 1g):** creatures and bipeds diverge when sight is lost. Creatures call `startCombat` and hunt - they have no concept of tactical retreat. Bipeds stand down and let the engine's flee behaviour resume - they take the opening to run.

### Search and re-engage

Activates when the behaviour state is idle-with-active-session (beh=2 with a session present), searching (beh=5), or fleeing (beh=6) - but only when flee override did not take over. The selector tries:

```
Idle with active session
        -> force re-engage
           (engine silently dropped the session, e.g. after a summon completed)

Has ranged weapon + LoS
        -> keep shooting

Has monster ranged spells + LoS
        -> fire projectile attack

Has offensive spells + LoS
        -> cast best scoring spell

Biped + no ranged weapon + stone throwing on + LoS
        -> stone sequence (no counter delay)

Fallback
        -> idle / hold position
```

There is no counter delay before stone throwing here. By the time this domain fires, the NPC has already spotted the player and lost them - they throw immediately on redetection to punish re-appearance. The delay belongs to flee override, where the NPC is under pressure and needs a moment to react.

### Sessionless

Activates when the NPC has no active combat session. The engine sometimes silently drops the session mid-fight, most commonly after a summon completes. Two outcomes based on fight value:

- **Fight value > 50** - calls `startCombat` to restart the session and resume pursuit.
- **Fight value <= 50** - removes the NPC from VAIN's active registry. They have calmed down and are no longer tracked.

Spell casting is intentionally excluded from this domain. Without a combat session, applying a magic source is unsafe.

### Ranged stance

Activates when the NPC has at least one offensive target-range spell. Manages `combatSession.distance` each tick to keep the NPC at spell-casting range:

- **Affordable target-range spell available + LoS** - widen distance to `rangedEngagementDistance`. The engine repositions the NPC instead of letting them close to melee.
- **No affordable spell, or no LoS** - collapse distance to 128 (melee range). The NPC closes in and fights rather than standing idle at range.

### Archer stance

Activates when the NPC has a ranged weapon readied (bow, crossbow, or thrown). Manages `combatSession.distance` each tick:

- **Has LoS** - widen to `archerEngagementDistance`. Keeps the archer at bow range.
- **No LoS** - collapse to 128. The engine chases the player to re-establish line of sight, then widens again once contact is made.

### Frozen handler

Fires when behaviour state is -1 (frozen). This state appears when a control spell (calm, frenzy, command) has fired on the NPC. Two outcomes:

- **Control spell detected** - removes the NPC from VAIN's active registry. Controlled NPCs should not be planned for.
- **Frozen but no control spell** - calls `startCombat` to kick the engine out of the stuck state.

### Idle tidy

Unconditional fallback. Fires when no other slot matched - typically during normal melee combat, when the engine is handling things correctly and VAIN has nothing to override. Resets the stone-throw counter if the NPC has no ranged weapon, preventing stale counter values from carrying over when an NPC picks up or drops a weapon mid-fight.

### Reaction rules

The reaction rules run on the `determinedAction` event, which fires every time the engine picks a combat action for an NPC. Rules are evaluated in priority order; the first match wins.

**Summon rule** - when the engine selects a summon action repeatedly, VAIN tracks consecutive summon decisions. After a threshold of repeated summons, the action is overridden with a fallback offensive spell or melee to break the loop.

**Empower rule** - when the engine selects an empower action (self-buff or bound weapon), VAIN pins the chosen spell on the first cast. On subsequent ticks it checks whether the spell is already active on the NPC. If it is, the loop is broken by switching to an affordable offensive spell, or melee if none is available. Re-entry is suppressed for a cooldown equal to the spell's duration.

**Flee rule** - flee decisions are evaluated against the NPC's health and flee value. If VAIN's flee limit has not been reached, the decision is replaced with a re-engage call. This is the companion to the flee override slot: the reaction rule intercepts the raw flee decision as it leaves the engine; the HTN domain then decides what to do instead.

---

## Requirements

- [MWSE](https://github.com/MWSE/MWSE) (latest nightly)
- [FluadHTN – The AI Framework](https://www.nexusmods.com/morrowind/mods/52111) by Safelose - the Lua HTN library VAIN is built on. **Hard requirement - VAIN will not function without it.**

---

## Installation

1. Install MWSE and sb_htn.
2. Drop the `MWSE` folder into your Morrowind `Data Files` directory.
3. Launch the game. VAIN initialises on `initialized` and is ready before the first combat.

---

## Configuration

All options are in **Options → Mod Configuration → VAIN**. Changes to HTN slot toggles take effect on the next planner tick - no save or reload required.

| Option | Default | Notes |
| --- | --- | --- |
| Exclude scripted creatures | On | Skip creatures with an attached MWScript |
| Heal potions | On | NPCs drink restore-health potions when low |
| Heal threshold | 30% | Health fraction that triggers a potion |
| Override flee | On | Replace flee with stones / charge |
| Re-engage from search | On | Resume attacking when player is re-detected |
| Sessionless re-engage | On | Restart combat when session drops mid-fight |
| Smart Mages | On | Ranged stance, empower de-spam, magicka fallback |
| Archer stance | On | Maintain engagement distance for ranged weapon users |
| Archer engagement distance | 600 | Units; range 100–1500 |
| More frequent attacks | **Off** | Reduces `fCombatDelayCreature` and `fCombatDelayNPC` - disabled by default to avoid conflicts; takes effect immediately |
| Stone throw delay | 2s | Seconds before a biped reaches for a stone |
| Stone damage | 5 | Max damage per stone |
| Ranged weapon priority | 70 | Engine GMST; vanilla default is 5 |

---

## Compatibility

VAIN sets `combatSession.distance` on tracked enemies and modifies the following GMSTs on load:

`fAIRangeMeleeWeaponMult`, `fAIFleeFleeMult`, `fAIFleeHealthMult`, `fFleeDistance`, `iAutoSpellTimesCanCast`, `iAutoSpellConjurationMax`, `iAutoSpellDestructionMax`, `fMagicCreatureCastDelay`

The **More frequent attacks** option (`fCombatDelayCreature`, `fCombatDelayNPC`) is **disabled by default** and only applies if you turn it on in the MCM. Changes take effect when you close the MCM - no restart needed. The vanilla values are restored if you toggle it back off.

Any mod that writes the same GMSTs will conflict on those values - last writer wins. No scripts are patched and no base records are modified.

---

## Credits

**[Ultra AI](https://www.nexusmods.com/morrowind/mods/49670)** by Axemagister - the original mod this is based on. All creature spell tables, combat behaviour concepts, and assets originate there.

**[FluadHTN – The AI Framework](https://www.nexusmods.com/morrowind/mods/52111)** by Safelose - the Lua HTN library that powers VAIN's planner.

**[MWSE](https://github.com/MWSE/MWSE)** - the scripting engine that makes any of this possible.
