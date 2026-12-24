-- MediEvil: the Hunter's How to Play text. How a row works: guide_data.lua.
-- Written for our server: pets from level 1, no happiness, no ammo to buy, and pets heal by themselves after a fight.

local addon = select(2, ...)
local ns = addon.TalentModule.ns

local MARK = { spell = 1130, text = "Start with this, then send in your pet." }
local STING = { spell = 1978, text = "Next. Skip it on anything that is about to die." }
local ARCANE = { spell = 3044, text = "Whenever it's ready." }
local AUTO = { spell = 75, untilKnown = 56641, text = "Fires by itself. Stand still, or it stops." }
local STEADY = { spell = 56641, text = "Whenever nothing else is ready. Stand still for it." }
local FINISH = { spell = 53351, text = "Below 20% health." }
local TOUGH = { spell = 3045, text = "A tough enemy: you shoot faster for a while." }

local TAME = { spell = 1515, text = "Gets you a new pet. Put your old one in a stable first." }
local CALL = { spell = 883, text = "Brings your pet. Never fight without it." }
local MEND = { spell = 136, text = "Whenever your pet is hurt." }
local COMMAND = { spell = 34026, text = "Makes your pet hit harder. Whenever it's ready." }

local ASPECT = { spell = 13163, chain = { 13163, 13165, 61846 }, text = "Your aspect for every fight." }
local AURA = { spell = 19506, level = 43, text = "Keep it on at all times." }
local VIPER = { spell = 34074, text = "Low on mana. Switch back when it's full." }
local CHEETAH = { spell = 5118, text = "Runs faster. Not in a fight: a hit leaves you dazed." }
local PACK = { spell = 5118, chain = { 5118, 13159 }, text = "Running back or catching up. Never in a fight." }
local SILENCE = { spell = 34490, level = 53, text = "Stops an enemy that is casting." }

-- Questing ----------------------------------------------------------------------------------------

local MULTI = { spell = 2643, text = "Hits up to three enemies that stand together." }
local TRAP = { spell = 13795, chain = { 13795, 13813 }, text = "Put it down where they will walk over it." }
local VOLLEY = { spell = 1510, text = "On a big group that is busy with your pet." }

local TROUBLE = {
    title = "When it goes wrong",
    { spell = 5116, text = "An enemy comes for you: slows it down." },
    { spell = 781, text = "It reached you: jump away backwards." },
    { spell = 2973, text = "Too close to shoot: use this and Mongoose Bite." },
    { spell = 1499, text = "One enemy too many: freeze it, then leave it alone." },
    { spell = 5384, text = "You might die: play dead, and they leave you alone." },
    { spell = 982, text = "Your pet died. Best after the fight." },
}

local PET_FIRST = "Let your pet hit the enemy first, and leave its Growl on autocast: that is what keeps the enemy on it. "
    .. "Stay well back, because you can't shoot an enemy right next to you. "
    .. "Any pet will do, and it heals by itself after a fight. You can tame beasts up to your own level."

local function questing(pet, fight, extra)
    return {
        note = PET_FIRST,
        { pet, fight },
        { { title = "Several enemies", MULTI, TRAP, VOLLEY }, TROUBLE,
          { title = "Aspects", ASPECT, VIPER, CHEETAH, extra } },
    }
end

local BEAST_MASTERY, MARKSMANSHIP, SURVIVAL = {}, {}, {}

BEAST_MASTERY.questing = questing(
    { title = "Your pet", TAME, CALL, MEND,
        { spell = 19574, level = 40, text = "Sends your pet into a rage. Use it often." },
        { spell = 19577, level = 30, text = "Stuns the enemy and turns it to your pet." },
        COMMAND },
    { title = "A normal fight", MARK, STING, ARCANE, AUTO, STEADY, FINISH, TOUGH })

MARKSMANSHIP.questing = questing(
    { title = "Your pet", TAME, CALL, MEND, COMMAND },
    { title = "A normal fight", MARK, STING,
        { spell = 53209, level = 60, text = "Whenever it's ready. It also renews Serpent Sting." },
        { spell = 19434, level = 24, text = "Whenever it's ready." },
        ARCANE, AUTO, STEADY, FINISH, SILENCE, TOUGH },
    AURA)

SURVIVAL.questing = questing(
    { title = "Your pet", TAME, CALL, MEND, COMMAND },
    { title = "A normal fight", MARK, STING,
        { spell = 3674, level = 50, text = "On enemies that live long enough." },
        { spell = 53301, level = 60, text = "Whenever it's ready." },
        { spell = 3044, untilKnown = 53301, text = "Whenever it's ready, until you learn Explosive Shot." },
        AUTO, STEADY, FINISH, TOUGH })

-- Dungeons ----------------------------------------------------------------------------------------

local TANK = "Turn off your pet's Growl here: the tank holds the enemies. Let the tank go first, and stay well back. "
    .. "If someone froze an enemy or put it to sleep, don't hit it. A wolf is a good pet for groups."

local BOSS_MARK = { spell = 1130, text = "Start with this. One Hunter is enough." }
local KEEP_STING = { spell = 1978, text = "Keep it on." }
local BOSS_FINISH = { spell = 53351, text = "Before anything else, below 20% health." }
local BOSS_MULTI = { spell = 2643, text = "Whenever it's ready, if you have the mana." }
local BOSS_COMMAND = { spell = 34026, text = "Whenever it's ready." }

local GROUP_VOLLEY = { spell = 1510, text = "On big groups, once the tank has them all." }
local GROUP_TRAP = { spell = 13813, text = "At the tank's feet. You have to walk up for it." }

local GROUP_TROUBLE = {
    title = "When it goes wrong",
    { spell = 5384, text = "Enemies come for you: play dead, and they turn away." },
    { spell = 19263, text = "You're being hit: stops most of it for a moment." },
    { spell = 781, text = "An enemy reached you: jump away backwards." },
    { spell = 1499, text = "One enemy too many: freeze it, then leave it alone." },
}

local function dungeons(extraNote, pet, fight, extra, trap)
    return {
        note = TANK .. extraNote,
        { pet, fight },
        { { title = "Several enemies", trap or GROUP_TRAP, MULTI, GROUP_VOLLEY },
          GROUP_TROUBLE,
          { title = "Before a boss", { spell = 34477, text = "On the tank, then attack: the boss goes to the tank." } },
          { title = "Aspects", ASPECT, VIPER, PACK, extra } },
    }
end

BEAST_MASTERY.dungeons = dungeons("",
    { title = "Your pet", MEND,
        { spell = 19574, level = 40, text = "Whenever it's ready." },
        BOSS_COMMAND },
    { title = "A long fight", BOSS_MARK, KEEP_STING, BOSS_FINISH, BOSS_MULTI, ARCANE, AUTO, STEADY,
        { spell = 3045, text = "On bosses, together with Bestial Wrath." } })

MARKSMANSHIP.dungeons = dungeons("",
    { title = "Your pet", MEND, BOSS_COMMAND },
    { title = "A long fight", BOSS_MARK,
        { spell = 1978, text = "Keep it on. Later, Chimera Shot renews it for you." },
        BOSS_FINISH,
        { spell = 53209, level = 60, text = "Whenever it's ready." },
        { spell = 19434, level = 24, text = "Whenever it's ready." },
        ARCANE, AUTO, STEADY, SILENCE,
        { spell = 3045, text = "On bosses." },
        { spell = 23989, level = 30, text = "After Rapid Fire, so you can use it again." } },
    AURA)

SURVIVAL.dungeons = dungeons(" When Lock and Load lights up, leave about two seconds between your Explosive Shots.",
    { title = "Your pet", MEND, BOSS_COMMAND },
    { title = "A long fight", BOSS_MARK, BOSS_FINISH,
        { spell = 53301, level = 60, text = "Whenever it's ready. Lock and Load gives you two more." },
        { spell = 3044, untilKnown = 53301, text = "Whenever it's ready, until you learn Explosive Shot." },
        { spell = 3674, level = 50, text = "Whenever it's ready." },
        KEEP_STING,
        { spell = 19434, level = 79, text = "Whenever it's ready." },
        { spell = 2643, untilKnown = 19434, text = "Whenever it's ready, if you have the mana." },
        AUTO, STEADY,
        { spell = 3045, text = "On bosses." } },
    nil,
    { spell = 13813, text = "Instead of Black Arrow, at the tank's feet." })

BEAST_MASTERY.about = "You and your pet hunt together, and your pet does much of the work."
MARKSMANSHIP.about = "Strong, careful shots from far away."
SURVIVAL.about = "Exploding shots, black arrows and traps."

-- Below level 10: see guide_data.lua.
local FIRST_STEPS = {
    about = "You shoot from far away while your pet keeps the enemy busy.",
    note = "Let your pet hit the enemy first, and stay well back, because you can't shoot an enemy right next to you. "
        .. "Your pet heals by itself after a fight.",
    { { title = "Your pet", CALL, MEND, TAME },
      { title = "A normal fight", MARK, STING, ARCANE, AUTO } },
    { { title = "When it goes wrong",
        { spell = 5116, text = "An enemy comes for you: slows it down." },
        { spell = 2973, text = "Too close to shoot: hit it by hand." },
        { spell = 982, text = "Your pet died. Best after the fight." } },
      { title = "Before you fight", { spell = 13163, chain = { 13163, 13165 }, text = "Keep it on at all times." } } },
}

ns.GUIDES.HUNTER = { BEAST_MASTERY, MARKSMANSHIP, SURVIVAL, firstSteps = FIRST_STEPS }

-- The level each spell is learned at.
for spell, level in pairs({
    [75] = 1, [136] = 12, [781] = 20, [883] = 10, [982] = 10, [1130] = 6, [1499] = 20, [1510] = 40,
    [1515] = 10, [5118] = 16, [13159] = 40,
    [1978] = 4, [2643] = 18, [2973] = 1, [3044] = 6, [3045] = 26, [3674] = 50, [5116] = 8, [5384] = 30,
    [13163] = 4, [13165] = 10, [13795] = 16, [13813] = 34, [19263] = 60, [19434] = 20, [19506] = 40, [19574] = 40,
    [19577] = 30, [23989] = 1, [34026] = 66, [34074] = 20, [34477] = 70, [34490] = 30, [53209] = 60, [53301] = 60,
    [53351] = 71, [56641] = 50, [61846] = 74,
}) do
    ns.GUIDE_LEVELS[spell] = level
end
